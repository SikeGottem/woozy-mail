// Pure words and grouping for the inbox: the headline and the line under it, row groups, deadline labels and tones, Sydney time labels, and the top status line. No UI, so tests pin them with dates passed in.
import Foundation
import WoozyMailCore

// MARK: - Calendar words (built from components: DateFormatter output shifts with the OS, e.g. a narrow no-break space before "pm")

enum Words {
    /// What the calendar's lines say when it failed or nothing is loaded for the day, instead of "Nothing on".
    static let calendarNotLoaded = "Calendar not loaded"
    static let weekdayShort = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
    static let weekdayLong = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
    static let monthShort = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    static func weekday(_ date: Date, long: Bool = false) -> String {
        let index = LocalTime.calendar.component(.weekday, from: date) - 1
        return (long ? weekdayLong : weekdayShort)[index]
    }

    /// "26 Nov", with the year when it isn't `now`'s year.
    static func dayMonth(_ date: Date, now: Date) -> String {
        let calendar = LocalTime.calendar
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        let base = "\(parts.day ?? 1) \(monthShort[(parts.month ?? 1) - 1])"
        return parts.year == calendar.component(.year, from: now) ? base : "\(base) \(parts.year ?? 0)"
    }

    /// Whole Sydney calendar days from `now`'s day to `date`'s day.
    static func dayOffset(_ date: Date, from now: Date) -> Int {
        let calendar = LocalTime.calendar
        let start = calendar.startOfDay(for: now)
        let end = calendar.startOfDay(for: date)
        return calendar.dateComponents([.day], from: start, to: end).day ?? 0
    }

    /// The list's line about the calendar, longest first: "Now: Draft posts, 1 pm, and 1 more today", then without "today",
    /// then without the count. The view shows the first that fits and cuts only the last.
    static func comingLine(now: Bool, title: String, time: String, more: Int) -> [String] {
        let lead = "\(now ? "Now" : "Next"): \(title), \(time)"
        guard more > 0 else { return [lead] }
        return ["\(lead), and \(more) more today", "\(lead), and \(more) more", lead]
    }

    /// "3 pm", "3:30 pm", Sydney time; "15:00", "15:30" on a 24-hour clock.
    static func clock(_ date: Date) -> String { clock(date, style: ClockWords.style) }

