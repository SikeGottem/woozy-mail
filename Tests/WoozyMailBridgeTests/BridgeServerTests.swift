// Unit tests covering WoozyMailBridge JSON-RPC 2.0 framing, --demo mail/calendar/tasks/projects/settings/profile round-trips, safety invariants, FlowLayout geometry, and on-disk persistence.
import Foundation
import Testing
@testable import WoozyMailBridge
import WoozyMailCalendar
import WoozyMailCore
import WoozyTodoCore

// MARK: - Helpers

private actor NotificationCollector {
    private var items: [RPCNotification] = []
    func append(_ note: RPCNotification) { items.append(note) }
    func all() -> [RPCNotification] { items }
}

private func makeDemoServer(scenario: String = "standard", collector: NotificationCollector? = nil) async -> BridgeServer {
    let server = BridgeServer(config: BridgeConfig(isDemo: true, demoScenario: scenario)) { note in
        if let collector {
            Task { await collector.append(note) }
        }
    }
    await server.start()
    return server
}

private func rpc(_ server: BridgeServer, id: Int = 1, _ method: String, _ params: [String: AnyCodable]? = nil) async -> RPCResponse {
    let request = RPCRequest(
        jsonrpc: "2.0",
        id: .int(id),
        method: method,
        params: params.map { .object($0) }
    )
    return await server.handle(request)
}

// MARK: - JSON-RPC 2.0 Framing Tests

@Suite("JSON-RPC 2.0 Framing")
struct JSONRPCFramingTests {
    @Test func parsesValidRequestAndStripsWindowsCRLF() {
        let line = Data("{\"jsonrpc\":\"2.0\",\"id\":7,\"method\":\"system.ping\",\"params\":{}}\r\n".utf8)
        switch JSONRPCFrameProcessor.parseLine(line) {
        case .request(let req):
            #expect(req.id == .int(7))
            #expect(req.method == "system.ping")
        default:
            Issue.record("Expected valid request")
        }
    }

    @Test func rejectsMalformedJSONWithParseError() {
        let line = Data("{not valid json\n".utf8)
        switch JSONRPCFrameProcessor.parseLine(line) {
        case .errorResponse(let resp):
            #expect(resp.error?.code == RPCErrorCode.parseError)
            #expect(resp.id == nil)
        default:
            Issue.record("Expected parse error response")
        }
    }

    @Test func rejectsBatchArrayRequests() {
        let line = Data("[{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"system.ping\"}]\n".utf8)
        switch JSONRPCFrameProcessor.parseLine(line) {
        case .errorResponse(let resp):
            #expect(resp.error?.code == RPCErrorCode.invalidRequest)
        default:
            Issue.record("Expected invalidRequest for batch array")
        }
    }

    @Test func rejectsInvalidVersionOrMissingMethod() {
        let line = Data("{\"jsonrpc\":\"1.0\",\"id\":\"abc\",\"method\":\"system.ping\"}".utf8)
        switch JSONRPCFrameProcessor.parseLine(line) {
        case .errorResponse(let resp):
            #expect(resp.error?.code == RPCErrorCode.invalidRequest)
            #expect(resp.id == .string("abc"))
        default:
            Issue.record("Expected invalidRequest for jsonrpc 1.0")
        }
    }

    @Test func parsesCancelRequestNotification() {
        let line = Data("{\"jsonrpc\":\"2.0\",\"method\":\"$/cancelRequest\",\"params\":{\"id\":42}}".utf8)
        switch JSONRPCFrameProcessor.parseLine(line) {
        case .cancelRequest(let id):
            #expect(id == .int(42))
        default:
            Issue.record("Expected cancelRequest for id 42")
        }
    }

    @Test func rejectsOversizedFrameOver16MiB() {
        let oversized = Data(repeating: UInt8(ascii: "x"), count: maxJSONRPCFrameBytes + 1)
        switch JSONRPCFrameProcessor.parseLine(oversized) {
        case .errorResponse(let resp):
            #expect(resp.error?.code == RPCErrorCode.invalidRequest)
        default:
            Issue.record("Expected invalidRequest for >16MiB frame")
        }
    }

    @Test func processLineEndToEndUnknownMethodReturnsMethodNotFound() async throws {
        let server = await makeDemoServer()
        defer { Task { await server.shutdown() } }
        let raw = Data("{\"jsonrpc\":\"2.0\",\"id\":99,\"method\":\"does.not.exist\"}\r\n".utf8)
        let out = try #require(await JSONRPCFrameProcessor.processLine(raw, server: server))
        #expect(out.last == 0x0A)
        let decoded = try BridgeCodec.decoder.decode(RPCResponse.self, from: out)
        #expect(decoded.id == .int(99))
        #expect(decoded.error?.code == RPCErrorCode.methodNotFound)
    }

    @Test func cliParserHandlesAllFlags() {
        let parsed = BridgeCLIOptions.parse([
            "WoozyMailBridge", "--demo", "--demo-scenario", "quiet",
            "--home", "/tmp/woozy-test-home", "--todo-db", "/tmp/woozy.db", "--log-level", "DEBUG",
        ])
        #expect(parsed.config.isDemo == true)
        #expect(parsed.config.demoScenario == "quiet")
        #expect(parsed.config.homeDir.path == "/tmp/woozy-test-home")
        #expect(parsed.config.todoDBPath?.path == "/tmp/woozy.db")
        #expect(parsed.config.logLevel == "debug")
    }
}

// MARK: - System, Home & Mail Demo Round-Trips

@Suite("Mail & System RPCs (--demo)")
struct BridgeMailTests {
    @Test func systemHelloPingStatusAndHomeSnapshot() async throws {
        let server = await makeDemoServer()
        let hello = await rpc(server, "system.hello", ["clientVersion": "1.0.0"])
        #expect(hello.error == nil)
        #expect(hello.result?["mode"]?.stringValue == "demo")
        #expect(hello.result?["protocolVersion"]?.stringValue == BridgeConfig.protocolVersion)

        let ping = await rpc(server, "system.ping")
        #expect(ping.result?["pong"]?.boolValue == true)

        let status = await rpc(server, "system.status")
        #expect(status.error == nil)
        #expect(status.result?["mode"]?.stringValue == "demo")

        let home = await rpc(server, "home.snapshot")
        #expect(home.error == nil)
        #expect(home.result?["sentence"]?.stringValue != nil)
        #expect(home.result?["cards"]?.arrayValue != nil)
        #expect(home.result?["events"]?.arrayValue != nil)
        #expect(home.result?["todos"]?.arrayValue != nil)
        await server.shutdown()
    }

