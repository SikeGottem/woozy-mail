// Finds and removes tracking pixels (open-trackers) from an email's HTML before it is drawn, and counts them for the quiet "Blocked N trackers" note.
import Foundation

/// Removes pictures that exist only to tell a sender the email was opened. This works even when pictures are allowed to load,
/// so "load pictures" no longer means "tell every sender". Everything here is a heuristic: it errs toward keeping a picture.
///
/// What counts as a tracker (only an `<img>` that would be fetched from the web, `http(s)://` or `//`):
/// - one pixel or less in both directions, or zero in either (`width="1" height="1"`, `style="width:0"`), by attribute or inline style;
/// - hidden outright (`display:none`, `visibility:hidden`, `opacity:0` inline);
/// - an address on a well-known open-tracking host (and, for hosts that also serve real pictures, a path that marks an open pixel).
///
/// What is left alone on purpose: pictures with no web address (an inline `data:` or `cid:` spacer is harmless, nothing is fetched,
/// so it is neither removed nor counted); a thin line such as `width="1" height="40"`; and CSS `background-image` on tiny
/// elements, which is skipped as too easy to get wrong.
enum Trackers {
    /// What `strip` found: the HTML without the trackers, and how many `<img>` tags went.
    struct Result: Equatable {
        var html: String
        var count: Int
    }

    /// The note under the pictures line: nothing for none.
    static func note(_ count: Int) -> String? {
        count <= 0 ? nil : (count == 1 ? "Blocked 1 tracker" : "Blocked \(count) trackers")
    }

    /// Removes the tracking pixels from `html` and says how many. Normal images are returned untouched.
    static func strip(_ html: String) -> Result {
        guard html.range(of: "<img", options: .caseInsensitive) != nil else { return Result(html: html, count: 0) }
        let ns = html as NSString
        var out = html
        var count = 0
        for match in imageTag.matches(in: html, range: NSRange(location: 0, length: ns.length)).reversed() {
            let tag = ns.substring(with: match.range)
            guard isTracker(tag), let range = Range(match.range, in: out) else { continue }
            out.removeSubrange(range)
            count += 1
        }
        return Result(html: out, count: count)
    }

    // MARK: Deciding