    static func clock(_ date: Date, style: ClockStyle) -> String {
        let parts = LocalTime.calendar.dateComponents([.hour, .minute], from: date)
        return readableTime(String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0), style: style) ?? clockTime(date, style: style)
    }

    /// "3 to 4:30 pm", "11:30 am to 1 pm". With `minutes`, every time has them: "3:00 to 4:30 pm". On a 24-hour clock every time
    /// has its minutes: "15:00 to 16:30".
    static func span(_ start: Date, _ end: Date, minutes: Bool = false) -> String { span(start, end, minutes: minutes, style: ClockWords.style) }

    static func span(_ start: Date, _ end: Date, minutes: Bool = false, style: ClockStyle) -> String {
        if style == .twentyFourHour { return "\(clockTime(start, style: style)) to \(clockTime(end, style: style))" }
        func bits(_ date: Date) -> (clock: String, half: String) {
            let parts = LocalTime.calendar.dateComponents([.hour, .minute], from: date)
            let hour = parts.hour ?? 0, minute = parts.minute ?? 0
            let twelve = hour % 12 == 0 ? 12 : hour % 12
            return (minute == 0 && !minutes ? "\(twelve)" : String(format: "%d:%02d", twelve, minute), hour < 12 ? "am" : "pm")
        }
        let a = bits(start), b = bits(end)
        return a.half == b.half ? "\(a.clock) to \(b.clock) \(b.half)" : "\(a.clock) \(a.half) to \(b.clock) \(b.half)"
    }

    /// How long from `start` to `end`: "30 min", "1 h", "1 h 30 min".
    static func length(from start: Date, to end: Date) -> String {
        let total = max(0, Int((end.timeIntervalSince(start) / 60).rounded()))
        let hours = total / 60, minutes = total % 60
        if hours == 0 { return "\(minutes) min" }
        return minutes == 0 ? "\(hours) h" : "\(hours) h \(minutes) min"
    }

    /// A time typed into the event form: "3", "3p", "3pm", "3 pm", "15:30", "3.30pm", "9am", "noon", "midnight". A bare hour from
    /// 1 to 12 is read as the first such hour between 7 am and 9 pm at or after `near`'s time, else the earliest one in that
    /// range, so "3" is 3 pm and "9" is 9 am before 9 am and 9 pm after it. Nil when the text is not a time.
    static func parseClock(_ text: String, near: Date) -> DateComponents? {
        var words = text.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: " ", with: "")
        guard !words.isEmpty else { return nil }
        if words == "noon" || words == "midday" { return DateComponents(hour: 12, minute: 0) }
        if words == "midnight" { return DateComponents(hour: 0, minute: 0) }
        var half: String?
        for suffix in ["am", "pm", "a", "p"] where words.hasSuffix(suffix) {
            half = String(suffix.prefix(1))
            words.removeLast(suffix.count)
            break
        }
        let pieces = words.split(separator: Character(words.contains(".") ? "." : ":"), omittingEmptySubsequences: false)
        guard (1...2).contains(pieces.count), pieces.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }),
              let hour = Int(pieces[0]), pieces[0].count <= 2 else { return nil }
        let minute = pieces.count == 2 ? Int(pieces[1]) ?? -1 : 0
        guard pieces.count == 1 || pieces[1].count == 2, (0...59).contains(minute) else { return nil }
        if let half {
            guard (1...12).contains(hour) else { return nil }
            let base = hour % 12
            return DateComponents(hour: half == "p" ? base + 12 : base, minute: minute)
        }
        guard (0...23).contains(hour) else { return nil }
        // A 24 hour time ("15:30", "0:30") or a leading zero ("09:00") means what it says.
        if hour == 0 || hour > 12 || pieces[0].hasPrefix("0") { return DateComponents(hour: hour, minute: minute) }
        let candidates = [hour % 12, hour % 12 + 12].filter { (7 * 60...21 * 60).contains($0 * 60 + minute) }
        guard !candidates.isEmpty else { return DateComponents(hour: hour == 12 ? 12 : hour, minute: minute) }
        let parts = LocalTime.calendar.dateComponents([.hour, .minute], from: near)
        let nearMinutes = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        let pick = candidates.first { $0 * 60 + minute >= nearMinutes } ?? candidates[0]
        return DateComponents(hour: pick, minute: minute)
    }

    static let monthLong = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]

    /// A day typed into the command bar, as the start of that Sydney day: "today", "tomorrow", "yesterday", a weekday ("fri",
    /// "friday": the coming one, today if it is that day), "next friday" (a week after "friday"), "3 dec", "dec 3", "3rd December",
    /// "14/12" (day then month), "14/12/2027" or "14/12/27", and any of those with a year. Without a year it is the next such date,
    /// today included. Nil when the text is not a day, or names one that doesn't exist (31/2).
    static func parseDay(_ text: String, now: Date) -> Date? {
        let calendar = LocalTime.calendar
        let today = calendar.startOfDay(for: now)
        let words = text.lowercased().trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: " ")
            .split(separator: " ").map(String.init)
        guard !words.isEmpty else { return nil }
        func day(_ offset: Int) -> Date? { calendar.date(byAdding: .day, value: offset, to: today) }
        if words.count == 1 {
            switch words[0] {
            case "today": return today
            case "tomorrow", "tmrw": return day(1)
            case "yesterday": return day(-1)
            default: break
            }
        }
        // A weekday, perhaps after "next".
        let isNext = words.first == "next" && words.count == 2
        if words.count == 1 || isNext, let weekday = weekdayIndex(words.last!) {
            let current = calendar.component(.weekday, from: today) - 1
            let ahead = (weekday - current + 7) % 7
            return day(ahead + (isNext ? 7 : 0))
        }
        // Day and month in words: "3 dec", "dec 3", "3rd december 2027".
        var dayNumber: Int?, month: Int?, year: Int?
        if words.count <= 3, !words[0].contains("/") {
            for word in words {
                if let found = monthIndex(word), month == nil { month = found; continue }
                let digits = word.replacingOccurrences(of: "(st|nd|rd|th)$", with: "", options: .regularExpression)
                guard !digits.isEmpty, digits.allSatisfy({ $0.isASCII && $0.isNumber }), let number = Int(digits) else { return nil }
                if dayNumber == nil, digits.count <= 2 { dayNumber = number } else if year == nil, digits.count == 4 { year = number } else { return nil }
            }
        } else if words.count == 1 {
            // "14/12", "14/12/2027", "14/12/27".
            let parts = words[0].split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            guard (2...3).contains(parts.count), parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isASCII && $0.isNumber } }) else { return nil }
            dayNumber = Int(parts[0]); month = Int(parts[1])
            if parts.count == 3 {
                guard parts[2].count == 2 || parts[2].count == 4, let typed = Int(parts[2]) else { return nil }
                year = parts[2].count == 2 ? 2000 + typed : typed
            }
        }
        guard let dayNumber, let month, (1...12).contains(month), (1...31).contains(dayNumber) else { return nil }
        func make(_ year: Int) -> Date? {
            guard let date = calendar.date(from: DateComponents(year: year, month: month, day: dayNumber)) else { return nil }
            // 31 Feb would roll into March: only a day that really exists counts.
            let back = calendar.dateComponents([.year, .month, .day], from: date)
            return back.month == month && back.day == dayNumber ? date : nil
        }
        if let year { return make(year) }
        // The next one, today included. 29 February can be up to eight years off.
        let thisYear = calendar.component(.year, from: today)
        return (0...8).lazy.compactMap { make(thisYear + $0) }.first { $0 >= today }
    }

    /// 0 for Sunday to 6 for Saturday, from "fri", "friday", "thurs" and the like.
    private static func weekdayIndex(_ word: String) -> Int? {
        guard word.count >= 3 else { return nil }
        return weekdayLong.firstIndex { $0.lowercased().hasPrefix(word) }
    }

    /// 1 to 12 from "dec", "december", "sept".
    private static func monthIndex(_ word: String) -> Int? {
        guard word.count >= 3, word.allSatisfy(\.isLetter) else { return nil }
        return monthLong.firstIndex { $0.hasPrefix(word) }.map { $0 + 1 }
    }
}

