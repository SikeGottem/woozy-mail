// Pure merge of the database snapshot and the engine plan into what the panel says: next up, attention, rows, reasons, status lines.
import Foundation
#if canImport(ucrt)
import ucrt
#endif

// MARK: - Clock and wording

public struct PanelClock: Sendable {
    public var timeZone: TimeZone
    public var uses24Hour: Bool

    public init(timeZone: TimeZone = TodoDatabase.timeZone, uses24Hour: Bool? = nil) {
        self.timeZone = timeZone
        if let uses24Hour {
            self.uses24Hour = uses24Hour
        } else {
            let pattern = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .autoupdatingCurrent) ?? "h a"
            self.uses24Hour = !pattern.contains("a")
        }
    }

    private func formatter(_ pattern: String) -> DateFormatter {
        Formatters.date(pattern, locale: "en_AU", timeZone: timeZone, lowerAmPm: true)
    }

    /// "8:00 pm" (or "20:00"). The one time style, everywhere.
    public func full(_ date: Date) -> String { formatter(uses24Hour ? "HH:mm" : "h:mm a").string(from: date) }
    public func dayLabel(_ date: Date) -> String { formatter("EEE d MMM").string(from: date) }
    public func longDay(_ date: Date) -> String { formatter("EEEE d MMMM").string(from: date) }
    /// "Thu", for a date inside the coming week.
    public func weekday(_ date: Date) -> String { formatter("EEE").string(from: date) }
    /// "7 Aug".
    public func dayMonth(_ date: Date) -> String { formatter("d MMM").string(from: date) }

    public func isSameDay(_ a: Date, _ b: Date) -> Bool {
        Formatters.gregorian(timeZone).isDate(a, inSameDayAs: b)
    }

    /// "8:00 pm" today, otherwise "Wed 4 Nov, 8:00 pm".
    public func moment(_ date: Date, now: Date) -> String {
        isSameDay(date, now) ? full(date) : "\(dayLabel(date)), \(full(date))"
    }

    /// An all-day row's end is exclusive, so its last day is the one before. "through Wed 4 Nov".
    public func through(allDayEnd end: Date) -> String {
        let calendar = Formatters.gregorian(timeZone)
        return "through \(dayLabel(calendar.date(byAdding: .day, value: -1, to: end) ?? end))"
    }

    /// How long a row running now goes on: "through Thu 5 Nov" for an all-day one, which has no time to name, otherwise "until 8:00 pm".
    public func until(_ event: PlanEvent, now: Date) -> String {
        event.allDay ? through(allDayEnd: event.end) : "until \(moment(event.end, now: now))"
    }

    /// When a row still to come starts. An all-day one has a day and no time.
    public func start(of event: PlanEvent, now: Date) -> String {
        event.allDay ? dayLabel(event.start) : moment(event.start, now: now)
    }

    /// "since Mon" for a row that began earlier this week, "since 28 Oct" from further back, where a weekday would be ambiguous.
    public func since(_ start: Date, now: Date) -> String {
        let calendar = Formatters.gregorian(timeZone)
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: start), to: calendar.startOfDay(for: now)).day ?? 0
        return "since \(days < 7 ? weekday(start) : dayMonth(start))"
    }
}

extension String {
    /// Joins the last two words, so a wrapped line never ends on one word alone. A short title has nothing to protect.
    public var keepingLastWordsTogether: String {
        let words = split(separator: " ", omittingEmptySubsequences: false)
        guard words.count >= 3, words.suffix(2).allSatisfy({ !$0.isEmpty }), words.suffix(2).joined().count <= 30 else { return self }
        return words.dropLast().joined(separator: " ") + "\u{00A0}" + words[words.count - 1]
    }

    /// Stays on one line: a header breaks before a date, never between the date and its time.
    var unbroken: String { replacingOccurrences(of: " ", with: "\u{00A0}") }
}

/// Whole days from the local midnight of `now` to the due date. Nil for a missing or unreadable date.
public func dueDays(_ iso: String?, now: Date, timeZone: TimeZone = TodoDatabase.timeZone) -> Int? {
    guard let iso, TodoDatabase.isISODate(iso) else { return nil }
    let parser = Formatters.date("yyyy-MM-dd", locale: "en_US_POSIX", timeZone: timeZone)
    guard let due = parser.date(from: iso) else { return nil }
    let calendar = Formatters.gregorian(timeZone)
    return calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: due).day
}

private func dayStart(_ iso: String, timeZone: TimeZone) -> Date? {
    guard TodoDatabase.isISODate(iso) else { return nil }
    return Formatters.date("yyyy-MM-dd", locale: "en_US_POSIX", timeZone: timeZone).date(from: iso)
}

/// The moment a task with this date and "HH:MM" is due. Nil when the time is missing or unreadable.
public func dueMoment(_ iso: String?, time: String?, timeZone: TimeZone = TodoDatabase.timeZone) -> Date? {
    guard let iso, let time, let start = dayStart(iso, timeZone: timeZone) else { return nil }
    let parts = time.split(separator: ":").compactMap { Int($0) }
    guard parts.count >= 2, (0..<24).contains(parts[0]), (0..<60).contains(parts[1]) else { return nil }
    return Formatters.gregorian(timeZone).date(bySettingHour: parts[0], minute: parts[1], second: 0, of: start)
}

/// How late a task due today is, by the clock. Nil unless its due time has passed today, so this never ages with the file.
public func minutesLate(dueDate: String?, dueTime: String?, now: Date, timeZone: TimeZone = TodoDatabase.timeZone) -> Int? {
    guard dueDays(dueDate, now: now, timeZone: timeZone) == 0, let due = dueMoment(dueDate, time: dueTime, timeZone: timeZone), now > due else { return nil }
    return max(1, Int(now.timeIntervalSince(due) / 60))
}

/// "just now", "12 min", "3 h", "2 days": the age part of every quiet status line.
public func agePhrase(from then: Date, to now: Date) -> String {
    let minutes = Int(now.timeIntervalSince(then) / 60)
    if minutes < 1 { return "just now" }
    if minutes < 60 { return "\(minutes) min ago" }
    let hours = minutes / 60
    if hours < 48 { return "\(hours) h ago" }
    return "\(hours / 24) days ago"
}

/// "40 min" or "1 h 40 min".
public func spanPhrase(minutes: Int) -> String {
    let minutes = max(0, minutes)
    if minutes < 60 { return "\(minutes) min" }
    let hours = minutes / 60
    let rest = minutes % 60
    return rest == 0 ? "\(hours) h" : "\(hours) h \(rest) min"
}

// MARK: - Why-line

public struct WhyInput: Equatable, Sendable {
    public var dueDate: String?
    public var dueTime: String?
    public var minutesLate: Int?
    public var lastTouched: Date?
    public var untouchedDays: Int?
    /// A deadline has no way to be late here: only "To confirm" can say what happened to it.
    public var isDeadline: Bool
    public var status: String?
    public var dependentsOpen: Int
    public var weight: Double?
    public var priority: String?
    public var originSender: String?
    public var originURL: URL?
    public var projectName: String?
    public var context: String?
    public var title: String?
    public var taskDescription: String?

    public init(dueDate: String? = nil, dueTime: String? = nil, minutesLate: Int? = nil, lastTouched: Date? = nil, untouchedDays: Int? = nil, isDeadline: Bool = false,
                status: String? = nil, dependentsOpen: Int = 0, weight: Double? = nil,
                priority: String? = nil, originSender: String? = nil, originURL: URL? = nil,
                projectName: String? = nil, context: String? = nil, title: String? = nil, taskDescription: String? = nil) {
        self.dueDate = dueDate
        self.dueTime = dueTime
        self.minutesLate = minutesLate
        self.lastTouched = lastTouched
        self.untouchedDays = untouchedDays
        self.isDeadline = isDeadline
        self.status = status
        self.dependentsOpen = dependentsOpen
        self.weight = weight
        self.priority = priority
        self.originSender = originSender
        self.originURL = originURL
        self.projectName = projectName
        self.context = context
        self.title = title
        self.taskDescription = taskDescription
    }
}

public struct WhyLine: Equatable, Sendable {
    public var facts: [String]
    public var origin: String?
    public var originURL: URL?

    public init(facts: [String], origin: String?, originURL: URL?) {
        self.facts = facts
        self.origin = origin
        self.originURL = originURL
    }

    /// Plain-text form, without the link arrow.
    public var factsText: String {
        (facts + (origin.map { [$0] } ?? [])).reduce(into: "") { line, part in
            if line.isEmpty {
                line = part
            } else {
                line += (line.hasSuffix(".") || line.hasSuffix("\u{2026}") ? " " : ". ") + part
            }
        }
    }
    public var text: String { factsText + (originURL != nil ? " \u{2197}" : "") }
}

