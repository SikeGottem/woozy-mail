// Tests the quick-add reader: the five lines the brief names, days, runs of days, times and ranges, lengths, repeats, words that stay in the title, and what it all opens as, in Sydney time with a fixed clock.
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCalendar
import WoozyMailCore

/// Thursday 10 December 2026, 11:00 am in Sydney.
private let thursday = sydney(2026, 12, 10, 11)

private func sydney(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
    LocalTime.calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
}

/// What a line opens as: New event's usual start is 9 am on the day (as Settings has it), an hour long.
private func open(_ text: String, now: Date = thursday) -> QuickAdd.Event {
    QuickAdd.parse(text, now: now).resolve(now: now, fallbackDay: now, startOn: { LocalTime.calendar.date(bySettingHour: 9, minute: 0, second: 0, of: $0)! },
                                          length: 3600)
}

private func timed(_ title: String, _ start: Date, _ end: Date, repeats: RepeatRule? = nil) -> QuickAdd.Event {
    QuickAdd.Event(title: title, start: start, end: end, isAllDay: false, repeatRule: repeats)
}

private func allDay(_ title: String, _ first: Date, _ last: Date? = nil, repeats: RepeatRule? = nil) -> QuickAdd.Event {
    QuickAdd.Event(title: title, start: first, end: last ?? first, isAllDay: true, repeatRule: repeats)
}

@Suite struct QuickAddTests {
    // MARK: The brief's five

    @Test func theFiveLines() {
        #expect(open("lunch with Sam fri 1pm") == timed("lunch with Sam", sydney(2026, 12, 11, 13), sydney(2026, 12, 11, 14)))
        #expect(open("dentist tomorrow 3:30-4:15") == timed("dentist", sydney(2026, 12, 11, 15, 30), sydney(2026, 12, 11, 16, 15)))
        // 9 am has gone today, so the first is tomorrow, a Friday.
        #expect(open("standup weekdays 9am") == timed("standup", sydney(2026, 12, 11, 9), sydney(2026, 12, 11, 10), repeats: .weekdays))
        #expect(open("trip 12-15 jan") == allDay("trip", sydney(2027, 1, 12), sydney(2027, 1, 15)))
        #expect(open("call mum 7pm for 30 min") == timed("call mum", sydney(2026, 12, 10, 19), sydney(2026, 12, 10, 19, 30)))
    }

    // MARK: Days

    @Test func namedDays() {
        #expect(open("review today 2pm").start == sydney(2026, 12, 10, 14))
        #expect(open("review tmrw 2pm").start == sydney(2026, 12, 11, 14))
        // A weekday is the coming one, today included; "next" is a week after it.
        #expect(open("review thu 2pm").start == sydney(2026, 12, 10, 14))
        #expect(open("review on monday at 2pm") == timed("review", sydney(2026, 12, 14, 14), sydney(2026, 12, 14, 15)))
        #expect(open("dinner next fri 7pm").start == sydney(2026, 12, 18, 19))
        #expect(open("dinner this fri 7pm").start == sydney(2026, 12, 11, 19))
        #expect(open("planning in 3 days 2pm").start == sydney(2026, 12, 13, 14))
        #expect(open("planning in 2 weeks") == allDay("planning", sydney(2026, 12, 24)))
    }

    @Test func calendarDates() {
        #expect(open("review 8/1") == allDay("review", sydney(2027, 1, 8)), "day first, and a date gone this year is next year's")
        #expect(open("review 3 dec 2027 9am").start == sydney(2027, 12, 3, 9))
        #expect(open("review dec 24") == allDay("review", sydney(2026, 12, 24)))
        #expect(open("review 24th of december at 10am").start == sydney(2026, 12, 24, 10))
        #expect(open("party sat 19 dec 8pm").start == sydney(2026, 12, 19, 20), "a weekday that matches its date")
        // 13 December is a Sunday: the date decides, and the weekday that doesn't fit stays in the title.
        let mismatched = open("lunch fri 13 dec 1pm")
        #expect(mismatched.title == "lunch fri" && mismatched.start == sydney(2026, 12, 13, 13))
    }

