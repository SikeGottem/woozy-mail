// Cross-platform end-to-end verification binary exercising Core, Service (SQLite/FTS5/SHA256), TodoCore, IMAP, and Bridge JSON-RPC demo round-trips.
import Dispatch
import Foundation
#if canImport(ucrt)
import ucrt
#elseif canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif
import WoozyMailCore
import WoozyMailIMAP
import WoozyMailService
import WoozyTodoCore

// MARK: - Minimal in-process doubles for Service check

private final class CheckMailProvider: MailProvider, @unchecked Sendable {
    let account: MailAccount
    private let thread: MailThread

    init(account: MailAccount, thread: MailThread) {
        self.account = account
        self.thread = thread
    }

    func fetchInbox(limit: Int) async throws -> [MailThread] { [thread] }
    func fetchThread(id: String) async throws -> MailThread { thread }
    func sendReply(threadID: String, body: String, replyAll: Bool, attachments: [URL], answering: String?) async throws -> String { "check-sent-1" }
    func sendNew(to: [String], cc: [String], bcc: [String], subject: String, body: String, attachments: [URL]) async throws -> String { "check-sent-2" }
    func archive(threadID: String) async throws {}
    func unarchive(threadID: String) async throws {}
    func markRead(threadID: String) async throws {}
    func markUnread(threadID: String) async throws {}
    func setStarred(threadID: String, _ on: Bool) async throws {}
    func search(_ query: String, limit: Int) async throws -> [MailThread] {
        let q = query.lowercased()
        let hay = (thread.subject + " " + thread.messages.map(\.bodyText).joined(separator: " ")).lowercased()
        return hay.contains(q) ? [thread] : []
    }
    func attachment(messageID: String, attachmentID: String, name: String) async throws -> URL {
        throw MailError("No attachments in check provider")
    }
}

private struct CheckBriefEngine: BriefEngine {
    func status() async -> EngineStatus { .ready }
    func brief(for thread: MailThread, account: MailAccount, today: Date) async throws -> Brief {
        Brief(
            threadKey: thread.key,
            messageID: thread.lastMessage?.id ?? "msg-check-1",
            kind: .needsYou,
            ask: "Confirm the calibration dossier before Friday",
            want: "Verification thread brief for \(thread.subject).",
            directions: ["Looks good, I'll review it today"],
            task: SuggestedTask(title: "Review calibration dossier", project: nil, priority: .medium),
            generatedAt: today
        )
    }
    func draft(for thread: MailThread, brief: Brief?, direction: String, voice: VoiceProfile) async throws -> String {
        "Thanks — \(direction)"
    }
}

private struct CheckTodoBridge: TodoBridge {
    func isAvailable() async -> Bool { false }
    func addTask(_ task: NewTask) async throws -> CreatedTask { throw MailError("Unused in check") }
    func completeTask(id: Int) async throws {}
    func projects() async -> [String] { [] }
    func undoChange(id: String) async throws {}
}

// MARK: - Service Checks (MailStore SQLite + FTS5 + SHA256 HTML dedup)

