// Tests for IMAP PERMANENTFLAGS parsing, safe keyword sync, local-only fallback, and refusal of \Deleted flags.
import Foundation
import Testing
import WoozyMailCore
@testable import WoozyMailIMAP

struct IMAPMailboxPermanentFlagsTests {
    private func result(lines: [String], taggedText: String = "[READ-WRITE] SELECT completed") -> CommandResult {
        let untagged = lines.map { line in
            let values = (try? IMAPWire.parse(Data(line.utf8))) ?? []
            return UntaggedResponse(values: values, line: line)
        }
        return CommandResult(untagged: untagged, status: "OK", text: taggedText)
    }

    @Test func parsesPermanentFlagsWithCustomKeywordsWildcard() {
        let info = IMAPClient.mailboxInfo(result(lines: [
            "12 EXISTS",
            "OK [UIDVALIDITY 42] UIDs valid",
            "OK [UIDNEXT 99] Predicted next UID",
            "OK [PERMANENTFLAGS (\\Seen \\Flagged \\Answered \\*)] Flags permitted.",
        ]))
        #expect(info.exists == 12)
        #expect(info.uidValidity == 42)
        #expect(info.uidNext == 99)
        #expect(info.permanentFlags == ["\\Seen", "\\Flagged", "\\Answered", "\\*"])
        #expect(info.supportsCustomKeywords)
    }

    @Test func parsesPermanentFlagsWithoutCustomKeywordsWildcard() {
        let info = IMAPClient.mailboxInfo(result(lines: [
            "3 EXISTS",
            "OK [UIDVALIDITY 7] ok",
            "OK [PERMANENTFLAGS (\\Seen \\Flagged)] Limited",
        ]))
        #expect(info.permanentFlags == ["\\Seen", "\\Flagged"])
        #expect(!info.supportsCustomKeywords)
    }

    @Test func parsesEmptyOrAbsentPermanentFlagsAsUnsupported() {
        let empty = IMAPClient.mailboxInfo(result(lines: [
            "OK [PERMANENTFLAGS ()] No permanent flags permitted",
        ]))
        #expect(empty.permanentFlags.isEmpty)
        #expect(!empty.supportsCustomKeywords)

        let absent = IMAPClient.mailboxInfo(result(lines: [
            "5 EXISTS",
            "OK [UIDVALIDITY 11] ok",
        ]))
        #expect(absent.permanentFlags.isEmpty)
        #expect(!absent.supportsCustomKeywords)
    }

    @Test func parsesCaseInsensitiveAndTaggedPermanentFlags() {
        let lower = IMAPClient.mailboxInfo(result(lines: [
            "OK [permanentflags (\\Seen $Forwarded \\*)] ok",
        ]))
        #expect(lower.supportsCustomKeywords)
        #expect(lower.permanentFlags.contains("$Forwarded"))

        let tagged = IMAPClient.mailboxInfo(result(
            lines: ["1 EXISTS"],
            taggedText: "[PERMANENTFLAGS (\\Seen \\*)] SELECT completed"
        ))
        #expect(tagged.supportsCustomKeywords)
    }
}

struct IMAPKeywordTests {
    @Test func acceptsAndPreservesValidWoozyKeywords() throws {
        #expect(IMAPKeyword.isValidWoozyKeyword("$woozy_clients_1a2b3c4d"))
        #expect(try IMAPKeyword.validate("$woozy_clients_1a2b3c4d") == "$woozy_clients_1a2b3c4d")
        #expect(try IMAPKeyword.encode(labelID: "$woozy_clients_1a2b3c4d") == "$woozy_clients_1a2b3c4d")
        #expect(try IMAPKeyword.encode(labelID: "clients") == "$woozy_clients")
    }

    @Test func generatesDeterministicSafeIDsWithinMaxLength() throws {
        let id1 = try IMAPKeyword.makeID(forName: "Clients")
        let id2 = try IMAPKeyword.makeID(forName: "  Clients  ")
        #expect(id1 == id2)
        #expect(id1.hasPrefix("$woozy_clients_"))
        #expect(id1.count <= IMAPKeyword.maxLength)
        #expect(IMAPKeyword.isValidWoozyKeyword(id1))

        let nested = try IMAPKeyword.makeID(forName: "Uni/COMP2521 (2026)")
        #expect(nested.hasPrefix("$woozy_uni_comp2521_2026_"))
        #expect(IMAPKeyword.isValidWoozyKeyword(nested))

        let nonASCII = try IMAPKeyword.makeID(forName: "日本語ラベル")
        #expect(nonASCII.hasPrefix("$woozy_"))
        #expect(IMAPKeyword.isValidWoozyKeyword(nonASCII))

        let veryLong = try IMAPKeyword.makeID(forName: String(repeating: "a", count: 80))
        #expect(veryLong.count <= IMAPKeyword.maxLength)
        #expect(IMAPKeyword.isValidWoozyKeyword(veryLong))
    }

