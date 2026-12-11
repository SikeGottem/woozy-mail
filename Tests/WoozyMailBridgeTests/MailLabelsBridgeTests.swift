// JSON-RPC contract and -32022 SAFETY_VIOLATION tests for mail.labels.* bridge methods.
import Foundation
import Testing
@testable import WoozyMailBridge
import WoozyMailCore

private actor LabelNotificationCollector {
    private var items: [RPCNotification] = []
    func append(_ note: RPCNotification) { items.append(note) }
    func all() -> [RPCNotification] { items }
}

private func makeDemoLabelServer(collector: LabelNotificationCollector? = nil) async -> BridgeServer {
    let server = BridgeServer(config: BridgeConfig(isDemo: true, demoScenario: "standard")) { note in
        if let collector {
            Task { await collector.append(note) }
        }
    }
    await server.start()
    return server
}

private func callRPC(_ server: BridgeServer, id: Int = 1, _ method: String, _ params: [String: AnyCodable]? = nil) async -> RPCResponse {
    let request = RPCRequest(
        jsonrpc: "2.0",
        id: .int(id),
        method: method,
        params: params.map { .object($0) }
    )
    return await server.handle(request)
}

@Suite("Mail Labels Bridge RPCs & Safety Invariants")
struct MailLabelsBridgeTests {

    @Test func mailSnapshotIncludesLabelsCountsUnreadCountsAndThreadLabelIds() async throws {
        let server = await makeDemoLabelServer()

        let snap = await callRPC(server, "mail.snapshot")
        #expect(snap.error == nil)

        let labels = try #require(snap.result?["labels"]?.arrayValue)
        #expect(labels.count >= 6)

        let clients = try #require(labels.first { $0["name"]?.stringValue == "Clients" })
        #expect(clients["id"]?.stringValue == "Label_clients")
        #expect(clients["accountId"]?.stringValue == DemoMailService.freelance.id)
        #expect(clients["key"]?.stringValue == "\(DemoMailService.freelance.id)/Label_clients")
        #expect(clients["colorHex"]?.stringValue == "#4986e7")
        #expect(clients["kind"]?.stringValue == "user")
        #expect(clients["isLocalOnly"]?.boolValue == false)

        let counts = try #require(snap.result?["labelCounts"]?.objectValue)
        let unreadCounts = try #require(snap.result?["labelUnreadCounts"]?.objectValue)
        let clientsKey = "\(DemoMailService.freelance.id)/Label_clients"
        #expect(counts[clientsKey]?.intValue == 3)
        #expect(unreadCounts[clientsKey]?.intValue == 2)

        let universityKey = "\(DemoMailService.northfield.id)/University"
        #expect(counts[universityKey]?.intValue == 2)
        #expect(unreadCounts[universityKey]?.intValue == 1)

        // Every thread in rows carries a labelIds array, and Nadia carries Label_clients.
        let rows = try #require(snap.result?["rows"]?.arrayValue)
        let nadia = try #require(rows.first { $0["thread"]?["id"]?.stringValue == "nadia" })
        #expect(nadia["thread"]?["labelIds"]?.stringArrayValue == ["Label_clients"])
        await server.shutdown()
    }

