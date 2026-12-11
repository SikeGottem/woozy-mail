// Reads a fetched page's HTML in one linear pass, never running any of it: its title, its visible words as clean plain text, and its JSON-LD structured data blocks.
import Foundation
import WoozyMailCore

/// What one pass over a page found. Everything in it is untrusted text.
struct ScannedPage: Sendable {
    /// `og:title`, else `<title>`, on one line. Empty when the page names neither.
    var title: String
    /// The words a reader would see, without markup, capped at `PageHTML.textLimit`.
    var text: String
    /// The raw contents of every `<script type="application/ld+json">` block, in page order.
    var structuredData: [String]
}

enum PageHTML {
    static let textLimit = 6_000
    static let titleLimit = 300
    /// At most this many structured data blocks are kept, each at most `blockLimit` bytes.
    static let blockCount = 32
    static let blockLimit = 512 * 1024
    /// Visible text stops being gathered past this many bytes; the pass carries on for structured data at the end of a page.
    static let rawTextLimit = 96 * 1024

    /// Elements whose contents are never visible text: code, styling, embedded documents, fallbacks and form controls.
    private static let hidden: Set<String> = ["script", "style", "noscript", "svg", "template", "title", "iframe", "object",
                                              "textarea", "select", "canvas", "math", "audio", "video"]
    /// Elements that may sit in `<head>`; any other start tag ends it, as it does in a browser.
    private static let headOnly: Set<String> = ["title", "meta", "link", "script", "style", "base", "noscript", "template"]
    /// Inline elements: their tags vanish without adding a space, so "<b>W</b>ord" stays one word.
    private static let inline: Set<String> = ["a", "abbr", "b", "bdi", "bdo", "cite", "code", "data", "dfn", "em", "font", "i",
                                              "kbd", "mark", "nobr", "q", "s", "samp", "small", "span", "strike", "strong", "sub",
                                              "sup", "time", "tt", "u", "var", "wbr"]
    /// Elements that start a new line.
    private static let block: Set<String> = ["address", "article", "aside", "blockquote", "body", "br", "dd", "details", "dialog",
                                             "div", "dl", "dt", "fieldset", "figcaption", "figure", "footer", "form", "h1", "h2",
                                             "h3", "h4", "h5", "h6", "header", "hr", "html", "li", "main", "nav", "ol", "p", "pre",
                                             "section", "summary", "table", "tbody", "thead", "tfoot", "tr", "ul", "caption"]

    /// One pass, linear in the page's length: every search moves forward and nothing is searched twice, so a hostile page
    /// full of unclosed tags costs no more than an ordinary one. An unclosed comment or hidden element drops the rest of
    /// the page, so code can never leak into the text.
    static func scan(_ html: String) -> ScannedPage {
        let b = Array(html.utf8)
        let n = b.count
        var text: [UInt8] = []
        var titleRange: Range<Int>?
        var ogTitle: String?
        var blocks: [String] = []
        var inHead = false
        var i = 0

        func emit(_ byte: UInt8) { if text.count < rawTextLimit { text.append(byte) } }

        scanning: while i < n {
            let c = b[i]
            guard c == UInt8(ascii: "<"), i + 1 < n else {
                if !inHead { emit(c) }
                i += 1
                continue
            }
            let next = b[i + 1]
            if next == UInt8(ascii: "!") {
                if starts(b, at: i, with: "<!--") {
                    guard let end = find(b, "-->", from: i + 4) else { break scanning }
                    i = end + 3
                } else if starts(b, at: i, with: "<![CDATA[") {
                    guard let end = find(b, "]]>", from: i + 9) else { break scanning }
                    i = end + 3
                } else {
                    guard let end = find(b, ">", from: i + 2) else { break scanning }
                    i = end + 1
                }
                continue
            }
            if next == UInt8(ascii: "?") {
                guard let end = find(b, ">", from: i + 2) else { break scanning }
                i = end + 1
                continue
            }
            let closing = next == UInt8(ascii: "/")
            let nameStart = closing ? i + 2 : i + 1
            guard nameStart < n, isLetter(b[nameStart]) else {
                // A lone "<" is ordinary text, as in "a < b".
                if !inHead { emit(c) }
                i += 1
                continue
            }
            var nameEnd = nameStart
            while nameEnd < n, !isSpace(b[nameEnd]), b[nameEnd] != UInt8(ascii: "/"), b[nameEnd] != UInt8(ascii: ">") {
                nameEnd += 1
            }
            let parseAttributes = !closing && (matchesASCII(b, nameStart..<nameEnd, "meta") || matchesASCII(b, nameStart..<nameEnd, "script"))
            guard let tag = readTag(b, nameStart: nameStart, nameEnd: nameEnd, parseAttributes: parseAttributes) else { break scanning }
            i = tag.end
            let name = tag.name

            if closing {
                if name == "head" { inHead = false }
                if !inHead { spacing(for: name, emit) }
                continue
            }
            if inHead && !headOnly.contains(name) { inHead = false }
            if name == "head" { inHead = true; continue }
            if name == "body" { inHead = false }

            if name == "meta", ogTitle == nil {
                let key = (tag.attributes["property"] ?? tag.attributes["name"])?.lowercased()
                if key == "og:title", let content = tag.attributes["content"] { ogTitle = content }
            }
            // "<svg/>" and "<math/>" really are empty; every other hidden element runs to its closing tag.
            if hidden.contains(name), !(tag.selfClosing && (name == "svg" || name == "math")) {
                // No closing tag means the element runs to the end of the page, so the rest is dropped.
                guard let close = findClosingTag(b, name: name, from: i) else { break scanning }
                if name == "script", isStructuredData(tag.attributes["type"]), blocks.count < blockCount, (close.start - i) <= blockLimit {
                    blocks.append(String(decoding: b[i..<close.start], as: UTF8.self))
                } else if name == "title", titleRange == nil {
                    titleRange = i..<close.start
                }
                i = close.end
                if !inHead { emit(UInt8(ascii: " ")) }
                continue
            }
            if !inHead { spacing(for: name, emit) }
        }

        let rawTitle = ogTitle ?? titleRange.map { String(decoding: b[$0], as: UTF8.self) } ?? ""
        return ScannedPage(title: oneLine(rawTitle, limit: titleLimit),
                           text: visibleText(String(decoding: text, as: UTF8.self)),
                           structuredData: blocks)
    }

