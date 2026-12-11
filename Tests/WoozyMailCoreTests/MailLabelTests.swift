// Unit tests for MailLabel Codable migration, MailLabelPalette snapping, MailLabelSafety TRASH/SPAM/DRAFT guards, and label: query matching.
import Foundation
import Testing
import WoozyMailCore

@Suite struct MailLabelTests {
    private let now = Date(timeIntervalSince1970: 1_796_000_000)

    private func sampleThread(id: String = "t1", labelIDs: [String] = []) -> MailThread {
        let msg = MailMessage(
            id: "m1",
            threadID: id,
            from: MailAddress(name: "Nadia", email: "nadia@example.com"),
            to: [MailAddress(email: "alex@example.com")],
            subject: "Quarterly invoice",
            date: now,
            bodyText: "Here is the Q4 summary."
        )
        return MailThread(
            id: id,
            accountID: "alex@example.com",
            subject: "Quarterly invoice",
            messages: [msg],
            isUnread: true,
            labelIDs: labelIDs
        )
    }

    // MARK: - Codable Migration & Models

    @Test func legacyThreadJSONWithoutLabelIDsDecodesCleanly() throws {
        let thread = sampleThread(id: "legacy-1", labelIDs: ["Label_1"])
        let encoded = try JSONEncoder().encode(thread)
        var json = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        json.removeValue(forKey: "labelIDs")
        let legacyData = try JSONSerialization.data(withJSONObject: json)

        let decoded = try JSONDecoder().decode(MailThread.self, from: legacyData)
        #expect(decoded.id == "legacy-1")
        #expect(decoded.labelIDs.isEmpty)
    }

    @Test func threadJSONDecodingNormalizesAndStripsSystemLabels() throws {
        let thread = sampleThread(id: "norm-1")
        let encoded = try JSONEncoder().encode(thread)
        var json = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        json["labelIDs"] = ["TRASH", "INBOX", "CATEGORY_PROMOTIONS", "\\Deleted", "Label_2", "Label_1", "Label_1", "  "]
        let data = try JSONSerialization.data(withJSONObject: json)

        let decoded = try JSONDecoder().decode(MailThread.self, from: data)
        #expect(decoded.labelIDs == ["Label_1", "Label_2"])
    }

    @Test func threadInitNormalizesLabelIDs() {
        let thread = sampleThread(labelIDs: ["SPAM", "UNREAD", "Label_B", "Label_A", "Label_A"])
        #expect(thread.labelIDs == ["Label_A", "Label_B"])
    }

