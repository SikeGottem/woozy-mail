// Turns an Outlook message body (plain text from Graph, or HTML if Graph ignored the Prefer header) into short clean text: no quoted replies, signature junk or long links.
import Foundation
import WoozyMailCore

enum OutlookBodyCleaner {
    static let limit = BodyText.limit

    static func clean(_ raw: String, isHTML: Bool, limit: Int = OutlookBodyCleaner.limit) -> String {
        let (text, html) = stages(raw, isHTML: isHTML, keepQuotes: false)
        return BodyText.tidy(text, reflow: !html, limit: limit)
    }

    /// The quoted earlier mail `clean` cut from the end of a reply, tidied the same way, so the reader can ask to see it.
    /// Nil when nothing was cut, or when the cut was not simply the end of the message.
    static func quoted(_ raw: String, isHTML: Bool, limit: Int = BodyText.quoteLimit) -> String? {
        let kept = stages(raw, isHTML: isHTML, keepQuotes: false)
        let whole = stages(raw, isHTML: isHTML, keepQuotes: true)
        guard whole.text.count > kept.text.count, whole.text.hasPrefix(kept.text) else { return nil }
        let tail = BodyText.tidy(String(whole.text.dropFirst(kept.text.count)), reflow: !whole.html, limit: limit)
        return tail.isEmpty ? nil : tail
    }

    /// Everything `clean` does before its last tidy. With `keepQuotes` the quoted earlier mail stays.
    private static func stages(_ raw: String, isHTML: Bool, keepQuotes: Bool) -> (text: String, html: Bool) {
        var text = String(raw.prefix(200_000))
        let html = isHTML || looksLikeHTML(text)
        if html { text = htmlToText(text, keepQuotes: keepQuotes) }
        text = BodyText.normaliseSpaces(text)
        if !keepQuotes { text = cutQuotedReply(text) }
        text = spaceOutLinks(text)

        var lines = text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        lines.removeAll { line in junkLines.contains { line.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil } }
        if keepQuotes { lines = lines.map { line in String(line.drop { $0 == ">" || $0 == " " }) } }
        return (lines.joined(separator: "\n"), html)
    }

    /// Lines that start the quoted earlier message in Outlook, Gmail and Apple Mail replies.
    private static let quoteStarts: [String] = [
        #"^_{10,}\s*$"#,                                           // Outlook's rule above "From: … Sent: …"
        #"^-{2,}\s*Original Message\s*-{2,}"#,
        #"^From:\s.+\n(Sent|Date):\s"#,                            // Outlook header block without the rule
        #"^On\s.{1,200}\s?wrote:\s*$"#,                            // Gmail / Apple Mail
        #"^On\s.{1,200}\n.{0,200}wrote:\s*$"#,                     // the same, wrapped over two lines
        #"^-{2,}\s*Forwarded message\s*-{2,}"#,
        #"^>"#,
    ]

    static func cutQuotedReply(_ text: String) -> String {
        var cut = text.endIndex
        for pattern in quoteStarts {
            if let range = text.range(of: pattern, options: [.regularExpression, .caseInsensitive], anchoredLines: true),
               range.lowerBound < cut {
                cut = range.lowerBound
            }
        }
        // A signature delimiter ("-- " alone on a line) ends the message.
        if let sig = text.range(of: #"^-- ?$"#, options: [.regularExpression], anchoredLines: true), sig.lowerBound < cut {
            cut = sig.lowerBound
        }
        let kept = String(text[..<cut])
        // A message that is nothing but a forward keeps its forwarded text rather than coming out empty.
        return kept.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? text : kept
    }

    private static let junkLines: [String] = [
        #"^Get Outlook for (iOS|Android|Mac)"#,
        #"^Sent from (my )?(iPhone|iPad|Android|Outlook|Mail for Windows)"#,
        #"^\[?(cid|image):[^\]]*\]?$"#,
        #"^CAUTION: This email originated from outside"#,
        #"^You don't often get email from .*Learn why this is important"#,
    ]

    /// Graph's text bodies write links as "words<https://…>". The address is kept, set apart from the words, so the view can show
    /// it as a short clickable site name.
    static func spaceOutLinks(_ text: String) -> String {
        text.replacingOccurrences(of: #"<(https?://[^>\s]+)>"#, with: " $1", options: .regularExpression)
    }

    static func looksLikeHTML(_ text: String) -> Bool {
        text.range(of: #"<(html|body|div|p|br|table|span)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func htmlToText(_ html: String, keepQuotes: Bool = false) -> String {
        var s = html
        s = s.replacingOccurrences(of: #"(?is)<(style|script|head)\b.*?</\1\s*>"#, with: "", options: .regularExpression)
        // Outlook's quoted earlier message lives below divRplyFwdMsg / appendonsend; cut there.
        if !keepQuotes, let r = s.range(of: #"(?i)<div[^>]*id\s*=\s*["']?(divRplyFwdMsg|appendonsend)"#, options: .regularExpression) {
            s = String(s[..<r.lowerBound])
        }
        if !keepQuotes { s = s.replacingOccurrences(of: #"(?is)<blockquote\b.*?</blockquote\s*>"#, with: "", options: .regularExpression) }
        s = s.replacingOccurrences(of: #"(?i)<br\s*/?>"#, with: "\n", options: .regularExpression)
        s = s.replacingOccurrences(of: #"(?i)</?(p|div|tr|li|ul|ol|table|h[1-6]|hr)\b[^>]*>"#, with: "\n", options: .regularExpression)
        s = s.replacingOccurrences(of: #"<[^>]*>"#, with: "", options: .regularExpression)
        return decodeEntities(s)
    }

    static func decodeEntities(_ text: String) -> String {
        var s = text
        let named = ["&nbsp;": " ", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&apos;": "'", "&rsquo;": "’",
                     "&lsquo;": "‘", "&ldquo;": "“", "&rdquo;": "”", "&ndash;": "–", "&mdash;": "—", "&hellip;": "…"]
        for (entity, value) in named { s = s.replacingOccurrences(of: entity, with: value) }
        // Numeric entities.
        while let r = s.range(of: #"&#(x[0-9A-Fa-f]+|[0-9]+);"#, options: .regularExpression) {
            let body = s[r].dropFirst(2).dropLast()
            let value = body.hasPrefix("x") ? UInt32(body.dropFirst(), radix: 16) : UInt32(body)
            s.replaceSubrange(r, with: value.flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? "")
        }
        return s.replacingOccurrences(of: "&amp;", with: "&")
    }
}

private extension String {
    /// `range(of:options:)` with `^`/`$` matching at line breaks.
    func range(of pattern: String, options: String.CompareOptions, anchoredLines: Bool) -> Range<String.Index>? {
        guard anchoredLines else { return range(of: pattern, options: options) }
        var regexOptions: NSRegularExpression.Options = [.anchorsMatchLines]
        if options.contains(.caseInsensitive) { regexOptions.insert(.caseInsensitive) }
        guard let regex = try? NSRegularExpression(pattern: pattern, options: regexOptions),
              let match = regex.firstMatch(in: self, range: NSRange(startIndex..., in: self)) else { return nil }
        return Range(match.range, in: self)
    }
}
