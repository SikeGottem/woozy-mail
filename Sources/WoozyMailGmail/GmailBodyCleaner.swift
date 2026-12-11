// Turns a raw Gmail message body (text/plain or HTML) into short clean plain text: no quoted replies, tracking pixels or long URL junk.
import Foundation
import WoozyMailCore

/// Public so the IMAP provider cleans bodies with exactly the same rules.
public enum GmailBodyCleaner {
    public static let limit = BodyText.limit
    private static let rawCap = 400_000

    /// Cleans a decoded body. `isHTML` says whether it came from a text/html part.
    public static func clean(_ raw: String, isHTML: Bool, limit: Int = GmailBodyCleaner.limit) -> String {
        let result = runStages(raw, isHTML: isHTML, needQuoted: false)
        // Links keep their full address so they can be clicked; the view shows the words or the site name instead.
        return BodyText.tidy(result.keptText, reflow: !result.html, limit: limit)
    }

    /// The quoted earlier mail `clean` cut from the end of a reply, tidied the same way, so the reader can ask to see it.
    /// Nil when nothing was cut, or when the cut was not simply the end of the message (quoted lines mixed through the reply).
    public static func quoted(_ raw: String, isHTML: Bool, limit: Int = BodyText.quoteLimit) -> String? {
        let result = runStages(raw, isHTML: isHTML, needQuoted: true)
        return extractQuoted(from: result, limit: limit)
    }

    /// Cleans a decoded body and extracts its cut quoted tail in one pass, skipping the keep-quotes pass when nothing was cut.
    public static func cleanAndQuoted(_ raw: String, isHTML: Bool, limit: Int = GmailBodyCleaner.limit,
                                      quoteLimit: Int = BodyText.quoteLimit) -> (body: String, quoted: String?) {
        let result = runStages(raw, isHTML: isHTML, needQuoted: true)
        let body = BodyText.tidy(result.keptText, reflow: !result.html, limit: limit)
        let quoted = extractQuoted(from: result, limit: quoteLimit)
        return (body, quoted)
    }

    private struct StageResult {
        var keptText: String
        var wholeText: String?
        var html: Bool
    }

    private static func extractQuoted(from result: StageResult, limit: Int) -> String? {
        guard let wholeText = result.wholeText, wholeText.count > result.keptText.count,
              wholeText.hasPrefix(result.keptText) else { return nil }
        let tail = BodyText.tidy(String(wholeText.dropFirst(result.keptText.count)), reflow: !result.html, limit: limit)
        return tail.isEmpty ? nil : tail
    }

    /// Everything `clean` does before its last tidy. Runs the keep-quotes pass only when requested and something was actually cut.
    private static func runStages(_ raw: String, isHTML: Bool, needQuoted: Bool) -> StageResult {
        let capped = String(raw.prefix(rawCap))
        let html = isHTML || looksLikeHTML(capped)
        if html {
            let preStripped = stripHTMLNoise(capped)
            var strippedHTMLBlock = false
            var modifiedHTML = false
            let withoutQuotesHTML = dropQuotedBlocks(preStripped, didStrip: &strippedHTMLBlock, didModify: &modifiedHTML)
            let normalised = BodyText.normaliseSpaces(finishHTMLToText(withoutQuotesHTML))
            var strippedText = false
            let keptText = finishTextStages(normalised, keepQuotes: false, didStrip: &strippedText)
            guard needQuoted, strippedHTMLBlock || strippedText else {
                return StageResult(keptText: keptText, wholeText: nil, html: true)
            }
            var ignored = false
            let wholeText: String
            if !modifiedHTML {
                wholeText = finishTextStages(normalised, keepQuotes: true, didStrip: &ignored)
            } else {
                let wholeNormalised = BodyText.normaliseSpaces(finishHTMLToText(preStripped))
                wholeText = finishTextStages(wholeNormalised, keepQuotes: true, didStrip: &ignored)
            }
            return StageResult(keptText: keptText, wholeText: wholeText, html: true)
        } else {
            let normalised = BodyText.normaliseSpaces(capped)
            var strippedText = false
            let keptText = finishTextStages(normalised, keepQuotes: false, didStrip: &strippedText)
            guard needQuoted, strippedText else {
                return StageResult(keptText: keptText, wholeText: nil, html: false)
            }
            var ignored = false
            let wholeText = finishTextStages(normalised, keepQuotes: true, didStrip: &ignored)
            return StageResult(keptText: keptText, wholeText: wholeText, html: false)
        }
    }