/// "2:02 pm", Sydney time; "14:02" on a 24-hour clock.
func clockTime(_ date: Date) -> String { clockTime(date, style: ClockWords.style) }

func clockTime(_ date: Date, style: ClockStyle) -> String {
    let parts = LocalTime.calendar.dateComponents([.hour, .minute], from: date)
    return clockTime(hour: parts.hour ?? 0, minute: parts.minute ?? 0, style: style)
}

func clockTime(hour: Int, minute: Int) -> String { clockTime(hour: hour, minute: minute, style: ClockWords.style) }

func clockTime(hour: Int, minute: Int, style: ClockStyle) -> String {
    if style == .twentyFourHour { return String(format: "%02d:%02d", hour, minute) }
    let twelve = hour % 12 == 0 ? 12 : hour % 12
    return String(format: "%d:%02d %@", twelve, minute, hour < 12 ? "am" : "pm")
}

/// A row's time: "2:02 pm" today, "Yesterday", a weekday within the week, else "24 Nov".
func timeLabel(_ date: Date, now: Date) -> String {
    let days = Words.dayOffset(date, from: now)
    switch days {
    case 0: return clockTime(date)
    case -1: return "Yesterday"
    case -6 ... -2: return Words.weekday(date)
    default: return Words.dayMonth(date, now: now)
    }
}

