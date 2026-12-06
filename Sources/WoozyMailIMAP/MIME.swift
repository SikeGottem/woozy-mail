// Reading internet mail: headers, RFC 2047 encoded words, addresses, dates, base64 and quoted-printable, and character sets.
import Foundation
import WoozyMailCore

/// A message's headers, unfolded, in order. Names compare without case.
struct MailHeaders: Sendable, Hashable {
    var fields: [(name: String, value: String)]

    static func == (a: MailHeaders, b: MailHeaders) -> Bool {
        a.fields.map { $0.name + ":" + $0.value } == b.fields.map { $0.name + ":" + $0.value }
    }
    func hash(into hasher: inout Hasher) { for f in fields { hasher.combine(f.name); hasher.combine(f.value) } }

    init(fields: [(name: String, value: String)]) { self.fields = fields }

    /// Parses a header block (up to the first empty line). Bytes that are not UTF-8 are read as Latin-1.
    init(_ data: Data) {
        let text = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        var fields: [(String, String)] = []
        for raw in text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            if raw.isEmpty { if !fields.isEmpty { break } else { continue } }
            if raw.first == " " || raw.first == "\t" {
                if !fields.isEmpty { fields[fields.count - 1].1 += " " + raw.trimmingCharacters(in: .whitespaces) }
                continue
            }
            guard let colon = raw.firstIndex(of: ":") else { continue }
            fields.append((String(raw[..<colon]).trimmingCharacters(in: .whitespaces), String(raw[raw.index(after: colon)...]).trimmingCharacters(in: .whitespaces)))
        }
        self.fields = fields.map { (name: $0.0, value: $0.1) }
    }

    func first(_ name: String) -> String? {
        let lower = name.lowercased()
        return fields.first { $0.name.lowercased() == lower }?.value
    }
}

enum MIME {
    // MARK: Encoded words

