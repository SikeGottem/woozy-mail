// One display-text pass over what the panel is about to print: curled quotes and bound dates. It works on copies, so stored data is never touched.
import Foundation

extension String {
    /// Curled apostrophes and quotes, leaving alone anything that isn't prose: URLs, code in backticks, and feet-and-inches primes.
    public var curled: String {
        guard contains("'") || contains("\"") else { return self }
        let characters = Array(self)
        var out = ""
        out.reserveCapacity(utf8.count)
        var inCode = false
        var index = 0
        while index < characters.count {
            let character = characters[index]
            if character == "`" { inCode.toggle() }
            // A URL or a path runs to the next space, untouched.
            if !inCode, characters[index...].starts(with: "://"), let space = characters[index...].firstIndex(where: \.isWhitespace) {
                out += String(characters[index..<space])
                index = space
                continue
            }
            guard !inCode, character == "'" || character == "\"" else {
                out.append(character)
                index += 1
                continue
            }
            let before = index > 0 ? characters[index - 1] : nil
            let after = index + 1 < characters.count ? characters[index + 1] : nil
            if before?.isNumber == true, !(after?.isLetter ?? false) {
                // 5'11" and 12" stay primes, and they're not quotes.
                out.append(character)
            } else if character == "'" {
                out.append(Self.opensQuote(before: before, after: after, rest: characters[(index + 1)...]) ? "\u{2018}" : "\u{2019}")
            } else {
                out.append(Self.opensQuote(before: before, after: after, rest: []) ? "\u{201C}" : "\u{201D}")
            }
            index += 1
        }
        return out
    }

    private static func opensQuote(before: Character?, after: Character?, rest: ArraySlice<Character>) -> Bool {
        guard let after, !after.isWhitespace else { return false }
        // '90s is an apostrophe, whatever comes before it.
        if rest.prefix(3).count == 3, rest.prefix(2).allSatisfy(\.isNumber), rest.dropFirst(2).first == "s" { return false }
        guard let before else { return true }
        return before.isWhitespace || "([{\u{2014}\u{2013}-/\u{201C}\u{2018}".contains(before)
    }

    /// Binds a date or a time to itself, so a wrapped reason never leaves "6" at the end of one line and "Nov" on the next.
    public var boundDates: String {
        guard rangeOfCharacter(from: .decimalDigits) != nil else { return self }
        var out = self
        let months = "Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Sept|Oct|Nov|Dec|January|February|March|April|June|July|August|September|October|November|December"
        let days = "Mon|Tue|Tues|Wed|Thu|Thur|Thurs|Fri|Sat|Sun|Monday|Tuesday|Wednesday|Thursday|Friday|Saturday|Sunday"
        // Longest first in each pattern's alternatives comes from the \b either side.
        for pattern in ["\\b(\\d{1,2}) (?=(?:\(months))\\b)", "\\b((?:\(days))) (?=\\d{1,2}\\b)", "\\b(\\d{1,2}(?::\\d{2})?) (?=(?:am|pm|AM|PM)\\b)", "\\b((?:\(months))) (?=\\d{1,2}\\b)"] {
            out = out.replacingOccurrences(of: pattern, with: "$1\u{00A0}", options: .regularExpression)
        }
        return out
    }

    /// Binds a number to the word it counts, so a card never ends a line on "wheel 5" with "times" on the next.
    var boundCounts: String {
        guard rangeOfCharacter(from: .decimalDigits) != nil else { return self }
        return replacingOccurrences(of: "(?<=\\s)(\\d+) (?=\\p{L})", with: "$1\u{00A0}", options: .regularExpression)
    }

    /// Reason text: curled and bound.
    var reasonText: String { curled.boundDates }
}

/// A date printed with its time stays whole, so a header breaks before it. When that would leave a short first line, it may break after its comma instead.
/// Greedy, like the text layout it stands in for. Returns the text unchanged whenever nothing is gained.
public func relaxingDateBreak(_ text: String, width: CGFloat, shortLine: CGFloat = 0.6, measure: (String) -> CGFloat) -> String {
    let bound = ",\u{00A0}"
    guard text.contains(bound), measure(text) > width else { return text }
    let relaxed = text.replacingOccurrences(of: bound, with: ", ")
    func firstLine(_ candidate: String) -> CGFloat {
        var line = ""
        for word in candidate.split(separator: " ", omittingEmptySubsequences: true) {
            let next = line.isEmpty ? String(word) : "\(line) \(word)"
            if measure(next) > width { break }
            line = next
        }
        return measure(line)
    }
    return firstLine(text) < width * shortLine && firstLine(relaxed) > firstLine(text) ? relaxed : text
}

/// Cuts a why-line down to the lines it's allowed. A plain name goes first, because it's the least useful thing there, then words from the end of its
/// sentence. A link stays, because it's the way to the source.
public func fitWhyLine(_ why: WhyLine, maxLines: Int, lineCount: (String) -> Int) -> WhyLine {
    guard lineCount(why.text) > maxLines else { return why }
    var fitted = why
    if fitted.originURL == nil, fitted.origin != nil {
        fitted.origin = nil
        if lineCount(fitted.text) <= maxLines { return fitted }
    }
    guard let last = fitted.facts.last else { return fitted }
    var words = stripCut(last).split(separator: " ", omittingEmptySubsequences: true).map(String.init)
    while words.count > 1 {
        words.removeLast()
        let kept = steppingBackPastWeakEnd(words.joined(separator: " "))
        fitted.facts[fitted.facts.count - 1] = kept + "\u{2026}"
        if lineCount(fitted.text) <= maxLines { return fitted }
        words = kept.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
    }
    return fitted
}

private func stripCut(_ text: String) -> String {
    text.hasSuffix("\u{2026}") ? String(text.dropLast()) : text
}

