// Tests that a reply which could not be written ahead is tried again after a wait, a few times, instead of being given up on for the whole session.
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCalendar
import WoozyMailCore

private final class MovingClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current = snapshotNow
    var now: Date { lock.withLock { current } }
    func advance(_ seconds: TimeInterval) { lock.withLock { current = current.addingTimeInterval(seconds) } }
}

@MainActor
private func waitFor(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<400 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return condition()
}

@MainActor
@Suite struct PredraftRetry {
    @Test func aFailedOneIsTriedAgainAfterAWaitAndLeftAfterThreeTries() async {
        let clock = MovingClock()
        let sample = SampleMailService(now: snapshotNow, draftDelay: .zero)
        let spy = SpyService(sample)
        let model = AppModel(service: spy, calendar: CalendarModel(source: SampleCalendarSource(now: snapshotNow), clock: { clock.now }), clock: { clock.now })
        model.openURL = { _ in }
        model.autoDraft = false
        sample.draftFailure = "the model is busy"
        model.predrafting = true
        model.apply(sample.current)

        let waiting = model.groups.need.filter { !$0.thread.isReplied }.count
        #expect(waiting > 0)
        #expect(await waitFor { model.predraftTask == nil && spy.count("draft") == waiting }, "each is tried once")
        #expect(model.predrafts.isEmpty)
        #expect(model.predraftSkipped.isEmpty, "a failure is not the end of it")
        #expect(model.predraftFailures.count == waiting && model.predraftFailures.values.allSatisfy { $0.tries == 1 })

        // Another sync straight away does not hammer the model.
        model.apply(sample.current)
        try? await Task.sleep(for: .milliseconds(30))
        #expect(spy.count("draft") == waiting)

        // Ten minutes on, with the model back, they are written.
        clock.advance(AppModel.predraftRetry + 1)
        sample.draftFailure = nil
        model.apply(sample.current)
        #expect(await waitFor { model.predrafts.count == waiting && model.predraftTask == nil })
        #expect(spy.count("draft") == waiting * 2)
    }

    @Test func oneThatKeepsFailingIsLeftForHimToAskFor() async {
        let clock = MovingClock()
        let sample = SampleMailService(now: snapshotNow, draftDelay: .zero)
        let spy = SpyService(sample)
        let model = AppModel(service: spy, calendar: CalendarModel(source: SampleCalendarSource(now: snapshotNow), clock: { clock.now }), clock: { clock.now })
        model.openURL = { _ in }
        model.autoDraft = false
        sample.draftFailure = "this email cannot be drafted"
        model.predrafting = true
        let waiting = sample.current.rows.filter { $0.brief?.kind == .needsYou && !$0.thread.isReplied }.count
        for round in 1...AppModel.predraftTries {
            model.apply(sample.current)
            #expect(await waitFor { model.predraftTask == nil && spy.count("draft") == waiting * round })
            clock.advance(AppModel.predraftRetry + 1)
        }
        #expect(model.predraftSkipped.count == waiting && model.predraftFailures.isEmpty)
        model.apply(sample.current)
        try? await Task.sleep(for: .milliseconds(30))
        #expect(spy.count("draft") == waiting * AppModel.predraftTries, "three tries, then no more")
    }
}
