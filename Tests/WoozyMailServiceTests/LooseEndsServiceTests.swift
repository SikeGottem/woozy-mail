// Tests "Anything left?" in LiveMailService with fakes: it reads every account without changing any mail, names an account it couldn't read, and remembers what was let go.
import Foundation
import Testing
import WoozyMailCore
@testable import WoozyMailService

private func service(_ providers: [MailProvider], clock: TestClock, store: URL) -> LiveMailService {
    LiveMailService(providers: providers, engine: FakeEngine(clock: clock), todo: FakeTodo(), storePath: store, pollInterval: 30, now: { clock.now })
}

@Suite("Anything left? in the service")
struct LooseEndsServiceTests {
    @Test("Every account is read, once per thread, with no change to any mailbox or to the inbox list")
    func readsEveryAccount() async throws {
        let clock = TestClock()
        let one = FakeProvider(personal), two = FakeProvider(freelance)
        await one.setSearchResults([thread("a", [message("a1", thread: "a", at: 1)])])
        await two.setSearchResults([thread("b", account: freelance, [message("b1", thread: "b", at: 1, mine: true)])])
        let service = service([one, two], clock: clock, store: tempStore())
        let check = await service.looseEnds()
        #expect(Set(check.rows.map(\.id)) == ["\(personal.id)/a", "\(freelance.id)/b"] && check.rows.count == 2)
        #expect(check.checked.map(\.id) == [personal.id, freelance.id])
        #expect(check.problems.isEmpty && check.cutShort.isEmpty)
        #expect(check.draftsUnread == [personal.id, freelance.id], "a mailbox that can't list drafts says so")
        #expect(await one.calls == ["search:\(LookingForLooseEnds.inboxQuery)", "search:\(LookingForLooseEnds.sentQuery)"])
        #expect(await one.actionCalls.isEmpty)
        #expect(await two.actionCalls.isEmpty)
        #expect(await service.currentSnapshot.rows.isEmpty, "found threads are kept without joining the inbox")
    }

    @Test("An account that fails is named and never counted as checked")
    func namesTheOneThatFailed() async throws {
        let clock = TestClock()
        let one = FakeProvider(personal), two = FakeProvider(freelance)
        await one.setSearchResults([thread("a", [message("a1", thread: "a", at: 1)])])
        await two.setFetchError(MailError("Signed out"))
        let check = await service([one, two], clock: clock, store: tempStore()).looseEnds()
        #expect(check.checked.map(\.id) == [personal.id])
        #expect(check.problems.keys.sorted() == [freelance.id])
        #expect(check.rows.count == 1)
    }

    @Test("A mailbox with more than one look reads says so")
    func saysWhenCutShort() async throws {
        let provider = FakeProvider(personal)
        await provider.setSearchResults((0..<150).map { thread("t\($0)", [message("m\($0)", thread: "t\($0)", at: Double($0))]) })
        let check = await service([provider], clock: TestClock(), store: tempStore()).looseEnds()
        #expect(check.cutShort == [personal.id] && check.rows.count == LookingForLooseEnds.limit)
    }

    @Test("Letting go is kept across launches and can be taken back")
    func letGoIsKept() async throws {
        let clock = TestClock(), store = tempStore()
        let first = service([FakeProvider(personal)], clock: clock, store: store)
        try await first.setLetGo(threadKey: "\(personal.id)/a", messageID: "a1")
        let second = service([FakeProvider(personal)], clock: clock, store: store)
        #expect(await second.looseEnds().letGo == ["\(personal.id)/a": "a1"])
        try await second.setLetGo(threadKey: "\(personal.id)/a", messageID: nil)
        #expect(await second.looseEnds().letGo.isEmpty)
    }
}