    @Test func mailLabelsListFiltersByAccountAndTracksUnreadCountChanges() async throws {
        let server = await makeDemoLabelServer()

        let allResp = await callRPC(server, "mail.labels.list")
        #expect(allResp.error == nil)
        let allLabels = try #require(allResp.result?["labels"]?.arrayValue)
        #expect(allLabels.count >= 6)
        let allCounts = try #require(allResp.result?["counts"]?.objectValue)
        let allUnread = try #require(allResp.result?["unreadCounts"]?.objectValue)
        let clientsKey = "\(DemoMailService.freelance.id)/Label_clients"
        #expect(allCounts[clientsKey]?.intValue == 3)
        #expect(allUnread[clientsKey]?.intValue == 2)

        // Filter by accountId (case-insensitive)
        let filtered = await callRPC(server, "mail.labels.list", [
            "accountId": .string(DemoMailService.personal.id.uppercased()),
        ])
        #expect(filtered.error == nil)
        let personalLabels = try #require(filtered.result?["labels"]?.arrayValue)
        #expect(personalLabels.count == 2)
        #expect(personalLabels.allSatisfy { $0["accountId"]?.stringValue == DemoMailService.personal.id })
        let personalCounts = try #require(filtered.result?["counts"]?.objectValue)
        #expect(personalCounts.keys.allSatisfy { $0.hasPrefix("\(DemoMailService.personal.id)/") })
        let personalUnread = try #require(filtered.result?["unreadCounts"]?.objectValue)
        #expect(personalUnread.keys.allSatisfy { $0.hasPrefix("\(DemoMailService.personal.id)/") })

        // Marking Nadia read drops Clients unread count from 2 -> 1 while keeping total at 3.
        let nadiaKey = "\(DemoMailService.freelance.id)/nadia"
        let markRead = await callRPC(server, "mail.markRead", ["threadKey": .string(nadiaKey)])
        #expect(markRead.error == nil)

        let afterRead = await callRPC(server, "mail.labels.list", [
            "accountId": .string(DemoMailService.freelance.id),
        ])
        #expect(afterRead.error == nil)
        #expect(afterRead.result?["counts"]?[clientsKey]?.intValue == 3)
        #expect(afterRead.result?["unreadCounts"]?[clientsKey]?.intValue == 1)

        // Marking Nadia unread restores Clients unread count to 2.
        let markUnread = await callRPC(server, "mail.markUnread", ["threadKey": .string(nadiaKey)])
        #expect(markUnread.error == nil)
        let afterUnread = await callRPC(server, "mail.labels.list", [
            "accountId": .string(DemoMailService.freelance.id),
        ])
        #expect(afterUnread.result?["unreadCounts"]?[clientsKey]?.intValue == 2)
        await server.shutdown()
    }

    @Test func mailLabelsCreateUpdateApplyThreadsAndNotifications() async throws {
        let collector = LabelNotificationCollector()
        let server = await makeDemoLabelServer(collector: collector)

        // 1. Create a new remote label on Freelance (Gmail)
        let createResp = await callRPC(server, id: 10, "mail.labels.create", [
            "accountId": .string(DemoMailService.freelance.id),
            "name": "Q4 Budget",
            "colorHex": "#16A766",
        ])
        #expect(createResp.error == nil)
        let createdLabel = try #require(createResp.result?["label"]?.objectValue)
        let newLabelID = try #require(createdLabel["id"]?.stringValue)
        #expect(createdLabel["name"]?.stringValue == "Q4 Budget")
        #expect(createdLabel["colorHex"]?.stringValue == "#16a766")
        #expect(createdLabel["isLocalOnly"]?.boolValue == false)

        // Creating a label on IMAP marks it local-only in demo mode.
        let imapCreate = await callRPC(server, id: 11, "mail.labels.create", [
            "accountId": .string(DemoMailService.fastmail.id),
            "name": "Print Quotes",
            "colorHex": "#2da2bb",
        ])
        #expect(imapCreate.error == nil)
        #expect(imapCreate.result?["label"]?["isLocalOnly"]?.boolValue == true)

        // 2. Update (rename + recolor) the new Freelance label
        let updateResp = await callRPC(server, id: 12, "mail.labels.update", [
            "accountId": .string(DemoMailService.freelance.id),
            "labelId": .string(newLabelID),
            "name": "FY26 Budget",
            "colorHex": "#cc3a21",
        ])
        #expect(updateResp.error == nil)
        #expect(updateResp.result?["label"]?["name"]?.stringValue == "FY26 Budget")
        #expect(updateResp.result?["label"]?["colorHex"]?.stringValue == "#cc3a21")

        // 3. Apply the new label to Nadia (unread) and remove Label_clients in one call
        let nadiaKey = "\(DemoMailService.freelance.id)/nadia"
        let applyResp = await callRPC(server, id: 13, "mail.labels.apply", [
            "threadKey": .string(nadiaKey),
            "addLabelIds": .array([.string(newLabelID)]),
            "removeLabelIds": .array([.string("Label_clients")]),
        ])
        #expect(applyResp.error == nil)
        #expect(applyResp.result?["threadKey"]?.stringValue == nadiaKey)
        #expect(applyResp.result?["labelIds"]?.stringArrayValue == [newLabelID])

        // Counts and unread counts updated immediately
        let listAfterApply = await callRPC(server, id: 14, "mail.labels.list", [
            "accountId": .string(DemoMailService.freelance.id),
        ])
        let budgetKey = "\(DemoMailService.freelance.id)/\(newLabelID)"
        let clientsKey = "\(DemoMailService.freelance.id)/Label_clients"
        #expect(listAfterApply.result?["counts"]?[budgetKey]?.intValue == 1)
        #expect(listAfterApply.result?["unreadCounts"]?[budgetKey]?.intValue == 1)
        #expect(listAfterApply.result?["counts"]?[clientsKey]?.intValue == 2)
        #expect(listAfterApply.result?["unreadCounts"]?[clientsKey]?.intValue == 1)

        // 4. Query threads by label (including archived threads for Label_clients)
        let threadsResp = await callRPC(server, id: 15, "mail.labels.threads", [
            "accountId": .string(DemoMailService.freelance.id),
            "labelId": "Label_clients",
            "limit": 25,
        ])
        #expect(threadsResp.error == nil)
        #expect(threadsResp.result?["labelKey"]?.stringValue == clientsKey)
        let matchedRows = try #require(threadsResp.result?["rows"]?.arrayValue)
        let matchedIDs = matchedRows.compactMap { $0["thread"]?["id"]?.stringValue }
        #expect(matchedIDs.contains("fernhill"))
        #expect(matchedIDs.contains("arch-logo"))
        #expect(!matchedIDs.contains("nadia"))

        // 5. Verify mail.updated notifications were emitted with reason == "labels"
        try await Task.sleep(nanoseconds: 50_000_000)
        let notes = await collector.all()
        let labelNotes = notes.filter { $0.method == "mail.updated" && $0.params?["reason"]?.stringValue == "labels" }
        #expect(labelNotes.count >= 3)
        let latestSnap = labelNotes.last?.params?["snapshot"]
        #expect(latestSnap?["labels"]?.arrayValue != nil)
        #expect(latestSnap?["labelCounts"]?.objectValue != nil)
        #expect(latestSnap?["labelUnreadCounts"]?.objectValue != nil)
        await server.shutdown()
    }