/// "Thu 26 Nov" for the inbox's top line.
func dayHeader(_ now: Date) -> String { "\(Words.weekday(now)) \(Words.dayMonth(now, now: now))" }

// MARK: - Deadlines

enum DeadlineTone: Equatable, Sendable {
    /// The date has passed. Red.
    case late
    /// Today or tomorrow. Amber.
    case soon
    /// Grey.
    case plain
}

struct DeadlineLabel: Equatable, Sendable {
    /// Short, for a row: "Today", "Fri", "1 Dec".
    var short: String
    /// For the email's Deadline line and the task strip: "Friday 27 Nov", "Friday 27 Nov, 5 pm".
    var full: String
    var tone: DeadlineTone
    /// For VoiceOver.
    var spoken: String
}

/// The label for a "YYYY-MM-DD" Sydney day, or nil when the day can't be read. `time` is "HH:MM" when the email gives one.
func deadlineLabel(day: String, time: String? = nil, now: Date) -> DeadlineLabel? {
    guard let date = LocalTime.date(fromDay: day) else { return nil }
    let days = Words.dayOffset(date, from: now)
    let tone: DeadlineTone = days < 0 ? .late : (days <= 1 ? .soon : .plain)
    let short: String
    switch days {
    case ..<0: short = Words.dayMonth(date, now: now)
    case 0: short = "Today"
    case 1 ... 6: short = Words.weekday(date)
    default: short = Words.dayMonth(date, now: now)
    }
    var full = "\(Words.weekday(date, long: true)) \(Words.dayMonth(date, now: now))"
    if let time, let clock = readableTime(time) { full += ", \(clock)" }
    let spoken: String
    switch tone {
    case .late: spoken = "Deadline passed, \(full)"
    case .soon: spoken = days == 0 ? "Due today" : "Due tomorrow, \(full)"
    case .plain: spoken = "Due \(full)"
    }
    return DeadlineLabel(short: short, full: full, tone: tone, spoken: spoken)
}

func deadlineLabel(_ deadline: BriefDeadline, now: Date) -> DeadlineLabel? {
    deadlineLabel(day: deadline.date, time: deadline.time, now: now)
}

/// "17:00" to "5 pm", "09:30" to "9:30 am"; on a 24-hour clock "17:00" and "09:30" as they are.
func readableTime(_ hhmm: String) -> String? { readableTime(hhmm, style: ClockWords.style) }

func readableTime(_ hhmm: String, style: ClockStyle) -> String? {
    let bits = hhmm.split(separator: ":").compactMap { Int($0) }
    guard bits.count == 2, (0 ... 23).contains(bits[0]), (0 ... 59).contains(bits[1]) else { return nil }
    if style == .twentyFourHour { return clockTime(hour: bits[0], minute: bits[1], style: style) }
    if bits[1] == 0 {
        let twelve = bits[0] % 12 == 0 ? 12 : bits[0] % 12
        return "\(twelve) \(bits[0] < 12 ? "am" : "pm")"
    }
    return clockTime(hour: bits[0], minute: bits[1], style: style)
}

// MARK: - Rows

/// The brief, only while it still describes the thread's newest incoming message. A stale brief is never shown as current.
func freshBrief(_ row: InboxRow) -> Brief? {
    guard let brief = row.brief else { return nil }
    if let incoming = row.thread.lastIncoming, incoming.id != brief.messageID { return nil }
    return brief
}

/// The inbox in the order it is drawn.
struct InboxGroups: Equatable {
    /// He wrote last and nobody has answered by the time he set ("Remind me if no reply"): first, above everything.
    var noReply: [InboxRow] = []
    /// "Anything left?" only: people waiting on him, longest first.
    var owed: [InboxRow] = []
    /// "Anything left?" only: people who haven't answered him, longest first.
    var silent: [InboxRow] = []
    /// Someone is waiting (replied ones stay, dimmed).
    var need: [InboxRow] = []
    /// Claude hasn't read these (or its brief is out of date): sender and subject, in the main list.
    var unread: [InboxRow] = []
    /// "Just for reading".
    var fyi: [InboxRow] = []
    /// Receipts and newsletters, folded under "Everything else".
    var bulk: [InboxRow] = []