    // MARK: Text

    /// Page text as plain lines, one per block: entities decoded once, anything shaped like a tag that decoding produced
    /// removed, every kind of space made ordinary, control characters dropped, runs of spaces collapsed, blank lines dropped,
    /// capped.
    static func visibleText(_ raw: String) -> String {
        let decoded = stripTagShapes(HTMLEntities.decode(raw))
        let lines = clean(decoded).components(separatedBy: "\n").map { line in
            line.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        }
        let joined = lines.filter { !$0.isEmpty }.joined(separator: "\n")
        return cap(joined, limit: textLimit)
    }

    /// Untrusted text squeezed onto one line for a title, name or place: tags and entities handled, spacing collapsed, capped.
    static func oneLine(_ raw: String, limit: Int) -> String {
        let decoded = stripTagShapes(HTMLEntities.decode(stripTagShapes(raw)))
        let words = clean(decoded).split(whereSeparator: { $0 == " " || $0 == "\n" })
        return cap(words.joined(separator: " "), limit: limit)
    }

    /// Ordinary spaces and newlines only: invisible padding removed, tabs and odd spaces made spaces, other controls dropped.
    private static func clean(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        for scalar in BodyText.normaliseSpaces(text).unicodeScalars {
            if scalar == "\n" { out.append(scalar); continue }
            if scalar.properties.generalCategory == .control || scalar.properties.generalCategory == .lineSeparator
                || scalar.properties.generalCategory == .paragraphSeparator {
                out.append(" ")
                continue
            }
            out.append(scalar)
        }
        return String(out)
    }

    private static func cap(_ text: String, limit: Int) -> String {
        guard text.count > limit else { return text }
        return String(text.prefix(limit - 1)).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }

