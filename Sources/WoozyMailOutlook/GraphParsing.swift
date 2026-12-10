// Decodes Microsoft Graph message JSON and groups messages into Woozy Mail threads by conversation id.
import Foundation
import WoozyMailCore

struct GraphPage<Item: Decodable>: Decodable {
    var value: [Item]
    var nextLink: String?
    enum CodingKeys: String, CodingKey { case value; case nextLink = "@odata.nextLink" }
}

struct GraphEmailAddress: Decodable { var name: String?; var address: String? }
struct GraphRecipient: Decodable { var emailAddress: GraphEmailAddress? }
struct GraphBody: Decodable { var contentType: String?; var content: String? }

struct GraphMessage: Decodable {
    var id: String
    var conversationId: String?
    var subject: String?
    var from: GraphRecipient?
    var sender: GraphRecipient?
    var toRecipients: [GraphRecipient]?
    var ccRecipients: [GraphRecipient]?
    var replyTo: [GraphRecipient]?
    var receivedDateTime: String?
    var sentDateTime: String?
    var bodyPreview: String?
    var body: GraphBody?
    var uniqueBody: GraphBody?
    var isRead: Bool?
    var isDraft: Bool?
    var inferenceClassification: String?
    var webLink: String?
    var parentFolderId: String?

    var conversation: String { conversationId ?? id }
    var date: Date { GraphParsing.date(receivedDateTime) ?? GraphParsing.date(sentDateTime) ?? .distantPast }
    var fromAddress: MailAddress? { GraphParsing.address(from ?? sender) }
}

enum GraphParsing {
    /// Every field a thread needs, for `$select`.
    static let messageFields = [
        "id", "conversationId", "subject", "from", "sender", "toRecipients", "ccRecipients", "replyTo", "receivedDateTime", "sentDateTime",
        "bodyPreview", "body", "uniqueBody", "isRead", "isDraft", "inferenceClassification", "webLink", "parentFolderId",
    ].joined(separator: ",")

    static func page(_ data: Data) throws -> GraphPage<GraphMessage> {
        do { return try JSONDecoder().decode(GraphPage<GraphMessage>.self, from: data) }
        catch { throw MailError("Outlook sent back mail this app cannot read.") }
    }

