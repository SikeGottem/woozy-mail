// Turns an Outlook message body (plain text from Graph, or HTML if Graph ignored the Prefer header) into short clean text: no quoted replies, signature junk or long links.
import Foundation
import WoozyMailCore

enum OutlookBodyCleaner {
    static let limit = BodyText.limit

    static func clean(_ raw: String, isHTML: Bool, limit: Int = OutlookBodyCleaner.limit) -> String {
        let kept = stages(raw, isHTML: isHTML, keepQuotes: false)
        return BodyText.tidy(kept.text, reflow: !kept.html, limit: limit)
    }

    /// The quoted earlier mail `clean` cut from the end of a reply, tidied the same way, so the reader can ask to see it.
    /// Nil when nothing was cut, or when the cut was not simply the end of the message.
    static func quoted(_ raw: String, isHTML: Bool, limit: Int = BodyText.quoteLimit) -> String? {
        cleanAndQuoted(raw, isHTML: isHTML, quoteLimit: limit).quoted
    }

    /// Single-entry cleaning returning both the cleaned body and (when a quote was actually cut) the quoted earlier mail.
    /// Unquoted messages run the pipeline once instead of three times; replies run twice instead of three times.
    static func cleanAndQuoted(_ raw: String, isHTML: Bool, limit: Int = OutlookBodyCleaner.limit,
                               quoteLimit: Int = BodyText.quoteLimit) -> (body: String, quoted: String?) {
        let kept = stages(raw, isHTML: isHTML, keepQuotes: false)
        let body = BodyText.tidy(kept.text, reflow: !kept.html, limit: limit)
        guard kept.strippedQuotes else { return (body, nil) }
        let whole = stages(raw, isHTML: isHTML, keepQuotes: true)
        guard whole.text.count > kept.text.count, whole.text.hasPrefix(kept.text) else { return (body, nil) }
        let tail = BodyText.tidy(String(whole.text.dropFirst(kept.text.count)), reflow: !whole.html, limit: quoteLimit)
        return (body, tail.isEmpty ? nil : tail)
    }

    /// Everything `clean` does before its last tidy. With `keepQuotes` the quoted earlier mail stays.
    private static func stages(_ raw: String, isHTML: Bool, keepQuotes: Bool) -> (text: String, html: Bool, strippedQuotes: Bool) {
        var text = String(raw.prefix(200_000))
        let html = isHTML || looksLikeHTML(text)
        var strippedQuotes = false
        if html {
            let converted = htmlToTextTracked(text, keepQuotes: keepQuotes)
            text = converted.text
            strippedQuotes = strippedQuotes || converted.strippedQuotes
        }
        text = BodyText.normaliseSpaces(text)
        if !keepQuotes {
            let cut = cutQuotedReplyTracked(text)
            text = cut.text
            strippedQuotes = strippedQuotes || cut.cut
        }
        text = spaceOutLinks(text)

        var lines = text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        lines.removeAll { line in
            guard !line.isEmpty else { return false }
            let range = NSRange(location: 0, length: (line as NSString).length)
            return junkLineRegexes.contains { $0.firstMatch(in: line, range: range) != nil }
        }
        if keepQuotes { lines = lines.map { line in String(line.drop { $0 == ">" || $0 == " " }) } }
        return (lines.joined(separator: "\n"), html, strippedQuotes)
    }

    /// Lines that start the quoted earlier message in Outlook, Gmail and Apple Mail replies.
    private static let quoteStartRegexes: [NSRegularExpression] = [
        #"^_{10,}\s*$"#,                                           // Outlook's rule above "From: … Sent: …"
        #"^-{2,}\s*Original Message\s*-{2,}"#,
        #"^From:\s.+\n(Sent|Date):\s"#,                            // Outlook header block without the rule
        #"^On\s.{1,200}\s?wrote:\s*$"#,                            // Gmail / Apple Mail
        #"^On\s.{1,200}\n.{0,200}wrote:\s*$"#,                     // the same, wrapped over two lines
        #"^-{2,}\s*Forwarded message\s*-{2,}"#,
        #"^>"#,
    ].map { try! NSRegularExpression(pattern: $0, options: [.anchorsMatchLines, .caseInsensitive]) }

    private static let signatureRegex = try! NSRegularExpression(pattern: #"^-- ?$"#, options: [.anchorsMatchLines])

    static func cutQuotedReply(_ text: String) -> String {
        cutQuotedReplyTracked(text).text
    }

    private static func cutQuotedReplyTracked(_ text: String) -> (text: String, cut: Bool) {
        let fullRange = NSRange(location: 0, length: (text as NSString).length)
        var cutLocation: Int?
        for regex in quoteStartRegexes {
            if let match = regex.firstMatch(in: text, range: fullRange) {
                if let current = cutLocation {
                    if match.range.location < current { cutLocation = match.range.location }
                } else {
                    cutLocation = match.range.location
                }
            }
        }
        // A signature delimiter ("-- " alone on a line) ends the message.
        if let sig = signatureRegex.firstMatch(in: text, range: fullRange) {
            if let current = cutLocation {
                if sig.range.location < current { cutLocation = sig.range.location }
            } else {
                cutLocation = sig.range.location
            }
        }
        guard let cutLocation, let cutRange = Range(NSRange(location: cutLocation, length: 0), in: text) else {
            return (text, false)
        }
        let kept = String(text[..<cutRange.lowerBound])
        // A message that is nothing but a forward keeps its forwarded text rather than coming out empty.
        if kept.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return (text, false)
        }
        return (kept, true)
    }