    @Test func safetyViolationBlocksDeleteTrashAndForbiddenLabelMutationsWithMinus32022() async throws {
        let server = await makeDemoLabelServer()

        let nadiaKey = "\(DemoMailService.freelance.id)/nadia"

        // Existing CONTRACT.md refusal: mail.delete & mail.trash stay refused with -32022
        let deleteResp = await callRPC(server, "mail.delete", ["threadKey": .string(nadiaKey)])
        #expect(deleteResp.error?.code == RPCErrorCode.safetyViolation)
        #expect(deleteResp.error?.data?["errorType"]?.stringValue == "SAFETY_VIOLATION")

        let trashResp = await callRPC(server, "mail.trash", ["threadKey": .string(nadiaKey)])
        #expect(trashResp.error?.code == RPCErrorCode.safetyViolation)
        #expect(trashResp.error?.data?["errorType"]?.stringValue == "SAFETY_VIOLATION")

        // mail.labels.apply refuses TRASH, SPAM, DRAFT, BIN, \Deleted, Deleted Items in both add and remove
        let forbiddenIDs = ["TRASH", "trash", "SPAM", "DRAFT", "BIN", "\\Deleted", "Deleted Items"]
        for forbidden in forbiddenIDs {
            let addResp = await callRPC(server, "mail.labels.apply", [
                "threadKey": .string(nadiaKey),
                "addLabelIds": .array([.string(forbidden)]),
            ])
            #expect(addResp.error?.code == RPCErrorCode.safetyViolation)
            #expect(addResp.error?.data?["errorType"]?.stringValue == "SAFETY_VIOLATION")
            #expect(addResp.error?.data?["forbiddenLabelId"]?.stringValue == forbidden)

            let removeResp = await callRPC(server, "mail.labels.apply", [
                "threadKey": .string(nadiaKey),
                "removeLabelIds": .array([.string(forbidden)]),
            ])
            #expect(removeResp.error?.code == RPCErrorCode.safetyViolation)
            #expect(removeResp.error?.data?["errorType"]?.stringValue == "SAFETY_VIOLATION")
            #expect(removeResp.error?.data?["forbiddenLabelId"]?.stringValue == forbidden)
        }

        // mail.labels.create refuses Trash / Spam / Draft names with -32022
        for badName in ["Trash", "SPAM", "Draft"] {
            let resp = await callRPC(server, "mail.labels.create", [
                "accountId": .string(DemoMailService.freelance.id),
                "name": .string(badName),
            ])
            #expect(resp.error?.code == RPCErrorCode.safetyViolation)
            #expect(resp.error?.data?["errorType"]?.stringValue == "SAFETY_VIOLATION")
        }

        // mail.labels.update refuses forbidden labelId and forbidden target name with -32022
        let updateBadID = await callRPC(server, "mail.labels.update", [
            "accountId": .string(DemoMailService.freelance.id),
            "labelId": "TRASH",
            "name": "Safe Name",
        ])
        #expect(updateBadID.error?.code == RPCErrorCode.safetyViolation)
        #expect(updateBadID.error?.data?["errorType"]?.stringValue == "SAFETY_VIOLATION")

        let updateBadName = await callRPC(server, "mail.labels.update", [
            "accountId": .string(DemoMailService.freelance.id),
            "labelId": "Label_clients",
            "name": "SPAM",
        ])
        #expect(updateBadName.error?.code == RPCErrorCode.safetyViolation)
        #expect(updateBadName.error?.data?["errorType"]?.stringValue == "SAFETY_VIOLATION")

        // mail.labels.threads refuses TRASH / SPAM / DRAFT with -32022
        for forbidden in ["TRASH", "SPAM", "DRAFT"] {
            let resp = await callRPC(server, "mail.labels.threads", [
                "accountId": .string(DemoMailService.freelance.id),
                "labelId": .string(forbidden),
            ])
            #expect(resp.error?.code == RPCErrorCode.safetyViolation)
            #expect(resp.error?.data?["errorType"]?.stringValue == "SAFETY_VIOLATION")
        }
        await server.shutdown()
    }