    private static let plain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]; return f
    }()
    private static let fractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
    }()

    static func date(_ text: String?) -> Date? {
        guard let text, !text.isEmpty else { return nil }
        if let date = plain.date(from: text) { return date }
        // Graph sometimes sends seven fractional digits; the formatter wants at most three.
        let trimmed = text.replacingOccurrences(of: #"\.(\d{3})\d+"#, with: ".$1", options: .regularExpression)
        return fractional.date(from: trimmed)
    }

    static func address(_ recipient: GraphRecipient?) -> MailAddress? {
        guard let email = recipient?.emailAddress?.address?.trimmingCharacters(in: .whitespaces), !email.isEmpty else { return nil }
        let name = recipient?.emailAddress?.name?.trimmingCharacters(in: .whitespaces)
        // Graph often repeats the address as the name; that is no name at all.
        return MailAddress(name: (name?.isEmpty ?? true) || name?.lowercased() == email.lowercased() ? nil : name, email: email)
    }

    /// Words in an address's local part that mean nobody reads replies.
    private static let bulkMarkers = ["noreply", "no-reply", "no_reply", "donotreply", "do-not-reply", "do_not_reply",
                                      "mailer-daemon", "newsletter", "notification", "bounce", "marketing"]

    static func isNoReply(_ email: String) -> Bool {
        let local = email.lowercased().split(separator: "@").first.map(String.init) ?? ""
        return bulkMarkers.contains { local.contains($0) }
    }

    static func message(_ graph: GraphMessage, myAddresses: Set<String>) -> MailMessage {
        let from = graph.fromAddress ?? MailAddress(name: nil, email: "unknown@unknown")
        let source = [graph.uniqueBody, graph.body].compactMap { $0 }.first { !($0.content ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let isHTML = source?.contentType?.lowercased() == "html"
        var text = OutlookBodyCleaner.clean(source?.content ?? "", isHTML: isHTML)
        var quoted = text.isEmpty ? nil : OutlookBodyCleaner.quoted(source?.content ?? "", isHTML: isHTML)
        if text.isEmpty { text = OutlookBodyCleaner.clean(graph.bodyPreview ?? "", isHTML: false); quoted = nil }
        return MailMessage(
            id: graph.id,
            threadID: graph.conversation,
            from: from,
            to: (graph.toRecipients ?? []).compactMap(address),
            cc: (graph.ccRecipients ?? []).compactMap(address),
            subject: graph.subject ?? "",
            date: graph.date,
            bodyText: text,
            snippet: (graph.bodyPreview ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            isFromMe: myAddresses.contains(from.email.lowercased()),
            replyTo: (graph.replyTo ?? []).compactMap(address).filter { $0.email.lowercased() != from.email.lowercased() },
            quotedText: quoted
        )
    }

    /// One thread from all the messages of a conversation. Drafts are left out. Nil when nothing is left.
    static func thread(conversationID: String, messages graphMessages: [GraphMessage], account: MailAccount, myAddresses: Set<String>) -> MailThread? {
        var seen = Set<String>()
        let kept = graphMessages
            .filter { $0.isDraft != true && seen.insert($0.id).inserted }
            .sorted { $0.date < $1.date }
        guard !kept.isEmpty else { return nil }
        let messages = kept.map { message($0, myAddresses: myAddresses) }
        let lastIncomingIndex = messages.lastIndex { !$0.isFromMe }
        let lastIncomingGraph = lastIncomingIndex.map { kept[$0] }

        let subject = messages.first { !$0.subject.trimmingCharacters(in: .whitespaces).isEmpty }?.subject ?? "(no subject)"
        let isUnread = zip(kept, messages).contains { $0.isRead == false && !$1.isFromMe }
        let isBulk: Bool = {
            guard let last = lastIncomingGraph, let index = lastIncomingIndex else { return false }
            return last.inferenceClassification?.lowercased() == "other" || isNoReply(messages[index].from.email)
        }()
        let link = (lastIncomingGraph ?? kept.last)?.webLink.flatMap(URL.init(string:))
        return MailThread(id: conversationID, accountID: account.id, subject: subject, messages: messages,
                          isUnread: isUnread, isBulk: isBulk, webURL: link)
    }

    /// Conversation ids in first-seen order (the inbox is newest first), with their messages.
    static func group(_ messages: [GraphMessage]) -> [(id: String, messages: [GraphMessage])] {
        var order: [String] = []
        var byID: [String: [GraphMessage]] = [:]
        for message in messages where message.isDraft != true {
            if byID[message.conversation] == nil { order.append(message.conversation) }
            byID[message.conversation, default: []].append(message)
        }
        return order.map { ($0, byID[$0] ?? []) }
    }
}

/// Graph's error body: {"error": {"code": "...", "message": "..."}}. Never includes a token.
enum GraphError {
    struct Body: Decodable { struct Inner: Decodable { var code: String?; var message: String? }; var error: Inner? }

    static func from(_ response: HTTPResponse) -> MailError {
        let inner = (try? JSONDecoder().decode(Body.self, from: response.body))?.error
        let detail = inner?.message ?? inner?.code ?? "HTTP \(response.status)"
        switch response.status {
        case 401: return MailError("Outlook refused the sign-in. Sign in to Outlook again. (\(detail))")
        case 403: return MailError("Outlook does not allow this for this mailbox. (\(detail))")
        case 404: return MailError("Outlook could not find that mail. (\(detail))")
        case 429, 503: return MailError("Outlook is busy. Try again in a minute. (\(detail))")
        default: return MailError("Outlook: \(detail)")
        }
    }
}
