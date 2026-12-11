// What a one-line row says beside its title, worked out from stored fields: the date chip, the project's colour, the Later groups, the task being worked on, and whether the whole list fits open.
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

// MARK: - Date chip

/// The short date at the end of a row: "2h late", "Today", "5 pm", "Fri", "1 Dec", "From Tue", "Earlier". The full sentence stays in `dueLine` for the tooltip.
public struct DateChip: Equatable, Sendable {
    public enum Tone: Equatable, Sendable {
        /// Past its date or its time. Only ever a task.
        case late
        /// Due today.
        case today
        case plain
    }

    public var text: String
    public var tone: Tone
    /// It has a readable repeat rule, which draws as a small glyph before the words.
    public var repeats: Bool

    public init(text: String, tone: Tone, repeats: Bool = false) {
        self.text = text
        self.tone = tone
        self.repeats = repeats
    }
}

/// Nil with no readable date. A deadline is never late here: a date that has gone by is stated plainly, because it may well have gone in.
public func dateChip(date: String?, time: String?, recurring: String? = nil, isDeadline: Bool = false, now: Date,
                     clock: PanelClock = PanelClock()) -> DateChip? {
    guard let date, let days = dueDays(date, now: now, timeZone: clock.timeZone), let day = chipDay(date, timeZone: clock.timeZone) else { return nil }
    let repeats = RepeatRule(stored: recurring, anchor: date) != nil
    func chip(_ text: String, _ tone: DateChip.Tone) -> DateChip { DateChip(text: text, tone: tone, repeats: repeats) }

    if days < 0 {
        if isDeadline { return chip(dayWords(day, now: now, clock: clock), .plain) }
        // A day gone by is said calmly, as where it came from: "From Tue" within the week, "Earlier" before that (the tooltip keeps the
        // date, and the column keeps its two widths). "Late" is kept for a time gone by today.
        return chip(days > -7 ? "From " + clock.weekday(day) : "Earlier", .plain)
    }
    if days == 0 {
        // The pill's own words for lateness, so the two can't say it differently.
        if !isDeadline, let late = overdueWords(dueDate: date, dueTime: time, now: now, clock: clock) { return chip(late, .late) }
        if let moment = dueMoment(date, time: time, timeZone: clock.timeZone), moment > now { return chip(clock.dueTime(moment), .today) }
        return chip("Today", .today)
    }
    if days == 1 { return chip("Tomorrow", .plain) }
    if days < 7 { return chip(clock.weekday(day), .plain) }
    return chip(dayWords(day, now: now, clock: clock), .plain)
}

/// "1 Dec", and "1 Dec 2027" when that isn't this year.
private func dayWords(_ day: Date, now: Date, clock: PanelClock) -> String {
    let calendar = Formatters.gregorian(clock.timeZone)
    let year = calendar.component(.year, from: day)
    return clock.dayMonth(day) + (year == calendar.component(.year, from: now) ? "" : " \(year)")
}

/// Noon on the date, so the day never slips across a daylight-saving edge.
private func chipDay(_ iso: String, timeZone: TimeZone) -> Date? {
    guard TodoDatabase.isISODate(iso) else { return nil }
    let parts = iso.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 3 else { return nil }
    return Formatters.gregorian(timeZone).date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
}

extension TodoTask {
    /// This task's chip, from its own stored date, time and rule.
    public func dateChip(now: Date, clock: PanelClock = PanelClock()) -> DateChip? {
        WoozyTodoCore.dateChip(date: dueDate, time: dueTime, recurring: recurring, now: now, clock: clock)
    }

    /// The project to show a dot for. A catch-all project says nothing, so it has none.
    public var shownProject: String? { shownProjectName(projectName) }
}

// MARK: - Project colour

/// How many project colours there are. Ink holds that many per mode.
public let projectColourCount = 8

/// A project's name as a row shows it, or nil when there's nothing worth a dot.
public func shownProjectName(_ name: String?) -> String? {
    guard let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty, !isCatchAllProject(trimmed) else { return nil }
    return trimmed
}

/// The same colour for the same project on every launch: FNV-1a over the lowercased name. Swift's own hash is seeded per process.
public func projectColourIndex(_ name: String?) -> Int? {
    guard let shown = shownProjectName(name) else { return nil }
    var hash: UInt64 = 0xcbf29ce484222325
    for byte in shown.lowercased().utf8 {
        hash ^= UInt64(byte)
        hash = hash &* 0x100000001b3
    }
    return Int(hash % UInt64(projectColourCount))
}

// MARK: - Later, in two groups

