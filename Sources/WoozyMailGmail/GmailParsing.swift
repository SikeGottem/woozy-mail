// Parses gog's Gmail API JSON (threads, messages, headers, base64url bodies) into Woozy Mail's models.
import Foundation
import WoozyMailCore

struct GmailAPIThread: Decodable {
    var id: String?
    var messages: [GmailAPIMessage]?
}

struct GmailAPIMessage: Decodable {
    var id: String?
    var threadId: String?
    var labelIds: [String]?
    var snippet: String?
    var internalDate: String?
    var payload: GmailAPIPart?
}

struct GmailAPIPart: Decodable {
    var mimeType: String?
    var filename: String?
    var headers: [GmailAPIHeader]?
    var body: GmailAPIBody?
    var parts: [GmailAPIPart]?
}

struct GmailAPIHeader: Decodable { var name: String?; var value: String? }
struct GmailAPIBody: Decodable { var data: String?; var size: Int?; var attachmentId: String? }

struct GmailAPILabelList: Decodable {
    var labels: [GmailAPILabel]?
}

struct GmailAPILabelColor: Decodable {
    var backgroundColor: String?
    var textColor: String?
}

struct GmailAPILabel: Decodable {
    var id: String
    var name: String
    var type: String?
    var color: GmailAPILabelColor?
    var labelListVisibility: String?
    var messageListVisibility: String?
}

enum GmailParsing {
    /// `gog gmail thread get --json` prints {"thread": {...}}; a bare thread object is accepted too.
    static func decodeThread(_ json: String) throws -> GmailAPIThread {
        struct Envelope: Decodable { var thread: GmailAPIThread? }
        let data = Data(json.utf8)
        let decoder = JSONDecoder()
        if let env = try? decoder.decode(Envelope.self, from: data), let thread = env.thread { return thread }
        if let thread = try? decoder.decode(GmailAPIThread.self, from: data), thread.messages != nil { return thread }
        throw MailError("Gmail returned something unreadable for this thread.")
    }

    /// One thread from a search. `fingerprint` is its newest date, message count and labels: when it is the same as last time, the
    /// thread has not changed and its cached copy can stand in for a fresh download. Empty when the search gave none of them.
    struct SearchHit: Equatable {
        var id: String
        var fingerprint: String = ""
    }