    private static func finishTextStages(_ normalised: String, keepQuotes: Bool, didStrip: inout Bool) -> String {
        var text = normalised
        if !keepQuotes { text = stripQuotedReply(text, didStrip: &didStrip) }
        text = tidyForward(text)
        let lines = text.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .compactMap { line -> String? in
                if line.hasPrefix(">") {
                    if !keepQuotes { didStrip = true; return nil }
                    return String(line.drop { $0 == ">" || $0 == " " })
                }
                if line.hasPrefix("["), imageLineRegex.firstMatch(in: line, range: full(line)) != nil { return nil }
                return line
            }
        let joined = lines.joined(separator: "\n")
        return multiSpaceRegex.stringByReplacingMatches(in: joined, range: full(joined), withTemplate: " ")
    }

    // MARK: Precompiled patterns

    private static let imageLineRegex = regex(#"^\[image:[^\]]*\]$"#, [.caseInsensitive])
    private static let multiSpaceRegex = regex(#"[ \t]{2,}"#, [])
    private static let looksLikeHTMLRegex = regex(#"<(html|body|div|p|table|br|span)\b"#, [.caseInsensitive])
    private static let htmlCommentRegex = regex(#"<!--.*?-->"#, [.dotMatchesLineSeparators])
    private static let htmlHiddenElementRegex = regex(#"<(script|style|head|title)\b.*?</\1\s*>"#, [.dotMatchesLineSeparators, .caseInsensitive])
    private static let imgTagRegex = regex(#"<img\b[^>]*>"#, [.caseInsensitive])
    private static let brTagRegex = regex(#"<br\s*/?>"#, [.caseInsensitive])
    private static let blockTagRegex = regex(#"</?(p|div|tr|li|ul|ol|table|h[1-6]|blockquote|hr)\b[^>]*>"#, [.caseInsensitive])
    private static let tableCellCloseRegex = regex(#"</t[dh]\s*>"#, [.caseInsensitive])
    private static let anyTagRegex = regex(#"<[^>]*>"#, [])
    private static let anchorTagRegex = regex(#"<a\b[^>]*?\bhref\s*=\s*(?:"([^"]*)"|'([^']*)')[^>]*>(.*?)</a\s*>"#, [.dotMatchesLineSeparators, .caseInsensitive])
    private static let whitespaceRunRegex = regex(#"\s+"#, [])
    private static let quoteDivRegex = regex(#"<div\b[^>]*class\s*=\s*["'][^"']*(gmail_quote|yahoo_quoted)[^"']*["'][^>]*>"#, [.caseInsensitive])
    private static let innerBlockquoteRegex = regex(#"<blockquote\b[^>]*>((?:(?!<blockquote\b).)*?)</blockquote\s*>"#, [.dotMatchesLineSeparators, .caseInsensitive])
    private static let longURLRegex = regex(#"<?https?://[^\s>]{60,}>?"#, [])

    // MARK: HTML

    static func looksLikeHTML(_ text: String) -> Bool {
        looksLikeHTMLRegex.firstMatch(in: text, range: full(text)) != nil
    }

    static func htmlToText(_ html: String, keepQuotes: Bool = false) -> String {
        var s = stripHTMLNoise(html)
        if !keepQuotes {
            var ignoredStrip = false
            var ignoredMod = false
            s = dropQuotedBlocks(s, didStrip: &ignoredStrip, didModify: &ignoredMod)
        }
        return finishHTMLToText(s)
    }

    private static func stripHTMLNoise(_ html: String) -> String {
        var s = html
        s = htmlCommentRegex.stringByReplacingMatches(in: s, range: full(s), withTemplate: "")
        s = htmlHiddenElementRegex.stringByReplacingMatches(in: s, range: full(s), withTemplate: "")
        // Tracking pixels and every other image: dropped whole.
        s = imgTagRegex.stringByReplacingMatches(in: s, range: full(s), withTemplate: "")
        return s
    }

    private static func finishHTMLToText(_ html: String) -> String {
        var s = nameLinks(html)
        s = brTagRegex.stringByReplacingMatches(in: s, range: full(s), withTemplate: "\n")
        s = blockTagRegex.stringByReplacingMatches(in: s, range: full(s), withTemplate: "\n")
        s = tableCellCloseRegex.stringByReplacingMatches(in: s, range: full(s), withTemplate: " ")
        s = anyTagRegex.stringByReplacingMatches(in: s, range: full(s), withTemplate: "")
        return decodeEntities(s)
    }

    /// Rewrites `<a href="address">words</a>` as "[words](address)", so the link survives tag stripping and can be clicked later.
    /// A link around nothing but an image is dropped; a link whose words are its own address is left as the address.
    static func nameLinks(_ html: String) -> String {
        let matches = anchorTagRegex.matches(in: html, range: full(html))
        guard !matches.isEmpty else { return html }
        let ns = html as NSString
        var out = ""
        out.reserveCapacity(html.utf8.count)
        var cursor = html.startIndex
        for match in matches {
            guard let whole = Range(match.range, in: html), whole.lowerBound >= cursor else { continue }
            out.append(contentsOf: html[cursor..<whole.lowerBound])
            let hrefRange = match.range(at: 1).location != NSNotFound ? match.range(at: 1) : match.range(at: 2)
            let href = decodeEntities(ns.substring(with: hrefRange)).trimmingCharacters(in: .whitespacesAndNewlines)
            let inner = ns.substring(with: match.range(at: 3))
            let innerNoTags = anyTagRegex.stringByReplacingMatches(in: inner, range: full(inner), withTemplate: " ")
            var words = decodeEntities(innerNoTags)
            words = whitespaceRunRegex.stringByReplacingMatches(in: words, range: full(words), withTemplate: " ")
                .trimmingCharacters(in: .whitespaces)
            words = words.replacingOccurrences(of: "[", with: "(").replacingOccurrences(of: "]", with: ")")
            let lower = href.lowercased()
            let linkable = (lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("mailto:"))
                && !href.contains(" ") && !href.contains(")")
            if words.isEmpty {
                // Dropped whole.
            } else if !linkable || words.lowercased().hasPrefix("http") || lower == "mailto:" + words.lowercased() {
                out.append(words)
            } else {
                out.append("[")
                out.append(words)
                out.append("](")
                out.append(href)
                out.append(")")
            }
            cursor = whole.upperBound
        }
        out.append(contentsOf: html[cursor...])
        return out
    }

    /// Removes Gmail/Yahoo quote wrappers and blockquotes, except a quote that is really a forward.
    private static func dropQuotedBlocks(_ html: String, didStrip: inout Bool, didModify: inout Bool) -> String {
        var s = html
        // A gmail_quote div runs to the end of the message in practice, so cut from its start.
        if let m = quoteDivRegex.firstMatch(in: s, range: full(s)), let r = Range(m.range, in: s) {
            let tail = String(s[r.upperBound...])
            let tailText = decodeEntities(anyTagRegex.stringByReplacingMatches(in: tail, range: full(tail), withTemplate: ""))
            didModify = true
            if startsWithForward(tailText) {
                s.removeSubrange(r)
            } else {
                didStrip = true
                s = String(s[..<r.lowerBound])
            }
        }
        // Innermost blockquotes first, repeated until none are left.
        for _ in 0..<20 {
            let matches = innerBlockquoteRegex.matches(in: s, range: full(s))
            if matches.isEmpty { break }
            var out = ""
            out.reserveCapacity(s.utf8.count)
            var cursor = s.startIndex
            for m in matches {
                guard let whole = Range(m.range, in: s), let body = Range(m.range(at: 1), in: s),
                      whole.lowerBound >= cursor else { continue }
                out.append(contentsOf: s[cursor..<whole.lowerBound])
                let content = String(s[body])
                let plain = anyTagRegex.stringByReplacingMatches(in: content, range: full(content), withTemplate: "")
                didModify = true
                if startsWithForward(decodeEntities(plain)) {
                    out.append(content)
                } else {
                    didStrip = true
                }
                cursor = whole.upperBound
            }
            out.append(contentsOf: s[cursor...])
            s = out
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
        var ignored = false
        return stripQuotedReply(text, didStrip: &ignored)
    }

    private static func stripQuotedReply(_ text: String, didStrip: inout Bool) -> String {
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
        didStrip = true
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
        longURLRegex.stringByReplacingMatches(in: line, range: full(line), withTemplate: "[link]")
    }

    private static let entities: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "ndash": "-", "mdash": "-",
        "hellip": "...", "rsquo": "'", "lsquo": "'", "rdquo": "\"", "ldquo": "\"", "copy": "(c)", "zwnj": "", "zwj": "",
        "middot": "·", "bull": "·", "trade": "(tm)", "reg": "(r)", "euro": "EUR",
    ]

    static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        let bytes = Array(text.utf8)
        let count = bytes.count
        var out: [UInt8] = []
        var cursor = 0
        var i = 0
        while i < count {
            guard bytes[i] == UInt8(ascii: "&") else {
                i += 1
                continue
            }
            let bodyStart = i + 1
            guard bodyStart < count else { break }
            var j = bodyStart
            var replacement: String?
            if bytes[j] == UInt8(ascii: "#") {
                j += 1
                if j < count, bytes[j] == UInt8(ascii: "x") || bytes[j] == UInt8(ascii: "X") {
                    j += 1
                    let digitsStart = j
                    var value: UInt32 = 0
                    var overflow = false
                    while j < count, let digit = hexValue(bytes[j]) {
                        let (m, mo) = value.multipliedReportingOverflow(by: 16)
                        let (a, ao) = m.addingReportingOverflow(digit)
                        if mo || ao { overflow = true } else { value = a }
                        j += 1
                    }
                    if j > digitsStart, j < count, bytes[j] == UInt8(ascii: ";"), !overflow {
                        replacement = Unicode.Scalar(value).map { String(Character($0)) }
                    }
                } else {
                    let digitsStart = j
                    var value: UInt32 = 0
                    var overflow = false
                    while j < count, bytes[j] >= UInt8(ascii: "0"), bytes[j] <= UInt8(ascii: "9") {
                        let (m, mo) = value.multipliedReportingOverflow(by: 10)
                        let (a, ao) = m.addingReportingOverflow(UInt32(bytes[j] - UInt8(ascii: "0")))
                        if mo || ao { overflow = true } else { value = a }
                        j += 1
                    }
                    if j > digitsStart, j < count, bytes[j] == UInt8(ascii: ";"), !overflow {
                        replacement = Unicode.Scalar(value).map { String(Character($0)) }
                    }
                }
            } else if isASCIILetter(bytes[j]) {
                while j < count, isASCIILetter(bytes[j]) { j += 1 }
                if j < count, bytes[j] == UInt8(ascii: ";") {
                    let name = String(decoding: bytes[bodyStart..<j], as: UTF8.self).lowercased()
                    replacement = entities[name]
                }
            }
            if let replacement {
                if out.isEmpty { out.reserveCapacity(count) }
                out.append(contentsOf: bytes[cursor..<i])
                out.append(contentsOf: replacement.utf8)
                i = j + 1
                cursor = i
            } else {
                i = bodyStart
            }
        }
        if cursor == 0 { return text }
        out.append(contentsOf: bytes[cursor..<count])
        return String(decoding: out, as: UTF8.self)
    }

    private static func isASCIILetter(_ c: UInt8) -> Bool {
        (c >= UInt8(ascii: "a") && c <= UInt8(ascii: "z")) || (c >= UInt8(ascii: "A") && c <= UInt8(ascii: "Z"))
    }

    private static func hexValue(_ c: UInt8) -> UInt32? {
        switch c {
        case UInt8(ascii: "0")...UInt8(ascii: "9"): return UInt32(c - UInt8(ascii: "0"))
        case UInt8(ascii: "a")...UInt8(ascii: "f"): return UInt32(c - UInt8(ascii: "a") + 10)
        case UInt8(ascii: "A")...UInt8(ascii: "F"): return UInt32(c - UInt8(ascii: "A") + 10)
        default: return nil
        }
    }

    private static func regex(_ pattern: String, _ options: NSRegularExpression.Options) -> NSRegularExpression {
        // Every pattern here is a literal in this file, so a failure is a programmer error.
        try! NSRegularExpression(pattern: pattern, options: options)
    }

    private static func full(_ s: String) -> NSRange { NSRange(location: 0, length: (s as NSString).length) }
}
