// Checks the IMAP target's pure parts without a server: threading, MIME reading, BODYSTRUCTURE, the wire format, message writing, accounts.json, the provider table and the password store fake.
import Foundation
import Testing
import WoozyMailCore
@testable import WoozyMailIMAP

private func stored(_ uid: Int, mailbox: String = "INBOX", headers: [String]) -> StoredMessage {
    StoredMessage(location: MessageLocation(mailbox: mailbox, uidValidity: 1, uid: uid),
                  headers: MailHeaders(Data((headers.joined(separator: "\r\n") + "\r\n\r\n").utf8)), parts: [], internalDate: nil, size: 0)
}

struct ThreadingTests {
    let me: Set<String> = ["alex@mail.example.com"]

    @Test func referencesJoinAnswersEvenWithoutTheMessageTheyAnswer() {
        let a = stored(1, headers: ["Message-ID: <r1@example.org>", "Subject: One", "From: a@example.org", "Date: Mon, 30 Nov 2026 09:00:00 +1100",
                                    "References: <root@example.org>"])
        let b = stored(2, headers: ["Message-ID: <r2@example.org>", "Subject: Re: One", "From: b@example.org", "Date: Tue, 1 Dec 2026 09:00:00 +1100",
                                    "In-Reply-To: <root@example.org>"])
        let c = stored(3, headers: ["Message-ID: <x@example.org>", "Subject: Other", "From: c@example.org", "Date: Wed, 2 Dec 2026 09:00:00 +1100"])
        let groups = Threading.group([a, b, c], me: me)
        #expect(groups.count == 2)
        #expect(groups[0].messages.map(\.location.uid) == [3])
        #expect(groups[1].messages.map(\.location.uid) == [1, 2])
        // Named after the first message both answer, which neither of them is.
        #expect(Threading.root(ofThreadID: groups[1].id) == "<root@example.org>")
    }

    @Test func theIDDoesNotChangeWhenTheOldestMessageLeavesTheWindow() {
        let first = stored(1, headers: ["Message-ID: <m1@example.org>", "From: a@example.org", "Date: Mon, 30 Nov 2026 09:00:00 +1100"])
        let second = stored(2, headers: ["Message-ID: <m2@example.org>", "From: b@example.org", "Date: Tue, 1 Dec 2026 09:00:00 +1100",
                                         "In-Reply-To: <m1@example.org>", "References: <m1@example.org>"])
        let third = stored(3, headers: ["Message-ID: <m3@example.org>", "From: a@example.org", "Date: Wed, 2 Dec 2026 09:00:00 +1100",
                                        "References: <m1@example.org> <m2@example.org>"])
        let whole = Threading.group([first, second, third], me: me)
        let later = Threading.group([second, third], me: me)
        #expect(whole.count == 1 && later.count == 1)
        #expect(whole[0].id == later[0].id)
    }

    @Test func subjectFallbackNeedsAReplyAndTheSamePeople() {
        let a = stored(1, headers: ["Message-ID: <s1@example.org>", "Subject: Lunch", "From: jo@example.org", "To: alex@mail.example.com",
                                    "Date: Mon, 30 Nov 2026 09:00:00 +1100"])
        let b = stored(2, headers: ["Message-ID: <s2@example.org>", "Subject: RE: Lunch", "From: alex@mail.example.com", "To: jo@example.org",
                                    "Date: Tue, 1 Dec 2026 09:00:00 +1100"])
        let stranger = stored(3, headers: ["Message-ID: <s3@example.org>", "Subject: Re: Lunch", "From: kim@example.org",
                                           "Date: Wed, 2 Dec 2026 09:00:00 +1100"])
        let notAReply = stored(4, headers: ["Message-ID: <s4@example.org>", "Subject: Lunch", "From: jo@example.org", "To: alex@mail.example.com",
                                            "Date: Thu, 3 Dec 2026 09:00:00 +1100"])
        let groups = Threading.group([a, b, stranger], me: me)
        #expect(groups.count == 2)
        #expect(groups.contains { $0.messages.map(\.location.uid) == [1, 2] })
        // Two separate "Lunch" emails with no reply between them stay apart.
        #expect(Threading.group([a, notAReply], me: me).count == 2)
    }