    /// The main list: asks first, then what Claude hasn't read.
    var main: [InboxRow] { need + unread }
    /// How many people are still waiting: asks not yet replied to.
    var waiting: Int { need.filter { !$0.thread.isReplied }.count }
    /// Rows without a brief that Claude will still read. One the user already answered is never queued for a brief, so it is not
    /// counted as "Claude is reading" or "hasn't read": that would never clear.
    var awaitingBrief: Int { unread.filter { !$0.thread.isReplied }.count }

    /// Every row the keyboard can move through, top to bottom. Bulk rows only when the fold is open.
    func navigable(bulkOpen: Bool) -> [InboxRow] { noReply + owed + silent + main + fyi + (bulkOpen ? bulk : []) }
}

/// True for a row drawn under Needs you: someone is waiting, it is not folded with receipts, and he has not marked it handled.
func needsYou(_ row: InboxRow) -> Bool {
    !(row.thread.isBulk && !row.thread.isStarred) && freshBrief(row)?.kind == .needsYou && !row.isHandled
}

func groupRows(_ rows: [InboxRow], smartAutoSort: Bool = true) -> InboxGroups {
    var groups = InboxGroups()
    for row in rows {
        // A reminder come back leads the list, whatever the mail is: he asked to see it again.
        if row.followUp != nil { groups.noReply.append(row); continue }
        // A starred thread was picked out by hand, so it is never folded away with receipts and newsletters.
        if row.thread.isBulk && !row.thread.isStarred { groups.bulk.append(row); continue }
        let brief = freshBrief(row)
        switch brief?.kind {
        // Marked as handled by hand: still in the inbox, now just for reading, until someone writes again.
        case .needsYou:
            if smartAutoSort, !row.thread.isStarred, brief?.label == .promo, brief?.importance == .low {
                groups.bulk.append(row)
            } else if row.isHandled {
                groups.fyi.append(row)
            } else {
                groups.need.append(row)
            }
        case .fyi:
            // Smart Auto-Sort: fold low-importance promos/cold outreach that slipped past bulk headers
            // into "Everything else", unless starred. When calibrated noiseConfidence is provided (e.g. Jev),
            // require >= 0.80 confidence before auto-folding so genuine mail is never accidentally buried.
            let isConfidentNoise: Bool = {
                if let conf = brief?.noiseConfidence { return conf >= 0.80 }
                return brief?.label == .promo || brief?.importance == .low
            }()
            if smartAutoSort, !row.thread.isStarred, isConfidentNoise {
                groups.bulk.append(row)
            } else {
                groups.fyi.append(row)
            }
        case nil: groups.unread.append(row)
        }
    }
    if smartAutoSort && groups.need.count > 1 {
        // Float high-importance requests to the top of Needs you while preserving newest-first order in each tier.
        groups.need = groups.need.filter { freshBrief($0)?.importance == .high }
            + groups.need.filter { freshBrief($0)?.importance != .high }
    }
    return groups
}

/// "3 people need you." / "1 person needs you." / "Nobody is waiting on you." When nobody is known to be waiting but Claude hasn't read
/// some mail, it says so rather than claiming nobody is waiting.
func headline(waiting: Int, unread: Int) -> String {
    if waiting == 1 { return "1 person needs you." }
    if waiting > 1 { return "\(waiting) people need you." }
    if unread == 1 { return "1 email isn't sorted yet." }
    if unread > 1 { return "\(unread) emails aren't sorted yet." }
    return "Nobody is waiting on you."
}

