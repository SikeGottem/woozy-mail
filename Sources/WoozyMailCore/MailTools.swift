// Pure mail helpers the app and providers share: who a reply goes to, a forwarded email's text, the missed-attachment check, safe attachment file names and when a snoozed thread wakes.
import Foundation

// MARK: - Reply recipients

/// Who a reply goes to, worked out the way Gmail does it, so the reply pane can say so before Send.
public enum ReplyRecipients {
    /// From the newest message someone else wrote: its sender goes in To, or the addresses in its Reply-To when it has one (a
    /// form or a list that answers from "no-reply"). For reply all, its other To addresses join them and its Cc stays Cc, leaving
    /// out every address in `me` and anyone already listed. With no incoming message at all, the reply goes back to whoever the
    /// user last wrote to. An address that is not a plain mailbox is left out, so nothing odd in a header can add a recipient.
    public static func compute(thread: MailThread, me: [String], replyAll: Bool) -> (to: [MailAddress], cc: [MailAddress]) {
        var seen = Set(me.map { $0.lowercased() })
        func fresh(_ list: [MailAddress]) -> [MailAddress] {
            list.filter { address in
                let key = address.email.lowercased()
                return HeaderText.isMailbox(address.email) && seen.insert(key).inserted
            }
        }
        guard let target = thread.lastIncoming else {
            guard let last = thread.messages.last else { return ([], []) }
            return (fresh(last.to), replyAll ? fresh(last.cc) : [])
        }
        var to = fresh(target.replyTo)
        if to.isEmpty { to = fresh([target.from]) }
        guard replyAll else { return (to, []) }
        return (to + fresh(target.to), fresh(target.cc))
    }
}

// MARK: - Header text

/// Text taken from an email's headers before it is handed back to a provider as a header of an outgoing email.
public enum HeaderText {
    /// One line, with no control characters: a subject decoded from an encoded word can hide a line break, and a line break in a
    /// header starts a new header.
    public static func oneLine(_ text: String) -> String {
        let cleaned = String(String.UnicodeScalarView(text.unicodeScalars.map { scalar in
            CharacterSet.controlCharacters.contains(scalar) || CharacterSet.newlines.contains(scalar) ? " " : scalar
        }))
        return cleaned.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
    }

    /// True for one plain mailbox: something before one "@", a dotted host after it, and nothing that could carry a second
    /// address or a header (spaces, commas, semicolons, brackets, quotes, control characters).
    public static func isMailbox(_ email: String) -> Bool {
        let parts = email.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, parts[1].contains("."), !parts[1].hasPrefix("."), !parts[1].hasSuffix(".") else { return false }
        let banned = CharacterSet(charactersIn: " ,;<>()[]\"\\:").union(.controlCharacters).union(.whitespacesAndNewlines)
        return email.unicodeScalars.allSatisfy { !banned.contains($0) } && !email.hasPrefix("-")
    }
}

// MARK: - Forwarding

public enum ForwardText {
    /// "Fwd: <subject>", not doubled when it already says Fwd: or FW:.
    public static func subject(_ subject: String) -> String {
        let trimmed = HeaderText.oneLine(subject)
        if trimmed.range(of: #"^(fwd?|fw)\s*:"#, options: [.regularExpression, .caseInsensitive]) != nil { return trimmed }
        return trimmed.isEmpty ? "Fwd: (no subject)" : "Fwd: \(trimmed)"
    }

    /// A blank line for the user's own words, then Gmail's forwarded block: who, when, the subject, who it went to, and the text.
    public static func make(message: MailMessage) -> String {
        func person(_ address: MailAddress) -> String {
            if let name = address.name, !name.trimmingCharacters(in: .whitespaces).isEmpty { return "\(name) <\(address.email)>" }
            return address.email
        }
        var lines = ["", "", marker, "From: \(person(message.from))", "Date: \(dateWords(message.date))", "Subject: \(message.subject)"]
        if !message.to.isEmpty { lines.append("To: \(message.to.map(person).joined(separator: ", "))") }
        if !message.cc.isEmpty { lines.append("Cc: \(message.cc.map(person).joined(separator: ", "))") }
        lines.append("")
        lines.append(BodyText.plain(message.bodyText))
        return lines.joined(separator: "\n")
    }

    /// The line that starts the forwarded block. Everything after it is the earlier email, not the user's words.
    public static let marker = "---------- Forwarded message ---------"

    /// "Thu, 26 Nov 2026 at 2:10 pm", in Sydney time.
    static func dateWords(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_AU")
        formatter.timeZone = LocalTime.timeZone
        formatter.dateFormat = "EEE, d MMM yyyy 'at' h:mm a"
        return formatter.string(from: date).replacingOccurrences(of: "AM", with: "am").replacingOccurrences(of: "PM", with: "pm")
    }
}

// MARK: - Attachments

/// Whether the user's own words say a file is attached, so Send can ask before one goes without it.
public enum AttachmentCheck {
    private static let words = try! NSRegularExpression(
        pattern: #"\b(attached|attachments?|enclosed|i['’]ve attached|see the file)\b"#, options: [.caseInsensitive])

    /// Reads only what the user wrote: quoted lines (starting with ">") and everything from a forwarded block down are skipped.
    public static func mentions(_ body: String) -> Bool {
        for raw in body.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix(ForwardText.marker) || line.hasPrefix("-----Original Message-----") { return false }
            if line.hasPrefix(">") { continue }
            if words.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil { return true }
        }
        return false
    }
}

public enum AttachmentNames {
    static let limit = 120
    private static let windowsForbidden = CharacterSet(charactersIn: "<>\"|?*")
    private static let windowsReservedNames: Set<String> = [
        "CON", "PRN", "AUX", "NUL",
        "COM1", "COM2", "COM3", "COM4", "COM5", "COM6", "COM7", "COM8", "COM9",
        "LPT1", "LPT2", "LPT3", "LPT4", "LPT5", "LPT6", "LPT7", "LPT8", "LPT9",
    ]