/// Buckets that hold whatever has no real project. Naming one says nothing, so it's treated as no project at all.
public func isCatchAllProject(_ name: String) -> Bool {
    ["general", "misc", "miscellaneous", "other", "inbox", "none", "uncategorized", "uncategorised"]
        .contains(name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
}

public func duePhrase(days: Int) -> String {
    switch days {
    case ..<(-1): return "\(-days) days late"
    case -1: return "1 day late"
    case 0: return "Due today"
    case 1: return "Due tomorrow"
    default: return "Due in \(days) days"
    }
}

/// A past deadline's date, without saying it was missed: "2 days ago".
public func agoPhrase(days: Int) -> String { -days == 1 ? "1 day ago" : "\(-days) days ago" }

private func firstSentence(of flat: String) -> String {
    var end = flat.endIndex
    var index = flat.startIndex
    while index < flat.endIndex {
        let next = flat.index(after: index)
        if ".!?".contains(flat[index]), next == flat.endIndex || flat[next] == " " {
            end = index
            break
        }
        index = next
    }
    return String(flat[..<end]).trimmingCharacters(in: .whitespaces)
}

/// The first sentence of a description, when it's short enough to be a reason. Nil for anything longer, so no row carries a paragraph.
public func shortFirstSentence(_ text: String?, title: String? = nil, limit: Int = 60) -> String? {
    guard let flat = text?.split(whereSeparator: \.isNewline).first?.trimmingCharacters(in: .whitespaces), !flat.isEmpty else { return nil }
    let sentence = firstSentence(of: flat)
    // Cut at an abbreviation, or just the title again: neither says anything.
    guard sentence.count >= 12, sentence.count <= limit, sentence.contains(" ") else { return nil }
    if let title, sentence.caseInsensitiveCompare(title) == .orderedSame { return nil }
    return sentence
}

/// What two lines of a Today row's why-line can hold, a little under what they fit, because wrapping wastes some at the end of the first.
public let todayReasonCharacters = 88

/// The sentence a Today row always shows. A long one is cut between words at the end of the row's second line, so it's still a reason and never a paragraph.
public func todayReason(_ text: String?, title: String? = nil, room: Int = todayReasonCharacters) -> String? {
    guard let flat = text?.split(whereSeparator: \.isNewline).first?.trimmingCharacters(in: .whitespaces), !flat.isEmpty else { return nil }
    let sentence = firstSentence(of: flat)
    // A lone word before the first stop is an abbreviation, not a sentence, and says nothing.
    guard sentence.contains(" "), sentence.count >= 6 else { return nil }
    if let title, sentence.caseInsensitiveCompare(title) == .orderedSame { return nil }
    guard sentence.count >= room else { return sentence + "." }
    return fitWords(sentence, width: CGFloat(room), measure: { CGFloat($0.count) })
}

/// Whole Sydney calendar days between two moments, the way the engine counts them, so 9 Sep to 4 Nov is 8 weeks at any hour.
func calendarDays(from start: Date, to end: Date, timeZone: TimeZone = TodoDatabase.timeZone) -> Int {
    let calendar = Formatters.gregorian(timeZone)
    return calendar.dateComponents([.day], from: calendar.startOfDay(for: start), to: calendar.startOfDay(for: end)).day ?? 0
}

/// "no edit in 8 weeks", from 7 days on. It's a claim about the row, not his work, because work done in chat doesn't touch the row. Sooner than that
/// it isn't worth saying. The engine's own count wins, so no two surfaces disagree.
func untouchedPhrase(days known: Int? = nil, since touched: Date?, now: Date) -> String? {
    guard let days = known ?? touched.map({ calendarDays(from: $0, to: now) }) else { return nil }
    if days < 7 { return nil }
    if days < 14 { return "no edit in \(days) days" }
    if days < 84 { return "no edit in \(days / 7) weeks" }
    return "no edit in \(days / 30) months"
}

/// What the due date says, with its time when there is one. In the Due list the left column already gives the count, so only a time is added there.
private func dueFact(_ input: WhyInput, now: Date, clock: PanelClock, dueInColumn: Bool) -> String? {
    guard let days = dueDays(input.dueDate, now: now) else { return nil }
    if input.isDeadline {
        // Only a hedge: whether it went in isn't known. The Due list's column already says when.
        if dueInColumn { return days < 0 ? "Not marked handed in" : nil }
        return days < 0 ? "Due \(agoPhrase(days: days))" : duePhrase(days: days)
    }
    let due = dueMoment(input.dueDate, time: input.dueTime)
    let late = minutesLate(dueDate: input.dueDate, dueTime: input.dueTime, now: now) ?? (days == 0 ? input.minutesLate : nil)
    if let due, late != nil { return "Was due \(clock.full(due))".unbroken }
    if let due, days == 0 { return "Due \(clock.full(due)) today".unbroken }
    if let due, days == 1 { return "Due \(clock.full(due)) tomorrow".unbroken }
    if let due, days > 1, dueInColumn { return "Due \(clock.full(due)) \(clock.dayLabel(due))".unbroken }
    return dueInColumn ? nil : duePhrase(days: days)
}

/// The same room a why-line has always had: a sentence may replace a label, but the row can't grow a line for it.
private let whyLineCharacters = 46
private func whyLines(_ parts: [String]) -> Int { max(1, (parts.joined(separator: ". ").count + whyLineCharacters - 1) / whyLineCharacters) }

/// The one reason sentence, for engine and database rows alike. Reasons are recomputed so they never age, and raw source
/// tokens such as woozy.db:tasks can't reach the screen because only these structured fields go in. Nil when nothing is known.
public func whyLine(_ input: WhyInput, now: Date, clock: PanelClock = PanelClock(), dueInColumn: Bool = false, todayLane: Bool = false) -> WhyLine? {
    var facts: [String] = []
    if let due = dueFact(input, now: now, clock: clock, dueInColumn: dueInColumn) { facts.append(due) }
    if input.status == "in_progress" {
        facts.append(untouchedPhrase(days: input.untouchedDays, since: input.lastTouched, now: now).map { "In progress, \($0)" } ?? "In progress")
    }
    if input.dependentsOpen > 0 {
        facts.append(input.dependentsOpen == 1 ? "1 task waiting on it" : "\(input.dependentsOpen) tasks waiting on it")
    }
    if let weight = input.weight, weight > 0 { facts.append("Worth \(Int(weight.rounded()))% of the grade") }

    // In Today the reason always shows, right after the fact that matters most, and the line may wrap once for it.
    let lead = Array(facts.prefix(1))
    if todayLane, let reason = todayReason(input.taskDescription, title: input.title, room: todayReasonCharacters - (lead.first.map { $0.count + 2 } ?? 0)) {
        var origin: String?
        var originURL: URL?
        if let sender = input.originSender {
            origin = sender
            originURL = input.originURL
        } else if let project = input.projectName, !project.isEmpty, !isCatchAllProject(project) {
            origin = project
        }
        // A link is the way to the source, so it stays. A plain name only stays if the line has room for it in its two lines.
        if originURL == nil, let name = origin, whyLines(lead + [reason, name]) > 2 { origin = nil }
        return WhyLine(facts: lead + [reason], origin: origin, originURL: originURL)
    }
    facts = Array(facts.prefix(2))

    var origin: String?
    var originURL: URL?
    if let sender = input.originSender {
        origin = sender
        originURL = input.originURL
    } else if let project = input.projectName, !project.isEmpty, !isCatchAllProject(project) {
        origin = project
    } else if input.context == TodoDatabase.tasksWriterName {
        origin = "You added this"
    } else if input.context == TodoDatabase.agentWriterName {
        origin = "Added by Claude"
    }

    // A label says less than anything else here, so it's only kept when there's nothing better to say.
    let label: String? = switch input.priority {
    case "high": "High priority"
    case "critical": "Critical priority"
    default: nil
    }
    let sentence = shortFirstSentence(input.taskDescription, title: input.title)
    if facts.count < 2, let sentence {
        let tail = origin.map { [$0] } ?? []
        let before = whyLines(facts + (label.map { [$0] } ?? []) + tail)
        // A row with nothing else to say takes the sentence even if it wraps: two lines of reason beat none.
        if whyLines(facts + [sentence] + tail) <= before || (facts.isEmpty && origin == nil) { facts.append(sentence) }
    }
    // A label only when no sentence took the place. A row is never left with nothing while there's something to say.
    if facts.isEmpty, let label { facts.append(label) }

    if facts.isEmpty && origin == nil { return nil }
    return WhyLine(facts: facts, origin: origin, originURL: originURL)
}

extension WhyInput {
    public init(task: TodoTask, item: PlanItem? = nil) {
        self.init(dueDate: task.dueDate, dueTime: task.dueTime, minutesLate: item?.minutesLate, lastTouched: item?.lastTouched, untouchedDays: item?.untouchedDays,
                  status: task.status, dependentsOpen: item?.dependentsOpen ?? 0, weight: item?.weight,
                  priority: task.priority, originSender: task.originSender, originURL: task.originURL,
                  projectName: task.projectName, context: task.context, title: task.title, taskDescription: task.taskDescription)
    }

    init(item: PlanItem, task: TodoTask?) {
        self.init(dueDate: item.dueDate, dueTime: item.dueTime, minutesLate: item.minutesLate, lastTouched: item.lastTouched, untouchedDays: item.untouchedDays,
                  isDeadline: item.kind == "deadline", status: item.status, dependentsOpen: item.dependentsOpen, weight: item.weight,
                  priority: item.priority, projectName: item.project, context: task?.context, title: item.title, taskDescription: task?.taskDescription)
    }
}

/// The earliest stretch of the given free blocks that fits, on a five-minute mark like the engine's own. Nil when none does, or when the
/// first that does would run past `latest`. These are only blocks the engine has read: nothing here guesses at free time.
public func nextFreeSlot(minutes: Int, blocks: [PlanBlock], earliest: Date, latest: Date? = nil) -> PlanSlot? {
    guard minutes > 0 else { return nil }
    for block in blocks.sorted(by: { $0.start < $1.start }) {
        let from = max(block.start, earliest)
        let start = Date(timeIntervalSinceReferenceDate: (from.timeIntervalSinceReferenceDate / 300).rounded(.up) * 300)
        let end = start.addingTimeInterval(Double(minutes) * 60)
        guard end <= block.end else { continue }
        if let latest, end > latest { return nil }
        return PlanSlot(start: start, end: end)
    }
    return nil
}

/// Where a row in an open list ends, in the list's own coordinates.
public struct ListRowEdge: Equatable, Sendable {
    /// Where its last words end, which is what has to fit.
    public var wordsBottom: CGFloat
    /// Where the row itself ends, past its padding, so its hover wash is whole.
    public var frameBottom: CGFloat
    /// One of the rows the section's label counts. A note or a GitHub issue isn't.
    public var counted: Bool

    public init(wordsBottom: CGFloat, frameBottom: CGFloat, counted: Bool = true) {
        self.wordsBottom = wordsBottom
        self.frameBottom = frameBottom
        self.counted = counted
    }
}

/// How tall a list should be so it stops between rows. All of it if it fits. Otherwise as many whole rows as fit above its "+N more" band and the gap over
/// the notes, and never so that exactly one counted row is left out: that row is shown if there's room, and if there isn't, another goes with it, so the
/// foot never says "+1 more". The first row always stays. With nothing measured yet it's just the room there is.
public func wholeRowListHeight(edges: [ListRowEdge], contentHeight: CGFloat, available: CGFloat, band: CGFloat, gap: CGFloat) -> CGFloat {
    guard let last = edges.last, contentHeight > available, last.wordsBottom > available else { return available }
    let room = available - gap - band
    var kept = max(1, edges.prefix { $0.wordsBottom <= room }.count)
    while kept > 1, edges[kept...].filter(\.counted).count == 1 { kept -= 1 }
    return edges[kept - 1].wordsBottom + band
}

/// What an open list is holding back at this scroll position.
public struct ListFold: Equatable, Sendable {
    public var hiddenCounted = 0
    /// How far down the region words may show, so nothing is ever part-way through the edge.
    public var visibleBottom: CGFloat
    /// Nothing is held back.
    public var isClear = true
}

public func listFold(edges: [ListRowEdge], offset: CGFloat, regionHeight: CGFloat, band: CGFloat, atEnd: Bool) -> ListFold {
    let clear = ListFold(visibleBottom: regionHeight)
    guard !atEnd, edges.contains(where: { $0.wordsBottom - offset > regionHeight }) else { return clear }
    // Layout rounds to the pixel, so a row that was given exactly its height can read a fraction over.
    let limit = regionHeight - band + 1
    let hidden = edges.filter { $0.wordsBottom - offset > limit }
    let shown = edges.last { $0.wordsBottom - offset <= limit && $0.frameBottom - offset > 0 }
    // A row taller than the whole region has nothing to stop at, so it runs to the band.
    return ListFold(hiddenCounted: hidden.filter(\.counted).count, visibleBottom: shown.map { $0.frameBottom - offset } ?? limit, isClear: false)
}

/// The amber card's index for what's there now. Nil when there's nothing to show, which a card on its way out can see.
public func attentionDisplayIndex(requested: Int, count: Int) -> Int? {
    guard count > 0 else { return nil }
    return max(0, min(requested, count - 1))
}

/// Where Start in Claude sits on the lead row before it has ever been used.
public enum LeadStartPlacement: Equatable, Sendable {
    /// The word, at the end of the why-line.
    case whyWord
    /// The icon alone, at the end of the why-line.
    case whyIcon
    /// The icon over the end of the title's first line, when the why-line has no room or there is none.
    case firstLine
}

public func leadStartPlacement(whyWidth: CGFloat?, available: CGFloat, wordWidth: CGFloat, iconWidth: CGFloat, gap: CGFloat = 8) -> LeadStartPlacement {
    guard let whyWidth else { return .firstLine }
    if whyWidth + gap + wordWidth <= available { return .whyWord }
    if whyWidth + gap + iconWidth <= available { return .whyIcon }
    return .firstLine
}

// MARK: - Content

public struct NextUpLines: Equatable, Sendable {
    public var line1: String
    public var trailing: String?
    public var line2: String?
    public var alsoOn: String?

    public init(line1: String, trailing: String? = nil, line2: String? = nil, alsoOn: String? = nil) {
        self.line1 = line1
        self.trailing = trailing
        self.line2 = line2
        self.alsoOn = alsoOn
    }
}

public struct AttentionCard: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case missed(eventID: String), conflict
        /// A tagged block whose task is closed, still on the calendar and still to come today.
        case finishedBlock(eventID: String)
    }
    /// Where a tagged block can go: its calendar, and a free slot that fits it.
    public struct Move: Equatable, Sendable {
        public var calendarID: String
        public var eventID: String
        public var slot: PlanSlot

        public init(calendarID: String, eventID: String, slot: PlanSlot) {
            self.calendarID = calendarID
            self.eventID = eventID
            self.slot = slot
        }
    }

    public var id: String
    public var kind: Kind
    public var text: String
    public var move: Move?
    public var note: String?
    /// The calendar a finished block can be removed from. Nil while the calendar can't be vouched for, so nothing is offered on old facts.
    public var removal: Removal?

    /// The event "Remove block" deletes. Only ever a tagged block, and the engine reads it again before it writes.
    public struct Removal: Equatable, Sendable {
        public var calendarID: String
        public var eventID: String

        public init(calendarID: String, eventID: String) {
            self.calendarID = calendarID
            self.eventID = eventID
        }
    }

    public init(id: String, kind: Kind, text: String, move: Move? = nil, note: String? = nil, removal: Removal? = nil) {
        self.id = id
        self.kind = kind
        self.text = text
        self.move = move
        self.note = note
        self.removal = removal
    }

    /// True when "Find a new time" may be offered. The view still hides it when the engine has no verb.
    public var canReschedule: Bool { move != nil }
}

