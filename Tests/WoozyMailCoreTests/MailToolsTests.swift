// Tests the pure mail helpers: who a reply goes to, the forwarded text and subject, the missed-attachment check, safe file names, snooze waking, and that old cached threads still decode.
import Foundation
import Testing
import WoozyMailCore

private let me = "alex@studio.example"
private let start = Date(timeIntervalSince1970: 1_795_000_000)

private func msg(_ id: String, from: String, name: String? = nil, to: [String] = [me], cc: [String] = [], mine: Bool = false, at minutes: Double = 0) -> MailMessage {
    MailMessage(id: id, threadID: "t", from: MailAddress(name: name, email: from), to: to.map { MailAddress(email: $0) }, cc: cc.map { MailAddress(email: $0) },
                subject: "Proof", date: start.addingTimeInterval(minutes * 60), bodyText: "Body of \(id)", isFromMe: mine)
}

@Suite struct ReplyRecipientsTests {
    @Test func groupThreadReplyAllKeepsToAndCcAndLeavesMeOut() {
        let thread = MailThread(id: "t", accountID: me, subject: "Proof", messages: [
            msg("1", from: "maren@fernhill.example", to: [me, "priya@fernhill.example"], cc: ["nadia@juniper.example"]),
        ])
        let all = ReplyRecipients.compute(thread: thread, me: [me], replyAll: true)
        #expect(all.to.map(\.email) == ["maren@fernhill.example", "priya@fernhill.example"])
        #expect(all.cc.map(\.email) == ["nadia@juniper.example"])
        let one = ReplyRecipients.compute(thread: thread, me: [me], replyAll: false)
        #expect(one.to.map(\.email) == ["maren@fernhill.example"])
        #expect(one.cc.isEmpty)
    }

    @Test func meInCcIsLeftOutWhateverTheCase() {
        let thread = MailThread(id: "t", accountID: me, subject: "Proof", messages: [
            msg("1", from: "maren@fernhill.example", to: ["team@fernhill.example"], cc: ["Alex@Studio.example", "kofi@tidepool.example"]),
        ])
        let all = ReplyRecipients.compute(thread: thread, me: [me], replyAll: true)
        #expect(all.to.map(\.email) == ["maren@fernhill.example", "team@fernhill.example"])
        #expect(all.cc.map(\.email) == ["kofi@tidepool.example"])
    }

    @Test func meAsTheOnlyRecipientGivesJustTheSender() {
        let thread = MailThread(id: "t", accountID: me, subject: "Proof", messages: [msg("1", from: "maren@fernhill.example")])
        let all = ReplyRecipients.compute(thread: thread, me: [me], replyAll: true)
        #expect(all.to.map(\.email) == ["maren@fernhill.example"])
        #expect(all.cc.isEmpty)
    }

    @Test func repeatedAddressesAppearOnceAndTheNewestIncomingMessageDecides() {
        let thread = MailThread(id: "t", accountID: me, subject: "Proof", messages: [
            msg("1", from: "old@x.example", at: 0),
            msg("2", from: "maren@fernhill.example", to: [me, "MAREN@fernhill.example", "priya@fernhill.example"], cc: ["priya@fernhill.example"], at: 5),
            msg("3", from: me, to: ["maren@fernhill.example"], mine: true, at: 9),
        ])
        let all = ReplyRecipients.compute(thread: thread, me: [me], replyAll: true)
        #expect(all.to.map(\.email) == ["maren@fernhill.example", "priya@fernhill.example"])
        #expect(all.cc.isEmpty)
    }
}

@Suite struct ForwardTextTests {
    @Test func subjectGetsFwdOnce() {
        #expect(ForwardText.subject("Signage proof") == "Fwd: Signage proof")
        #expect(ForwardText.subject("Fwd: Signage proof") == "Fwd: Signage proof")
        #expect(ForwardText.subject("FW: Signage proof") == "FW: Signage proof")
        #expect(ForwardText.subject("fwd:x") == "fwd:x")
        #expect(ForwardText.subject("Re: Signage") == "Fwd: Re: Signage")
        #expect(ForwardText.subject("  ") == "Fwd: (no subject)")
    }

    @Test func bodyHasABlankLineThenTheForwardedBlock() {
        let message = msg("1", from: "maren@fernhill.example", name: "Maren", to: [me], cc: ["priya@fernhill.example"])
        let text = ForwardText.make(message: message)
        let lines = text.components(separatedBy: "\n")
        #expect(lines[0].isEmpty && lines[1].isEmpty)
        #expect(lines[2] == "---------- Forwarded message ---------")
        #expect(lines[3] == "From: Maren <maren@fernhill.example>")
        #expect(lines[4].hasPrefix("Date: "))
        #expect(lines[5] == "Subject: Proof")
        #expect(lines[6] == "To: \(me)")
        #expect(lines[7] == "Cc: priya@fernhill.example")
        #expect(text.hasSuffix("Body of 1"))
    }
}

@Suite struct AttachmentCheckTests {
    @Test func mentionsAreFound() {
        for words in ["The invoice is attached.", "Please find the attachment below", "I've attached the proof", "Enclosed is the quote",
                      "see the file for details", "Two attachments here", "ATTACHED: proof"] {
            #expect(AttachmentCheck.mentions("Hi Maren,\n\n\(words)\n\nAlex"), "\(words)")
        }
    }

