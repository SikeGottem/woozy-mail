// A click on an event opens it ready to change, with no card to click through; an untouched form never gets in the way of the next click, key or scroll.
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCalendar

@MainActor
@Suite struct EventClick {
    private func make() async -> CalendarModel {
        let model = CalendarModel(source: SampleCalendarSource(now: snapshotNow), clock: { snapshotNow })
        await model.refresh()
        return model
    }

    private func event(_ title: String, in model: CalendarModel) -> CalendarEvent {
        model.events.first { $0.title == title }!
    }

    @Test func aClickOnAnEventThatCanBeChangedOpensItsForm() async {
        let model = await make()
        let shoot = event("Juniper December shoot", in: model)
        model.open(shoot)
        #expect(model.form?.editing?.id == shoot.id)
        #expect(model.form?.title == "Juniper December shoot")
        #expect(model.selected == nil, "no card to click through")
        #expect(model.formDirty == false)
        #expect(model.formKept == false, "nothing to come back to yet")
    }

    @Test func aSecondClickOnItClosesTheForm() async {
        let model = await make()
        let shoot = event("Juniper December shoot", in: model)
        model.open(shoot)
        model.open(shoot)
        #expect(model.form == nil)
        model.open(shoot, toggle: false)
        model.open(shoot, toggle: false)
        #expect(model.form?.editing?.id == shoot.id, "shown from elsewhere, it ends up open")
    }

    @Test func anEventWithGuestsStillShowsItsCard() async {
        let model = await make()
        let checkIn = event("Fernhill rebrand check-in", in: model)
        model.open(checkIn)
        #expect(model.form == nil)
        #expect(model.selected?.id == checkIn.id)
        model.open(checkIn)
        #expect(model.selected == nil)
    }

    @Test func aClickOnAnotherEventGoesStraightToIt() async {
        let model = await make()
        model.open(event("Juniper December shoot", in: model))
        let cookout = event("Cookout", in: model)
        model.open(cookout)
        #expect(model.form?.editing?.id == cookout.id)
        // From a form to a card, and back.
        let checkIn = event("Fernhill rebrand check-in", in: model)
        model.open(checkIn)
        #expect(model.form == nil && model.selected?.id == checkIn.id)
        model.open(cookout)
        #expect(model.form?.editing?.id == cookout.id && model.selected == nil)
    }

    @Test func aFormWithChangesStaysAndShakes() async {
        let model = await make()
        let shoot = event("Juniper December shoot", in: model)
        model.open(shoot)
        model.form?.title = "Juniper January shoot"
        #expect(model.formDirty)
        #expect(model.formKept)
        let shakes = model.refusedSerial
        model.open(event("Cookout", in: model))
        #expect(model.form?.editing?.id == shoot.id)
        #expect(model.refusedSerial == shakes + 1)
        model.clickAway()
        #expect(model.form?.title == "Juniper January shoot")
        model.scroll(days: 1)
        #expect(model.scrollFraction == 0 && model.form != nil, "the days do not move under typed changes")
    }

    @Test func anUntouchedFormClosesWhenTheSheetIsUsed() async {
        let model = await make()
        let shoot = event("Juniper December shoot", in: model)
        model.open(shoot)
        model.clickAway()
        #expect(model.form == nil)
        model.open(shoot)
        model.step(1)
        #expect(model.form == nil)
        model.step(-1)
        model.open(shoot)
        model.dayWidth = 100
        model.scroll(days: 0.5)
        #expect(model.form == nil && model.scrollFraction == 0.5, "a sideways scroll is not blocked by a form that was only looked at")
    }

    @Test func draggingTheEventUnderItsUntouchedFormMovesIt() async {
        let model = await make()
        let shoot = event("Juniper December shoot", in: model)
        model.open(shoot)
        model.moveChanged(shoot, translation: CGSize(width: 0, height: 52), columnWidth: 100, hourHeight: 52, kind: .move)
        #expect(model.form == nil)
        #expect(model.moving?.event.id == shoot.id)
    }
}

@MainActor
private func makeModel() async -> (AppModel, SpyService, SampleCalendarSource) {
    let sample = SampleMailService(now: snapshotNow, draftDelay: .zero)
    let spy = SpyService(sample)
    let source = SampleCalendarSource(now: snapshotNow)
    let calendar = CalendarModel(source: source, clock: { snapshotNow })
    calendar.deleteGrace = .zero
    let model = AppModel(service: spy, calendar: calendar, clock: { snapshotNow })
    model.openURL = { _ in }
    model.autoDraft = false
    await calendar.refresh()
    model.apply(sample.current)
    return (model, spy, source)
}

@MainActor
@Suite struct EventClickKeys {
    @Test func theKeysWorkAroundAnUntouchedForm() async {
        let (model, _, _) = await makeModel()
        model.show(.calendar)
        let shoot = model.calendar.events.first { $0.title == "Juniper December shoot" }!
        model.calendar.open(shoot)
        #expect(model.handleCalendar(.returnKey, typing: false))
        #expect(model.calendar.form == nil, "Return is Done")
        model.calendar.open(shoot)
        let week = model.calendar.periodStart
        #expect(model.handleCalendar(.j, typing: false))
        #expect(model.calendar.form == nil && model.calendar.periodStart != week)
    }

    @Test func deleteTakesOutTheEventWhoseFormIsOpen() async {
        let (model, _, _) = await makeModel()
        model.show(.calendar)
        let shoot = model.calendar.events.first { $0.title == "Juniper December shoot" }!
        model.calendar.open(shoot)
        #expect(model.handleCalendar(.delete, typing: false))
        #expect(model.calendar.form == nil)
        #expect(!model.calendar.visible.contains { $0.id == shoot.id })
    }

    @Test func theKeysAreTheFormsOnceItHasChanges() async {
        let (model, _, _) = await makeModel()
        model.show(.calendar)
        let shoot = model.calendar.events.first { $0.title == "Juniper December shoot" }!
        model.calendar.open(shoot)
        model.calendar.form?.title = "Juniper January shoot"
        #expect(!model.handleCalendar(.j, typing: false))
        #expect(!model.handleCalendar(.delete, typing: false))
        #expect(model.calendar.form?.title == "Juniper January shoot")
    }
}
