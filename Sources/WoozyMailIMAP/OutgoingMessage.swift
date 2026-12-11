// Writes an outgoing email as RFC 5322 bytes: Date, Message-ID, In-Reply-To and References, UTF-8 headers as encoded words, the text as quoted-printable, and files as a multipart/mixed message.
import Foundation
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif
import WoozyMailCore

/// Deterministic extension-to-MIME-type table used on platforms without UniformTypeIdentifiers (e.g. Windows).
enum PortableMIME {
    private static let table: [String: String] = [
        // Documents & Text
        "pdf": "application/pdf",
        "txt": "text/plain",
        "text": "text/plain",
        "log": "text/plain",
        "csv": "text/csv",
        "tsv": "text/tab-separated-values",
        "rtf": "application/rtf",
        "md": "text/markdown",
        "markdown": "text/markdown",
        "html": "text/html",
        "htm": "text/html",
        "xml": "application/xml",
        "json": "application/json",
        "yaml": "application/yaml",
        "yml": "application/yaml",
        "toml": "application/toml",
        "ics": "text/calendar",
        "ical": "text/calendar",
        "ifb": "text/calendar",
        "vcf": "text/vcard",
        "vcard": "text/vcard",
        "eml": "message/rfc822",
        "epub": "application/epub+zip",

        // Office & Productivity
        "doc": "application/msword",
        "docx": "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
        "xls": "application/vnd.ms-excel",
        "xlsx": "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        "ppt": "application/vnd.ms-powerpoint",
        "pptx": "application/vnd.openxmlformats-officedocument.presentationml.presentation",
        "odt": "application/vnd.oasis.opendocument.text",
        "ods": "application/vnd.oasis.opendocument.spreadsheet",
        "odp": "application/vnd.oasis.opendocument.presentation",
        "pages": "application/vnd.apple.pages",
        "numbers": "application/vnd.apple.numbers",
        "key": "application/vnd.apple.keynote",

        // Images
        "png": "image/png",
        "jpg": "image/jpeg",
        "jpeg": "image/jpeg",
        "jpe": "image/jpeg",
        "gif": "image/gif",
        "webp": "image/webp",
        "svg": "image/svg+xml",
        "bmp": "image/bmp",
        "ico": "image/vnd.microsoft.icon",
        "tif": "image/tiff",
        "tiff": "image/tiff",
        "heic": "image/heic",
        "heif": "image/heif",
        "avif": "image/avif",
        "psd": "image/vnd.adobe.photoshop",

        // Audio
        "mp3": "audio/mpeg",
        "wav": "audio/wav",
        "m4a": "audio/mp4",
        "aac": "audio/aac",
        "ogg": "audio/ogg",
        "oga": "audio/ogg",
        "flac": "audio/flac",
        "opus": "audio/opus",
        "aif": "audio/aiff",
        "aiff": "audio/aiff",
        "mid": "audio/midi",
        "midi": "audio/midi",
        "weba": "audio/webm",

        // Video
        "mp4": "video/mp4",
        "mov": "video/quicktime",
        "m4v": "video/x-m4v",
        "webm": "video/webm",
        "mkv": "video/x-matroska",
        "avi": "video/x-msvideo",
        "wmv": "video/x-ms-wmv",
        "mpeg": "video/mpeg",
        "mpg": "video/mpeg",
        "ogv": "video/ogg",
        "3gp": "video/3gpp",

        // Archives & Disk Images
        "zip": "application/zip",
        "gz": "application/gzip",
        "gzip": "application/gzip",
        "tgz": "application/gzip",
        "tar": "application/x-tar",
        "7z": "application/x-7z-compressed",
        "rar": "application/vnd.rar",
        "bz2": "application/x-bzip2",
        "xz": "application/x-xz",
        "zst": "application/zstd",
        "dmg": "application/x-apple-diskimage",
        "iso": "application/x-iso9660-image",

        // Code, Web & Fonts
        "css": "text/css",
        "js": "text/javascript",
        "mjs": "text/javascript",
        "cjs": "text/javascript",
        "ts": "text/typescript",
        "tsx": "text/typescript",
        "mts": "text/typescript",
        "jsx": "text/jsx",
        "swift": "text/x-swift",
        "py": "text/x-python",
        "rb": "text/x-ruby",
        "rs": "text/x-rust",
        "go": "text/x-go",
        "java": "text/x-java-source",
        "kt": "text/x-kotlin",
        "kts": "text/x-kotlin",
        "c": "text/x-c",
        "h": "text/x-c",
        "cc": "text/x-c++",
        "cpp": "text/x-c++",
        "cxx": "text/x-c++",
        "hpp": "text/x-c++",
        "cs": "text/x-csharp",
        "sh": "application/x-sh",
        "bash": "application/x-sh",
        "zsh": "application/x-sh",
        "sql": "application/sql",
        "wasm": "application/wasm",
        "diff": "text/x-diff",
        "patch": "text/x-diff",
        "ini": "text/plain",
        "cfg": "text/plain",
        "conf": "text/plain",
        "woff": "font/woff",
        "woff2": "font/woff2",
        "ttf": "font/ttf",
        "otf": "font/otf",
    ]