    @Test func mailSnapshotContainsMultiProviderDemoInboxAndThreadSanitization() async throws {
        let server = await makeDemoServer()
        let snap = await rpc(server, "mail.snapshot")
        #expect(snap.error == nil)
        let rows = try #require(snap.result?["rows"]?.arrayValue)
        let accounts = try #require(snap.result?["accounts"]?.arrayValue)
        #expect(rows.count >= 12)
        #expect(accounts.count >= 3)

        // Confirm Gmail, Outlook, and IMAP are all represented in the demo inbox.
        let kinds = Set(accounts.compactMap { $0["kind"]?.stringValue })
        #expect(kinds.contains("gmail"))
        #expect(kinds.contains("outlook"))
        #expect(kinds.contains("imap"))

        // Fetch thread detail with loadRemoteImages: false and verify sanitizer strips remote image URLs.
        let firstKey = try #require(rows.first?["thread"]?["key"]?.stringValue)
        let detail = await rpc(server, "mail.thread", ["threadKey": .string(firstKey), "loadRemoteImages": false])
        #expect(detail.error == nil)
        #expect(detail.result?["row"]?["thread"]?["key"]?.stringValue == firstKey)
        let htmlMap = detail.result?["messagesHtml"]?.objectValue ?? [:]
        for (_, htmlEntry) in htmlMap {
            let html = htmlEntry["sanitizedHtml"]?.stringValue ?? ""
            #expect(!html.lowercased().contains("<script"))
        }
        await server.shutdown()
    }

    @Test func mailArchiveUnarchiveReadUnreadStarSnoozeHandledAndDeleteRefusal() async throws {
        let server = await makeDemoServer()
        let initial = await rpc(server, "mail.snapshot")
        let initialRows = try #require(initial.result?["rows"]?.arrayValue)
        let targetKey = try #require(initialRows.first?["thread"]?["key"]?.stringValue)

        // CONTRACT.md: Never delete mail!
        let delResp = await rpc(server, "mail.delete", ["threadKey": .string(targetKey)])
        #expect(delResp.error?.code == RPCErrorCode.safetyViolation)

        // Star + unread + read
        let starOn = await rpc(server, "mail.setStarred", ["threadKey": .string(targetKey), "starred": true])
        #expect(starOn.error == nil)
        let unread = await rpc(server, "mail.markUnread", ["threadKey": .string(targetKey)])
        #expect(unread.error == nil)
        let read = await rpc(server, "mail.markRead", ["threadKey": .string(targetKey)])
        #expect(read.error == nil)

        // Mark handled
        let handled = await rpc(server, "mail.markHandled", ["threadKey": .string(targetKey), "handled": true])
        #expect(handled.error == nil)

        // Snooze + unsnooze
        let futureISO = BridgeDates.format(Date().addingTimeInterval(3600 * 24))
        let snooze = await rpc(server, "mail.snooze", ["threadKey": .string(targetKey), "until": .string(futureISO)])
        #expect(snooze.error == nil)
        let afterSnooze = await rpc(server, "mail.snapshot")
        let snoozedKeys = (afterSnooze.result?["snoozed"]?.arrayValue ?? []).compactMap { $0["thread"]?["key"]?.stringValue }
        #expect(snoozedKeys.contains(targetKey))
        let unsnooze = await rpc(server, "mail.unsnooze", ["threadKey": .string(targetKey)])
        #expect(unsnooze.error == nil)

        // Archive + unarchive (undo)
        let arch = await rpc(server, "mail.archive", ["threadKey": .string(targetKey)])
        #expect(arch.error == nil)
        let afterArch = await rpc(server, "mail.snapshot")
        let inboxKeysAfterArch = (afterArch.result?["rows"]?.arrayValue ?? []).compactMap { $0["thread"]?["key"]?.stringValue }
        #expect(!inboxKeysAfterArch.contains(targetKey))

        let unarch = await rpc(server, "mail.unarchive", ["threadKey": .string(targetKey)])
        #expect(unarch.error == nil)
        let afterUnarch = await rpc(server, "mail.snapshot")
        let inboxKeysAfterUnarch = (afterUnarch.result?["rows"]?.arrayValue ?? []).compactMap { $0["thread"]?["key"]?.stringValue }
        #expect(inboxKeysAfterUnarch.contains(targetKey))

        await server.shutdown()
    }

    @Test func mailDraftAdjustSendSafetyAndAttachmentCheck() async throws {
        let server = await makeDemoServer()
        let snap = await rpc(server, "mail.snapshot")
        let rows = try #require(snap.result?["rows"]?.arrayValue)
        let targetKey = try #require(rows.first?["thread"]?["key"]?.stringValue)

        let drafted = await rpc(server, "mail.draftReply", [
            "threadKey": .string(targetKey),
            "direction": "Confirm Thursday 2pm works",
        ])
        #expect(drafted.error == nil)
        let draftBody = try #require(drafted.result?["draft"]?.stringValue)
        #expect(!draftBody.isEmpty)

        let adjusted = await rpc(server, "mail.adjustDraft", [
            "threadKey": .string(targetKey),
            "draft": .string(draftBody),
            "instruction": "make it shorter",
        ])
        #expect(adjusted.error == nil)
        #expect((adjusted.result?["draft"]?.stringValue?.isEmpty) == false)

        // Mentioning "attached" without attachments triggers MISSING_ATTACHMENT_CHECK (-32013) unless skipAttachmentCheck is true.
        let blocked = await rpc(server, "mail.sendReply", [
            "threadKey": .string(targetKey),
            "body": "Please see the attached PDF.",
            "replyAll": false,
        ])
        #expect(blocked.error?.code == RPCErrorCode.missingAttachmentCheck)

        // Passing skipAttachmentCheck: true proceeds cleanly.
        let sent = await rpc(server, "mail.sendReply", [
            "threadKey": .string(targetKey),
            "body": "Please see the attached PDF.",
            "replyAll": false,
            "skipAttachmentCheck": true,
        ])
        #expect(sent.error == nil)
        #expect(sent.result?["sent"]?.boolValue == true)

        // Send a brand-new email.
        let accounts = try #require(snap.result?["accounts"]?.arrayValue)
        let fromAccountID = try #require(accounts.first?["id"]?.stringValue)
        let sentNew = await rpc(server, "mail.sendNew", [
            "accountId": .string(fromAccountID),
            "to": .array([.string("sam@northfield.test")]),
            "subject": "Quick check-in",
            "body": "Hey Sam, all clear for tomorrow.",
        ])
        #expect(sentNew.error == nil)
        #expect(sentNew.result?["sent"]?.boolValue == true)
        await server.shutdown()
    }

    @Test func mailSearchProgressiveEmitsBatches() async throws {
        let collector = NotificationCollector()
        let server = await makeDemoServer(collector: collector)
        let res = await rpc(server, "mail.search", [
            "query": "invoice",
            "limit": 20,
            "progressive": true,
            "searchId": "srch-1",
        ])
        #expect(res.error == nil)
        // Give notification delivery task a moment to record.
        try await Task.sleep(nanoseconds: 50_000_000)
        let notes = await collector.all()
        #expect(notes.contains { $0.method == "mail.searchBatch" })
        await server.shutdown()
    }