/// The small line under the headline: "2 just for reading, 14 you can ignore."
func subline(fyi: Int, bulk: Int, unread: Int, waiting: Int) -> String {
    var parts: [String] = []
    if unread > 0 && waiting > 0 { parts.append(unread == 1 ? "1 new one not sorted yet" : "\(unread) new ones not sorted yet") }
    if fyi > 0 { parts.append("\(fyi) just for reading") }
    if bulk > 0 { parts.append("\(bulk) you can ignore") }
    if parts.isEmpty { return "Nothing else in the inbox." }
    return parts.joined(separator: ", ") + "."
}

/// The headline and its small line for a whole snapshot. Before the first fetch there is nothing to count, so it says so instead of
/// claiming nobody is waiting.
func inboxHeadline(_ snapshot: InboxSnapshot) -> (headline: String, subline: String) {
    if snapshot.rows.isEmpty && snapshot.lastSync == nil {
        // A failed first fetch, or no account at all, is not "still checking".
        // No account at all is a first launch, not a fault.
        if snapshot.accountErrors[LaunchingMailService.noAccountsKey] != nil { return ("Welcome to Woozy Mail.", "One step left: connect your mail.") }
        if !snapshot.accountErrors.isEmpty { return ("No mail to show.", "Nothing could be fetched yet. The line above says why.") }
        return ("Checking your mail.", "Nothing has been fetched yet.")
    }
    let groups = groupRows(snapshot.rows)
    return (headline(groups), subline(groups))
}

func headline(_ groups: InboxGroups) -> String { headline(waiting: groups.waiting, unread: groups.awaitingBrief) }
func subline(_ groups: InboxGroups) -> String {
    subline(fyi: groups.fyi.count, bulk: groups.bulk.count, unread: groups.awaitingBrief, waiting: groups.waiting)
}

// MARK: - The top line

enum StatusTone: Equatable, Sendable {
    /// Green dot: Claude is reading and up to date.
    case live
    /// Amber dot: Claude can't brief right now, mail still works.
    case warn
    /// Red dot: something failed.
    case error
}

/// What the button after a status line does.
enum StatusAction: Equatable, Sendable {
    /// Puts this command on the clipboard, e.g. "claude auth login".
    case copy(String)
    /// Checks for mail again.
    case retry
    /// Opens Settings → Accounts to connect a mail account.
    case openAccounts
}

struct StatusItem: Equatable, Sendable {
    var text: String
    var tone: StatusTone
    var action: StatusAction?
    /// All is as it should be ("Sorted up to 2:02 pm"): said in Refresh's tooltip, not on the footer line.
    var routine = false
}

/// Who reads the mail: the Claude command-line tool, or the model on this Mac. Only the first is ever called Claude.
enum Reader: Equatable, Sendable {
    case claude, onDevice
}

extension Words {
    /// "Claude", or "the reader on this Mac".
    static func readerName(_ reader: Reader) -> String {
        reader == .claude ? "Claude" : "the reader on this Mac"
    }

    /// "Last checked just now", "Last checked 4 min ago", "Last checked 2 h ago", or the day and time after a day. `late` turns it
    /// amber: more than 15 minutes without a check.
    static func lastChecked(_ date: Date, now: Date) -> (text: String, late: Bool) {
        let minutes = max(0, Int(now.timeIntervalSince(date) / 60))
        let late = minutes > 15
        switch minutes {
        case 0: return ("Last checked just now", late)
        case 1..<60: return ("Last checked \(minutes) min ago", late)
        case 60..<(24 * 60): return ("Last checked \(minutes / 60) h ago", late)
        default: return ("Last checked \(readUpToWords(date, now: now))", late)
        }
    }

    /// "Offline. Showing mail from 9:40 am.", or without a time when nothing was ever fetched.
    static func offline(since lastSync: Date?, now: Date) -> String {
        guard let lastSync else { return "Offline. Nothing has been fetched yet." }
        return "Offline. Showing mail from \(readUpToWords(lastSync, now: now))."
    }
}

