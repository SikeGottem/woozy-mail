// Tests the pure "Remind me if no reply" rules: when a thread can wait, when a reminder comes back, what ends it, and its words.
import Foundation
import Testing
import WoozyMailCore

private let start = Date(timeIntervalSince1970: 1_795_000_000)
private let account = MailAccount(email: "alex@studio.example", kind: .gmail, label: "Studio", colorIndex: 0)

private func msg(_ id: String, mine: Bool, at minutes: Double) -> MailMessage {
    MailMessage(id: id, threadID: "t", from: MailAddress(email: mine ? account.email : "maren@fernhill.example"),
                subject: "Proof", date: start.addingTimeInterval(minutes * 60), bodyText: id, isFromMe: mine)
}

private func row(_ id: String, _ messages: [MailMessage]) -> InboxRow {
    InboxRow(thread: MailThread(id: id, accountID: account.id, subject: "Proof \(id)", messages: messages), account: account)
}

@Suite struct FollowUpsTests {
    @Test func onlyAThreadHeWroteLastCanWait() {
        #expect(FollowingUp.canWait(row("a", [msg("1", mine: false, at: 0), msg("2", mine: true, at: 5)]).thread))
        #expect(!FollowingUp.canWait(row("b", [msg("1", mine: true, at: 0), msg("2", mine: false, at: 5)]).thread))
    }

    @Test func waitsFromHisNewestMessage() {
        let thread = row("a", [msg("1", mine: false, at: 0), msg("2", mine: true, at: 5)]).thread
        let followUp = FollowUp(thread: thread, due: start.addingTimeInterval(86_400), now: start.addingTimeInterval(600))
        #expect(followUp.since == start.addingTimeInterval(300))
    }

    @Test func waitingLeavesTheListAloneAndADueOneLeadsIt() {
        let a = row("a", [msg("a1", mine: false, at: 0), msg("a2", mine: true, at: 5)])
        let b = row("b", [msg("b1", mine: false, at: 10)])
        let waiting = FollowUp(threadKey: a.id, due: start.addingTimeInterval(7200), since: start.addingTimeInterval(300))
        let early = FollowingUp.apply([a.id: waiting], to: [b, a], now: start.addingTimeInterval(3600))
        #expect(early.rows.map(\.id) == [b.id, a.id] && early.rows.allSatisfy { $0.followUp == nil } && early.answered.isEmpty)
        let late = FollowingUp.apply([a.id: waiting], to: [b, a], now: start.addingTimeInterval(7201))
        #expect(late.rows.map(\.id) == [a.id, b.id] && late.rows[0].followUp == waiting)
    }

    @Test func aReplyFromThemEndsItButHisOwnDoesNot() {
        let followUp = FollowUp(threadKey: "x", due: start, since: start.addingTimeInterval(300))
        let more = row("a", [msg("a1", mine: false, at: 0), msg("a2", mine: true, at: 5), msg("a3", mine: true, at: 20)])
        #expect(!FollowingUp.isAnswered(followUp, thread: more.thread))
        let answered = row("a", [msg("a1", mine: false, at: 0), msg("a2", mine: true, at: 5), msg("a3", mine: false, at: 30)])
        #expect(FollowingUp.isAnswered(followUp, thread: answered.thread))
        let result = FollowingUp.apply([answered.id: FollowUp(threadKey: answered.id, due: start, since: followUp.since)], to: [answered], now: start.addingTimeInterval(86_400))
        #expect(result.answered == [answered.id] && result.rows.first?.followUp == nil)
    }

    @Test func aDueThreadOutOfTheInboxComesBackAndAWaitingOneDoesNot() {
        let away = row("away", [msg("w1", mine: true, at: 0)])
        let later = row("later", [msg("l1", mine: true, at: 0)])
        let reminders = [away.id: FollowUp(threadKey: away.id, due: start, since: start),
                         later.id: FollowUp(threadKey: later.id, due: start.addingTimeInterval(999_999), since: start)]
        let result = FollowingUp.apply(reminders, to: [], kept: [away, later], now: start.addingTimeInterval(60))
        #expect(result.rows.map(\.id) == [away.id])
    }

    @Test func wordsCountFromWhenHeWrote() {
        let followUp = FollowUp(threadKey: "x", due: start, since: start)
        #expect(FollowingUp.words(followUp, now: start.addingTimeInterval(3600)) == "No reply yet")
        #expect(FollowingUp.words(followUp, now: start.addingTimeInterval(86_400 * 1.5)) == "No reply in a day")
        #expect(FollowingUp.words(followUp, now: start.addingTimeInterval(86_400 * 3)) == "No reply in 3 days")
        #expect(FollowingUp.words(followUp, now: start.addingTimeInterval(86_400 * 15)) == "No reply in 2 weeks")
    }
}