    @Test func mailDraftsAndScheduledSendsRoundTrip() async throws {
        let server = await makeDemoServer()
        let snap = await rpc(server, "mail.snapshot")
        let fromAccountID = try #require(snap.result?["accounts"]?.arrayValue?.first?["id"]?.stringValue)

        // Save, list, and delete newEmail draft
        let saved = await rpc(server, "mail.drafts.save", [
            "kind": "newEmail",
            "newEmail": .object([
                "accountId": .string(fromAccountID),
                "to": "alice@example.com",
                "subject": "Draft spec",
                "body": "Working through the spec notes.",
            ]),
        ])
        #expect(saved.error == nil)
        #expect(saved.result?["saved"]?.boolValue == true)

        let listed = await rpc(server, "mail.drafts.list")
        #expect(listed.error == nil)
        #expect(listed.result?["drafts"]?["newEmail"]?["subject"]?.stringValue == "Draft spec")

        let deleted = await rpc(server, "mail.drafts.delete", ["kind": "newEmail"])
        #expect(deleted.error == nil)
        #expect(deleted.result?["deleted"]?.boolValue == true)

        // Create, list, update, and cancel (restoreToDraft) a scheduled send
        let sendAt = BridgeDates.format(Date().addingTimeInterval(7200))
        let created = await rpc(server, "mail.scheduled.create", [
            "accountId": .string(fromAccountID),
            "to": .array([.string("bob@example.com")]),
            "subject": "Morning follow-up",
            "body": "Checking in on the review.",
            "sendAt": .string(sendAt),
        ])
        #expect(created.error == nil)
        let schedID = try #require(created.result?["item"]?["id"]?.stringValue)

        let schedList = await rpc(server, "mail.scheduled.list")
        #expect((schedList.result?["items"]?.arrayValue ?? []).contains { $0["id"]?.stringValue == schedID })

        let laterAt = BridgeDates.format(Date().addingTimeInterval(10_800))
        let updated = await rpc(server, "mail.scheduled.update", [
            "id": .string(schedID),
            "sendAt": .string(laterAt),
        ])
        #expect(updated.error == nil)

        let cancelled = await rpc(server, "mail.scheduled.cancel", [
            "id": .string(schedID),
            "restoreToDraft": true,
        ])
        #expect(cancelled.error == nil)
        #expect(cancelled.result?["restoredDraft"] != nil)
        await server.shutdown()
    }

    @Test func accountsSecurityGuardsRejectOAuthOnlyAndPlaintextIMAP() async throws {
        let server = await makeDemoServer()
        let oauthRejected = await rpc(server, "accounts.testImap", [
            "email": "ethan@gmail.com",
            "password": "secret-never-logged",
        ])
        #expect(oauthRejected.error?.code == RPCErrorCode.oauthRequired)
        #expect(!(oauthRejected.error?.message.contains("secret-never-logged") ?? false))

        let guessedNeedsConfirm = await rpc(server, "accounts.testImap", [
            "email": "ethan@custom-domain-example.org",
            "password": "secret-never-logged",
            "confirmedGuessedServers": false,
        ])
        #expect(guessedNeedsConfirm.error?.code == RPCErrorCode.guessedServersUnconfirmed)

        let plaintextRejected = await rpc(server, "accounts.testImap", [
            "email": "ethan@fastmail.com",
            "password": "secret-never-logged",
            "imap": .object(["host": "imap.fastmail.com", "port": 143, "security": "none", "username": "ethan@fastmail.com"]),
            "smtp": .object(["host": "smtp.fastmail.com", "port": 465, "security": "tls", "username": "ethan@fastmail.com"]),
        ])
        #expect(plaintextRejected.error?.code == RPCErrorCode.safetyViolation)
        await server.shutdown()
    }
}

// MARK: - Calendar, Tasks & Projects Round-Trips

@Suite("Calendar, Tasks & Projects RPCs (--demo)")
struct BridgeCalendarTasksProjectsTests {
    @Test func calendarSnapshotCRUDFreeTimesAndGuestSafetyGuard() async throws {
        let server = await makeDemoServer()
        let snap = await rpc(server, "calendar.snapshot")
        #expect(snap.error == nil)
        let calendars = try #require(snap.result?["calendars"]?.arrayValue)
        let events = try #require(snap.result?["events"]?.arrayValue)
        #expect(calendars.count >= 2)
        #expect(!events.isEmpty)

        let writableCal = try #require(calendars.first { $0["canEdit"]?.boolValue == true })
        let calID = try #require(writableCal["id"]?.stringValue)

        let start = Date().addingTimeInterval(3600 * 6)
        let end = start.addingTimeInterval(3600)
        let created = await rpc(server, "calendar.createEvent", [
            "calendarId": .string(calID),
            "draft": .object([
                "title": "Bridge Integration Review",
                "start": .string(BridgeDates.format(start)),
                "end": .string(BridgeDates.format(end)),
                "isAllDay": false,
            ]),
        ])
        #expect(created.error == nil)
        let createdID = try #require(created.result?["event"]?["id"]?.stringValue)

        let updated = await rpc(server, "calendar.updateEvent", [
            "eventId": .string(createdID),
            "draft": .object([
                "title": "Bridge Integration Review (Updated)",
                "start": .string(BridgeDates.format(start)),
                "end": .string(BridgeDates.format(end)),
                "isAllDay": false,
            ]),
        ])
        #expect(updated.error == nil)
        #expect(updated.result?["event"]?["title"]?.stringValue == "Bridge Integration Review (Updated)")

        let free = await rpc(server, "calendar.freeTimes", ["durationMinutes": 45, "days": 5])
        #expect(free.error == nil)
        #expect(free.result?["slots"]?.arrayValue != nil)

        // Updating an event with guests must be refused (-32018) so guests are never emailed by edits.
        if let guestEvent = events.first(where: { ($0["guestCount"]?.intValue ?? 0) > 0 }),
           let geID = guestEvent["id"]?.stringValue {
            let refused = await rpc(server, "calendar.updateEvent", [
                "eventId": .string(geID),
                "draft": .object([
                    "title": "Should be refused",
                    "start": .string(BridgeDates.format(start)),
                    "end": .string(BridgeDates.format(end)),
                    "isAllDay": false,
                ]),
            ])
            #expect(refused.error?.code == RPCErrorCode.cannotEditGuestEvent)
        }

        // Delete the personal event we created.
        let deleted = await rpc(server, "calendar.deleteEvent", [
            "eventId": .string(createdID),
        ])
        #expect(deleted.error == nil)
        await server.shutdown()
    }

    @Test func tasksQuickAddCompleteUndoDeleteGuardAndStickyMerge() async throws {
        let server = await makeDemoServer()

        // Parse quick add using real WoozyTodoCore.parseDueText
        let parsed = await rpc(server, "tasks.parseQuickAdd", ["text": "Book dentist tomorrow 10am"])
        #expect(parsed.error == nil)
        #expect(parsed.result?["dueDate"]?.stringValue != nil)
        #expect(parsed.result?["dueTime"]?.stringValue == "10:00")

        // Add task
        let added = await rpc(server, "tasks.add", [
            "title": "Test bridge task roundtrip",
            "section": "today",
        ])
        #expect(added.error == nil)
        let taskID = try #require(added.result?["task"]?["id"]?.intValue)

        // Complete + undo + uncomplete
        let completed = await rpc(server, "tasks.complete", ["taskId": .int(taskID)])
        #expect(completed.error == nil)
        let changeID = try #require(completed.result?["changeId"]?.stringValue)

        let undone = await rpc(server, "tasks.undo", ["changeId": .string(changeID)])
        #expect(undone.error == nil)

        // Delete requires explicit confirmSoftArchive: true
        let deleteBlocked = await rpc(server, "tasks.delete", ["taskId": .int(taskID)])
        #expect(deleteBlocked.error?.code == RPCErrorCode.safetyViolation)

        let deleteConfirmed = await rpc(server, "tasks.delete", [
            "taskId": .int(taskID),
            "confirmSoftArchive": true,
        ])
        #expect(deleteConfirmed.error == nil)

        // Sticky note get + save round-trip
        let sticky1 = await rpc(server, "tasks.sticky.get")
        #expect(sticky1.error == nil)
        let baseText = sticky1.result?["content"]?.stringValue ?? ""
        let savedSticky = await rpc(server, "tasks.sticky.save", [
            "base": .string(baseText),
            "content": .string(baseText + "\n- Verify Windows Electron shell"),
        ])
        #expect(savedSticky.error == nil)
        #expect(savedSticky.result?["mergedContent"]?.stringValue?.contains("Verify Windows Electron shell") == true)
        await server.shutdown()
    }

