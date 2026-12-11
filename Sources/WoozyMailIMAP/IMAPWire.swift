// The IMAP wire format: reading one whole server response (with its literals), splitting it into atoms, strings and lists, and writing strings safely into commands.
import Foundation
import WoozyMailCore

/// One piece of a server response.
indirect enum IMAPValue: Equatable, Sendable {
    case atom(String)
    case string(Data)
    case list([IMAPValue])
    case nil_

    var text: String? {
        switch self {
        case .atom(let a): a
        case .string(let d): String(decoding: d, as: UTF8.self)
        default: nil
        }
    }
    var data: Data? {
        switch self {
        case .string(let d): d
        case .atom(let a): Data(a.utf8)
        default: nil
        }
    }
    var list: [IMAPValue]? { if case .list(let l) = self { l } else { nil } }
    var int: Int? { text.flatMap { Int($0) } }
    var isNil: Bool { if case .nil_ = self { true } else { false } }
}

enum IMAPWire {
    /// Lists nested deeper than this are refused: real answers (BODYSTRUCTURE included) stay far below it, and a run of
    /// "(" from a hostile server would otherwise recurse until the stack runs out.
    static let maxDepth = 64

    struct TooDeep: Error, LocalizedError {
        var errorDescription: String? { "The mail server sent something nested too deeply to read." }
    }

    /// Parses values from `bytes`, up to the end. Throws when lists nest deeper than `maxDepth`.
    static func parse(_ bytes: Data) throws -> [IMAPValue] {
        try bytes.withUnsafeBytes { raw in
            let buffer = raw.bindMemory(to: UInt8.self)
            var i = 0
            return try parseList(buffer, &i, nested: false, depth: 0)
        }
    }

    private static func parseList(_ b: UnsafeBufferPointer<UInt8>, _ i: inout Int, nested: Bool, depth: Int) throws -> [IMAPValue] {
        guard depth <= maxDepth else { throw TooDeep() }
        var out: [IMAPValue] = []
        let count = b.count
        while i < count {
            let c = b[i]
            if c == 0x20 || c == 13 || c == 10 { i += 1; continue }
            if c == UInt8(ascii: ")") {
                i += 1
                if nested { return out } else { continue }
            }
            if c == UInt8(ascii: "(") {
                i += 1
                out.append(.list(try parseList(b, &i, nested: true, depth: depth + 1)))
                continue
            }
            if c == UInt8(ascii: "\"") {
                i += 1
                var s: [UInt8] = []
                while i < count, b[i] != UInt8(ascii: "\"") {
                    if b[i] == UInt8(ascii: "\\"), i + 1 < count { i += 1 }
                    s.append(b[i]); i += 1
                }
                i += 1
                out.append(.string(Data(s)))
                continue
            }
            if c == UInt8(ascii: "{") {
                // {n}CRLF then n bytes. `{n+}` is accepted too.
                var j = i + 1
                var n = 0
                var overflow = false
                var sawDigit = false
                while j < count, b[j] != UInt8(ascii: "}") {
                    let byte = b[j]
                    if byte >= UInt8(ascii: "0") && byte <= UInt8(ascii: "9") {
                        sawDigit = true
                        let (m, ov1) = n.multipliedReportingOverflow(by: 10)
                        let (sum, ov2) = m.addingReportingOverflow(Int(byte - UInt8(ascii: "0")))
                        if ov1 || ov2 { overflow = true } else { n = sum }
                    } else if byte != UInt8(ascii: "+") {
                        sawDigit = false
                        n = 0
                        overflow = true
                    }
                    j += 1
                }
                let literalLength = (!sawDigit || overflow) ? 0 : min(n, count)
                j += 1
                if j < count, b[j] == 13 { j += 1 }
                if j < count, b[j] == 10 { j += 1 }
                j = min(j, count)
                let end = min(count, j + max(0, literalLength))
                if let base = b.baseAddress, end > j {
                    out.append(.string(Data(bytes: base + j, count: end - j)))
                } else {
                    out.append(.string(Data()))
                }
                i = end
                continue
            }
            // An atom. Brackets are part of it, with whatever spaces and parentheses they hold: BODY[HEADER.FIELDS (A B)]<0>.
            let start = i
            var bracketDepth = 0
            while i < count {
                let d = b[i]
                if bracketDepth == 0 && (d == 0x20 || d == UInt8(ascii: "(") || d == UInt8(ascii: ")") || d == 13 || d == 10) { break }
                if d == UInt8(ascii: "[") { bracketDepth += 1 }
                if d == UInt8(ascii: "]") { bracketDepth = max(0, bracketDepth - 1) }
                i += 1
            }
            let atom = String(decoding: UnsafeBufferPointer(rebasing: b[start..<i]), as: UTF8.self)
            out.append(atom.uppercased() == "NIL" ? .nil_ : .atom(atom))
        }
        return out
    }