/// Evidence for a question, in at most this many lines, as one paragraph. Its last sentence is usually the hedge ("Body not read"), so that stays whole
/// and the words before it give way. Only when it can't fit by itself does the whole thing cut from the end.
public func fitParagraph(_ text: String, maxLines: Int, lineCount: (String) -> Int) -> String {
    guard lineCount(text) > maxLines else { return text }
    let ellipsis = "\u{2026}"
    func cutToFit(_ head: String, then tail: String) -> String? {
        var words = head.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        while !words.isEmpty {
            let kept = steppingBackPastWeakEnd(words.joined(separator: " "))
            let candidate = closingOpenQuote(trimmingSentenceEnd(kept) + ellipsis) + tail
            if lineCount(candidate) <= maxLines { return candidate }
            words = kept.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            words.removeLast()
        }
        return nil
    }
    if let split = lastSentenceStart(text) {
        let head = String(text[..<split]).trimmingCharacters(in: .whitespaces)
        let tail = " " + String(text[split...])
        if !head.isEmpty, let fitted = cutToFit(head, then: tail) { return fitted }
    }
    return cutToFit(text, then: "") ?? text
}

private func trimmingSentenceEnd(_ text: String) -> String {
    var trimmed = text
    while let last = trimmed.last, ".,;:".contains(last) { trimmed.removeLast() }
    return trimmed
}

/// A cut inside a quote still closes it, so the words can't read as running on forever.
private func closingOpenQuote(_ text: String) -> String {
    for (open, close) in [("\u{2018}", "\u{2019}"), ("\u{201C}", "\u{201D}")] {
        if let start = text.range(of: open, options: .backwards), text[start.upperBound...].range(of: close) == nil { return text + close }
    }
    return text
}

/// Where the last sentence starts, if there's more than one. Only a stop followed by a space and a capital counts, so "Sun 1 Nov, 11:55 pm" and "e.g." don't.
private func lastSentenceStart(_ text: String) -> String.Index? {
    var found: String.Index?
    var index = text.startIndex
    while index < text.endIndex {
        let next = text.index(after: index)
        if ".!?".contains(text[index]) || (text[index] == "\u{2019}" && index > text.startIndex && ".!?".contains(text[text.index(before: index)])) {
            if next < text.endIndex, text[next] == " " {
                let start = text.index(after: next)
                if start < text.endIndex, text[start].isUppercase || text[start].isNumber { found = start }
            }
        }
        index = next
    }
    return found
}

extension WhyLine {
    var forDisplay: WhyLine { WhyLine(facts: facts.map(\.reasonText), origin: origin?.curled, originURL: originURL) }
}

extension TodoTask {
    var forDisplay: TodoTask {
        TodoTask(id: id, title: title.curled, section: section, status: status, priority: priority, dueDate: dueDate, dueTime: dueTime,
                 estimatedMinutes: estimatedMinutes, blockedReason: blockedReason?.reasonText, projectName: projectName, context: context,
                 taskDescription: taskDescription, originSender: originSender?.curled, originURL: originURL,
                 recurring: recurring, startedAt: startedAt, parentID: parentID)
    }
}

extension Suggestion {
    var forDisplay: Suggestion {
        Suggestion(id: id, title: title.curled, origin: origin.curled, isMaybe: isMaybe, priority: priority, reason: reason.reasonText, url: url,
                   dueDate: dueDate, project: project, isQuestion: isQuestion, occurredAt: occurredAt, aboutTaskIDs: aboutTaskIDs)
    }
}

extension PanelContent {
    /// The same content, ready to print. Nothing is written from here on: writes go by id, and the snapshot behind this keeps the stored words.
    var forDisplay: PanelContent {
        var content = self
        content.nextUp = nextUp.map { NextUpLines(line1: $0.line1.curled, trailing: $0.trailing, line2: $0.line2?.curled, alsoOn: $0.alsoOn?.curled) }
        content.confirmations = confirmations.map { ConfirmationCard(id: $0.id, summary: $0.summary.reasonText) }
        content.attention = attention.map { card in
            var shown = card
            shown.text = card.text.reasonText.boundCounts
            shown.note = card.note?.curled
            return shown
        }
        content.today = today.map { row in
            var shown = row
            shown.task = row.task.forDisplay
            shown.why = row.why?.forDisplay
            shown.looksDone = row.looksDone?.reasonText
            return shown
        }
        content.picks = picks.map { pick in
            var shown = pick
            shown.title = pick.title.curled
            shown.why = pick.why?.forDisplay
            return shown
        }
        content.dueSoon = dueSoon.map { row in
            var shown = row
            shown.title = row.title.curled
            shown.why = row.why?.forDisplay
            return shown
        }
        content.dueNotes = dueNotes.map(\.reasonText)
        content.moodleNote = moodleNote?.reasonText
        content.questionTasks = questionTasks.mapValues { $0.map(\.curled) }
        content.toConfirm = toConfirm.map { ConfirmRow(deadlineID: $0.deadlineID, title: $0.title.curled, detail: $0.detail, day: $0.day) }
        content.suggestions = suggestions.map(\.forDisplay)
        content.waiting = waiting.map(\.forDisplay)
        content.later = later.map(\.forDisplay)
        content.laterWhy = laterWhy.mapValues(\.forDisplay)
        content.currentEventTitle = currentEventTitle?.curled
        content.soonEventTitle = soonEventTitle?.curled
        content.suggestedItem = suggestedItem?.curled
        content.intakeStatus = intakeStatus.map(\.curled)
        content.repoIssues = repoIssues.map { RepoIssue(repository: $0.repository, number: $0.number, title: $0.title.curled, url: $0.url) }
        return content
    }
}