    @Test func projectsFlowLayoutUsesRealFlowLayoutAndRejectsDependencyLoops() async throws {
        let server = await makeDemoServer()
        let snap = await rpc(server, "projects.snapshot")
        #expect(snap.error == nil)
        let projects = try #require(snap.result?["projects"]?.arrayValue)
        #expect(projects.count >= 3)

        let firstProjectID = try #require(projects.first?["id"]?.intValue)
        let layoutResp = await rpc(server, "projects.flowLayout", [
            "projectId": .int(firstProjectID),
            "availableWidth": 1024,
            "axis": "horizontal",
        ])
        #expect(layoutResp.error == nil)
        let columns = try #require(layoutResp.result?["columns"]?.arrayValue)
        let nodes = try #require(layoutResp.result?["nodes"]?.arrayValue)
        let geometry = try #require(layoutResp.result?["geometry"]?.objectValue)
        let cardRects = try #require(geometry["cardRects"]?.objectValue)
        let linkPaths = try #require(geometry["linkPaths"]?.arrayValue)
        #expect(!columns.isEmpty)
        #expect(!nodes.isEmpty)
        #expect(!cardRects.isEmpty)
        #expect(!linkPaths.isEmpty)
        #expect((geometry["width"]?.doubleValue ?? 0) > 0)
        #expect((geometry["height"]?.doubleValue ?? 0) > 0)

        // Create a project, add two steps, move step2 after step1, then try creating a loop (refused -32019).
        let proj = await rpc(server, "projects.create", ["name": "Loop Test Project"])
        #expect(proj.error == nil)
        let pid = try #require(proj.result?["project"]?["id"]?.intValue)

        let s1 = await rpc(server, "projects.addStep", ["projectId": .int(pid), "title": "First step"])
        let s1ID = try #require(s1.result?["step"]?["id"]?.intValue)
        let s2 = await rpc(server, "projects.addStep", ["projectId": .int(pid), "title": "Second step", "after": .array([.int(s1ID)])])
        let s2ID = try #require(s2.result?["step"]?["id"]?.intValue)

        let labelResp = await rpc(server, "projects.setStepLabel", ["stepId": .int(s1ID), "label": "Hardware"])
        #expect(labelResp.error == nil)

        let dueResp = await rpc(server, "projects.setStepDue", ["stepId": .int(s2ID), "day": "2026-12-20"])
        #expect(dueResp.error == nil)

        // Trying to move s1 after s2 creates a cycle and must return STEP_MOVE_REFUSED (-32019).
        let loopRefused = await rpc(server, "projects.moveStep", [
            "projectId": .int(pid),
            "stepId": .int(s1ID),
            "afterStepId": .int(s2ID),
        ])
        #expect(loopRefused.error?.code == RPCErrorCode.stepMoveRefused)
        await server.shutdown()
    }
}

// MARK: - Settings & Persistence Tests

@Suite("Settings, Profile & Disk Persistence")
struct BridgeSettingsTests {
    @Test func settingsValidationIsAtomicAndResetTabRestoresDefaults() async throws {
        let server = await makeDemoServer()
        let initial = await rpc(server, "settings.get")
        #expect(initial.error == nil)
        let prefs = try #require(initial.result?["preferences"]?.objectValue)
        #expect(prefs.count >= 50)

        // Atomic rejection: one valid preference + one invalid preference must leave the valid one untouched.
        let bad = await rpc(server, "settings.update", [
            "preferences": .object([
                "refreshSeconds": 300,
                "mailDensity": "not-a-valid-density",
            ]),
            "appearance": .object(["theme": "dusk"]),
        ])
        #expect(bad.error?.code == RPCErrorCode.invalidParams)
        let afterBad = await rpc(server, "settings.get")
        #expect(afterBad.result?["appearance"]?["theme"]?.stringValue != "dusk")

        // Valid update + resetTab("appearance")
        let good = await rpc(server, "settings.update", [
            "preferences": .object(["refreshSeconds": 300]),
            "appearance": .object(["theme": "dusk"]),
        ])
        #expect(good.error == nil)
        #expect(good.result?["appearance"]?["theme"]?.stringValue == "dusk")
        #expect(good.result?["preferences"]?["refreshSeconds"]?.intValue == 300)

        let reset = await rpc(server, "settings.resetTab", ["tab": "appearance"])
        #expect(reset.error == nil)
        #expect(reset.result?["appearance"]?["theme"]?.stringValue == "classic")

        // Profile get/save
        let savedProf = await rpc(server, "profile.save", [
            "profile": .object([
                "name": "Ethan",
                "fullName": "Ethan Wu",
                "casualSignOff": "Cheers,\nEthan",
                "formalSignOff": "Kind Regards,\nEthan Wu",
                "style": "Warm and concise",
                "likeness": "Direct builder voice",
            ]),
        ])
        #expect(savedProf.error == nil)
        let gotProf = await rpc(server, "profile.get")
        #expect(gotProf.result?["profile"]?["name"]?.stringValue == "Ethan")
        #expect(gotProf.result?["profile"]?["fullName"]?.stringValue == "Ethan Wu")
        await server.shutdown()
    }

    @Test func settingsStorePersistsFilesAndRecoversInFlightScheduledSends() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("woozy-bridge-store-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store1 = SettingsStore(homeDir: dir, syncGlobalVoiceProfile: false)
        _ = try store1.updateSettings(
            preferences: ["refreshSeconds": 300],
            appearance: ["theme": "atelier"],
            ui: nil
        )
        _ = try store1.saveProfile(VoiceProfile(
            name: "Ethan",
            fullName: "Ethan Wu",
            casualSignOff: "Cheers,\nEthan",
            formalSignOff: "Best,\nEthan Wu"
        ))
        _ = try store1.setStepLabel("Design", for: [101])
        let crashedSend = BridgeScheduledEmail(
            id: "sched-crash-1",
            sendAt: Date(),
            setAt: Date(),
            accountId: "ethan@example.com",
            to: ["test@example.com"],
            subject: "Crash recovery test",
            body: "Testing durable .sending recovery",
            name: "Test Recipient",
            state: .sending
        )
        #expect(store1.putScheduled(crashedSend) == true)
        store1.flush()

        // Reload in a fresh SettingsStore: preferences, profile, step label persist, AND `.sending` recovers to `.failed` with `maySent = true`!
        let store2 = SettingsStore(homeDir: dir, syncGlobalVoiceProfile: false)
        let reloaded = store2.getSettings()
        #expect(reloaded["appearance"]?["theme"]?.stringValue == "atelier")
        #expect(reloaded["preferences"]?["refreshSeconds"]?.intValue == 300)
        #expect(store2.getProfile().profile.name == "Ethan")
        #expect(store2.allStepLabels()[101] == "Design")
        let recovered = store2.listScheduled()
        #expect(recovered.count == 1)
        #expect(recovered[0].state == .failed)
        #expect(recovered[0].maySent == true)
    }