    /// Looks up the MIME type for a filename extension (case-insensitive, ignoring leading dots/whitespace).
    /// Returns `"application/octet-stream"` when the extension is empty or unknown.
    static func type(forExtension ext: String) -> String {
        let key = ext.trimmingCharacters(in: CharacterSet(charactersIn: ". \t\r\n")).lowercased()
        guard !key.isEmpty else { return "application/octet-stream" }
        return table[key] ?? "application/octet-stream"
    }
}

struct OutgoingFile: Sendable, Hashable {
    var name: String
    var mimeType: String
    var data: Data

    /// Reads a file the user chose. The name is only the file's own name.
    static func read(_ url: URL) throws -> OutgoingFile {
        let data: Data
        do { data = try Data(contentsOf: url) } catch { throw SendFailure.notSent("Couldn't read \(url.lastPathComponent) to attach it.") }
        #if canImport(UniformTypeIdentifiers)
        let type = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        #else
        let type = PortableMIME.type(forExtension: url.pathExtension)
        #endif
        return OutgoingFile(name: url.lastPathComponent, mimeType: type, data: data)
    }
}

struct OutgoingMessage: Sendable {
    var from: MailAddress
    var to: [MailAddress]
    var cc: [MailAddress]
    var subject: String
    var body: String
    var inReplyTo: String?
    var references: [String]
    var files: [OutgoingFile]
    var date: Date
    var messageID: String
    var boundary: String
    var timeZone: TimeZone = .current
    /// Written only into the copy kept in Sent (`includingBcc`), never into what goes to the server for delivery.
    var bcc: [MailAddress] = []

    /// Most servers refuse much more than this; better to say so before trying.
    static let fileLimit = 20_000_000