private func runServiceChecks(tempDir: URL) async -> [CheckOutcome] {
    var results: [CheckOutcome] = []

    func check(_ name: String, _ work: () async throws -> String) async {
        do {
            let detail = try await work()
            results.append(CheckOutcome(suite: "Service", name: name, passed: true, detail: detail))
        } catch {
            results.append(CheckOutcome(suite: "Service", name: name, passed: false, detail: error.localizedDescription))
        }
    }

    let dbURL = tempDir.appendingPathComponent("mail-check.db")
    let account = MailAccount(email: "check@woozy.test", kind: .imap, label: "Check", colorIndex: 0)
    let htmlPayload = "<div><p>Quarterly servo calibration dossier <strong>#9421</strong></p></div>"
    let msg = MailMessage(
        id: "msg-check-1",
        threadID: "thr-check-1",
        from: MailAddress(name: "Nadia", email: "nadia@northfield.test"),
        to: [MailAddress(name: "Ethan", email: "check@woozy.test")],
        subject: "Servo calibration dossier",
        date: Date(timeIntervalSince1970: 1_760_000_000),
        bodyText: "Please check the quarterly servo calibration dossier #9421 before Friday.",
        isFromMe: false,
        bodyHTML: htmlPayload
    )
    let thread = MailThread(id: "thr-check-1", accountID: account.id, subject: msg.subject, messages: [msg], isUnread: true)
    let provider = CheckMailProvider(account: account, thread: thread)

    await check("LiveMailService SQLite + SHA256 HTML") {
        let service = LiveMailService(
            providers: [provider],
            engine: CheckBriefEngine(),
            todo: CheckTodoBridge(),
            storePath: dbURL,
            pollInterval: 3600
        )
        if let problem = service.storeProblem {
            throw MailError("MailStore failed to open: \(problem)")
        }
        // Refresh twice to exercise both first insert and SHA-256 unchanged HTML deduplication.
        await service.refreshNow()
        await service.refreshNow()

        let readHTML = await service.bodyHTML(threadKey: thread.key, messageID: msg.id)
        guard readHTML == htmlPayload else {
            throw MailError("HTML body round-trip mismatch")
        }
        await service.stop()

        // Re-open fresh service on the same SQLite DB to confirm on-disk durability.
        let reopened = LiveMailService(
            providers: [provider],
            engine: CheckBriefEngine(),
            todo: CheckTodoBridge(),
            storePath: dbURL,
            pollInterval: 3600
        )
        if let problem = reopened.storeProblem {
            throw MailError("Reopened MailStore failed: \(problem)")
        }
        let persistedHTML = await reopened.bodyHTML(threadKey: thread.key, messageID: msg.id)
        guard persistedHTML == htmlPayload else {
            throw MailError("Persisted HTML body missing after reopen")
        }
        await reopened.stop()
        return "SQLite opened, 2x sync SHA256 dedup & reopen verified"
    }

    await check("LiveMailService FTS5 search") {
        let service = LiveMailService(
            providers: [provider],
            engine: CheckBriefEngine(),
            todo: CheckTodoBridge(),
            storePath: dbURL,
            pollInterval: 3600
        )
        let hits = try await service.search("calibration", limit: 10)
        await service.stop()
        guard hits.contains(where: { $0.thread.key == thread.key }) else {
            throw MailError("FTS5 search returned \(hits.count) hits without expected thread")
        }
        return "\(hits.count) hit(s) matched 'calibration'"
    }

    return results
}

// MARK: - TodoCore Checks (TodoDatabase + ProjectStore + SmartCapture + InstanceLock)