    @Test func rejectsDeletedAndForbiddenLabelsWithSafetyError() {
        for forbidden in ["\\Deleted", "\\deleted", "TRASH", "trash", "SPAM", "DRAFT", "BIN", "Deleted Items"] {
            #expect(!IMAPKeyword.isValidWoozyKeyword(forbidden))
            #expect(throws: MailLabelSafetyError.self) {
                _ = try IMAPKeyword.validate(forbidden)
            }
            #expect(throws: MailLabelSafetyError.self) {
                _ = try IMAPKeyword.encode(labelID: forbidden)
            }
            #expect(throws: MailLabelSafetyError.self) {
                _ = try IMAPKeyword.makeID(forName: forbidden)
            }
        }
    }

    @Test func rejectsSystemFlagsLeadingBackslashAndNonAtomCharacters() {
        let invalid = [
            "",
            "$woozy_",
            "\\Seen",
            "\\Flagged",
            "\\Draft",
            "\\Answered",
            "\\Recent",
            "\\*",
            "\\Custom",
            "INBOX",
            "SENT",
            "CATEGORY_PROMOTIONS",
            "$woozy_has space",
            "$woozy_paren(1)",
            "$woozy_paren)1",
            "$woozy_brace{1",
            "$woozy_wild*card",
            "$woozy_pct%card",
            "$woozy_quote\"x",
            "$woozy_slash\\x",
            "$woozy_bracket]x",
            "$woozy_line\r\n",
            "$woozy_café",
            "$woozy_" + String(repeating: "x", count: 50),
        ]
        for candidate in invalid {
            #expect(!IMAPKeyword.isValidWoozyKeyword(candidate))
            #expect(throws: (any Error).self) {
                _ = try IMAPKeyword.validate(candidate)
            }
            #expect(throws: (any Error).self) {
                _ = try IMAPKeyword.encode(labelID: candidate)
            }
        }
    }

    @Test func searchDefersLabelQueriesToLocalFiltering() {
        #expect(!IMAPSearch.canAnswer(MailQuery("label:work")))
        #expect(!IMAPSearch.canAnswer(MailQuery("label:\"Tax 2026\"")))
        #expect(!IMAPSearch.canAnswer(MailQuery("-label:receipts")))
        #expect(!IMAPSearch.canAnswer(MailQuery("label:work invoice")))
        #expect(!IMAPSearch.canAnswer(MailQuery("from:jo -label:muted")))
        #expect(IMAPSearch.canAnswer(MailQuery("from:jo invoice")))
    }

    @Test func providerMetadataAndOfflineValidationWorkCrossPlatform() async throws {
        let settings = IMAPAccountSettings(
            email: "alex@mail.example.com",
            label: "Studio",
            imap: ServerSettings(host: "imap.mail.example.com", port: 993, security: .tls, username: "alex@mail.example.com"),
            smtp: ServerSettings(host: "smtp.mail.example.com", port: 465, security: .tls, username: "alex@mail.example.com")
        )
        let provider = IMAPProvider(settings: settings, passwords: InMemoryPasswordStore([:]))
        #expect(provider.labelSyncMode == .keywordsIfSupported)
        #expect(try await provider.fetchLabels().isEmpty)

        // Before any server advertises \*, newly created labels default to local-only.
        let created = try await provider.createLabel(name: "Clients", colorHex: "#4986E7")
        #expect(created.id.hasPrefix("$woozy_clients_"))
        #expect(created.accountID == "alex@mail.example.com")
        #expect(created.name == "Clients")
        #expect(created.colorHex == "#4986e7")
        #expect(created.kind == .user)
        #expect(created.isLocalOnly)

        let renamed = try await provider.updateLabel(id: created.id, name: "VIP Clients", colorHex: "#16a766")
        #expect(renamed.id == created.id)
        #expect(renamed.name == "VIP Clients")
        #expect(renamed.colorHex == "#16a766")
        #expect(renamed.isLocalOnly)

        // Safety guards reject TRASH/SPAM/DRAFT/\Deleted before any network connection.
        await #expect(throws: MailLabelSafetyError.self) {
            _ = try await provider.createLabel(name: "Trash", colorHex: nil)
        }
        await #expect(throws: MailLabelSafetyError.self) {
            _ = try await provider.updateLabel(id: "TRASH", name: "Valid", colorHex: nil)
        }
        await #expect(throws: MailLabelSafetyError.self) {
            try await provider.modifyLabels(threadID: "t1", add: ["TRASH"], remove: [])
        }
        await #expect(throws: MailLabelSafetyError.self) {
            try await provider.modifyLabels(threadID: "t1", add: [], remove: ["\\Deleted"])
        }
        await #expect(throws: MailLabelSafetyError.self) {
            try await provider.modifyLabels(threadID: "t1", add: ["SPAM"], remove: [])
        }
        await #expect(throws: MailLabelSafetyError.self) {
            try await provider.modifyLabels(threadID: "t1", add: ["DRAFT"], remove: [])
        }
        await #expect(throws: MailError.self) {
            try await provider.modifyLabels(threadID: "t1", add: ["INBOX"], remove: [])
        }
    }
}