    @Test func systemLabelsAndInvalidParamsReturnMinus32602AndUnknownTargetsReturnNotFound() async throws {
        let server = await makeDemoLabelServer()

        let nadiaKey = "\(DemoMailService.freelance.id)/nadia"

        // System labels (INBOX, UNREAD, STARRED, CATEGORY_PROMOTIONS) are rejected with -32602
        for sys in ["INBOX", "UNREAD", "STARRED", "CATEGORY_PROMOTIONS"] {
            let applySys = await callRPC(server, "mail.labels.apply", [
                "threadKey": .string(nadiaKey),
                "addLabelIds": .array([.string(sys)]),
            ])
            #expect(applySys.error?.code == RPCErrorCode.invalidParams)

            let threadsSys = await callRPC(server, "mail.labels.threads", [
                "accountId": .string(DemoMailService.freelance.id),
                "labelId": .string(sys),
            ])
            #expect(threadsSys.error?.code == RPCErrorCode.invalidParams)
        }

        // Empty name on create -> -32602
        let emptyCreate = await callRPC(server, "mail.labels.create", [
            "accountId": .string(DemoMailService.freelance.id),
            "name": "   ",
        ])
        #expect(emptyCreate.error?.code == RPCErrorCode.invalidParams)

        // System label ID on update -> -32602
        let updateSys = await callRPC(server, "mail.labels.update", [
            "accountId": .string(DemoMailService.freelance.id),
            "labelId": "INBOX",
            "name": "Renamed",
        ])
        #expect(updateSys.error?.code == RPCErrorCode.invalidParams)

        // Non-existent thread on apply -> -32001 NOT_FOUND
        let missingThread = await callRPC(server, "mail.labels.apply", [
            "threadKey": .string("\(DemoMailService.freelance.id)/does-not-exist"),
            "addLabelIds": .array([.string("Label_clients")]),
        ])
        #expect(missingThread.error?.code == RPCErrorCode.notFound)

        // Non-existent label on update -> -32001 NOT_FOUND
        let missingLabel = await callRPC(server, "mail.labels.update", [
            "accountId": .string(DemoMailService.freelance.id),
            "labelId": "Label_missing",
            "name": "Renamed",
        ])
        #expect(missingLabel.error?.code == RPCErrorCode.notFound)
        await server.shutdown()
    }

