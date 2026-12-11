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
        let knownDays = Set(runs(of: wordPattern, in: sources).compactMap { Self.allDayOrMonth[$0.lowercased()] })
        for word in runs(of: wordPattern, in: draft) {
            if let canonical = Self.fullDayOrMonth[word.lowercased()], !knownDays.contains(canonical) {
                return .unsupported(word)
            }
        }
        return nil
    }

    private static func runs(of regex: NSRegularExpression, in text: String) -> [String] {
        regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
            .compactMap { Range($0.range, in: text).map { String(text[$0]) } }
    }

    /// Full weekdays, months (excluding "may", which is too often a verb) and "tomorrow"/"tonight", for checking drafts.
    private static let fullDayOrMonth: [String: String] = [
        "tomorrow": "tomorrow", "tonight": "tonight",
        "monday": "monday", "tuesday": "tuesday", "wednesday": "wednesday", "thursday": "thursday",
        "friday": "friday", "saturday": "saturday", "sunday": "sunday",
        "january": "january", "february": "february", "march": "march", "april": "april",
        "june": "june", "july": "july", "august": "august", "september": "september",
        "october": "october", "november": "november", "december": "december",
    ]

    /// Full names (including "may") plus common short forms ("Fri", "Dec"), for reading what the sources allow.
    private static let allDayOrMonth: [String: String] = {
        var map = fullDayOrMonth
        map["may"] = "may"
        let abbreviations: [(String, String)] = [
            ("mon", "monday"), ("tue", "tuesday"), ("tues", "tuesday"), ("wed", "wednesday"), ("weds", "wednesday"),
            ("thu", "thursday"), ("thur", "thursday"), ("thurs", "thursday"), ("fri", "friday"), ("sat", "saturday"), ("sun", "sunday"),
            ("jan", "january"), ("feb", "february"), ("mar", "march"), ("apr", "april"),
            ("jun", "june"), ("jul", "july"), ("aug", "august"), ("sep", "september"), ("sept", "september"),
            ("oct", "october"), ("nov", "november"), ("dec", "december"),
        ]
        for (short, full) in abbreviations { map[short] = full }
        return map
    }()
}