#if canImport(Network) && canImport(Security)
@Suite(.serialized) struct IMAPLabelsProviderTests {
    private func thread(_ threads: [MailThread], _ subject: String) -> MailThread? {
        threads.first { Threading.normalisedSubject($0.subject) == Threading.normalisedSubject(subject) }
    }

    @Test func syncsWoozyKeywordsWhenServerAdvertisesCustomKeywords() async throws {
        let h = try Harness { imap, _ in
            imap.permanentFlags = ["\\Seen", "\\Flagged", "\\*"]
            // Pre-seed a non-woozy keyword ($Forwarded) to confirm only $woozy_* enters MailThread.labelIDs.
            imap.mailbox("INBOX")?.messages[0].flags.insert("$Forwarded")
        }
        let provider = h.provider()
        let initial = try await provider.fetchInbox(limit: 10)
        let site = try #require(thread(initial, "Site walk Friday?"))
        #expect(site.labelIDs.isEmpty)

        // After seeing PERMANENTFLAGS (\*), createLabel marks isLocalOnly == false.
        let clients = try await provider.createLabel(name: "Clients", colorHex: "#4986e7")
        #expect(!clients.isLocalOnly)
        #expect(clients.id.hasPrefix("$woozy_clients_"))

        // Add keyword via modifyLabels -> UID STORE +FLAGS.SILENT ($woozy_clients_...).
        try await provider.modifyLabels(threadID: site.id, add: [clients.id], remove: [])

        let storesAfterAdd = h.imapSync { $0.stores }
        #expect(storesAfterAdd.contains("+FLAGS.SILENT (\(clients.id))"))
        #expect(!h.imapSync { $0.log.contains("UID COPY") || $0.log.contains("COPY") || $0.log.contains("UID EXPUNGE") || $0.log.contains("EXPUNGE") })
        #expect(!h.flags("INBOX", uid: 1).contains("\\Deleted"))
        #expect(h.flags("INBOX", uid: 1).contains(clients.id))
        #expect(h.flags("INBOX", uid: 3).contains(clients.id))

        // Fetch inbox & fetch thread both assemble the $woozy_* flag back into MailThread.labelIDs.
        let afterAdd = try await provider.fetchInbox(limit: 10)
        let reloadedSite = try #require(thread(afterAdd, "Site walk Friday?"))
        #expect(reloadedSite.labelIDs == [clients.id])
        let fetchedSingle = try await provider.fetchThread(id: site.id)
        #expect(fetchedSingle.labelIDs == [clients.id])

        // Update label keeps the same keyword ID and remains non-local-only.
        let renamed = try await provider.updateLabel(id: clients.id, name: "Key Clients", colorHex: "#16a766")
        #expect(renamed.id == clients.id)
        #expect(!renamed.isLocalOnly)

        // Remove keyword via modifyLabels -> UID STORE -FLAGS.SILENT ($woozy_clients_...).
        try await provider.modifyLabels(threadID: site.id, add: [], remove: [clients.id])
        #expect(h.imapSync { $0.stores }.contains("-FLAGS.SILENT (\(clients.id))"))
        #expect(!h.flags("INBOX", uid: 1).contains(clients.id))
        #expect(!h.flags("INBOX", uid: 3).contains(clients.id))

        let afterRemove = try await provider.fetchInbox(limit: 10)
        let clearedSite = try #require(thread(afterRemove, "Site walk Friday?"))
        #expect(clearedSite.labelIDs.isEmpty)
    }

