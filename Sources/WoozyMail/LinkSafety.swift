// Decides whether a clicked link is worth a warning (its words name one site but it goes to another, or it goes to a punycode or raw-IP address) and shortens an address for the hover line.
import Darwin
import Foundation
import WoozyMailCore

/// What a link click needs to stop and ask about.
struct LinkWarning: Equatable {
    /// The site the link really goes to.
    var realHost: String
    /// The site its words name, when they name one.
    var shownHost: String?
    var url: URL

    /// "This link goes to X, not Y." Without a shown site: the address is odd on its own.
    var sentence: String {
        if let shownHost { return "This link goes to \(realHost), not \(shownHost)." }
        return "This link goes to \(realHost), an address that is easy to mistake for another."
    }
}

enum LinkSafety {
    /// The warning for a click on `url` whose visible words are `shown`, or nil when the link may open at once.
    /// mailto links are never checked: they open a new email, nothing is fetched.
    static func warning(shown: String?, url: URL) -> LinkWarning? {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https", let host = realHost(of: url) else { return nil }
        if let shownHost = shownHost(in: shown ?? ""), registrableDomain(shownHost) != registrableDomain(host) {
            return LinkWarning(realHost: host, shownHost: shownHost, url: url)
        }
        if isPunycode(host) || isRawIP(host) { return LinkWarning(realHost: host, shownHost: nil, url: url) }
        return nil
    }

    /// The host a browser would really connect to: lowercased, no port, no trailing dot, and never the part before an "@"
    /// (so `https://example.com@evil.example.org/` is evil.example.org).
    static func realHost(of url: URL) -> String? {
        guard let host = url.host(percentEncoded: true), !host.isEmpty else { return nil }
        return normalised(host)
    }

    /// The site named by link words that are an address or a domain ("example.com", "www.example.com/sale", "https://example.com").
    /// Words that are anything else ("Click here", "Mr. Smith", "v2.0", "Read more.") name no site. A file name such as
    /// "report.pdf" does not either, because its ending is not a domain ending.
    static func shownHost(in words: String) -> String? {
        // Strip invisible Unicode format scalars (zero-width spaces, soft hyphens, bidi overrides) before checking.
        let cleaned = String(words.unicodeScalars.filter { $0.properties.generalCategory != .format })
        var text = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 200, !text.contains(where: \.isWhitespace) else { return nil }
        if let range = text.range(of: #"^[a-zA-Z][a-zA-Z0-9+.-]*://"#, options: .regularExpression) { text.removeSubrange(range) }
        if let at = text.firstIndex(of: "@"), let slash = text.firstIndex(of: "/"), at < slash { text = String(text[text.index(after: at)...]) }
        let hostPart = text.prefix { !"/?#:".contains($0) }
        let host = normalised(String(hostPart))
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, labels.allSatisfy({ !$0.isEmpty }) else { return nil }
        let ending = String(labels.last!)
        guard ending.count >= 2, ending.allSatisfy({ $0.isLetter && $0.isASCII }) || ending.hasPrefix("xn--"), !fileEndings.contains(ending) else { return nil }
        guard labels.dropLast().allSatisfy({ $0.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" } }) else { return nil }
        return host
    }

    private static let fileEndings: Set<String> = ["pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "txt", "csv", "png", "jpg", "jpeg", "gif", "zip", "html", "htm", "md"]

    private static func normalised(_ host: String) -> String {
        var h = host.lowercased()
        while h.hasSuffix(".") { h.removeLast() }
        if h.hasPrefix("["), let close = h.firstIndex(of: "]") { return String(h[h.index(after: h.startIndex)..<close]) }
        return h
    }

    /// The part of a host that one owner registers: its last two labels, or its last three when the second-last is a short common
    /// word under a country ending (co.uk, com.au, ac.nz). There is no public-suffix list here, so an odd ending (a `.pvt.k12.ma.us`
    /// school) reads as its last two labels. Sites of one owner under different registered names (a sender's tracking redirect,
    /// `click.mailer-example.net` for words "example.com") are different here, and warn: that is the safe side.
    static func registrableDomain(_ host: String) -> String {
        let labels = normalised(host).split(separator: ".").map(String.init)
        guard labels.count > 2 else { return labels.joined(separator: ".") }
        let last = labels[labels.count - 1], second = labels[labels.count - 2]
        let countryEnding = last.count == 2 && ["co", "com", "org", "net", "gov", "edu", "ac", "ne", "or", "go", "gv", "sch"].contains(second)
        return labels.suffix(countryEnding ? 3 : 2).joined(separator: ".")
    }

    static func isPunycode(_ host: String) -> Bool {
        if host.split(separator: ".").contains(where: { $0.hasPrefix("xn--") }) { return true }
        // Non-ASCII IDN labels or percent-encoded host bytes can spoof ASCII lookalikes too.
        return host.unicodeScalars.contains { !$0.isASCII } || host.contains("%")
    }

    /// A dotted IPv4 address (including octal/hex/shorthand forms accepted by resolvers like `127.1` or `0177.0.0.1`),
    /// a single-number or hex address, or an IPv6 address.
    static func isRawIP(_ host: String) -> Bool {
        guard !host.isEmpty else { return false }
        if host.contains(":") { return true }
        var v4 = in_addr()
        if inet_aton(host, &v4) != 0 { return true }
        var v6 = in6_addr()
        if inet_pton(AF_INET6, host, &v6) == 1 { return true }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        if parts.count == 4, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }) { return true }
        if host.allSatisfy(\.isNumber) { return true }
        return host.hasPrefix("0x") && host.count > 2 && host.dropFirst(2).allSatisfy(\.isHexDigit)
    }

    /// The hover line for a link: host and path without the query, kept short ("example.com/sale/winter…").
    static func hoverLine(for url: URL, limit: Int = 64) -> String {
        guard let scheme = url.scheme?.lowercased() else { return url.absoluteString }
        if scheme == "mailto" { return "mailto:" + String(url.absoluteString.dropFirst(7).prefix { $0 != "?" }) }
        guard scheme == "http" || scheme == "https", let host = realHost(of: url) else { return String(url.absoluteString.prefix(limit)) }
        var path = url.path(percentEncoded: false)
        if path == "/" { path = "" }
        let line = host + path + (url.query == nil ? "" : "?…")
        return line.count <= limit ? line : String(line.prefix(limit - 1)) + "…"
    }
}

extension Array where Element == BodyText.Piece {
    /// The words shown for the link to `url`, for a plain-text message (where a click only says the address).
    func firstNamed(_ url: URL) -> String? {
        for case .link(let label, let target) in self where target == url { return label }
        return nil
    }
}
