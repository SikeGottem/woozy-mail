// Tests the list's search helpers: a later batch freshens a row in place instead of moving it, and operators in the field narrow the list.
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCore

private let account = MailAccount(email: "me@example.com", kind: .gmail, label: "Personal")
private let day = Date(timeIntervalSince1970: 1_796_000_000)

private func row(_ id: String, from: String = "sam@example.com", body: String = "x", unread: Bool = false, at hours: Double = 0) -> InboxRow {
    let message = MailMessage(id: "\(id)-1", threadID: id, from: MailAddress(name: from.hasPrefix("sam") ? "Sam" : "Priya", email: from), subject: "Plans \(id)",
                              date: day.addingTimeInterval(hours * 3600), bodyText: body)
    return InboxRow(thread: MailThread(id: id, accountID: account.id, subject: "Plans \(id)", messages: [message], isUnread: unread), account: account)
}

@MainActor @Test func aLaterBatchFreshensARowWhereItStands() {
    var seen = Set<String>()
    var rows = AppModel.merging([row("a"), row("b")], into: [], seen: &seen)
    var fresher = row("a")
    fresher.thread.isUnread = true
    rows = AppModel.merging([row("c", at: 5), fresher], into: rows, seen: &seen)
    #expect(rows.map(\.id) == [row("a").id, row("b").id, row("c").id], "nothing moves; the new one lands under")
    #expect(rows.first?.thread.isUnread == true, "the mailbox's copy replaces the one kept here")
}

@MainActor @Test func plainWordsKeepTheOldMatchAndOperatorsAreParsed() {
    #expect(AppModel.listOperators("lunch friday") == nil)
    #expect(AppModel.listOperators("") == nil)
    #expect(AppModel.listOperators("from:priya")?.from == ["priya"])
    #expect(AppModel.listOperators("\"by friday\"")?.phrases == ["by friday"])
    #expect(AppModel.listOperators("lunch from:")?.words == ["lunch"], "an operator typed halfway is left out, not looked for")
}

@MainActor @Test func operatorsNarrowTheList() {
    let unreadFromPriya = row("p", from: "priya@example.org", body: "The report is due", unread: true)
    let sam = row("s", body: "The report is late")
    func kept(_ text: String, ask: String? = nil) -> [String] {
        guard let query = AppModel.listOperators(text) else { return [] }
        return [unreadFromPriya, sam].filter { AppModel.listKeeps($0, query, ask: ask, now: day) }.map(\.thread.id)
    }
    #expect(kept("from:priya") == ["p"])
    #expect(kept("is:unread report") == ["p"])
    #expect(kept("report -late") == ["p"])
    #expect(kept("\"is late\"") == ["s"])
    #expect(kept("from:") == ["p", "s"], "nothing typed after the key hides nothing")
    #expect(kept("label:work report").isEmpty)
    #expect(kept("from:sam personal") == ["s"], "the account's name still counts as words")
}