    @Test func otherWordsAndQuotedLinesAreNot() {
        for words in ["See you Friday.", "I'll send the files tomorrow", "Untouched and detached house", "> I've attached the proof",
                      "  > see the file"] {
            #expect(!AttachmentCheck.mentions("Hi Maren,\n\(words)"), "\(words)")
        }
    }

    @Test func theForwardedBlockIsNotTheUsersWords() {
        let body = "Hi Kofi, can you check this?\n\n---------- Forwarded message ---------\nFrom: Maren\n\nThe proof is attached."
        #expect(!AttachmentCheck.mentions(body))
    }
}

@Suite struct AttachmentNamesTests {
    @Test func pathsAndHiddenDotsAreRemoved() {
        #expect(AttachmentNames.safe("../x.pdf") == "x.pdf")
        #expect(AttachmentNames.safe("..\\..\\evil.exe") == "evil.exe")
        #expect(AttachmentNames.safe("/etc/passwd") == "passwd")
        #expect(AttachmentNames.safe(".hidden") == "hidden")
        #expect(AttachmentNames.safe("...") == "attachment")
        #expect(AttachmentNames.safe(". ..") == "attachment")
        #expect(AttachmentNames.safe("invoice\u{202E}fdp.exe") == "invoicefdp.exe")
        #expect(AttachmentNames.safe("") == "attachment")
        #expect(AttachmentNames.safe("a\u{0}b\n.pdf") == "ab.pdf")
    }

    @Test func longNamesAreCutAndKeepTheirExtension() {
        let long = String(repeating: "proof ", count: 60) + "final.pdf"
        let safe = AttachmentNames.safe(long)
        #expect(safe.count == 120)
        #expect(safe.hasSuffix(".pdf"))
    }

    @Test func sizesReadPlainly() {
        #expect(AttachmentNames.size(900) == "900 bytes")
        #expect(AttachmentNames.size(240_000) == "240 KB")
        #expect(AttachmentNames.size(2_400_000) == "2.4 MB")
        #expect(AttachmentNames.size(21_400_000) == "21 MB")
    }
}

@Suite struct SnoozingTests {
    private let account = MailAccount(email: me, kind: .gmail, label: "Studio")

    private func row(_ id: String, messages: [MailMessage]) -> InboxRow {
        InboxRow(thread: MailThread(id: id, accountID: account.id, subject: id, messages: messages), account: account)
    }

    @Test func asleepRowsLeaveAndWokenRowsLeadUnread() {
        let a = row("a", messages: [msg("a1", from: "x@y.example", at: 0)])
        let b = row("b", messages: [msg("b1", from: "x@y.example", at: 1)])
        let c = row("c", messages: [msg("c1", from: "x@y.example", at: 2)])
        let now = start.addingTimeInterval(3600)
        let snoozes = [
            b.id: Snooze(threadKey: b.id, until: now.addingTimeInterval(60), snoozedAt: start.addingTimeInterval(600)),
            c.id: Snooze(threadKey: c.id, until: now.addingTimeInterval(-60), snoozedAt: start.addingTimeInterval(600)),
        ]
        let split = Snoozing.apply(snoozes, to: [a, b, c], now: now)
        #expect(split.rows.map(\.id) == [c.id, a.id])
        #expect(split.rows[0].thread.isUnread && split.rows[0].snooze?.woke == true)
        #expect(split.snoozed.map(\.id) == [b.id])
        #expect(split.woke.map(\.threadKey) == [c.id])
    }

    @Test func aNewIncomingMessageWakesItEarlyButMyOwnDoesNot() {
        let snoozedAt = start.addingTimeInterval(600)
        let later = start.addingTimeInterval(86_400)
        let snooze = Snooze(threadKey: "k", until: later, snoozedAt: snoozedAt)
        let mine = MailThread(id: "k", accountID: me, subject: "", messages: [msg("1", from: "x@y.example"), msg("2", from: me, mine: true, at: 20)])
        let theirs = MailThread(id: "k", accountID: me, subject: "", messages: [msg("1", from: "x@y.example"), msg("2", from: "x@y.example", at: 20)])
        #expect(!Snoozing.isAwake(snooze, thread: mine, now: start.addingTimeInterval(1800)))
        #expect(Snoozing.isAwake(snooze, thread: theirs, now: start.addingTimeInterval(1800)))
    }
}

@Suite struct OldCacheTests {
    @Test func threadsAndMessagesWithoutTheNewFieldsStillDecode() throws {
        let old = """
        {"id":"t1","accountID":"a@b.example","subject":"Hi","isUnread":true,"isBulk":false,
         "messages":[{"id":"m1","threadID":"t1","from":{"email":"x@y.example"},"to":[],"cc":[],"subject":"Hi","date":0,
                      "bodyText":"Hello","snippet":"Hello","isFromMe":false}]}
        """
        let thread = try JSONDecoder().decode(MailThread.self, from: Data(old.utf8))
        #expect(!thread.isStarred)
        #expect(thread.messages[0].attachments.isEmpty)
        #expect(!thread.hasAttachments)
    }

    @Test func starsAndAttachmentsRoundTrip() throws {
        var message = msg("1", from: "x@y.example")
        message.attachments = [MailAttachment(id: "att", messageID: "1", name: "proof.pdf", size: 10, mimeType: "application/pdf")]
        let thread = MailThread(id: "t", accountID: me, subject: "", messages: [message], isStarred: true)
        let back = try JSONDecoder().decode(MailThread.self, from: JSONEncoder().encode(thread))
        #expect(back == thread)
        #expect(back.hasAttachments)
    }
}
