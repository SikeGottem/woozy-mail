// Groups IMAP messages into conversations, since IMAP has no thread ids: by Message-ID, In-Reply-To and References, by the server's own THREAD answer when it gives one, and by subject and the same people as a last resort; each group gets an id that stays the same across syncs and moves.
import Foundation
import WoozyMailCore

/// Where one message is: a mailbox, that mailbox's UIDVALIDITY, and the UID. It changes when a message moves.
struct MessageLocation: Hashable, Sendable {
    var mailbox: String
    var uidValidity: Int
    var uid: Int

    /// A string form for an attachment id: never shown, never logged.
    var token: String {
        Threading.base64url(Data("\(uidValidity)\u{1F}\(uid)\u{1F}\(mailbox)".utf8))
    }

    init(mailbox: String, uidValidity: Int, uid: Int) { self.mailbox = mailbox; self.uidValidity = uidValidity; self.uid = uid }

    init?(token: String) {
        guard let data = Threading.unbase64url(token) else { return nil }
        let parts = String(decoding: data, as: UTF8.self).split(separator: "\u{1F}", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3, let validity = Int(parts[0]), let uid = Int(parts[1]) else { return nil }
        self.init(mailbox: String(parts[2]), uidValidity: validity, uid: uid)
    }
}

/// What is known about one message without its body: enough to thread it, show it and find its parts.
struct StoredMessage: Sendable, Hashable {
    var location: MessageLocation
    var headers: MailHeaders
    var parts: [MessagePart]
    var internalDate: Date?
    var size: Int

    var messageID: String? { MIME.messageIDs(headers.first("Message-ID")).first }
    var inReplyTo: [String] { MIME.messageIDs(headers.first("In-Reply-To")) }
    var references: [String] { MIME.messageIDs(headers.first("References")) }
    var subject: String { HeaderText.oneLine(MIME.decodeWords(headers.first("Subject") ?? "")) }
    var from: MailAddress? { MIME.addresses(headers.first("From")).first }
    var to: [MailAddress] { MIME.addresses(headers.first("To")) }
    var cc: [MailAddress] { MIME.addresses(headers.first("Cc")) }
    var date: Date { MIME.parseDate(headers.first("Date")) ?? internalDate ?? .distantPast }

    /// The app's id for the message: its Message-ID, which survives a move; else where it is.
    var appID: String { messageID ?? "u:" + location.token }

    /// The first message of the conversation this one answers, as far as its own headers say.
    var root: String? { references.first ?? inReplyTo.first ?? messageID }
}

enum Threading {
    /// Groups messages. `serverGroups` are sets of messages the server's THREAD command put together. `me` is the user's own
    /// addresses, left out when comparing who a conversation is between. Each group comes with its id; groups are newest first.
    static func group(_ messages: [StoredMessage], serverGroups: [[MessageLocation]] = [], me: Set<String>) -> [(id: String, messages: [StoredMessage])] {
        guard !messages.isEmpty else { return [] }
        var parent = Array(messages.indices)
        func find(_ i: Int) -> Int {
            var i = i
            while parent[i] != i { parent[i] = parent[parent[i]]; i = parent[i] }
            return i
        }
        func union(_ a: Int, _ b: Int) { let ra = find(a), rb = find(b); if ra != rb { parent[max(ra, rb)] = min(ra, rb) } }

        // The same message in two mailboxes (sent to oneself, a copy in Sent) is one message.
        var byID: [String: Int] = [:]
        for (i, m) in messages.enumerated() { if let id = m.messageID?.lowercased() { if let j = byID[id] { union(i, j) } else { byID[id] = i } } }
        // Linked by the ids they name: an answer to a message, or two answers to one message this window doesn't hold.
        var mentioned: [String: Int] = [:]
        for (i, m) in messages.enumerated() {
            for ref in (m.references + m.inReplyTo).map({ $0.lowercased() }) {
                if let j = byID[ref] { union(i, j) }
                if let j = mentioned[ref] { union(i, j) } else { mentioned[ref] = i }
            }
        }
        let index = Dictionary(messages.enumerated().map { ($0.element.location, $0.offset) }, uniquingKeysWith: { a, _ in a })
        for group in serverGroups {
            let members = group.compactMap { index[$0] }
            for member in members.dropFirst() { union(members[0], member) }
        }
        // Last resort, for a reply whose mail app wrote no References or In-Reply-To: the same subject between the same people.
        var bySubject: [String: Int] = [:]
        for (i, m) in messages.enumerated() where m.references.isEmpty && m.inReplyTo.isEmpty {
            let subject = normalisedSubject(m.subject)
            guard !subject.isEmpty else { continue }
            let key = subject + "|" + participants(m, me: me).sorted().joined(separator: ",")
            if let j = bySubject[key], isReply(m.subject) || isReply(messages[j].subject) { union(i, j) }
            if bySubject[key] == nil { bySubject[key] = i }
        }

        var groups: [Int: [StoredMessage]] = [:]
        for i in messages.indices { groups[find(i), default: []].append(messages[i]) }
        return groups.values.map { members in
            let sorted = members.sorted { $0.date < $1.date }
            return (id: threadID(sorted), messages: sorted)
        }.sorted { ($0.messages.last?.date ?? .distantPast) > ($1.messages.last?.date ?? .distantPast) }
    }

    /// The conversation's id: from the first message the oldest member's References name, which every later answer names too,
    /// so it stays the same as messages arrive, move or drop out of the window. A conversation with no ids at all is named
    /// by where its oldest message is.
    static func threadID(_ sortedOldestFirst: [StoredMessage]) -> String {
        if let root = sortedOldestFirst.lazy.compactMap(\.root).first { return "m" + base64url(Data(root.utf8)) }
        return "u" + (sortedOldestFirst.first?.location.token ?? "")
    }

    /// The root Message-ID a thread id was made from, or nil for an id made from a location.
    static func root(ofThreadID id: String) -> String? {
        guard id.hasPrefix("m"), let data = unbase64url(String(id.dropFirst())) else { return nil }
        let text = String(decoding: data, as: UTF8.self)
        return OutgoingMessage.isMessageID(text) ? text : nil
    }

    static func location(ofThreadID id: String) -> MessageLocation? {
        guard id.hasPrefix("u") else { return nil }
        return MessageLocation(token: String(id.dropFirst()))
    }

    /// "Re: Fwd: [list] Lunch?" as "lunch?".
    static func normalisedSubject(_ subject: String) -> String {
        var s = subject.trimmingCharacters(in: .whitespaces)
        while let range = s.range(of: #"^((re|fwd?|aw|sv|antw)(\[\d+\])?\s*:\s*)"#, options: [.regularExpression, .caseInsensitive]) {
            s.removeSubrange(range)
        }
        return s.lowercased().trimmingCharacters(in: .whitespaces)
    }

    static func isReply(_ subject: String) -> Bool {
        subject.range(of: #"^\s*(re|aw|sv|antw)(\[\d+\])?\s*:"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func participants(_ m: StoredMessage, me: Set<String>) -> Set<String> {
        Set(([m.from].compactMap { $0 } + m.to + m.cc).map { $0.email.lowercased() }).subtracting(me)
    }

    static func base64url(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    static func unbase64url(_ text: String) -> Data? {
        var s = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while s.count % 4 != 0 { s += "=" }
        return Data(base64Encoded: s)
    }
}
