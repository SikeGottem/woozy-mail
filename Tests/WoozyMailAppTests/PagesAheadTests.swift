// Tests that designed emails are prepared ahead once each, and that a big inbox does not keep the Mac busy building the same pages.
import Foundation
import Testing
import WoozyMailCore
@testable import WoozyMail

@MainActor
struct PagesAheadTests {
    private let account = MailAccount(email: "alex@example.com", kind: .gmail, label: "Personal", colorIndex: 0)
    private let designed = "<table><tr><td><table><tr><td><table><tr><td background=\"x\">Hello</td></tr></table></td></tr></table></td></tr></table>"

    private func rows(_ numbers: Range<Int>) -> [InboxRow] {
        numbers.reversed().map { number in
            let message = MailMessage(id: "m\(number)", threadID: "t\(number)", from: MailAddress(email: "sender@example.com"), subject: "Hello",
                                      date: snapshotNow.addingTimeInterval(Double(number)), bodyText: "Hello", isFromMe: false)
            return InboxRow(thread: MailThread(id: "t\(number)", accountID: account.id, subject: "Hello", messages: [message]), account: account)
        }
    }

    /// Waits until nothing more is asked for.
    private func settle(_ spy: SpyService) async -> Int {
        var last = -1, quiet = 0
        for _ in 0..<600 where quiet < 20 {
            try? await Task.sleep(for: .milliseconds(5))
            let now = spy.count("bodyHTML")
            quiet = now == last ? quiet + 1 : 0
            last = now
        }
        return last
    }

    @Test func aBigInboxIsPreparedOnceNotAtEverySync() async {
        let spy = SpyService(SampleMailService(now: snapshotNow, draftDelay: .zero))
        spy.everyBodyHTML = designed
        let model = AppModel(service: spy, clock: { snapshotNow })
        model.preparePages(for: rows(0..<120))
        #expect(await settle(spy) == AppModel.pagesAhead)
        #expect(model.htmlPages["m119"] != nil, "the newest is ready before it is opened")
        for _ in 0..<5 {
            model.preparePages(for: rows(0..<120))
            _ = await settle(spy)
        }
        #expect(spy.count("bodyHTML") == AppModel.pagesAhead, "a sync with nothing new builds nothing")

        // Opening older ones pushes prepared pages out. They are not built again behind the reader's back.
        for row in rows(0..<30) {
            model.loadPages(for: row)
            let id = row.thread.messages[0].id
            for _ in 0..<400 where model.htmlPages[id] == nil { try? await Task.sleep(for: .milliseconds(5)) }
        }
        let opened = await settle(spy)
        #expect(opened == AppModel.pagesAhead + 30)
        model.preparePages(for: rows(0..<120))
        #expect(await settle(spy) == opened)

        // One new email: one page.
        model.preparePages(for: rows(0..<121))
        #expect(await settle(spy) == opened + 1)
        #expect(model.htmlPages["m120"] != nil)
    }
}
