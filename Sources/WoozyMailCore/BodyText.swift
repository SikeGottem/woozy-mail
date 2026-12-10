// Shared tidying for a cleaned email body: strips invisible padding, rejoins hard-wrapped lines, marks a cut, and splits text into words and links for display or for Claude.
import Foundation

public enum BodyText {
    /// Stored bodies are capped here. The view says so when one was cut.
    public static let limit = 20_000
    /// The quoted earlier mail kept for Show quoted text is capped here.
    public static let quoteLimit = 8_000
    /// The last line of a body that was cut short.
    public static let cutMark = "…"

    // MARK: Tidy

    private static let spacedLinkRegex = try! NSRegularExpression(pattern: #"\(\s+<?(https?://[^\s<>)]+)>?\s+\)"#)
    private static let listItemRegex = try! NSRegularExpression(pattern: #"^([-*•·>]|\d{1,2}[.)])\s"#)

    /// The last pass both mail cleaners run. `reflow` rejoins lines a sender's mail program wrapped at a fixed width; it is for
    /// plain-text sources only, since text made from HTML already has one line per paragraph.
    public static func tidy(_ text: String, reflow: Bool, limit: Int = BodyText.limit) -> String {
        // Some plain-text mail writes a link as "words ( https://… )"; close the gap so it reads "words (site)".
        let normalised = normaliseSpaces(text)
        let ns = normalised as NSString
        let spaced = spacedLinkRegex.stringByReplacingMatches(in: normalised, range: NSRange(location: 0, length: ns.length), withTemplate: "($1)")
        var lines = spaced.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        // A line of nothing but rule or arrow characters is decoration left over from a layout.
        lines = lines.map { line in line.unicodeScalars.allSatisfy { decoration.contains($0) } ? "" : line }
        if reflow { lines = unwrap(lines) }
        var tidy: [String] = []
        for line in lines where !(line.isEmpty && (tidy.last?.isEmpty ?? true)) { tidy.append(line) }
        let result = tidy.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return cut(result, limit: limit)
    }

    private static let decoration = CharacterSet(charactersIn: "-_=*~·•|→←»«>#+.—–‐ \t")

    /// Zero-width and other invisible characters newsletters pad their preview line with are removed; every kind of space
    /// becomes an ordinary one, so a "blank" line really is blank.
    public static func normaliseSpaces(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x200B...0x200F, 0x202A...0x202E, 0x2060...0x2064, 0xFEFF, 0x034F, 0x00AD, 0x180E, 0x061C, 0x115F, 0x1160, 0x3164, 0x2800:
                continue
            case 0x00A0, 0x1680, 0x2000...0x200A, 0x202F, 0x205F, 0x3000, 0x0009:
                out.append(" ")
            case 0x000D:
                continue
            default:
                out.append(scalar)
            }
        }
        return String(out)
    }

    /// Rejoins hard-wrapped paragraphs. A line was wrapped when the next line's first word would not have fitted on it, measured
    /// against the width this message was clearly wrapped at. Messages with no steady wrap width are left alone.
    static func unwrap(_ lines: [String]) -> [String] {
        var followed: [Int] = []
        for index in lines.indices.dropLast() where !lines[index].isEmpty && !lines[index + 1].isEmpty {
            followed.append(lines[index].count)
        }
        guard followed.count >= 4 else { return lines }
        followed.sort()
        let width = followed[Int(Double(followed.count - 1) * 0.9)]
        guard (50...200).contains(width) else { return lines }

        return rejoin(lines, width: width)
    }

    private static func rejoin(_ lines: [String], width: Int) -> [String] {
        var out: [String] = []
        var previous: String?
        for line in lines {
            if let before = previous, !before.isEmpty, !line.isEmpty, !startsListItem(line),
               before.count + 1 + firstWordLength(line) > width, !out.isEmpty {
                out[out.count - 1] += " " + line
            } else {
                out.append(line)
            }
            previous = line
        }
        return out
    }

    private static func firstWordLength(_ line: String) -> Int {
        line.prefix { !$0.isWhitespace }.count
    }

    private static func startsListItem(_ line: String) -> Bool {
        guard let first = line.first else { return false }
        guard first == "-" || first == "*" || first == "•" || first == "·" || first == ">" || first.isNumber else { return false }
        let ns = line as NSString
        return listItemRegex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) != nil
    }

    /// Cuts at a line or word end and leaves `cutMark` on a line of its own, so nothing ends mid-word and the view can say so.
    static func cut(_ text: String, limit: Int) -> String {
        guard text.count > limit else { return text }
        let head = text.prefix(limit)
        let floor = head.index(head.startIndex, offsetBy: limit * 6 / 10)
        let end = head[floor...].lastIndex(of: "\n") ?? head.lastIndex(where: { $0 == " " }) ?? head.endIndex
        return String(head[..<end]).trimmingCharacters(in: .whitespacesAndNewlines) + "\n\n" + cutMark
    }

    public static func wasCut(_ text: String) -> Bool { text.hasSuffix("\n\n" + cutMark) }

    // MARK: Links

    public enum Piece: Equatable, Sendable {
        case text(String)
        case link(label: String, url: URL)
    }

    /// "[words](https://…)" as the cleaners write a link, or one a sender's plain-text part already had.
    private static let named = try! NSRegularExpression(pattern: #"\[([^\]\n]{1,300})\]\(\s*<?((?:https?://|mailto:)[^\s)>]+)>?\s*\)"#)
    private static let bare = try! NSRegularExpression(pattern: #"<?((?:https?://)[^\s<>\]\[)"']+)>?"#)

    /// The body as runs of plain words and links. A bare address shows as its site name; the full address stays the target.
    public static func pieces(_ text: String) -> [Piece] {
        let body = wasCut(text) ? String(text.dropLast(cutMark.count)).trimmingCharacters(in: .whitespacesAndNewlines) : text
        var out: [Piece] = []
        let ns = body as NSString
        var position = 0
        func addText(upTo end: Int) {
            guard end > position else { return }
            addBare(ns.substring(with: NSRange(location: position, length: end - position)), to: &out)
        }
        for match in named.matches(in: body, range: NSRange(location: 0, length: ns.length)) {
            addText(upTo: match.range.location)
            let label = ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespaces)
            if let url = URL(string: ns.substring(with: match.range(at: 2))), !label.isEmpty {
                out.append(.link(label: label, url: url))
            } else {
                out.append(.text(label))
            }
            position = match.range.location + match.range.length
        }
        addText(upTo: ns.length)
        return out
    }

    private static func addBare(_ text: String, to out: inout [Piece]) {
        let ns = text as NSString
        var position = 0
        for match in bare.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            var raw = ns.substring(with: match.range(at: 1))
            var trailing = ""
            while let last = raw.last, ".,;:!?".contains(last) { trailing = String(last) + trailing; raw.removeLast() }
            guard let url = URL(string: raw), let host = url.host else { continue }
            if match.range.location > position {
                out.append(.text(ns.substring(with: NSRange(location: position, length: match.range.location - position))))
            }
            let site = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
            out.append(.link(label: site, url: url))
            if !trailing.isEmpty { out.append(.text(trailing)) }
            position = match.range.location + match.range.length
        }
        if position < ns.length { out.append(.text(ns.substring(from: position))) }
    }

    /// The body as words only, for Claude and for search: a link is its words, a bare address its site name.
    public static func plain(_ text: String) -> String {
        pieces(text).map { piece in
            switch piece {
            case .text(let words): words
            case .link(let label, _): label
            }
        }.joined()
    }
}
