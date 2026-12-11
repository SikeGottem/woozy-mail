// Reading internet mail: headers, RFC 2047 encoded words, addresses, dates, base64 and quoted-printable, and character sets.
import Foundation
#if os(Windows)
import WinSDK
#endif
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

public enum MIME {
    // MARK: Encoded words

    private static let encodedWordRegex = try! NSRegularExpression(pattern: #"=\?([^?\s]+)\?([bBqQ])\?([^?\s]*)\?="#)
    private static let messageIDRegex = try! NSRegularExpression(pattern: #"<[^<>\s]+>"#)
    private static let whitespaceRegex = try! NSRegularExpression(pattern: #"\s+"#)

    static func collapseWhitespace(_ text: String) -> String {
        let ns = text as NSString
        return whitespaceRegex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: ns.length), withTemplate: " ")
    }

    /// Decodes RFC 2047 encoded words ("=?UTF-8?B?...?=") in a header value; whitespace between two adjacent words is dropped.
    public static func decodeWords(_ value: String) -> String {
        guard value.contains("=?") else { return value }
        let ns = value as NSString
        let matches = encodedWordRegex.matches(in: value, range: NSRange(location: 0, length: ns.length))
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

    public static func quotedPrintable(_ data: Data, underscoreIsSpace: Bool = false) -> Data {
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

    public static func base64(_ data: Data) -> Data {
        if let decoded = Data(base64Encoded: data, options: .ignoreUnknownCharacters) { return decoded }
        // Handle unpadded base64 without allocating an intermediate String copy.
        var padded = data
        padded.reserveCapacity(data.count + 3)
        for _ in 0..<3 {
            padded.append(UInt8(ascii: "="))
            if let decoded = Data(base64Encoded: padded, options: .ignoreUnknownCharacters) { return decoded }
        }
        return Data()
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
            case "utf-16le": return .utf16LittleEndian
            case "utf-16be": return .utf16BigEndian
            case "shift_jis": return .shiftJIS
            case "iso-2022-jp": return .iso2022JP
            case "euc-jp": return .japaneseEUC
            default:
                #if canImport(CoreFoundation) && !os(Windows)
                let cf = CFStringConvertIANACharSetNameToEncoding(name as CFString)
                guard cf != kCFStringEncodingInvalidId else { return nil }
                return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
                #else
                return nil
                #endif
            }
        }()
        if let encoding, let text = String(data: data, encoding: encoding) { return text }
        #if os(Windows)
        if let text = decodeWindowsCodePage(data, charset: name) { return text }
        #endif
        if let text = String(data: data, encoding: .utf8) { return text }
        return String(data: data, encoding: .isoLatin1) ?? ""
    }

    #if os(Windows)
    private static func windowsCodePage(for charset: String) -> UINT? {
        switch charset {
        case "windows-1250", "cp1250": 1250
        case "windows-1251", "cp1251": 1251
        case "windows-1252", "cp1252": 1252
        case "windows-1253", "cp1253": 1253
        case "windows-1254", "cp1254": 1254
        case "windows-1255", "cp1255": 1255
        case "windows-1256", "cp1256": 1256
        case "windows-1257", "cp1257": 1257
        case "windows-1258", "cp1258": 1258
        case "iso-8859-1", "latin1", "iso8859-1": 28591
        case "iso-8859-2", "latin2", "iso8859-2": 28592
        case "iso-8859-3", "iso8859-3": 28593
        case "iso-8859-4", "iso8859-4": 28594
        case "iso-8859-5", "iso8859-5": 28595
        case "iso-8859-6", "iso8859-6": 28596
        case "iso-8859-7", "iso8859-7": 28597
        case "iso-8859-8", "iso8859-8": 28598
        case "iso-8859-9", "iso8859-9": 28599
        case "iso-8859-15", "latin9", "iso8859-15": 28605
        case "koi8-r": 20866
        case "koi8-u": 21866
        case "shift_jis", "shift-jis", "sjis", "cp932", "windows-31j": 932
        case "gb2312", "gbk", "cp936": 936
        case "gb18030": 54936
        case "euc-kr": 51949
        case "ks_c_5601-1987", "cp949": 949
        case "big5", "cp950": 950
        case "iso-2022-jp": 50220
        case "euc-jp": 51932
        case "macintosh", "macroman": 10000
        case "ibm850", "cp850": 850
        case "ibm437", "cp437": 437
        default: nil
        }
    }

    private static func decodeWindowsCodePage(_ data: Data, charset: String) -> String? {
        guard let codePage = windowsCodePage(for: charset) else { return nil }
        if data.isEmpty { return "" }
        guard data.count <= Int(Int32.max) else { return nil }
        return data.withUnsafeBytes { raw -> String? in
            guard let src = raw.baseAddress?.assumingMemoryBound(to: CChar.self) else { return nil }
            let needed = MultiByteToWideChar(codePage, 0, src, Int32(data.count), nil, 0)
            guard needed > 0 else { return nil }
            var wide = [WCHAR](repeating: 0, count: Int(needed))
            let written = wide.withUnsafeMutableBufferPointer { dst in
                MultiByteToWideChar(codePage, 0, src, Int32(data.count), dst.baseAddress, needed)
            }
            guard written > 0 else { return nil }
            return String(decoding: wide.prefix(Int(written)), as: UTF16.self)
        }
    }
    #endif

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
        guard let header, header.contains("<") else { return [] }
        let ns = header as NSString
        return messageIDRegex.matches(in: header, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range) }
    }

    // MARK: Dates

    private static let dateLock = NSLock()
    private static let headerDateFormatters: [DateFormatter] = [
        "EEE, d MMM yyyy HH:mm:ss Z",
        "d MMM yyyy HH:mm:ss Z",
        "EEE, d MMM yyyy HH:mm Z",
        "d MMM yyyy HH:mm Z",
        "EEE, d MMM yyyy HH:mm:ss zzz",
        "d MMM yyyy HH:mm:ss zzz",
    ].map { format in
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = format
        return f
    }
    private static let internalDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "d-MMM-yyyy HH:mm:ss Z"
        return f
    }()
    private static let outgoingDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEE, d MMM yyyy HH:mm:ss Z"
        return f
    }()

    static func parseDate(_ value: String?) -> Date? {
        guard var text = value?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return nil }
        if let paren = text.firstIndex(of: "(") { text = String(text[..<paren]).trimmingCharacters(in: .whitespaces) }
        text = collapseWhitespace(text)
        return dateLock.withLock {
            for formatter in headerDateFormatters {
                if let date = formatter.date(from: text) { return date }
            }
            return nil
        }
    }

    /// IMAP's INTERNALDATE: "17-Jul-1996 02:44:25 -0700".
    static func parseInternalDate(_ value: String) -> Date? {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        return dateLock.withLock {
            internalDateFormatter.date(from: trimmed)
        }
    }

    /// "Mon, 7 Dec 2026 10:15:00 +1100", as the Date header is written.
    static func formatDate(_ date: Date, timeZone: TimeZone = .current) -> String {
        dateLock.withLock {
            outgoingDateFormatter.timeZone = timeZone
            return outgoingDateFormatter.string(from: date)
        }
    }
}
