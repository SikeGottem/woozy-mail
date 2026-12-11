// Builds RFC 5322 MIME emails (UTF-8 encoded headers, quoted-printable body, multipart/mixed attachments) and base64url-encodes them for Gmail's REST messages.send API.
import Foundation
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif
import WoozyMailCore

enum GmailMIMEBuilder {
    static let maxAttachmentBytes = 20_000_000

    static func buildRaw(
        from: String,
        to: [String],
        cc: [String] = [],
        bcc: [String] = [],
        subject: String,
        body: String,
        inReplyTo: String? = nil,
        references: [String] = [],
        attachments: [URL] = [],
        date: Date = Date()
    ) throws -> String {
        var files: [(name: String, mimeType: String, data: Data)] = []
        var totalSize = 0
        for url in attachments {
            let data: Data
            do {
                data = try Data(contentsOf: url)
            } catch {
                throw SendFailure.notSent("Couldn't read \(url.lastPathComponent) to attach it.")
            }
            totalSize += data.count
            if totalSize > maxAttachmentBytes {
                throw SendFailure.notSent("The attachments are too large to send together (over 20 MB).")
            }
            let mime = Self.mimeType(forExtension: url.pathExtension)
            files.append((url.lastPathComponent, mime, data))
        }

        let cleanFrom = HeaderText.oneLine(from)
        let cleanTo = to.map { HeaderText.oneLine($0) }.filter { !$0.isEmpty }
        let cleanCc = cc.map { HeaderText.oneLine($0) }.filter { !$0.isEmpty }
        let cleanBcc = bcc.map { HeaderText.oneLine($0) }.filter { !$0.isEmpty }

        var headers: [String] = [
            "Date: \(rfc2822Date(date))",
            "From: \(cleanFrom)",
        ]
        if !cleanTo.isEmpty { headers.append("To: \(cleanTo.joined(separator: ", "))") }
        if !cleanCc.isEmpty { headers.append("Cc: \(cleanCc.joined(separator: ", "))") }
        if !cleanBcc.isEmpty { headers.append("Bcc: \(cleanBcc.joined(separator: ", "))") }
        headers.append("Subject: \(encodeHeader(HeaderText.oneLine(subject)))")
        headers.append("Message-ID: \(newMessageID(from: cleanFrom))")
        if let inReplyTo = inReplyTo.map({ HeaderText.oneLine($0) }), isMessageID(inReplyTo) {
            headers.append("In-Reply-To: \(inReplyTo)")
        }
        let validRefs = references.map { HeaderText.oneLine($0) }.filter(isMessageID)
        if !validRefs.isEmpty {
            headers.append("References: \(validRefs.joined(separator: " "))")
        }
        headers.append("MIME-Version: 1.0")

        let encodedBody = quotedPrintable(body)
        var lines = headers
        if files.isEmpty {
            lines += [
                "Content-Type: text/plain; charset=utf-8",
                "Content-Transfer-Encoding: quoted-printable",
                "",
                encodedBody,
            ]
        } else {
            let boundary = "=_woozy_gmail_\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))"
            lines += [
                "Content-Type: multipart/mixed; boundary=\"\(boundary)\"",
                "",
                "--\(boundary)",
                "Content-Type: text/plain; charset=utf-8",
                "Content-Transfer-Encoding: quoted-printable",
                "",
                encodedBody,
            ]
            for file in files {
                let name = safeFileName(file.name)
                let mime = safeMIME(file.mimeType)
                lines += [
                    "--\(boundary)",
                    "Content-Type: \(mime); \(nameParameter("name", name))",
                    "Content-Disposition: attachment; \(nameParameter("filename", name))",
                    "Content-Transfer-Encoding: base64",
                    "",
                    file.data.base64EncodedString(options: [.lineLength76Characters, .endLineWithCarriageReturn, .endLineWithLineFeed]),
                ]
            }
            lines.append("--\(boundary)--")
        }

        let rawData = Data((lines.joined(separator: "\r\n") + "\r\n").utf8)
        return GoogleAuth.base64URL(rawData)
    }

