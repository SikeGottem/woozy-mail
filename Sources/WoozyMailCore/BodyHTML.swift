// Decides when an email is a designed layout worth showing as the sender made it, and wraps its HTML in a locked-down page: no scripts, frames or forms, tracking pixels removed, images only over https, or none from the web at all when pictures are off.
import Foundation

public enum BodyHTML {
    /// Complete sanitized HTML render metadata returned to bridge consumers.
    public struct RenderResult: Equatable, Sendable {
        public var isDesigned: Bool
        public var hasWebPictures: Bool
        public var hidesQuotes: Bool
        public var sanitizedHtml: String
        public var trackersBlocked: Int
        public var blockedImageCount: Int
    }

    /// Raw HTML kept per message is capped here; a bigger one falls back to plain text.
    public static let limit = 1_500_000

    private static let stripPatterns: [NSRegularExpression] = [
        #"(?is)<script\b.*?</script\s*>"#,
        #"(?is)<script\b[^>]*>"#,
        #"(?is)<(iframe|object|embed|applet|frame|frameset|noscript)\b.*?</\1\s*>"#,
        #"(?is)<(iframe|object|embed|applet|frame|frameset|noscript)\b[^>]*>"#,
        #"(?is)</?form\b[^>]*>"#,
        #"(?is)<base\b[^>]*>"#,
        #"(?is)<link\b[^>]*>"#,
        #"(?is)<meta\b[^>]*http-equiv\s*=\s*["']?refresh[^>]*>"#,
        // Inline handlers cannot run with scripting off, but there is no reason to keep them (quoted or unquoted).
        #"(?i)\son[a-z]+\s*=\s*"[^"]*""#,
        #"(?i)\son[a-z]+\s*=\s*'[^']*'"#,
        #"(?i)\son[a-z]+\s*=\s*[^\s"'=<>`]+"#,
    ].map { try! NSRegularExpression(pattern: $0) }

    private static let unsafeURLAttrRegex = try! NSRegularExpression(
        pattern: #"(?i)\b(href|src|action|formaction|xlink:href)\s*=\s*(?:"\s*(?:javascript|vbscript|data\s*:\s*text/html)[^"]*"|'\s*(?:javascript|vbscript|data\s*:\s*text/html)[^']*'|(?:javascript|vbscript|data\s*:\s*text/html)[^\s"'=<>`]+)"#
    )

