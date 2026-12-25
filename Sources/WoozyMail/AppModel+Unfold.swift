// What Unfold's answers do and what it says about a day: picking a numbered answer opens it as a draft to change, and one line says when the day an email asks about is free.
import Foundation
import WoozyMailCalendar
import WoozyMailCore

extension AppModel {
    /// The answers offered under an open email, at most three. Mail nobody reads a reply to offers none.
    func answers(for row: InboxRow) -> [String] {
        guard takesReply(row), !row.thread.isReplied, !row.isHandled else { return [] }
        return Array((freshBrief(row)?.directions ?? []).prefix(3))
    }

    func takesReply(_ row: InboxRow) -> Bool { AutomatedMail.takesReply(row.thread) && scheduledReply(row.id) == nil }

    /// An answer's line was picked: its reply is written into a draft that can be changed. Nothing is sent. One already written
    /// ahead for the same answer is there at once.
    func pickAnswer(_ answer: String) {
        guard openKey != nil, sendingKey == nil else { return }
        if pane == .task { closePane() }
        if pane == .none { startDraft() }
        guard pane == .draft, !draft.sending else { return }
        if draft.direction == answer, draftHasWords || draft.writing { replyFromToolbar(); return }
        Task { await pickDirection(answer) }
    }

    /// 1 to 4 on an open email: the answer with that number, or the empty draft for the line after the last.
    func pickAnswer(number: Int) -> Bool {
        guard pane == .none, let row = openRow, takesReply(row) else { return false }
        let offered = answers(for: row)
        if number >= 1, number <= offered.count { pickAnswer(offered[number - 1]); return true }
        guard number == offered.count + 1 else { return false }
        startOwnReply()
        return true
    }

    /// "Write your own": the empty draft, or the one left there.
    func startOwnReply() {
        if pane == .none { startDraft() } else { replyFromToolbar() }
        // A reply written ahead belongs to its own numbered line, so this one starts empty.
        if pane == .draft, draft.kept == nil, isUntouchedMachineDraft, let row = openRow, draft.direction.map({ answers(for: row).contains($0) }) == true {
            var empty = DraftState()
            empty.replyAll = draft.replyAll
            empty.answering = draft.answering
            if let account = openRow?.thread.accountID { empty.text = SignatureText.attach("", signature: signature(account)) }
            draft = empty
        }
    }

    /// The day an open email asks about, and when it is free: "Friday is clear from 8 am to 4 pm". Nil when the email names no
    /// day, the day is not loaded, or it has passed.
    func freeLine(for row: InboxRow) -> (words: String, day: Date)? {
        guard calendarIsOn, let brief = freshBrief(row), let text = event(for: row)?.date ?? brief.deadline?.date,
              let day = LocalTime.date(fromDay: text), day >= LocalTime.calendar.startOfDay(for: now), calendar.knows(day) else { return nil }
        guard let words = FreeWords.day(day, events: calendar.visible, now: now) else { return nil }
        return (words, day)
    }

    /// The headline of an open email was clicked: the email closes, with any reply on it kept.
    func closeOpenEmail() {
        guard sendingKey == nil else { return }
        if pane != .none { closePane() }
        back()
    }
}

extension CalendarModel {
    /// The day is among those already fetched, so an empty one really is empty.
    func knows(_ day: Date) -> Bool {
        guard let loaded = loadedRange else { return false }
        return day >= loaded.from && day < loaded.to
    }
}

/// When a day is free, in words, between 8 am and 6 pm. All-day events, free ones and declined ones don't count.
enum FreeWords {
    static let opens = 8
    static let closes = 18
    /// A gap shorter than this is not worth naming.
    static let least: TimeInterval = 30 * 60

    struct Gap: Equatable { var from: Date; var to: Date }

