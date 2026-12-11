// Send later in the app: the menu and its keys, scheduling a reply or a new email on a click, the check that sends what is due (every 30 seconds, at wake, when the network comes back and after the first sync of a launch), and Edit, Cancel with Undo, and Try again.
import Foundation
import WoozyMailCore

// A scheduled email is the one thing that sends at a later time. It is set only by a click on a chosen time, stays in
// Scheduled (and on its thread) until it goes, and can be edited or cancelled until then. It goes straight out at its time,
// with no Undo send hold: the hold was for a change of mind at the click, and a scheduled email can be changed until it goes.

extension AppModel {
    // MARK: Setup

    /// Where scheduled emails are kept, and when this launch began. The app hands in its folder's store; nil keeps them in memory.
    func useScheduledStore(_ store: ScheduledStore?) {
        scheduled.use(store, launchedAt: now)
    }

    /// The running app checks for what is due every 30 seconds. Tests call `checkScheduled` themselves.
    func startScheduledClock(every interval: Duration = .seconds(30)) {
        guard scheduled.clock == nil else { return }
        scheduled.clock = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled, let self else { return }
                self.releaseScheduledIfSyncIsLate()
                await self.checkScheduled()
            }
        }
    }

    /// Each snapshot: the first one synced this launch lets scheduled emails go, and checks at once for what fell due while the
    /// app was closed.
    func noteScheduledSync(_ next: InboxSnapshot) {
        guard !scheduled.synced, let synced = next.lastSync, synced >= scheduled.launchedAt else { return }
        scheduled.synced = true
        Task { await checkScheduled() }
    }

    /// One account that never syncs (a changed password, a signed-out Outlook) must not hold back the others' scheduled mail
    /// for good: three minutes after launch the gate opens with what has loaded. An email due on the failing account then fails
    /// at its time with that account's reason, in Scheduled, and waits for Try again.
    func releaseScheduledIfSyncIsLate(after wait: TimeInterval = 180) {
        guard !scheduled.synced, now.timeIntervalSince(scheduled.launchedAt) >= wait else { return }
        scheduled.synced = true
    }

    // MARK: What there is

    /// The reply scheduled on this thread, if any.
    func scheduledReply(_ key: String) -> ScheduledEmail? { scheduled.reply(for: key) }

    /// The Send later menu's offers now, at Settings' "Tomorrow morning is" hour.
    var sendLaterOptions: [(label: String, date: Date)] {
        SendLaterTimes.options(now: now, morning: preferences.snoozeMorningHour)
    }

    /// The picker's starting time.
    var sendLaterPickerStart: Date { SendLaterTimes.pickerStart(now: now, morning: preferences.snoozeMorningHour) }

    // MARK: The menu

    /// The clock beside Send, or Command-Shift-Return: opens the menu for the reply or new email on show.
    func openSendLater(_ target: ScheduledBook.Target) {
        snoozeMenuKey = nil
        closeFollowUpMenu()
        scheduled.selection = 0
        scheduled.picking = false
        scheduled.picked = nil
        scheduled.problem = nil
        scheduled.menu = target
    }

    /// The clock beside Send: opens the menu, or closes it when it is already open.
    func toggleSendLater(_ target: ScheduledBook.Target) {
        if scheduled.menu == target { closeSendLater() } else { openSendLater(target) }
    }

    func closeSendLater() {
        scheduled.menu = nil
        scheduled.picking = false
        scheduled.problem = nil
    }

    /// What Command-Shift-Return opens the menu on now, if anything.
    var sendLaterTargetNow: ScheduledBook.Target? {
        if compose.isOpen { return .compose }
        // As the clock beside Send: only for a reply Send could send now.
        if pane == .draft, let key = openKey, mailInUse, canSend { return .reply(key) }
        return nil
    }

    /// The menu is still about what is on show.
    func sendLaterStillOn(_ target: ScheduledBook.Target) -> Bool { sendLaterTargetNow == target }

    /// Command-Shift-Return, and the menu's own keys while it is open: Up and Down move, Return picks, Esc closes. Arrows go to the
    /// date and time picker while it shows. Nil lets the key through.
    func handleSendLater(_ key: Key) -> Bool? {
        if key == .commandShiftReturn {
            if scheduled.menu != nil { closeSendLater(); return true }
            guard let target = sendLaterTargetNow else { return nil }
            openSendLater(target)
            return true
        }
        guard let target = scheduled.menu else { return nil }
        guard sendLaterStillOn(target) else {
            closeSendLater()
            return nil
        }
        let options = sendLaterOptions
        if scheduled.picking {
            switch key {
            case .escape: scheduled.picking = false; scheduled.problem = nil
            case .returnKey, .commandReturn: Task { await sendLater(at: scheduled.picked ?? sendLaterPickerStart) }
            default: return nil
            }
            return true
        }
        switch key {
        case .up: scheduled.selection = max(0, scheduled.selection - 1)
        case .down: scheduled.selection = min(options.count, scheduled.selection + 1)
        case .returnKey:
            if scheduled.selection >= options.count {
                scheduled.picking = true
            } else {
                let date = options[scheduled.selection].date
                Task { await sendLater(at: date) }
            }
        case .escape: closeSendLater()
        default: return nil
        }
        return true
    }

    // MARK: Scheduling

    /// A time picked in the menu: the reply or new email on show is kept to go then. `anyway` skips the check for a file that is
    /// mentioned and not attached, after the menu asked. True when it was scheduled.
    @discardableResult
    func sendLater(at date: Date, anyway: Bool = false) async -> Bool {
        guard !scheduled.scheduling, let target = scheduled.menu, sendLaterStillOn(target) else { return false }
        // Checked at the click, not only in the picker: a time that passed while the menu was open is not taken.
        guard date > now else {
            scheduled.problem = .past
            return false
        }
        switch target {
        case .reply: return await scheduleReply(at: date, anyway: anyway)
        case .compose: return await scheduleNewEmail(at: date, anyway: anyway)
        }
    }

    /// The reply in the pane, kept to go at `date`. The same checks as Send: a newer message stops it once, a file mentioned
    /// and not attached is asked about, and nothing is scheduled that Send would not send.
    private func scheduleReply(at date: Date, anyway: Bool) async -> Bool {
        guard !scheduled.scheduling, canSend, let key = openKey, let row = row(key) else { return false }
        if let answering = draft.answering, let newest = row.thread.lastIncoming, newest.id != answering {
            draft.answering = newest.id
            draft.newerSince = false
            draft.error = Self.newerWords(from: newest.from.name ?? newest.from.email)
            closeSendLater()
            return false
        }
        if !anyway, draft.files.isEmpty, AttachmentCheck.mentions(draft.text) {
            scheduled.problem = .mentionsFile(date)
            return false
        }
        scheduled.scheduling = true
        defer { scheduled.scheduling = false }
        closeSendLater()
        let draftSnapshot = draftAsParked
        let id = UUID().uuidString
        let files: [ComposeFile]
        do {
            files = try await scheduled.keepAsync(draftSnapshot.files.compactMap { file in file.localURL.map { (file.name, $0) } }, id: id)
        } catch {
            draft.error = "Not scheduled: \(error.localizedDescription)"
            return false
        }
        guard openKey == key, pane == .draft, draftAsParked == draftSnapshot else {
            await scheduled.store?.removeFilesAsync(id: id)
            return false
        }
        let name = replyWords(row).sendTo
        let item = ScheduledEmail(id: id, sendAt: date, setAt: now, accountID: row.account.id, threadKey: key, replyAll: draftSnapshot.replyAll,
                                  answering: draftSnapshot.answering, subject: row.thread.subject,
                                  body: draftSnapshot.text.trimmingCharacters(in: .whitespacesAndNewlines), files: files, name: name)
        guard await scheduled.putAsync(item) else {
            await scheduled.store?.removeFilesAsync(id: id)
            draft.error = "Not scheduled: it couldn't be saved on this Mac."
            return false
        }
        // The reply now lives in Scheduled; the pane closes as it does after Send, and the same words are not kept twice.
        _ = takeKeptDraft(key)
        pane = .none
        openDraftAccountID = nil
        draft = DraftState()
        draftGeneration += 1
        releaseFocus()
        showScheduledToast(item)
        return true
    }

    /// The new email in the pane, kept to go at `date`. Files of a forwarded email are fetched now, on the click, and copied with
    /// the rest.
    private func scheduleNewEmail(at date: Date, anyway: Bool) async -> Bool {
        guard !scheduled.scheduling, compose.isOpen, !compose.sending, !compose.writing, !compose.gettingFiles else { return false }
        if let blocker = compose.blocker {
            compose.error = blocker
            closeSendLater()
            return false
        }
        if !anyway, compose.files.isEmpty, AttachmentCheck.mentions(compose.body) {
            scheduled.problem = .mentionsFile(date)
            return false
        }
        // Lock against re-entrant Send Later or concurrent Send before any async network/disk suspension.
        scheduled.scheduling = true
        let hasForwarded = compose.files.contains { $0.localURL == nil }
        compose.beginScheduling(fetchingFiles: hasForwarded)
        closeSendLater()
        let fieldsSnapshot = compose.fieldsNow
        defer {
            compose.endScheduling()
            scheduled.scheduling = false
        }
        var sources: [(name: String, url: URL)] = []
        for file in fieldsSnapshot.files {
            switch file.source {
            case .local(let url): sources.append((file.name, url))
            case .forwarded(let key, let attachment):
                do {
                    sources.append((file.name, try await service.attachment(threadKey: key, messageID: attachment.messageID,
                                                                            attachmentID: attachment.id, name: attachment.name)))
                } catch {
                    compose.error = "Not scheduled: couldn't get \(file.name) from the email being forwarded. Remove it or try again."
                    return false
                }
            }
        }
        // The pane must still be open with matching fields after awaiting forwarded attachments.
        guard compose.isOpen, compose.fieldsNow == fieldsSnapshot, compose.blocker == nil else { return false }
        let id = UUID().uuidString
        let files: [ComposeFile]
        do { files = try await scheduled.keepAsync(sources, id: id) } catch {
            compose.error = "Not scheduled: \(error.localizedDescription)"
            return false
        }
        guard compose.isOpen, compose.fieldsNow == fieldsSnapshot, compose.blocker == nil else {
            await scheduled.store?.removeFilesAsync(id: id)
            return false
        }
        let to = Recipients.read(fieldsSnapshot.to).valid
        let item = ScheduledEmail(id: id, sendAt: date, setAt: now, accountID: fieldsSnapshot.accountID, to: to, cc: Recipients.read(fieldsSnapshot.cc).valid,
                                  bcc: Recipients.read(fieldsSnapshot.bcc).valid, subject: fieldsSnapshot.subject.trimmingCharacters(in: .whitespacesAndNewlines),
                                  body: fieldsSnapshot.body.trimmingCharacters(in: .whitespacesAndNewlines), files: files, name: ScheduledEmail.names(to))
        guard await scheduled.putAsync(item) else {
            await scheduled.store?.removeFilesAsync(id: id)
            compose.error = "Not scheduled: it couldn't be saved on this Mac."
            return false
        }
        compose.endScheduling()
        compose.discard()
        releaseFocus()
        showScheduledToast(item)
        return true
    }

    /// "Sends tomorrow 8 am to Maren", with Undo, which puts it back where it was written.
    private func showScheduledToast(_ item: ScheduledEmail) {
        let id = item.id
        showToast("\(SendLaterTimes.sends(item.sendAt, now: now)) to \(item.name)", action: Verb.undo, duration: undoTime) { [weak self] in
            self?.editScheduled(id)
        }
    }

    // MARK: Sending what is due

    /// Sends everything whose time has come, once each, through the provider. Never before the first sync of the launch, never
    /// offline (it waits), and one check at a time. A failure stays in Scheduled with its reason; it is not tried again by itself.
    func checkScheduled() async {
        guard scheduled.synced, !isOffline, !scheduled.checking else { return }
        let due = scheduled.sorted.filter { $0.state == .waiting && $0.sendAt <= now }
        guard !due.isEmpty else { return }
        scheduled.checking = true
        defer { scheduled.checking = false }
        var sent: [ScheduledEmail] = []
        var failed: [ScheduledEmail] = []
        for item in due {
            // Offline part way through: the rest wait, untouched.
            if isOffline { break }
            switch await deliverScheduled(item.id) {
            case .sent(let gone): sent.append(gone)
            case .failed(let stopped): failed.append(stopped)
            case .skipped: break
            }
        }
        sayWhatWent(sent: sent, failed: failed)
    }

    enum ScheduledOutcome { case sent(ScheduledEmail), failed(ScheduledEmail), skipped }

    /// The one place a scheduled email reaches the provider. It is marked "sending" on disk first (awaited durably before
    /// the provider is called): if that can't be saved it doesn't go, and if the app stops before the answer it comes back as
    /// "may have sent", never sent again by itself.
    func deliverScheduled(_ id: String) async -> ScheduledOutcome {
        guard let item = scheduled.item(id), item.state != .sending else { return .skipped }
        guard await scheduled.updateAsync(id, { $0.state = .sending; $0.reason = nil }) else {
            _ = await scheduled.updateAsync(id) { $0.state = .failed; $0.reason = "Not sent: it couldn't be marked as sending on this Mac." }
            return .failed(scheduled.item(id) ?? item)
        }
        let service = self.service
        let answered = item.threadKey.flatMap { row($0) }
        do {
            // In a task of its own, so a cancelled clock never calls off a send already started.
            try await Task {
                if let reply = item.reply { try await service.send(reply) } else { try await service.sendNew(item.email) }
            }.value
        } catch {
            let failure = SendFailure.from(error)
            _ = await scheduled.updateAsync(id) { stopped in
                stopped.state = .failed
                switch failure {
                case .notSent(let why): stopped.reason = "Not sent: \(why)"
                case .newerMessage(_, let from):
                    stopped.reason = "Not sent. " + Self.newerWords(from: from)
                    stopped.newer = true
                case .unknown(let why):
                    stopped.reason = Self.maySentWords + " (\(why))"
                    stopped.maySent = true
                }
            }
            if case .newerMessage = failure { Task { await refresh() } }
            return .failed(scheduled.item(id) ?? item)
        }
        await scheduled.sentAsync(id)
        if let reply = item.reply {
            if let answered { noteSentReply(reply, to: answered) }
        } else {
            noteSent(item.email)
        }
        labelLoadedAt[.sent] = nil
        if filter == .sent { Task { await loadSent(force: true) } }
        return .sent(item)
    }

    /// One toast for what a check sent and what it couldn't. Nothing here can be undone: it has gone.
    private func sayWhatWent(sent: [ScheduledEmail], failed: [ScheduledEmail]) {
        if !failed.isEmpty {
            let words = failed.count == 1
                ? "A scheduled email to \(failed[0].name) didn't go. \(failed[0].reason ?? "")"
                : "\(failed.count) scheduled emails didn't go."
            showToast(words, action: "Show", duration: .seconds(10), offer: true) { [weak self] in self?.showScheduled() }
            return
        }
        guard !sent.isEmpty else { return }
        let whileClosed = sent.filter { $0.sendAt < scheduled.launchedAt }.count
        if whileClosed > 0 {
            showToast(whileClosed == 1 ? "Sent 1 scheduled email that was due while Woozy Mail was closed"
                                       : "Sent \(whileClosed) scheduled emails that were due while Woozy Mail was closed", duration: .seconds(6))
        } else if sent.count == 1 {
            showToast("Sent to \(sent[0].name)")
        } else {
            showToast("Sent \(sent.count) scheduled emails")
        }
    }

    /// Try again, or Send anyway on one that may have gone: sends it now, on this click. Offline it waits and goes once back.
    func sendScheduledNow(_ id: String) async {
        guard let item = scheduled.item(id), item.state == .failed, !item.newer else { return }
        if isOffline {
            _ = await scheduled.updateAsync(id) { $0.state = .waiting; $0.reason = nil; $0.maySent = false; $0.sendAt = min($0.sendAt, now) }
            showToast("You are offline. It goes when you're back online.")
            return
        }
        _ = await scheduled.updateAsync(id) { $0.maySent = false }
        switch await deliverScheduled(id) {
        case .sent(let gone): showToast("Sent to \(gone.name)")
        case .failed(let stopped): showToast(stopped.reason ?? "Not sent", duration: .seconds(6))
        case .skipped: break
        }
    }

    /// Opens the Scheduled list.
    func showScheduled() {
        show(.mail)
        compose.close()
        if pane != .none { closePane() }
        filter = .scheduled
    }

    // MARK: Edit and Cancel

    /// Edit: it leaves Scheduled and opens where it was written, unscheduled, words, people and files as they were.
    func editScheduled(_ id: String) {
        guard let item = scheduled.item(id), item.state != .sending else { return }
        if !item.isReply, !compose.isEmpty {
            showToast("Send or discard the email you're writing first.")
            return
        }
        guard scheduled.remove(id) else {
            showToast("Couldn't change it: Scheduled couldn't be saved on this Mac.", duration: .seconds(4))
            return
        }
        putBack(item, opening: true)
    }

    /// Cancel: it leaves Scheduled and is kept as a draft where it was written. Undo schedules it again.
    func cancelScheduled(_ id: String) {
        guard let item = scheduled.item(id), item.state != .sending else { return }
        if !item.isReply, !compose.isEmpty {
            showToast("Send or discard the email you're writing first.")
            return
        }
        guard scheduled.remove(id) else {
            showToast("Couldn't cancel it: Scheduled couldn't be saved on this Mac.", duration: .seconds(4))
            return
        }
        putBack(item, opening: false)
        showToast("Not scheduled. Kept as a draft", action: Verb.undo, duration: undoTime) { [weak self] in
            self?.undoCancelScheduled(item)
        }
    }

    /// Undo on a cancel: the draft it left goes, and it is scheduled again for the same time.
    func undoCancelScheduled(_ item: ScheduledEmail) {
        if let key = item.threadKey {
            if openKey == key, pane == .draft, draft.text == item.body {
                pane = .none
                draft = DraftState()
                draftGeneration += 1
            } else if openKey == key, pane == .draft {
                // He has started changing it: his words stay where they are.
                showToast("It's open with changes. Send it or schedule it again from there.")
                return
            }
            if keptDraftText(key) == item.body { _ = takeKeptDraft(key) }
        } else if compose.fieldsNow == item.newEmailFields {
            if compose.isOpen { compose.close() }
            compose.discard()
        }
        var back = item
        back.state = item.state == .sending ? .failed : item.state
        guard scheduled.put(back) else {
            showToast("Couldn't schedule it again: Scheduled couldn't be saved on this Mac.", duration: .seconds(4))
            return
        }
        showToast("Scheduled again. \(SendLaterTimes.sends(back.sendAt, now: now))")
    }

    /// A scheduled email back as a draft: a reply on its thread (joined to any reply started there since), a new email in the
    /// compose pane. `opening` opens it.
    private func putBack(_ item: ScheduledEmail, opening: Bool) {
        if let key = item.threadKey {
            if openKey == key, pane != .none { closePane() }
            var kept = ParkedDraft(text: item.body, replyAll: item.replyAll, files: item.files, answering: item.answering, maySent: item.maySent)
            if let since = keptDraft(key), since.text != kept.text {
                kept.text += "\n\n" + since.text
                kept.files += since.files.filter { file in !kept.files.contains(file) }
            }
            keepDraft(kept, for: key)
            if opening {
                if row(key) != nil {
                    resumeReply(key)
                } else {
                    showToast("Kept as a draft on that email. It is no longer in your inbox.", duration: .seconds(4))
                }
            }
        } else {
            compose.restore(item.newEmailFields)
            if opening { startCompose() }
        }
    }
}
