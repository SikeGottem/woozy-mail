// Command-line modes that run without a window: --smoke (a read-only check of every account, Claude and Woozy Todo) and --outlook-signin (the Microsoft device-code sign-in).
import Foundation
import WoozyMailCalendar
import WoozyMailClaude
import WoozyMailCore
import WoozyMailEvents
import WoozyMailLocal
import WoozyMailService
import WoozyMailOutlook
import WoozyMailTodo

enum CommandModes {
    /// Read-only. Fetches each inbox and prints counts only, asks Claude whether it is signed in (no model call) and asks Woozy Todo
    /// whether it answers. Never sends, archives, marks read, briefs, drafts, makes a task or opens the mail cache.
    static func smoke() async -> Int32 {
        let home = MailHome.url()
        print("Woozy Mail smoke check (read-only). Home: \(home.path)")
        let accounts = await MailAccounts.discover(home: home)
        if accounts.isEmpty { print("No mail accounts found. Gmail comes from gog auth list; Outlook from accounts.json.") }
        let providers = MailAccounts.providers(for: accounts, home: home)
        var failures = 0
        for account in accounts {
            let name = "\(account.label) (\(account.kind.rawValue))"
            guard let provider = providers.first(where: { $0.account.id == account.id }) else {
                print("\(name): not checked, no Outlook client id in accounts.json")
                failures += 1
                continue
            }
            do {
                let threads = try await provider.fetchInbox(limit: 50)
                let bulk = threads.filter(\.isBulk).count
                print("\(name): \(threads.count) inbox threads fetched, \(bulk) bulk, \(threads.count - bulk) not bulk")
            } catch let partial as PartialInboxFetch {
                failures += 1
                print("\(name): \(partial.threads.count) inbox threads fetched, \(partial.failedThreadIDs.count) could not be read: \(withoutAddresses(partial.message))")
            } catch {
                failures += 1
                print("\(name): fetch failed: \(withoutAddresses(error.localizedDescription))")
            }
        }
        let status = await ClaudeCLIEngine().status()
        switch status {
        case .ready: print("Claude: ready")
        case .signedOut(let fix): print("Claude: signed out. Fix: \(fix)")
        case .missing: print("Claude: not installed")
        case .failing(let message): print("Claude: not working: \(withoutAddresses(message))")
        }
        print("Woozy Todo: " + (await WoozyTodoBridge().isAvailable() ? "available" : "not available"))
        return failures == 0 ? 0 : 1
    }