    @Test func settingsDefaultsBlockRemoteImagesAndDisableDraftsAhead() async {
        let store = SettingsStore(homeDir: nil)
        let defaults = store.getSettings()
        #expect(defaults["preferences"]?["remoteImages"]?.stringValue == "block")
        #expect(defaults["preferences"]?["draftsAhead"]?.boolValue == false)
        #expect(store.loadRemoteImagesDefault() == false)

        // Verify mapError scrubs tokens even on ProjectStoreError
        let server = await makeDemoServer()
        let mapped = await server.mapError(ProjectStoreError("Failed with Bearer secretToken123456"))
        #expect(!mapped.message.contains("secretToken123456"))
        await server.shutdown()
    }

    @Test func liveSubprocessHandlesInteractiveStdioWhileStdinRemainsOpen() throws {
        // Locate compiled WoozyMailBridge binary via WOOZY_MAIL_BRIDGE_PATH or .build/{debug,release,triple}.
        #if os(Windows)
        let binaryName = "WoozyMailBridge.exe"
        #else
        let binaryName = "WoozyMailBridge"
        #endif
        let packageRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        var candidates: [URL] = []
        if let override = PlatformPaths.environmentValue("WOOZY_MAIL_BRIDGE_PATH"), !override.isEmpty {
            candidates.append(URL(fileURLWithPath: override))
        }
        candidates.append(contentsOf: [
            packageRoot.appendingPathComponent(".build/debug/\(binaryName)"),
            packageRoot.appendingPathComponent(".build/x86_64-unknown-windows-msvc/debug/\(binaryName)"),
            packageRoot.appendingPathComponent(".build/arm64-apple-macosx/debug/\(binaryName)"),
            packageRoot.appendingPathComponent(".build/release/\(binaryName)"),
            packageRoot.appendingPathComponent(".build/x86_64-unknown-windows-msvc/release/\(binaryName)"),
            packageRoot.appendingPathComponent(".build/arm64-apple-macosx/release/\(binaryName)"),
        ])
        guard let bridgeURL = candidates.first(where: { FileManager.default.fileExists(atPath: $0.nativeFilePath) }) else {
            return
        }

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
        try? stdoutPipe.fileHandleForWriting.close()
        try? stderrPipe.fileHandleForWriting.close()
        try? stdinPipe.fileHandleForReading.close()
        defer {
            try? stdinPipe.fileHandleForWriting.close()
            if proc.isRunning { proc.terminate() }
            proc.waitUntilExit()
        }

        let lock = NSLock()
        var receivedByID: [Int: [String: Any]] = [:]
        let semaphore = DispatchSemaphore(value: 0)
        var targetID = 1
        let reader = Thread {
            var buf = Data()
            while true {
                let chunk = stdoutPipe.fileHandleForReading.availableData
                if chunk.isEmpty { break }
                buf.append(chunk)
                while let nl = buf.firstIndex(of: 0x0A) {
                    let line = Data(buf[buf.startIndex..<nl])
                    buf.removeSubrange(buf.startIndex...nl)
                    if let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                       let id = obj["id"] as? Int {
                        let shouldSignal: Bool = lock.withLock {
                            receivedByID[id] = obj
                            return id == targetID
                        }
                        if shouldSignal { semaphore.signal() }
                    }
                }
            }
        }
        reader.start()

        // Send system.hello WITHOUT closing stdin (must respond immediately, not block until EOF).
        let helloReq = #"{"jsonrpc":"2.0","id":1,"method":"system.hello","params":{"clientVersion":"test-1.0"}}"# + "\n"
        try stdinPipe.fileHandleForWriting.write(contentsOf: Data(helloReq.utf8))
        let helloWait = semaphore.wait(timeout: .now() + 5.0)
        #expect(helloWait == .success, "Interactive system.hello timed out while stdin stayed open")
        let helloResp = lock.withLock { receivedByID[1] }
        #expect(helloResp?["error"] == nil)
        #expect((helloResp?["result"] as? [String: Any])?["mode"] as? String == "demo")

        // Send a second interactive RPC (mail.snapshot) on the same still-open stdin pipe.
        lock.withLock { targetID = 2 }
        let snapReq = #"{"jsonrpc":"2.0","id":2,"method":"mail.snapshot","params":{}}"# + "\n"
        try stdinPipe.fileHandleForWriting.write(contentsOf: Data(snapReq.utf8))
        let snapWait = semaphore.wait(timeout: .now() + 5.0)
        #expect(snapWait == .success, "Second interactive RPC timed out while stdin stayed open")
        let snapResp = lock.withLock { receivedByID[2] }
        #expect(snapResp?["error"] == nil)

        // Now close stdin and verify clean exit status 0.
        try stdinPipe.fileHandleForWriting.close()
        proc.waitUntilExit()
        #expect(proc.terminationStatus == 0)
    }
}

// MARK: - Phase 1 RPC Contract Parity & Regression Tests

