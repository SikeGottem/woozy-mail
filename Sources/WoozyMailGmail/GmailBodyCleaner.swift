// Turns a raw Gmail message body (text/plain or HTML) into short clean plain text: no quoted replies, tracking pixels or long URL junk.
import Foundation
import WoozyMailCore

/// Public so the IMAP provider cleans bodies with exactly the same rules.
public enum GmailBodyCleaner {
    public static let limit = BodyText.limit
    private static let rawCap = 400_000

    /// Cleans a decoded body. `isHTML` says whether it came from a text/html part.
    public static func clean(_ raw: String, isHTML: Bool, limit: Int = GmailBodyCleaner.limit) -> String {
        let (text, html) = stages(raw, isHTML: isHTML, keepQuotes: false)
        // Links keep their full address so they can be clicked; the view shows the words or the site name instead.
        return BodyText.tidy(text, reflow: !html, limit: limit)
    }

    /// The quoted earlier mail `clean` cut from the end of a reply, tidied the same way, so the reader can ask to see it.
    /// Nil when nothing was cut, or when the cut was not simply the end of the message (quoted lines mixed through the reply).
    public static func quoted(_ raw: String, isHTML: Bool, limit: Int = BodyText.quoteLimit) -> String? {
        let kept = stages(raw, isHTML: isHTML, keepQuotes: false)
        let whole = stages(raw, isHTML: isHTML, keepQuotes: true)
        guard whole.text.count > kept.text.count, whole.text.hasPrefix(kept.text) else { return nil }
        let tail = BodyText.tidy(String(whole.text.dropFirst(kept.text.count)), reflow: !whole.html, limit: limit)
        return tail.isEmpty ? nil : tail
    }

