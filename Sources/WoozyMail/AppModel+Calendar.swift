// The keys while the calendar is on show, New event from either side, and the once-a-minute clock that keeps the now line moving and the calendar fresh.
import Foundation
import WoozyMailCalendar
import WoozyMailCore

extension AppModel {
    /// Keys while the calendar is on show. Arrows move the focused day (in a time grid Up and Down walk its events), J and K or
    /// Command-[ and ] step the period, T is today, D, W and M pick the view, N is a new event, Return closes an untouched form,
    /// Delete deletes the open event with Undo, and Esc calls off a drag, then closes the form, then the event's card.
    func handleCalendar(_ key: Key, typing: Bool) -> Bool {
        switch key {
        case .escape:
            if calendar.escape() { return true }
            // Nothing of the calendar's left to close: the email beside the week goes.
            // The reply beside the week closes first, then the email.
            guard emailBesideShown else { return false }
            back()
            return true
        case .commandK: toggleCommandBar(); return true
        case .commandR: Task { await calendar.refresh() }; return true
        case .commandZ:
            guard !typing, canRunToast else { return false }
            runToastAction()
            return true
        case .commandReturn:
            guard calendar.formOpen else { return false }
            Task { await calendar.save() }
            return true
        case .commandD where !typing || calendar.formOpen: return duplicateOpenEvent()
        case .commandLeftBracket where !typing && !calendar.formDirty: calendar.step(-1); return true
        case .commandRightBracket where !typing && !calendar.formDirty: calendar.step(1); return true
        default: break
        }
        // A form nothing was changed in is only a look at the event, so the keys still work around it.
        guard !typing, !calendar.formDirty, !commandOpen else { return false }
        // With the email beside the week and no form open, the mail keys act on that email.
        if emailBesideShown, !calendar.formOpen, !compose.isOpen, [.e, .s, .u, .f, .r, .b].contains(key) { return handleMail(key, typing: typing) }
        let inMonth = calendar.span == .month
        switch key {
        case .j: calendar.step(1)
        case .k: calendar.step(-1)
        case .left: calendar.moveFocus(days: -1)
        case .right: calendar.moveFocus(days: 1)
        case .up: if inMonth { calendar.moveFocus(days: -7) } else { calendar.selectAdjacent(-1) }
        case .down: if inMonth { calendar.moveFocus(days: 7) } else { calendar.selectAdjacent(1) }
        case .t: calendar.showToday()
        case .d: calendar.setSpan(.day)
        case .w: calendar.setSpan(.week)
        case .m: calendar.setSpan(.month)
        case .n: openNewEvent()
        case .returnKey:
            // Return on an open, untouched form is Done.
            if calendar.formOpen { calendar.closeForm(); return true }
            guard let event = calendar.selected else { return false }
            if calendar.canChange(event) {
                calendar.openEdit(event)
            } else {
                showToast("This one can only be changed in Google Calendar.")
            }
        case .delete:
            guard let event = calendar.form?.editing ?? calendar.selected, calendar.canChange(event) else { return false }
            // A repeating event's form asks which events first.
            calendar.requestDelete(event)
        default: return false
        }
        return true
    }

    /// File > New Event, from either side: the calendar comes forward with the form open on the focused day. A form already
    /// being filled in is shown as it was, never replaced.
    func newEvent() {
        guard setup == nil, calendarIsOn else { return }
        // An email open that states an event gives the form its words, whichever side is on show.
        let stated = openSuggestion.flatMap { event in openRow.flatMap { prefill(for: event, row: $0) } }
        let key = openKey
        show(.calendar)
        commandOpen = false
        if oneScreen, stated != nil, openKey == key { emailBeside = true }
        if !calendar.formKept { openNewEvent(stated) }
    }

    /// N and New event: the form opens on the focused day, filled in from the open email when it states an event.
    func openNewEvent(_ fill: CalendarModel.Prefill? = nil) {
        if let fill = fill ?? openSuggestion.flatMap({ event in openRow.flatMap { prefill(for: event, row: $0) } }) {
            calendar.openNew(prefilling: fill)
        } else {
            calendar.openNew()
        }
    }

    // MARK: The command bar on the calendar side

