// Parses a model's brief and checks every field in Swift: deadlines and events must be quoted from the thread and be the day and time the quote names, text is cleaned and clamped. Shared by the Claude and on-device engines.
import Foundation
import WoozyMailCore

/// The brief fields that survived validation. Nil from `BriefValidator.validate` means the answer was unusable.
package struct ValidatedBrief: Equatable {
    package var kind: BriefKind
    package var ask: String
    package var want: String
    package var deadline: BriefDeadline?
    package var directions: [String]
    package var task: SuggestedTask
    package var event: BriefEvent?
    package var label: BriefLabel?
    package var importance: BriefImportance?
    package var suggestedLabels: [SuggestedLabel] = []
}

enum Text {
    /// Lowercase letters and digits only, so quotes match whatever the spacing, case or punctuation. Like model_step.py's `squash`.
    static func squash(_ text: String) -> String {
        String(String.UnicodeScalarView(text.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }))
    }

    static func words(_ text: String) -> [Substring] { text.split(whereSeparator: { $0.isWhitespace }) }

    static func regex(_ pattern: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }

    static func replace(_ regex: NSRegularExpression, in text: String, with template: String) -> String {
        regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
    }

    static func matches(_ regex: NSRegularExpression, _ text: String) -> Bool {
        regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    private static let tags = regex(#"<[^>\n]{0,200}>"#)
    private static let markup = regex(#"\*\*|__|`+|^#+\s*|^>\s*|^[-*•]\s+"#)
    static let spaces = regex(#"\s+"#)

    /// One plain line: no line breaks, tags, markdown or wrapping quotes.
    static func plainLine(_ value: Any?) -> String {
        guard var text = value as? String else { return "" }
        text = replace(tags, in: text, with: " ")
        text = text.split(whereSeparator: \.isNewline)
            .map { replace(markup, in: String($0).trimmingCharacters(in: .whitespaces), with: "") }
            .joined(separator: " ")
        text = replace(spaces, in: text, with: " ").trimmingCharacters(in: .whitespaces)
        return stripWrappingQuotes(text)
    }

    static func stripWrappingQuotes(_ text: String) -> String {
        let pairs: [(Character, Character)] = [("\"", "\""), ("'", "'"), ("\u{201C}", "\u{201D}"), ("\u{2018}", "\u{2019}")]
        var text = text
        while text.count >= 2, let first = text.first, let last = text.last,
              pairs.contains(where: { $0.0 == first && $0.1 == last }) {
            text = String(text.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
        }
        return text
    }

    /// Cuts at a word boundary to at most `words` words and `characters` characters, marking the cut with an ellipsis.
    static func clamp(_ text: String, words maxWords: Int, characters: Int) -> String {
        var parts = words(text)
        var cut = false
        if parts.count > maxWords { parts = Array(parts.prefix(maxWords)); cut = true }
        var result = parts.joined(separator: " ")
        while result.count > characters, parts.count > 1 {
            parts.removeLast(); cut = true
            result = parts.joined(separator: " ")
        }
        if result.count > characters { result = String(result.prefix(characters)); cut = true }
        if cut {
            result = result.trimmingCharacters(in: CharacterSet(charactersIn: " ,;:-")) + "…"
        }
        return result
    }
}

package enum BriefValidator {
    static let maxAskWords = 14
    static let maxAskCharacters = 120
    static let maxWantCharacters = 320
    static let maxDirections = 3
    static let maxDirectionWords = 8
    static let maxDirectionCharacters = 60
    static let maxQuoteWords = 20
    static let maxQuoteCharacters = 160
    static let minQuoteCharacters = 3
    /// About 18 months.
    static let maxDaysAhead = 548

    static let greeting = Text.regex(#"^(?:hi|hey|hello|hiya|dear|thanks|thank you|cheers|good (?:morning|afternoon|evening))\b"#)
    static let dayPattern = Text.regex(#"^\d{4}-\d{2}-\d{2}$"#)
    static let timePattern = Text.regex(#"^([01]?\d|2[0-3]):([0-5]\d)$"#)

    /// The best JSON object in the model's text, ignoring `<think>` blocks, ANSI codes, code fences, or chatter with braces around it.
    package static func jsonObject(in text: String) -> [String: Any]? {
        let objects = JSONObjectExtractor.extractAll(from: text, repair: true)
        if let briefLike = objects.first(where: { $0["kind"] != nil && $0["ask"] != nil }) {
            return briefLike
        }
        if let eventLike = objects.first(where: { $0["title"] != nil && $0["quote"] != nil }) {
            return eventLike
        }
        return objects.first
    }

    package static func validate(
        _ text: String,
        payload: ThreadPayload,
        today: Date,
        repairDates: Bool = false,
        allowedLabelIDs: Set<String> = []
    ) -> ValidatedBrief? {
        guard let object = jsonObject(in: text) else { return nil }
        return validate(object, payload: payload, today: today, repairDates: repairDates, allowedLabelIDs: allowedLabelIDs)
    }

    /// `repairDates` is for a small model that finds the right words but adds up dates badly: when the date or time it gives is
    /// not what its quote says, the day and time the quoted words themselves name are used instead. The quote must still be in
    /// the thread and name a day; nothing is ever taken from the model's arithmetic alone.
    package static func validate(
        _ object: [String: Any],
        payload: ThreadPayload,
        today: Date,
        repairDates: Bool = false,
        allowedLabelIDs: Set<String> = []
    ) -> ValidatedBrief? {
        guard let kind = kind(object["kind"]) else { return nil }

        let ask = Text.clamp(Text.plainLine(object["ask"]), words: maxAskWords, characters: maxAskCharacters)
        guard !ask.isEmpty else { return nil }

        var want = Text.clamp(Text.plainLine(object["want"]), words: 60, characters: maxWantCharacters)
        if want.isEmpty {
            guard kind == .fyi else { return nil }
            want = "Nothing to reply to."
        }

        let task: SuggestedTask
        if let taskObject = object["task"] as? [String: Any] {
            let title = Text.clamp(Text.plainLine(taskObject["title"]), words: 16, characters: 100)
            if !title.isEmpty {
                let projectText = Text.clamp(Text.plainLine(taskObject["project"]), words: 5, characters: 40)
                let priority = (taskObject["priority"] as? String).flatMap { TaskPriority(rawValue: $0.lowercased()) } ?? .medium
                task = SuggestedTask(title: title, project: projectText.isEmpty ? nil : projectText, priority: priority)
            } else if kind == .fyi {
                task = SuggestedTask(title: ask, project: nil, priority: .low)
            } else {
                return nil
            }
        } else if kind == .fyi {
            task = SuggestedTask(title: ask, project: nil, priority: .low)
        } else {
            return nil
        }

        let label = (object["label"] as? String).flatMap { BriefLabel(rawValue: $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) }
        let importance = (object["importance"] as? String).flatMap { BriefImportance(rawValue: $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) }
        // Deterministic guardrail: a low-importance promotional email never requires a human reply.
        let effectiveKind: BriefKind = (label == .promo && importance == .low) ? .fyi : kind

        return ValidatedBrief(
            kind: effectiveKind,
            ask: ask,
            want: want,
            deadline: deadline(object["deadline"], payload: payload, today: today, repair: repairDates),
            directions: effectiveKind == .fyi ? [] : directions(object["directions"]),
            task: task,
            event: event(object["event"], payload: payload, today: today, repair: repairDates),
            label: label,
            importance: importance,
            suggestedLabels: suggestedLabels(object["suggested_labels"], allowedLabelIDs: allowedLabelIDs)
        )
    }

    /// Extracts a finite floating-point number from untyped JSON without treating JSON booleans as 0/1 on Windows/Linux.
    package static func jsonNumber(_ value: Any?) -> Double? {
        guard let value else { return nil }
        #if canImport(ObjectiveC)
        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return nil }
            let d = number.doubleValue
            return d.isFinite ? d : nil
        }
        return nil
        #else
        if type(of: value) == Bool.self { return nil }
        if type(of: value) == Double.self, let d = value as? Double { return d.isFinite ? d : nil }
        if type(of: value) == Int.self, let i = value as? Int { return Double(i) }
        if type(of: value) == Int64.self, let i = value as? Int64 { return Double(i) }
        if let number = value as? NSNumber {
            let typeCode = String(cString: number.objCType)
            if typeCode == "B" || typeCode == "c" { return nil }
            let d = number.doubleValue
            return d.isFinite ? d : nil
        }
        return nil
        #endif
    }

    /// Parses optional `suggested_labels` from a model's JSON and enforces `MailLabelAI.sanitizeSuggestions`.
    static func suggestedLabels(_ value: Any?, allowedLabelIDs: Set<String>) -> [SuggestedLabel] {
        guard !allowedLabelIDs.isEmpty, let list = value as? [Any] else { return [] }
        var raw: [SuggestedLabel] = []
        for element in list {
            guard let item = element as? [String: Any] else { continue }
            guard let id = (item["id"] as? String)
                ?? (item["labelId"] as? String)
                ?? (item["label_id"] as? String) else { continue }
            guard let confidence = jsonNumber(item["confidence"]) else { continue }
            raw.append(SuggestedLabel(labelID: id, confidence: confidence, autoApplied: false))
        }
        return MailLabelAI.sanitizeSuggestions(raw, allowedIDs: allowedLabelIDs)
    }

    /// An event only when it has a title and its day stands up exactly as a deadline's must: quoted from the thread, in words
    /// that name that day. Its place is kept only when the thread says it. An event already past is dropped.
    package static func event(_ value: Any?, payload: ThreadPayload, today: Date, repair: Bool = false) -> BriefEvent? {
        guard let object = value as? [String: Any] else { return nil }
        let title = Text.clamp(Text.plainLine(object["title"]), words: 12, characters: 80)
        let squashedHaystack = payload.squashedHaystack
        guard !title.isEmpty,
              let when = stated(object, haystack: payload.haystack, squashedHaystack: squashedHaystack, today: today, repair: repair, timeAnywhere: true, written: { squashed in
                  (payload.entries.last(where: { $0.squashedText.contains(squashed) })?.message
                      ?? payload.entries.last(where: { !$0.message.isFromMe })?.message
                      ?? payload.entries.last?.message)?.date
              }),
              when.date >= LocalTime.dayString(today) else { return nil }
        let place = Text.clamp(Text.plainLine(object["place"]), words: 12, characters: 80)
        return BriefEvent(title: title, date: when.date, time: when.time, endTime: when.time == nil ? nil : when.end,
                          place: !place.isEmpty && squashedHaystack.contains(Text.squash(place)) ? place : nil, quote: when.quote)
    }

    /// The event a fetched page states, checked the same way against the page's own words. `today` stands in for when the
    /// words were written, since a page carries no date of its own.
    package static func pageEvent(_ object: [String: Any], page: EventPage, today: Date) -> BriefEvent? {
        let title = Text.clamp(Text.plainLine(object["title"]), words: 12, characters: 80)
        let words = page.title + "\n" + page.text
        let squashedWords = Text.squash(words)
        guard !title.isEmpty,
              let when = stated(object, haystack: words, squashedHaystack: squashedWords, today: today, repair: true, timeAnywhere: true, written: { _ in today }),
              when.date >= LocalTime.dayString(today) else { return nil }
        let place = Text.clamp(Text.plainLine(object["place"]), words: 12, characters: 80)
        return BriefEvent(title: title, date: when.date, time: when.time, endTime: when.time == nil ? nil : when.end,
                          place: !place.isEmpty && squashedWords.contains(Text.squash(place)) ? place : nil, quote: when.quote, source: page.url)
    }

    static func kind(_ value: Any?) -> BriefKind? {
        guard let raw = value as? String else { return nil }
        switch Text.squash(raw) {
        case "needsyou": return .needsYou
        case "fyi": return .fyi
        default: return nil
        }
    }

    /// Short labels only. Anything that reads like reply text (long, several lines, or opening with a greeting) is dropped.
    static func directions(_ value: Any?) -> [String] {
        guard let list = value as? [Any] else { return [] }
        var seen = Set<String>()
        var kept: [String] = []
        for case let raw as String in list {
            if raw.contains(where: \.isNewline) { continue }
            let label = Text.plainLine(raw)
            guard !label.isEmpty,
                  Text.words(label).count <= maxDirectionWords,
                  label.count <= maxDirectionCharacters,
                  !Text.matches(greeting, label) else { continue }
            let key = Text.squash(label)
            guard !key.isEmpty, seen.insert(key).inserted else { continue }
            kept.append(label)
            if kept.count == maxDirections { break }
        }
        return kept
    }

    /// A deadline only when its quote is in the thread, names a day, the date is the day those words name (`QuoteDates`), and it is
    /// real and sane. The time is kept only when the quote names that same time. Otherwise nil, never a guess.
    /// Stricter than model_step.py, which only asks that the quote contain a digit or a date word.
    static func deadline(_ value: Any?, payload: ThreadPayload, today: Date, repair: Bool = false) -> BriefDeadline? {
        guard let when = stated(value, haystack: payload.haystack, squashedHaystack: payload.squashedHaystack, today: today, repair: repair, timeAnywhere: false, written: { squashed in
            // The message that holds the quote is when the date was written.
            (payload.entries.last(where: { $0.squashedText.contains(squashed) })?.message
                ?? payload.entries.last(where: { !$0.message.isFromMe })?.message
                ?? payload.entries.last?.message)?.date
        }) else { return nil }
        return BriefDeadline(date: when.date, time: when.time, quote: when.quote)
    }

    /// A day, and perhaps a time, that some text really states.
    struct Stated {
        var date: String
        var time: String?
        /// A later time on the same day, for an event's end.
        var end: String?
        var quote: String
    }

    /// The one place a date gets in. `value` holds "date", "time", "end_time" and "quote". The quote must be in `haystack` and
    /// name a day, and the date must be the day those words name, read from `written` (given the squashed quote, it returns
    /// when the words were written). With `repair`, a wrong or missing date or time is replaced by what the quote itself names;
    /// without it the answer is dropped. `timeAnywhere` also accepts a time the haystack states outside the quote.
    static func stated(_ value: Any?, haystack: String, squashedHaystack: String? = nil, today: Date, repair: Bool, timeAnywhere: Bool, written: (String) -> Date?) -> Stated? {
        guard let object = value as? [String: Any], let rawQuote = object["quote"] as? String else { return nil }
        let quote = Text.replace(Text.spaces, in: rawQuote, with: " ").trimmingCharacters(in: .whitespaces)
        let squashed = Text.squash(quote)
        let said = QuoteDates(quote)
        guard squashed.count >= minQuoteCharacters,
              quote.count <= maxQuoteCharacters,
              Text.words(quote).count <= maxQuoteWords,
              said.namesDay,
              (squashedHaystack ?? Text.squash(haystack)).contains(squashed) else { return nil }

        let calendar = LocalTime.calendar
        let writtenOn = written(squashed) ?? today
        let writtenStart = calendar.startOfDay(for: writtenOn)
        let earliest = calendar.date(byAdding: .day, value: -1, to: writtenStart)
        guard let latest = calendar.date(byAdding: .day, value: maxDaysAhead, to: calendar.startOfDay(for: today)) else { return nil }
        // "Friday", "tomorrow" and "4 December" must be the date given: a model that misreads, or is talked into a date, is caught.
        func stands(_ date: Date, offset: Int? = nil) -> Bool {
            // A day well before the words were written is a misread.
            if let earliest, date < earliest { return false }
            return date <= latest && said.agrees(with: date, writtenStart: writtenStart, calendar: calendar, offset: offset)
        }

        var day: String?
        if let given = (object["date"] as? String)?.trimmingCharacters(in: .whitespaces),
           Text.matches(dayPattern, given),
           let date = LocalTime.date(fromDay: given),
           LocalTime.dayString(date) == given,  // Calendar rolls 2026-02-31 into March; a real day round-trips.
           stands(date) {
            day = given
        } else if repair, said.canBeSatisfied {
            // The first day from when the words were written that is what they say.
            for offset in 0...maxDaysAhead {
                guard let candidate = calendar.date(byAdding: .day, value: offset, to: writtenStart), candidate <= latest else { break }
                if stands(candidate, offset: offset) {
                    let parts = calendar.dateComponents([.year, .month, .day], from: candidate)
                    day = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
                    break
                }
            }
        }
        guard let day else { return nil }

        let known = timeAnywhere ? said.times.union(QuoteDates.times(in: haystack)) : said.times
        let quoted = said.times.sorted()
        // A time the words don't state ("by Friday" with 17:00) is dropped; the date stands.
        var time = clock(object["time"]).flatMap { known.contains($0) ? $0 : nil }
        if time == nil, repair { time = quoted.first }
        var end = clock(object["end_time"]).flatMap { known.contains($0) ? $0 : nil }
        if end == nil, repair, quoted.count == 2 { end = quoted.last }
        if let start = time, let finish = end, finish <= start { end = nil }
        return Stated(date: day, time: time, end: time == nil ? nil : end, quote: quote)
    }

    /// "9:30" or "09:30" as "09:30"; anything else nil.
    static func clock(_ value: Any?) -> String? {
        guard let raw = (value as? String)?.trimmingCharacters(in: .whitespaces),
              let match = timePattern.firstMatch(in: raw, range: NSRange(raw.startIndex..., in: raw)),
              let hours = Range(match.range(at: 1), in: raw).flatMap({ Int(raw[$0]) }),
              let minutes = Range(match.range(at: 2), in: raw).flatMap({ Int(raw[$0]) }) else { return nil }
        return String(format: "%02d:%02d", hours, minutes)
    }
}