private func runTodoCoreChecks(tempDir: URL) -> [CheckOutcome] {
    var results: [CheckOutcome] = []

    func check(_ name: String, _ work: () throws -> String) {
        do {
            let detail = try work()
            results.append(CheckOutcome(suite: "TodoCore", name: name, passed: true, detail: detail))
        } catch {
            results.append(CheckOutcome(suite: "TodoCore", name: name, passed: false, detail: error.localizedDescription))
        }
    }

    let dbURL = tempDir.appendingPathComponent("woozy-check.db")

    check("TodoDatabase + ProjectStore + Undo") {
        let db = TodoDatabase(url: dbURL)
        let created = try db.createIfMissing()
        guard created else { throw MailError("Expected createIfMissing() == true on fresh DB") }

        let store = ProjectStore(database: db)
        let proj = try store.createProject(name: "Verification Rig", icon: "hammer", color: "#5D87A1", fromTask: nil)
        let step1 = try store.addStep(projectID: proj.value.id, title: "Assemble test harness", after: [], idea: false)
        let step2 = try store.addStep(projectID: proj.value.id, title: "Run verification suite", after: [step1.value], idea: false)

        let completeChange = try store.setStatus(task: step1.value, status: "done")
        guard let completeChange else { throw MailError("Expected changeID from setStatus") }

        _ = try db.setTaskSticky(taskID: step2.value, note: "Confirm cross-platform parity")
        let snap = try db.loadSnapshot()
        guard snap.taskStickies[step2.value] == "Confirm cross-platform parity" else {
            throw MailError("Task sticky note did not persist")
        }

        try store.undo(changeID: completeChange)
        let detail = try store.project(id: proj.value.id)
        guard detail.steps.first(where: { $0.id == step1.value })?.status == "todo" else {
            throw MailError("Undo did not restore step1 status to todo")
        }
        return "DB created, 2 steps linked, sticky saved, undo verified"
    }

    check("SmartCapture + DueDates") {
        let cal = sydneyCalendar()
        let anchor = cal.date(from: DateComponents(year: 2026, month: 6, day: 15, hour: 9, minute: 0))!
        let parsed = parseDueText("Submit tax forms tomorrow 2pm", now: anchor, calendar: cal)
        guard parsed.dueDate == "2026-06-16", parsed.dueTime == "14:00" else {
            throw MailError("Unexpected parseDueText result: dueDate=\(parsed.dueDate ?? "nil") dueTime=\(parsed.dueTime ?? "nil")")
        }
        let reading = ModelReading(title: "Call accountant", date: .inDays(3), time: "10:30")
        let resolved = resolveSmartCapture(reading, raw: "call accountant in 3 days", now: anchor, calendar: cal)
        guard resolved.dueDate == "2026-06-18" else {
            throw MailError("Unexpected resolveSmartCapture dueDate=\(resolved.dueDate ?? "nil")")
        }
        let merged = StickyMerge.merge(base: "a\nb\n", mine: "a\nb\nc\n", theirs: "x\na\nb\n")
        guard merged.contains("x") && merged.contains("c") else {
            throw MailError("StickyMerge dropped concurrent edits")
        }
        return "due=\(parsed.dueDate!) \(parsed.dueTime!), 3-way sticky merge ok"
    }

    check("InstanceLock") {
        let lockDir = tempDir.appendingPathComponent("locks", isDirectory: true)
        try FileManager.default.createDirectory(at: lockDir, withIntermediateDirectories: true)
        let lockA = InstanceLock(database: dbURL, domain: "woozy.check", directory: lockDir)
        let lockB = InstanceLock(database: dbURL, domain: "woozy.check", directory: lockDir)
        guard lockA.acquire() else { throw MailError("First InstanceLock.acquire() failed") }
        let contested = lockB.acquire()
        guard !contested else {
            lockA.release()
            lockB.release()
            throw MailError("Second InstanceLock.acquire() unexpectedly succeeded while lock held")
        }
        lockA.release()
        guard lockB.acquire() else { throw MailError("Second InstanceLock.acquire() failed after release") }
        lockB.release()
        return "acquire -> contention refused -> release -> re-acquire ok"
    }

    return results
}

// MARK: - IMAP Checks (MIME + OverlongLine + ProviderTable + PasswordStore)