@Suite("Phase 1 RPC Contract Parity & Edge Cases")
struct BridgeContractParityTests {
    @Test func flowLayoutEmitsCompleteTypeScriptSchemaForHorizontalVerticalAndExternalStubs() async throws {
        let server = await makeDemoServer()
        defer { Task { await server.shutdown() } }

        // Test Project #4 (Site studio, has external dependency stub) & Project #7 (Zine fair, 6-step parallel stage) across both axes.
        for (projectId, axis) in [(1, "horizontal"), (4, "horizontal"), (4, "vertical"), (7, "horizontal")] {
            let resp = await rpc(server, "projects.flowLayout", [
                "projectId": .int(projectId),
                "axis": .string(axis),
                "availableWidth": 1200,
                "includeGeometry": true,
            ])
            #expect(resp.error == nil, "flowLayout failed for project \(projectId) (\(axis))")
            let result = try #require(resp.result)

            let columns = try #require(result["columns"]?.arrayValue)
            let cards = try #require(result["cards"]?.arrayValue)
            let nodes = try #require(result["nodes"]?.arrayValue)
            let links = try #require(result["links"]?.arrayValue)
            #expect(result["doneCount"]?.intValue != nil)
            #expect(result["canStartCount"]?.intValue != nil)
            #expect(!columns.isEmpty)
            #expect(!cards.isEmpty)
            #expect(!nodes.isEmpty)

            // Every card has a valid column index and matches columns[].cards[] count.
            let columnCardTotal = columns.reduce(0) { $0 + ($1["cards"]?.arrayValue?.count ?? 0) }
            #expect(cards.count == columnCardTotal)
            for card in cards {
                #expect(card["column"]?.intValue != nil)
                #expect(card["id"]?.stringValue != nil)
            }

            // Every node carries waitingText key (null or "After ...").
            for node in nodes {
                let obj = try #require(node.objectValue)
                #expect(obj.keys.contains("waitingText"))
                let waitingOn = node["waitingOnNames"]?.stringArrayValue ?? []
                let standing = node["standing"]?.stringValue
                if waitingOn.isEmpty || standing != "waiting" {
                    #expect(obj["waitingText"]?.isNull == true)
                } else {
                    #expect(obj["waitingText"]?.stringValue?.hasPrefix("After ") == true)
                }
            }

            // Every link carries isGhost boolean.
            for link in links {
                #expect(link["isGhost"]?.boolValue != nil)
            }

            // Geometry includes frames (with cardId, inPort, outPort), cardRects, passes, levelStart, levelEnd, and linkPaths with buses.
            let geometry = try #require(result["geometry"]?.objectValue)
            let frames = try #require(geometry["frames"]?.objectValue)
            let cardRects = try #require(geometry["cardRects"]?.objectValue)
            let passes = try #require(geometry["passes"]?.objectValue)
            let levelStart = try #require(geometry["levelStart"]?.arrayValue)
            let levelEnd = try #require(geometry["levelEnd"]?.arrayValue)
            let linkPaths = try #require(geometry["linkPaths"]?.arrayValue)
            #expect(frames.count == cards.count)
            #expect(cardRects.count == cards.count)
            #expect(levelStart.count == columns.count)
            #expect(levelEnd.count == columns.count)
            _ = passes

            for card in cards {
                let cid = try #require(card["id"]?.stringValue)
                let frame = try #require(frames[cid]?.objectValue)
                #expect(frame["cardId"]?.stringValue == cid)
                #expect(frame["x"]?.doubleValue != nil)
                #expect(frame["y"]?.doubleValue != nil)
                #expect((frame["width"]?.doubleValue ?? 0) > 0)
                #expect((frame["height"]?.doubleValue ?? 0) > 0)
                #expect(frame["inPort"]?["x"]?.doubleValue != nil)
                #expect(frame["inPort"]?["y"]?.doubleValue != nil)
                #expect(frame["outPort"]?["x"]?.doubleValue != nil)
                #expect(frame["outPort"]?["y"]?.doubleValue != nil)
            }
            for wire in linkPaths {
                #expect(wire["buses"]?.objectValue != nil)
                #expect(wire["points"]?.arrayValue != nil)
            }
        }
    }

    @Test func systemHelloReportsCapabilitiesLocalAiUsingWoozyLocalAiUrl() async throws {
        let enabledServer = BridgeServer(config: BridgeConfig(
            isDemo: true,
            environment: ["WOOZY_LOCAL_AI_URL": "http://127.0.0.1:11434/v1"]
        ))
        await enabledServer.start()
        let enabledHello = await rpc(enabledServer, "system.hello")
        #expect(enabledHello.result?["capabilities"]?["localAi"]?.boolValue == true)
        await enabledServer.shutdown()

        let offServer = BridgeServer(config: BridgeConfig(
            isDemo: true,
            environment: ["WOOZY_LOCAL_AI_URL": "off"]
        ))
        await offServer.start()
        let offHello = await rpc(offServer, "system.hello")
        #expect(offHello.result?["capabilities"]?["localAi"]?.boolValue == false)
        await offServer.shutdown()

        let rejectedRemoteServer = BridgeServer(config: BridgeConfig(
            isDemo: true,
            environment: ["WOOZY_LOCAL_AI_URL": "http://192.168.1.50:11434/v1"]
        ))
        await rejectedRemoteServer.start()
        let rejectedHello = await rpc(rejectedRemoteServer, "system.hello")
        #expect(rejectedHello.result?["capabilities"]?["localAi"]?.boolValue == false)
        await rejectedRemoteServer.shutdown()

        let defaultServer = BridgeServer(config: BridgeConfig(isDemo: true, environment: [:]))
        await defaultServer.start()
        let defaultHello = await rpc(defaultServer, "system.hello")
        #expect(defaultHello.result?["capabilities"]?["localAi"]?.boolValue == true)
        await defaultServer.shutdown()
    }

    @Test func mailComposeDraftSetSenderRuleMakeTaskCompleteTaskAndDraftsClear() async throws {
        let server = await makeDemoServer()
        defer { Task { await server.shutdown() } }

        // Issue #2: TS client sends string `to` + `instruction` and expects `{ subject, body }` (plus `draft`).
        let tsCompose = await rpc(server, "mail.composeDraft", [
            "to": "nadia@juniperskincare.example",
            "instruction": "Ask about Tuesday product photos",
        ])
        #expect(tsCompose.error == nil)
        let tsDraft = try #require(tsCompose.result?["draft"]?.stringValue)
        #expect(!tsDraft.isEmpty)
        #expect(tsCompose.result?["body"]?.stringValue == tsDraft)
        #expect((tsCompose.result?["subject"]?.stringValue?.isEmpty) == false)

        // Canonical array `to` + `direction` + explicit `subject` also works.
        let canonCompose = await rpc(server, "mail.composeDraft", [
            "to": .array([.string("nadia@juniperskincare.example")]),
            "subject": "Tuesday shoot",
            "direction": "Confirm 2pm works",
        ])
        #expect(canonCompose.error == nil)
        #expect(canonCompose.result?["subject"]?.stringValue == "Tuesday shoot")
        #expect(canonCompose.result?["body"]?.stringValue == canonCompose.result?["draft"]?.stringValue)

        // Issue #3: mail.setSenderRule accepts both `email` (TS) and `address` (canonical).
        let ruleByEmail = await rpc(server, "mail.setSenderRule", [
            "email": "nadia@juniperskincare.example",
            "rule": "show",
        ])
        #expect(ruleByEmail.error == nil)
        #expect(ruleByEmail.result?["address"]?.stringValue == "nadia@juniperskincare.example")
        #expect(ruleByEmail.result?["rule"]?.stringValue == "show")

        let ruleClear = await rpc(server, "mail.setSenderRule", [
            "address": "nadia@juniperskincare.example",
            "rule": .null,
        ])
        #expect(ruleClear.error == nil)
        #expect(ruleClear.result?["rule"]?.isNull == true)

        // Issue #4: mail.makeTask accepts omitted `title` (CommandBar), obeys CONTRACT.md deadline rule, and returns link.
        let madeOmittedTitle = await rpc(server, "mail.makeTask", [
            "threadKey": "studio@woozy.example/nadia",
        ])
        #expect(madeOmittedTitle.error == nil)
        #expect((madeOmittedTitle.result?["link"]?["title"]?.stringValue?.isEmpty) == false)
        #expect(madeOmittedTitle.result?["link"]?["dueDate"]?.stringValue != nil)

        // Issue #17: mail.completeTask returns changeId alongside ok + threadKey.
        let completedTask = await rpc(server, "mail.completeTask", [
            "threadKey": "studio@woozy.example/nadia",
        ])
        #expect(completedTask.error == nil)
        #expect(completedTask.result?["ok"]?.boolValue == true)
        #expect(completedTask.result?["changeId"]?.stringValue != nil)

        // CONTRACT.md: Passing arbitrary invented `dueDate` on a thread with NO brief deadline must NOT invent a due date.
        let madeNoBriefDeadline = await rpc(server, "mail.makeTask", [
            "threadKey": "studio@woozy.example/fernhill",
            "dueDate": "2099-01-01",
        ])
        #expect(madeNoBriefDeadline.error == nil)
        #expect(madeNoBriefDeadline.result?["link"]?["dueDate"]?.isNull == true)

        // Passing `dueDate: null` suppresses even an existing brief deadline.
        let madeSuppressedDeadline = await rpc(server, "mail.makeTask", [
            "threadKey": "alex@fastmail.example/claire-zine",
            "dueDate": .null,
        ])
        #expect(madeSuppressedDeadline.error == nil)
        #expect(madeSuppressedDeadline.result?["link"]?["dueDate"]?.isNull == true)

        // Issue #13: mail.drafts.save accepts `newEmail: null` to clear the compose draft cleanly.
        let clearDraft = await rpc(server, "mail.drafts.save", [
            "kind": "newEmail",
            "newEmail": .null,
        ])
        #expect(clearDraft.error == nil)
        #expect(clearDraft.result?["saved"]?.boolValue == true)

        // Issue #26: mail.sendNew returns non-empty messageId in demo mode.
        let sentNew = await rpc(server, "mail.sendNew", [
            "accountId": "studio@woozy.example",
            "to": .array([.string("sam@northfield.test")]),
            "subject": "Status update",
            "body": "Everything is on track.",
        ])
        #expect(sentNew.error == nil)
        #expect((sentNew.result?["messageId"]?.stringValue?.isEmpty) == false)
    }