    /// `--compare-local [count]`: read-only. Runs the on-device model over cached threads that are not receipts or newsletters
    /// and prints how it did, and how often it agrees with Claude where Claude has already briefed one. Counts and timings
    /// only: no mail text, sender or subject is ever printed. Nothing is fetched, saved or sent, and no email text leaves the
    /// Mac. With `--demo` it reads the made-up sample mail instead and prints each brief in full.
    static func compareLocal(arguments: [String]) async -> Int32 {
        let limit = arguments.drop { $0 != "--compare-local" }.dropFirst().first.flatMap { Int($0) } ?? 25
        let demo = arguments.contains("--demo")
        let local = LocalModelEngine()
        guard await local.status() == .ready else { print("The on-device model isn't available on this Mac."); return 2 }
        var rows: [InboxRow] = []
        if demo {
            for await snapshot in SampleMailService().snapshots() { rows = snapshot.rows; break }
        } else {
            let home = MailHome.url()
            let accounts = await MailAccounts.discover(home: home)
            // Never started: it only reads the cache.
            let service = LiveMailService(providers: MailAccounts.providers(for: accounts, home: home), engine: local, todo: WoozyTodoBridge(),
                                          storePath: MailHome.storePath(home: home))
            for await snapshot in service.snapshots() { rows = snapshot.rows; break }
        }
        let chosen = rows.filter { !$0.thread.isBulk }.prefix(limit)
        print("Reading \(chosen.count) threads with the on-device model (of \(rows.count) in the inbox).")
        var needs = 0, fyi = 0, failed = 0, events = 0, deadlines = 0
        var compared = 0, sameKind = 0, needsToFyi = 0, fyiToNeeds = 0
        var deadlineSame = 0, deadlineDiffer = 0, deadlineOnlyClaude = 0, deadlineOnlyLocal = 0
        var seconds: [Double] = []
        var reasons: [String: Int] = [:]
        for row in chosen {
            let start = Date()
            do {
                let ours = try await local.brief(for: row.thread, account: row.account, today: row.brief?.generatedAt ?? Date())
                seconds.append(Date().timeIntervalSince(start))
                if ours.kind == .needsYou { needs += 1 } else { fyi += 1 }
                if ours.deadline != nil { deadlines += 1 }
                if ours.event != nil { events += 1 }
                if demo {
                    print("\n\(row.thread.subject): \(ours.kind.rawValue). \(ours.ask)")
                    print("  want: \(ours.want)")
                    print("  deadline: \(ours.deadline.map { "\($0.date) \($0.time ?? "") from \"\($0.quote)\"" } ?? "none")")
                    print("  event: \(ours.event.map { "\($0.title), \($0.date) \($0.time ?? "all day")\($0.endTime.map { " to \($0)" } ?? ""), \($0.place ?? "no place") from \"\($0.quote)\"" } ?? "none")")
                    print("  task: \(ours.task.title) (\(ours.task.priority.rawValue)); directions: \(ours.directions)")
                    if ours.event == nil {
                        let looked = try? await local.event(for: row.thread, account: row.account, today: row.brief?.generatedAt ?? Date())
                        print("  on Add to calendar, a closer look finds: \(looked.map { "\($0.title), \($0.date) \($0.time ?? "all day") from \"\($0.quote)\"" } ?? "nothing")")
                    }
                    if let first = AppModelDirections.first(for: ours) {
                        do {
                            let started = Date()
                            let reply = try await local.draft(for: row.thread, brief: ours, direction: first, voice: .current)
                            print(String(format: "  draft from \"%@\" in %.1f s:", first, Date().timeIntervalSince(started)))
                            print(reply.split(separator: "\n", omittingEmptySubsequences: false).map { "    | \($0)" }.joined(separator: "\n"))
                        } catch {
                            print("  draft failed: \(error.localizedDescription)")
                        }
                    }
                }
                guard let theirs = row.brief else { continue }
                compared += 1
                if ours.kind == theirs.kind { sameKind += 1 } else if theirs.kind == .needsYou { needsToFyi += 1 } else { fyiToNeeds += 1 }
                switch (theirs.deadline?.date, ours.deadline?.date) {
                case (nil, nil): break
                case (let a?, let b?): if a == b { deadlineSame += 1 } else { deadlineDiffer += 1 }
                case (_?, nil): deadlineOnlyClaude += 1
                case (nil, _?): deadlineOnlyLocal += 1
                }
            } catch {
                failed += 1
                reasons[error.localizedDescription, default: 0] += 1
                if demo { print("\n\(row.thread.subject): could not read: \(error.localizedDescription)") }
            }
        }
        seconds.sort()
        print("\nRead: \(chosen.count - failed). Could not read: \(failed).")
        for (reason, count) in reasons.sorted(by: { $0.value > $1.value }) { print("  \(count) x \(withoutAddresses(reason))") }
        print("Sorted as needs you: \(needs). Just for reading: \(fyi). Deadlines found: \(deadlines). Events found: \(events).")
        if compared > 0 {
            print("Against the \(compared) briefs already there: same sorting \(sameKind). Was needs you, on-device said just for reading: \(needsToFyi). The other way round: \(fyiToNeeds).")
            print("Deadlines: same day \(deadlineSame), different day \(deadlineDiffer), only the earlier brief \(deadlineOnlyClaude), only on-device \(deadlineOnlyLocal).")
        } else {
            print("No earlier briefs to compare against.")
        }
        if !seconds.isEmpty {
            print(String(format: "Seconds per email: median %.1f, slowest %.1f.", seconds[seconds.count / 2], seconds.last ?? 0))
        }
        return 0
    }

    /// `--calendar-check`: read-only. Lists the calendars and the next two weeks of events exactly as the calendar view does,
    /// and prints counts only: no title, place or guest is ever printed. Changes nothing.
    static func calendarCheck() async -> Int32 {
        guard let account = await MailAccounts.discover().first(where: { $0.kind == .gmail }) else {
            print("No Google account is signed in.")
            return 2
        }
        let source = GogCalendarSource(accountEmail: account.email)
        do {
            let started = Date()
            let calendars = try await source.calendars()
            print("Calendars: \(calendars.count) (\(calendars.filter(\.canEdit).count) you can edit, \(calendars.filter(\.isSelected).count) shown in Google Calendar, \(calendars.filter(\.isPrimary).count) main).")
            let from = Sydney.calendar.startOfDay(for: Date())
            let to = from.addingTimeInterval(14 * 86_400)
            let events = try await source.events(in: calendars.filter(\.isSelected), from: from, to: to)
            print("Events in the next 14 days: \(events.count). All-day: \(events.filter(\.isAllDay).count). Repeating: \(events.filter(\.isRecurring).count). With guests: \(events.filter { $0.guestCount > 0 }.count). With a place: \(events.filter { $0.location != nil }.count).")
            print(String(format: "Took %.1f s.", Date().timeIntervalSince(started)))
            return 0
        } catch {
            print("Could not read the calendar: \(withoutAddresses(error.localizedDescription))")
            return 1
        }
    }

    /// `--read-page <https address>`: fetches one page exactly as the Read the page button would and prints what was found: the
    /// event its own data states, or else what the on-device model reads from its words. Adds nothing to any calendar.
    static func readPage(arguments: [String]) async -> Int32 {
        guard let text = arguments.drop(while: { $0 != "--read-page" }).dropFirst().first, let url = URL(string: text) else {
            print("usage: WoozyMail --read-page <https address>")
            return 2
        }
        func show(_ event: BriefEvent) {
            print("  \(event.title): \(event.date) \(event.time ?? "all day")\(event.endTime.map { " to \($0)" } ?? ""), \(event.place ?? "no place given")")
            print("  from the words: \(event.quote)")
        }
        do {
            let start = Date()
            let page = try await EventPageReader().read(url)
            print(String(format: "Fetched %@ in %.1f s. Title: %@. Words: %d characters.", page.url.host ?? "", Date().timeIntervalSince(start), page.title, page.text.count))
            if let event = page.event {
                print("The page's own data states an event:")
                show(event)
                return 0
            }
            print("The page's own data states no event. Asking the on-device model.")
            if let event = try await LocalModelEngine().event(in: page, today: Date()) {
                show(event)
            } else {
                print("  No event with a date found.")
            }
            return 0
        } catch {
            print("Could not read it: \(error.localizedDescription)")
            return 1
        }
    }

    /// Error text can name the mailbox; the smoke output only ever names accounts by label.
    static func withoutAddresses(_ text: String) -> String {
        text.replacingOccurrences(of: #"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#, with: "<address>", options: .regularExpression)
    }

    /// `WoozyMail --outlook-signin [email]`: reads the client id from accounts.json, shows the Microsoft code and link, waits for the
    /// sign-in, keeps the refresh token in the Keychain and adds the mailbox to accounts.json.
    static func outlookSignIn(arguments: [String]) async -> Int32 {
        let home = MailHome.url()
        let file = OutlookAccounts.file(home: home).path
        let settings: OutlookSettings
        do {
            guard let loaded = try OutlookAccounts.load(home: home), loaded.hasClientID else {
                print("No Outlook client id yet. Follow docs/OUTLOOK-SETUP.md, then put it in \(file) as {\"outlook\": {\"clientID\": \"<id>\"}}.")
                return 2
            }
            settings = loaded
        } catch {
            print("Couldn't read \(file): \(error.localizedDescription)")
            return 2
        }
        let given = arguments.drop { $0 != "--outlook-signin" }.dropFirst().first { $0.contains("@") }
        let expected = given ?? (settings.accounts.count == 1 ? settings.accounts.first?.email : nil)
        let auth = OutlookAuth(clientID: settings.clientID, tenant: settings.tenant)
        do {
            let prompt = try await auth.startSignIn()
            print("Open \(prompt.verificationURL.absoluteString) and enter the code \(prompt.userCode)")
            if let expected { print("Sign in as \(expected).") }
            print("Waiting for the sign-in to finish...")
            let email = try await auth.finishSignIn(prompt, expecting: expected)
            var updated = settings
            if !updated.accounts.contains(where: { $0.email.lowercased() == email.lowercased() }) {
                updated.accounts.append(OutlookSettings.Account(email: email, label: "Work"))
                try OutlookAccounts.save(updated, home: home)
                print("Signed in as \(email) and added it to \(file) with the label Work. Change the label there if you like.")
            } else {
                print("Signed in as \(email). It was already in \(file).")
            }
            print("Reopen Woozy Mail to see this mailbox. Nothing has been tested against a real Outlook mailbox yet.")
            return 0
        } catch {
            print("Outlook sign-in failed: \(error.localizedDescription)")
            return 1
        }
    }
}