    /// A string argument for a command. Plain safe ASCII goes quoted; anything else is refused here and must go as a literal
    /// (`needsLiteral`). CR, LF and NUL can never be part of an argument.
    static func quoted(_ text: String) throws -> String {
        guard !containsForbidden(text) else { throw MailError("That text can't be sent to the mail server.") }
        let escaped = text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }

    static func containsForbidden(_ text: String) -> Bool {
        text.unicodeScalars.contains { $0 == "\r" || $0 == "\n" || $0 == "\0" }
    }

    /// True when the text has to go as a literal: anything outside printable ASCII.
    static func needsLiteral(_ text: String) -> Bool {
        text.unicodeScalars.contains { $0.value < 0x20 || $0.value > 0x7e }
    }

    /// Modified UTF-7 (RFC 3501 5.1.3) for mailbox names, both ways.
    static func encodeMailbox(_ name: String) -> String {
        var out = ""
        var pending: [UInt16] = []
        func flush() {
            guard !pending.isEmpty else { return }
            var bytes: [UInt8] = []
            for unit in pending { bytes.append(UInt8(unit >> 8)); bytes.append(UInt8(unit & 0xff)) }
            let b64 = Data(bytes).base64EncodedString().replacingOccurrences(of: "/", with: ",").replacingOccurrences(of: "=", with: "")
            out += "&" + b64 + "-"
            pending = []
        }
        for scalar in name.unicodeScalars {
            if scalar.value >= 0x20 && scalar.value <= 0x7e {
                flush()
                out += scalar == "&" ? "&-" : String(scalar)
            } else {
                pending.append(contentsOf: String(scalar).utf16)
            }
        }
        flush()
        return out
    }

    static func decodeMailbox(_ name: String) -> String {
        var out = ""
        var i = name.startIndex
        while i < name.endIndex {
            if name[i] == "&", let dash = name[i...].firstIndex(of: "-") {
                let chunk = name[name.index(after: i)..<dash]
                if chunk.isEmpty { out += "&" } else {
                    var b64 = chunk.replacingOccurrences(of: ",", with: "/")
                    while b64.count % 4 != 0 { b64 += "=" }
                    if let data = Data(base64Encoded: b64) {
                        var units: [UInt16] = []
                        var k = 0
                        let bytes = [UInt8](data)
                        while k + 1 < bytes.count { units.append(UInt16(bytes[k]) << 8 | UInt16(bytes[k + 1])); k += 2 }
                        out += String(decoding: units, as: UTF16.self)
                    }
                }
                i = name.index(after: dash)
            } else {
                out.append(name[i]); i = name.index(after: i)
            }
        }
        return out
    }
}

/// One FETCH response, by its item names in upper case ("UID", "FLAGS", "BODY[HEADER]", "BODY[1]<0>").
struct FetchItems: Sendable {
    var items: [String: IMAPValue] = [:]
    /// The message sequence number the answer was for.
    var seq: Int?
    init(_ list: [IMAPValue]) {
        var k = 0
        while k + 1 < list.count {
            if let key = list[k].text?.uppercased() { items[key] = list[k + 1] }
            k += 2
        }
    }
    var uid: Int? { items["UID"]?.int }
    var flags: [String] { items["FLAGS"]?.list?.compactMap(\.text) ?? [] }
    var size: Int { items["RFC822.SIZE"]?.int ?? 0 }
    var internalDate: Date? { items["INTERNALDATE"]?.text.flatMap(MIME.parseInternalDate) }
    /// The body section, whichever of its spellings the server used (`BODY[1]` or `BODY[1]<0>`).
    func section(_ name: String) -> Data? {
        let key = "BODY[\(name.uppercased())]"
        if let v = items[key] { return v.data }
        return items.first { $0.key.hasPrefix(key + "<") }?.value.data
    }
}