    /// A file name the sender chose, made safe to write on both macOS and Windows: no folders, no hidden-file dot at the front,
    /// no trailing dots or spaces, no control, bidirectional format, or Windows-forbidden characters, no DOS reserved device names,
    /// and at most 120 characters with the extension kept. Never empty, "." or "..".
    public static func safe(_ name: String) -> String {
        let last = name.split(whereSeparator: { "/\\:".contains($0) }).last.map(String.init) ?? ""
        var cleaned = String(last.unicodeScalars.filter { scalar in
            !CharacterSet.controlCharacters.contains(scalar)
                && scalar.properties.generalCategory != .format
                && !windowsForbidden.contains(scalar)
        }.map(Character.init))
        // Strip leading dots, trailing dots/spaces, and surrounding whitespace in a loop so inputs like ". .." never collapse to "..".
        while true {
            var next = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
            while next.hasPrefix(".") { next.removeFirst() }
            while let tail = next.last, tail == "." || tail == " " { next.removeLast() }
            next = next.trimmingCharacters(in: .whitespacesAndNewlines)
            if next == cleaned { break }
            cleaned = next
        }
        if cleaned.isEmpty || cleaned == "." || cleaned == ".." { return "attachment" }

        let stemBeforeFirstDot = String(cleaned.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
        if windowsReservedNames.contains(stemBeforeFirstDot.uppercased()) {
            cleaned = "_" + cleaned
        }

        guard cleaned.count > limit else { return cleaned }
        let ext: String
        let stem: String
        if let dot = cleaned.lastIndex(of: "."), dot != cleaned.startIndex, dot != cleaned.index(before: cleaned.endIndex) {
            let candidateExt = String(cleaned[cleaned.index(after: dot)...])
            if candidateExt.count <= 10 {
                ext = candidateExt
                stem = String(cleaned[..<dot])
            } else {
                ext = ""
                stem = cleaned
            }
        } else {
            ext = ""
            stem = cleaned
        }
        let keep = ext.isEmpty ? "" : "." + ext
        var prefix = String(stem.prefix(max(1, limit - keep.count))).trimmingCharacters(in: .whitespacesAndNewlines)
        if keep.isEmpty {
            while let tail = prefix.last, tail == "." || tail == " " { prefix.removeLast() }
        }
        let result = prefix + keep
        return result.isEmpty || result == "." || result == ".." ? "attachment" : result
    }

    /// "240 KB", "1.2 MB", "900 bytes".
    public static func size(_ bytes: Int) -> String {
        if bytes < 1000 { return "\(bytes) bytes" }
        if bytes < 1_000_000 { return "\(max(1, Int((Double(bytes) / 1000).rounded()))) KB" }
        let mb = Double(bytes) / 1_000_000
        return mb < 10 ? String(format: "%.1f MB", mb) : "\(Int(mb.rounded())) MB"
    }
}

// MARK: - Snooze

/// A thread hidden from the inbox on this Mac until a time. Nothing about it is ever sent to the mailbox.
public struct Snooze: Codable, Hashable, Sendable {
    public var threadKey: String
    public var until: Date
    public var snoozedAt: Date
    /// True once it has come back, until it is next opened: the row then shows as unread with "Back from snooze".
    public var woke: Bool
    public init(threadKey: String, until: Date, snoozedAt: Date, woke: Bool = false) {
        self.threadKey = threadKey; self.until = until; self.snoozedAt = snoozedAt; self.woke = woke
    }
}

public enum Snoozing {
    /// Awake when its time has come, or early when someone else wrote in the thread after it was snoozed.
    public static func isAwake(_ snooze: Snooze, thread: MailThread, now: Date) -> Bool {
        snooze.woke || snooze.until <= now || thread.messages.contains { !$0.isFromMe && $0.date > snooze.snoozedAt }
    }

    /// Splits inbox rows by their snoozes. Sleeping rows leave the inbox for `snoozed` (soonest to wake first). Woken rows come
    /// first in `rows`, unread on this Mac, so each tops its group. `woke` lists the snoozes that have just woken, for saving.
    public static func apply(_ snoozes: [String: Snooze], to rows: [InboxRow], now: Date) -> (rows: [InboxRow], snoozed: [InboxRow], woke: [Snooze]) {
        guard !snoozes.isEmpty else { return (rows, [], []) }
        var awake: [InboxRow] = []
        var rest: [InboxRow] = []
        var asleep: [InboxRow] = []
        var woke: [Snooze] = []
        for var row in rows {
            guard var snooze = snoozes[row.id] else { rest.append(row); continue }
            if isAwake(snooze, thread: row.thread, now: now) {
                if !snooze.woke { snooze.woke = true; woke.append(snooze) }
                row.snooze = snooze
                row.thread.isUnread = true
                awake.append(row)
            } else {
                row.snooze = snooze
                asleep.append(row)
            }
        }
        asleep.sort { $0.snooze!.until != $1.snooze!.until ? $0.snooze!.until < $1.snooze!.until : $0.id < $1.id }
        return (awake + rest, asleep, woke)
    }
}