    private static let junkLineRegexes: [NSRegularExpression] = [
        #"^Get Outlook for (iOS|Android|Mac)"#,
        #"^Sent from (my )?(iPhone|iPad|Android|Outlook|Mail for Windows)"#,
        #"^\[?(cid|image):[^\]]*\]?$"#,
        #"^CAUTION: This email originated from outside"#,
        #"^You don't often get email from .*Learn why this is important"#,
    ].map { try! NSRegularExpression(pattern: $0, options: [.caseInsensitive]) }

    private static let spaceOutLinksRegex = try! NSRegularExpression(pattern: #"<(https?://[^>\s]+)>"#)
    private static let looksLikeHTMLRegex = try! NSRegularExpression(pattern: #"<(html|body|div|p|br|table|span)\b"#, options: [.caseInsensitive])
    private static let stripBlocksRegex = try! NSRegularExpression(pattern: #"<(style|script|head)\b.*?</\1\s*>"#, options: [.dotMatchesLineSeparators, .caseInsensitive])
    private static let replyDivRegex = try! NSRegularExpression(pattern: #"<div[^>]*id\s*=\s*["']?(divRplyFwdMsg|appendonsend)"#, options: [.caseInsensitive])
    private static let blockquoteRegex = try! NSRegularExpression(pattern: #"<blockquote\b.*?</blockquote\s*>"#, options: [.dotMatchesLineSeparators, .caseInsensitive])
    private static let brRegex = try! NSRegularExpression(pattern: #"<br\s*/?>"#, options: [.caseInsensitive])
    private static let blockTagRegex = try! NSRegularExpression(pattern: #"</?(p|div|tr|li|ul|ol|table|h[1-6]|hr)\b[^>]*>"#, options: [.caseInsensitive])
    private static let anyTagRegex = try! NSRegularExpression(pattern: #"<[^>]*>"#)

    private static func replacing(_ regex: NSRegularExpression, in text: String, with template: String) -> String {
        regex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length), withTemplate: template)
    }

    /// Graph's text bodies write links as "words<https://…>". The address is kept, set apart from the words, so the view can show
    /// it as a short clickable site name.
    static func spaceOutLinks(_ text: String) -> String {
        guard text.contains("<http") else { return text }
        return replacing(spaceOutLinksRegex, in: text, with: " $1")
    }

    static func looksLikeHTML(_ text: String) -> Bool {
        guard text.contains("<") else { return false }
        return looksLikeHTMLRegex.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil
    }

    static func htmlToText(_ html: String, keepQuotes: Bool = false) -> String {
        htmlToTextTracked(html, keepQuotes: keepQuotes).text
    }

    private static func htmlToTextTracked(_ html: String, keepQuotes: Bool) -> (text: String, strippedQuotes: Bool) {
        var s = replacing(stripBlocksRegex, in: html, with: "")
        var stripped = false
        // Outlook's quoted earlier message lives below divRplyFwdMsg / appendonsend; cut there.
        if !keepQuotes,
           let match = replyDivRegex.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)),
           let r = Range(match.range, in: s) {
            s = String(s[..<r.lowerBound])
            stripped = true
        }
        if !keepQuotes {
            let before = s.utf16.count
            s = replacing(blockquoteRegex, in: s, with: "")
            if s.utf16.count != before { stripped = true }
        }
        s = replacing(brRegex, in: s, with: "\n")
        s = replacing(blockTagRegex, in: s, with: "\n")
        s = replacing(anyTagRegex, in: s, with: "")
        return (decodeEntities(s), stripped)
    }

    private static let namedEntities: [String: String] = [
        "nbsp": " ", "lt": "<", "gt": ">", "quot": "\"", "apos": "'",
        "rsquo": "’", "lsquo": "‘", "ldquo": "“", "rdquo": "”",
        "ndash": "–", "mdash": "—", "hellip": "…", "amp": "&",
    ]

    /// Decodes named and numeric HTML entities in a single linear forward pass.
    static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var out = ""
        out.reserveCapacity(text.count)
        var i = text.startIndex
        let end = text.endIndex
        while i < end {
            guard let amp = text[i...].firstIndex(of: "&") else {
                out.append(contentsOf: text[i..<end])
                break
            }
            if amp > i { out.append(contentsOf: text[i..<amp]) }
            var scan = text.index(after: amp)
            var semi: String.Index?
            var steps = 0
            while scan < end && steps < 12 {
                let ch = text[scan]
                if ch == ";" { semi = scan; break }
                if ch == "&" || ch.isWhitespace { break }
                scan = text.index(after: scan)
                steps += 1
            }
            if let semi {
                let body = text[text.index(after: amp)..<semi]
                if body.first == "#" {
                    let rest = body.dropFirst()
                    var value: UInt32?
                    var valid = false
                    if rest.first == "x" || rest.first == "X" {
                        let hex = rest.dropFirst()
                        if !hex.isEmpty && hex.allSatisfy(\.isHexDigit) {
                            valid = true
                            value = UInt32(hex, radix: 16)
                        }
                    } else if !rest.isEmpty && rest.allSatisfy({ $0.isASCII && $0.isNumber }) {
                        valid = true
                        value = UInt32(rest)
                    }
                    if valid {
                        if let scalar = value.flatMap(Unicode.Scalar.init) {
                            out.append(Character(scalar))
                        }
                        i = text.index(after: semi)
                        continue
                    }
                } else if let replacement = namedEntities[String(body)] {
                    out.append(replacement)
                    i = text.index(after: semi)
                    continue
                }
            }
            out.append("&")
            i = text.index(after: amp)
        }
        return out
    }
}
