// Decides when an email is a designed layout worth showing as the sender made it, and wraps its HTML in a locked-down page: no scripts, frames or forms, tracking pixels removed, images only over https, or none from the web at all when pictures are off.
import Foundation

public enum BodyHTML {
    /// Raw HTML kept per message is capped here; a bigger one falls back to plain text.
    public static let limit = 1_500_000

    /// True for newsletters, receipts and other laid-out mail: several layout tables together with images or set backgrounds.
    /// A note someone typed in Gmail or Outlook is not, and reads better as plain text in the app's own type.
    public static func isDesigned(_ html: String) -> Bool {
        let lower = html.lowercased()
        let tables = lower.components(separatedBy: "<table").count - 1
        guard tables >= 3 else { return false }
        return lower.contains("<img") || lower.contains("bgcolor") || lower.contains("background")
    }

    /// The email as a complete page for a web view with scripting off. Untrusted input: everything active is stripped here and
    /// then forbidden again by the page's content security policy, so neither layer is trusted alone.
    public static func document(for html: String) -> String {
        var body = html
        for pattern in [
            #"(?is)<script\b.*?</script\s*>"#, #"(?is)<script\b[^>]*>"#,
            #"(?is)<(iframe|object|embed|applet|frame|frameset)\b.*?</\1\s*>"#, #"(?is)<(iframe|object|embed|applet|frame|frameset)\b[^>]*>"#,
            #"(?is)</?form\b[^>]*>"#, #"(?is)<base\b[^>]*>"#, #"(?is)<link\b[^>]*>"#,
            #"(?is)<meta\b[^>]*http-equiv\s*=\s*["']?refresh[^>]*>"#,
            // Inline handlers cannot run with scripting off, but there is no reason to keep them.
            #"(?i)\son[a-z]+\s*=\s*"[^"]*""#, #"(?i)\son[a-z]+\s*=\s*'[^']*'"#,
        ] {
            body = body.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        body = dropTrackingPixels(body)
        // A reply's quoted earlier mail is hidden, as in the plain-text view. A forward is the message itself, so it stays.
        let hideQuotes = body.range(of: "forwarded message", options: .caseInsensitive) == nil
        // The page's own class `wm-quotes` (set by the app when asked to Show quoted text) lifts the rule; nothing in an email can.
        let quoteRule = hideQuotes ? "html:not(.wm-quotes) :is(" + quoteSelectors.joined(separator: ", ") + ") { display: none !important; }" : ""
        let head = """
        <!doctype html><html><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; \(webPictures); style-src 'unsafe-inline'; font-src data:; form-action 'none'; base-uri 'none'">
        <meta name="color-scheme" content="light only">
        <style>
        html, body { margin: 0; padding: 0; background: #ffffff; color: #1c1c1e; color-scheme: light only; }
        body { padding: 16px; font: 15px/1.5 -apple-system, "SF Pro Text", "Helvetica Neue", sans-serif; overflow: hidden; word-wrap: break-word; }
        img { max-width: 100% !important; height: auto; }
        table { max-width: 100% !important; }
        a { color: #1f5fd1; }
        \(quoteRule)
        </style></head><body>
        """
        return head + body + "</body></html>"
    }

    /// What the page hides as earlier quoted mail in a reply.
    public static let quoteSelectors = [".gmail_quote", ".gmail_extra", ".yahoo_quoted", "blockquote[type=cite]"]

    /// True when a page from `document(for:)` hides some quoted earlier mail, so the app can offer Show quoted text.
    public static func hidesQuotes(in page: String) -> Bool {
        guard page.contains("html:not(.wm-quotes)") else { return false }
        let pattern = #"(?is)<[a-z][^>]*\b(class\s*=\s*["'][^"']*\b(gmail_quote|gmail_extra|yahoo_quoted)\b|type\s*=\s*["']?cite\b)"#
        return page.range(of: pattern, options: .regularExpression) != nil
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
        let pattern = #"(?is)(<(img|source|input)\b[^>]*\b(src|srcset)\s*=\s*["']?\s*https:)|(url\(\s*["']?\s*https:)|(\sbackground\s*=\s*["']?\s*https:)"#
        return dropTrackingPixels(html).range(of: pattern, options: .regularExpression) != nil
    }

    /// Removes images that exist only to report an open: one or two pixels in either direction, or hidden outright.
    static func dropTrackingPixels(_ html: String) -> String {
        guard let image = try? NSRegularExpression(pattern: #"<img\b[^>]*>"#, options: [.caseInsensitive]) else { return html }
        var out = html
        let ns = html as NSString
        for match in image.matches(in: html, range: NSRange(location: 0, length: ns.length)).reversed() {
            let tag = ns.substring(with: match.range).lowercased()
            let tiny = tag.range(of: #"\b(width|height)\s*=\s*["']?[0-2](px)?["'\s>/]"#, options: .regularExpression) != nil
                || tag.range(of: #"(width|height)\s*:\s*[0-2](px)?\s*[;"']"#, options: .regularExpression) != nil
            let hidden = tag.range(of: #"display\s*:\s*none|visibility\s*:\s*hidden"#, options: .regularExpression) != nil
            if tiny || hidden, let range = Range(match.range, in: out) { out.removeSubrange(range) }
        }
        return out
    }
}