    /// Everything `clean` does before its last tidy. With `keepQuotes` the quoted earlier mail stays (its ">" marks dropped).
    private static func stages(_ raw: String, isHTML: Bool, keepQuotes: Bool) -> (text: String, html: Bool) {
        var text = String(raw.prefix(rawCap))
        let html = isHTML || looksLikeHTML(text)
        if html { text = htmlToText(text, keepQuotes: keepQuotes) }
        text = BodyText.normaliseSpaces(text)
        if !keepQuotes { text = stripQuotedReply(text) }
        text = tidyForward(text)
        let lines = text.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .compactMap { line -> String? in
                if line.hasPrefix(">") {
                    if !keepQuotes { return nil }
                    return String(line.drop { $0 == ">" || $0 == " " })
                }
                if line.range(of: #"^\[image:[^\]]*\]$"#, options: [.regularExpression, .caseInsensitive]) != nil { return nil }
                return line
            }
        return (replace(#"[ \t]{2,}"#, in: lines.joined(separator: "\n"), with: " "), html)
    }

    // MARK: HTML

    static func looksLikeHTML(_ text: String) -> Bool {
        text.range(of: #"<(html|body|div|p|table|br|span)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func htmlToText(_ html: String, keepQuotes: Bool = false) -> String {
        var s = html
        s = regex(#"<!--.*?-->"#, [.dotMatchesLineSeparators]).stringByReplacingMatches(in: s, range: full(s), withTemplate: "")
        s = regex(#"<(script|style|head|title)\b.*?</\1\s*>"#, [.dotMatchesLineSeparators, .caseInsensitive])
            .stringByReplacingMatches(in: s, range: full(s), withTemplate: "")
        // Tracking pixels and every other image: dropped whole.
        s = regex(#"<img\b[^>]*>"#, [.caseInsensitive]).stringByReplacingMatches(in: s, range: full(s), withTemplate: "")
        if !keepQuotes { s = dropQuotedBlocks(s) }
        s = nameLinks(s)
        s = regex(#"<br\s*/?>"#, [.caseInsensitive]).stringByReplacingMatches(in: s, range: full(s), withTemplate: "\n")
        s = regex(#"</?(p|div|tr|li|ul|ol|table|h[1-6]|blockquote|hr)\b[^>]*>"#, [.caseInsensitive])
            .stringByReplacingMatches(in: s, range: full(s), withTemplate: "\n")
        s = regex(#"</t[dh]\s*>"#, [.caseInsensitive]).stringByReplacingMatches(in: s, range: full(s), withTemplate: " ")
        s = regex(#"<[^>]*>"#, []).stringByReplacingMatches(in: s, range: full(s), withTemplate: "")
        return decodeEntities(s)
    }

    /// Rewrites `<a href="address">words</a>` as "[words](address)", so the link survives tag stripping and can be clicked later.
    /// A link around nothing but an image is dropped; a link whose words are its own address is left as the address.
    static func nameLinks(_ html: String) -> String {
        let anchor = regex(#"<a\b[^>]*?\bhref\s*=\s*(?:"([^"]*)"|'([^']*)')[^>]*>(.*?)</a\s*>"#, [.dotMatchesLineSeparators, .caseInsensitive])
        var out = html
        for match in anchor.matches(in: html, range: full(html)).reversed() {
            guard let whole = Range(match.range, in: out) else { continue }
            let ns = html as NSString
            let hrefRange = match.range(at: 1).location != NSNotFound ? match.range(at: 1) : match.range(at: 2)
            let href = decodeEntities(ns.substring(with: hrefRange)).trimmingCharacters(in: .whitespacesAndNewlines)
            let inner = ns.substring(with: match.range(at: 3))
            var words = decodeEntities(regex(#"<[^>]*>"#, []).stringByReplacingMatches(in: inner, range: full(inner), withTemplate: " "))
            words = replace(#"\s+"#, in: words, with: " ").trimmingCharacters(in: .whitespaces)
            words = words.replacingOccurrences(of: "[", with: "(").replacingOccurrences(of: "]", with: ")")
            let lower = href.lowercased()
            let linkable = (lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("mailto:"))
                && !href.contains(" ") && !href.contains(")")
            let replacement: String
            if words.isEmpty {
                replacement = ""
            } else if !linkable || words.lowercased().hasPrefix("http") || lower == "mailto:" + words.lowercased() {
                replacement = words
            } else {
                replacement = "[\(words)](\(href))"
            }
            out.replaceSubrange(whole, with: replacement)
        }
        return out
    }

    /// Removes Gmail/Yahoo quote wrappers and blockquotes, except a quote that is really a forward.
    private static func dropQuotedBlocks(_ html: String) -> String {
        var s = html
        // A gmail_quote div runs to the end of the message in practice, so cut from its start.
        let quoteDiv = regex(#"<div\b[^>]*class\s*=\s*["'][^"']*(gmail_quote|yahoo_quoted)[^"']*["'][^>]*>"#, [.caseInsensitive])
        if let m = quoteDiv.firstMatch(in: s, range: full(s)), let r = Range(m.range, in: s) {
            let tail = String(s[r.upperBound...])
            let tailText = decodeEntities(regex(#"<[^>]*>"#, []).stringByReplacingMatches(in: tail, range: full(tail), withTemplate: ""))
            if startsWithForward(tailText) {
                s.removeSubrange(r)
            } else {
                s = String(s[..<r.lowerBound])
            }
        }
        // Innermost blockquotes first, repeated until none are left.
        let inner = regex(#"<blockquote\b[^>]*>((?:(?!<blockquote\b).)*?)</blockquote\s*>"#, [.dotMatchesLineSeparators, .caseInsensitive])
        for _ in 0..<20 {
            let matches = inner.matches(in: s, range: full(s))
            if matches.isEmpty { break }
            for m in matches.reversed() {
                guard let whole = Range(m.range, in: s), let body = Range(m.range(at: 1), in: s) else { continue }
                let content = String(s[body])
                let plain = regex(#"<[^>]*>"#, []).stringByReplacingMatches(in: content, range: full(content), withTemplate: "")
                s.replaceSubrange(whole, with: startsWithForward(decodeEntities(plain)) ? content : "")
            }
        }
        return s
    }

    private static func startsWithForward(_ text: String) -> Bool {
        let head = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300))
        return forwardMarker.firstMatch(in: head, range: full(head)) != nil
    }

    // MARK: Quoted replies and forwards

    private static let forwardMarker = regex(#"^[ \t]*(-{2,}\s*Forwarded message\s*-{2,}|Begin forwarded message:)"#, [.anchorsMatchLines, .caseInsensitive])
    private static let forwardHeaders = regex(#"(?:[ \t]*(?:(?:From|Date|Sent|Subject|To|Cc):[^\n]*)?\n)*"#, [.caseInsensitive])
    private static let replyMarkers: [NSRegularExpression] = [
        regex(#"^\s*On\b[^\n]{0,240}\n?[^\n]{0,120}\bwrote:\s*$"#, [.anchorsMatchLines]),
        regex(#"^\s*-{2,}\s*Original Message\s*-{2,}"#, [.anchorsMatchLines, .caseInsensitive]),
        regex(#"^\s*From:[^\n]*\n\s*(Sent|Date):[^\n]*\n"#, [.anchorsMatchLines]),
        regex(#"^\s*_{10,}[ \t]*\n\s*(From|Sent):"#, [.anchorsMatchLines]),
    ]

    private static func firstMarker(in text: String, from start: Int = 0) -> Int? {
        let ns = text as NSString
        guard start <= ns.length else { return nil }
        let range = NSRange(location: start, length: ns.length - start)
        let cuts = replyMarkers.compactMap { $0.firstMatch(in: text, range: range)?.range.location }
        return cuts.min()
    }

    /// Cuts at the first reply marker; a forward's own From:/Date: header block is not one.
    static func stripQuotedReply(_ text: String) -> String {
        let ns = text as NSString
        var cut = firstMarker(in: text)
        if let fwd = forwardMarker.firstMatch(in: text, range: full(text)), cut == nil || fwd.range.location <= cut! {
            let afterMarker = fwd.range.location + fwd.range.length
            // The newline ending the marker line must be consumed before the header block starts.
            let rest = NSRange(location: afterMarker, length: ns.length - afterMarker)
            let headers = forwardHeaders.firstMatch(in: text, options: [.anchored], range: rest)
            cut = firstMarker(in: text, from: afterMarker + (headers?.range.length ?? 0))
        }
        guard let cut else { return text }
        return ns.substring(to: cut)
    }

    /// Keeps a forwarded message's text but drops the noisy Date/To/Cc header lines under the marker.
    static func tidyForward(_ text: String) -> String {
        guard let fwd = forwardMarker.firstMatch(in: text, range: full(text)) else { return text }
        let ns = text as NSString
        let afterMarker = fwd.range.location + fwd.range.length
        let rest = NSRange(location: afterMarker, length: ns.length - afterMarker)
        guard let headers = forwardHeaders.firstMatch(in: text, options: [.anchored], range: rest) else { return text }
        let block = ns.substring(with: headers.range)
        let kept = block.components(separatedBy: "\n").filter { line in
            let t = line.trimmingCharacters(in: .whitespaces).lowercased()
            return !(t.hasPrefix("date:") || t.hasPrefix("sent:") || t.hasPrefix("to:") || t.hasPrefix("cc:"))
        }.joined(separator: "\n")
        let head = ns.substring(to: fwd.range.location) + "Forwarded message:"
        return head + "\n" + kept + ns.substring(from: afterMarker + headers.range.length)
    }

    // MARK: Pieces

    static func shortenURLs(_ line: String) -> String {
        replace(#"<?https?://[^\s>]{60,}>?"#, in: line, with: "[link]")
    }

    private static let entities: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "ndash": "-", "mdash": "-",
        "hellip": "...", "rsquo": "'", "lsquo": "'", "rdquo": "\"", "ldquo": "\"", "copy": "(c)", "zwnj": "", "zwj": "",
        "middot": "·", "bull": "·", "trade": "(tm)", "reg": "(r)", "euro": "EUR",
    ]

    static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        let re = regex(#"&(#x[0-9a-fA-F]+|#[0-9]+|[a-zA-Z]+);"#, [])
        var out = text
        for m in re.matches(in: text, range: full(text)).reversed() {
            guard let whole = Range(m.range, in: out), let body = Range(m.range(at: 1), in: out) else { continue }
            let name = String(out[body])
            var replacement: String?
            if name.hasPrefix("#x") || name.hasPrefix("#X") {
                replacement = UInt32(name.dropFirst(2), radix: 16).flatMap(Unicode.Scalar.init).map { String(Character($0)) }
            } else if name.hasPrefix("#") {
                replacement = UInt32(name.dropFirst()).flatMap(Unicode.Scalar.init).map { String(Character($0)) }
            } else {
                replacement = entities[name.lowercased()]
            }
            if let replacement { out.replaceSubrange(whole, with: replacement) }
        }
        return out
    }

    private static func regex(_ pattern: String, _ options: NSRegularExpression.Options) -> NSRegularExpression {
        // Every pattern here is a literal in this file, so a failure is a programmer error.
        try! NSRegularExpression(pattern: pattern, options: options)
    }

    private static func full(_ s: String) -> NSRange { NSRange(location: 0, length: (s as NSString).length) }

    private static func replace(_ pattern: String, in text: String, with template: String) -> String {
        regex(pattern, []).stringByReplacingMatches(in: text, range: full(text), withTemplate: template)
    }
}