    /// The day's gaps in order. Today's start from now, at the next quarter hour.
    static func gaps(_ day: Date, events: [CalendarEvent], now: Date) -> [Gap] {
        let calendar = LocalTime.calendar
        let start = calendar.startOfDay(for: day)
        guard var from = calendar.date(bySettingHour: opens, minute: 0, second: 0, of: start),
              let to = calendar.date(bySettingHour: closes, minute: 0, second: 0, of: start) else { return [] }
        if calendar.isDate(start, inSameDayAs: now) {
            let quarter: TimeInterval = 15 * 60
            from = max(from, Date(timeIntervalSinceReferenceDate: (now.timeIntervalSinceReferenceDate / quarter).rounded(.up) * quarter))
        }
        guard from < to else { return [] }
        let busy = events.filter { !$0.isAllDay && !$0.isFree && $0.myResponse?.lowercased() != "declined" && $0.end > from && $0.start < to }
            .sorted { $0.start < $1.start }
        var gaps: [Gap] = []
        var cursor = from
        for event in busy {
            if event.start.timeIntervalSince(cursor) >= least { gaps.append(Gap(from: cursor, to: event.start)) }
            cursor = max(cursor, event.end)
        }
        if to.timeIntervalSince(cursor) >= least { gaps.append(Gap(from: cursor, to: to)) }
        return gaps
    }

    /// "Friday is clear", "Friday is clear from 8 am to 4 pm", "Friday is full". The longest gap, when there are several.
    static func day(_ day: Date, events: [CalendarEvent], now: Date) -> String? {
        let calendar = LocalTime.calendar
        let name = calendar.isDate(day, inSameDayAs: now) ? "Today" : Words.dayOffset(day, from: now) < 7
            ? Words.weekday(day, long: true) : "\(Words.weekday(day)) \(Words.dayMonth(day, now: now))"
        let gaps = gaps(day, events: events, now: now)
        guard let longest = gaps.max(by: { $0.to.timeIntervalSince($0.from) < $1.to.timeIntervalSince($1.from) }) else {
            return name == "Today" ? nil : "\(name) is full"
        }
        let whole = gaps.count == 1 && calendar.component(.hour, from: longest.to) == closes
        if whole { return calendar.component(.hour, from: longest.from) == opens ? "\(name) is clear" : "\(name) is clear after \(time(longest.from))" }
        return "\(name) is clear from \(time(longest.from)) to \(time(longest.to))"
    }

    /// The calendar's headline for today: "Free from 3 to 4, then after 5:30", "Free until 4", "Free all day", "Busy until 6".
    static func today(events: [CalendarEvent], now: Date) -> String {
        let calendar = LocalTime.calendar
        let hour = calendar.component(.hour, from: now)
        if hour >= closes { return "The day is done" }
        let gaps = gaps(now, events: events, now: now)
        guard let first = gaps.first else { return "Busy until \(bare(closes))" }
        func isEnd(_ gap: Gap) -> Bool { calendar.component(.hour, from: gap.to) == closes && calendar.component(.minute, from: gap.to) == 0 }
        // Free now means the first gap starts within the quarter hour it was rounded up to.
        let freeNow = first.from.timeIntervalSince(now) <= 15 * 60
        if isEnd(first) { return freeNow ? (hour < opens + 1 ? "Free all day" : "Free from now on") : "Free after \(bare(first.from))" }
        let lead = freeNow ? "Free until \(bare(first.to))" : "Free from \(bare(first.from)) to \(bare(first.to))"
        guard gaps.count > 1 else { return lead }
        let next = gaps[1]
        return isEnd(next) ? "\(lead), then after \(bare(next.from))" : "\(lead), then \(bare(next.from)) to \(bare(next.to))"
    }

    /// "8 am", "4:30 pm", or "16:30" on a 24-hour clock.
    static func time(_ date: Date) -> String {
        let parts = LocalTime.calendar.dateComponents([.hour, .minute], from: date)
        return readableTime(String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)) ?? clockTime(date)
    }

    /// "4" or "5:30", with no am or pm: the headline is about the working day, so it can only be one of them.
    private static func bare(_ date: Date) -> String {
        let words = time(date)
        return words.hasSuffix(" am") || words.hasSuffix(" pm") ? String(words.dropLast(3)) : words
    }

    private static func bare(_ hour: Int) -> String { ClockWords.style == .twentyFourHour ? "\(hour):00" : "\(hour > 12 ? hour - 12 : hour)" }
}
