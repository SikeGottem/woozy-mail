// Checks the search reader: Gmail-style operators, quoted phrases, -words, dates as Sydney days, what it can't honour, and matching threads.
import Foundation
import Testing
import WoozyMailCore

@Suite struct MailQueryTests {
    private let now = Date(timeIntervalSince1970: 1_796_000_000)  // 2026-11-30 in Sydney

    private func message(_ id: String, from: String, name: String? = nil, to: String = "alex@example.com", subject: String = "Plans",
                         body: String = "", at date: Date, mine: Bool = false, files: [String] = []) -> MailMessage {
        MailMessage(id: id, threadID: "t", from: MailAddress(name: name, email: from), to: [MailAddress(email: to)], subject: subject,
                    date: date, bodyText: body, isFromMe: mine,
                    attachments: files.map { MailAttachment(id: $0, messageID: id, name: $0, size: 10, mimeType: "application/pdf") })
    }

    @Test func readsEveryOperator() {
        let q = MailQuery(#"from:priya to:sam@example.org subject:"group report" has:attachment is:unread before:2026-12-01 after:2026/11/01 "Friday 28" draft -spam"#)
        #expect(q.from == ["priya"])
        #expect(q.to == ["sam@example.org"])
        #expect(q.subject == ["group report"])
        #expect(q.hasAttachment)
        #expect(q.unread == true)
        #expect(q.before == MailQuery.Day(year: 2026, month: 12, day: 1))
        #expect(q.after == MailQuery.Day(year: 2026, month: 11, day: 1))
        #expect(q.phrases == ["Friday 28"])
        #expect(q.words == ["draft"])
        #expect(q.excluded == ["spam"])
        #expect(q.unsupported.isEmpty)
        #expect(q.hasText)
    }

    @Test func keysAreAnyCaseAndCurlyQuotesWork() {
        let q = MailQuery("FROM:Priya IS:READ “weekly report”")
        #expect(q.from == ["Priya"])
        #expect(q.unread == false)
        #expect(q.phrases == ["weekly report"])
    }

    @Test func theAppsOwnListWordsAreRead() {
        let sent = MailQuery("in:sent newer_than:60d")
        #expect(sent.inBoxes == [.sent])
        #expect(sent.newerThanDays == 60)
        #expect(!sent.hasText)
        let archived = MailQuery("-in:inbox -in:sent -in:drafts -in:spam -in:trash")
        #expect(archived.notInBoxes == [.inbox, .sent, .drafts, .spam, .trash])
        #expect(MailQuery("is:starred").starred)
        #expect(MailQuery("is:important").important)
    }

    @Test func whatItCannotHonourIsKeptAsUnsupported() {
        #expect(MailQuery("category:promotions invoice").unsupported == ["category:promotions"])
        #expect(MailQuery("invoice OR receipt").unsupported == ["OR"])
        #expect(MailQuery("before:yesterday").unsupported == ["before:yesterday"])
        #expect(MailQuery("has:drive").unsupported == ["has:drive"])
        #expect(MailQuery("-from:bob").unsupported == ["-from:bob"])
        #expect(MailQuery("in:anywhere").unsupported == ["in:anywhere"])
    }

    @Test func otherColonsArePlainWords() {
        #expect(MailQuery("re:lunch 10:30 https://example.com").words == ["re:lunch", "10:30", "https://example.com"])
    }

    @Test func anOperatorTypedHalfwayLooksForNothingYet() {
        #expect(MailQuery("from:").isEmpty)
        #expect(MailQuery("from: ").isEmpty)
        #expect(MailQuery("invoice from:").words == ["invoice"])
        #expect(MailQuery("   ").isEmpty)
        #expect(MailQuery("\"\"").isEmpty)
    }

    @Test func daysStartAtMidnightInSydney() {
        let day = MailQuery.Day(year: 2026, month: 12, day: 1)
        #expect(LocalTime.dayString(day.start) == "2026-12-01")
        #expect(LocalTime.dayString(day.start.addingTimeInterval(-1)) == "2026-11-30")
        #expect(day.imap == "1-Dec-2026")
        #expect(MailQuery.Day.of(day.start) == day)
    }

    @Test func earliestIsTheLaterOfAfterAndNewerThan() {
        let q = MailQuery("after:2020-01-01 newer_than:7d")
        #expect(q.earliest(now: now) == now.addingTimeInterval(-7 * 86_400))
        #expect(MailQuery("after:2026-11-29 newer_than:30d").earliest(now: now) == MailQuery.Day(year: 2026, month: 11, day: 29).start)
        #expect(MailQuery("invoice").earliest(now: now) == nil)
    }

    @Test func oneMessageMustMeetEveryMessageTerm() {
        let ask = message("1", from: "priya@example.org", name: "Priya Tutor", subject: "Group report", body: "Can you send it by Friday?",
                           at: now.addingTimeInterval(-86_400))
        let reply = message("2", from: "alex@example.com", to: "priya@example.org", subject: "Re: Group report", body: "Will do, invoice attached",
                            at: now, mine: true, files: ["invoice.pdf"])
        let thread = MailThread(id: "t", accountID: "a", subject: "Group report", messages: [ask, reply], isUnread: true)

        #expect(MailQuery("from:priya friday").matches(thread, inInbox: true, now: now))
        #expect(MailQuery("from:PRIYA").matches(thread, inInbox: nil, now: now), "case doesn't matter")
        // Priya's message doesn't say invoice; the message that does is the user's own.
        #expect(!MailQuery("from:priya invoice").matches(thread, inInbox: true, now: now))
        #expect(MailQuery("to:priya invoice").matches(thread, inInbox: true, now: now))
        #expect(MailQuery("\"by Friday\"").matches(thread, inInbox: true, now: now))
        #expect(!MailQuery("\"Friday by\"").matches(thread, inInbox: true, now: now))
        #expect(MailQuery("invoice.pdf").matches(thread, inInbox: true, now: now), "file names are looked through")
        #expect(MailQuery("has:attachment is:unread").matches(thread, inInbox: true, now: now))
        #expect(!MailQuery("is:read report").matches(thread, inInbox: true, now: now))
        #expect(!MailQuery("report -friday -invoice").matches(thread, inInbox: true, now: now))
        #expect(MailQuery("report -invoice").matches(thread, inInbox: true, now: now), "Priya's message has no invoice")
        #expect(MailQuery("in:sent invoice").matches(thread, inInbox: true, now: now))
        #expect(!MailQuery("in:sent friday").matches(thread, inInbox: true, now: now))
        #expect(!MailQuery("-in:inbox report").matches(thread, inInbox: true, now: now))
        #expect(MailQuery("-in:inbox report").matches(thread, inInbox: false, now: now))
        #expect(MailQuery("-in:inbox report").matches(thread, inInbox: nil, now: now), "not known, not checked")
        #expect(!MailQuery("in:trash report").matches(thread, inInbox: false, now: now))
        #expect(!MailQuery("label:work report").matches(thread, inInbox: true, now: now))
        #expect(!MailQuery("").matches(thread, inInbox: true, now: now))
    }

    @Test func datesAndAccentsAndExtraText() {
        let old = message("1", from: "zoe@example.org", name: "Zoë", subject: "Café", body: "Meet at the café?",
                          at: MailQuery.Day(year: 2026, month: 11, day: 3).start.addingTimeInterval(3600))
        let thread = MailThread(id: "t", accountID: "a", subject: "Café", messages: [old])
        #expect(MailQuery("cafe zoe").matches(thread, inInbox: true, now: now))
        #expect(MailQuery("after:2026-11-03 before:2026-11-04 cafe").matches(thread, inInbox: true, now: now))
        #expect(!MailQuery("after:2026-11-04 cafe").matches(thread, inInbox: true, now: now))
        #expect(!MailQuery("before:2026-11-03 cafe").matches(thread, inInbox: true, now: now))
        #expect(!MailQuery("newer_than:7d cafe").matches(thread, inInbox: true, now: now))
        #expect(MailQuery("cafe northfield").matches(thread, inInbox: true, now: now, alsoText: "Northfield"))
    }
}