    /// An `<img ...>` tag, taking quoted values whole so a ">" inside one does not end it early.
    private static let imageTag = try! NSRegularExpression(pattern: #"<img\b(?:[^>"']|"[^"]*"|'[^']*')*>"#, options: [.caseInsensitive])

    static func isTracker(_ tag: String) -> Bool {
        guard let source = attribute("src", in: tag), let url = webURL(source) else { return false }
        if isHidden(tag) || isTiny(tag) { return true }
        return isKnownTracker(url)
    }

    /// The address when it is fetched from the web, else nil: relative, `data:` and `cid:` pictures load nothing.
    private static func webURL(_ source: String) -> URL? {
        let text = source.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = text.lowercased()
        guard lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("//") else { return nil }
        let full = lower.hasPrefix("//") ? "https:" + text : text
        guard let url = URL(string: full), url.host != nil else { return nil }
        return url
    }

    private static let displayNoneRegex = try! NSRegularExpression(pattern: #"(^|;)\s*display\s*:\s*none\b"#, options: [.caseInsensitive])
    private static let visibilityHiddenRegex = try! NSRegularExpression(pattern: #"(^|;)\s*visibility\s*:\s*hidden\b"#, options: [.caseInsensitive])
    private static let opacityZeroRegex = try! NSRegularExpression(pattern: #"(^|;)\s*opacity\s*:\s*0(\.0+)?\s*(;|!|$)"#, options: [.caseInsensitive])
    private static let cssWidthRegex = try! NSRegularExpression(pattern: #"(^|;)\s*width\s*:\s*[^;]+"#, options: [.caseInsensitive])
    private static let cssHeightRegex = try! NSRegularExpression(pattern: #"(^|;)\s*height\s*:\s*[^;]+"#, options: [.caseInsensitive])
    private static let cssPixelValueRegex = try! NSRegularExpression(pattern: #"^\d+(\.\d+)?(px)?$"#, options: [.caseInsensitive])
    private static let commonAttributeRegexes: [String: NSRegularExpression] = [
        "src": try! NSRegularExpression(pattern: #"(?i)(?<![\w-])src\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))"#),
        "style": try! NSRegularExpression(pattern: #"(?i)(?<![\w-])style\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))"#),
        "width": try! NSRegularExpression(pattern: #"(?i)(?<![\w-])width\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))"#),
        "height": try! NSRegularExpression(pattern: #"(?i)(?<![\w-])height\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))"#),
    ]

    private static func isHidden(_ tag: String) -> Bool {
        guard let style = attribute("style", in: tag) else { return false }
        let range = NSRange(location: 0, length: (style as NSString).length)
        if displayNoneRegex.firstMatch(in: style, range: range) != nil { return true }
        if visibilityHiddenRegex.firstMatch(in: style, range: range) != nil { return true }
        return opacityZeroRegex.firstMatch(in: style, range: range) != nil
    }

    /// Both sides one pixel or less, or either side zero. A set size in the inline style wins over the attribute.
    private static func isTiny(_ tag: String) -> Bool {
        let style = attribute("style", in: tag) ?? ""
        let width = cssPixels(cssWidthRegex, in: style) ?? htmlPixels(attribute("width", in: tag))
        let height = cssPixels(cssHeightRegex, in: style) ?? htmlPixels(attribute("height", in: tag))
        if width == 0 || height == 0 { return true }
        switch (width, height) {
        case let (w?, h?): return w <= 1 && h <= 1
        case let (w?, nil): return w <= 1
        case let (nil, h?): return h <= 1
        default: return false
        }
    }

    private static func htmlPixels(_ value: String?) -> Double? {
        guard let value else { return nil }
        let text = value.trimmingCharacters(in: .whitespaces).lowercased()
        guard !text.hasSuffix("%") else { return nil }
        return Double(text.replacingOccurrences(of: "px", with: "").trimmingCharacters(in: .whitespaces))
    }

    private static func cssPixels(_ regex: NSRegularExpression, in style: String) -> Double? {
        guard !style.isEmpty else { return nil }
        let ns = style as NSString
        guard let match = regex.firstMatch(in: style, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let chunk = ns.substring(with: match.range).lowercased()
        let value = chunk.split(separator: ":", maxSplits: 1).last.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        let cleaned = value.replacingOccurrences(of: "!important", with: "").trimmingCharacters(in: .whitespaces)
        // Only plain pixels or a bare 0 are understood; "auto", "%" and "em" say nothing about being a pixel.
        guard cssPixelValueRegex.firstMatch(in: cleaned, range: NSRange(location: 0, length: (cleaned as NSString).length)) != nil else { return nil }
        return Double(cleaned.replacingOccurrences(of: "px", with: ""))
    }

    /// The value of an attribute written with quotes, single quotes or none. Matches whole names only ("data-src" is not "src").
    static func attribute(_ name: String, in tag: String) -> String? {
        let regex: NSRegularExpression
        if let cached = commonAttributeRegexes[name.lowercased()] {
            regex = cached
        } else {
            let pattern = #"(?i)(?<![\w-])"# + name + #"\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))"#
            guard let compiled = try? NSRegularExpression(pattern: pattern) else { return nil }
            regex = compiled
        }
        let ns = tag as NSString
        guard let match = regex.firstMatch(in: tag, range: NSRange(location: 0, length: ns.length)) else { return nil }
        for group in 1...3 where match.range(at: group).location != NSNotFound {
            return ns.substring(with: match.range(at: group))
        }
        return nil
    }

    // MARK: Known trackers

    /// A host (and its subdomains) that sends open pixels, with the path starts that mark one. An empty list means the host
    /// does nothing else, so any picture from it is a tracker. A heuristic: it is short on purpose, covers the common mail-merge
    /// and mailing services, and will never be complete. Adding an address here only ever removes a picture, never a link.
    private static let hosts: [(host: String, paths: [String])] = [
        ("sendgrid.net", ["/wf/open", "/trk"]),
        ("list-manage.com", ["/track/open"]),
        ("mandrillapp.com", ["/track/open"]),
        ("mailchimp.com", ["/track/open"]),
        ("hubspotemail.net", ["/e2t/o/", "/e1t/o/"]),
        ("track.hubspot.com", []),
        ("mailtrack.io", []),
        ("yesware.com", ["/t/", "/trk"]),
        ("mailfoogae.appspot.com", []),
        ("track.mixmax.com", []),
        ("rs6.net", ["/on.jsp"]),
        ("klclick.com", []),
        ("klaviyomail.com", ["/open"]),
        ("exacttarget.com", ["/open.aspx"]),
        ("pstmrk.it", ["/open"]),
        ("customeriomail.com", ["/e/o/"]),
        ("awstrack.me", []),
        ("mjt.lu", ["/oo/"]),
        ("emltrk.com", []),
        ("doubleclick.net", []),
        ("google-analytics.com", []),
        ("facebook.com", ["/tr"]),
    ]

    /// Paths that name an open pixel on any host not on the list: "/track/open", "/wf/open", "open.gif", "pixel.gif".
    private static let pixelPath = try! NSRegularExpression(
        pattern: #"(/(track|tracking|trk|wf)/open\b|/open\.(gif|png)$|/pixel\.gif$|/openpixel|/open-tracking)"#,
        options: [.caseInsensitive])

    private static func isKnownTracker(_ url: URL) -> Bool {
        let host = (url.host ?? "").lowercased()
        let path = url.path.lowercased()
        for entry in hosts where host == entry.host || host.hasSuffix("." + entry.host) {
            if entry.paths.isEmpty || entry.paths.contains(where: { startsPath(path, with: $0) }) { return true }
        }
        return pixelPath.firstMatch(in: path, range: NSRange(location: 0, length: (path as NSString).length)) != nil
    }

    /// True when `path` starts with `prefix` and does not run on into a longer word ("/tr" matches "/tr" and "/tr/x", not "/trophy.png").
    private static func startsPath(_ path: String, with prefix: String) -> Bool {
        guard path.hasPrefix(prefix) else { return false }
        if prefix.hasSuffix("/") || path.count == prefix.count { return true }
        let next = path[path.index(path.startIndex, offsetBy: prefix.count)]
        return !(next.isLetter || next.isNumber)
    }
}