    static func isMessageID(_ value: String) -> Bool {
        value.range(of: #"^<[^<>\s]+>$"#, options: .regularExpression) != nil
    }

    private static func newMessageID(from email: String) -> String {
        let domain = email.split(separator: "@").last.map(String.init) ?? "woozy.invalid"
        let safe = domain.range(of: #"^[A-Za-z0-9.\-]+$"#, options: .regularExpression) != nil ? domain : "woozy.invalid"
        return "<\(UUID().uuidString.lowercased())@\(safe)>"
    }

    private static func rfc2822Date(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        return formatter.string(from: date)
    }

    private static func encodeHeader(_ text: String) -> String {
        if text.unicodeScalars.allSatisfy({ $0.isASCII && $0.value >= 0x20 }) && !text.contains("=?") {
            return text
        }
        var words: [String] = []
        var chunk = ""
        for ch in text {
            if (chunk + String(ch)).utf8.count > 45 {
                words.append("=?UTF-8?B?\(Data(chunk.utf8).base64EncodedString())?=")
                chunk = ""
            }
            chunk.append(ch)
        }
        if !chunk.isEmpty {
            words.append("=?UTF-8?B?\(Data(chunk.utf8).base64EncodedString())?=")
        }
        return words.joined(separator: " ")
    }

    private static func safeFileName(_ name: String) -> String {
        let cleaned = AttachmentNames.safe(name)
        return cleaned.isEmpty ? "attachment" : cleaned
    }

    private static func safeMIME(_ type: String) -> String {
        type.range(of: #"^[A-Za-z0-9.+\-]+/[A-Za-z0-9.+\-]+$"#, options: .regularExpression) != nil ? type.lowercased() : "application/octet-stream"
    }

    private static func nameParameter(_ key: String, _ name: String) -> String {
        let normalized = name.precomposedStringWithCanonicalMapping
        if normalized.unicodeScalars.allSatisfy({ $0.isASCII && $0.value >= 0x20 && $0 != "\"" && $0 != "\\" }) {
            return "\(key)=\"\(normalized)\""
        }
        let encoded = Data(normalized.utf8).map { byte -> String in
            let c = Character(Unicode.Scalar(byte))
            if byte < 0x80 && (c.isLetter || c.isNumber || "-._~".contains(c)) {
                return String(c)
            }
            let hi = Unicode.Scalar(hexDigits[Int(byte >> 4)])
            let lo = Unicode.Scalar(hexDigits[Int(byte & 0x0F)])
            return "%\(hi)\(lo)"
        }.joined()
        return "\(key)*=utf-8''\(encoded)"
    }

    static func mimeType(forExtension ext: String) -> String {
        #if canImport(UniformTypeIdentifiers)
        if let mime = UTType(filenameExtension: ext)?.preferredMIMEType {
            return mime
        }
        #endif
        return portableMIMEType(forExtension: ext)
    }

    /// Deterministic extension-to-MIME lookup for platforms without UniformTypeIdentifiers (e.g. Windows).
    static func portableMIMEType(forExtension ext: String) -> String {
        let key = ext.trimmingCharacters(in: CharacterSet(charactersIn: ". \t\r\n")).lowercased()
        guard !key.isEmpty else { return "application/octet-stream" }
        return portableMIMETable[key] ?? "application/octet-stream"
    }

    private static let portableMIMETable: [String: String] = [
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
        "ics": "text/calendar",
        "ical": "text/calendar",
        "vcf": "text/vcard",
        "eml": "message/rfc822",
        "epub": "application/epub+zip",
        // Office
        "doc": "application/msword",
        "docx": "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
        "xls": "application/vnd.ms-excel",
        "xlsx": "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        "ppt": "application/vnd.ms-powerpoint",
        "pptx": "application/vnd.openxmlformats-officedocument.presentationml.presentation",
        "odt": "application/vnd.oasis.opendocument.text",
        "ods": "application/vnd.oasis.opendocument.spreadsheet",
        "odp": "application/vnd.oasis.opendocument.presentation",
        // Images
        "png": "image/png",
        "jpg": "image/jpeg",
        "jpeg": "image/jpeg",
        "gif": "image/gif",
        "webp": "image/webp",
        "svg": "image/svg+xml",
        "bmp": "image/bmp",
        "ico": "image/vnd.microsoft.icon",
        "tif": "image/tiff",
        "tiff": "image/tiff",
        "heic": "image/heic",
        "avif": "image/avif",
        // Audio & Video
        "mp3": "audio/mpeg",
        "wav": "audio/wav",
        "m4a": "audio/mp4",
        "aac": "audio/aac",
        "ogg": "audio/ogg",
        "flac": "audio/flac",
        "mp4": "video/mp4",
        "mov": "video/quicktime",
        "webm": "video/webm",
        "mkv": "video/x-matroska",
        "avi": "video/x-msvideo",
        // Archives
        "zip": "application/zip",
        "gz": "application/gzip",
        "tgz": "application/gzip",
        "tar": "application/x-tar",
        "7z": "application/x-7z-compressed",
        "rar": "application/vnd.rar",
    ]

    private static let hexDigits: [UInt8] = Array("0123456789ABCDEF".utf8)

    private static func quotedPrintable(_ text: String) -> String {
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
                out.append(hexDigits[Int(b >> 4)])
                out.append(hexDigits[Int(b & 0x0F)])
            } else {
                out.append(b)
            }
            lineLen += pieceLen
            i += 1
        }
        return String(decoding: out, as: UTF8.self)
    }
}