    @Test func runsOfDays() {
        #expect(open("flight 30 dec - 2 jan") == allDay("flight", sydney(2026, 12, 30), sydney(2027, 1, 2)))
        #expect(open("course jan 12-15") == allDay("course", sydney(2027, 1, 12), sydney(2027, 1, 15)))
        #expect(open("course 12 to 15 jan 2027") == allDay("course", sydney(2027, 1, 12), sydney(2027, 1, 15)))
        #expect(open("offsite fri-sun") == allDay("offsite", sydney(2026, 12, 11), sydney(2026, 12, 13)))
        #expect(open("trip 12–15 jan").title == "trip", "an en dash joins a run too")
        // With a time, it runs from the first day's start to the last day's end.
        #expect(open("conference 12-15 jan 9am-5pm") == timed("conference", sydney(2027, 1, 12, 9), sydney(2027, 1, 15, 17)))
    }

    @Test func aDayAloneIsAllDayAndAllDaySaysSo() {
        #expect(open("mum's birthday 3 feb") == allDay("mum's birthday", sydney(2027, 2, 3)))
        #expect(open("focus all day tomorrow") == allDay("focus", sydney(2026, 12, 11)))
        #expect(open("deep work tomorrow for 2 hours") == timed("deep work", sydney(2026, 12, 11, 9), sydney(2026, 12, 11, 11)), "a length makes it timed")
    }

    // MARK: Times

    @Test func times() {
        #expect(open("call 3.30pm").start == sydney(2026, 12, 10, 15, 30))
        #expect(open("call 3 pm").start == sydney(2026, 12, 10, 15))
        #expect(open("call 15:45").start == sydney(2026, 12, 10, 15, 45))
        #expect(open("call 09:00 tomorrow").start == sydney(2026, 12, 11, 9))
        #expect(open("budget at 3").start == sydney(2026, 12, 10, 15), "a bare hour after at, read in the day")
        #expect(open("budget at 8").start == sydney(2026, 12, 11, 8), "8 am has gone today, so tomorrow")
        #expect(open("lunch noon fri").start == sydney(2026, 12, 11, 12))
        #expect(open("dinner tonight at 7").start == sydney(2026, 12, 10, 19), "after tonight, evening")
        // A time with no day is today, or tomorrow once it has gone.
        #expect(open("call 10am").start == sydney(2026, 12, 11, 10))
        #expect(open("call 11:30am").start == sydney(2026, 12, 10, 11, 30))
    }

    @Test func timeRanges() {
        #expect(open("meet 3-4pm") == timed("meet", sydney(2026, 12, 10, 15), sydney(2026, 12, 10, 16)))
        #expect(open("brunch sun 11-1pm") == timed("brunch", sydney(2026, 12, 13, 11), sydney(2026, 12, 13, 13)))
        #expect(open("work fri 9am to 5") == timed("work", sydney(2026, 12, 11, 9), sydney(2026, 12, 11, 17)))
        #expect(open("work fri from 9 to 5") == timed("work", sydney(2026, 12, 11, 9), sydney(2026, 12, 11, 17)))
        #expect(open("study fri 11:30-1:30") == timed("study", sydney(2026, 12, 11, 11, 30), sydney(2026, 12, 11, 13, 30)))
        #expect(open("study fri 13:00 - 14:30") == timed("study", sydney(2026, 12, 11, 13), sydney(2026, 12, 11, 14, 30)))
        // An end before the start runs past midnight.
        #expect(open("late shift fri 10pm-1am") == timed("late shift", sydney(2026, 12, 11, 22), sydney(2026, 12, 12, 1)))
    }

    @Test func lengths() {
        #expect(open("chat fri 1pm for an hour").end == sydney(2026, 12, 11, 14))
        #expect(open("chat fri 1pm for half an hour").end == sydney(2026, 12, 11, 13, 30))
        #expect(open("chat fri 1pm for 1.5 hours").end == sydney(2026, 12, 11, 14, 30))
        #expect(open("chat fri 13:00 for 1h30").end == sydney(2026, 12, 11, 14, 30))
        #expect(open("chat fri 1pm for 1 hour 15 min").end == sydney(2026, 12, 11, 14, 15))
        #expect(open("chat fri 1pm for 90 mins").end == sydney(2026, 12, 11, 14, 30))
        #expect(open("quick call fri at 5pm 15m") == timed("quick call", sydney(2026, 12, 11, 17), sydney(2026, 12, 11, 17, 15)), "straight after a time")
        // An end time wins over a length.
        #expect(open("chat fri 1-2pm for 3 hours").end == sydney(2026, 12, 11, 14))
    }