private func runIMAPChecks(tempDir: URL) -> [CheckOutcome] {
    var results: [CheckOutcome] = []

    func check(_ name: String, _ work: () throws -> String) {
        do {
            let detail = try work()
            results.append(CheckOutcome(suite: "IMAP", name: name, passed: true, detail: detail))
        } catch {
            results.append(CheckOutcome(suite: "IMAP", name: name, passed: false, detail: error.localizedDescription))
        }
    }

    check("MIME decodeWords + QP + Base64") {
        let decoded = MIME.decodeWords("=?UTF-8?B?V29venkgTWFpbA==?= =?UTF-8?Q?_Caf=C3=A9?=")
        guard decoded == "Woozy Mail Café" else {
            throw MailError("Unexpected MIME.decodeWords output: '\(decoded)'")
        }
        let qp = String(decoding: MIME.quotedPrintable(Data("Hello=20World=\r\n!".utf8)), as: UTF8.self)
        guard qp == "Hello World!" else {
            throw MailError("Unexpected MIME.quotedPrintable output: '\(qp)'")
        }
        // Unpadded base64
        let b64 = String(decoding: MIME.base64(Data("V29venk".utf8)), as: UTF8.self)
        guard b64 == "Woozy" else {
            throw MailError("Unexpected MIME.base64 output: '\(b64)'")
        }
        return "RFC 2047, QP soft-break, unpadded Base64 ok"
    }

    check("OverlongLine truncation & literal marker") {
        var reader = OverlongLine()
        // Chunk 1: exceeds maxLength with no CRLF yet -> trims front while keeping trailing bytes.
        var buf = Data(repeating: UInt8(ascii: "A"), count: 120)
        guard reader.take(from: &buf, maxLength: 64) == nil, reader.truncated else {
            throw MailError("OverlongLine did not trim overlong partial chunk")
        }
        // Chunk 2: literal marker + CRLF arrives -> preserved intact at end of truncated line.
        buf.append(Data(" {4096}\r\n".utf8))
        guard let taken = reader.take(from: &buf, maxLength: 64) else {
            throw MailError("OverlongLine.take returned nil after CRLF arrived")
        }
        let tail = String(decoding: taken.line, as: UTF8.self)
        guard taken.truncated, tail.hasSuffix("{4096}"), buf.isEmpty else {
            throw MailError("OverlongLine failed to preserve literal marker: truncated=\(taken.truncated) tail='\(tail)'")
        }
        return "truncated=true, skipped=\(reader.skipped)B, preserved '{4096}'"
    }

    check("ProviderTable + IMAPAccounts + PasswordStore") {
        guard ProviderTable.isOAuthOnly(email: "ethan@gmail.com"),
              ProviderTable.isOAuthOnly(email: "ethan@outlook.com"),
              !ProviderTable.isOAuthOnly(email: "ethan@fastmail.com") else {
            throw MailError("ProviderTable.isOAuthOnly classification failed")
        }
        guard let fm = ProviderTable.lookup(email: "ethan@fastmail.com"), fm.isKnown, fm.imap.security == .tls else {
            throw MailError("ProviderTable.lookup failed for fastmail.com")
        }
        let imapHome = tempDir.appendingPathComponent("imap-home", isDirectory: true)
        let settings = IMAPAccountSettings(
            email: "ethan@fastmail.com",
            label: "Fastmail",
            colorIndex: 2,
            imap: fm.imap,
            smtp: fm.smtp
        )
        try IMAPAccounts.upsert(settings, home: imapHome)
        let rawText = try String(contentsOf: IMAPAccounts.file(home: imapHome), encoding: .utf8)
        guard !rawText.contains("\"password\"") else {
            throw MailError("accounts.json unexpectedly contained a password key")
        }
        let loaded = IMAPAccounts.load(home: imapHome)
        guard loaded.count == 1, loaded[0].email == "ethan@fastmail.com" else {
            throw MailError("IMAPAccounts.load returned \(loaded.count) accounts")
        }
        let pwStore = InMemoryPasswordStore()
        try pwStore.setPassword("app-secret-check", for: "Ethan@Fastmail.com")
        guard try pwStore.password(for: "ethan@fastmail.com") == "app-secret-check" else {
            throw MailError("InMemoryPasswordStore case-insensitive lookup failed")
        }
        try pwStore.removePassword(for: "ethan@fastmail.com")
        guard try pwStore.password(for: "ethan@fastmail.com") == nil else {
            throw MailError("InMemoryPasswordStore removePassword failed")
        }
        return "OAuth guard, Fastmail TLS, accounts.json & password store ok"
    }

    return results
}

// MARK: - Bridge Checks (Subprocess JSON-RPC 2.0 --demo round-trip)

private func locateBridgeExecutable() -> URL? {
    if let override = PlatformPaths.environmentValue("WOOZY_MAIL_BRIDGE_PATH"), !override.isEmpty {
        let url = URL(fileURLWithPath: override)
        if FileManager.default.fileExists(atPath: url.nativeFilePath) { return url }
    }
    #if os(Windows)
    let binaryName = "WoozyMailBridge.exe"
    #else
    let binaryName = "WoozyMailBridge"
    #endif
    let selfURL = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
    let sibling = selfURL.deletingLastPathComponent().appendingPathComponent(binaryName)
    if FileManager.default.fileExists(atPath: sibling.nativeFilePath) { return sibling }

    let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
    let relativeCandidates = [
        ".build/debug/\(binaryName)",
        ".build/x86_64-unknown-windows-msvc/debug/\(binaryName)",
        ".build/arm64-apple-macosx/debug/\(binaryName)",
        ".build/release/\(binaryName)",
        ".build/x86_64-unknown-windows-msvc/release/\(binaryName)",
        ".build/arm64-apple-macosx/release/\(binaryName)",
    ]
    for rel in relativeCandidates {
        let candidate = cwd.appendingPathComponent(rel)
        if FileManager.default.fileExists(atPath: candidate.nativeFilePath) { return candidate }
    }
    return nil
}

