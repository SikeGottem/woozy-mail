// Tests that the live service hands out briefs of mail nobody reads a reply to without reply directions, whatever the reader said.
import Foundation
import Testing
import WoozyMailCore
@testable import WoozyMailService

@Suite("Briefs of automated mail in the service")
struct AutomatedBriefServiceTests {
    @Test("A no-reply sender's brief keeps its ask but offers nothing to say back; a person's keeps its directions")
    func noReplyBriefHasNoDirections() async throws {
        let clock = TestClock()
        let engine = FakeEngine(clock: clock)
        let service = LiveMailService(providers: [FakeProvider(personal, [
            thread("bank", [message("b1", thread: "bank", from: "no-reply@bank.example", at: 2)]),
            thread("nadia", [message("n1", thread: "nadia", at: 1)]),
        ])], engine: engine, todo: FakeTodo(), storePath: tempStore(), pollInterval: 30, now: { [clock] in clock.now })
        await service.refreshNow()
        await service.waitForBriefs()
        let rows = await service.currentSnapshot.rows
        let bank = try #require(rows.first { $0.thread.id == "bank" }?.brief)
        let nadia = try #require(rows.first { $0.thread.id == "nadia" }?.brief)
        #expect(bank.kind == .needsYou && bank.directions.isEmpty, "the engine offered replies; nobody would read them")
        #expect(nadia.directions == ["Yes, Friday works", "Need till Monday"])
    }

    @Test("A message whose headers say a machine sent it takes no reply either")
    func automatedHeadersHaveNoDirections() async throws {
        let clock = TestClock()
        var sent = message("s1", thread: "shop", from: "orders@shop.example", at: 1)
        sent.isAutomated = true
        let service = LiveMailService(providers: [FakeProvider(personal, [thread("shop", [sent])])], engine: FakeEngine(clock: clock),
                                      todo: FakeTodo(), storePath: tempStore(), pollInterval: 30, now: { [clock] in clock.now })
        await service.refreshNow()
        await service.waitForBriefs()
        let brief = try #require(await service.currentSnapshot.rows.first?.brief)
        #expect(brief.directions.isEmpty)
    }
}