    /// A new Message-ID on the sender's own domain.
    static func newMessageID(from email: String) -> String {
        let domain = email.split(separator: "@").last.map(String.init) ?? "woozy.invalid"
        let safe = domain.range(of: #"^[A-Za-z0-9.\-]+$"#, options: .regularExpression) != nil ? domain : "woozy.invalid"
        return "<\(UUID().uuidString.lowercased())@\(safe)>"
    }

    static func newBoundary() -> String { "=_woozy_\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))" }

    /// The whole message, CRLF line ends, every line 998 bytes or under, ASCII only. Bcc is written only when
    /// `includingBcc` (the user's own Sent copy); for delivery those addresses go in the envelope alone.
    func bytes(includingBcc: Bool = false) -> Data {
        var head: [String] = []
        head.append("Date: " + MIME.formatDate(date, timeZone: timeZone))
        head.append(Self.fold("From: " + Self.address(from)))
        if !to.isEmpty { head.append(Self.fold("To: " + to.map(Self.address).joined(separator: ", "))) }
        if !cc.isEmpty { head.append(Self.fold("Cc: " + cc.map(Self.address).joined(separator: ", "))) }
        if includingBcc && !bcc.isEmpty { head.append(Self.fold("Bcc: " + bcc.map(Self.address).joined(separator: ", "))) }
        head.append(Self.fold("Subject: " + Self.encodeHeaderText(HeaderText.oneLine(subject))))
        head.append("Message-ID: " + messageID)
        if let inReplyTo, Self.isMessageID(inReplyTo) { head.append("In-Reply-To: " + inReplyTo) }
        let refs = references.filter(Self.isMessageID)
        if !refs.isEmpty { head.append(Self.fold("References: " + refs.joined(separator: " "))) }
        head.append("MIME-Version: 1.0")
        let text = Self.quotedPrintable(body)
        var lines = head
        if files.isEmpty {
            lines += ["Content-Type: text/plain; charset=utf-8", "Content-Transfer-Encoding: quoted-printable", "", text]
        } else {
            lines += ["Content-Type: multipart/mixed; boundary=\"\(boundary)\"", "", "This is a multi-part message in MIME format.",
                      "--\(boundary)", "Content-Type: text/plain; charset=utf-8", "Content-Transfer-Encoding: quoted-printable", "", text]
            for file in files {
                let name = Self.safeFileName(file.name)
                lines += ["--\(boundary)",
                          "Content-Type: \(Self.safeMIME(file.mimeType)); " + Self.nameParameter("name", name),
                          "Content-Disposition: attachment; " + Self.nameParameter("filename", name),
                          "Content-Transfer-Encoding: base64", "",
                          file.data.base64EncodedString(options: [.lineLength76Characters, .endLineWithCarriageReturn, .endLineWithLineFeed])]
            }
            lines.append("--\(boundary)--")
        }
        return Data((lines.joined(separator: "\r\n") + "\r\n").utf8)
    }

    // MARK: Headers

    static func isMessageID(_ id: String) -> Bool { id.range(of: #"^<[^<>\s]+>$"#, options: .regularExpression) != nil }

    /// "Name <a@b>" with the name quoted or encoded as needed, or the bare address.
    static func address(_ a: MailAddress) -> String {
        let name = HeaderText.oneLine(a.name ?? "")
        guard !name.isEmpty else { return a.email }
        if name.unicodeScalars.allSatisfy({ $0.isASCII }) {
            let escaped = name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            return "\"\(escaped)\" <\(a.email)>"
        }
        return "\(encodedWords(name)) <\(a.email)>"
    }

    /// Plain ASCII text stays as it is; anything else becomes UTF-8 encoded words.
    static func encodeHeaderText(_ text: String) -> String {
        if text.unicodeScalars.allSatisfy({ $0.isASCII && $0.value >= 0x20 }) && !text.contains("=?") { return text }
        return encodedWords(text)
    }

    /// RFC 2047 B words, each under 76 characters, never splitting a character.
    static func encodedWords(_ text: String) -> String {
        var words: [String] = []
        var chunk = ""
        for character in text {
            if (chunk + String(character)).utf8.count > 45 {
                words.append("=?UTF-8?B?\(Data(chunk.utf8).base64EncodedString())?=")
                chunk = ""
            }
            chunk.append(character)
        }
        if !chunk.isEmpty { words.append("=?UTF-8?B?\(Data(chunk.utf8).base64EncodedString())?=") }
        return words.joined(separator: " ")
    }

    /// Folds a header at spaces so no line passes 78 characters where it can be helped.
    static func fold(_ line: String) -> String {
        guard line.count > 78 else { return line }
        var out: [String] = []
        var current = ""
        for word in line.split(separator: " ", omittingEmptySubsequences: false) {
            if !current.isEmpty, current.count + 1 + word.count > 78 {
                out.append(current)
                current = " " + word
            } else {
                current += current.isEmpty ? String(word) : " " + word
            }
        }
        if !current.isEmpty { out.append(current) }
        return out.joined(separator: "\r\n")
    }

    static func safeFileName(_ name: String) -> String {
        let cleaned = AttachmentNames.safe(name)
        return cleaned.isEmpty ? "attachment" : cleaned
    }

    static func safeMIME(_ type: String) -> String {
        type.range(of: #"^[A-Za-z0-9.+\-]+/[A-Za-z0-9.+\-]+$"#, options: .regularExpression) != nil ? type.lowercased() : "application/octet-stream"
    }

    /// name="file.pdf", or name*=utf-8''... (RFC 2231) when the name is not plain ASCII.
    static func nameParameter(_ key: String, _ name: String) -> String {
        if name.unicodeScalars.allSatisfy({ $0.isASCII && $0.value >= 0x20 && $0 != "\"" && $0 != "\\" }) { return "\(key)=\"\(name)\"" }
        let encoded = Data(name.utf8).map { byte -> String in
            let c = Character(Unicode.Scalar(byte))
            return byte < 0x80 && (c.isLetter || c.isNumber || "-._~".contains(c)) ? String(c) : String(format: "%%%02X", byte)
        }.joined()
        return "\(key)*=utf-8''\(encoded)"
    }

    // MARK: Body

    private static let hexDigits: [UInt8] = Array("0123456789ABCDEF".utf8)

    /// Quoted-printable (RFC 2045) of the UTF-8 text with CRLF line ends: "=" and bytes outside printable ASCII are escaped,
    /// spaces at a line end are escaped, and long lines get soft breaks so none passes 76 characters.
    static func quotedPrintable(_ text: String) -> String {
        let utf8 = Array(text.utf8)
        var out: [UInt8] = []
        out.reserveCapacity(utf8.count + (utf8.count / 16) + 16)
        var i = 0
        var lineLen = 0
        let eq = UInt8(ascii: "=")
        while i < utf8.count {
            let b = utf8[i]
            if b == 13 || b == 10 {
                out.append(13)
                out.append(10)
                lineLen = 0
                if b == 13 && i + 1 < utf8.count && utf8[i + 1] == 10 { i += 2 } else { i += 1 }
                continue
            }
            let isLineEnd = (i + 1 == utf8.count) || utf8[i + 1] == 13 || utf8[i + 1] == 10
            let escape = b == eq || b > 126 || (b < 32 && b != 9) || (isLineEnd && (b == 32 || b == 9))
            let pieceLen = escape ? 3 : 1
            if lineLen + pieceLen > 75 {
                out.append(eq)
                out.append(13)
                out.append(10)
                lineLen = 0
            }
            if escape {
                out.append(eq)
                out.append(Self.hexDigits[Int(b >> 4)])
                out.append(Self.hexDigits[Int(b & 0x0F)])
            } else {
                out.append(b)
            }
            lineLen += pieceLen
            i += 1
        }
        return String(decoding: out, as: UTF8.self)
    }
}