/// An agent's request waiting for the owner. The summary is plain untrusted text.
public struct ConfirmationCard: Identifiable, Equatable, Sendable {
    public var id: String
    public var summary: String

    public init(id: String, summary: String) {
        self.id = id
        self.summary = summary
    }
}

public struct TodayRowContent: Identifiable, Equatable, Sendable {
    public var task: TodoTask
    public var why: WhyLine?
    public var looksDone: String?
    /// A free slot this task's own estimate fits. Nil with no estimate, so no size is ever invented.
    public var blockSlot: PlanSlot?
    /// "Due Sat 7 Nov", the one line under the title. Nil with no date.
    public var dueLine: String?
    /// A deadline is never late here, only "To confirm". Today rows come from tasks, so this stays false unless a row really is one.
    public var isDeadline = false
    /// The short date at the row's end, from the task's own date, time and rule.
    public var chip: DateChip?
    /// The project to show a dot for. Nil for none, and for a catch-all.
    public var project: String?
    public var id: Int64 { task.id }
}

public struct PickContent: Identifiable, Equatable, Sendable {
    public var kind: String
    public var itemID: Int64
    public var title: String
    public var why: WhyLine?
    public var blockSlot: PlanSlot?
    public var chip: DateChip?
    public var project: String?
    public var id: String { "\(kind):\(itemID)" }
    public var isDeadline: Bool { kind == "deadline" }
    public var startTarget: StartTarget? { StartTarget(key: id) }
}

public struct DueRow: Identifiable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var days: Int
    public var dueTime: String?
    public var minutesLate: Int?
    public var why: WhyLine?
    public var chip: DateChip?
    public var project: String?
    public var isDeadline: Bool { id.hasPrefix("deadline:") }
    /// Only ever a task. A deadline inside the grace period may well have gone in, so it never gets the red word.
    public var isOverdue: Bool { !isDeadline && (days < 0 || (minutesLate ?? 0) > 0) }
    /// A date that has gone by on a deadline: stated in plain ink, and not as lateness.
    public var isPastDeadline: Bool { isDeadline && days < 0 }
    public var startTarget: StartTarget? { StartTarget(key: id) }
    /// Beside the word "Due": "Today", "in 3 days", "2 days ago", "2 days late".
    public var dueSummary: String { countdown }
    /// Fixed column in the open list: "Today", "Tomorrow", "in 3 days", "2 days late", "40m late", and "2 days ago" for a deadline.
    public var countdown: String {
        if isPastDeadline { return agoPhrase(days: days) }
        if days == 0, let late = minutesLate, late > 0 {
            return lateWords(minutes: late)
        }
        switch days {
        case ..<(-1): return "\(-days) days late"
        case -1: return "1 day late"
        case 0: return "Today"
        case 1: return "Tomorrow"
        default: return "in \(days) days"
        }
    }
}

/// A deadline past the grace period that nobody ever closed. Only the owner knows what happened, so it asks, and asks quietly.
public struct ConfirmRow: Identifiable, Equatable, Sendable {
    public var deadlineID: Int64
    public var title: String
    /// "Due 7 Aug. Did you hand it in?". It asks, and doesn't say it was missed.
    public var detail: String
    /// The date alone, "7 Aug", for the row's date column. The sentence above stays as the tooltip and what VoiceOver reads.
    public var day: String
    public var id: String { "deadline:\(deadlineID)" }
    public var startTarget: StartTarget? { StartTarget(key: id) }

    public init(deadlineID: Int64, title: String, detail: String, day: String = "") {
        self.deadlineID = deadlineID
        self.title = title
        self.detail = detail
        self.day = day
    }
}

public enum TodayEmptyState: Equatable, Sendable {
    /// Rows are showing.
    case none
    /// "Nothing set for today.", with picks below or nothing more.
    case nothingSet
    /// "Nothing set for today." plus "Choose from Later (15)".
    case chooseFromLater(Int)
    /// "All 3 done."
    case allDone(Int)
    /// A database that has never had a task: a short welcome with how to start. Gone with the first task.
    case welcome
}

/// Up to this many rows, a Due label is short enough to read as the whole story.
let dueHintMaxRows = 2

public struct PanelContent: Equatable, Sendable {
    public var nextUp: NextUpLines?
    public var confirmations: [ConfirmationCard] = []
    public var attention: [AttentionCard] = []
    public var today: [TodayRowContent] = []
    public var doneToday = 0
    public var todayEmpty: TodayEmptyState = .nothingSet
    public var picks: [PickContent] = []
    /// How many suggested picks to show: Today topped up to the pick target, and none once it has that many.
    public var picksWanted = pickTarget
    public var dueSoon: [DueRow] = []
    /// Conflicts that are true but can wait: they sit with the Due list rather than in the amber card.
    public var dueNotes: [String] = []
    /// Moodle's own sentence when it has stopped being read. First in the Due list, because it changes what the rest of that list means.
    public var moodleNote: String?
    public var toConfirm: [ConfirmRow] = []
    public var suggestions: [Suggestion] = []
    public var suggestionsMore = 0
    /// Every row waiting is a question from his list review, so nothing here has come from a chat or an email.
    public var suggestionsAreAllQuestions = false
    /// The open tasks each question is about, by suggestion id. A question whose tasks have all closed has none.
    public var questionTasks: [Int64: [String]] = [:]
    public var waiting: [TodoTask] = []
    public var later: [TodoTask] = []
    /// Reasons for Later rows, worked out here so they can use the plan's facts too.
    public var laterWhy: [Int64: WhyLine] = [:]
    public var currentEventTitle: String?
    public var currentEventUntil: String?
    public var soonEventTitle: String?
    public var soonEventIn: String?
    public var suggestedItem: String?
    public var needsLook = 0
    /// How many of those are only a block of his that ended with its task open.
    public var endedBlocks = 0
    public var deadlineStatus: String?
    public var planStatus: String?
    /// Quiet footer lines when chat, email or Moodle intake has stopped, or hasn't started.
    public var intakeStatus: [String] = []
    /// What clicking the intake note copies, when its remedy is a command.
    public var intakeFixCommand: String?
    /// True once a real intake run has gone stale. Never true before install, when there's nothing to have stopped.
    public var intakeStale = false
    /// Open issues as the plan lists them. With no plan, none: there's no other source to check them against.
    public var repoIssues: [RepoIssue] = []
    public var githubStatus: String?
    /// Open subtask to its open parent, for every subtask on show anywhere (docs/TODO-PANEL.md, Subtasks).
    public var subtaskParent: [Int64: Int64] = [:]
    /// A subtask in Today by its date with its parent elsewhere: the parent's title, dimmed on a line above it.
    public var subtaskContext: [Int64: String] = [:]
    /// Each parent's "1/3".
    public var subtaskCounts: [Int64: SubtaskCount] = [:]

    public init() {}

    /// Top-level tasks only: the header's "N of M done" and the pill's ring count tasks, not their subtasks.
    public var openTodayCount: Int { today.filter { subtaskParent[$0.id] == nil }.count }
    public var todayTotal: Int { openTodayCount + doneToday }
    public var newSuggestionCount: Int { suggestions.count + suggestionsMore }

    /// Beside the word "Due" while Moodle is down and the row has little else to say, so a short list can't read as nothing being due.
    public var dueHint: String? { moodleNote != nil && dueSoon.count <= dueHintMaxRows ? "Moodle isn\u{2019}t loading" : nil }

    /// Everything that decides how tall the panel's rows are. When this changes, something under the pointer can move.
    public var layoutSignature: [String] {
        var signature = today.map { "t\($0.id)\($0.dueLine == nil ? "" : "d")" } + picks.map { "p\($0.id)" }
        signature += confirmations.map(\.id) + attention.map(\.id) + dueSoon.map(\.id) + dueNotes + toConfirm.map(\.id)
        signature += suggestions.map { "s\($0.id)" } + waiting.map { "w\($0.id)" } + later.map { "l\($0.id)" }
        if nextUp?.line2 != nil { signature.append("next:line2") }
        if nextUp?.alsoOn != nil { signature.append("next:alsoOn") }
        if moodleNote != nil { signature.append("moodle") }
        if planStatus != nil { signature.append("planStatus") }
        if deadlineStatus != nil { signature.append("deadlineStatus") }
        signature += intakeStatus
        signature += repoIssues.map { "i\($0.id)" }
        // A row going under a parent, or coming out, moves it even when the order stays the same.
        signature += subtaskParent.map { "n\($0.key)>\($0.value)" }.sorted()
        return signature
    }
}

// MARK: - Merge

public func merge(_ snapshot: PanelSnapshot, _ readout: PlanReadout, now: Date, clock: PanelClock = PanelClock(), calendarBlip: Bool = false) -> PanelContent {
    mergedContent(snapshot, readout, now: now, clock: clock, calendarBlip: calendarBlip).forDisplay
}

/// The one step for a stopped helper. Opening the app asks launchd to start it, so this is true whenever it's installed.
let restartHelperStep = "Open Woozy Todo from Applications to restart it."