    /// The calendar's own actions with their keys, each calendar to show or hide, and for typed words a day to go to and the
    /// loaded events whose titles match.
    var calendarCommandItems: [CommandItem] {
        let noun = calendar.span.noun
        var items: [CommandItem] = [
            CommandItem(id: "new-event", label: calendar.formKept ? "Go on with your event" : "New event", hint: "N", action: .newEvent, search: "add make create"),
            CommandItem(id: "today", label: "Today", hint: "T", action: .today, search: "now this week"),
            CommandItem(id: "next", label: "Next \(noun)", hint: "J", action: .stepPeriod(1), search: "forward later"),
            CommandItem(id: "previous", label: "Previous \(noun)", hint: "K", action: .stepPeriod(-1), search: "back earlier last"),
            CommandItem(id: "span-day", label: "Day", hint: "D", action: .span(.day), search: "view one day"),
            CommandItem(id: "span-week", label: "Week", hint: "W", action: .span(.week), search: "view seven days"),
            CommandItem(id: "span-month", label: "Month", hint: "M", action: .span(.month), search: "view whole month"),
        ]
        for info in calendar.calendars {
            let hidden = calendar.isHidden(info)
            items.append(CommandItem(id: "calendar-\(info.id)", label: hidden ? "Show \(info.title)" : "Hide \(info.title)", hint: "",
                                     action: .toggleCalendar(info.id), search: "calendar toggle"))
        }
        if !calendarSets.sets.isEmpty {
            for set in calendarSets.sets {
                items.append(CommandItem(id: "calset-\(set.id)", label: "Calendar set: \(set.name)", hint: "",
                                         action: .applyCalendarSet(set.id), search: "calendar set focus view \(set.name)"))
            }
            if !calendar.hidden.isEmpty {
                items.append(CommandItem(id: "calset-all", label: "Show all calendars", hint: "",
                                         action: .showAllCalendars, search: "calendar set all show"))
            }
        }
        for choice in [FreeTimes.RangeChoice.nextThreeWorkdays, .todayAndTomorrow, .thisWeek, .nextWeek] {
            items.append(CommandItem(id: "free-\(choice.rawValue)", label: "Copy free times: \(choice.shortTitle)", hint: "",
                                     action: .shareFreeTimes(choice), search: "availability free times slots share copy"))
        }
        if preferences.secondTimeZone != .off {
            items.append(CommandItem(id: "tz-off", label: "Hide second time zone", hint: preferences.secondTimeZone.title,
                                     action: .setSecondTimeZone(.off), search: "time zone timezone world clock hide off"))
        }
        for preset in SecondTimeZone.presets where preset.identifier != LocalTime.timeZone.identifier && preferences.secondTimeZone != .zone(preset.identifier) {
            items.append(CommandItem(id: "tz-\(preset.identifier)", label: "Second time zone: \(preset.city)", hint: preset.code,
                                     action: .setSecondTimeZone(.zone(preset.identifier)), search: "time zone timezone world clock \(preset.city) \(preset.code)"))
        }
        items.append(CommandItem(id: "refresh-calendar", label: "Refresh calendar", hint: "⌘R", action: .refreshCalendar, search: "sync fetch"))
        if showsHome { items.append(showHomeItem) }
        items.append(CommandItem(id: "show-mail", label: "Show mail", hint: "⌘1", action: .showMail, search: "inbox email switch"))
        if tasksIsOn { items.append(showTasksItem) }
        items.append(CommandItem(id: "keys", label: "Keys", hint: "?", action: .keys, search: "keyboard shortcuts help"))
        let query = commandQuery.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return items }
        var found: [CommandItem] = []
        if let day = Words.parseDay(query, now: now) {
            found.append(CommandItem(id: "go-to", label: "Go to \(Words.weekday(day)) \(Words.dayMonth(day, now: now))", hint: "Return",
                                     action: .goTo(day), search: query))
        }
        if let quick = quickAddCommandItem { found.append(quick) }
        found += matchingEvents(query).map { event in
            CommandItem(id: "event-\(event.id)", label: "\(Words.weekday(event.start)) \(Words.dayMonth(event.start, now: now))  \(event.title)",
                        hint: event.isAllDay ? "All day" : Words.clock(event.start), action: .openEvent(event.id), search: event.title)
        }
        let words = query.lowercased()
        return found + items.filter { "\($0.label) \($0.hint) \($0.search)".lowercased().contains(words) }
    }

    /// Up to five loaded events whose titles hold every typed word: coming ones soonest first, then past ones latest first.
    func matchingEvents(_ query: String) -> [CalendarEvent] {
        let words = query.lowercased().split(separator: " ").map(String.init)
        guard !words.isEmpty else { return [] }
        let matches = calendar.visible.filter { event in words.allSatisfy { event.title.lowercased().contains($0) } }
        let now = self.now
        let coming = matches.filter { $0.end >= now }.sorted { $0.start < $1.start }
        let past = matches.filter { $0.end < now }.sorted { $0.start > $1.start }
        return Array((coming + past).prefix(5))
    }

    /// Shows the event's period with the event open: its form when it can be changed here, else its card.
    func openEvent(_ id: String) {
        guard calendarIsOn, let event = calendar.events.first(where: { $0.id == id }) else { return }
        show(.calendar)
        calendar.show(event.start)
        calendar.open(event, toggle: false)
    }

    /// The network came back: mail and calendar are fetched again, predrafts resume, and scheduled emails that waited go.
    func networkCameBack() {
        calendar.networkCameBack()
        Task { await service.refreshNow() }
        schedulePredrafts()
        Task { await checkScheduled() }
    }

    /// Once a minute while the app runs: the now line moves, due snoozes/follow-ups wake, and every ten minutes the calendar
    /// is fetched again while the app is active, whichever side is on show. Only the live app starts this; tests and pictures never do.
    func runCalendarClock() async {
        var minutes = 0
        while !Task.isCancelled {
            do {
                try await Task.sleep(for: .seconds(60))
            } catch {
                break
            }
            guard !Task.isCancelled else { break }
            calendar.tick()
            await (service as? DueWakingMailService)?.wakeDue()
            minutes += 1
            if minutes % 10 == 0, appActive {
                Task { @MainActor [weak self] in
                    await self?.calendar.refresh()
                }
            }
        }
    }
}
