// A click in a day's all-day row: it opens a new all-day event on that day, and only closes what is open when something is.
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCalendar
import WoozyMailCore

@MainActor
struct AllDayRowTests {
    private func make() async -> CalendarModel {
        let model = CalendarModel(source: SampleCalendarSource(now: snapshotNow), clock: { snapshotNow })
        await model.refresh()
        return model
    }

    @Test func aClickInTheRowOpensAnAllDayEventOnThatDay() async throws {
        let model = await make()
        let friday = try #require(model.days.dropFirst(4).first)
        model.clickAllDay(day: friday)
        let form = try #require(model.form)
        #expect(form.isAllDay)
        #expect(form.editing == nil)
        #expect(form.start == LocalTime.calendar.startOfDay(for: friday))
        #expect(form.end == form.start)
        #expect(!form.isDirty)
    }

    @Test func aClickWithAFormOpenOnlyClosesIt() async throws {
        let model = await make()
        model.openNew()
        #expect(model.form != nil)
        model.clickAllDay(day: try #require(model.days.first))
        #expect(model.form == nil)
    }
}