    @Test func bridgeWireSerializesMailLabelAndThreadLabelIds() throws {
        let label = MailLabel(
            id: "Label_42",
            accountID: "User@Example.COM",
            name: "Clients",
            colorHex: "#4986E7",
            kind: .user,
            isLocalOnly: true,
            autoApply: true,
            aiRule: "  Client proposals\nand updates  "
        )
        let wireLabel = BridgeWire.mailLabel(label)
        #expect(wireLabel["id"]?.stringValue == "Label_42")
        #expect(wireLabel["accountId"]?.stringValue == "user@example.com")
        #expect(wireLabel["key"]?.stringValue == "user@example.com/Label_42")
        #expect(wireLabel["name"]?.stringValue == "Clients")
        #expect(wireLabel["colorHex"]?.stringValue == "#4986e7")
        #expect(wireLabel["kind"]?.stringValue == "user")
        #expect(wireLabel["isLocalOnly"]?.boolValue == true)
        #expect(wireLabel["autoApply"]?.boolValue == true)
        #expect(wireLabel["aiRule"]?.stringValue == "Client proposals and updates")

        let brief = Brief(
            threadKey: "user@example.com/t1",
            messageID: "m1",
            kind: .fyi,
            ask: "Review receipt",
            want: "Nothing to reply to.",
            task: SuggestedTask(title: "File receipt"),
            suggestedLabels: [
                SuggestedLabel(labelID: "Label_42", confidence: 0.88, autoApplied: true),
                SuggestedLabel(labelID: "Label_99", confidence: 0.67, autoApplied: false),
            ],
            generatedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let wireBrief = BridgeWire.brief(brief)
        let wireSuggestions = try #require(wireBrief["suggestedLabels"]?.arrayValue)
        #expect(wireSuggestions.count == 2)
        #expect(wireSuggestions[0]["labelId"]?.stringValue == "Label_42")
        #expect(wireSuggestions[0]["confidence"]?.doubleValue == 0.88)
        #expect(wireSuggestions[0]["autoApplied"]?.boolValue == true)
        #expect(wireSuggestions[1]["labelId"]?.stringValue == "Label_99")
        #expect(wireSuggestions[1]["confidence"]?.doubleValue == 0.67)
        #expect(wireSuggestions[1]["autoApplied"]?.boolValue == false)

        let msg = MailMessage(
            id: "m1",
            threadID: "t1",
            from: MailAddress(name: "Nadia", email: "nadia@example.com"),
            subject: "Hello",
            date: Date(timeIntervalSince1970: 1_700_000_000),
            bodyText: "Hi",
            snippet: "Hi"
        )
        let thread = MailThread(
            id: "t1",
            accountID: "user@example.com",
            subject: "Hello",
            messages: [msg],
            labelIDs: ["Label_42", "Label_99"]
        )
        let wireThread = BridgeWire.thread(thread)
        #expect(wireThread["labelIds"]?.stringArrayValue == ["Label_42", "Label_99"])
    }

    @Test func mailLabelsSetAiRuleAndDismissSuggestionRoundTripAndSafetyGuards() async throws {
        let collector = LabelNotificationCollector()
        let server = await makeDemoLabelServer(collector: collector)

        // 1. Demo snapshot seeds Receipts with autoApply == true + aiRule, and Nadia with a suggested label
        let snap = await callRPC(server, id: 20, "mail.snapshot")
        #expect(snap.error == nil)
        let labels = try #require(snap.result?["labels"]?.arrayValue)
        let receipts = try #require(labels.first { $0["id"]?.stringValue == "Label_receipts" })
        #expect(receipts["autoApply"]?.boolValue == true)
        #expect(receipts["aiRule"]?.stringValue == "Invoices, receipts, or billing statements")

        let rows = try #require(snap.result?["rows"]?.arrayValue)
        let nadia = try #require(rows.first { $0["thread"]?["id"]?.stringValue == "nadia" })
        let nadiaSuggestions = try #require(nadia["brief"]?["suggestedLabels"]?.arrayValue)
        #expect(nadiaSuggestions.contains(where: { $0["labelId"]?.stringValue == "Label_design" && $0["autoApplied"]?.boolValue == false }))

        // 2. mail.labels.setAiRule updates autoApply and normalizes aiRule, emitting mail.updated(reason: "labels")
        let setRuleResp = await callRPC(server, id: 21, "mail.labels.setAiRule", [
            "accountId": .string(DemoMailService.freelance.id),
            "labelId": "Label_design",
            "autoApply": .bool(true),
            "aiRule": "  Signage proofs,\nbrand decks,  and visual assets ",
        ])
        #expect(setRuleResp.error == nil)
        #expect(setRuleResp.result?["label"]?["id"]?.stringValue == "Label_design")
        #expect(setRuleResp.result?["label"]?["autoApply"]?.boolValue == true)
        #expect(setRuleResp.result?["label"]?["aiRule"]?.stringValue == "Signage proofs, brand decks, and visual assets")

        // Clearing aiRule and turning autoApply off persists cleanly
        let clearRuleResp = await callRPC(server, id: 22, "mail.labels.setAiRule", [
            "accountId": .string(DemoMailService.freelance.id),
            "labelId": "Label_design",
            "autoApply": .bool(false),
            "aiRule": .null,
        ])
        #expect(clearRuleResp.error == nil)
        #expect(clearRuleResp.result?["label"]?["autoApply"]?.boolValue == false)
        #expect(clearRuleResp.result?["label"]?["aiRule"]?.isNull == true)

        // 3. mail.labels.dismissSuggestion removes the suggestion chip from Nadia's brief and emits mail.updated
        let nadiaKey = "\(DemoMailService.freelance.id)/nadia"
        let dismissResp = await callRPC(server, id: 23, "mail.labels.dismissSuggestion", [
            "threadKey": .string(nadiaKey),
            "labelId": "Label_design",
        ])
        #expect(dismissResp.error == nil)
        #expect(dismissResp.result?["ok"]?.boolValue == true)

        let snapAfterDismiss = await callRPC(server, id: 24, "mail.snapshot")
        let nadiaAfter = try #require(snapAfterDismiss.result?["rows"]?.arrayValue?.first { $0["thread"]?["id"]?.stringValue == "nadia" })
        let remainingSuggestions = try #require(nadiaAfter["brief"]?["suggestedLabels"]?.arrayValue)
        #expect(remainingSuggestions.isEmpty)

        // 4. Verify mail.updated(reason: "labels") notifications were emitted
        try await Task.sleep(nanoseconds: 50_000_000)
        let notes = await collector.all()
        let labelNotes = notes.filter { $0.method == "mail.updated" && $0.params?["reason"]?.stringValue == "labels" }
        #expect(labelNotes.count >= 3)

        // 5. Safety & validation guards: forbidden IDs -> -32022 SAFETY_VIOLATION, system IDs -> -32602 INVALID_PARAMS, unknown -> -32001 NOT_FOUND
        for forbidden in ["TRASH", "trash", "SPAM", "DRAFT", "BIN", "\\Deleted", "Deleted Items"] {
            let badRule = await callRPC(server, "mail.labels.setAiRule", [
                "accountId": .string(DemoMailService.freelance.id),
                "labelId": .string(forbidden),
                "autoApply": .bool(true),
                "aiRule": "Anything",
            ])
            #expect(badRule.error?.code == RPCErrorCode.safetyViolation)
            #expect(badRule.error?.data?["errorType"]?.stringValue == "SAFETY_VIOLATION")

            let badDismiss = await callRPC(server, "mail.labels.dismissSuggestion", [
                "threadKey": .string(nadiaKey),
                "labelId": .string(forbidden),
            ])
            #expect(badDismiss.error?.code == RPCErrorCode.safetyViolation)
            #expect(badDismiss.error?.data?["errorType"]?.stringValue == "SAFETY_VIOLATION")
        }

        for sys in ["INBOX", "UNREAD", "STARRED", "CATEGORY_PROMOTIONS"] {
            let sysRule = await callRPC(server, "mail.labels.setAiRule", [
                "accountId": .string(DemoMailService.freelance.id),
                "labelId": .string(sys),
                "autoApply": .bool(true),
            ])
            #expect(sysRule.error?.code == RPCErrorCode.invalidParams)

            let sysDismiss = await callRPC(server, "mail.labels.dismissSuggestion", [
                "threadKey": .string(nadiaKey),
                "labelId": .string(sys),
            ])
            #expect(sysDismiss.error?.code == RPCErrorCode.invalidParams)
        }

        let missingLabelRule = await callRPC(server, "mail.labels.setAiRule", [
            "accountId": .string(DemoMailService.freelance.id),
            "labelId": "Label_nonexistent",
            "autoApply": .bool(true),
        ])
        #expect(missingLabelRule.error?.code == RPCErrorCode.notFound)

        let missingThreadDismiss = await callRPC(server, "mail.labels.dismissSuggestion", [
            "threadKey": .string("\(DemoMailService.freelance.id)/missing-thread"),
            "labelId": "Label_design",
        ])
        #expect(missingThreadDismiss.error?.code == RPCErrorCode.notFound)

        await server.shutdown()
    }
}