    @Test func degradesGracefullyToLocalOnlyWhenServerLacksWildcardPermanentFlag() async throws {
        let h = try Harness { imap, _ in
            imap.permanentFlags = ["\\Seen", "\\Flagged"]
        }
        let provider = h.provider()
        let initial = try await provider.fetchInbox(limit: 10)
        let lunch = try #require(thread(initial, "Lunch"))

        let label = try await provider.createLabel(name: "Personal", colorHex: "#2da2bb")
        #expect(label.isLocalOnly)

        // Must succeed cleanly without throwing and without sending STORE, COPY, or EXPUNGE.
        try await provider.modifyLabels(threadID: lunch.id, add: [label.id], remove: [])
        #expect(h.imapSync { $0.stores }.isEmpty)
        #expect(!h.imapSync { $0.log.contains("UID COPY") || $0.log.contains("COPY") || $0.log.contains("UID EXPUNGE") || $0.log.contains("EXPUNGE") })
        #expect(!h.flags("INBOX", uid: 4).contains(label.id))
        #expect(!h.flags("INBOX", uid: 4).contains("\\Deleted"))
    }

    @Test func degradesGracefullyWhenServerRefusesCustomKeywordStoreWithNO() async throws {
        let h = try Harness { imap, _ in
            imap.permanentFlags = ["\\Seen", "\\Flagged", "\\*"]
            imap.refuseCustomKeywordStore = true
        }
        let provider = h.provider()
        let initial = try await provider.fetchInbox(limit: 10)
        let lunch = try #require(thread(initial, "Lunch"))

        let label = try await provider.createLabel(name: "Finance", colorHex: "#eaa041")
        #expect(!label.isLocalOnly)

        // Server answers NO to UID STORE with custom keyword: must not fail the user action.
        try await provider.modifyLabels(threadID: lunch.id, add: [label.id], remove: [])
        #expect(h.imapSync { $0.stores }.contains("+FLAGS.SILENT (\(label.id))"))
        #expect(!h.imapSync { $0.log.contains("UID COPY") || $0.log.contains("COPY") || $0.log.contains("UID EXPUNGE") || $0.log.contains("EXPUNGE") })

        // Subsequent createLabel reflects that custom keyword storage was refused.
        let next = try await provider.createLabel(name: "Receipts", colorHex: nil)
        #expect(next.isLocalOnly)
    }

    @Test func forbiddenLabelMutationsNeverTouchTheIMAPServer() async throws {
        let h = try Harness { imap, _ in
            imap.permanentFlags = ["\\Seen", "\\Flagged", "\\*"]
        }
        let provider = h.provider()

        for forbidden in ["TRASH", "SPAM", "DRAFT", "\\Deleted", "Deleted Items"] {
            await #expect(throws: MailLabelSafetyError.self) {
                try await provider.modifyLabels(threadID: "any-thread", add: [forbidden], remove: [])
            }
            await #expect(throws: MailLabelSafetyError.self) {
                try await provider.modifyLabels(threadID: "any-thread", add: [], remove: [forbidden])
            }
        }

        // Zero IMAP commands should have been transmitted at all.
        #expect(h.imapSync { $0.log }.isEmpty)
        #expect(h.imapSync { $0.stores }.isEmpty)
    }

    @Test func labelSearchQueriesDeferCleanlyWithoutSendingRemoteIMAPSearch() async throws {
        let h = try Harness()
        let provider = h.provider()
        #expect(try await provider.search("label:Clients", limit: 10).isEmpty)
        #expect(try await provider.search("-label:Receipts", limit: 10).isEmpty)
        #expect(try await provider.search("label:\"Tax 2026\" invoice", limit: 10).isEmpty)
        #expect(h.imapSync { $0.searches }.isEmpty)
    }
}
#endif