    @Test func mailThreadSanitizesHtmlWithTrackerCountsAndRespondsToDemoInvite() async throws {
        let server = await makeDemoServer()
        defer { Task { await server.shutdown() } }

        // MEDIUM-03 + Issue #14: Non-bulk HTML thread reports tracker & remote-image counts accurately.
        let blocked = await rpc(server, "mail.thread", [
            "threadKey": "student@northfield.example/northfield-timetable",
            "loadRemoteImages": false,
            "blockTrackers": true,
        ])
        #expect(blocked.error == nil)
        let blockedHtml = try #require(blocked.result?["messagesHtml"]?["northfield-timetable-1"]?.objectValue)
        #expect(blockedHtml["isDesigned"]?.boolValue == true)
        #expect(blockedHtml["hasWebPictures"]?.boolValue == true)
        #expect((blockedHtml["trackersBlocked"]?.intValue ?? 0) >= 1)
        #expect((blockedHtml["blockedImageCount"]?.intValue ?? 0) >= 1)

        let unblocked = await rpc(server, "mail.thread", [
            "threadKey": "student@northfield.example/northfield-timetable",
            "loadRemoteImages": true,
            "blockTrackers": false,
        ])
        #expect(unblocked.error == nil)
        let unblockedHtml = try #require(unblocked.result?["messagesHtml"]?["northfield-timetable-1"]?.objectValue)
        #expect(unblockedHtml["trackersBlocked"]?.intValue == 0)
        #expect(unblockedHtml["blockedImageCount"]?.intValue == 0)

        // MEDIUM-03 + Issue #21: Standard demo includes Fernhill invite thread + matching event, and empty eventId normalizes to nil.
        let inviteThread = await rpc(server, "mail.thread", [
            "threadKey": "studio@woozy.example/invite-review",
        ])
        #expect(inviteThread.error == nil)
        #expect(inviteThread.result?["invite"]?["uid"]?.stringValue == "fernhill-brand-review@example.com")

        let rsvp = await rpc(server, "calendar.respondInvite", [
            "eventId": "",
            "threadKey": "studio@woozy.example/invite-review",
            "answer": "accepted",
        ])
        #expect(rsvp.error == nil)
        #expect(rsvp.result?["ok"]?.boolValue == true)
        #expect(rsvp.result?["event"]?["myResponse"]?.stringValue == "accepted")
    }

    @Test func pushNotificationsPreserveCompletedTasksZeroThreadAccountsAndStickySync() async throws {
        let collector = NotificationCollector()
        let server = await makeDemoServer(collector: collector)
        defer { Task { await server.shutdown() } }

        // Issue #6: tasks.updated push notification must include completed tasks (`includeDone: true`).
        let added = await rpc(server, "tasks.add", [
            "title": "Verify tasks push parity",
            "estimatedMinutes": 45,
            "recurring": "weekly",
        ])
        #expect(added.error == nil)
        #expect(added.result?["task"]?["estimatedMinutes"]?.intValue == 45)
        #expect(added.result?["task"]?["recurring"]?.stringValue == "weekly")

        // UX-014: Daily sticky save emits tasks.stickyUpdated notification.
        let savedSticky = await rpc(server, "tasks.sticky.save", [
            "base": "",
            "content": "- Sync daily sticky across windows",
        ])
        #expect(savedSticky.error == nil)

        // Issue #8: Adding a zero-thread Gmail account preserves it in mail.updated AND system.status.accountCount.
        let addedAcct = await rpc(server, "accounts.addGmail", [
            "email": "zero-threads@woozy.example",
            "label": "Zero",
            "colorIndex": 5,
        ])
        #expect(addedAcct.error == nil)

        let status = await rpc(server, "system.status")
        #expect(status.result?["accountCount"]?.intValue == 5)

        try await Task.sleep(nanoseconds: 80_000_000)
        let notes = await collector.all()

        let taskNote = try #require(notes.last { $0.method == "tasks.updated" })
        let allTasks = try #require(taskNote.params?["tasks"]?["all"]?.arrayValue)
        #expect(allTasks.contains { $0["status"]?.stringValue == "done" }, "tasks.updated must keep completed tasks")

        let stickyNote = try #require(notes.last { $0.method == "tasks.stickyUpdated" })
        #expect(stickyNote.params?["scope"]?.stringValue == "daily")
        #expect(stickyNote.params?["content"]?.stringValue?.contains("Sync daily sticky") == true)

        let mailAcctNote = try #require(notes.last { $0.method == "mail.updated" && $0.params?["reason"]?.stringValue == "accounts" })
        let pushedAccounts = try #require(mailAcctNote.params?["snapshot"]?["accounts"]?.arrayValue)
        #expect(pushedAccounts.contains { $0["email"]?.stringValue == "zero-threads@woozy.example" })
    }

    @Test func settingsDefaultsHomeShownTrueAndTabQueryReturnsAll55Keys() async throws {
        let server = await makeDemoServer()
        defer { Task { await server.shutdown() } }

        // CRITICAL-03 / Issue #9 + Issue #20
        let allSettings = await rpc(server, "settings.get")
        #expect(allSettings.result?["ui"]?["homeShown"]?.boolValue == true)
        #expect((allSettings.result?["preferences"]?.objectValue?.count ?? 0) == 55)

        let mailTab = await rpc(server, "settings.get", ["tab": "mail"])
        #expect(mailTab.error == nil)
        #expect((mailTab.result?["preferences"]?.objectValue?.count ?? 0) == 55)

        _ = await rpc(server, "settings.update", ["ui": .object(["homeShown": false])])
        let afterToggle = await rpc(server, "settings.get")
        #expect(afterToggle.result?["ui"]?["homeShown"]?.boolValue == false)

        let afterReset = await rpc(server, "settings.resetTab", ["tab": "general"])
        #expect(afterReset.result?["ui"]?["homeShown"]?.boolValue == true)
    }