    @Test func theSameMessageInTwoMailboxesIsOne() {
        let inbox = stored(1, headers: ["Message-ID: <d@example.org>", "From: alex@mail.example.com", "Date: Mon, 30 Nov 2026 09:00:00 +1100"])
        let sent = stored(9, mailbox: "Sent", headers: ["Message-ID: <d@example.org>", "From: alex@mail.example.com", "Date: Mon, 30 Nov 2026 09:00:00 +1100"])
        #expect(Threading.group([inbox, sent], me: me).count == 1)
    }

    @Test func aMessageWithNoIDIsNamedByWhereItIs() {
        let bare = stored(7, headers: ["From: a@example.org", "Subject: hi"])
        let groups = Threading.group([bare], me: me)
        #expect(groups[0].id.hasPrefix("u"))
        #expect(Threading.location(ofThreadID: groups[0].id) == bare.location)
        #expect(bare.appID.hasPrefix("u:"))
    }

    @Test func subjectsNormalise() {
        #expect(Threading.normalisedSubject("Re: Fwd: RE[2]: Lunch?") == "lunch?")
        #expect(Threading.isReply("AW: Termin"))
        #expect(!Threading.isReply("Fwd: Termin"))
    }
}

struct MIMETests {
    @Test func encodedWordsDecodeAndJoin() {
        #expect(MIME.decodeWords("=?UTF-8?B?Q2Fmw6k=?= =?UTF-8?Q?_plans?=") == "Café plans")
        #expect(MIME.decodeWords("=?iso-8859-1?q?Caf=E9?= time") == "Café time")
        #expect(MIME.decodeWords("plain") == "plain")
    }

    @Test func quotedPrintableAndBase64() {
        #expect(String(decoding: MIME.quotedPrintable(Data("a=3Db soft=\r\nbreak caf=C3=A9".utf8)), as: UTF8.self) == "a=b softbreak café")
        #expect(String(decoding: MIME.base64(Data("aGVs\r\nbG8=".utf8)), as: UTF8.self) == "hello")
        #expect(MIME.decode(Data([0x63, 0x61, 0x66, 0xE9]), charset: "ISO-8859-1") == "café")
        #expect(MIME.decode(Data([0x63, 0x61, 0x66, 0xE9]), charset: "x-unknown") == "café")
    }

    @Test func addressesWithQuotesCommentsAndWords() {
        let list = MIME.addresses(#""Holt, Maren" <maren@studio.example.com>, jo@example.org (Jo Park), =?UTF-8?B?Wm/Dqw==?= <zoe@example.org>"#)
        #expect(list.map(\.email) == ["maren@studio.example.com", "jo@example.org", "zoe@example.org"])
        #expect(list.map(\.name) == ["Holt, Maren", "Jo Park", "Zoë"])
        #expect(MIME.addresses("undisclosed-recipients:;").isEmpty)
    }

    @Test func headersUnfoldAndIDsRead() {
        let headers = MailHeaders(Data("Subject: a long\r\n subject\r\nReferences: <a@x.example>\r\n\t<b@x.example>\r\n\r\nBody: no\r\n".utf8))
        #expect(headers.first("subject") == "a long subject")
        #expect(MIME.messageIDs(headers.first("References")) == ["<a@x.example>", "<b@x.example>"])
        #expect(headers.first("Body") == nil)
    }

    @Test func datesRead() {
        #expect(MIME.parseDate("Mon, 30 Nov 2026 09:00:00 +1100 (AEDT)") == Date(timeIntervalSince1970: 1795989600))
        #expect(MIME.parseDate("30 Nov 2026 09:00 +1100") != nil)
        #expect(MIME.parseInternalDate("07-Dec-2026 10:00:00 +1100") != nil)
    }
}

struct WireTests {
    @Test func responsesParseWithLiteralsAndBrackets() throws {
        let raw = Data("* 3 FETCH (UID 9 FLAGS (\\Seen \\Flagged) BODY[HEADER.FIELDS (SUBJECT)] {12}\r\nSubject: x\r\n BODY[1]<0> NIL)".utf8)
        let values = try IMAPWire.parse(raw.dropFirst(2))
        #expect(values[0].int == 3)
        let items = FetchItems(values[2].list ?? [])
        #expect(items.uid == 9)
        #expect(items.flags == ["\\Seen", "\\Flagged"])
        #expect(items.section("HEADER.FIELDS (SUBJECT)") == Data("Subject: x\r\n".utf8))
    }

