// Decides which web addresses the event page reader may fetch: https on the normal port, a real public host name, and only public IP addresses once that name is resolved.
import Foundation

/// One resolved IP address, as its raw bytes: 4 for IPv4, 16 for IPv6.
struct IPAddress: Hashable, Sendable, CustomStringConvertible {
    let bytes: [UInt8]

    init?(bytes: [UInt8]) {
        guard bytes.count == 4 || bytes.count == 16 else { return nil }
        self.bytes = bytes
    }

    /// Strict dotted-quad IPv4 ("203.0.113.7") or any IPv6 text form, as `inet_pton` reads them. Used by tests and fakes.
    init?(_ text: String) {
        var v4 = in_addr()
        if inet_pton(AF_INET, text, &v4) == 1 {
            self.bytes = withUnsafeBytes(of: &v4) { Array($0) }
            return
        }
        var v6 = in6_addr()
        if inet_pton(AF_INET6, text, &v6) == 1 {
            self.bytes = withUnsafeBytes(of: &v6) { Array($0) }
            return
        }
        return nil
    }

    var isV4: Bool { bytes.count == 4 }

    var description: String { isV4 ? bytes.map(String.init).joined(separator: ".") : stride(from: 0, to: 16, by: 2).map { String(format: "%x", Int(bytes[$0]) << 8 | Int(bytes[$0 + 1])) }.joined(separator: ":") }

    /// True only for an address on the open internet. Everything that reaches this Mac itself, the local network, the
    /// carrier's network or a group of machines is false, including an IPv6 address that only wraps one of those IPv4 ones.
    var isPublic: Bool {
        isV4 ? Self.isPublicV4(bytes) : Self.isPublicV6(bytes)
    }

    private static func isPublicV4(_ b: [UInt8]) -> Bool {
        switch (b[0], b[1]) {
        case (0, _): return false                       // 0.0.0.0/8, "this network", including the unspecified address
        case (10, _): return false                      // 10/8 private
        case (100, 64...127): return false              // 100.64/10 carrier-grade NAT
        case (127, _): return false                     // 127/8 loopback
        case (169, 254): return false                   // 169.254/16 link-local, where cloud metadata services live
        case (172, 16...31): return false               // 172.16/12 private
        case (192, 168): return false                   // 192.168/16 private
        case (192, 0) where b[2] == 0: return false     // 192.0.0/24 protocol assignments
        case (198, 18...19): return false               // 198.18/15 benchmarking
        case (224...255, _): return false               // 224/4 multicast, 240/4 reserved and the broadcast address
        default: return true
        }
    }

    private static func isPublicV6(_ b: [UInt8]) -> Bool {
        let head = b.prefix(10)
        if b.allSatisfy({ $0 == 0 }) { return false }                                     // :: unspecified
        if b.prefix(15).allSatisfy({ $0 == 0 }) && b[15] == 1 { return false }            // ::1 loopback
        if b[0] == 0xFE && b[1] & 0xC0 == 0x80 { return false }                           // fe80::/10 link-local
        if b[0] == 0xFE && b[1] & 0xC0 == 0xC0 { return false }                           // fec0::/10 old site-local
        if b[0] & 0xFE == 0xFC { return false }                                           // fc00::/7 unique-local
        if b[0] == 0xFF { return false }                                                  // ff00::/8 multicast
        let wrapped = Array(b[12...15])
        if head.allSatisfy({ $0 == 0 }) && b[10] == 0xFF && b[11] == 0xFF {               // ::ffff:a.b.c.d IPv4-mapped
            return isPublicV4(wrapped)
        }
        if b.prefix(12).allSatisfy({ $0 == 0 }) { return isPublicV4(wrapped) }            // ::a.b.c.d old IPv4-compatible
        if b.prefix(12) == [0x00, 0x64, 0xFF, 0x9B, 0, 0, 0, 0, 0, 0, 0, 0] {             // 64:ff9b::/96 NAT64
            return isPublicV4(wrapped)
        }
        if b[0] == 0x20 && b[1] == 0x02 { return isPublicV4(Array(b[2...5])) }            // 2002::/16 6to4
        return true
    }
}

/// The checks every address goes through before it is fetched, the first one and every redirect alike.
///
/// What this covers: the address itself (scheme, port, user name or password, a host written as an IP number in any
/// notation, local-only names) and every address the host name resolves to at the moment of checking.
///
/// What it does not cover: the system resolves the name again when it connects, so a name whose DNS answer changes between
/// the check and the connection (DNS rebinding with a very short TTL) can still reach a private address. A proxy set in
/// System Settings resolves names itself, so the check applies to this Mac's view of the name only. Closing those gaps would
/// mean connecting to the checked address directly, which URLSession does not offer for https.
enum AddressPolicy {
    /// Names that only ever mean something on this Mac or the local network.
    static let localSuffixes = [".local", ".internal", ".lan", ".home", ".localhost", ".test"]

    /// The address rebuilt from its checked parts, so what is fetched is exactly what was checked; nil when it is refused.
    static func checked(_ url: URL) -> URL? {
        guard url.scheme?.lowercased() == "https" else { return nil }
        guard url.user == nil, url.password == nil else { return nil }
        if let port = url.port, port != 443 { return nil }
        guard let host = hostName(of: url), var parts = URLComponents(url: url, resolvingAgainstBaseURL: true) else { return nil }
        // The path and query are kept exactly as the parser read them; only the parts that were checked are written back,
        // so no hostile escape in a path is ever handed to a setter that could trap on it.
        parts.scheme = "https"
        parts.user = nil
        parts.password = nil
        parts.port = nil
        parts.fragment = nil
        parts.host = host
        if parts.percentEncodedPath.isEmpty { parts.percentEncodedPath = "/" }
        return parts.url
    }

    /// The host in lower case without a trailing dot, or nil when it is not a public-looking name.
    static func hostName(of url: URL) -> String? {
        // The host as it goes on the wire: an international name in its xn-- form, and any %-escape left visible, since
        // "ex%61mple.com" would be checked as one name and could be sent as another.
        guard let raw = URLComponents(url: url, resolvingAgainstBaseURL: true)?.encodedHost, !raw.contains("%") else { return nil }
        var host = raw.lowercased()
        if host.hasSuffix(".") { host.removeLast() }
        guard !host.isEmpty, host.count <= 253 else { return nil }
        // Letters, digits, hyphens and dots only.
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-.")
        guard host.unicodeScalars.allSatisfy(allowed.contains) else { return nil }
        guard !isIPLiteral(host) else { return nil }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, labels.allSatisfy({ !$0.isEmpty && $0.count <= 63 }) else { return nil }
        guard host != "localhost", !localSuffixes.contains(where: { host.hasSuffix($0) }) else { return nil }
        // No top-level domain is a number, so a name ending in one is an address in disguise.
        if let last = labels.last, last.allSatisfy(\.isNumber) || last.hasPrefix("0x") { return nil }
        return host
    }

    /// True for a host written as an IP address in any form the system would accept: IPv6, dotted IPv4, and the decimal,
    /// hex, octal and shortened forms ("2130706433", "0x7f000001", "0177.0.0.1", "127.1") that `inet_aton` also reads.
    static func isIPLiteral(_ host: String) -> Bool {
        if host.contains(":") { return true }
        var v4 = in_addr()
        return inet_aton(host, &v4) != 0
    }
}