    private static let quoteElementRegex = try! NSRegularExpression(
        pattern: #"(?is)<[a-z][^>]*\b(class\s*=\s*["'][^"']*\b(gmail_quote|gmail_extra|yahoo_quoted)\b|type\s*=\s*["']?cite\b)"#
    )
    private static let webPictureRegex = try! NSRegularExpression(
        pattern: #"(?is)(<(img|source|input)\b[^>]*\b(src|srcset)\s*=\s*["']?\s*https:)|(url\(\s*["']?\s*https:)|(\sbackground\s*=\s*["']?\s*https:)"#
    )
    private static let imgTagRegex = try! NSRegularExpression(pattern: #"<img\b[^>]*>"#, options: [.caseInsensitive])
    private static let tinyAttrRegex = try! NSRegularExpression(pattern: #"\b(width|height)\s*=\s*["']?[0-2](px)?["'\s>/]"#, options: [.caseInsensitive])
    private static let tinyStyleRegex = try! NSRegularExpression(pattern: #"(width|height)\s*:\s*[0-2](px)?\s*[;"']"#, options: [.caseInsensitive])
    private static let hiddenStyleRegex = try! NSRegularExpression(pattern: #"display\s*:\s*none|visibility\s*:\s*hidden"#, options: [.caseInsensitive])
    private static let documentPrefix = "<!doctype html><html><head><meta charset=\"utf-8\">\n<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; "

    /// True for newsletters, receipts and other laid-out mail: several layout tables together with images or set backgrounds.
    /// A note someone typed in Gmail or Outlook is not, and reads better as plain text in the app's own type.
    public static func isDesigned(_ html: String) -> Bool {
        var tables = 0
        var searchStart = html.startIndex
        while tables < 3, let range = html.range(of: "<table", options: .caseInsensitive, range: searchStart..<html.endIndex) {
            tables += 1
            searchStart = range.upperBound
        }
        guard tables >= 3 else { return false }
        return html.range(of: "<img", options: .caseInsensitive) != nil
            || html.range(of: "bgcolor", options: .caseInsensitive) != nil
            || html.range(of: "background", options: .caseInsensitive) != nil
    }

    /// The email as a complete page for a web view with scripting off. Untrusted input: everything active is stripped here and
    /// then forbidden again by the page's content security policy, so neither layer is trusted alone.
    public static func document(for html: String) -> String {
        render(for: html, loadRemoteImages: true, blockTrackers: true).sanitizedHtml
    }

    /// Sanitizes untrusted email HTML, optionally stripping tracking pixels and blocking remote HTTPS images,
    /// and reports accurate `trackersBlocked` and `blockedImageCount` metrics alongside the locked-down page.
    public static func render(for html: String, loadRemoteImages: Bool = true, blockTrackers: Bool = true) -> RenderResult {
        let mutable = NSMutableString(string: html)
        // Run stripPatterns to a bounded fixed point so nested obfuscated tags (e.g. `<scr<script>ipt>`) cannot survive.
        for _ in 0..<4 {
            var replaced = 0
            for regex in stripPatterns {
                replaced += regex.replaceMatches(in: mutable, range: NSRange(location: 0, length: mutable.length), withTemplate: "")
            }
            if replaced == 0 { break }
        }
        unsafeURLAttrRegex.replaceMatches(in: mutable, range: NSRange(location: 0, length: mutable.length), withTemplate: "$1=\"#\"")
        let stripped = mutable as String
        let body: String
        let trackersBlocked: Int
        if blockTrackers {
            let outcome = dropTrackingPixelsCounting(stripped)
            body = outcome.html
            trackersBlocked = outcome.removed
        } else {
            body = stripped
            trackersBlocked = 0
        }
        let bodyNS = body as NSString
        let remoteMatchCount = webPictureRegex.numberOfMatches(in: body, range: NSRange(location: 0, length: bodyNS.length))
        let hasPictures = remoteMatchCount > 0
        // A reply's quoted earlier mail is hidden, as in the plain-text view. A forward is the message itself, so it stays.
        let hideQuotes = body.range(of: "forwarded message", options: .caseInsensitive) == nil
        // The page's own class `wm-quotes` (set by the app when asked to Show quoted text) lifts the rule; nothing in an email can.
        let quoteRule = hideQuotes ? "html:not(.wm-quotes) :is(" + quoteSelectors.joined(separator: ", ") + ") { display: none !important; }" : ""
        let imgRule = loadRemoteImages ? webPictures : ownPictures
        let head = """
        <!doctype html><html><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; \(imgRule); style-src 'unsafe-inline'; font-src data:; form-action 'none'; base-uri 'none'">
        <meta name="color-scheme" content="light only">
        <style>
        html, body { margin: 0; padding: 0; background: #ffffff; color: #1c1c1e; color-scheme: light only; }
        body { padding: 16px; font: 15px/1.5 -apple-system, "SF Pro Text", "Segoe UI", "Helvetica Neue", system-ui, sans-serif; overflow: hidden; word-wrap: break-word; }
        img { max-width: 100% !important; height: auto; }
        table { max-width: 100% !important; }
        a { color: #1f5fd1; }
        \(quoteRule)
        </style></head><body>
        """
        let page = head + body + "</body></html>"
        return RenderResult(
            isDesigned: isDesigned(html),
            hasWebPictures: hasPictures,
            hidesQuotes: hidesQuotes(in: page),
            sanitizedHtml: page,
            trackersBlocked: trackersBlocked,
            blockedImageCount: loadRemoteImages ? 0 : remoteMatchCount
        )
    }

    /// What the page hides as earlier quoted mail in a reply.
    public static let quoteSelectors = [".gmail_quote", ".gmail_extra", ".yahoo_quoted", "blockquote[type=cite]"]

    /// True when a page from `document(for:)` hides some quoted earlier mail, so the app can offer Show quoted text.
    public static func hidesQuotes(in page: String) -> Bool {
        guard page.contains("html:not(.wm-quotes)") else { return false }
        let ns = page as NSString
        return quoteElementRegex.firstMatch(in: page, range: NSRange(location: 0, length: ns.length)) != nil
    }

    /// The page's rule for pictures when they may come from the web: over https, or written into the email itself.
    static let webPictures = "img-src https: data:"
    /// The rule with pictures off: only those written into the email itself. Nothing is fetched, so the sender learns nothing.
    static let ownPictures = "img-src data:"

    /// A page from `document(for:)` with pictures from the web off: its own rule is swapped for one that allows none. The app's
    /// rule comes before the email's words, and any rule the email carries can only narrow it further, never widen it.
    public static func withoutWebPictures(_ page: String) -> String {
        guard let range = page.range(of: webPictures) else { return page }
        return page.replacingCharacters(in: range, with: ownPictures)
    }

    /// True when the email has a picture that would come from the web (over https; nothing else would load), once tracking
    /// pixels are gone: an image, a set of image sources, or a background.
    public static func hasWebPictures(_ html: String) -> Bool {
        let target = html.hasPrefix(documentPrefix) ? html : dropTrackingPixels(html)
        let ns = target as NSString
        return webPictureRegex.firstMatch(in: target, range: NSRange(location: 0, length: ns.length)) != nil
    }

    /// Removes images that exist only to report an open: one or two pixels in either direction, or hidden outright.
    static func dropTrackingPixels(_ html: String) -> String {
        dropTrackingPixelsCounting(html).html
    }

    static func dropTrackingPixelsCounting(_ html: String) -> (html: String, removed: Int) {
        let ns = html as NSString
        let fullRange = NSRange(location: 0, length: ns.length)
        var out: NSMutableString?
        var lastEnd = 0
        var removed = 0
        imgTagRegex.enumerateMatches(in: html, range: fullRange) { match, _, _ in
            guard let match else { return }
            let range = match.range
            let isPixel = tinyAttrRegex.firstMatch(in: html, range: range) != nil
                || tinyStyleRegex.firstMatch(in: html, range: range) != nil
                || hiddenStyleRegex.firstMatch(in: html, range: range) != nil
            if isPixel {
                removed += 1
                let builder = out ?? {
                    let buffer = NSMutableString(capacity: ns.length)
                    out = buffer
                    return buffer
                }()
                if range.location > lastEnd {
                    builder.append(ns.substring(with: NSRange(location: lastEnd, length: range.location - lastEnd)))
                }
                lastEnd = range.location + range.length
            }
        }
        guard let out else { return (html, 0) }
        if lastEnd < ns.length {
            out.append(ns.substring(from: lastEnd))
        }
        return (out as String, removed)
    }
}