private func mergedContent(_ raw: PanelSnapshot, _ readout: PlanReadout, now: Date, clock: PanelClock, calendarBlip: Bool) -> PanelContent {
    var content = PanelContent()
    // Subtasks go where their parent is shown, before anything is ordered or counted.
    let arranged = arrangeSubtasks(today: raw.today, waiting: raw.waiting, later: raw.later, now: now)
    var snapshot = raw
    snapshot.today = arranged.today
    snapshot.waiting = arranged.waiting
    snapshot.later = arranged.later
    let shownInToday = Set(arranged.today.map(\.id))
    snapshot.dueSoon = raw.dueSoon.filter { !shownInToday.contains($0.id) }
    content.subtaskParent = arranged.parentOf
    content.subtaskContext = arranged.context
    content.subtaskCounts = subtaskCounts(parentOf: arranged.parentOf, doneToday: raw.subtasksDoneToday)
    let topLevelToday = arranged.today.filter { arranged.parentOf[$0.id] == nil }.count
    content.doneToday = snapshot.doneToday
    content.waiting = nestedOrder(snapshot.waiting, parentOf: arranged.parentOf)
    content.suggestions = snapshot.suggestions
    content.suggestionsMore = snapshot.suggestionsMore
    content.suggestionsAreAllQuestions = !snapshot.suggestions.isEmpty && !snapshot.hiddenSuggestionIsReal && snapshot.suggestions.allSatisfy(\.isQuestion)
    content.picksWanted = max(0, pickTarget - topLevelToday)

    let plan: Plan?
    var aged = false
    var dead = false
    switch readout {
    case .live(let live):
        plan = live
    case .aged(let old, let generated):
        plan = old
        aged = true
        let ahead = generated.timeIntervalSince(now) > PlanFreshness.aheadAllowance
        dead = now.timeIntervalSince(generated) > PlanFreshness.deadAfter || !clock.isSameDay(generated, now)
        // A dead plan says so in the header, where the times would have been. An old one's header already says "Last known" and when it was
        // checked, so a footer note would only state the same fault twice. Only a wrong clock is a different fact.
        if !dead, ahead {
            content.planStatus = "The plan’s clock is ahead of this Mac, so times may be wrong. Check the date and time."
        }
    case .absent(let reason):
        plan = nil
        switch reason {
        case .noFile: content.planStatus = "Woozy Todo’s background helper isn’t running, so no times are shown. \(restartHelperStep)"
        case .unreadable: content.planStatus = "Couldn’t read the schedule, so no times are shown. \(restartHelperStep)"
        case .unreadableRecent: content.planStatus = "Couldn’t read the schedule, so no times are shown. Trying again."
        case .newerSchema: content.planStatus = "Woozy Todo’s background helper is newer than this panel, so no times are shown. Quit and reopen Woozy Todo."
        case .noEngine: break
        case .otherDatabase: content.planStatus = "The plan belongs to another database, so it’s hidden. Restart Woozy Todo’s background helper on this one."
        }
    }

    let items = plan.map(planItemIndex) ?? [:]
    let looksDone = Dictionary((plan?.looksDone ?? []).map { ($0.taskID, $0.evidence) }, uniquingKeysWith: { first, _ in first })
    let tasks = Dictionary((snapshot.today + snapshot.waiting + snapshot.later + snapshot.dueSoon).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    let blocks = plan.map { freeBlocks($0, aged: aged) } ?? []
    let earliest = now.addingTimeInterval(5 * 60)

    /// Only with the task's own estimate, only in time the engine has read, and never a second block for a task that has one coming.
    func blockSlot(taskID: Int64, estimate: Int?, dueDate: String?, dueTime: String?) -> PlanSlot? {
        guard let plan, let estimate, estimate > 0 else { return nil }
        let booked = (plan.eventsToday + plan.eventsWeek).contains { $0.tagged && $0.taskID == taskID && $0.end > now }
        if booked { return nil }
        return nextFreeSlot(minutes: estimate, blocks: blocks, earliest: earliest, latest: dueLimit(dueDate, dueTime, now: now))
    }

    // One order, the engine's, wherever the plan knows it. A row it hasn't seen yet goes after those it has.
    // Within that, dates decide: what's due leads Today, and dated rows lead Later, soonest first.
    content.later = nestedOrder(laterLaneOrder(laneOrder(snapshot.later, lane: plan?.lanes?.later), now: now), parentOf: arranged.parentOf)
    content.today = nestedOrder(todayLaneOrder(laneOrder(snapshot.today, lane: plan?.lanes?.today), now: now), parentOf: arranged.parentOf).map { task in
        TodayRowContent(task: task, why: whyLine(WhyInput(task: task, item: items["task:\(task.id)"]), now: now, clock: clock, todayLane: true),
                        looksDone: looksDone[task.id].map(looksDoneSentence),
                        blockSlot: blockSlot(taskID: task.id, estimate: task.estimatedMinutes, dueDate: task.dueDate, dueTime: task.dueTime),
                        dueLine: dueAndRepeatLabel(date: task.dueDate, time: task.dueTime, recurring: task.recurring, now: now, clock: clock),
                        chip: task.dateChip(now: now, clock: clock), project: task.shownProject)
    }
    for task in content.later {
        var why = whyLine(WhyInput(task: task, item: items["task:\(task.id)"]), now: now, clock: clock)
        // The first fact of a dated row is its date: here, in plain words rather than a count of days.
        if let label = dueAndRepeatLabel(date: task.dueDate, time: task.dueTime, recurring: task.recurring, now: now, clock: clock), why?.facts.isEmpty == false { why?.facts[0] = label }
        content.laterWhy[task.id] = why
    }

    if let plan {
        let open = snapshot.openTaskIDs
        let inToday = Set(snapshot.today.map(\.id))
        content.picks = plan.todayPicks
            .filter { $0.kind == "deadline" || (open.contains($0.id) && !inToday.contains($0.id) && !snapshot.keptOutOfToday.contains($0.id)) }
            .prefix(content.picksWanted)
            .map { item in
                let task = item.kind == "task" ? tasks[item.id] : nil
                let slot = item.kind == "task" ? blockSlot(taskID: item.id, estimate: item.estimatedMinutes ?? task?.estimatedMinutes, dueDate: item.dueDate, dueTime: item.dueTime) : nil
                return PickContent(kind: item.kind, itemID: item.id, title: item.title, why: whyLine(WhyInput(item: item, task: task), now: now, clock: clock), blockSlot: slot,
                                   chip: dateChip(date: item.dueDate, time: item.dueTime, recurring: task?.recurring, isDeadline: item.kind == "deadline", now: now, clock: clock),
                                   project: shownProjectName(item.project ?? task?.projectName))
            }
        content.attention = attentionCards(plan, open: open, aged: aged, items: items, blocks: blocks, earliest: earliest, now: now, clock: clock)
        content.dueNotes = dueNotes(plan, open: open, aged: aged, items: items, now: now)
        content.toConfirm = confirmRows(plan, now: now, clock: clock)
        content.confirmations = plan.pendingConfirmations
            .filter { ($0.expiresAt ?? .distantFuture) > now }
            .map { ConfirmationCard(id: $0.id, summary: $0.summary) }
        content.needsLook = content.attention.count + content.confirmations.count
        content.endedBlocks = content.attention.filter { if case .missed = $0.kind { true } else { false } }.count
        if plan.sources["deadlines"]?.stale == true, let at = plan.sources["deadlines"]?.verifiedAt {
            content.deadlineStatus = "Deadlines last checked \(agePhrase(from: at, to: now))"
        }
        content.repoIssues = plan.repoIssues
        if let github = plan.sources["github"], !plan.isNotConnected("github"), github.stale || github.verifiedAt == nil {
            content.githubStatus = githubStatusLine(lastChecked: github.verifiedAt, now: now)
        }
        if let intake = plan.intake, intake.notConnected || plan.isNotConnected("intake") {
            // Optional and never installed: nothing has stopped, so nothing is said.
            content.moodleNote = intake.moodleMessage.map { $0.hasSuffix(".") ? $0 : $0 + "." }
        } else if let intake = plan.intake {
            content.intakeStatus = intakeStatusLines(intake, now: now)
            content.intakeFixCommand = intakeFixCommand(intake)
            content.intakeStale = intake.hasGoneStale(now: now)
            // A fact about dates, so it sits with them. The footer is for what has stopped.
            content.moodleNote = intake.moodleMessage.map { $0.hasSuffix(".") ? $0 : $0 + "." }
        } else {
            // An engine from before this report says nothing about intake, which must not pass for a quiet inbox.
            content.intakeStatus = ["Chat and email status unknown: background helper is out of date."]
        }
    }

    for question in snapshot.suggestions where question.isQuestion {
        let titles = question.aboutTaskIDs.compactMap { tasks[$0]?.title }
        if !titles.isEmpty { content.questionTasks[question.id] = titles }
    }

    content.dueSoon = dueRows(snapshot, plan: plan, items: items, now: now, clock: clock)
    content.nextUp = composeNextUp(plan: plan, aged: aged, dead: dead, generated: { if case .aged(_, let at) = readout { at } else { nil } }(), open: snapshot.openTaskIDs, now: now, clock: clock)

    if snapshot.openTodayCount == 0 {
        if snapshot.isBrandNew {
            content.todayEmpty = .welcome
        } else if snapshot.doneToday > 0 {
            content.todayEmpty = .allDone(snapshot.doneToday)
        } else if content.picks.isEmpty && !snapshot.later.isEmpty {
            content.todayEmpty = .chooseFromLater(snapshot.later.count)
        } else {
            content.todayEmpty = .nothingSet
        }
    } else {
        content.todayEmpty = .none
    }

    if let plan, !aged, !plan.calendarIsStale || calendarBlip, plan.calendarKnown, let nextUp = plan.nextUp {
        // Only fresh calendar times ever reach the pill, and a read that failed seconds after a good one hasn't made them old.
        let current = [nextUp.currentEvent, nextUp.nextEvent].compactMap { $0 }.first { $0.start <= now && now < $0.end }
        if let current {
            content.currentEventTitle = current.title
            content.currentEventUntil = current.timeUnconfirmed ? nil : clock.until(current, now: now)
        } else if let next = nextUp.nextEvent, next.start > now {
            let minutes = Int(ceil(next.start.timeIntervalSince(now) / 60))
            if minutes <= 15 {
                content.soonEventTitle = next.title
                content.soonEventIn = "in \(minutes) min"
            }
        }
    }
    if case .live(let live) = readout, let item = live.nextUp?.item,
       item.kind == "task" ? snapshot.openTaskIDs.contains(item.id) : true {
        content.suggestedItem = item.title
    }
    return content
}

private func laneOrder(_ tasks: [TodoTask], lane: [PlanItem]?) -> [TodoTask] {
    guard let lane, !lane.isEmpty else { return tasks }
    var rank: [Int64: Int] = [:]
    for (index, item) in lane.enumerated() where item.kind == "task" { rank[item.id] = index }
    return tasks.enumerated()
        .sorted { (rank[$0.element.id] ?? Int.max, $0.offset) < (rank[$1.element.id] ?? Int.max, $1.offset) }
        .map(\.element)
}

/// Says when intake has stopped, in the triage job's own fixed wording, with the one step that would fix it.
public func intakeStatusLines(_ intake: PlanIntake, now: Date) -> [String] {
    var lines: [String] = []
    if !intake.hasEverRun, intake.message == nil || intake.message == PlanIntake.neverRanMessage {
        lines.append("Chat and email suggestions aren’t running yet.")
    } else if let message = intake.message {
        lines.append(message + "." + (intake.fix.map { " \(fixSentence($0))" } ?? ""))
    } else if intake.hasGoneStale(now: now) {
        lines.append(intake.lastOK.map { "Chat and email suggestions last ran \(agePhrase(from: $0, to: now))." } ?? "Chat and email suggestions have stopped.")
    }
    return lines
}

/// A step only the owner can do, as one plain remedy: "Run claude auth login in Terminal."
private func fixSentence(_ fix: String) -> String {
    let trimmed = fix.hasSuffix(".") ? String(fix.dropLast()) : fix
    return trimmed.hasPrefix(fixCommandPrefix) ? "\(trimmed) in Terminal." : "\(trimmed)."
}

private let fixCommandPrefix = "Run "

/// The command inside a fix, which a click on the note copies. Nil for a fix that isn't a command.
public func intakeFixCommand(_ intake: PlanIntake) -> String? {
    guard intake.message != nil, let fix = intake.fix, fix.hasPrefix(fixCommandPrefix) else { return nil }
    let command = String(fix.dropFirst(fixCommandPrefix.count)).trimmingCharacters(in: CharacterSet(charactersIn: ". "))
    return command.isEmpty ? nil : command
}

private func planItemIndex(_ plan: Plan) -> [String: PlanItem] {
    var index: [String: PlanItem] = [:]
    let lanes = plan.lanes.map { $0.today + $0.waiting + $0.later } ?? []
    for item in lanes + plan.overdue + plan.dueSoon + plan.todayPicks + [plan.nextUp?.item].compactMap({ $0 }) {
        index[item.key] = item
    }
    return index
}

private func looksDoneSentence(_ evidence: String) -> String {
    let sentence = evidence.isEmpty ? "the evidence says so." : evidence
    // "All 3 of its subtasks are done." reads as "Looks done: all 3 of its subtasks are done."
    return "Looks done: " + sentence.prefix(1).lowercased() + sentence.dropFirst()
}

/// Blocks the engine vouches for right now. A stale or old calendar offers none, so nothing is ever placed in time that may be gone.
private func freeBlocks(_ plan: Plan, aged: Bool) -> [PlanBlock] {
    guard !aged, plan.calendarKnown, !plan.calendarIsStale else { return [] }
    var blocks = plan.freeToday?.known == true ? (plan.freeToday?.blocks ?? []) : []
    if plan.freeWeek?.known == true { blocks += (plan.freeWeek?.days ?? []).flatMap(\.blocks) }
    return blocks
}

/// A slot may not run past the due moment. Once that has gone there's no limit left to respect.
private func dueLimit(_ date: String?, _ time: String?, now: Date) -> Date? {
    guard let date, let days = dueDays(date, now: now), days >= 0 else { return nil }
    if let moment = dueMoment(date, time: time) { return moment > now ? moment : nil }
    let calendar = Formatters.gregorian(TodoDatabase.timeZone)
    return dayStart(date, timeZone: TodoDatabase.timeZone).flatMap { calendar.date(byAdding: .day, value: 1, to: $0) }
}

/// Kinds that can never need action in the next hours. Past-grace deadlines have their own row, and long-overdue tasks already say how late they are.
/// `today_over_cap` is from a helper that still had a Today limit: there is none now, so a state file that carries it never shows it.
private let neverUrgentConflicts: Set<String> = ["stale_deadline", "long_overdue", "today_over_cap"]

/// The amber card is only for what needs him in the next hours: a clash still to come today, or a blocked or overfull task due by tomorrow.
private func conflictIsUrgent(_ conflict: PlanConflict, plan: Plan, items: [String: PlanItem], now: Date) -> Bool {
    switch conflict.kind {
    case _ where neverUrgentConflicts.contains(conflict.kind):
        return false
    case "double_booked":
        let today = Set(plan.eventsToday.filter { $0.end > now }.map(\.id))
        return conflict.refs.contains { $0.hasPrefix("event:") && today.contains(String($0.dropFirst(6))) }
    case "not_enough_time", "blocked_due_soon":
        return conflict.refs.contains { ref in dueDays(items[ref]?.dueDate, now: now).map { $0 <= 1 } ?? false }
    case "bad_date":
        return false
    default:
        return true
    }
}

private func conflictApplies(_ conflict: PlanConflict, open: Set<Int64>) -> Bool {
    let tasks = conflict.taskIDs
    return tasks.isEmpty || tasks.contains(where: open.contains)
}

private func attentionCards(_ plan: Plan, open: Set<Int64>, aged: Bool, items: [String: PlanItem], blocks: [PlanBlock], earliest: Date,
                            now: Date, clock: PanelClock) -> [AttentionCard] {
    var cards: [AttentionCard] = []
    let calendarOld = aged || plan.calendarIsStale
    for missed in plan.missedBlocks where open.contains(missed.taskID) {
        // It ended with the task open. He may have worked through it, so this only states what's known.
        let ended = missed.end.map { " at \(clock.moment($0, now: now))" } ?? ""
        var note: String?
        var move: AttentionCard.Move?
        if missed.hasLaterBlock {
            note = "Already has a later block"
        } else if calendarOld || missed.stale {
            // Only when it's why the action has gone. The header says the calendar is old, and this card has no other reason to.
            note = missed.calendarID == nil ? nil : "Calendar is out of date, so this can’t move yet"
        } else if let calendar = missed.calendarID {
            let span: Int? = if let minutes = missed.minutes { minutes } else if let start = missed.start, let end = missed.end { Int(end.timeIntervalSince(start) / 60) } else { nil }
            if let span, let slot = nextFreeSlot(minutes: span, blocks: blocks, earliest: earliest, latest: dueLimit(missed.dueDate, missed.dueTime, now: now)) {
                move = AttentionCard.Move(calendarID: calendar, eventID: missed.eventID, slot: slot)
            } else {
                note = "No free time fits in the next week"
            }
        }
        cards.append(AttentionCard(id: "missed:\(missed.eventID)", kind: .missed(eventID: missed.eventID),
                                   text: "Your block for \u{201C}\(cardTitle(missed.taskTitle))\u{201D} ended\(ended). Task is still open.",
                                   move: move, note: note))
    }
    for (index, conflict) in plan.conflicts.enumerated() where conflictIsUrgent(conflict, plan: plan, items: items, now: now) {
        if !conflictApplies(conflict, open: open) { continue }
        let prefix = (aged || conflict.stale) ? "Last known: " : ""
        if conflict.kind == "finished_block", let eventID = conflict.eventIDs.first {
            let event = (plan.eventsToday + plan.eventsWeek).first { $0.id == eventID && $0.tagged }
            let current = !calendarOld && !conflict.stale
            let removal = current ? event?.calendarID.map { AttentionCard.Removal(calendarID: $0, eventID: eventID) } : nil
            cards.append(AttentionCard(id: "finished:\(eventID)", kind: .finishedBlock(eventID: eventID), text: prefix + conflict.text,
                                       note: event != nil && !current ? "Calendar is out of date, so this can’t be removed yet" : nil, removal: removal))
            continue
        }
        cards.append(AttentionCard(id: "conflict:\(conflict.kind):\(index)", kind: .conflict, text: prefix + conflict.text))
    }
    return cards
}

/// The amber card names a task, and the row itself has the rest. About 40 characters, cut between words.
func cardTitle(_ title: String) -> String {
    fitWords(title, width: 40) { CGFloat($0.count) }
}

/// True, and able to wait: said once, quietly, in the Due list.
private func dueNotes(_ plan: Plan, open: Set<Int64>, aged: Bool, items: [String: PlanItem], now: Date) -> [String] {
    plan.conflicts.compactMap { conflict in
        guard !neverUrgentConflicts.contains(conflict.kind), !conflictIsUrgent(conflict, plan: plan, items: items, now: now),
              conflictApplies(conflict, open: open) else { return nil }
        return ((aged || conflict.stale) ? "Last known: " : "") + conflict.text
    }
}

private func confirmRows(_ plan: Plan, now: Date, clock: PanelClock) -> [ConfirmRow] {
    func row(id: Int64, title: String, due iso: String?) -> ConfirmRow? {
        guard let day = iso.flatMap({ dayStart($0, timeZone: clock.timeZone) }) else { return nil }
        return ConfirmRow(deadlineID: id, title: title, detail: "Due \(clock.dayMonth(day)). Did you hand it in?", day: clock.dayMonth(day))
    }
    var rows = plan.toConfirm.compactMap { row(id: $0.deadlineID, title: $0.title, due: $0.dueDate) }
    // A state file from before the engine had to_confirm still lists these under overdue.
    for item in plan.overdue where item.kind == "deadline" && !rows.contains(where: { $0.deadlineID == item.id }) {
        guard let days = dueDays(item.dueDate, now: now), days < -plan.overdueGraceDays, let older = row(id: item.id, title: item.title, due: item.dueDate) else { continue }
        rows.append(older)
    }
    return rows
}

private func dueRows(_ snapshot: PanelSnapshot, plan: Plan?, items: [String: PlanItem], now: Date, clock: PanelClock) -> [DueRow] {
    let grace = plan?.overdueGraceDays ?? Plan.defaultOverdueGraceDays
    // A task in Later says its date on its own row, first in that list, so it isn't listed and counted twice.
    let inLater = Set(snapshot.later.map(\.id))
    var rows: [DueRow] = snapshot.dueSoon.filter { !inLater.contains($0.id) }.compactMap { task in
        // Past the grace period a date has stopped meaning anything. The row's own list still says how late it is.
        guard let days = dueDays(task.dueDate, now: now), days >= -grace else { return nil }
        let item = items["task:\(task.id)"]
        return DueRow(id: "task:\(task.id)", title: task.title, days: days, dueTime: task.dueTime,
                      minutesLate: minutesLate(dueDate: task.dueDate, dueTime: task.dueTime, now: now),
                      why: whyLine(WhyInput(task: task, item: item), now: now, clock: clock, dueInColumn: true),
                      chip: task.dateChip(now: now, clock: clock), project: task.shownProject)
    }
    if let plan {
        // Task rows always come from the database. The plan only adds deadlines, which have no task row.
        for item in plan.overdue + plan.dueSoon where item.kind == "deadline" {
            guard let days = dueDays(item.dueDate, now: now), days <= dueWindowDays, days >= -grace else { continue }
            if rows.contains(where: { $0.id == item.key }) { continue }
            rows.append(DueRow(id: item.key, title: item.title, days: days, why: whyLine(WhyInput(item: item, task: nil), now: now, clock: clock, dueInColumn: true),
                               chip: dateChip(date: item.dueDate, time: item.dueTime, isDeadline: true, now: now, clock: clock), project: shownProjectName(item.project)))
        }
    }
    return rows.sorted { $0.days != $1.days ? $0.days < $1.days : $0.id < $1.id }
}

func composeNextUp(plan: Plan?, aged: Bool, dead: Bool, generated: Date? = nil, open: Set<Int64>? = nil, now: Date, clock: PanelClock) -> NextUpLines {
    let dateLine = NextUpLines(line1: clock.longDay(now))
    guard let plan else { return dateLine }
    if dead {
        // A plan this old says nothing about now, and the header is where he'd look for the time.
        var line = dateLine
        if let generated {
            line.line2 = generated > now ? "The plan’s clock is ahead of this Mac, so no times are shown"
                : "Times are \(agePhrase(from: generated, to: now).replacingOccurrences(of: " ago", with: "")) old, so none are shown"
        }
        return line
    }
    guard plan.calendarKnown else {
        // Never connected: the date and nothing more. No times, and no claim that any are missing.
        if plan.calendarNotConnected { return dateLine }
        let missing = plan.unverifiedCalendars.isEmpty ? "Times can’t be shown until it’s checked" : "Not loaded yet: \(plan.unverifiedCalendars.joined(separator: ", "))"
        return NextUpLines(line1: "Calendar unknown", line2: missing)
    }
    let events = [plan.nextUp?.currentEvent, plan.nextUp?.nextEvent].compactMap { $0 }
    let current = events.first { $0.start <= now && now < $0.end }
    let next = events.first { $0.start > now }

    if aged || plan.calendarIsStale {
        // A file can't vouch for anything after it was written.
        let checked = [plan.sources["calendar"]?.verifiedAt, plan.generatedAt].compactMap { $0 }.min()
        let line2 = checked.map { "Calendar last checked \(agePhrase(from: $0, to: now))" }
        if let current {
            return NextUpLines(line1: "Last known: \(current.title)\(untilPhrase(current, now: now, clock: clock))", line2: line2)
        }
        if let next {
            return NextUpLines(line1: "Last known: next is \(next.title), \(clock.start(of: next, now: now).unbroken)", line2: line2)
        }
        return NextUpLines(line1: "Last known: no busy events ahead", line2: line2)
    }

    if let current {
        return NextUpLines(line1: "In \(current.title)\(untilPhrase(current, now: now, clock: clock))",
                           alsoOn: alsoOnLine(plan, open: open, now: now, clock: clock))
    }
    if plan.nextUp?.freeNow == true, let note = plan.nextUp?.freeNote {
        return NextUpLines(line1: note, alsoOn: alsoOnLine(plan, open: open, now: now, clock: clock))
    }
    if plan.nextUp?.freeNow == true, let freeUntil = plan.nextUp?.freeUntil, freeUntil > now {
        let minutes = Int(ceil(freeUntil.timeIntervalSince(now) / 60))
        var line2: String?
        if let next {
            let sameDay = clock.isSameDay(next.start, now)
            line2 = sameDay && !next.allDay && !next.timeUnconfirmed
                ? "Then \(next.title), \("\(clock.full(next.start)) to \(clock.full(next.end))".unbroken)"
                : "Then \(next.title), \(clock.start(of: next, now: now).unbroken)"
        }
        return NextUpLines(line1: "Free until \(clock.moment(freeUntil, now: now).unbroken)", trailing: spanPhrase(minutes: minutes), line2: line2,
                           alsoOn: alsoOnLine(plan, open: open, now: now, clock: clock))
    }
    if let next {
        return NextUpLines(line1: "Next: \(next.title), \(clock.start(of: next, now: now).unbroken)")
    }
    return NextUpLines(line1: "No busy events ahead")
}

/// " until 8:00 pm", or nothing when the end isn't settled.
private func untilPhrase(_ event: PlanEvent, now: Date, clock: PanelClock) -> String {
    event.timeUnconfirmed ? "" : " \(clock.until(event, now: now).unbroken)"
}

/// Free-marked rows don't take time from a block, but the engine's rules require saying they are there.
private func alsoOnLine(_ plan: Plan, open: Set<Int64>?, now: Date, clock: PanelClock) -> String? {
    let blocks = plan.freeToday?.blocks ?? []
    let block = blocks.first { $0.start <= now && now < $0.end } ?? blocks.first { $0.start > now }
    // A block for a finished task has its own card, so naming it here would say it twice.
    guard let block, let marked = block.overlapsFreeMarked.first(where: { !isFinishedBlock($0, plan: plan, open: open) }) else { return nil }
    // An all-day row has no time to name, only the day it runs to. Midnight here would be an invented fact.
    if marked.allDay {
        return "Also on: \(marked.title)" + (marked.end.map { ", \(clock.through(allDayEnd: $0).unbroken)" } ?? "")
    }
    let time = marked.start.map { start in
        ", " + (clock.isSameDay(start, now) ? clock.full(start) : clock.since(start, now: now)).unbroken
    } ?? ""
    return "Also on: \(marked.title)\(time) (doesn’t block time)"
}

/// True for a tagged block whose task is closed: by the engine's own reason, or by finding the event in the day's list.
private func isFinishedBlock(_ marked: PlanFreeMarked, plan: Plan, open: Set<Int64>?) -> Bool {
    if marked.whyNotBusy == PlanFreeMarked.finishedBlockReason { return true }
    guard let open else { return false }
    return plan.eventsToday.contains { event in
        guard event.tagged, let task = event.taskID, !open.contains(task), event.title == marked.title else { return false }
        return marked.start.map { $0 == event.start } ?? true
    }
}

// MARK: - Pill

public enum PillConfirmation: Equatable, Sendable {
    /// Names the task, so the pill's Undo can only ever reverse what it says.
    case done(taskID: Int64, title: String)
    case added(to: String)
    /// A plain sentence the row can't show, because the panel may have closed behind the app that opened.
    case note(String)
}

/// What a strip or the pill says happened. A title with its own colon gets a comma here, so nothing reads as stacked labels, and a
/// list-review question loses its "Decide:", which was only ever asking.
public func outcomeLine(_ word: String, _ title: String) -> String {
    let name = questionWords(title)
    return name.contains(":") ? "\(word), \(name)" : "\(word): \(name)"
}

/// What a question's strip says after Clear. It records no answer, so it says so.
public let clearedOutcome = "Cleared. Nothing changed."

/// The same, for a question about tasks that are open: clearing it closed none of them, and it says so.
public func clearedOutcome(openTasks: Int) -> String {
    switch openTasks {
    case 0: clearedOutcome
    case 1: "\(clearedOutcome) The task is still open."
    default: "\(clearedOutcome) The tasks are still open."
    }
}

/// A question this important says what it's asking on its closed row, so it can't sit unread behind a count.
public let decidingQuestionPriority = 80

/// The question to surface, if any: the highest priority, first in the list's own order on a tie.
public func decidingQuestion(_ suggestions: [Suggestion]) -> Suggestion? {
    suggestions.filter { $0.isQuestion && $0.priority >= decidingQuestionPriority }.max { $0.priority < $1.priority }
}

/// A list-review question's words, without the "Decide:" that was only ever asking.
public func questionWords(_ title: String) -> String {
    let prefix = "Decide: "
    return title.hasPrefix(prefix) ? String(title.dropFirst(prefix.count)) : title
}

/// A question's source line when it's tied to a task: "About: Book the DSGN2401 testing slot". One line, cut between words, with any others counted.
public func questionAboutLine(_ titles: [String], width: CGFloat, measure: (String) -> CGFloat) -> String? {
    guard let first = titles.first else { return nil }
    let lead = "About: "
    let tail = titles.count > 1 ? " and \(titles.count - 1) more" : ""
    return lead + fitWords(first, width: width - measure(lead) - measure(tail), measure: measure) + tail
}

/// Where a suggestion came from, as one line: "Claude chat, might be a task".
public func originPhrase(_ origin: String, isMaybe: Bool) -> String {
    isMaybe ? "\(origin), might be a task" : origin
}

/// A row's parts for VoiceOver, joined once: nothing already ending in a stop gets a second one.
public func spokenParts(_ parts: [String?]) -> String {
    parts.reduce(into: "") { spoken, part in
        guard let part else { return }
        let trimmed = part.trimmingCharacters(in: CharacterSet(charactersIn: ". ").union(.whitespacesAndNewlines))
        guard !trimmed.isEmpty else { return }
        if !spoken.isEmpty { spoken += spoken.hasSuffix("?") || spoken.hasSuffix("!") ? " " : ". " }
        spoken += trimmed
    }
}

/// Beside the word "Due" on the closed row. One row says when; more say how many first, so it stops reading as one thing.
public func dueLabelText(_ rows: [DueRow]) -> String? {
    guard let first = rows.first else { return nil }
    if rows.count == 1 { return first.dueSummary }
    let earliest = first.dueSummary.prefix(1).lowercased() + first.dueSummary.dropFirst()
    return "\(rows.count), earliest \(earliest)"
}

public enum PillTrailingTone: Equatable, Sendable { case secondary, amber, undo }

/// Which reading the pill is giving. The raw values are the keys in ~/.woozy-todo/pill-states.jsonl.
public enum PillKind: String, Equatable, Sendable, CaseIterable {
    case loading
    case cantRead = "cant_read"
    case doneUndo = "done_undo"
    case added, note, draft
    case doneElsewhere = "done_elsewhere"
    case inEvent = "in_event"
    case eventSoon = "event_soon"
    case alert, working
    case workingSince = "working_since"
    case overdue, ready
    case lateNight = "late_night"
    case approvals, suggested
    case allDone = "all_done"
    case nothing
}

public struct PillLine: Equatable, Sendable {
    public var title: String
    public var trailing: String?
    public var tone: PillTrailingTone
    /// Today's tasks done out of all of them, for the ring. Nil when the line isn't about the day.
    public var progress: PillProgress?
    /// Set while the pill's task is being worked on, live or not: the time it was started.
    public var workingSince: Date?
    public var kind: PillKind
    /// The task the line is about, when it's about one.
    public var taskID: Int64?
    /// The work is happening now, as far as the data can vouch: the dot breathes and the time is green.
    public var live: Bool
    /// Late at night the ring steps back a little.
    public var dimRing: Bool

    public init(title: String, trailing: String? = nil, tone: PillTrailingTone = .secondary, progress: PillProgress? = nil, workingSince: Date? = nil,
                kind: PillKind = .nothing, taskID: Int64? = nil, live: Bool = false, dimRing: Bool = false) {
        self.title = title
        self.trailing = trailing
        self.tone = tone
        self.progress = progress
        self.workingSince = workingSince
        self.kind = kind
        self.taskID = taskID
        self.live = live
        self.dimRing = dimRing
    }

    /// Either working state: a dot sits in the ring.
    public var isWorking: Bool { kind == .working || kind == .workingSince }
}

public struct PillProgress: Equatable, Sendable {
    public var done: Int
    public var total: Int
    public var fraction: Double { total > 0 ? min(1, Double(done) / Double(total)) : 0 }
    public init(done: Int, total: Int) {
        self.done = done
        self.total = total
    }
}

/// A task finished somewhere other than the panel, moments ago. The model holds it for `elsewhereHold`.
public struct RecentCompletion: Equatable, Sendable {
    public var id: Int64
    public var title: String
    public init(id: Int64, title: String) {
        self.id = id
        self.title = title
    }
}

/// A start older than this isn't shown as work at all: the row says in progress, but nobody can vouch he's on it now.
public let workingWindow: TimeInterval = 12 * 3600
/// A start older than this, or from before the Mac last woke, is said as "since 9:40 am" with a still dot, never a running timer.
public let liveWindow: TimeInterval = 3 * 3600
/// Local hours, Sydney time. The engine's default sleep time; the panel never sees its config.
public let lateNightStart = 22
public let lateNightEnd = 4
/// A completion is only news while it's this fresh, and it's said for this long.
public let elsewhereFreshness: TimeInterval = 120
public let elsewhereHold: TimeInterval = 4

/// "0m", "24m", "1h 05m". The first minute is "0m", not words, so the title keeps its room the moment work starts and the next tick
/// only moves a digit.
public func elapsedWords(since start: Date, now: Date) -> String {
    let minutes = max(0, Int(now.timeIntervalSince(start) / 60))
    if minutes < 60 { return "\(minutes)m" }
    return String(format: "%dh %02dm", minutes / 60, minutes % 60)
}

/// "since 9:40 am", in the clock's own style: the same clock time an event's "until 11:10 pm" uses, so the pill has one way to say a time.
public func sinceWords(_ start: Date, clock: PanelClock) -> String {
    "since \(clock.full(start))"
}

/// "40m late" under the hour, "2h late" after it. The pill and the open list's column say lateness the same way, in the timer's units.
public func lateWords(minutes late: Int) -> String {
    late < 60 ? "\(late)m late" : "\(late / 60)h late"
}

/// "40m late", "2h late", and "Overdue" for a date that has gone by. Nil when it isn't late.
public func overdueWords(dueDate: String?, dueTime: String?, now: Date, clock: PanelClock) -> String? {
    if let days = dueDays(dueDate, now: now), days < 0 { return "Overdue" }
    guard let late = minutesLate(dueDate: dueDate, dueTime: dueTime, now: now), late > 0 else { return nil }
    return lateWords(minutes: late)
}

/// 22:00 to 03:59, Sydney time.
public func isLateNight(_ now: Date, timeZone: TimeZone = TodoDatabase.timeZone) -> Bool {
    let hour = Formatters.gregorian(timeZone).component(.hour, from: now)
    return hour >= lateNightStart || hour < lateNightEnd
}

public enum PillLoadState: Equatable, Sendable {
    case loaded
    /// No readable snapshot exists at all, and a retry is due.
    case unreadable
    /// Past the 800 ms ceiling with no snapshot yet.
    case loading
    /// Under the ceiling: the pill shows nothing rather than an invented zero.
    case waiting
}

/// What the state log records beside the line: the guards that refused a higher state, and what was in progress.
public struct PillTrace: Equatable, Sendable {
    public var suppressed: [String] = []
    public var inProgressIDs: [Int64] = []
    public var startedAt: Date?
    public init() {}
}

/// Which pill readings he has switched off in Settings. Every one defaults to on, which is the pill as its design describes it. A
/// reading that's off is skipped and the pill falls through to the next one that is true, so a switch never makes it say something untrue.
public struct PillOptions: Equatable, Sendable {
    /// The day's progress mark at the front. Off, no line carries one.
    public var showRing = true
    /// The running timer on the task being worked on. Off, that task reads "since 9:40 am", which stays true however it started.
    public var showLiveTimer = true
    /// The quiet 10 pm to 4 am reading. Off, the pill is the ordinary one all night.
    public var lateNightMode = true
    /// "In an event" and "event soon".
    public var eventStates = true
    /// The quiet "Done: X" after a completion made somewhere else.
    public var doneElsewhere = true

    public init(showRing: Bool = true, showLiveTimer: Bool = true, lateNightMode: Bool = true, eventStates: Bool = true, doneElsewhere: Bool = true) {
        self.showRing = showRing
        self.showLiveTimer = showLiveTimer
        self.lateNightMode = lateNightMode
        self.eventStates = eventStates
        self.doneElsewhere = doneElsewhere
    }
}

/// First match wins, per the pill's design. Returns nil only while waiting for the first snapshot.
/// `liveFloor` is when the Mac last woke or booted. Nil means unknown, and then nothing is shown as live.
public func pillLine(content: PanelContent, load: PillLoadState, confirmation: PillConfirmation?, draft: String, now: Date = Date(),
                     liveFloor: Date? = nil, recentCompletion: RecentCompletion? = nil, clock: PanelClock = PanelClock(),
                     options: PillOptions = PillOptions()) -> PillLine? {
    pillDecision(content: content, load: load, confirmation: confirmation, draft: draft, now: now, liveFloor: liveFloor,
                 recentCompletion: recentCompletion, clock: clock, options: options).line
}

/// The line and its trace, worked out once.
public func pillDecision(content: PanelContent, load: PillLoadState, confirmation: PillConfirmation?, draft: String, now: Date = Date(),
                         liveFloor: Date? = nil, recentCompletion: RecentCompletion? = nil, clock: PanelClock = PanelClock(),
                         options: PillOptions = PillOptions()) -> (line: PillLine?, trace: PillTrace) {
    var trace = PillTrace()
    var line = basePillLine(content: content, load: load, confirmation: confirmation, draft: draft, now: now, liveFloor: liveFloor,
                            recentCompletion: recentCompletion, clock: clock, options: options, trace: &trace)
    // The ring is only a mark. With it off no line has progress, and the pill measures and logs what it actually shows.
    if !options.showRing { line?.progress = nil }
    return (line, trace)
}

/// The open Today row being worked on: in progress, with a recorded start inside the window, and the newest such start.
func workingRow(_ content: PanelContent, now: Date, trace: inout PillTrace) -> TodoTask? {
    let inProgress = content.today.map(\.task).filter { $0.status == "in_progress" }
    trace.inProgressIDs = inProgress.map(\.id)
    var best: TodoTask?
    for task in inProgress {
        guard let started = task.startedAt else {
            trace.suppressed.append("working: \(task.id) has no recorded start")
            continue
        }
        let age = now.timeIntervalSince(started)
        if age < 0 {
            trace.suppressed.append("working: \(task.id) start is in the future")
        } else if age >= workingWindow {
            trace.suppressed.append("working: \(task.id) start \(Int(age / 3600))h old")
        } else if let current = best?.startedAt, current >= started {
            continue
        } else {
            best = task
        }
    }
    return best
}

private func basePillLine(content: PanelContent, load: PillLoadState, confirmation: PillConfirmation?, draft: String, now: Date,
                          liveFloor: Date?, recentCompletion: RecentCompletion?, clock: PanelClock, options: PillOptions, trace: inout PillTrace) -> PillLine? {
    switch load {
    case .waiting: return nil
    case .loading: return PillLine(title: "Loading tasks", kind: .loading)
    case .unreadable: return PillLine(title: "Can’t read tasks", trailing: "Retrying", kind: .cantRead)
    case .loaded: break
    }
    // The ring means done out of total, and nothing else.
    let progress = content.todayTotal > 0 ? PillProgress(done: content.doneToday, total: content.todayTotal) : nil
    switch confirmation {
    case .done(let taskID, let title):
        return PillLine(title: outcomeLine("Done", title), trailing: "Undo", tone: .undo, progress: progress, kind: .doneUndo, taskID: taskID)
    case .added(let destination): return PillLine(title: "Added to \(destination)", kind: .added)
    case .note(let text): return PillLine(title: text, kind: .note)
    case nil: break
    }
    let trimmedDraft = draft.trimmingCharacters(in: .whitespacesAndNewlines)
    if !trimmedDraft.isEmpty { return PillLine(title: "Draft: \(trimmedDraft)", kind: .draft) }

    let working = workingRow(content, now: now, trace: &trace)
    trace.startedAt = working?.startedAt

    if let done = recentCompletion {
        if options.doneElsewhere {
            return PillLine(title: outcomeLine("Done", done.title), progress: progress, kind: .doneElsewhere, taskID: done.id)
        }
        trace.suppressed.append("done_elsewhere: switched off in Settings")
    }
    // Only fresh calendar times ever get here: merge holds back a stale calendar's events.
    if let title = content.currentEventTitle {
        if options.eventStates {
            return PillLine(title: title, trailing: content.currentEventUntil, progress: progress, kind: .inEvent)
        }
        trace.suppressed.append("in_event: event states switched off in Settings")
    } else if let title = content.soonEventTitle, let soon = content.soonEventIn {
        if options.eventStates {
            return PillLine(title: title, trailing: soon, progress: progress, kind: .eventSoon)
        }
        trace.suppressed.append("event_soon: event states switched off in Settings")
    }
    if let first = content.today.first, content.needsLook > 0 {
        // Named when that's exactly what it is. Anything else in there, and "to check" is the honest size of it.
        let ended = content.endedBlocks == content.needsLook
        let words = ended ? (content.needsLook == 1 ? "1 block ended" : "\(content.needsLook) blocks ended") : "\(content.needsLook) to check"
        return PillLine(title: first.task.title, trailing: words, tone: .amber, progress: progress, kind: .alert, taskID: first.id)
    }
    if let working, let started = working.startedAt {
        let verdict = workingIsLive(taskID: working.id, started: started, now: now, liveFloor: liveFloor)
        if verdict.live, !options.showLiveTimer {
            trace.suppressed.append("working: live timer switched off in Settings")
        } else if verdict.live {
            return PillLine(title: working.title, trailing: elapsedWords(since: started, now: now), progress: progress, workingSince: started,
                            kind: .working, taskID: working.id, live: true)
        }
        if let refusal = verdict.refusal { trace.suppressed.append(refusal) }
        return PillLine(title: working.title, trailing: sinceWords(started, clock: clock), progress: progress, workingSince: started,
                        kind: .workingSince, taskID: working.id)
    }
    if let first = content.today.first {
        let task = first.task
        if let words = overdueWords(dueDate: task.dueDate, dueTime: task.dueTime, now: now, clock: clock) {
            if first.isDeadline {
                trace.suppressed.append("overdue: \(task.id) is a deadline, not counted as late")
            } else {
                return PillLine(title: task.title, trailing: words, tone: .amber, progress: progress, kind: .overdue, taskID: task.id)
            }
        }
        if isLateNight(now) {
            if options.lateNightMode {
                return PillLine(title: task.title, progress: progress, kind: .lateNight, taskID: task.id, dimRing: true)
            }
            trace.suppressed.append("late_night: switched off in Settings")
        }
        if content.newSuggestionCount > 0 {
            let words = content.suggestionsAreAllQuestions ? "\(content.newSuggestionCount) to decide"
                : (content.newSuggestionCount == 1 ? "1 suggestion" : "\(content.newSuggestionCount) suggestions")
            return PillLine(title: task.title, trailing: words, progress: progress, kind: .ready, taskID: task.id)
        }
        // Top-level tasks only, like the ring. The row named may itself be a subtask, which isn't one of them.
        let more = content.openTodayCount - (content.subtaskParent[first.id] == nil ? 1 : 0)
        return PillLine(title: task.title, trailing: more > 0 ? "+\(more) more" : nil, progress: progress, kind: .ready, taskID: task.id)
    }
    if !content.confirmations.isEmpty {
        return PillLine(title: content.confirmations.count == 1 ? "1 approval waiting" : "\(content.confirmations.count) approvals waiting",
                        tone: .amber, progress: progress, kind: .approvals)
    }
    if let suggested = content.suggestedItem { return PillLine(title: "Suggested: \(suggested)", progress: progress, kind: .suggested) }
    if content.openTodayCount == 0, content.doneToday > 0 { return PillLine(title: "All \(content.doneToday) done", progress: progress, kind: .allDone) }
    // A fresh install says how to begin. Same kind, so the state log's words don't change.
    if content.todayEmpty == .welcome { return PillLine(title: "Add your first task", progress: progress, kind: .nothing) }
    return PillLine(title: "Nothing set for today", progress: progress, kind: .nothing)
}

/// True when a new line is the same reading as the printed one, and only its trailing digits, a running timer, or the ring moved.
/// Those print in place. Anything else is a state change and takes the swap.
public func pillChangeIsInPlace(from old: PillLine?, to new: PillLine?) -> Bool {
    guard let old, let new else { return false }
    // Late night coming on or going off is the same task on the same line: only the ring dims and the counts drop. No swap.
    if pillChangeIsLateNightToggle(from: old, to: new) { return true }
    guard old.kind == new.kind, old.taskID == new.taskID, old.title == new.title, old.tone == new.tone, old.live == new.live,
          old.dimRing == new.dimRing, old.workingSince == new.workingSince else { return false }
    switch (old.trailing, new.trailing) {
    case (nil, nil): return true
    case let (before?, after?):
        if before == after || new.kind == .working { return true }
        let skeleton = { (text: String) in text.filter { !$0.isNumber } }
        return skeleton(before) == skeleton(after)
    default: return false
    }
}

/// Ready and late night for the same task, either way round.
public func pillChangeIsLateNightToggle(from old: PillLine?, to new: PillLine?) -> Bool {
    guard let old, let new else { return false }
    let pair: Set<PillKind> = [.ready, .lateNight]
    return old.kind != new.kind && pair.contains(old.kind) && pair.contains(new.kind) && old.taskID == new.taskID
        && old.title == new.title && old.tone == new.tone && old.progress == new.progress
}

/// How the ring moves to a new value: a spring only when something got done, a smooth glide for anything else, and no motion at all
/// on a first load, a wake, a new day, or with Reduce Motion on.
public enum PillRingMotion: Equatable, Sendable { case none, spring, smooth }

public func pillRingMotion(from old: PillProgress?, to new: PillProgress?, snap: Bool, reduceMotion: Bool) -> PillRingMotion {
    guard !snap, !reduceMotion, let old, let new, old != new else { return .none }
    if new.done > old.done { return .spring }
    return old.fraction == new.fraction ? .none : .smooth
}

/// Why the pill was recomputed, for the state log.
public enum PillCause: String, Equatable, Sendable {
    case dbReload = "db_reload"
    case clockTick = "clock_tick"
    case click
    case wake
    case firstLoad = "first_load"
    case dayBoundary = "day_boundary"
    case holdExpired = "hold_expired"
    /// He changed a Settings switch that the pill reads.
    case settings

    /// The ring takes its value without moving after these.
    public var snapsRing: Bool { self == .firstLoad || self == .wake || self == .dayBoundary || self == .settings }
}

/// Decides when a completion made somewhere else (an agent, the CLI, another device) gets its quiet "Done: X" on the pill.
/// Pure and clocked by the caller, so the model can hold it and the tests can step through it.
public struct ElsewhereTracker: Sendable {
    /// Tasks whose done has already been said, by the panel's own strip or by this. Reset each Sydney day.
    public private(set) var celebrated: Set<Int64> = []
    public private(set) var held: RecentCompletion?
    public private(set) var heldUntil: Date?
    /// Why the last reload's +1 wasn't said, for the state log.
    public private(set) var lastRefusal: String?
    private var day: String?

    public init() {}

    public mutating func rollDay(now: Date) {
        let key = isoDay(now)
        if day != key {
            if day != nil { celebrated = [] }
            day = key
        }
    }

    public mutating func noteDone(_ id: Int64) { celebrated.insert(id) }

    /// Holds a completion without a reload, for the snapshot renderer.
    public mutating func forceHold(_ completion: RecentCompletion, until: Date) {
        celebrated.insert(completion.id)
        held = completion
        heldUntil = until
    }

    /// The id is eligible again. Called once the undo's write has landed, never at the click: until then the database may still echo
    /// the done, and that echo must not be said as news.
    public mutating func noteUndo(_ id: Int64) {
        celebrated.remove(id)
        dropHold(id)
    }

    /// Stops saying a completion that is being reversed, at the click, without making it eligible yet.
    public mutating func dropHold(_ id: Int64) {
        if held?.id == id {
            held = nil
            heldUntil = nil
        }
    }

    /// What to say now. Nil once the hold has run out.
    public func current(now: Date) -> RecentCompletion? {
        guard let held, let until = heldUntil, now < until else { return nil }
        return held
    }

    public mutating func expire(now: Date) {
        if current(now: now) == nil {
            held = nil
            heldUntil = nil
        }
    }

    /// Called on each database reload with the done count before and after. Returns the completion to say, if this reload earns one.
    @discardableResult
    public mutating func noteReload(cause: PillCause, previousDone: Int?, newDone: Int, last: LastCompletion?, now: Date, confirmationActive: Bool) -> RecentCompletion? {
        rollDay(now: now)
        lastRefusal = nil
        // A done that's been reversed, or overtaken by another, is no longer the latest: stop saying it at once.
        if let shown = held, (previousDone.map { newDone < $0 } ?? false) || last?.id != shown.id {
            held = nil
            heldUntil = nil
        }
        guard let previousDone, newDone > previousDone else { return nil }
        guard newDone == previousDone + 1 else {
            lastRefusal = "done_elsewhere: +\(newDone - previousDone) at once, ring only"
            return nil
        }
        guard cause != .firstLoad, cause != .wake, cause != .dayBoundary, cause != .click else {
            lastRefusal = "done_elsewhere: reload after \(cause.rawValue)"
            return nil
        }
        guard let last else {
            lastRefusal = "done_elsewhere: no completion row"
            return nil
        }
        let age = now.timeIntervalSince(last.completedAt)
        guard age <= elsewhereFreshness, age >= -elsewhereFreshness else {
            lastRefusal = "done_elsewhere: \(last.id) done \(Int(age))s ago, not fresh"
            return nil
        }
        guard !celebrated.contains(last.id) else {
            lastRefusal = "done_elsewhere: \(last.id) already shown"
            return nil
        }
        guard !confirmationActive else {
            lastRefusal = "done_elsewhere: \(last.id) behind a confirmation"
            return nil
        }
        celebrated.insert(last.id)
        let completion = RecentCompletion(id: last.id, title: last.title)
        held = completion
        heldUntil = now.addingTimeInterval(elsewhereHold)
        return completion
    }
}

/// Below this share of the room, stopping at a word leaves the pill mostly empty, and only then does a word get cut.
let pillWordCutFloor: CGFloat = 0.4

/// Shortens a pill title to fit, cutting between words. A word is only cut when stopping before it would keep under about 40% of the room, and
/// never beside a trailing label, where a chopped word would run straight into "+2 more".
public func fitPillTitle(_ title: String, width: CGFloat, hasTrailing: Bool = false, measure: (String) -> CGFloat) -> String {
    guard measure(title) > width else { return title }
    let ellipsis = "\u{2026}"
    var words = ""
    for word in title.split(separator: " ", omittingEmptySubsequences: true) {
        let next = words.isEmpty ? String(word) : "\(words) \(word)"
        if measure(next + ellipsis) > width { break }
        words = next
    }
    if !words.isEmpty, hasTrailing || measure(words + ellipsis) >= width * pillWordCutFloor { return steppingBackPastWeakEnd(words) + ellipsis }
    var characters = ""
    for character in title {
        let next = characters + String(character)
        if measure(next + ellipsis) > width { break }
        characters = next
    }
    let cut = characters.trimmingCharacters(in: .whitespaces)
    return cut.isEmpty ? ellipsis : cut + ellipsis
}

/// The one rule for words that have to give way: cut between words, always, and only inside the first word if that's all there is.
public func fitWords(_ title: String, width: CGFloat, measure: (String) -> CGFloat) -> String {
    guard measure(title) > width else { return title }
    let ellipsis = "\u{2026}"
    var kept = ""
    for word in title.split(separator: " ", omittingEmptySubsequences: true) {
        let next = kept.isEmpty ? String(word) : "\(kept) \(word)"
        if measure(next + ellipsis) > width { break }
        kept = next
    }
    return kept.isEmpty ? fitPillTitle(title, width: width, measure: measure) : steppingBackPastWeakEnd(kept) + ellipsis
}

/// Words that leave a cut reading as if it stopped mid-thought, or a number with nothing to count.
private let weakEndWords: Set<String> = ["and", "or", "the", "its", "from", "to", "of"]

/// A cut never ends on one of those. It keeps at least the first word.
func steppingBackPastWeakEnd(_ words: String) -> String {
    var parts = words.split(separator: " ", omittingEmptySubsequences: true)
    while parts.count > 1, let last = parts.last, weakEndWords.contains(last.lowercased()) || last.allSatisfy(\.isNumber) {
        parts.removeLast()
    }
    return parts.joined(separator: " ")
}

/// Filler in a Waiting reason or title: what's left is what it's actually saying.
private let fillerWords: Set<String> = ["a", "an", "and", "the", "for", "to", "of", "on", "by", "in", "at", "with", "from", "or", "is", "it", "its", "this", "that",
                                        "wait", "waiting", "watch", "blocked", "until", "till"]

private func meaningfulWords(_ text: String) -> Set<String> {
    Set(text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)).subtracting(fillerWords)
}

