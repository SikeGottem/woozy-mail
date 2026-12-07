// Made-up messages for the fake servers, built as a MIME tree so the fake IMAP server can answer BODYSTRUCTURE and BODY[section] for them; every address and host is example.com-style.
import Foundation

indirect enum FakePart {
    case leaf(type: String, subtype: String, charset: String? = "utf-8", encoding: String = "7bit", body: Data,
              filename: String? = nil, disposition: String? = nil, contentID: String? = nil)
    case multipart(subtype: String, parts: [FakePart])

    static func text(_ s: String) -> FakePart { .leaf(type: "text", subtype: "plain", body: Data(s.replacingOccurrences(of: "\n", with: "\r\n").utf8)) }
    static func html(_ s: String) -> FakePart { .leaf(type: "text", subtype: "html", body: Data(s.utf8)) }
    static func file(_ name: String, _ data: Data, type: String = "application", subtype: String = "pdf") -> FakePart {
        .leaf(type: type, subtype: subtype, charset: nil, encoding: "base64",
              body: Data(data.base64EncodedString(options: [.lineLength76Characters, .endLineWithCarriageReturn, .endLineWithLineFeed]).utf8),
              filename: name, disposition: "attachment")
    }

    /// Headers for this part and its body bytes.
    func render(boundarySeed: inout Int) -> (headers: [String], body: Data) {
        switch self {
        case let .leaf(type, subtype, charset, encoding, body, filename, disposition, contentID):
            var h = ["Content-Type: \(type)/\(subtype)" + (charset.map { "; charset=\($0)" } ?? "") + (filename.map { "; name=\"\($0)\"" } ?? "")]
            h.append("Content-Transfer-Encoding: \(encoding)")
            if let disposition { h.append("Content-Disposition: \(disposition)" + (filename.map { "; filename=\"\($0)\"" } ?? "")) }
            if let contentID { h.append("Content-ID: \(contentID)") }
            return (h, body)
        case let .multipart(subtype, parts):
            boundarySeed += 1
            let boundary = "b\(boundarySeed)xyz"
            var body = Data()
            for part in parts {
                let (ph, pb) = part.render(boundarySeed: &boundarySeed)
                body.append(Data("--\(boundary)\r\n".utf8))
                body.append(Data((ph.joined(separator: "\r\n") + "\r\n\r\n").utf8))
                body.append(pb)
                body.append(Data("\r\n".utf8))
            }
            body.append(Data("--\(boundary)--\r\n".utf8))
            return (["Content-Type: multipart/\(subtype); boundary=\"\(boundary)\""], body)
        }
    }

    func bodyStructure() -> String {
        switch self {
        case let .leaf(type, subtype, charset, encoding, body, filename, disposition, contentID):
            var params: [String] = []
            if let charset { params += ["\"CHARSET\"", "\"\(charset)\""] }
            if let filename { params += ["\"NAME\"", "\"\(filename)\""] }
            let p = params.isEmpty ? "NIL" : "(" + params.joined(separator: " ") + ")"
            let id = contentID.map { "\"\($0)\"" } ?? "NIL"
            let disp = disposition.map { d in "(\"\(d.uppercased())\" " + (filename.map { "(\"FILENAME\" \"\($0)\")" } ?? "NIL") + ")" } ?? "NIL"
            let lines = type == "text" ? " \(body.split(separator: 10).count)" : ""
            return "(\"\(type.uppercased())\" \"\(subtype.uppercased())\" \(p) \(id) NIL \"\(encoding.uppercased())\" \(body.count)\(lines) NIL \(disp) NIL NIL)"
        case let .multipart(subtype, parts):
            return "(" + parts.map { $0.bodyStructure() }.joined() + " \"\(subtype.uppercased())\" NIL NIL NIL NIL)"
        }
    }

    /// The bytes of BODY[section].
    func section(_ path: [Int]) -> Data? {
        switch self {
        case let .leaf(_, _, _, _, body, _, _, _):
            return path == [1] || path.isEmpty ? body : nil
        case let .multipart(_, parts):
            guard let first = path.first, first >= 1, first <= parts.count else { return nil }
            let child = parts[first - 1]
            if path.count == 1, case .leaf = child { return child.section([]) }
            return child.section(Array(path.dropFirst()))
        }
    }
}

struct FakeMessage {
    var uid: Int
    var flags: Set<String>
    var headers: [String]
    var part: FakePart
    var internalDate = "07-Dec-2026 10:00:00 +1100"
    var raw: Data?
    /// Answered for BODYSTRUCTURE instead of the real structure.
    var bodyStructureOverride: String?

    var header: Data {
        var seed = 0
        let (ph, _) = part.render(boundarySeed: &seed)
        return Data(((headers + ["MIME-Version: 1.0"] + ph).joined(separator: "\r\n") + "\r\n\r\n").utf8)
    }

    var full: Data {
        if let raw { return raw }
        var seed = 0
        let (ph, body) = part.render(boundarySeed: &seed)
        return Data(((headers + ["MIME-Version: 1.0"] + ph).joined(separator: "\r\n") + "\r\n\r\n").utf8) + body
    }

    /// A plain message with the usual headers.
    static func mail(uid: Int, from: String, to: String = "alex@mail.example.com", subject: String, id: String, date: String,
                     inReplyTo: String? = nil, references: [String] = [], extra: [String] = [], flags: Set<String> = [],
                     part: FakePart) -> FakeMessage {
        var h = ["From: \(from)", "To: \(to)", "Subject: \(subject)", "Date: \(date)", "Message-ID: \(id)"]
        if let inReplyTo { h.append("In-Reply-To: \(inReplyTo)") }
        if !references.isEmpty { h.append("References: \(references.joined(separator: " "))") }
        return FakeMessage(uid: uid, flags: flags, headers: h + extra, part: part)
    }
}