    // MARK: Repeats

    @Test func repeats() {
        #expect(open("gym every mon 7am") == timed("gym", sydney(2026, 12, 14, 7), sydney(2026, 12, 14, 8), repeats: .weekly))
        #expect(open("gym mondays 7am").repeatRule == .weekly)
        #expect(open("gym mondays 7am").start == sydney(2026, 12, 14, 7))
        #expect(open("water plants daily 6pm") == timed("water plants", sydney(2026, 12, 10, 18), sydney(2026, 12, 10, 19), repeats: .daily))
        #expect(open("pay rent monthly") == allDay("pay rent", sydney(2026, 12, 10), repeats: .monthly))
        #expect(open("review every other week fri 2pm").repeatRule == .fortnightly)
        #expect(open("review fortnightly fri 2pm").start == sydney(2026, 12, 11, 14))
        #expect(open("anniversary yearly 3 feb") == allDay("anniversary", sydney(2027, 2, 3), repeats: .yearly))
        #expect(open("standup every weekday at 9:15").repeatRule == .weekdays)
    }

    @Test func weekdaysStartOnAWeekday() {
        // Friday 11 December at 5 pm: 9 am has gone, Saturday and Sunday are skipped.
        let friday = sydney(2026, 12, 11, 17)
        #expect(open("standup weekdays 9am", now: friday).start == sydney(2026, 12, 14, 9))
    }

    @Test func aRepeatTheFormCantSayStaysInTheTitle() {
        let event = open("team sync every mon and thu 10am")
        #expect(event.title == "team sync every mon and thu")
        #expect(event.repeatRule == nil && event.start == sydney(2026, 12, 11, 10))
    }

    // MARK: Words that stay

    @Test func wordsThatAreNotWhenStayAsTyped() {
        for line in ["Black Friday sale", "I sat the exam", "chat with Monday team", "room 3 dec", "pick up kids 3", "trip 12-15", "Q&A – prep", "Read Chapter 8"] {
            let parsed = QuickAdd.parse(line, now: thursday)
            #expect(!parsed.saysWhen, "\(line) read as \(parsed)")
            #expect(parsed.title == line)
        }
    }

    @Test func justATitleStartsWhereNewEventWould() {
        let event = open("Lunch")
        #expect(event == timed("Lunch", sydney(2026, 12, 10, 9), sydney(2026, 12, 10, 10)))
        #expect(!QuickAdd.parse("Lunch", now: thursday).saysWhen)
    }

    @Test func aSecondDayOrTimeStaysInTheTitle() {
        let event = open("move standup fri 9am to mon 10am")
        #expect(event.start == sydney(2026, 12, 11, 9))
        #expect(event.title.contains("mon") && event.title.contains("10am"))
    }

    @Test func punctuationAndCaseAreForgiven() {
        #expect(open("Lunch with Sam, Fri 1PM.") == timed("Lunch with Sam", sydney(2026, 12, 11, 13), sydney(2026, 12, 11, 14)))
        #expect(open("fri 1pm") == timed("", sydney(2026, 12, 11, 13), sydney(2026, 12, 11, 14)), "no title is fine: the form asks for one")
    }

    // MARK: Words for the command bar

    @Test func whatTheCommandBarSays() {
        #expect(QuickAdd.words(open("lunch fri 1pm"), now: thursday) == "Fri 11 Dec, 1 to 2 pm")
        #expect(QuickAdd.words(open("trip 12-15 jan"), now: thursday) == "12 Jan 2027 to 15 Jan 2027")
        #expect(QuickAdd.words(open("bday 3 feb"), now: thursday) == "Wed 3 Feb 2027")
        #expect(QuickAdd.words(open("standup weekdays 9am"), now: thursday) == "Every weekday from Fri 11 Dec, 9 to 10 am")
    }
}