/// A date the panel can read puts a Later row under Coming up.
public func hasReadableDue(_ task: TodoTask, now: Date) -> Bool { dueDays(task.dueDate, now: now) != nil }

/// Later, split by whether there's a date. The order given is kept, which is `laterLaneOrder`'s: soonest first, then undated as they were.
public func laterGroups(_ later: [TodoTask], now: Date) -> (comingUp: [TodoTask], whenever: [TodoTask]) {
    (later.filter { hasReadableDue($0, now: now) }, later.filter { !hasReadableDue($0, now: now) })
}

// MARK: - The task being worked on

/// The Today task being worked on, by the pill's own rules. The card at the top of Today reads this, so the two can't disagree.
public struct WorkingState: Equatable, Sendable {
    public var taskID: Int64
    public var title: String
    public var started: Date
    /// A recent start, since the Mac last woke. Anything else is "since 9:16 pm" with a still dot.
    public var live: Bool

    public init(taskID: Int64, title: String, started: Date, live: Bool) {
        self.taskID = taskID
        self.title = title
        self.started = started
        self.live = live
    }
}

/// Whether a start can be called live, and what the log says when it can't.
func workingIsLive(taskID: Int64, started: Date, now: Date, liveFloor: Date?) -> (live: Bool, refusal: String?) {
    let age = now.timeIntervalSince(started)
    if age < liveWindow, let floor = liveFloor, started >= floor { return (true, nil) }
    if age >= liveWindow { return (false, "working: \(taskID) start \(Int(age / 3600))h old, past the live window") }
    if liveFloor == nil { return (false, "working: \(taskID) last wake unknown") }
    return (false, "working: \(taskID) started before the last wake")
}

/// Nil when nothing in Today has a recorded start inside the working window. It doesn't depend on what else the pill is saying:
/// an event on the pill doesn't stop the work.
public func workingState(content: PanelContent, now: Date, liveFloor: Date?) -> WorkingState? {
    var trace = PillTrace()
    guard let task = workingRow(content, now: now, trace: &trace), let started = task.startedAt else { return nil }
    return WorkingState(taskID: task.id, title: task.title, started: started,
                        live: workingIsLive(taskID: task.id, started: started, now: now, liveFloor: liveFloor).live)
}

// MARK: - Does the whole list fit?

/// What the open list holds, counted by the height each thing takes.
public struct OpenListShape: Equatable, Sendable {
    /// Lines in the heading, 1 to 3.
    public var headerLines = 1
    public var hasCard = false
    /// Today's rows, the card not among them.
    public var todayRows = 0
    /// Today has no rows, and says so in words.
    public var todayIsEmpty = false
    public var picks = 0
    /// Group labels on show, Today's and Suggested's among them.
    public var groups = 0
    /// One-line rows behind Everything else.
    public var rows = 0
    /// Rows with a second line: suggestions, rows asking something.
    public var tallRows = 0
    /// Cards and notes, which wrap.
    public var blocks = 0
    /// Rows with a date, which take a second line when a theme puts dates under titles (step 5).
    public var datedRows = 0

    public init() {}
}

/// About how tall the panel's list would be with Everything else open. An estimate from counts, never the measured height, which
/// would depend on the answer. A theme's structure (`StageGeometry.structure`) adds its heading, row gaps, date lines and containers.
public func estimatedOpenBodyHeight(_ shape: OpenListShape) -> CGFloat {
    let structure = StageGeometry.structure
    var height: CGFloat = structure.headingBase + structure.headingLine * CGFloat(max(1, shape.headerLines))
        + (structure.headingInList ? StageGeometry.blockGap : 0)
    let gap = structure.rowGap
    if shape.hasCard { height += StageGeometry.cardHeight + 6 + gap }
    if shape.todayIsEmpty { height += 60 }
    height += (StageGeometry.rowHeight + gap) * CGFloat(shape.todayRows + shape.picks + shape.rows)
    height += (StageGeometry.rowHeight + 24 + gap) * CGFloat(shape.tallRows)
    height += structure.datedRowExtra * CGFloat(shape.datedRows)
    height += (StageGeometry.groupHeaderHeight + StageGeometry.groupGap - 2 + structure.groupExtra) * CGFloat(shape.groups)
    height += 64 * CGFloat(shape.blocks)
    // The Everything else row, and the foot of the list.
    return height + 44 + 24
}

/// Everything else starts open only when all of it fits without scrolling.
public func listFitsOpen(estimatedHeight: CGFloat, viewport: CGFloat) -> Bool { estimatedHeight <= viewport }