    private static let tagShapeRegex = try! NSRegularExpression(pattern: #"<[/!]?[A-Za-z][^<>]*>"#)

    /// Removes `<tag …>`, `</tag>` and `<!…>` shapes, which in decoded text can only have come from escaped markup.
    static func stripTagShapes(_ text: String) -> String {
        guard text.contains("<") else { return text }
        let ns = text as NSString
        return tagShapeRegex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: ns.length), withTemplate: " ")
    }

    private static func spacing(for name: String, _ emit: (UInt8) -> Void) {
        if inline.contains(name) { return }
        if block.contains(name) { emit(UInt8(ascii: "\n")) } else { emit(UInt8(ascii: " ")) }
    }

    private static func isStructuredData(_ type: String?) -> Bool {
        type?.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("application/ld+json") ?? false
    }

    // MARK: Tags

    private struct Tag {
        var name: String
        var attributes: [String: String]
        var selfClosing: Bool
        /// Just past the closing ">".
        var end: Int
    }

    /// Reads a tag the way a browser's tokenizer does: quotes count only around an attribute value. Nil when the page
    /// ends inside the tag. Skips attribute dictionary/string allocations unless `parseAttributes` is true.
    private static func readTag(_ b: [UInt8], nameStart: Int, nameEnd: Int, parseAttributes: Bool) -> Tag? {
        let n = b.count
        var i = nameEnd
        let name = String(decoding: b[nameStart..<nameEnd], as: UTF8.self).lowercased()
        var attributes: [String: String] = [:]
        var selfClosing = false
        while i < n {
            let c = b[i]
            if isSpace(c) { i += 1; continue }
            if c == UInt8(ascii: ">") { return Tag(name: name, attributes: attributes, selfClosing: selfClosing, end: i + 1) }
            if c == UInt8(ascii: "/") { selfClosing = true; i += 1; continue }
            selfClosing = false
            let keyStart = i
            while i < n, !isSpace(b[i]), b[i] != UInt8(ascii: "/"), b[i] != UInt8(ascii: ">"), b[i] != UInt8(ascii: "=") { i += 1 }
            let keyEnd = i
            while i < n, isSpace(b[i]) { i += 1 }
            var valueRange: Range<Int>?
            if i < n, b[i] == UInt8(ascii: "=") {
                i += 1
                while i < n, isSpace(b[i]) { i += 1 }
                guard i < n else { return nil }
                if b[i] == UInt8(ascii: "\"") || b[i] == UInt8(ascii: "'") {
                    let quote = b[i]
                    guard let close = find(b, quote, from: i + 1) else { return nil }
                    if parseAttributes { valueRange = (i + 1)..<close }
                    i = close + 1
                } else {
                    let valueStart = i
                    while i < n, !isSpace(b[i]), b[i] != UInt8(ascii: ">") { i += 1 }
                    if parseAttributes { valueRange = valueStart..<i }
                }
            }
            if parseAttributes, keyEnd > keyStart {
                let key = String(decoding: b[keyStart..<keyEnd], as: UTF8.self).lowercased()
                // Values stay as written; whoever uses one decodes it once.
                if attributes[key] == nil {
                    attributes[key] = valueRange.map { String(decoding: b[$0], as: UTF8.self) } ?? ""
                }
            }
        }
        return nil
    }

    private static func matchesASCII(_ b: [UInt8], _ range: Range<Int>, _ lowercasedASCII: StaticString) -> Bool {
        let length = lowercasedASCII.utf8CodeUnitCount
        guard range.count == length else { return false }
        return lowercasedASCII.withUTF8Buffer { target in
            for offset in 0..<length where lower(b[range.lowerBound + offset]) != target[offset] { return false }
            return true
        }
    }

    /// The first `</name` followed by a space, "/" or ">", as a browser ends a script or style. Returns where it starts and
    /// just past its ">".
    private static func findClosingTag(_ b: [UInt8], name: String, from start: Int) -> (start: Int, end: Int)? {
        let needle = Array(("</" + name).utf8)
        var i = start
        while let at = find(b, needle, from: i, caseInsensitive: true) {
            let after = at + needle.count
            guard after < b.count else { return nil }
            let c = b[after]
            if isSpace(c) || c == UInt8(ascii: "/") || c == UInt8(ascii: ">") {
                guard let close = find(b, ">", from: after) else { return nil }
                return (at, close + 1)
            }
            i = after
        }
        return nil
    }

    // MARK: Bytes

    private static func find(_ b: [UInt8], _ needle: String, from start: Int) -> Int? {
        find(b, Array(needle.utf8), from: start, caseInsensitive: false)
    }

    private static func find(_ b: [UInt8], _ byte: UInt8, from start: Int) -> Int? {
        var i = start
        while i < b.count { if b[i] == byte { return i }; i += 1 }
        return nil
    }

    private static func find(_ b: [UInt8], _ needle: [UInt8], from start: Int, caseInsensitive: Bool) -> Int? {
        guard let first = needle.first, needle.count <= b.count else { return nil }
        var i = max(start, 0)
        let last = b.count - needle.count
        while i <= last {
            if same(b[i], first, caseInsensitive) {
                var j = 1
                while j < needle.count, same(b[i + j], needle[j], caseInsensitive) { j += 1 }
                if j == needle.count { return i }
            }
            i += 1
        }
        return nil
    }

    private static func starts(_ b: [UInt8], at index: Int, with prefix: String) -> Bool {
        let p = Array(prefix.utf8)
        guard index + p.count <= b.count else { return false }
        for k in 0..<p.count where !same(b[index + k], p[k], true) { return false }
        return true
    }

    private static func same(_ a: UInt8, _ b: UInt8, _ caseInsensitive: Bool) -> Bool {
        caseInsensitive ? lower(a) == lower(b) : a == b
    }

    private static func lower(_ c: UInt8) -> UInt8 { (65...90).contains(c) ? c + 32 : c }
    private static func isLetter(_ c: UInt8) -> Bool { (65...90).contains(c) || (97...122).contains(c) }
    private static func isSpace(_ c: UInt8) -> Bool { c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0C || c == 0x0D }
}

