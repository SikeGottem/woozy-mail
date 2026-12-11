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

    // MARK: - AI Label Rules, SuggestedLabel & MailLabelAI

    @Test func mailLabelAutoApplyAndAIRuleBackwardCompatibleCodable() throws {
        // Legacy JSON without autoApply or aiRule decodes with autoApply=false and aiRule=nil.
        let legacyJSON = Data(##"{"id":"Label_9","accountID":"USER@TEST.COM","name":"Receipts","colorHex":"#16a766"}"##.utf8)
        let decodedLegacy = try JSONDecoder().decode(MailLabel.self, from: legacyJSON)
        #expect(decodedLegacy.autoApply == false)
        #expect(decodedLegacy.aiRule == nil)

        // New JSON with autoApply and noisy aiRule normalizes aiRule cleanly and round-trips.
        let withRule = MailLabel(
            id: "Label_10",
            accountID: "User@Test.com",
            name: "Receipts",
            colorHex: "#16a766",
            autoApply: true,
            aiRule: "  Invoices,\nreceipts,\u{0007}   or billing\u{007F} notices  "
        )
        #expect(withRule.autoApply == true)
        #expect(withRule.aiRule == "Invoices, receipts, or billing notices")

        let encoded = try JSONEncoder().encode(withRule)
        let roundTripped = try JSONDecoder().decode(MailLabel.self, from: encoded)
        #expect(roundTripped == withRule)
        #expect(roundTripped.autoApply == true)
        #expect(roundTripped.aiRule == "Invoices, receipts, or billing notices")

        // Blank/control-only aiRule in JSON decodes as nil.
        let blankRuleJSON = Data(#"{"id":"Label_11","accountID":"user@test.com","name":"Clients","autoApply":true,"aiRule":"  \n\r\t  "}"#.utf8)
        let decodedBlank = try JSONDecoder().decode(MailLabel.self, from: blankRuleJSON)
        #expect(decodedBlank.autoApply == true)
        #expect(decodedBlank.aiRule == nil)
    }

    @Test func briefBackwardCompatibleCodableWithSuggestedLabels() throws {
        let brief = Brief(
            threadKey: "alex@example.com/t1",
            messageID: "m1",
            kind: .needsYou,
            ask: "Approve the invoice",
            want: "Nadia asks to approve Q4 invoice.",
            task: SuggestedTask(title: "Approve Q4 invoice"),
            suggestedLabels: [
                SuggestedLabel(labelID: "Label_1", confidence: 0.91, autoApplied: true),
                SuggestedLabel(labelID: "Label_2", confidence: 0.67, autoApplied: false),
            ],
            generatedAt: now
        )
        let encoded = try JSONEncoder().encode(brief)
        let roundTripped = try JSONDecoder().decode(Brief.self, from: encoded)
        #expect(roundTripped.suggestedLabels == brief.suggestedLabels)

        // Legacy cached Brief JSON without suggestedLabels decodes cleanly with suggestedLabels == nil.
        var json = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        json.removeValue(forKey: "suggestedLabels")
        let legacyData = try JSONSerialization.data(withJSONObject: json)
        let decodedLegacy = try JSONDecoder().decode(Brief.self, from: legacyData)
        #expect(decodedLegacy.suggestedLabels == nil)
    }

    @Test func suggestedLabelClampsAndDecodesDefaults() throws {
        #expect(SuggestedLabel(labelID: "L1", confidence: 1.8).confidence == 1.0)
        #expect(SuggestedLabel(labelID: "L1", confidence: -0.4).confidence == 0.0)
        #expect(SuggestedLabel(labelID: "L1", confidence: .nan).confidence == 0.0)
        #expect(SuggestedLabel(labelID: "L1", confidence: .infinity).confidence == 0.0)
        #expect(SuggestedLabel(labelID: "L1", confidence: 0.72).autoApplied == false)

        let minimal = Data(#"{"labelID":"L2"}"#.utf8)
        let decoded = try JSONDecoder().decode(SuggestedLabel.self, from: minimal)
        #expect(decoded.labelID == "L2")
        #expect(decoded.confidence == 0.0)
        #expect(decoded.autoApplied == false)

        let over = Data(#"{"labelID":"L3","confidence":4.5,"autoApplied":true}"#.utf8)
        let decodedOver = try JSONDecoder().decode(SuggestedLabel.self, from: over)
        #expect(decodedOver.confidence == 1.0)
        #expect(decodedOver.autoApplied == true)
    }

    @Test func mailLabelAIValidateRuleSanitizesAndCaps() {
        #expect(MailLabelAI.validateRule(nil) == nil)
        #expect(MailLabelAI.validateRule("") == nil)
        #expect(MailLabelAI.validateRule("   \n\r\t\u{0000}\u{0007}\u{007F}  ") == nil)
        #expect(MailLabelAI.validateRule("  Line 1\r\nLine 2\n  Line   3 ") == "Line 1 Line 2 Line 3")
        #expect(MailLabelAI.validateRule("Hello\u{0000}\u{001F}World\u{007F}!") == "HelloWorld!")

        let longRule = String(repeating: "x", count: 300)
        let validated = MailLabelAI.validateRule(longRule)
        #expect(validated?.count == MailLabelAI.maxRuleLength)
        #expect(MailLabelAI.maxRuleLength == 240)
    }

    @Test func mailLabelAICandidateLabelsFiltersSortsAndCaps() {
        var labels: [MailLabel] = [
            MailLabel(id: "TRASH", accountID: "a@b.com", name: "Trash", kind: .user, autoApply: true, aiRule: "junk"),
            MailLabel(id: "SPAM", accountID: "a@b.com", name: "Spam", kind: .user, autoApply: true),
            MailLabel(id: "INBOX", accountID: "a@b.com", name: "Inbox", kind: .user, autoApply: true),
            MailLabel(id: "CATEGORY_PROMOTIONS", accountID: "a@b.com", name: "Promos", kind: .user, autoApply: true),
            MailLabel(id: "Label_sys", accountID: "a@b.com", name: "SystemKind", kind: .system, autoApply: true),
            MailLabel(id: "Label_sneaky", accountID: "a@b.com", name: "Deleted Items", kind: .user, autoApply: true),
            MailLabel(id: "Label_plain_z", accountID: "a@b.com", name: "Zebra"),
            MailLabel(id: "Label_plain_a", accountID: "a@b.com", name: "Alpha"),
            MailLabel(id: "Label_rule_b", accountID: "a@b.com", name: "Billing", aiRule: "Invoices"),
            MailLabel(id: "Label_rule_a", accountID: "a@b.com", name: "Alerts", aiRule: "Alerts"),
            MailLabel(id: "Label_auto_plain", accountID: "a@b.com", name: "Travel", autoApply: true),
            MailLabel(id: "Label_auto_rule", accountID: "a@b.com", name: "Receipts", autoApply: true, aiRule: "Receipts"),
        ]
        for i in 1...20 {
            labels.append(MailLabel(id: "Extra_\(i)", accountID: "a@b.com", name: String(format: "ZExtra_%02d", i)))
        }

        let candidates = MailLabelAI.candidateLabels(from: labels)
        #expect(candidates.count == MailLabelAI.maxCandidateLabels)
        #expect(MailLabelAI.maxCandidateLabels == 16)
        #expect(candidates.allSatisfy { !MailLabelSafety.isSystemLabelID($0.id) && !MailLabelSafety.isForbiddenSafetyLabel($0.id) })
        #expect(candidates.allSatisfy { $0.id != "Label_sys" && $0.id != "Label_sneaky" })

        // Priority order: autoApply+rule, autoApply, rule (alphabetical), plain (alphabetical).
        #expect(candidates[0].id == "Label_auto_rule")
        #expect(candidates[1].id == "Label_auto_plain")
        #expect(candidates[2].id == "Label_rule_a")
        #expect(candidates[3].id == "Label_rule_b")
        #expect(candidates[4].id == "Label_plain_a")
        #expect(candidates[5].id == "Label_plain_z")
    }

    @Test func mailLabelAISanitizeSuggestionsEnforcesSafetyThresholdsDedupAndCap() {
        #expect(MailLabelAI.suggestThreshold == 0.55)
        #expect(MailLabelAI.autoApplyThreshold == 0.85)

        // Even if allowedIDs mistakenly includes forbidden/system IDs, sanitizeSuggestions must drop them.
        let allowed: Set<String> = [
            "TRASH", "SPAM", "DRAFT", "BIN", "\\Deleted", "Deleted Items",
            "INBOX", "SENT", "UNREAD", "STARRED", "IMPORTANT", "CHAT", "CATEGORY_PERSONAL",
            "Label_A", "Label_B", "Label_C", "Label_D", "Label_Low",
        ]
        let raw: [SuggestedLabel] = [
            SuggestedLabel(labelID: "TRASH", confidence: 0.99),
            SuggestedLabel(labelID: "SPAM", confidence: 0.98),
            SuggestedLabel(labelID: "DRAFT", confidence: 0.97),
            SuggestedLabel(labelID: "INBOX", confidence: 0.96),
            SuggestedLabel(labelID: "CATEGORY_PERSONAL", confidence: 0.95),
            SuggestedLabel(labelID: "Unknown_ID", confidence: 0.99),
            SuggestedLabel(labelID: "Label_Low", confidence: 0.549),
            SuggestedLabel(labelID: "Label_B", confidence: 0.60),
            SuggestedLabel(labelID: "Label_B", confidence: 0.88), // higher duplicate wins
            SuggestedLabel(labelID: "Label_C", confidence: 0.75),
            SuggestedLabel(labelID: "Label_A", confidence: 0.75), // tie-break ascending labelID
            SuggestedLabel(labelID: "Label_D", confidence: 0.55), // exact threshold, dropped by top-3 cap
        ]

        let sanitized = MailLabelAI.sanitizeSuggestions(raw, allowedIDs: allowed)
        #expect(sanitized.count == 3)
        #expect(sanitized.map(\.labelID) == ["Label_B", "Label_A", "Label_C"])
        #expect(sanitized[0].confidence == 0.88)
        #expect(sanitized[1].confidence == 0.75)
        #expect(sanitized[2].confidence == 0.75)

        // Exact threshold 0.55 is kept when within top 3.
        let exact = MailLabelAI.sanitizeSuggestions(
            [SuggestedLabel(labelID: "Label_D", confidence: 0.55)],
            allowedIDs: allowed
        )
        #expect(exact.count == 1)
        #expect(exact.first?.labelID == "Label_D")
    }
}