    @Test func calendarDemoIdsAccountEmailMatchAndHomeSnapshotRichFields() async throws {
        let server = await makeDemoServer()
        defer { Task { await server.shutdown() } }

        // Issue #22: Demo calendar IDs match DEFAULT_CALENDAR_SETS ("primary", "uni", "freelance").
        let calSnap = await rpc(server, "calendar.snapshot")
        let calIDs = Set((calSnap.result?["calendars"]?.arrayValue ?? []).compactMap { $0["id"]?.stringValue })
        #expect(calIDs == Set(["primary", "uni", "freelance"]))

        // Issue #21: calendar.createEvent honors accountEmail.
        let start = Date().addingTimeInterval(3600 * 4)
        let created = await rpc(server, "calendar.createEvent", [
            "calendarId": "primary",
            "accountEmail": "alex@woozy.example",
            "draft": .object([
                "title": "Account-scoped block",
                "start": .string(BridgeDates.format(start)),
                "end": .string(BridgeDates.format(start.addingTimeInterval(1800))),
                "isAllDay": false,
            ]),
        ])
        #expect(created.error == nil)
        #expect(created.result?["event"]?["accountEmail"]?.stringValue == "alex@woozy.example")

        // Issue #23: home.snapshot includes rich todos (preserving high priority) and accurate canChange.
        let home = await rpc(server, "home.snapshot")
        #expect(home.error == nil)
        let homeTodos = try #require(home.result?["todos"]?.arrayValue)
        #expect(homeTodos.contains { $0["priority"]?.stringValue == "high" })
    }

    @Test func liveSqliteTasksAndProjectsMutationsReturnHydratedPayloads() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("woozy-bridge-sqlite-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let dbURL = tempDir.appendingPathComponent("woozy.db")
        let config = BridgeConfig(
            isDemo: false,
            homeDir: tempDir,
            todoDBPath: dbURL,
            todoHomeDir: tempDir,
            environment: ["WOOZY_LOCAL_AI_URL": "off"]
        )
        let server = BridgeServer(config: config)
        await server.start()
        defer { Task { await server.shutdown() } }

        // Create project, update it (UX-003), add step, update step priority, set step due with time + clearTime.
        let createdProj = await rpc(server, "projects.create", ["name": "SQLite Parity"])
        #expect(createdProj.error == nil)
        let pid = try #require(createdProj.result?["project"]?["id"]?.intValue)

        let updatedProj = await rpc(server, "projects.update", [
            "projectId": .int(pid),
            "name": "SQLite Parity Renamed",
            "color": "#10b981",
            "status": "on_hold",
        ])
        #expect(updatedProj.error == nil)
        #expect(updatedProj.result?["project"]?["name"]?.stringValue == "SQLite Parity Renamed")
        #expect(updatedProj.result?["project"]?["status"]?.stringValue == "on_hold")

        let addedStep = await rpc(server, "projects.addStep", [
            "projectId": .int(pid),
            "title": "Verify step priority & time",
        ])
        let sid = try #require(addedStep.result?["step"]?["id"]?.intValue)

        let updatedStep = await rpc(server, "projects.updateStep", [
            "stepId": .int(sid),
            "priority": "critical",
        ])
        #expect(updatedStep.error == nil)
        #expect(updatedStep.result?["step"]?["priority"]?.stringValue == "critical")

        let dueWithTime = await rpc(server, "projects.setStepDue", [
            "stepId": .int(sid),
            "text": "tomorrow 3pm",
        ])
        #expect(dueWithTime.error == nil)
        #expect(dueWithTime.result?["dueDate"]?.stringValue != nil)
        #expect(dueWithTime.result?["dueTime"]?.stringValue == "15:00")

        let clearedTime = await rpc(server, "projects.setStepDue", [
            "stepId": .int(sid),
            "clearTime": true,
        ])
        #expect(clearedTime.error == nil)
        #expect(clearedTime.result?["dueDate"]?.stringValue == dueWithTime.result?["dueDate"]?.stringValue)
        #expect(clearedTime.result?["dueTime"]?.isNull == true)

        // Tasks CRUD in live SQLite: add (with estimatedMinutes + recurring), update (priority + recurring + description),
        // complete, uncomplete (full hydrated task + taskId), and softArchive delete (`archived: true`).
        let addedTask = await rpc(server, "tasks.add", [
            "title": "Hydrated SQLite task",
            "priority": "high",
            "estimatedMinutes": 35,
            "recurring": "weekly",
            "description": "Initial note",
        ])
        #expect(addedTask.error == nil)
        let tid = try #require(addedTask.result?["task"]?["id"]?.intValue)
        #expect(addedTask.result?["task"]?["estimatedMinutes"]?.intValue == 35)
        #expect(addedTask.result?["task"]?["recurring"]?.stringValue == "weekly")

        let updatedTask = await rpc(server, "tasks.update", [
            "taskId": .int(tid),
            "priority": "critical",
            "recurring": "daily",
            "description": "Updated note",
            "estimatedMinutes": 50,
        ])
        #expect(updatedTask.error == nil)
        #expect(updatedTask.result?["task"]?["title"]?.stringValue == "Hydrated SQLite task")
        #expect(updatedTask.result?["task"]?["priority"]?.stringValue == "critical")
        #expect(updatedTask.result?["task"]?["recurring"]?.stringValue == "daily")
        #expect(updatedTask.result?["task"]?["description"]?.stringValue == "Updated note")
        #expect(updatedTask.result?["task"]?["estimatedMinutes"]?.intValue == 50)

        let completed = await rpc(server, "tasks.complete", ["taskId": .int(tid)])
        #expect(completed.error == nil)

        let uncompleted = await rpc(server, "tasks.uncomplete", ["taskId": .int(tid)])
        #expect(uncompleted.error == nil)
        #expect(uncompleted.result?["taskId"]?.intValue == tid)
        #expect(uncompleted.result?["task"]?["title"]?.stringValue == "Hydrated SQLite task")
        #expect(uncompleted.result?["task"]?["status"]?.stringValue == "todo")
        #expect(uncompleted.result?["task"]?["priority"]?.stringValue == "critical")

        let softArchived = await rpc(server, "tasks.delete", [
            "taskId": .int(tid),
            "confirmSoftArchive": true,
        ])
        #expect(softArchived.error == nil)
        #expect(softArchived.result?["deleted"]?.boolValue == true)
        #expect(softArchived.result?["archived"]?.boolValue == true)
        #expect(softArchived.result?["mode"]?.stringValue == "softArchived")

        // Dissolve project (UX-003).
        let dissolved = await rpc(server, "projects.dissolve", ["projectId": .int(pid)])
        #expect(dissolved.error == nil)
        #expect(dissolved.result?["ok"]?.boolValue == true)
    }

    @Test func dualImportGeometryCompilesWithoutAmbiguity() {
        // This file imports BOTH WoozyMailCore and WoozyTodoCore; shared WoozyGeometry types must resolve unambiguously.
        let origin = PortablePoint(x: 10)
        let size = PortableSize(width: 240, height: 74)
        let rect = PortableRect(origin: origin, size: size)
        #expect(rect.origin.x == 10 && rect.origin.y == 0)
        #expect(rect.maxX == 250 && rect.maxY == 74)
    }
}