/// HTML character references: numeric ones in full, and the named ones pages commonly use for text.
enum HTMLEntities {
    private static let named: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "ensp": " ", "emsp": " ", "thinsp": " ",
        "ndash": "–", "mdash": "—", "hellip": "…", "lsquo": "‘", "rsquo": "’", "sbquo": "‚", "ldquo": "“", "rdquo": "”",
        "bdquo": "„", "laquo": "«", "raquo": "»", "lsaquo": "‹", "rsaquo": "›", "middot": "·", "bull": "•", "copy": "©",
        "reg": "®", "trade": "™", "euro": "€", "pound": "£", "cent": "¢", "yen": "¥", "deg": "°", "times": "×", "divide": "÷",
        "plusmn": "±", "sect": "§", "para": "¶", "frac12": "½", "frac14": "¼", "frac34": "¾", "prime": "′", "dagger": "†",
        "shy": "", "zwnj": "", "zwj": "", "lrm": "", "rlm": "", "iexcl": "¡", "iquest": "¿", "ordm": "º", "ordf": "ª",
        "aacute": "á", "agrave": "à", "acirc": "â", "auml": "ä", "atilde": "ã", "aring": "å", "aelig": "æ", "ccedil": "ç",
        "eacute": "é", "egrave": "è", "ecirc": "ê", "euml": "ë", "iacute": "í", "igrave": "ì", "icirc": "î", "iuml": "ï",
        "ntilde": "ñ", "oacute": "ó", "ograve": "ò", "ocirc": "ô", "ouml": "ö", "otilde": "õ", "oslash": "ø", "uacute": "ú",
        "ugrave": "ù", "ucirc": "û", "uuml": "ü", "yacute": "ý", "yuml": "ÿ", "szlig": "ß",
        "Aacute": "Á", "Agrave": "À", "Auml": "Ä", "Eacute": "É", "Egrave": "È", "Ouml": "Ö", "Uuml": "Ü", "Ntilde": "Ñ",
        "Ccedil": "Ç",
    ]

    /// Decodes each reference once, left to right, so "&amp;lt;" becomes "&lt;" and never "<". Unknown names stay as written.
    static func decode(_ text: String) -> String {
        guard text.contains("&") else { return text }
        let scalars = Array(text.unicodeScalars)
        var out = String.UnicodeScalarView()
        var i = 0
        while i < scalars.count {
            let s = scalars[i]
            guard s == "&" else { out.append(s); i += 1; continue }
            var j = i + 1
            while j < scalars.count, j - i <= 32, scalars[j].properties.isAlphabetic || ("0"..."9").contains(scalars[j]) || scalars[j] == "#" {
                j += 1
            }
            guard j < scalars.count, scalars[j] == ";", j > i + 1 else { out.append(s); i += 1; continue }
            let body = String(String.UnicodeScalarView(scalars[(i + 1)..<j]))
            if let replacement = resolve(body) {
                out.append(contentsOf: replacement.unicodeScalars)
                i = j + 1
            } else {
                out.append(s)
                i += 1
            }
        }
        return String(out)
    }

    private static func resolve(_ body: String) -> String? {
        if body.hasPrefix("#") {
            let digits = body.dropFirst()
            let value: UInt32?
            if digits.first == "x" || digits.first == "X" {
                value = UInt32(digits.dropFirst(), radix: 16)
            } else {
                value = UInt32(digits, radix: 10)
            }
            guard let value else { return nil }
            // Zero, surrogates and numbers past Unicode become the replacement character, as a browser does.
            guard value != 0, let scalar = Unicode.Scalar(value) else { return "\u{FFFD}" }
            return String(Character(scalar))
        }
        return named[body] ?? named[body.lowercased()]
    }
}