    @Test func mailLabelCodableAndHexNormalization() throws {
        let label = MailLabel(
            id: "Label_42",
            accountID: "Alex@Example.COM",
            name: "Clients",
            colorHex: " #4986E7 ",
            kind: .user,
            isLocalOnly: false
        )
        #expect(label.accountID == "alex@example.com")
        #expect(label.key == "alex@example.com/Label_42")
        #expect(label.colorHex == "#4986e7")

        let data = try JSONEncoder().encode(label)
        let roundTripped = try JSONDecoder().decode(MailLabel.self, from: data)
        #expect(roundTripped == label)

        // Minimal JSON without optional fields defaults kind=.user and isLocalOnly=false.
        let minimalJSON = Data(#"{"id":"Label_9","accountID":"USER@TEST.COM","name":"Receipts","colorHex":"4986E7"}"#.utf8)
        let decoded = try JSONDecoder().decode(MailLabel.self, from: minimalJSON)
        #expect(decoded.accountID == "user@test.com")
        #expect(decoded.colorHex == "#4986e7")
        #expect(decoded.kind == .user)
        #expect(decoded.isLocalOnly == false)

        // Malformed hex values normalize to nil.
        #expect(MailLabel.normalizedHex(nil) == nil)
        #expect(MailLabel.normalizedHex("") == nil)
        #expect(MailLabel.normalizedHex("#12345") == nil)
        #expect(MailLabel.normalizedHex("#1234567") == nil)
        #expect(MailLabel.normalizedHex("#zzzzzz") == nil)
        #expect(MailLabel.normalizedHex("red") == nil)
        #expect(MailLabel.normalizedHex("16A766") == "#16a766")
    }

    @Test func inboxSnapshotDefaultsAndLabelUnreadCounts() {
        let empty = InboxSnapshot()
        #expect(empty.labels.isEmpty)
        #expect(empty.labelCounts.isEmpty)
        #expect(empty.labelUnreadCounts.isEmpty)

        let label = MailLabel(id: "Label_1", accountID: "alex@example.com", name: "Clients", colorHex: "#4986e7")
        let snapshot = InboxSnapshot(
            labels: [label],
            labelCounts: [label.key: 7],
            labelUnreadCounts: [label.key: 2]
        )
        #expect(snapshot.labels == [label])
        #expect(snapshot.labelCounts[label.key] == 7)
        #expect(snapshot.labelUnreadCounts[label.key] == 2)
    }

    // MARK: - MailLabelPalette

    @Test func paletteHas12UniqueSwatchesAndNearestSnapWorks() {
        #expect(MailLabelPalette.swatches.count == 12)
        #expect(Set(MailLabelPalette.swatches.map(\.hex)).count == 12)
        for swatch in MailLabelPalette.swatches {
            #expect(MailLabel.normalizedHex(swatch.hex) == swatch.hex)
            #expect(MailLabel.normalizedHex(swatch.gmailTextHex) == swatch.gmailTextHex)
            #expect(MailLabelPalette.nearestSwatch(for: swatch.hex) == swatch)
            #expect(MailLabelPalette.nearestSwatch(for: swatch.hex.uppercased()) == swatch)
        }

        // RGB snapping for arbitrary colors.
        #expect(MailLabelPalette.nearestSwatch(for: "#d03820")?.name == "Crimson")
        #expect(MailLabelPalette.nearestSwatch(for: "#4080e0")?.name == "Cobalt")
        #expect(MailLabelPalette.nearestSwatch(for: "#606060")?.name == "Slate")
        #expect(MailLabelPalette.nearestSwatch(for: "not-a-color") == nil)
        #expect(MailLabelPalette.nearestSwatch(for: nil) == nil)
    }

    @Test func outlookPresetMappingCoversPreset0ThroughPreset24() {
        for i in 0...24 {
            let hex = MailLabelPalette.hex(forOutlookPreset: "preset\(i)")
            #expect(hex != nil, "preset\(i) should map to a hex color")
            #expect(MailLabel.normalizedHex(hex) == hex)
        }
        #expect(MailLabelPalette.hex(forOutlookPreset: "PRESET7") == "#4986e7")
        #expect(MailLabelPalette.hex(forOutlookPreset: "preset99") == nil)
        #expect(MailLabelPalette.hex(forOutlookPreset: nil) == nil)
    }

    // MARK: - MailLabelSafety Guards

    @Test func validateMutationBlocksForbiddenTrashSpamDraftInAddAndRemove() {
        let forbidden = [
            "TRASH", "trash", "Trash", "BIN", "SPAM", "spam", "JUNK",
            "DRAFT", "draft", "DRAFTS", "DELETED", "\\Deleted", "Deleted Items", "Junk Email",
        ]
        for id in forbidden {
            #expect(MailLabelSafety.isForbiddenSafetyLabel(id), "\(id) must be flagged as forbidden")
            #expect(MailLabelSafety.isSystemLabelID(id), "\(id) must also be treated as system")

            #expect(throws: MailLabelSafetyError.self) {
                try MailLabelSafety.validateMutation(add: [id], remove: [])
            }
            #expect(throws: MailLabelSafetyError.self) {
                try MailLabelSafety.validateMutation(add: [], remove: [id])
            }
        }
    }

    @Test func validateMutationRejectsSystemIDsEmptyAndControlChars() {
        let systemIDs = [
            "INBOX", "inbox", "SENT", "UNREAD", "STARRED", "IMPORTANT", "CHAT",
            "CATEGORY_PERSONAL", "CATEGORY_PROMOTIONS", "CATEGORY_CUSTOM",
            "\\Seen", "\\Flagged", "\\Answered", "\\Draft", "\\Recent",
        ]
        for id in systemIDs {
            #expect(!MailLabelSafety.isForbiddenSafetyLabel(id))
            #expect(MailLabelSafety.isSystemLabelID(id))
            #expect(throws: MailError.self) {
                try MailLabelSafety.validateMutation(add: [id], remove: [])
            }
            #expect(throws: MailError.self) {
                try MailLabelSafety.validateMutation(add: [], remove: [id])
            }
        }

        let invalid = ["", "   ", "Label\u{0007}", "Label\0", "Label\n1", "Label_1\n", "Label\u{007F}"]
        for id in invalid {
            #expect(throws: MailError.self) {
                try MailLabelSafety.validateMutation(add: [id], remove: [])
            }
        }
    }

    @Test func validateMutationAcceptsValidUserLabelIDs() throws {
        try MailLabelSafety.validateMutation(
            add: ["Label_123", "Clients", "$woozy_clients_a1b2"],
            remove: ["Label_456", "Finance/Tax"]
        )
        try MailLabelSafety.validateMutation(add: [], remove: [])
    }

    @Test func validateLabelNameEnforcesSafetyAndLengthRules() throws {
        #expect(try MailLabelSafety.validateLabelName("  Clients  ") == "Clients")
        #expect(try MailLabelSafety.validateLabelName("Uni/COMP2521") == "Uni/COMP2521")
        #expect(try MailLabelSafety.validateLabelName(String(repeating: "a", count: 80)).count == 80)

        #expect(throws: MailError.self) { _ = try MailLabelSafety.validateLabelName("") }
        #expect(throws: MailError.self) { _ = try MailLabelSafety.validateLabelName("   ") }
        #expect(throws: MailError.self) { _ = try MailLabelSafety.validateLabelName(String(repeating: "a", count: 81)) }
        #expect(throws: MailError.self) { _ = try MailLabelSafety.validateLabelName("Bad\nName") }
        #expect(throws: MailError.self) { _ = try MailLabelSafety.validateLabelName("Bad\tName") }
        #expect(throws: MailError.self) { _ = try MailLabelSafety.validateLabelName("Bad\0Name") }
        #expect(throws: MailError.self) { _ = try MailLabelSafety.validateLabelName("Inbox") }
        #expect(throws: MailError.self) { _ = try MailLabelSafety.validateLabelName("Starred") }
        #expect(throws: MailError.self) { _ = try MailLabelSafety.validateLabelName("CATEGORY_SOCIAL") }

        #expect(throws: MailLabelSafetyError.self) { _ = try MailLabelSafety.validateLabelName("Trash") }
        #expect(throws: MailLabelSafetyError.self) { _ = try MailLabelSafety.validateLabelName("SPAM") }
        #expect(throws: MailLabelSafetyError.self) { _ = try MailLabelSafety.validateLabelName("Draft") }
        #expect(throws: MailLabelSafetyError.self) { _ = try MailLabelSafety.validateLabelName("Deleted Items") }
    }

    // MARK: - MailQuery label: and -label:

    @Test func queryParsesLabelAndExcludedLabelOperators() {
        let q = MailQuery(#"label:work label:"Tax 2026" -label:receipts LABEL:“Finance/Tax” invoice"#)
        #expect(q.labels == ["work", "Tax 2026", "Finance/Tax"])
        #expect(q.excludedLabels == ["receipts"])
        #expect(q.words == ["invoice"])
        #expect(q.unsupported.isEmpty)
        #expect(!q.isEmpty)

        let pureLabel = MailQuery("label:work")
        #expect(pureLabel.labels == ["work"])
        #expect(!pureLabel.isEmpty)
        #expect(!pureLabel.hasText)
        #expect(pureLabel.unsupported.isEmpty)

        // Halfway-typed operator looks for nothing yet.
        #expect(MailQuery("label:").isEmpty)
        #expect(MailQuery("label: ").isEmpty)
    }

    @Test func queryMatchesLabelsByIDNameDiacriticsAndGmailNormalization() {
        let thread = sampleThread(labelIDs: ["Label_1", "Label_2", "Label_3", "Label_4"])
        let names: [String: String] = [
            "Label_1": "Clients",
            "Label_2": "Tax 2026",
            "Label_3": "Finance/Tax",
            "Label_4": "Café",
        ]

        // Match by provider ID (case-insensitive) without needing labelNamesByID.
        #expect(MailQuery("label:Label_1").matches(thread, inInbox: true, now: now))
        #expect(MailQuery("label:label_1").matches(thread, inInbox: true, now: now))
        #expect(!MailQuery("label:Label_99").matches(thread, inInbox: true, now: now))

        // Match by display name (case & diacritic insensitive).
        #expect(MailQuery("label:clients").matches(thread, inInbox: true, now: now, labelNamesByID: names))
        #expect(MailQuery(#"label:"Tax 2026""#).matches(thread, inInbox: true, now: now, labelNamesByID: names))
        #expect(MailQuery("label:cafe").matches(thread, inInbox: true, now: now, labelNamesByID: names))

        // Gmail space/slash-to-hyphen normalization.
        #expect(MailQuery("label:tax-2026").matches(thread, inInbox: true, now: now, labelNamesByID: names))
        #expect(MailQuery("label:finance-tax").matches(thread, inInbox: true, now: now, labelNamesByID: names))
        #expect(MailQuery("label:Finance/Tax").matches(thread, inInbox: true, now: now, labelNamesByID: names))

        // Exact match only (partial prefix must not match).
        #expect(!MailQuery("label:Client").matches(thread, inInbox: true, now: now, labelNamesByID: names))

        // Multiple required labels (AND) and combined text terms.
        #expect(MailQuery("label:clients label:tax-2026 invoice").matches(thread, inInbox: true, now: now, labelNamesByID: names))
        #expect(!MailQuery("label:clients label:missing").matches(thread, inInbox: true, now: now, labelNamesByID: names))

        // Excluded labels (-label:).
        #expect(!MailQuery("-label:clients").matches(thread, inInbox: true, now: now, labelNamesByID: names))
        #expect(!MailQuery("-label:Label_1").matches(thread, inInbox: true, now: now, labelNamesByID: names))
        #expect(!MailQuery("-label:tax-2026").matches(thread, inInbox: true, now: now, labelNamesByID: names))
        #expect(MailQuery("label:clients -label:receipts").matches(thread, inInbox: true, now: now, labelNamesByID: names))
    }

    // MARK: - Protocol Backward-Compatible Defaults

    private struct MinimalProvider: MailProvider {
        let account = MailAccount(email: "alex@example.com", kind: .imap, label: "Work")
        func fetchInbox(limit: Int) async throws -> [MailThread] { [] }
        func fetchThread(id: String) async throws -> MailThread { throw MailError("stub") }
        func sendReply(threadID: String, body: String, replyAll: Bool, attachments: [URL], answering: String?) async throws -> String { "" }
        func sendNew(to: [String], cc: [String], bcc: [String], subject: String, body: String, attachments: [URL]) async throws -> String { "" }
        func archive(threadID: String) async throws {}
        func unarchive(threadID: String) async throws {}
        func markRead(threadID: String) async throws {}
        func markUnread(threadID: String) async throws {}
        func setStarred(threadID: String, _ on: Bool) async throws {}
        func search(_ query: String, limit: Int) async throws -> [MailThread] { [] }
        func attachment(messageID: String, attachmentID: String, name: String) async throws -> URL { throw MailError("stub") }
    }

    @Test func mailProviderDefaultLabelImplementationsAreSafeAndBackwardCompatible() async throws {
        let provider = MinimalProvider()
        #expect(provider.labelSyncMode == .localOnly)
        #expect(try await provider.fetchLabels().isEmpty)
        await #expect(throws: MailError.self) {
            _ = try await provider.createLabel(name: "Clients", colorHex: nil)
        }
        await #expect(throws: MailError.self) {
            _ = try await provider.updateLabel(id: "L1", name: "Clients", colorHex: nil)
        }
        // Valid mutation succeeds as no-op; TRASH still throws MailLabelSafetyError.
        try await provider.modifyLabels(threadID: "t1", add: ["L1"], remove: [])
        await #expect(throws: MailLabelSafetyError.self) {
            try await provider.modifyLabels(threadID: "t1", add: ["TRASH"], remove: [])
        }
    }
}