    @Test func aLiteralThatLiesAboutItsLengthIsHarmless() {
        _ = try? IMAPWire.parse(Data("(a {999999}\r\nshort".utf8))
        _ = try? IMAPWire.parse(Data("{".utf8))
        _ = try? IMAPWire.parse(Data("{12".utf8))
        _ = try? IMAPWire.parse(Data([0x16, 0x03, 0x01, 0x7b, 0x28, 0x22]))
    }

    @Test func argumentsAreQuotedAndNeverCarryALineBreak() throws {
        #expect(try IMAPWire.quoted(#"a "b" \c"#) == #""a \"b\" \\c""#)
        #expect(throws: MailError.self) { try IMAPWire.quoted("a\r\nW9 LOGOUT") }
        #expect(IMAPWire.needsLiteral("café"))
        #expect(!IMAPWire.needsLiteral("cafe"))
        #expect(!IMAPClient.isSet("1:4 UID"))
        #expect(IMAPClient.isSet("1:4,7,9:*"))
    }

    @Test func mailboxNamesUseModifiedUTF7() {
        #expect(IMAPWire.encodeMailbox("Entwürfe") == "Entw&APw-rfe")
        #expect(IMAPWire.decodeMailbox("Entw&APw-rfe") == "Entwürfe")
        #expect(IMAPWire.encodeMailbox("A&B") == "A&-B")
        #expect(IMAPWire.decodeMailbox("A&-B") == "A&B")
    }

