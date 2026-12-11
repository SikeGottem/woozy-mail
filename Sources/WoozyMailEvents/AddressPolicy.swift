// Decides which web addresses the event page reader may fetch: https on the normal port, a real public host name, and only public IP addresses once that name is resolved.
import Foundation
#if os(Windows)
import WinSDK
#endif

/// One resolved IP address, as its raw bytes: 4 for IPv4, 16 for IPv6.
struct IPAddress: Hashable, Sendable, CustomStringConvertible {
    let bytes: [UInt8]

    init?(bytes: [UInt8]) {
        guard bytes.count == 4 || bytes.count == 16 else { return nil }
        self.bytes = bytes
    }

    /// Strict dotted-quad IPv4 ("203.0.113.7") or any IPv6 text form, as `inet_pton` reads them. Used by tests and fakes.
    init?(_ text: String) {
        #if os(Windows)
        var v4 = IN_ADDR()
        if inet_pton(AF_INET, text, &v4) == 1 {
            self.bytes = withUnsafeBytes(of: &v4) { Array($0) }
            return
        }
        var v6 = IN6_ADDR()
        if inet_pton(AF_INET6, text, &v6) == 1 {
            self.bytes = withUnsafeBytes(of: &v6) { Array($0) }
            return
        }
        #else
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
        #endif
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
    /// hex, octal and shortened forms ("2130706433", "0x7f000001", "0177.0.0.1", "127.1") that BSD `inet_aton` also reads.
    static func isIPLiteral(_ host: String) -> Bool {
        if host.contains(":") { return true }
        return isBSDIPv4Literal(host)
    }

    /// Pure-Swift equivalent of BSD `inet_aton` (unavailable on Windows): validates 1–4 dot-separated decimal, octal
    /// (`0`-prefixed), or hex (`0x`/`0X`-prefixed) parts against BSD per-position bounds.
    static func isBSDIPv4Literal(_ host: String) -> Bool {
        guard !host.isEmpty else { return false }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...4).contains(parts.count) else { return false }
        var values: [UInt64] = []
        values.reserveCapacity(parts.count)
        for part in parts {
            guard let value = parseBSDIPv4Part(part) else { return false }
            values.append(value)
        }
        switch values.count {
        case 1: return values[0] <= 0xFFFF_FFFF
        case 2: return values[0] <= 0xFF && values[1] <= 0xFF_FFFF
        case 3: return values[0] <= 0xFF && values[1] <= 0xFF && values[2] <= 0xFFFF
        case 4: return values.allSatisfy { $0 <= 0xFF }
        default: return false
        }
    }

    private static func parseBSDIPv4Part(_ part: Substring) -> UInt64? {
        guard !part.isEmpty else { return nil }
        let bytes = Array(part.utf8)
        let radix: UInt64
        let digits: ArraySlice<UInt8>
        if bytes.count >= 2, bytes[0] == UInt8(ascii: "0"), bytes[1] == UInt8(ascii: "x") || bytes[1] == UInt8(ascii: "X") {
            radix = 16
            digits = bytes.dropFirst(2)
        } else if bytes.count > 1, bytes[0] == UInt8(ascii: "0") {
            radix = 8
            digits = bytes.dropFirst(1)
        } else {
            radix = 10
            digits = bytes[...]
        }
        guard !digits.isEmpty else { return nil }
        var value: UInt64 = 0
        for byte in digits {
            let digit: UInt64
            switch byte {
            case UInt8(ascii: "0")...UInt8(ascii: "7"):
                digit = UInt64(byte - UInt8(ascii: "0"))
            case UInt8(ascii: "8")...UInt8(ascii: "9") where radix >= 10:
                digit = UInt64(byte - UInt8(ascii: "0"))
            case UInt8(ascii: "a")...UInt8(ascii: "f") where radix == 16:
                digit = UInt64(byte - UInt8(ascii: "a") + 10)
            case UInt8(ascii: "A")...UInt8(ascii: "F") where radix == 16:
                digit = UInt64(byte - UInt8(ascii: "A") + 10)
            default:
                return nil
            }
            let (mul, mOverflow) = value.multipliedReportingOverflow(by: radix)
            let (sum, aOverflow) = mul.addingReportingOverflow(digit)
            guard !mOverflow, !aOverflow, sum <= 0xFFFF_FFFF else { return nil }
            value = sum
        }
        return value
    }
}