/// Why an email has no brief, in one quiet line. `reader` names who would have read it.
func noBriefWords(_ row: InboxRow, engine: EngineStatus, reader: Reader) -> String {
    if row.brief != nil { return "A newer message came in since this was read, so its brief is out of date." }
    if row.thread.isReplied { return "You replied before this was read, so it has no brief yet." }
    switch engine {
    case .ready: return "This one hasn't been read yet."
    case .signedOut:
        return reader == .claude ? "Claude is signed out, so there is no brief. You can still reply and make a task."
            : "Sign-in is needed before this gets a brief. You can still reply and make a task."
    case .missing: return "Mail can't be read on this Mac right now, so there is no brief. You can still reply and make a task."
    case .failing: return "This one couldn't be read. You can still reply and make a task."
    }
}

/// The Dock icon's badge: how many unread emails need you (or, as Settings picks, every unread email, or nothing), or nil when
/// there are none.
enum Badge {
    static func label(for snapshot: InboxSnapshot, mode: DockBadge = .needsYou) -> String? { label(for: snapshot.rows, mode: mode) }

    /// The same for rows that already carry what was changed here (marked handled), so the badge follows at once.
    static func label(for rows: [InboxRow], mode: DockBadge = .needsYou) -> String? {
        let count: Int
        switch mode {
        case .needsYou: count = groupRows(rows).need.filter(\.thread.isUnread).count
        case .allUnread: count = rows.filter(\.thread.isUnread).count
        case .off: count = 0
        }
        return count > 0 ? "\(count)" : nil
    }
}