    @Test func bodyStructurePartsAndLayout() throws {
        let text = #"((("TEXT" "PLAIN" ("CHARSET" "utf-8") NIL NIL "QUOTED-PRINTABLE" 20 2 NIL NIL NIL NIL)("TEXT" "HTML" ("CHARSET" "utf-8") NIL NIL "7BIT" 40 1 NIL NIL NIL NIL) "ALTERNATIVE" NIL NIL NIL NIL)("IMAGE" "PNG" ("NAME" "logo.png") "<logo@x>" NIL "BASE64" 100 NIL ("INLINE" NIL) NIL NIL)("APPLICATION" "PDF" ("NAME" "=?UTF-8?B?UGzDpG4ucGRm?=") NIL NIL "BASE64" 300 NIL ("ATTACHMENT" ("FILENAME*" "utf-8''Pl%C3%A4n.pdf")) NIL NIL) "MIXED" NIL NIL NIL NIL)"#
        let parts = BodyStructure.parts(try IMAPWire.parse(Data(text.utf8))[0])
        #expect(parts.map(\.section) == ["1.1", "1.2", "2", "3"])
        let layout = BodyStructure.layout(parts)
        #expect(layout.plain?.section == "1.1")
        #expect(layout.plain?.encoding == "quoted-printable")
        #expect(layout.html?.section == "1.2")
        #expect(layout.files.map(\.section) == ["3"])
        #expect(layout.files.first?.filename == "Plän.pdf")
        let single = BodyStructure.parts(try IMAPWire.parse(Data(#"("TEXT" "PLAIN" NIL NIL NIL "7BIT" 5 1 NIL NIL NIL NIL)"#.utf8))[0])
        #expect(single.map(\.section) == ["1"])
    }

    @Test func attachmentReferencesRoundTrip() {
        let ref = AttachmentRef(location: MessageLocation(mailbox: "Old Mail/2026", uidValidity: 9, uid: 42), section: "1.2", encoding: "base64")
        #expect(AttachmentRef(token: ref.token) == ref)
        #expect(AttachmentRef(token: "nonsense") == nil)
        #expect(AttachmentRef(token: ref.location.token + ".1] BODY[.x") == nil)
    }
}

struct OutgoingTests {
    @Test func quotedPrintableKeepsLinesShortAndEscapes() {
        let long = String(repeating: "word ", count: 40)
        let encoded = OutgoingMessage.quotedPrintable(long + "\nend = é \n.dot")
        for line in encoded.components(separatedBy: "\r\n") { #expect(line.count <= 76) }
        #expect(encoded.hasSuffix("end =3D =C3=A9=20\r\n.dot"))
        #expect(String(decoding: MIME.quotedPrintable(Data(encoded.utf8)), as: UTF8.self) == (long + "\r\nend = é \r\n.dot"))
    }

    @Test func dotStuffingDoublesLeadingDots() {
        let stuffed = SMTPClient.dotStuffed(Data(".a\r\nb\n..c\r\n".utf8))
        #expect(String(decoding: stuffed, as: UTF8.self) == "..a\r\nb\r\n...c")
    }

    @Test func encodedWordsNeverSplitACharacter() {
        let subject = String(repeating: "é", count: 40)
        let words = OutgoingMessage.encodedWords(subject)
        #expect(MIME.decodeWords(words) == subject)
        for word in words.split(separator: " ") { #expect(word.count <= 75) }
    }

    @Test func namesAreQuotedOrEncoded() {
        #expect(OutgoingMessage.address(MailAddress(name: #"Holt, "M""#, email: "m@example.org")) == #""Holt, \"M\"" <m@example.org>"#)
        #expect(OutgoingMessage.address(MailAddress(name: "Zoë", email: "z@example.org")) == "=?UTF-8?B?Wm/Dqw==?= <z@example.org>")
        #expect(OutgoingMessage.nameParameter("filename", "Plän.pdf") == "filename*=utf-8''Pl%C3%A4n.pdf")
    }
}

struct AccountsTests {
    private func tempHome() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-imap-accounts-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private let sample = IMAPAccountSettings(
        email: "alex@mail.example.com", label: "Studio",
        imap: ServerSettings(host: "imap.mail.example.com", port: 993, security: .tls, username: "alex"),
        smtp: ServerSettings(host: "smtp.mail.example.com", port: 587, security: .startTLS, username: "alex@mail.example.com"))

    @Test func roundTripKeepsEveryOtherKeyAndNoPassword() throws {
        let home = try tempHome()
        let original = #"{"outlook": {"clientID": "abc", "accounts": []}, "gmail": {"accounts": [{"email": "a@example.com"}]}, "theme": "paper"}"#
        try Data(original.utf8).write(to: IMAPAccounts.file(home: home))
        try IMAPAccounts.upsert(sample, home: home)
        #expect(IMAPAccounts.load(home: home) == [sample])
        let root = try JSONSerialization.jsonObject(with: Data(contentsOf: IMAPAccounts.file(home: home))) as! [String: Any]
        #expect(root["theme"] as? String == "paper")
        #expect((root["outlook"] as? [String: Any])?["clientID"] as? String == "abc")
        #expect(root["gmail"] != nil)
        let text = try String(contentsOf: IMAPAccounts.file(home: home), encoding: .utf8)
        #expect(!text.lowercased().contains("password"))
        #expect(text.contains("\"starttls\""))
        let attributes = try FileManager.default.attributesOfItem(atPath: IMAPAccounts.file(home: home).path)
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)

        var changed = sample
        changed.label = "Work"
        try IMAPAccounts.upsert(changed, home: home)
        #expect(IMAPAccounts.load(home: home).map(\.label) == ["Work"])
        try IMAPAccounts.remove(email: "ALEX@mail.example.com", home: home)
        #expect(IMAPAccounts.load(home: home).isEmpty)
        #expect((try JSONSerialization.jsonObject(with: Data(contentsOf: IMAPAccounts.file(home: home))) as! [String: Any])["theme"] as? String == "paper")
    }

    @Test func aPlainTextSecurityValueOrAPasswordInTheFileIsNeverUsed() throws {
        let home = try tempHome()
        let text = #"""
        {"imap": {"accounts": [
          {"email": "a@example.com", "label": "A", "password": "never-read",
           "imap": {"host": "imap.example.com", "port": 143, "security": "none", "username": "a"},
           "smtp": {"host": "smtp.example.com", "port": 25, "security": "tls", "username": "a"}},
          {"email": "b@example.com", "label": "B", "password": "never-read",
           "imap": {"host": "imap.example.com", "port": 993, "security": "tls", "username": "b"},
           "smtp": {"host": "smtp.example.com", "port": 465, "security": "tls", "username": "b"}}
        ]}}
        """#
        try Data(text.utf8).write(to: IMAPAccounts.file(home: home))
        let loaded = IMAPAccounts.load(home: home)
        #expect(loaded.map(\.email) == ["b@example.com"])
        #expect(!"\(loaded)".contains("never-read"))
        // Saving it back drops the stray password.
        try IMAPAccounts.save(loaded, home: home)
        #expect(!(try String(contentsOf: IMAPAccounts.file(home: home), encoding: .utf8)).contains("never-read"))
    }

    @Test func badHostsAreNotUsable() {
        #expect(!ServerSettings(host: "imap.example.com/evil", port: 993, security: .tls, username: "a").isUsable)
        #expect(!ServerSettings(host: "imap.example.com", port: 0, security: .tls, username: "a").isUsable)
        #expect(!ServerSettings(host: "imap.example.com", port: 993, security: .tls, username: "a\r\nb").isUsable)
        #expect(ServerSettings(host: "imap.example.com", port: 993, security: .tls, username: "a").isUsable)
    }

    @Test func accountsAreIMAPKind() {
        #expect(sample.account.kind == .imap)
        #expect(sample.account.id == "alex@mail.example.com")
    }
}

struct ProviderTableTests {
    @Test func iCloudUsesTheNameForIMAPAndTheAddressForSMTP() throws {
        let entry = try #require(ProviderTable.lookup(email: "kim.lee@icloud.com"))
        #expect(entry.isKnown)
        #expect(entry.imap == ServerSettings(host: "imap.mail.me.com", port: 993, security: .tls, username: "kim.lee"))
        #expect(entry.smtp == ServerSettings(host: "smtp.mail.me.com", port: 587, security: .startTLS, username: "kim.lee@icloud.com"))
        #expect(ProviderTable.lookup(email: "kim@me.com")?.name == "iCloud")
    }

    @Test func fastmailAndYahoo() throws {
        let fast = try #require(ProviderTable.lookup(email: "kim@fastmail.com"))
        #expect(fast.imap.host == "imap.fastmail.com" && fast.smtp.host == "smtp.fastmail.com" && fast.smtp.port == 465 && fast.smtp.security == .tls)
        let yahoo = try #require(ProviderTable.lookup(email: "kim@yahoo.co.uk"))
        #expect(yahoo.imap.host == "imap.mail.yahoo.com" && yahoo.smtp.host == "smtp.mail.yahoo.com" && yahoo.imap.username == "kim@yahoo.co.uk")
    }

    @Test func otherDomainsGetAGuessMarkedAsOne() throws {
        let guess = try #require(ProviderTable.lookup(email: "kim@studio.example.com"))
        #expect(!guess.isKnown)
        #expect(guess.imap == ServerSettings(host: "imap.studio.example.com", port: 993, security: .tls, username: "kim@studio.example.com"))
        #expect(guess.smtp.host == "smtp.studio.example.com")
        #expect(ProviderTable.lookup(email: "not an address") == nil)
        #expect(ProviderTable.lookup(email: "a@b") == nil)
        #expect(ProviderTable.isOAuthOnly(email: "kim@gmail.com"))
        #expect(!ProviderTable.isOAuthOnly(email: "kim@icloud.com"))
    }
}

struct PasswordStoreTests {
    @Test func theFakeKeepsOnePasswordPerAddress() throws {
        let store = InMemoryPasswordStore()
        #expect(try store.password(for: "a@example.com") == nil)
        try store.setPassword("one", for: "A@Example.com")
        #expect(try store.password(for: "a@example.com") == "one")
        try store.setPassword("two", for: "a@example.com")
        #expect(try store.password(for: "A@EXAMPLE.COM") == "two")
        try store.removePassword(for: "a@example.com")
        #expect(try store.password(for: "a@example.com") == nil)
        try store.removePassword(for: "a@example.com")
    }

    @Test func theKeychainStoreUsesTheAppsOwnServiceName() {
        // Only the name is checked: the tests never touch the real Keychain or Credential Manager.
        #if canImport(Security)
        #expect(KeychainPasswordStore().service == "Woozy Mail IMAP")
        #endif
        #expect(PlatformPasswordStore().service == "Woozy Mail IMAP")
    }

    @Test func imapCleaningBridgesGmailBodyCleanerCrossPlatform() {
        let raw = "Sounds good, see you Friday!\r\n\r\nOn Thu, Sam wrote:\r\n> Are we still on for Friday?"
        let cleaned = IMAPCleaning.clean(raw, isHTML: false)
        #expect(cleaned == "Sounds good, see you Friday!")
        let quoted = IMAPCleaning.quoted(raw, isHTML: false)
        #expect(quoted?.contains("Are we still on for Friday?") == true)
    }
}
