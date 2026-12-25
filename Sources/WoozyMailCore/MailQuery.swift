// Reads a search the way Gmail writes it (from:, to:, subject:, has:attachment, is:unread, before:, after:, "phrases", -words) and checks a thread against it, for the local and IMAP searches.
import Foundation

/// One search, taken apart. Anything it does not understand is kept in `unsupported`, so a search it cannot honour finds
/// nothing rather than everything. Gmail is still handed the words exactly as typed; this is for the cache, IMAP and Outlook.
public struct MailQuery: Equatable, Sendable {
    /// A calendar day as typed ("2026-12-01" or "2026/12/01"). Its start is midnight in Sydney.
    public struct Day: Equatable, Hashable, Sendable {
        public var year: Int, month: Int, day: Int
        public init(year: Int, month: Int, day: Int) { self.year = year; self.month = month; self.day = day }

        init?(_ text: String) {
            let bits = text.split(whereSeparator: { $0 == "-" || $0 == "/" }).map { Int($0) }
            guard bits.count == 3, let y = bits[0], let m = bits[1], let d = bits[2], (1...12).contains(m), (1...31).contains(d), y >= 1900 else { return nil }
            year = y; month = m; day = d
        }

        public var start: Date {
            LocalTime.calendar.date(from: DateComponents(year: year, month: month, day: day)) ?? .distantPast
        }

        /// IMAP's date form: "1-Dec-2026".
        public var imap: String {
            let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
            return "\(day)-\(months[month - 1])-\(year)"
        }

        public static func of(_ date: Date) -> Day {
            let parts = LocalTime.calendar.dateComponents([.year, .month, .day], from: date)
            return Day(year: parts.year ?? 1970, month: parts.month ?? 1, day: parts.day ?? 1)
        }
    }

    /// Where mail lives, for `in:` and `-in:`.
    public enum Box: String, Sendable, CaseIterable { case inbox, sent, archive, drafts, spam, trash }

    /// Plain words, each found anywhere in a message.
    public var words: [String] = []
    /// "Quoted phrases", each found as written.
    public var phrases: [String] = []
    /// -words and -"phrases" a matching message must not hold.
    public var excluded: [String] = []
    public var from: [String] = []
    /// To or Cc.
    public var to: [String] = []
    public var subject: [String] = []
    public var hasAttachment = false
    /// is:unread is true, is:read false.
    public var unread: Bool?
    public var starred = false
    public var important = false
    /// after: is the first day kept; before: the first day left out.
    public var after: Day?
    public var before: Day?
    /// newer_than:30d, as days.
    public var newerThanDays: Int?
    public var inBoxes: Set<Box> = []
    public var notInBoxes: Set<Box> = []
    /// `label:work` or `label:"Tax 2026"` — matches label ID or label name (case/diacritic insensitive).
    public var labels: [String] = []
    /// `-label:receipts` — excludes threads carrying this label.
    public var excludedLabels: [String] = []
    /// Gmail operators this cannot honour (category:, OR, cc:, larger:…), as typed.
    public var unsupported: [String] = []

    public init() {}

    /// Gmail's own operators that mean something this reader cannot check. Any other "word:word" is a plain word.
    private static let gmailOnly: Set<String> = [
        "category", "filename", "cc", "bcc", "list", "larger", "smaller", "size", "deliveredto", "rfc822msgid",
        "older", "newer", "older_than", "around", "has", "is", "in",
    ]

    /// Every key this reads, and Gmail's ones it cannot.
    private static let known = gmailOnly.union(["from", "to", "subject", "before", "after", "newer_than", "label"])

    public init(_ raw: String) {
        for token in Self.tokens(raw) { take(token) }
    }

    private struct Token { var text: String; var quoted: Bool; var negated: Bool; var key: String? }

    /// Splits on spaces, keeping "quoted runs" whole, also after a key (subject:"weekly report") or a minus (-"no thanks").
    private static func tokens(_ raw: String) -> [Token] {
        var out: [Token] = []
        var chars = Array(raw)
        // Curly quotes typed by macOS's smart quotes work like straight ones.
        chars = chars.map { $0 == "\u{201C}" || $0 == "\u{201D}" ? "\"" : $0 }
        var i = 0
        while i < chars.count {
            while i < chars.count, chars[i].isWhitespace { i += 1 }
            guard i < chars.count else { break }
            var negated = false
            if chars[i] == "-", i + 1 < chars.count, !chars[i + 1].isWhitespace { negated = true; i += 1 }
            var key: String?
            // A key is letters and underscores up to a colon, with something after it.
            var j = i
            while j < chars.count, chars[j].isLetter || chars[j] == "_" { j += 1 }
            if j > i, j < chars.count, chars[j] == ":", j + 1 < chars.count, !chars[j + 1].isWhitespace {
                key = String(chars[i..<j]).lowercased()
                i = j + 1
            }
            var text = ""
            var quoted = false
            if chars[i] == "\"" {
                quoted = true
                i += 1
                while i < chars.count, chars[i] != "\"" { text.append(chars[i]); i += 1 }
                i += 1
            } else {
                while i < chars.count, !chars[i].isWhitespace { text.append(chars[i]); i += 1 }
            }
            text = text.trimmingCharacters(in: .whitespaces)
            if text.isEmpty { continue }
            out.append(Token(text: text, quoted: quoted, negated: negated, key: key))
        }
        return out
    }