/// What the top line says, most important first. Never passes old data off as current. `reader` names who reads the mail, so
/// the on-device model is never called Claude.
func statusItems(_ snapshot: InboxSnapshot, now: Date, reader: Reader = .onDevice) -> [StatusItem] {
    var items: [StatusItem] = []
    let hasNoAccounts = snapshot.accountErrors[LaunchingMailService.noAccountsKey] != nil
    let unread = groupRows(snapshot.rows).awaitingBrief
    switch snapshot.engine {
    case .ready:
        if unread > 0 {
            items.append(StatusItem(text: unread == 1 ? "Sorting 1 new email" : "Sorting \(unread) new emails", tone: .live))
        } else if let upTo = snapshot.readUpTo {
            items.append(StatusItem(text: "Sorted up to \(readUpToWords(upTo, now: now))", tone: .live, routine: true))
        } else if snapshot.lastSync == nil {
            if !hasNoAccounts {
                items.append(StatusItem(text: "Fetching mail", tone: .live))
            }
        } else {
            items.append(StatusItem(text: "Nothing to sort yet", tone: .live, routine: true))
        }
    case .signedOut(let fix):
        // Only the command-line reader signs in; for the one on this Mac, the line says what is needed without naming a reader.
        let words = reader == .claude ? "Claude is signed out, so new emails have no brief." : "Sign-in is needed before new emails get a brief."
        items.append(StatusItem(text: "\(words) Your mail still works.", tone: .warn, action: .copy(fix)))
    case .missing:
        items.append(StatusItem(text: "Nothing on this Mac can sort mail, so there are no briefs. Mail still works.", tone: .warn))
    case .failing(let message):
        // The on-device model gives a whole sentence of its own; Claude's failures are a fragment.
        items.append(message.hasSuffix(".") ? StatusItem(text: message, tone: .warn) : StatusItem(text: "Sorting isn't working: \(message)", tone: .error))
    }
    let labels = Dictionary(snapshot.rows.map { ($0.account.id, $0.account.label) }, uniquingKeysWith: { first, _ in first })
    let failing = snapshot.accountErrors.keys.sorted()
    for id in failing {
        if id == LaunchingMailService.noAccountsKey {
            let msg = (snapshot.accountErrors[id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            items.append(StatusItem(text: msg.isEmpty ? LaunchingMailService.noAccountsMessage : msg,
                                    tone: .warn, action: .openAccounts))
            continue
        }
        // The address only when two failing accounts would otherwise read the same.
        let name: String
        if let label = labels[id] {
            let shared = failing.filter { labels[$0] == label }.count > 1
            name = shared ? "\(label) (\(id))" : label
        } else {
            name = id
        }
        var error = (snapshot.accountErrors[id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        while error.hasSuffix(".") { error.removeLast() }
        // Non-breaking hyphens, so "sign-in" never splits across two lines.
        error = error.replacingOccurrences(of: "-", with: "\u{2011}")
        items.append(StatusItem(text: error.isEmpty ? "Couldn't get new \(name) mail." : "Couldn't get new \(name) mail: \(error).",
                                tone: .error, action: .retry))
    }
    return items
}

/// "2:02 pm" today, else "Mon, 4:10 pm".
func readUpToWords(_ date: Date, now: Date) -> String {
    Words.dayOffset(date, from: now) == 0 ? clockTime(date) : "\(timeLabel(date, now: now)), \(clockTime(date))"
}

// MARK: - People

/// The first word of a display name: "Nadia" from "Nadia Lee".
func firstName(_ address: MailAddress) -> String {
    address.displayName.split(separator: " ").first.map(String.init) ?? address.displayName
}

// MARK: - Action words

/// Every action label in the app, from the design rules' Words table, so the same job reads the same on the mail side and the
/// calendar side and tests can pin them. Sentence case, no exclamation marks; an ellipsis only on a busy label.
enum Verb {
    static let newEmail = "New email"
    static let newEvent = "New event"
    static let reply = "Reply"
    static let replyAgain = "Reply again"
    static let forward = "Forward"
    static let send = "Send"
    static let sending = "Sending…"
    /// The AI writes from his note. "Write" is only him typing.
    static let draftIt = "Draft it"
    static let changeIt = "Change it"
    static let changing = "Changing…"
    static let edit = "Edit"
    static let drafting = "Drafting…"
    static let stop = "Stop"
    static let archive = "Archive"
    static let moveToInbox = "Move to inbox"
    static let archiveAll = "Archive all"
    static let snooze = "Snooze"
    static let wakeNow = "Wake now"
    static let star = "Star"
    static let removeStar = "Remove star"
    static let markUnread = "Mark as unread"
    static let markRead = "Mark as read"
    /// Out of Needs you and into Just for reading, without archiving. Not "Done", which is the event form's and the task's word.
    static let markHandled = "Mark as handled"
    /// Back into Needs you, on an email he marked handled.
    static let markNotHandled = "Mark as not handled"
    static let addTask = "Add task"
    static let adding = "Adding…"
    static let addToCalendar = "Add to calendar"
    static let add = "Add"
    static let save = "Save"
    static let done = "Done"
    static let cancel = "Cancel"
    static let discard = "Discard"
    static let delete = "Delete"
    /// Delete on one day of a repeating event: only that day goes.
    static let deleteThisOne = "Delete this one"
    static let undo = "Undo"
    static let tryAgain = "Try again"
    static let show = "Show"
    static let changeFirst = "Change first"
    static let close = "Close"
    static let discardDraft = "Discard draft"
    /// The app menu item that opens another window, so it carries an ellipsis.
    static let checkForUpdates = "Check for updates…"
    static let attach = "Attach"
    static let join = "Join"
    /// The link out to a call, in a card's link row.
    static let joinCall = "Join call"
    static let openInGoogleCalendar = "Open in Google Calendar"
    /// The Google Calendar link on an event with guests, which is changed there.
    static let changeInGoogleCalendar = "Change in Google Calendar"
    /// The three answers to an invitation, on its card in the email and on the calendar's event card.
    static let accept = "Accept"
    static let maybe = "Maybe"
    static let decline = "Decline"
    static let today = "Today"

    /// A tooltip: verb, comma, key. "Archive, E".
    static func help(_ verb: String, key: String?) -> String { key.map { "\(verb), \($0)" } ?? verb }
}
