// Turns Claude's draft output into a plain reply body and rejects drafts with blanks to fill or dates and numbers the thread never gave.
import Foundation

package enum DraftCleanup {
    package enum Problem: Equatable {
        case empty
        case placeholder(String)
        case unsupported(String)
    }

    private static let fence = Text.regex(#"^\s*```[A-Za-z0-9_-]*\s*\n?|\n?\s*```\s*$"#)
    private static let subjectLine = Text.regex(#"^\s*subject\s*:[^\n]*\n+"#)
    private static let bold = Text.regex(#"\*\*|__"#)
    private static let heading = try! NSRegularExpression(pattern: #"^#{1,6}\s+"#, options: [.anchorsMatchLines])
    private static let manyBlankLines = Text.regex(#"\n{3,}"#)
    private static let placeholder = Text.regex(
        #"\[[^\]\n]{1,40}\]|\{\{[^}\n]{0,40}\}\}|<\s*(?:first\s+|last\s+|full\s+)?(?:name|date|time|recipient|sender|company)\s*>"#)
    private static let digitRun = Text.regex(#"\d+"#)
    private static let wordPattern = Text.regex(#"[A-Za-z]+"#)

    /// Plain text only: no code fence, no wrapping quotes, no subject line, no markdown emphasis or headings.
    package static func clean(_ raw: String) -> String {
        var text = raw.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        text = Text.replace(fence, in: text, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        text = Text.stripWrappingQuotes(text)
        text = Text.replace(subjectLine, in: text, with: "")
        text = Text.replace(bold, in: text, with: "")
        text = Text.replace(heading, in: text, with: "")
        text = Text.replace(manyBlankLines, in: text, with: "\n\n")
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Why a cleaned draft cannot be shown, or nil when it can. `sources` is the thread text plus the user's direction.
    package static func problem(in draft: String, sources: String) -> Problem? {
        if draft.isEmpty { return .empty }
        if let match = placeholder.firstMatch(in: draft, range: NSRange(draft.startIndex..., in: draft)),
           let range = Range(match.range, in: draft) {
            return .placeholder(String(draft[range]))
        }
        let known = Set(runs(of: digitRun, in: sources))
        if let invented = runs(of: digitRun, in: draft).first(where: { !known.contains($0) }) {
            return .unsupported(invented)
        }
        let knownDays = Set(runs(of: wordPattern, in: sources).compactMap(dayOrMonth(abbreviationsToo: true)))
        for word in runs(of: wordPattern, in: draft) {
            if let canonical = dayOrMonth(abbreviationsToo: false)(word), !knownDays.contains(canonical) {
                return .unsupported(word)
            }
        }
        return nil
    }

    private static func runs(of regex: NSRegularExpression, in text: String) -> [String] {
        regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
            .compactMap { Range($0.range, in: text).map { String(text[$0]) } }
    }

    private static let weekdays = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]
    private static let months = ["january", "february", "march", "april", "may", "june", "july", "august",
                                 "september", "october", "november", "december"]

    /// A weekday, month or "tomorrow"/"tonight" in canonical form. In a draft only full names count ("may" is too often a verb);
    /// in the sources the usual short forms ("Fri", "Dec") count too.
    private static func dayOrMonth(abbreviationsToo: Bool) -> (String) -> String? {
        { word in
            let lower = word.lowercased()
            if lower == "tomorrow" || lower == "tonight" { return lower }
            for name in weekdays + months where name != "may" || abbreviationsToo {
                if lower == name { return name }
                if abbreviationsToo, lower.count >= 3, name.hasPrefix(lower),
                   ["mon", "tue", "tues", "wed", "weds", "thu", "thur", "thurs", "fri", "sat", "sun",
                    "jan", "feb", "mar", "apr", "jun", "jul", "aug", "sep", "sept", "oct", "nov", "dec"].contains(lower) {
                    return name
                }
            }
            return nil
        }
    }
}