    private mutating func take(_ token: Token) {
        let value = token.text
        let typed = (token.negated ? "-" : "") + (token.key.map { $0 + ":" } ?? "") + (token.quoted ? "\"\(value)\"" : value)
        guard let key = token.key else {
            // An operator typed halfway ("from:" before its name) looks for nothing yet.
            if !token.quoted, value.hasSuffix(":"), Self.known.contains(String(value.dropLast()).lowercased()) { return }
            if !token.quoted, value == "OR" || value == "AND" || value.hasPrefix("{") || value.hasPrefix("(") { unsupported.append(typed); return }
            if token.negated { excluded.append(value) } else if token.quoted { phrases.append(value) } else { words.append(value) }
            return
        }
        let lower = value.lowercased()
        switch (key, token.negated) {
        case ("from", false): from.append(value)
        case ("to", false): to.append(value)
        case ("subject", false): subject.append(value)
        case ("has", false) where ["attachment", "attachments"].contains(lower): hasAttachment = true
        case ("is", false) where lower == "unread": unread = true
        case ("is", false) where lower == "read": unread = false
        case ("is", false) where lower == "starred": starred = true
        case ("is", false) where lower == "important": important = true
        case ("before", false):
            if let day = Day(value) { before = day } else { unsupported.append(typed) }
        case ("after", false):
            if let day = Day(value) { after = day } else { unsupported.append(typed) }
        case ("newer_than", false):
            if let days = Self.days(lower) { newerThanDays = days } else { unsupported.append(typed) }
        case ("in", let negated):
            if let box = Box(rawValue: lower) ?? (lower == "bin" ? .trash : nil) {
                if negated { notInBoxes.insert(box) } else { inBoxes.insert(box) }
            } else { unsupported.append(typed) }
        case ("label", false): labels.append(value)
        case ("label", true): excludedLabels.append(value)
        default:
            if token.negated || Self.known.contains(key) {
                unsupported.append(typed)
            } else {
                // "re:lunch" or "note:" is just a word.
                let word = key + ":" + value
                if token.quoted { phrases.append(word) } else { words.append(word) }
            }
        }
    }

    /// "30d", "2m", "1y" as days.
    private static func days(_ text: String) -> Int? {
        guard let unit = text.last, let count = Int(text.dropLast()), count >= 0 else { return nil }
        switch unit {
        case "d": return count
        case "m": return count * 31
        case "y": return count * 366
        default: return nil
        }
    }

    // MARK: What it holds

    /// Nothing at all to look for: a blank field, or an operator typed halfway ("from:").
    public var isEmpty: Bool { self == MailQuery() }
    /// Words to look for, beyond flags, dates and places: words, phrases, sender, recipient or subject.
    public var hasText: Bool { !(words.isEmpty && phrases.isEmpty && from.isEmpty && to.isEmpty && subject.isEmpty) }
    /// The words and phrases a message's text must hold, in the order typed.
    public var terms: [String] { words + phrases }

    /// The earliest moment a message may have: after:'s start, or newer_than: counted back from `now`.
    public func earliest(now: Date) -> Date? {
        let since = newerThanDays.map { now.addingTimeInterval(-Double($0) * 86_400) }
        return [after?.start, since].compactMap { $0 }.max()
    }
    /// The first moment left out: before:'s start.
    public var latest: Date? { before?.start }

    // MARK: Matching