    static func decodeSearch(_ json: String) throws -> [SearchHit] {
        struct Payload: Decodable { var threads: [Hit]? }
        struct Hit: Decodable {
            var id: String?
            var date: String?
            var messageCount: Int?
            var labels: [String]?
        }
        // gog always names the list, empty or not. An answer without it is not an empty inbox: it is an answer this code does
        // not understand (another shape after an update), and reading it as "no mail" would archive everything on show.
        guard let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any], object.keys.contains("threads"),
              let payload = try? JSONDecoder().decode(Payload.self, from: Data(json.utf8)) else {
            throw MailError("Gmail returned something unreadable for the inbox search.")
        }
        return (payload.threads ?? []).compactMap { hit in
            guard let id = hit.id else { return nil }
            guard hit.date != nil || hit.messageCount != nil || hit.labels != nil else { return SearchHit(id: id) }
            let labels = (hit.labels ?? []).sorted().joined(separator: ",")
            return SearchHit(id: id, fingerprint: "\(hit.date ?? "")|\(hit.messageCount.map(String.init) ?? "")|\(labels)")
        }
    }

    // MARK: Messages

    static func header(_ name: String, in message: GmailAPIMessage) -> String? {
        message.payload?.headers?.first { $0.name?.lowercased() == name.lowercased() }?.value
    }

    static func build(thread: GmailAPIThread, fallbackID: String, account: MailAccount) throws -> MailThread {
        let threadID = thread.id ?? fallbackID
        // Unsent drafts are not part of the conversation: one from the user would otherwise read as his reply.
        let raws = (thread.messages ?? [])
            .filter { !($0.labelIds ?? []).contains("DRAFT") }
            .sorted { (internalDate($0) ?? .distantPast) < (internalDate($1) ?? .distantPast) }
        guard !raws.isEmpty else { throw MailError("Gmail thread \(threadID) has no messages.") }

        var messages: [MailMessage] = []
        var anyUnread = false
        var anyStarred = false
        var anyImportant = false
        var rawUserLabels: [String] = []
        for raw in raws {
            let labels = Set(raw.labelIds ?? [])
            if labels.contains("UNREAD") { anyUnread = true }
            if labels.contains("STARRED") { anyStarred = true }
            if labels.contains("IMPORTANT") { anyImportant = true }
            for lid in raw.labelIds ?? [] where !MailLabelSafety.isSystemLabelID(lid) {
                rawUserLabels.append(lid)
            }
            let from = addresses(header("From", in: raw) ?? "").first ?? MailAddress(email: "unknown")
            let fromMe = from.email.lowercased() == account.email.lowercased() || labels.contains("SENT")
            let (text, isHTML, html) = bodies(raw.payload)
            let cleaned = GmailBodyCleaner.cleanAndQuoted(text, isHTML: isHTML)
            let snippet = raw.snippet.map { GmailBodyCleaner.decodeEntities($0) } ?? ""
            let messageID = raw.id ?? UUID().uuidString
            messages.append(MailMessage(
                id: messageID,
                threadID: threadID,
                from: from,
                to: addresses(header("To", in: raw) ?? ""),
                cc: addresses(header("Cc", in: raw) ?? ""),
                subject: HeaderText.oneLine(decodeWords(header("Subject", in: raw) ?? "")),
                date: internalDate(raw) ?? Date(),
                bodyText: cleaned.body,
                snippet: String(snippet.prefix(200)),
                isFromMe: fromMe,
                bodyHTML: html,
                attachments: attachments(in: raw.payload, messageID: messageID),
                replyTo: addresses(header("Reply-To", in: raw) ?? "").filter { $0.email.lowercased() != from.email.lowercased() },
                isAutomated: AutomatedMail.headersSayAutomated(autoSubmitted: header("Auto-Submitted", in: raw), listID: header("List-Id", in: raw),
                                                               listUnsubscribe: header("List-Unsubscribe", in: raw), precedence: header("Precedence", in: raw)),
                listUnsubscribe: header("List-Unsubscribe", in: raw),
                listUnsubscribePost: header("List-Unsubscribe-Post", in: raw),
                quotedText: cleaned.quoted
            ))
        }
        return MailThread(
            id: threadID,
            accountID: account.id,
            subject: messages.first(where: { !$0.subject.isEmpty })?.subject ?? "(no subject)",
            messages: messages,
            isUnread: anyUnread,
            isBulk: isBulk(raws: raws, messages: messages),
            webURL: webURL(account: account, threadID: threadID),
            isStarred: anyStarred,
            isImportant: anyImportant,
            labelIDs: MailLabelSafety.normalizeUserLabelIDs(rawUserLabels)
        )
    }

    // MARK: Labels

    /// Converts a Gmail API label wire record to a user `MailLabel`, returning nil for system or forbidden labels.
    static func parseLabel(_ raw: GmailAPILabel, accountID: String) -> MailLabel? {
        let cleanID = raw.id.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanName = raw.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.type?.lowercased() == "system" || MailLabelSafety.isSystemLabelID(cleanID) || cleanName.isEmpty {
            return nil
        }
        return MailLabel(
            id: cleanID,
            accountID: accountID,
            name: cleanName,
            colorHex: raw.color?.backgroundColor,
            kind: .user,
            isLocalOnly: false
        )
    }

    /// Decodes either `{"labels": [...]}` (Gmail REST API & gog) or a bare `[...]` array of Gmail labels.
    static func decodeLabels(_ data: Data) throws -> [GmailAPILabel] {
        let decoder = JSONDecoder()
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           object.keys.contains("labels"),
           let list = try? decoder.decode(GmailAPILabelList.self, from: data) {
            return list.labels ?? []
        }
        if let array = try? decoder.decode([GmailAPILabel].self, from: data) {
            return array
        }
        throw MailError("Gmail returned something unreadable for labels.")
    }

    /// Decodes a single Gmail label from either `{"label": {...}}` or a bare label object.
    static func decodeLabel(_ data: Data) -> GmailAPILabel? {
        struct Envelope: Decodable { var label: GmailAPILabel? }
        let decoder = JSONDecoder()
        if let env = try? decoder.decode(Envelope.self, from: data), let label = env.label { return label }
        if let label = try? decoder.decode(GmailAPILabel.self, from: data) { return label }
        return nil
    }

    // MARK: Attachments

    /// Every part with a file name and an attachment id, in order. Images drawn inside the email (a Content-ID and an inline
    /// disposition) are part of its layout, not files sent with it, so they are left out.
    static func attachments(in part: GmailAPIPart?, messageID: String) -> [MailAttachment] {
        guard let part else { return [] }
        var found: [MailAttachment] = []
        var calendarPart: MailAttachment?
        func walk(_ part: GmailAPIPart) {
            if let name = part.filename?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty,
               let id = part.body?.attachmentId, !id.isEmpty, !isInlineImage(part) {
                found.append(MailAttachment(id: id, messageID: messageID, name: decodeWords(name), size: part.body?.size ?? 0,
                                            mimeType: (part.mimeType ?? "application/octet-stream").lowercased()))
            } else if calendarPart == nil, (part.mimeType ?? "").lowercased() == "text/calendar", let id = part.body?.attachmentId, !id.isEmpty {
                // An invitation sent as a calendar part with no file name (Outlook does this): kept as a file so the
                // invitation card can read it.
                calendarPart = MailAttachment(id: id, messageID: messageID, name: "invite.ics", size: part.body?.size ?? 0, mimeType: "text/calendar")
            }
            for child in part.parts ?? [] { walk(child) }
        }
        walk(part)
        // Only when no named calendar file came too (Google sends both), so one invitation is one file.
        if let calendarPart, !found.contains(where: { isCalendarFile($0) }) { found.append(calendarPart) }
        return found
    }

    private static func isCalendarFile(_ file: MailAttachment) -> Bool {
        file.mimeType.hasPrefix("text/calendar") || file.mimeType.hasPrefix("application/ics") || file.name.lowercased().hasSuffix(".ics")
    }

    private static func isInlineImage(_ part: GmailAPIPart) -> Bool {
        func value(_ name: String) -> String? { part.headers?.first { $0.name?.lowercased() == name }?.value }
        let hasID = !(value("content-id") ?? "").trimmingCharacters(in: .whitespaces).isEmpty
        let inline = (value("content-disposition") ?? "").lowercased().trimmingCharacters(in: .whitespaces).hasPrefix("inline")
        return hasID && inline
    }

    static func webURL(account: MailAccount, threadID: String) -> URL? {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "+&=#")
        let who = account.email.addingPercentEncoding(withAllowedCharacters: allowed) ?? account.email
        return URL(string: "https://mail.google.com/mail/u/?authuser=\(who)#inbox/\(threadID)")
    }

    /// One unsent draft from its headers. Opens Gmail's Drafts list, where it can be finished and sent.
    static func draft(_ message: GmailAPIMessage, id: String, account: MailAccount) -> UnsentDraft {
        let to = addresses(header("To", in: message) ?? "").map { HeaderText.oneLine($0.displayName) }
        var drafts = webURL(account: account, threadID: "").flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }
        drafts?.fragment = "drafts"
        return UnsentDraft(id: "\(account.id)/\(id)", accountID: account.id, to: to,
                           subject: HeaderText.oneLine(decodeWords(header("Subject", in: message) ?? "")),
                           savedAt: internalDate(message) ?? .distantPast, webURL: drafts?.url)
    }

    // MARK: Bulk

    static let bulkLabels: Set<String> = ["CATEGORY_PROMOTIONS", "CATEGORY_UPDATES", "CATEGORY_FORUMS", "CATEGORY_SOCIAL"]
    private static let noReply = try! NSRegularExpression(pattern: #"(^|[._+\-])(no[-_]?reply|do[-_]?not[-_]?reply|mailer-daemon|bounces?)([._+\-]|$)"#, options: [.caseInsensitive])

    static func isNoReplyAddress(_ address: String) -> Bool {
        let local = address.split(separator: "@", maxSplits: 1).first.map(String.init) ?? address
        return noReply.firstMatch(in: local, range: NSRange(location: 0, length: (local as NSString).length)) != nil
    }

    /// A thread the user has written in is never bulk. Otherwise the newest incoming message decides:
    /// a bulk category label, a no-reply style sender, or a List-Unsubscribe header.
    /// Like the triage collector, CATEGORY_UPDATES alone is bulk but CATEGORY_UPDATES with IMPORTANT is kept as real mail.
    static func isBulk(raws: [GmailAPIMessage], messages: [MailMessage]) -> Bool {
        if messages.contains(where: { $0.isFromMe }) { return false }
        guard let raw = raws.last else { return false }
        let labels = Set(raw.labelIds ?? [])
        for label in bulkLabels.intersection(labels) {
            if label == "CATEGORY_UPDATES" && labels.contains("IMPORTANT") { continue }
            return true
        }
        if let from = messages.last?.from.email, isNoReplyAddress(from) { return true }
        if let unsub = header("List-Unsubscribe", in: raw), !unsub.trimmingCharacters(in: .whitespaces).isEmpty { return true }
        return false
    }

    // MARK: Bodies

    static func internalDate(_ message: GmailAPIMessage) -> Date? {
        guard let ms = message.internalDate.flatMap({ Double($0) }) else { return nil }
        return Date(timeIntervalSince1970: ms / 1000)
    }

    /// Decodes the text/plain and text/html MIME parts at most once per message, returning the chosen body for cleaning
    /// alongside the capped raw HTML for designed-email display.
    static func bodies(_ part: GmailAPIPart?) -> (text: String, isHTML: Bool, html: String?) {
        guard let part else { return ("", false, nil) }
        let plain = firstBody(in: part, mime: "text/plain")
        let rawHTML = firstBody(in: part, mime: "text/html")
        let html: String?
        if let rawHTML, !rawHTML.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, rawHTML.utf8.count <= BodyHTML.limit {
            html = rawHTML
        } else {
            html = nil
        }
        if let plain, !plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return (plain, false, html)
        }
        if let rawHTML {
            return (rawHTML, true, html)
        }
        return ("", false, nil)
    }

    /// Prefers a non-empty text/plain part, else the HTML part. The flag says which one was found.
    static func bodyText(_ part: GmailAPIPart?) -> (String, Bool) {
        guard let part else { return ("", false) }
        if let plain = firstBody(in: part, mime: "text/plain"), !plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return (plain, false) }
        if let html = firstBody(in: part, mime: "text/html") { return (html, true) }
        return ("", false)
    }

    /// The text/html part as sent, for showing a designed email in its own layout. Nil when there is none or it is too big to keep.
    static func htmlBody(_ part: GmailAPIPart?) -> String? {
        guard let part, let html = firstBody(in: part, mime: "text/html"),
              !html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, html.utf8.count <= BodyHTML.limit else { return nil }
        return html
    }

    private static func firstBody(in part: GmailAPIPart, mime: String) -> String? {
        if (part.mimeType ?? "").lowercased() == mime, let data = part.body?.data, !data.isEmpty { return decodeBase64URL(data) }
        for child in part.parts ?? [] { if let found = firstBody(in: child, mime: mime) { return found } }
        return nil
    }

    static func decodeBase64URL(_ string: String) -> String? {
        var s = string.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: "="))
        while s.count % 4 != 0 { s += "=" }
        guard let data = Data(base64Encoded: s) else { return nil }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
    }

    // MARK: Addresses and header words

    /// Splits "A <a@x.com>, \"B, C\" <b@x.com>, d@x.com" into addresses, respecting quotes and angle brackets.
    static func addresses(_ header: String) -> [MailAddress] {
        var parts: [String] = []
        var current = ""
        var inQuote = false, inAngle = false
        for ch in header {
            switch ch {
            case "\"": inQuote.toggle(); current.append(ch)
            case "<" where !inQuote: inAngle = true; current.append(ch)
            case ">" where !inQuote: inAngle = false; current.append(ch)
            case "," where !inQuote && !inAngle: parts.append(current); current = ""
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
                name = decodeWords(name.replacingOccurrences(of: "\\\"", with: "\"")).trimmingCharacters(in: .whitespaces)
                guard email.contains("@") else { return nil }
                return MailAddress(name: name.isEmpty ? nil : name, email: email)
            }
            return item.contains("@") ? MailAddress(email: item) : nil
        }
    }

    private static let encodedWordRegex = try! NSRegularExpression(pattern: #"=\?([^?\s]+)\?([bBqQ])\?([^?\s]*)\?="#)

    /// Decodes RFC 2047 encoded words ("=?UTF-8?B?...?=") in a header value; other text is returned as is.
    static func decodeWords(_ value: String) -> String {
        guard value.contains("=?") else { return value }
        let ns = value as NSString
        let matches = encodedWordRegex.matches(in: value, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return value }
        var out = ""
        out.reserveCapacity(value.utf8.count)
        var cursor = value.startIndex
        for m in matches {
            guard let whole = Range(m.range, in: value), whole.lowerBound >= cursor else { continue }
            let charset = ns.substring(with: m.range(at: 1)).lowercased()
            let kind = ns.substring(with: m.range(at: 2)).lowercased()
            let payload = ns.substring(with: m.range(at: 3))
            var data: Data?
            if kind == "b" {
                var s = payload
                while s.count % 4 != 0 { s += "=" }
                data = Data(base64Encoded: s)
            } else {
                var bytes: [UInt8] = []
                let chars = Array(payload.utf8)
                var i = 0
                while i < chars.count {
                    if chars[i] == UInt8(ascii: "_") { bytes.append(0x20); i += 1 }
                    else if chars[i] == UInt8(ascii: "="), i + 2 < chars.count, let b = UInt8(String(decoding: chars[(i + 1)...(i + 2)], as: UTF8.self), radix: 16) { bytes.append(b); i += 3 }
                    else { bytes.append(chars[i]); i += 1 }
                }
                data = Data(bytes)
            }
            let encoding: String.Encoding = (charset == "iso-8859-1" || charset == "latin1") ? .isoLatin1 : .utf8
            guard let data, let text = String(data: data, encoding: encoding) else { continue }
            out.append(contentsOf: value[cursor..<whole.lowerBound])
            out.append(text)
            cursor = whole.upperBound
        }
        if cursor == value.startIndex { return value }
        out.append(contentsOf: value[cursor...])
        return out
    }
}
