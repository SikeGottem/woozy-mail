// Reads IMAP's BODYSTRUCTURE into the message's parts with their section numbers, and picks the text, the HTML and the attached files.
import Foundation

/// One leaf of a message: something that can be fetched on its own with BODY.PEEK[section].
struct MessagePart: Hashable, Sendable {
    var section: String
    var type: String
    var subtype: String
    var charset: String?
    var encoding: String?
    var size: Int
    var filename: String?
    var disposition: String?
    var contentID: String?

    var mimeType: String { "\(type)/\(subtype)" }
    var isAttachment: Bool { disposition == "attachment" }
    /// An image drawn inside the email itself, not a file sent with it.
    var isInlineImage: Bool { contentID != nil && disposition != "attachment" && type == "image" }
}

enum BodyStructure {
    /// Every leaf, in order.
    static func parts(_ value: IMAPValue) -> [MessagePart] {
        guard let list = value.list else { return [] }
        var out: [MessagePart] = []
        walk(list, section: nil, depth: 0, into: &out)
        return out
    }

    private static func walk(_ list: [IMAPValue], section: String?, depth: Int, into out: inout [MessagePart]) {
        // The parser already refuses deeper nesting; this keeps the walk bounded on its own too.
        guard depth <= IMAPWire.maxDepth, out.count < 1_000 else { return }
        if list.first?.list != nil {
            // Multipart: the children come first, then the subtype.
            var index = 0
            for item in list {
                guard let child = item.list else { break }
                index += 1
                walk(child, section: section.map { "\($0).\(index)" } ?? "\(index)", depth: depth + 1, into: &out)
            }
            return
        }
        guard list.count >= 7 else { return }
        let type = (list[0].text ?? "application").lowercased()
        let subtype = (list[1].text ?? "octet-stream").lowercased()
        let params = pairs(list[2])
        let encoding = list[5].text?.lowercased()
        let size = list[6].int ?? 0
        let extensionStart: Int
        if type == "text" { extensionStart = 8 } else if type == "message" && subtype == "rfc822" { extensionStart = 10 } else { extensionStart = 7 }
        var disposition: String?
        var dispositionParams: [String: String] = [:]
        if list.count > extensionStart + 1, let disp = list[extensionStart + 1].list, let kind = disp.first?.text {
            disposition = kind.lowercased()
            if disp.count > 1 { dispositionParams = pairs(disp[1]) }
        }
        let name = filename(dispositionParams) ?? filename(params)
        var contentID = list[3].text?.trimmingCharacters(in: .whitespaces)
        if contentID?.isEmpty == true { contentID = nil }
        out.append(MessagePart(section: section ?? "1", type: type, subtype: subtype, charset: params["charset"], encoding: encoding,
                               size: size, filename: name, disposition: disposition, contentID: contentID))
    }

    private static func pairs(_ value: IMAPValue) -> [String: String] {
        guard let list = value.list else { return [:] }
        var out: [String: String] = [:]
        var k = 0
        while k + 1 < list.count {
            if let key = list[k].text?.lowercased(), let v = list[k + 1].text { out[key] = v }
            k += 2
        }
        return out
    }

    /// "filename" / "name", RFC 2047 words, or RFC 2231 `filename*=utf-8''...` and its numbered pieces.
    private static func filename(_ params: [String: String]) -> String? {
        for key in ["filename", "name"] {
            if let star = params[key + "*"], let decoded = rfc2231(star) { return decoded }
            var pieces: [String] = []
            var index = 0
            var encoded = false
            while let piece = params["\(key)*\(index)*"] ?? params["\(key)*\(index)"] {
                if params["\(key)*\(index)*"] != nil { encoded = true }
                pieces.append(piece); index += 1
            }
            if !pieces.isEmpty {
                let joined = pieces.joined()
                return encoded ? (rfc2231(joined) ?? joined) : joined
            }
            if let plain = params[key], !plain.isEmpty { return MIME.decodeWords(plain) }
        }
        return nil
    }

    private static func rfc2231(_ value: String) -> String? {
        let pieces = value.split(separator: "'", maxSplits: 2, omittingEmptySubsequences: false)
        let charset = pieces.count == 3 ? String(pieces[0]) : "utf-8"
        let body = pieces.count == 3 ? String(pieces[2]) : value
        let bytes = percentBytes(body)
        guard !bytes.isEmpty else { return nil }
        return MIME.decode(bytes, charset: charset.isEmpty ? "utf-8" : charset)
    }

    private static func percentBytes(_ text: String) -> Data {
        var out: [UInt8] = []
        let b = Array(text.utf8)
        var i = 0
        while i < b.count {
            if b[i] == UInt8(ascii: "%"), i + 2 < b.count, let v = UInt8(String(decoding: b[(i + 1)...(i + 2)], as: UTF8.self), radix: 16) {
                out.append(v); i += 3
            } else { out.append(b[i]); i += 1 }
        }
        return Data(out)
    }

    /// What a message is made of, for reading: its plain text part, its HTML part, and the files sent with it.
    struct Layout: Sendable, Hashable {
        var plain: MessagePart?
        var html: MessagePart?
        var files: [MessagePart]
    }

    static func layout(_ parts: [MessagePart]) -> Layout {
        let readable = parts.filter { !$0.isAttachment && $0.filename == nil && $0.type == "text" }
        let plain = readable.first { $0.subtype == "plain" }
        let html = readable.first { $0.subtype == "html" }
        var files = parts.filter { part in
            if part == plain || part == html { return false }
            if part.isInlineImage { return false }
            if part.type == "message" && part.subtype == "rfc822" { return true }
            if part.type == "text" && part.filename == nil && !part.isAttachment { return false }
            return part.filename != nil || part.isAttachment || !["text", "multipart"].contains(part.type)
        }
        // An invitation sent only as an unnamed text/calendar part (Outlook does this) is kept as a file, so the invitation
        // card can read it; not when a named calendar file came too.
        let isCalendar = { (part: MessagePart) in
            part.mimeType == "text/calendar" || part.mimeType == "application/ics" || (part.filename?.lowercased().hasSuffix(".ics") ?? false)
        }
        if !files.contains(where: isCalendar), let invite = parts.first(where: { $0.mimeType == "text/calendar" && $0.filename == nil && !$0.isAttachment }) {
            files.append(invite)
        }
        return Layout(plain: plain, html: html, files: files)
    }
}