    /// True when one message of the thread meets every message-level term (Gmail's way: from:, to:, subject:, dates, words and
    /// sent-ness are all about the same message) and the thread meets the rest. `inInbox` is nil when that is not known, and
    /// then in:inbox and -in:inbox are not checked. `alsoText` is extra text a word may be found in (a brief, an account name).
    /// `labelNamesByID` maps provider label IDs on this account to display names for `label:` / `-label:` matching.
    public func matches(
        _ thread: MailThread,
        inInbox: Bool?,
        now: Date,
        alsoText: String = "",
        labelNamesByID: [String: String] = [:]
    ) -> Bool {
        guard unsupported.isEmpty, !isEmpty else { return false }
        if let unread, thread.isUnread != unread { return false }
        if starred && !thread.isStarred { return false }
        if important && !thread.isImportant { return false }
        if hasAttachment && !thread.hasAttachments { return false }
        if !labels.isEmpty {
            let hasAllLabels = labels.allSatisfy { needle in
                thread.labelIDs.contains { Self.labelMatches(id: $0, name: labelNamesByID[$0], needle: needle) }
            }
            if !hasAllLabels { return false }
        }
        if !excludedLabels.isEmpty {
            let hasExcludedLabel = excludedLabels.contains { needle in
                thread.labelIDs.contains { Self.labelMatches(id: $0, name: labelNamesByID[$0], needle: needle) }
            }
            if hasExcludedLabel { return false }
        }
        if let inInbox {
            if inBoxes.contains(.inbox) && !inInbox { return false }
            if inBoxes.contains(.archive) && inInbox { return false }
            if notInBoxes.contains(.inbox) && inInbox { return false }
            if notInBoxes.contains(.archive) && !inInbox { return false }
        }
        // This Mac keeps no drafts, spam or bin.
        if !inBoxes.isDisjoint(with: [.drafts, .spam, .trash]) { return false }
        let earliest = earliest(now: now), latest = latest
        return thread.messages.contains { message in
            if inBoxes.contains(.sent) && !message.isFromMe { return false }
            if notInBoxes.contains(.sent) && message.isFromMe { return false }
            if let earliest, message.date < earliest { return false }
            if let latest, message.date >= latest { return false }
            if !from.allSatisfy({ Self.found($0, in: Self.text(message.from)) }) { return false }
            let recipients = (message.to + message.cc).map(Self.text).joined(separator: " ")
            if !to.allSatisfy({ Self.found($0, in: recipients) }) { return false }
            let subjectText = message.subject.isEmpty ? thread.subject : message.subject
            if !subject.allSatisfy({ Self.found($0, in: subjectText) }) { return false }
            guard !terms.isEmpty || !excluded.isEmpty else { return true }
            let fields = Self.fields(message, thread: thread) + [alsoText]
            return terms.allSatisfy { term in fields.contains { Self.found(term, in: $0) } }
                && !excluded.contains { term in fields.contains { Self.found(term, in: $0) } }
        }
    }

    /// Case and accents don't matter: "cafe" finds "Café".
    public static func found(_ needle: String, in haystack: String) -> Bool {
        foundPlain(needle, in: haystack) ?? (haystack.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil)
    }

    /// The answer when plain bytes are enough to know it, many times quicker than Foundation: a plain English word in plain
    /// English text. Nil when accents or other scripts could change the answer, and Foundation has to look.
    private static func foundPlain(_ needle: String, in haystack: String) -> Bool? {
        func lower(_ byte: UInt8) -> UInt8 { byte >= 0x41 && byte <= 0x5A ? byte | 0x20 : byte }
        let word = needle.utf8.map(lower)
        guard let first = word.first, word.allSatisfy({ $0 >= 0x20 && $0 < 0x7F }) else { return nil }
        let answer = haystack.utf8.withContiguousStorageIfAvailable { text -> Bool? in
            var isPlain = true
            for start in text.indices {
                let byte = text[start]
                if byte >= 0x80 { isPlain = false; continue }
                guard lower(byte) == first, start + word.count <= text.count else { continue }
                var length = 1
                while length < word.count, lower(text[start + length]) == word[length] { length += 1 }
                // An accent written as its own character may follow: Foundation decides then.
                if length == word.count, start + length == text.count || text[start + length] < 0x80 { return true }
            }
            return isPlain ? false : nil
        }
        return answer ?? nil
    }

    private static func normalizeLabelToken(_ raw: String) -> String {
        raw.replacingOccurrences(of: " ", with: "-").replacingOccurrences(of: "/", with: "-")
    }

    private static func labelMatches(id: String, name: String?, needle: String) -> Bool {
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        if id.caseInsensitiveCompare(needle) == .orderedSame { return true }
        let normNeedle = normalizeLabelToken(needle)
        if normalizeLabelToken(id).compare(normNeedle, options: options) == .orderedSame { return true }
        guard let name, !name.isEmpty else { return false }
        if name.compare(needle, options: options) == .orderedSame { return true }
        return normalizeLabelToken(name).compare(normNeedle, options: options) == .orderedSame
    }

    private static func text(_ address: MailAddress) -> String { "\(address.name ?? "") \(address.email)" }

    /// Everything a word may be found in: who, the subject, the text, and the names of files.
    private static func fields(_ message: MailMessage, thread: MailThread) -> [String] {
        [text(message.from)] + (message.to + message.cc).map(text) + [message.subject.isEmpty ? thread.subject : message.subject,
         message.snippet, message.bodyText] + message.attachments.map(\.name)
    }
}
