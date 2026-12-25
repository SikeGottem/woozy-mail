// Tests the pure "Anything left?" rules: who counts as waiting on him, who counts as silent, what keeps a thread out, and that the words never claim more than was checked.
import Foundation
import Testing
@testable import WoozyMailCore

private let now = Date(timeIntervalSince1970: 1_800_000_000)
private let account = MailAccount(email: "alex@studio.example", kind: .gmail, label: "Studio", colorIndex: 0)
private let other = MailAccount(email: "alex@club.example", kind: .gmail, label: "Club", colorIndex: 1)

private func msg(_ id: String, mine: Bool = false, daysAgo: Double, _ body: String, from: String = "maren@fernhill.example",
                 to: String? = nil) -> MailMessage {
    MailMessage(id: id, threadID: "t", from: MailAddress(email: mine ? account.email : from),
                to: [MailAddress(email: to ?? (mine ? from : account.email))], subject: "Proof",
                date: now.addingTimeInterval(-daysAgo * 86_400), bodyText: body, isFromMe: mine)
}

private func row(_ id: String, _ messages: [MailMessage], bulk: Bool = false, starred: Bool = false, brief: Brief? = nil) -> InboxRow {
    InboxRow(thread: MailThread(id: id, accountID: account.id, subject: "Proof \(id)", messages: messages, isBulk: bulk, isStarred: starred),
             account: account, brief: brief)
}

private func brief(_ id: String, about message: String, _ kind: BriefKind) -> Brief {
    Brief(threadKey: "\(account.id)/\(id)", messageID: message, kind: kind, ask: "Maren wrote", want: "", deadline: nil, directions: [], task: SuggestedTask(title: "", project: nil, priority: .medium), generatedAt: now)
}

private func find(_ rows: [InboxRow], drafts: [UnsentDraft] = [], letGo: [String: String] = [:], followUps: [String: FollowUp] = [:],
                  leaving: Set<String> = [], inInbox: Set<String>? = nil) -> LooseEnds {
    LookingForLooseEnds.find(rows: rows, inInbox: inInbox ?? Set(rows.map(\.id)), drafts: drafts, letGo: letGo, followUps: followUps, leaving: leaving, now: now)
}

@Suite("Anything left? rules")
struct LooseEndsTests {
    @Test func anUnansweredQuestionIsOwedOldestFirst() {
        let ends = find([row("new", [msg("n", daysAgo: 1, "Can you send it?")]), row("old", [msg("o", daysAgo: 20, "Could you check this")]),
                         row("fyi", [msg("f", daysAgo: 2, "Thanks, all done.")])])
        #expect(ends.owed.map(\.thread.id) == ["old", "new"])
        #expect(ends.silent.isEmpty)
    }

    @Test func theBriefDecidesOnlyWhenItIsAboutTheNewestMessage() {
        let quiet = row("a", [msg("a1", daysAgo: 1, "All fine?")], brief: brief("a", about: "a1", .fyi))
        let asked = row("b", [msg("b1", daysAgo: 1, "Send the file by Friday.")], brief: brief("b", about: "b1", .needsYou))
        let stale = row("c", [msg("c1", daysAgo: 1, "All fine?")], brief: brief("c", about: "older", .fyi))
        #expect(Set(find([quiet, asked, stale]).owed.map(\.thread.id)) == ["b", "c"])
    }

