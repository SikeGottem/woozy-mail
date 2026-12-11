// Turns Claude's draft output into a plain reply body and rejects drafts with blanks to fill or dates and numbers the thread never gave.
import Foundation

package enum DraftCleanup {
    package enum Problem: Equatable {
        case empty
        case placeholder(String)
        case unsupported(String)
    }

    private static let fence = Text.regex(#"^\s*```[A-Za-z0-9_-]*\s*\n?|\n?\s*```\s*$"#)
    private static let preambleFence = try! NSRegularExpression(pattern: #"(?is)^[^\n]{1,80}:\s*\n+```[A-Za-z0-9_-]*\s*\n([\s\S]*?)\n?\s*```\s*$"#)
    private static let subjectLine = Text.regex(#"^\s*subject\s*:[^\n]*\n+"#)
    private static let bold = Text.regex(#"\*\*|__"#)
    private static let heading = try! NSRegularExpression(pattern: #"^#{1,6}\s+"#, options: [.anchorsMatchLines])
    private static let manyBlankLines = Text.regex(#"\n{3,}"#)
    private static let placeholder = Text.regex(
        #"\[[^\]\n]{1,40}\]|\{\{[^}\n]{0,40}\}\}|<\s*(?:first\s+|last\s+|full\s+)?(?:name|date|time|recipient|sender|company)\s*>"#)
    private static let digitRun = Text.regex(#"\d+"#)
    private static let wordPattern = Text.regex(#"[A-Za-z]+"#)
    private static let tokenPattern = Text.regex(#"[A-Za-z0-9]+"#)

    /// Plain text only: no `<think>` reasoning, ANSI codes, code fence, wrapping quotes, subject line, markdown emphasis or headings.
    package static func clean(_ raw: String) -> String {
        var text = JSONObjectExtractor.stripThinking(ANSI.strip(raw))
            .replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let ns = text as NSString
        if let match = preambleFence.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
           match.numberOfRanges >= 2 {
            text = ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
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
        let sourcesLower = sources.lowercased()
        for match in placeholder.matches(in: draft, range: NSRange(draft.startIndex..., in: draft)) {
            guard let range = Range(match.range, in: draft) else { continue }
            let token = String(draft[range])
            // Allow bracketed references (e.g. [ENG-1234], [Q4]) that appear verbatim in the email or user's direction.
            if token.hasPrefix("[") && token.hasSuffix("]") && sourcesLower.contains(token.lowercased()) {
                continue
            }
            return .placeholder(token)
        }
        let known = Set(runs(of: digitRun, in: sources))
        if let invented = runs(of: digitRun, in: draft).first(where: { !known.contains($0) }) {
            return .unsupported(invented)
        }
        let knownDays = Set(runs(of: tokenPattern, in: sources).compactMap { Self.allDayOrMonth[$0.lowercased()] })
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
            ("tmrw", "tomorrow"), ("tmr", "tomorrow"), ("tmrow", "tomorrow"), ("tomo", "tomorrow"), ("2moro", "tomorrow"), ("2morrow", "tomorrow"),
            ("tonite", "tonight"), ("2nite", "tonight"),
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
