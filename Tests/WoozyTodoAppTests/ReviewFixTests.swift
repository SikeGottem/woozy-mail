// Tests what three critics found in the scannable panel: the breathing dot under a row that strips animations, a ticked card going quiet, the card holding still on a minute tick, cool project colours, stepped date widths, and what the open-list estimate counts.
import AppKit
import SwiftUI
import XCTest
@testable import WoozyTodo
@testable import WoozyTodoCore

@MainActor
final class ReviewFixTests: XCTestCase {
    private func task(_ id: Int64, _ title: String, section: String = "today", status: String = "todo", due: String? = nil, project: String? = nil,
                      started: Date? = nil) -> TodoTask {
        TodoTask(id: id, title: title, section: section, status: status, dueDate: due, projectName: project, startedAt: started)
    }

    private func model(_ snapshot: PanelSnapshot, now: Date = Date()) -> PanelModel {
        PanelModel(snapshot: snapshot, readout: .absent(.noFile), now: now, form: .panel, isKey: false, moreOpen: true, isSample: false)
    }

    private func spin(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    private final class Seen { var scales: [CGFloat] = [] }

    /// The row strips animations from its insides so words never crossfade. The dot's loop has to survive that, or it snaps to 60% and sits there.
    func testTheCardsDotBreathesInsideARowThatStripsAnimations() {
        let reduce = Motion.reduce
        Motion.reduce = false
        addTeardownBlock { @MainActor in Motion.reduce = reduce }
        let now = Date()
        let model = model(PanelSnapshot(today: [task(1, "Plan the posts", status: "in_progress", started: now.addingTimeInterval(-600))]), now: now)
        model.liveFloor = .distantPast
        let spec = TodayRowView.spec(model.displayToday[0], model: model)
        guard case .timer(_, let live) = spec.trailing else { return XCTFail("the working task is the card, with a timer") }
        XCTAssertTrue(live)

        let seen = Seen()
        let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: 456, height: 200), styleMask: .borderless, backing: .buffered, defer: false)
        window.ignoresMouseEvents = true
        window.contentView = NSHostingView(rootView: PanelBody(model: model)
            .coordinateSpace(.named("surface"))
            .environment(\.breathProbe, { seen.scales.append($0) })
            .environment(\.ink, Ink.make(dark: false, increaseContrast: false)))
        window.alphaValue = 0
        window.orderBack(nil)
        addTeardownBlock { @MainActor in window.orderOut(nil) }
        spin(1.4)
        let between = Set(seen.scales.filter { $0 > 0.61 && $0 < 0.99 }.map { ($0 * 100).rounded() })
        XCTAssertGreaterThan(between.count, 4, "it passes through the sizes between full and 60%, so it's breathing and didn't snap: \(seen.scales.count) draws")
    }

    func testATickedCardStopsLookingLive() {
        let now = Date()
        let model = model(PanelSnapshot(today: [task(1, "Plan the posts", status: "in_progress", started: now.addingTimeInterval(-600))]), now: now)
        model.liveFloor = .distantPast
        let shown = model.displayToday[0]
        XCTAssertEqual(shown.card?.live, true)
        let ticked = TodayDisplay(id: shown.id, title: shown.title, row: shown.row, phase: .checked, undoOffered: true, card: shown.card)
        let spec = TodayRowView.spec(ticked, model: model)
        guard case .timer(let words, let live) = spec.trailing else { return XCTFail("it keeps the card's shape, so nothing changes height") }
        XCTAssertFalse(live, "a done row has no green edge and no breathing dot")
        XCTAssertTrue(words.hasPrefix("since"), "and its timer has stopped counting: \(words)")
    }

    /// A start ageing out of the working window is found by the clock alone. The card must leave on the same hold as any other row, and
    /// never jump out from under the pointer.
    func testTheCardHoldsItsPlaceUnderThePointerWhenItsStartAgesOut() async {
        let now = Date()
        let started = now.addingTimeInterval(-workingWindow + 1.0)
        let model = model(PanelSnapshot(today: [task(2, "First"), task(1, "Plan the posts", status: "in_progress", started: started)]), now: now)
        model.liveFloor = .distantPast
        XCTAssertEqual(model.displayToday.first?.id, .today(1), "it's the card, and leads")
        model.pointerInside = true
        try? await Task.sleep(for: .milliseconds(1300))
        await model.clockTick()
        XCTAssertEqual(model.displayToday.first?.id, .today(1), "the rows are held, and the card with them")
        XCTAssertEqual(model.displayToday.first?.card?.live, false, "but it claims nothing it can't vouch for")
        model.pointerInside = false
        XCTAssertNil(model.displayToday.first?.card, "the pointer has left, so the rows are placed again")
        XCTAssertEqual(model.displayToday.first?.id, .today(2))
    }

    func testNoProjectColourCanBeMistakenForLateTodayOrDone() {
        for dark in [false, true] {
            let ink = Ink.make(dark: dark, increaseContrast: false)
            XCTAssertEqual(ink.projectDots.count, projectColourCount)
            for colour in ink.projectDots {
                let rgb = NSColor(colour).usingColorSpace(.sRGB)!
                var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
                rgb.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
                let degrees = hue * 360
                // Red through amber and yellow to green, and back round through pink, belong to the date column and to progress.
                let warmOrGreen = degrees < 165 || degrees > 300
                XCTAssertFalse(warmOrGreen && saturation > 0.3, "hue \(Int(degrees)) at saturation \(saturation), dark \(dark)")
            }
        }
    }

    func testDatesTakeSteppedWidthsSoTitlesEndInAFewPlaces() {
        let now = Date()
        var widths = Set<CGFloat>()
        for text in ["Today", "Fri", "5 pm", "1 Dec", "Tomorrow", "From Tue", "Earlier", "2h late", "2:16 pm", "19 Nov"] {
            var spec = RowSpec(id: .today(1), title: "A title")
            spec.trailing = .chip(DateChip(text: text, tone: .plain))
            XCTAssertGreaterThanOrEqual(spec.restWidth, DateChipView.width(DateChip(text: text, tone: .plain)), text)
            widths.insert(spec.titleWidth)
        }
        XCTAssertLessThanOrEqual(widths.count, 2, "nine different dates, two places a title can end")
        // The dot has its own slot: a project changes nothing about where the title ends or where the date sits.
        var plain = RowSpec(id: .today(1), title: "A title")
        plain.trailing = .chip(DateChip(text: "Fri", tone: .plain))
        var dotted = plain
        dotted.project = "Tidepool"
        XCTAssertEqual(plain.titleWidth, dotted.titleWidth)
        XCTAssertEqual(plain.trailingWidth, dotted.trailingWidth)
        _ = now
    }

    func testTheOpenListEstimateCountsTheLinesItUsedToMiss() {
        let later = [task(5, "Later", section: "this_week")]
        let base = model(PanelSnapshot(today: [task(1, "One")], later: later)).openListShape
        let more = model(PanelSnapshot(today: [task(1, "One")], later: later,
                                       suggestions: [Suggestion(id: 9, title: "S", origin: "o", isMaybe: false, priority: 1, reason: "")], suggestionsMore: 4)).openListShape
        XCTAssertEqual(more.blocks, base.blocks + 1, "the \u{201C}+4 more waiting\u{201D} line takes room")
    }

    /// The date goes in the date column, and the question under it is short.
    func testConfirmRowsCarryTheirDateForTheDateColumn() throws {
        var options = SamplePlan.Options()
        options.pickTaskIDs = []
        options.overdueDeadlineDays = [89]
        let now = Date()
        let content = merge(PanelSnapshot(), .live(try Plan.decode(SamplePlan.json(now: now, options))), now: now)
        let row = try XCTUnwrap(content.toConfirm.first)
        XCTAssertFalse(row.day.isEmpty)
        XCTAssertEqual(row.detail, "Due \(row.day). Did you hand it in?", "the sentence stays whole for the tooltip and VoiceOver")
    }
}