/// True when a Waiting reason nearly says its title again: it has the title's words, and adds at most two of its own. A reason that names who,
/// or when, adds more than that and stays.
public func reasonRepeatsTitle(_ reason: String, title: String) -> Bool {
    let said = meaningfulWords(reason), name = meaningfulWords(title)
    guard !said.isEmpty, !name.isEmpty else { return false }
    let shared = said.intersection(name).count
    return Double(shared) / Double(name.count) >= 0.8 && said.count - shared <= 2
}

/// "Email from Alex Example, 26 days ago", once it's older than 2 days. A row with no readable date gets no age.
public func originLine(_ origin: String, occurredAt: Date?, now: Date, timeZone: TimeZone = TodoDatabase.timeZone) -> String {
    guard let occurredAt, now.timeIntervalSince(occurredAt) > 2 * 24 * 3600 else { return origin }
    return "\(origin), \(calendarDays(from: occurredAt, to: now, timeZone: timeZone)) days ago"
}

/// The number beside the menu bar icon. At zero there's only the icon.
public func statusItemTitle(count: Int) -> String { count > 0 ? " \(count)" : "" }

/// "GitHub last checked 2 h ago" past 15 minutes, nil when fresh.
public func githubStatusLine(lastChecked: Date?, now: Date) -> String? {
    guard let lastChecked else { return "GitHub hasn’t been checked yet" }
    if now.timeIntervalSince(lastChecked) < 15 * 60 { return nil }
    return "GitHub last checked \(agePhrase(from: lastChecked, to: now))"
}
