// The calendar grid does no more work than a change needs: a new width moves the blocks without drawing them again, and the shortcuts that make that true give the same places and words as before.
import AppKit
import SwiftUI
import Testing
@testable import WoozyMail
import WoozyMailCalendar

/// Every suite that counts drawing. The counter is one for the whole app, so they take turns.
@Suite(.serialized) enum DrawingCounts {}

extension DrawingCounts {
@MainActor
@Suite struct CalendarSmooth {
    private let day = CalendarModel.monday(of: snapshotNow)

    private func placed() -> [CalendarModel.Placed] {
        // Two side by side, a cascade of five and one alone.
        let hours: [(Double, Double)] = [(8, 10), (8.25, 9.5), (12, 13), (15, 20), (15.5, 20), (16, 19), (17, 18), (17.5, 21)]
        let events = hours.enumerated().map { index, span in
            CalendarEvent(id: "personal/\(index)", eventID: "\(index)", calendarID: "personal", accountEmail: "me@example.com", title: "Event \(index)",
                          start: day.addingTimeInterval(span.0 * 3600), end: day.addingTimeInterval(span.1 * 3600), isAllDay: false)
        }
        return CalendarModel.place(events, from: day, to: day.addingTimeInterval(86_400))
    }

    @Test func blocksSitWhereTheirLaneAndTimesSay() {
        let placed = placed()
        let spots = placed.map { DayEventsLayout.Spot(placed: $0, day: day, hour: 50) }
        for width in [CGFloat(90), 163, 420] {
            let frames = DayEventsLayout.frames(placed, spots: spots, in: width)
            #expect(frames.count == placed.count)
            for event in placed {
                let slot = Lanes.slot(event, among: placed, in: width)
                let hours = CGFloat(CalendarModel.wallHours(of: event.start, on: day))
                #expect(frames[event.id]?.minX == slot.x)
                #expect(frames[event.id]?.width == slot.width)
                #expect(frames[event.id]?.minY == hours * 50)
            }
        }
    }

    /// The column only hears how many lanes fit, so that has to settle which blocks lie over others, at every width.
    @Test func howManyLanesFitSettlesWhatLiesOverWhat() {
        let placed = placed()
        for width in stride(from: CGFloat(4), through: 900, by: 1) {
            let real = Lanes.slots(for: placed, in: width)
            let stood = Lanes.slots(for: placed, in: Lanes.width(fitting: Lanes.fitting(in: width)))
            for event in placed {
                #expect(real[event.id]?.liesOver == stood[event.id]?.liesOver, "\(event.id) at \(width)")
                #expect(real[event.id]?.layer == stood[event.id]?.layer, "\(event.id) at \(width)")
            }
        }
    }

    @Test func aBlockSaysAsMuchAsItsHeightHolds() {
        #expect(EventWordsLayout.fit(title: 16, detail: 14, room: 31) == .titleAndDetail)
        #expect(EventWordsLayout.fit(title: 16, detail: 14, room: 30) == .title)
        #expect(EventWordsLayout.fit(title: 32, detail: 14, room: 30) == .oneLine)
        #expect(EventWordsLayout.fit(title: 32, detail: 14, room: nil) == .titleAndDetail)
    }

    @Test func aDaysWidthFollowsTheViewAtOnce() async {
        let model = CalendarModel(source: SampleCalendarSource(now: snapshotNow), clock: { snapshotNow })
        model.setSpan(.week)
        model.stripWidth = 700
        #expect(model.dayWidth == 700 / CGFloat(model.days.count))
        model.setSpan(.day)
        #expect(model.dayWidth == 700, "a drag right after the change is not measured against the old view")
    }

    /// The week, drawn in a window that is never shown.
    private func grid() async -> (model: AppModel, view: NSView) {
        let source = SampleCalendarSource(now: snapshotNow)
        source.addCrowd(SampleCrowd.events(now: snapshotNow))
        let calendar = CalendarModel(source: source, clock: { snapshotNow })
        await calendar.refresh()
        calendar.setSpan(.week)
        let model = AppModel(service: SampleMailService(now: snapshotNow), calendar: calendar, clock: { snapshotNow })
        let view = NSHostingView(rootView: WeekSheet(model: model))
        view.frame = NSRect(x: 0, y: 0, width: 1100, height: 800)
        let drawn = await counting { await settle(view) }
        // Drawn at all, or the counts the tests take from here prove nothing.
        #expect(drawn["EventBlock", default: 0] > 40, "\(drawn)")
        return (model, view)
    }

    /// Lets the view finish what a change asked of it.
    private func settle(_ view: NSView) async {
        for _ in 0..<4 {
            view.layoutSubtreeIfNeeded()
            // Given up rather than blocked, so the other tests on the main actor keep to their times.
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    private func counting(_ body: () async -> Void) async -> [String: Int] {
        Redraws.reset()
        Redraws.on = true
        await body()
        Redraws.on = false
        return Redraws.counts
    }

    @Test func aNewWidthMovesTheBlocksWithoutDrawingThemAgain() async {
        let (_, view) = await grid()
        let wider = await counting {
            for width in stride(from: CGFloat(1100), through: 1130, by: 5) {
                view.setFrameSize(NSSize(width: width, height: 800))
                await settle(view)
            }
        }
        // One can still be finishing its first draw on a busy Mac. Drawing for the width draws all of them, over 40.
        #expect(wider["EventBlock", default: 0] < 5, "\(wider)")
        #expect(wider["WeekSheet", default: 0] <= 1)
    }

    @Test func openingAnEventDrawsThatEventAlone() async {
        let (model, view) = await grid()
        let event = model.calendar.laidOut(on: model.calendar.days[1])[0].event
        let opened = await counting {
            model.calendar.selected = event
            await settle(view)
        }
        #expect((1...2).contains(opened["EventBlock", default: 0]), "\(opened)")
    }

    @Test func aRefreshWithNothingNewDrawsNoBlocks() async {
        let (model, view) = await grid()
        Redraws.reset()
        Redraws.on = true
        await model.calendar.refresh()
        await settle(view)
        Redraws.on = false
        #expect(Redraws.counts["EventBlock", default: 0] < 5, "\(Redraws.counts)")
    }
}
}