private func runBridgeChecks() -> [CheckOutcome] {
    var results: [CheckOutcome] = []

    guard let bridgeURL = locateBridgeExecutable() else {
        results.append(CheckOutcome(
            suite: "Bridge",
            name: "Locate WoozyMailBridge",
            passed: false,
            detail: "Could not find sibling WoozyMailBridge binary; build WoozyMailBridge first or set WOOZY_MAIL_BRIDGE_PATH"
        ))
        return results
    }

    let requests: [(id: Int, method: String, params: [String: Any])] = [
        (1, "system.hello", ["clientVersion": "check-1.0"]),
        (2, "system.ping", [:]),
        (3, "mail.snapshot", [:]),
        (4, "calendar.snapshot", [:]),
        (5, "tasks.parseQuickAdd", ["text": "Review specs tomorrow 3pm"]),
        (6, "projects.flowLayout", ["projectId": 1, "availableWidth": 960, "axis": "horizontal"]),
        (7, "settings.get", [:]),
        (8, "mail.delete", ["threadKey": "demo-any"]),
        (9, "mail.trash", ["threadKey": "demo-any"]),
        (10, "accounts.gmail.listNative", [:]),
        (11, "ai.connections.presets", [:]),
        (12, "ai.connections.list", [:]),
        (13, "ai.routing.get", [:]),
        (14, "ai.health.get", [:]),
        (15, "ai.subscriptions.detect", [:]),
        (16, "service.state", [:]),
        (17, "writing.rewrite", ["text": "Hi Maya,\n\nI will check the deck later today and send detailed notes.\n\nCheers,\nAlex C", "tone": "direct-crisp"]),
        (18, "mail.brief", ["threadKey": "studio@woozy.example/promo-saas"]),
    ]

    do {
        let proc = Process()
        proc.executableURL = bridgeURL
        proc.arguments = ["--demo"]

        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        proc.standardInput = stdinPipe
        proc.standardOutput = stdoutPipe
        proc.standardError = stderrPipe

        try proc.run()

        // Close parent's copies of child-side pipe ends so EOF arrives promptly when the child exits.
        try? stdoutPipe.fileHandleForWriting.close()
        try? stderrPipe.fileHandleForWriting.close()
        try? stdinPipe.fileHandleForReading.close()

        // Drain stderr asynchronously so the child can never block on a full stderr buffer.
        let stderrQueue = DispatchQueue(label: "woozy-mail.check.stderr")
        var stderrData = Data()
        let stderrGroup = DispatchGroup()
        stderrGroup.enter()
        stderrQueue.async {
            stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            stderrGroup.leave()
        }

        // Write all NDJSON requests and close stdin so the daemon completes every request and shuts down cleanly.
        var outbound = Data()
        for req in requests {
            let payload: [String: Any] = [
                "jsonrpc": "2.0",
                "id": req.id,
                "method": req.method,
                "params": req.params,
            ]
            let line = try JSONSerialization.data(withJSONObject: payload, options: [])
            outbound.append(line)
            outbound.append(0x0A)
        }
        try stdinPipe.fileHandleForWriting.write(contentsOf: outbound)
        try stdinPipe.fileHandleForWriting.close()

        let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        stderrGroup.wait()

        guard proc.terminationStatus == 0 else {
            let errText = String(decoding: stderrData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            results.append(CheckOutcome(
                suite: "Bridge",
                name: "JSON-RPC demo process exit",
                passed: false,
                detail: "Exited with status \(proc.terminationStatus): \(errText.prefix(200))"
            ))
            return results
        }

        let lines = stdoutData.split(separator: 0x0A).map { raw -> Data in
            var d = Data(raw)
            if d.last == 0x0D { d.removeLast() }
            return d
        }.filter { !$0.isEmpty }

        var responsesByID: [Int: [String: Any]] = [:]
        for (idx, line) in lines.enumerated() {
            guard let obj = try JSONSerialization.jsonObject(with: line) as? [String: Any],
                  (obj["jsonrpc"] as? String) == "2.0" else {
                results.append(CheckOutcome(
                    suite: "Bridge",
                    name: "Stdout NDJSON framing",
                    passed: false,
                    detail: "Non-JSON-RPC line #\(idx + 1) on stdout"
                ))
                return results
            }
            if let id = obj["id"] as? Int {
                responsesByID[id] = obj
            }
        }

        func verify(_ id: Int, _ label: String, _ checkResult: ([String: Any]) throws -> String) {
            guard let resp = responsesByID[id] else {
                results.append(CheckOutcome(suite: "Bridge", name: label, passed: false, detail: "Missing response for id \(id)"))
                return
            }
            do {
                let detail = try checkResult(resp)
                results.append(CheckOutcome(suite: "Bridge", name: label, passed: true, detail: detail))
            } catch {
                results.append(CheckOutcome(suite: "Bridge", name: label, passed: false, detail: error.localizedDescription))
            }
        }

        verify(1, "system.hello + ping") { resp in
            guard let res = resp["result"] as? [String: Any],
                  (res["mode"] as? String) == "demo",
                  let proto = res["protocolVersion"] as? String else {
                throw MailError("Invalid system.hello result")
            }
            guard let ping = responsesByID[2]?["result"] as? [String: Any],
                  (ping["pong"] as? Bool) == true else {
                throw MailError("system.ping did not return pong: true")
            }
            return "mode=demo protocol=\(proto) pong=true"
        }

        verify(3, "mail.snapshot (--demo)") { resp in
            guard let res = resp["result"] as? [String: Any],
                  let rows = res["rows"] as? [[String: Any]],
                  let accounts = res["accounts"] as? [[String: Any]],
                  rows.count >= 12, accounts.count >= 3 else {
                throw MailError("Expected >=12 demo rows and >=3 accounts")
            }
            return "\(rows.count) inbox rows across \(accounts.count) accounts"
        }

        verify(4, "calendar.snapshot + quickAdd") { resp in
            guard let res = resp["result"] as? [String: Any],
                  let events = res["events"] as? [[String: Any]],
                  !events.isEmpty else {
                throw MailError("Expected demo calendar events")
            }
            guard let parsed = responsesByID[5]?["result"] as? [String: Any],
                  (parsed["dueDate"] as? String) != nil,
                  (parsed["dueTime"] as? String) == "15:00" else {
                throw MailError("tasks.parseQuickAdd did not extract date + 15:00")
            }
            return "\(events.count) events, quickAdd time=15:00"
        }

        verify(6, "projects.flowLayout + settings + safety") { resp in
            guard let res = resp["result"] as? [String: Any],
                  let cols = res["columns"] as? [Any], !cols.isEmpty,
                  let cards = res["cards"] as? [Any], !cards.isEmpty,
                  res["doneCount"] as? Int != nil,
                  res["canStartCount"] as? Int != nil,
                  let geom = res["geometry"] as? [String: Any],
                  let frames = geom["frames"] as? [String: Any], !frames.isEmpty,
                  let rects = geom["cardRects"] as? [String: Any], !rects.isEmpty,
                  let paths = geom["linkPaths"] as? [Any], !paths.isEmpty,
                  let levelStart = geom["levelStart"] as? [Any], !levelStart.isEmpty,
                  let levelEnd = geom["levelEnd"] as? [Any], !levelEnd.isEmpty else {
                throw MailError("projects.flowLayout missing required cards/frames/levelStart/levelEnd/linkPaths fields")
            }
            guard let settings = responsesByID[7]?["result"] as? [String: Any],
                  let prefs = settings["preferences"] as? [String: Any],
                  prefs.count >= 55,
                  let ui = settings["ui"] as? [String: Any],
                  (ui["homeShown"] as? Bool) == true else {
                throw MailError("settings.get missing 55 prefs or ui.homeShown != true")
            }
            guard let delErr = responsesByID[8]?["error"] as? [String: Any],
                  (delErr["code"] as? Int) == -32022,
                  let trashErr = responsesByID[9]?["error"] as? [String: Any],
                  (trashErr["code"] as? Int) == -32022 else {
                throw MailError("mail.delete/mail.trash was not refused with SAFETY_VIOLATION (-32022)")
            }
            return "\(cols.count) cols, \(frames.count) frames, \(paths.count) wires, \(prefs.count) prefs, delete+trash blocked"
        }

        verify(10, "v0.14.3 OAuth + AI + guardrails") { resp in
            guard let nativeRes = resp["result"] as? [String: Any],
                  let emails = nativeRes["signedInEmails"] as? [String], !emails.isEmpty else {
                throw MailError("accounts.gmail.listNative missing demo native Google emails")
            }
            guard let presetsRes = responsesByID[11]?["result"] as? [String: Any],
                  let presets = presetsRes["presets"] as? [[String: Any]],
                  presets.contains(where: { ($0["id"] as? String) == "jev" }),
                  presets.contains(where: { ($0["id"] as? String) == "groq" }),
                  presets.contains(where: { ($0["id"] as? String) == "lm-studio" }) else {
                throw MailError("ai.connections.presets missing jev/groq/lm-studio")
            }
            guard let connsRes = responsesByID[12]?["result"] as? [String: Any],
                  let conns = connsRes["connections"] as? [[String: Any]], !conns.isEmpty else {
                throw MailError("ai.connections.list returned empty connections")
            }
            guard let routingRes = responsesByID[13]?["result"] as? [String: Any],
                  let builtIn = routingRes["builtInLabels"] as? [[String: Any]], builtIn.count == 8 else {
                throw MailError("ai.routing.get missing 8 built-in smart labels")
            }
            guard let healthRes = responsesByID[14]?["result"] as? [String: Any],
                  let broken = healthRes["brokenCount"] as? Int, broken == 0 else {
                throw MailError("ai.health.get expected brokenCount=0 in standard demo")
            }
            guard let subsRes = responsesByID[15]?["result"] as? [String: Any],
                  let subs = subsRes["subscriptions"] as? [[String: Any]], subs.count == 3 else {
                throw MailError("ai.subscriptions.detect expected 3 subscription providers")
            }
            guard let stateRes = responsesByID[16]?["result"] as? [String: Any],
                  (stateRes["appVersion"] as? String) == "0.14.3",
                  stateRes["ftue"] as? [String: Any] != nil else {
                throw MailError("service.state missing appVersion 0.14.3 or ftue")
            }
            guard let rewriteRes = responsesByID[17]?["result"] as? [String: Any],
                  let rewritten = rewriteRes["text"] as? String, !rewritten.isEmpty else {
                throw MailError("writing.rewrite returned empty text")
            }
            guard let briefRes = responsesByID[18]?["result"] as? [String: Any],
                  (briefRes["autoSortGroup"] as? String) == "bulk",
                  let briefObj = briefRes["brief"] as? [String: Any],
                  (briefObj["kind"] as? String) == "fyi" else {
                throw MailError("mail.brief promo auto-fold guardrail did not clamp promo-saas to fyi/bulk")
            }
            return "\(emails.count) native Google, \(presets.count) AI presets, \(subs.count) subs, promo guardrail ok"
        }
    } catch {
        results.append(CheckOutcome(
            suite: "Bridge",
            name: "Subprocess JSON-RPC round-trip",
            passed: false,
            detail: error.localizedDescription
        ))
    }

    return results
}

// MARK: - Output Formatting & Entry Point

private func printReport(_ outcomes: [CheckOutcome]) {
    let header = "WoozyMailCheck — Cross-Platform Backend Verification"
    print(header)
    print(String(repeating: "=", count: header.count))
    for item in outcomes {
        let badge = item.passed ? "PASS" : "FAIL"
        let suite = item.suite.padding(toLength: 9, withPad: " ", startingAt: 0)
        let name = item.name.padding(toLength: 38, withPad: " ", startingAt: 0)
        print("[\(badge)] \(suite) \(name) \(item.detail)")
    }
    let passedCount = outcomes.filter(\.passed).count
    print(String(repeating: "-", count: header.count))
    print("Summary: \(passedCount)/\(outcomes.count) checks passed")
}

let semaphore = DispatchSemaphore(value: 0)
var exitStatus: Int32 = 1

Task {
    // `--bench` times the mail service on a made-up mailbox instead of checking it (see Bench.swift).
    if CommandLine.arguments.contains("--bench") {
        exitStatus = await runBench(arguments: CommandLine.arguments)
        semaphore.signal()
        return
    }
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("woozy-mail-check-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    var all: [CheckOutcome] = []
    all.append(contentsOf: runCoreChecks(tempDir: tempDir))
    all.append(contentsOf: await runServiceChecks(tempDir: tempDir))
    all.append(contentsOf: runTodoCoreChecks(tempDir: tempDir))
    all.append(contentsOf: runIMAPChecks(tempDir: tempDir))
    all.append(contentsOf: runBridgeChecks())

    printReport(all)
    exitStatus = all.allSatisfy(\.passed) ? 0 : 1
    semaphore.signal()
}

semaphore.wait()
exit(exitStatus)