    /// Decodes RFC 2047 encoded words ("=?UTF-8?B?...?=") in a header value; whitespace between two adjacent words is dropped.
    static func decodeWords(_ value: String) -> String {
        guard value.contains("=?") else { return value }
        let re = try! NSRegularExpression(pattern: #"=\?([^?\s]+)\?([bBqQ])\?([^?\s]*)\?="#)
        let ns = value as NSString
        let matches = re.matches(in: value, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return value }
        var out = ""
        var last = 0
        var previousWasWord = false
        for m in matches {
            let between = ns.substring(with: NSRange(location: last, length: m.range.location - last))
            if !(previousWasWord && between.trimmingCharacters(in: .whitespaces).isEmpty) { out += between }
            let charset = ns.substring(with: m.range(at: 1)).lowercased().split(separator: "*").first.map(String.init) ?? "utf-8"
            let kind = ns.substring(with: m.range(at: 2)).lowercased()
            let payload = ns.substring(with: m.range(at: 3))
            let data: Data?
            if kind == "b" {
                var s = payload
                while s.count % 4 != 0 { s += "=" }
                data = Data(base64Encoded: s)
            } else {
                data = quotedPrintable(Data(payload.utf8), underscoreIsSpace: true)
            }
            if let data { out += decode(data, charset: charset) } else { out += ns.substring(with: m.range) }
            last = m.range.location + m.range.length
            previousWasWord = true
        }
        out += ns.substring(from: last)
        return out
    }

    // MARK: Transfer encodings and character sets

    static func quotedPrintable(_ data: Data, underscoreIsSpace: Bool = false) -> Data {
        let b = [UInt8](data)
        var out: [UInt8] = []
        out.reserveCapacity(b.count)
        var i = 0
        func hex(_ c: UInt8) -> UInt8? {
            switch c {
            case 48...57: c - 48
            case 65...70: c - 55
            case 97...102: c - 87
            default: nil
            }
        }
        while i < b.count {
            let c = b[i]
            if c == UInt8(ascii: "="), i + 1 < b.count {
                if b[i + 1] == 13, i + 2 < b.count, b[i + 2] == 10 { i += 3; continue }
                if b[i + 1] == 10 { i += 2; continue }
                if i + 2 < b.count, let h = hex(b[i + 1]), let l = hex(b[i + 2]) { out.append(h << 4 | l); i += 3; continue }
                out.append(c); i += 1
            } else if underscoreIsSpace && c == UInt8(ascii: "_") {
                out.append(0x20); i += 1
            } else {
                out.append(c); i += 1
            }
        }
        return Data(out)
    }

    static func base64(_ data: Data) -> Data {
        let clean = data.filter { !($0 == 13 || $0 == 10 || $0 == 32 || $0 == 9) }
        var s = String(decoding: clean, as: UTF8.self)
        while s.count % 4 != 0 { s += "=" }
        return Data(base64Encoded: s, options: .ignoreUnknownCharacters) ?? Data()
    }

    /// The part's bytes with its Content-Transfer-Encoding undone.
    static func decodeTransfer(_ data: Data, encoding: String?) -> Data {
        switch (encoding ?? "").lowercased() {
        case "base64": base64(data)
        case "quoted-printable": quotedPrintable(data)
        default: data
        }
    }

    /// Text in its charset. Unknown charsets fall back to UTF-8, then Latin-1, so text is never lost entirely.
    static func decode(_ data: Data, charset: String?) -> String {
        let name = (charset ?? "utf-8").lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
        let encoding: String.Encoding? = {
            switch name {
            case "utf-8", "utf8", "us-ascii", "ascii": return .utf8
            case "iso-8859-1", "latin1", "iso8859-1": return .isoLatin1
            case "windows-1252", "cp1252": return .windowsCP1252
            case "iso-8859-2": return .isoLatin2
            case "utf-16": return .utf16
            case "shift_jis": return .shiftJIS
            case "iso-2022-jp": return .iso2022JP
            case "euc-jp": return .japaneseEUC
            default:
                let cf = CFStringConvertIANACharSetNameToEncoding(name as CFString)
                guard cf != kCFStringEncodingInvalidId else { return nil }
                return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
            }
        }()
        if let encoding, let text = String(data: data, encoding: encoding) { return text }
        if let text = String(data: data, encoding: .utf8) { return text }
        return String(data: data, encoding: .isoLatin1) ?? ""
    }

    // MARK: Addresses

    /// Splits "A <a@x.com>, \"B, C\" <b@x.com>, d@x.com" into addresses, respecting quotes, angle brackets and comments.
    static func addresses(_ header: String?) -> [MailAddress] {
        guard let header, !header.isEmpty else { return [] }
        var parts: [String] = []
        var current = ""
        var inQuote = false, inAngle = false
        var commentDepth = 0
        var escaped = false
        for ch in header {
            if escaped { current.append(ch); escaped = false; continue }
            switch ch {
            case "\\" where inQuote: escaped = true; current.append(ch)
            case "\"" where commentDepth == 0: inQuote.toggle(); current.append(ch)
            case "(" where !inQuote: commentDepth += 1; current.append(ch)
            case ")" where !inQuote: commentDepth = max(0, commentDepth - 1); current.append(ch)
            case "<" where !inQuote: inAngle = true; current.append(ch)
            case ">" where !inQuote: inAngle = false; current.append(ch)
            case "," where !inQuote && !inAngle && commentDepth == 0: parts.append(current); current = ""
            default: current.append(ch)
            }
        }
        parts.append(current)
        return parts.compactMap { raw in
            let item = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !item.isEmpty else { return nil }
            if let open = item.lastIndex(of: "<"), let close = item.lastIndex(of: ">"), open < close {
                let email = String(item[item.index(after: open)..<close]).trimmingCharacters(in: .whitespaces)
                var name = String(item[..<open]).trimmingCharacters(in: .whitespaces)
                if name.hasPrefix("\""), name.hasSuffix("\""), name.count >= 2 { name = String(name.dropFirst().dropLast()) }
                name = decodeWords(name.replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\"))
                    .trimmingCharacters(in: .whitespaces)
                guard email.contains("@") else { return nil }
                return MailAddress(name: name.isEmpty ? nil : name, email: email)
            }
            // "a@x.com (Name)": the comment is a name.
            var bare = item
            var name: String?
            if let open = item.firstIndex(of: "("), let close = item.lastIndex(of: ")"), open < close {
                name = decodeWords(String(item[item.index(after: open)..<close])).trimmingCharacters(in: .whitespaces)
                bare = String(item[..<open]).trimmingCharacters(in: .whitespaces)
            }
            return bare.contains("@") ? MailAddress(name: name?.isEmpty == false ? name : nil, email: bare) : nil
        }
    }

    /// The message ids in a Message-ID, In-Reply-To or References header, with their angle brackets, in order.
    static func messageIDs(_ header: String?) -> [String] {
        guard let header else { return [] }
        let re = try! NSRegularExpression(pattern: #"<[^<>\s]+>"#)
        let ns = header as NSString
        return re.matches(in: header, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range) }
    }

    // MARK: Dates

    static func parseDate(_ value: String?) -> Date? {
        guard var text = value?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return nil }
        if let paren = text.firstIndex(of: "(") { text = String(text[..<paren]).trimmingCharacters(in: .whitespaces) }
        text = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        for format in ["EEE, d MMM yyyy HH:mm:ss Z", "d MMM yyyy HH:mm:ss Z", "EEE, d MMM yyyy HH:mm Z", "d MMM yyyy HH:mm Z",
                       "EEE, d MMM yyyy HH:mm:ss zzz", "d MMM yyyy HH:mm:ss zzz"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: text) { return date }
        }
        return nil
    }

    /// IMAP's INTERNALDATE: "17-Jul-1996 02:44:25 -0700".
    static func parseInternalDate(_ value: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "d-MMM-yyyy HH:mm:ss Z"
        return formatter.date(from: value.trimmingCharacters(in: .whitespaces))
    }

    /// "Mon, 7 Dec 2026 10:15:00 +1100", as the Date header is written.
    static func formatDate(_ date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "EEE, d MMM yyyy HH:mm:ss Z"
        return formatter.string(from: date)
    }
}