    @Test func bulkHandledAndOldMailStayOut() {
        var handled = row("h", [msg("h1", daysAgo: 1, "Can you?")])
        handled.handled = "h1"
        #expect(find([handled, row("bulk", [msg("b1", daysAgo: 1, "Ready to save?")], bulk: true),
                      row("ancient", [msg("x1", daysAgo: 90, "Can you?")]),
                      row("robot", [msg("r1", daysAgo: 1, "Was this you?", from: "no-reply@bank.example")])]).isEmpty)
    }

    @Test func silenceCountsAfterThreeDaysAndOnlyWhenSomethingWasAsked() {
        let pitch = row("pitch", [msg("p", mine: true, daysAgo: 9, "Our sponsorship pack is attached.")])
        let asked = row("asked", [msg("a", daysAgo: 12, "Hi"), msg("b", mine: true, daysAgo: 5, "Does Tuesday work?")])
        let thanks = row("thanks", [msg("c", daysAgo: 12, "Done"), msg("d", mine: true, daysAgo: 5, "Thanks!")])
        let fresh = row("fresh", [msg("e", mine: true, daysAgo: 2, "Any news?")])
        let toRobot = row("robot", [msg("f", mine: true, daysAgo: 9, "Unsubscribe?", from: "noreply@list.example")])
        let toMe = row("me", [msg("g", mine: true, daysAgo: 9, "Remember this?", to: account.email)])
        let ends = find([fresh, asked, thanks, pitch, toRobot, toMe])
        #expect(ends.silent.map(\.thread.id) == ["pitch", "asked"])
        #expect(ends.silent.first?.followUp.map { FollowingUp.words($0, now: now) } == "No reply in 9 days")
    }

    @Test func lettingGoLastsUntilANewerMessage() {
        let thread = row("a", [msg("a1", mine: true, daysAgo: 9, "Any news?")])
        #expect(find([thread], letGo: [thread.id: "a1"]).isEmpty)
        let again = row("a", [msg("a1", mine: true, daysAgo: 9, "Any news?"), msg("a2", daysAgo: 1, "Yes, when are you free?")])
        #expect(find([again], letGo: [thread.id: "a1"]).owed.count == 1)
    }

    @Test func aReminderStillWaitingAndThreadsDealtWithStayOut() {
        let thread = row("a", [msg("a1", mine: true, daysAgo: 9, "Any news?")])
        let since = now.addingTimeInterval(-9 * 86_400)
        let waiting = FollowUp(threadKey: thread.id, due: now.addingTimeInterval(86_400), since: since)
        #expect(find([thread], followUps: [thread.id: waiting]).isEmpty)
        #expect(find([thread], followUps: [thread.id: FollowUp(threadKey: thread.id, due: now.addingTimeInterval(-60), since: since)]).silent.count == 1)
        #expect(find([thread], leaving: [thread.id]).isEmpty)
        let sooner = row("b", [msg("b1", mine: true, daysAgo: 1, "Sent it over.")])
        let due = FollowUp(threadKey: sooner.id, due: now.addingTimeInterval(-60), since: now.addingTimeInterval(-86_400))
        #expect(find([sooner], letGo: [sooner.id: "b1"], followUps: [sooner.id: due]).silent.count == 1, "his own reminder decides")
        #expect(find([thread, thread]).silent.count == 1, "a thread in both the inbox and Sent is listed once")
    }

    @Test func mailHeArchivedIsNotOwedButItsSilenceStillCounts() {
        let theirs = row("a", [msg("a1", daysAgo: 1, "Can you send it?")])
        let his = row("b", [msg("b1", mine: true, daysAgo: 6, "Any news?")])
        let ends = find([theirs, his], inInbox: [])
        #expect(ends.owed.isEmpty && ends.silent.map(\.thread.id) == ["b"])
    }

    @Test func draftsAreRecentAndLeaveUntilWorkedOnAgain() {
        func draft(_ id: String, daysAgo: Double) -> UnsentDraft {
            UnsentDraft(id: id, accountID: account.id, to: ["Maren"], subject: id, savedAt: now.addingTimeInterval(-daysAgo * 86_400))
        }
        let all = [draft("old", daysAgo: 5), draft("new", daysAgo: 1), draft("ancient", daysAgo: 100)]
        #expect(find([], drafts: all).drafts.map(\.id) == ["new", "old"])
        #expect(find([], drafts: all, letGo: ["new": all[1].version]).drafts.map(\.id) == ["old"])
        #expect(find([], drafts: [draft("new", daysAgo: 0)], letGo: ["new": all[1].version]).drafts.count == 1)
    }

    @Test func asksIgnoresWebAddresses() {
        #expect(!LookingForLooseEnds.asks("See https://example.com/page?id=3 for the notes."))
        #expect(LookingForLooseEnds.asks("Let me know."))
        #expect(LookingForLooseEnds.asks("Does that work?"))
        #expect(!LookingForLooseEnds.asks("Thanks, see you then."))
    }

    @Test func wordsSayWhatWasCheckedAndWhatWasNot() {
        #expect(LookingForLooseEnds.summary(owed: 0, silent: 0, drafts: 0, whole: true) == "Nothing left.")
        #expect(LookingForLooseEnds.summary(owed: 0, silent: 0, drafts: 0, whole: false) == "Nothing left in what could be checked.")
        #expect(LookingForLooseEnds.summary(owed: 1, silent: 1, drafts: 2, whole: true) == "1 waiting on you, 1 hasn't replied, 2 unsent drafts.")
        let whole = LooseEndsCheck(checked: [account, other], at: now)
        #expect(LookingForLooseEnds.covered(whole) == "Checked Studio and Club, the last 60 days.")
        #expect(LookingForLooseEnds.gaps(whole, accounts: [account, other]).isEmpty)
        let part = LooseEndsCheck(checked: [account], problems: [other.id: "timed out"], cutShort: [account.id], draftsUnread: [other.id], at: now)
        #expect(LookingForLooseEnds.gaps(part, accounts: [account, other]) == [
            "Couldn't check all of Club, so this may be missing some.",
            "Only the newest 100 emails were checked in Studio.",
            "Drafts saved in Club aren't checked.",
        ])
    }
}
