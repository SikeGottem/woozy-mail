// Reads, replies to, archives and marks read an Outlook (Microsoft 365) mailbox over Microsoft Graph v1.0, as a MailProvider.
import Foundation
import WoozyMailCore

public struct OutlookGraphProvider: MailProvider {
    public static let graphBase = "https://graph.microsoft.com/v1.0"
    /// Graph allows four requests at once per mailbox; stay under it.
    static let parallelConversations = 3
    static let maxInboxPages = 5
    static let maxConversationPages = 4
    static let maxRetries = 3

    public let account: MailAccount
    public let auth: OutlookAuth
    private let http: HTTPSending
    private let sleep: @Sendable (TimeInterval) async throws -> Void

    public init(account: MailAccount, auth: OutlookAuth) {
        self.init(account: account, auth: auth, http: URLSessionHTTP())
    }

    /// The seam tests use: a fake HTTP sender and a sleep that returns at once.
    public init(account: MailAccount, auth: OutlookAuth, http: HTTPSending,
                sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(nanoseconds: UInt64(max(0, $0) * 1_000_000_000)) }) {
        self.account = account
        self.auth = auth
        self.http = http
        self.sleep = sleep
    }

    // MARK: MailProvider

    /// Newest inbox messages, grouped by conversation; each conversation is then fetched whole across folders, so the
    /// user's own sent replies are in it. If some conversations cannot be fetched, this throws `PartialInboxFetch` with the rest.
    public func fetchInbox(limit: Int) async throws -> [MailThread] {
        guard limit > 0 else { return [] }
        var inbox: [GraphMessage] = []
        var next: URL? = URLBuilder.url(Self.graphBase + "/me/mailFolders/inbox/messages", [
            ("$select", GraphParsing.messageFields),
            ("$orderby", "receivedDateTime desc"),
            ("$top", String(min(100, max(10, limit * 2)))),
        ])
        var pages = 0
        while let url = next, pages < Self.maxInboxPages, GraphParsing.group(inbox).count < limit {
            let page = try await getPage(url)
            inbox += page.value
            next = page.nextLink.flatMap(URL.init(string:))
            pages += 1
        }
        let conversations = Array(GraphParsing.group(inbox).prefix(limit))
        let mine = await myAddresses()

        var full: [Int: [GraphMessage]] = [:]
        var failures: [Int: Error] = [:]
        await withTaskGroup(of: (Int, Result<[GraphMessage], Error>).self) { group in
            var nextIndex = 0
            func addNext() {
                guard nextIndex < conversations.count else { return }
                let index = nextIndex, id = conversations[index].id
                nextIndex += 1
                group.addTask {
                    do { return (index, .success(try await self.conversationMessages(id))) }
                    catch { return (index, .failure(error)) }
                }
            }
            for _ in 0..<Self.parallelConversations { addNext() }
            while let (index, result) = await group.next() {
                switch result {
                case .success(let messages): full[index] = messages
                case .failure(let error): failures[index] = error
                }
                addNext()
            }
        }

        // A conversation whose whole fetch failed is left out rather than built from its inbox copies alone: those lack the user's
        // replies in Sent Items, so it would wrongly look unanswered. It is named instead, so its cached copy stays as it was.
        var threads: [MailThread] = []
        var failed: [String] = []
        for (index, conversation) in conversations.enumerated() {
            if failures[index] != nil { failed.append(conversation.id); continue }
            let messages = full[index].flatMap { $0.isEmpty ? nil : $0 } ?? conversation.messages
            if let thread = GraphParsing.thread(conversationID: conversation.id, messages: messages, account: account, myAddresses: mine) {
                threads.append(thread)
            }
        }
        threads.sort { $0.lastDate > $1.lastDate }
        if !failed.isEmpty {
            let first = failures.sorted { $0.key < $1.key }.first?.value
            if threads.isEmpty, let first { throw first }
            let reason = first?.localizedDescription ?? "it did not come back"
            throw PartialInboxFetch(threads: threads, failedThreadIDs: failed,
                                    message: failed.count == 1 ? "Couldn't read 1 email: \(reason)" : "Couldn't read \(failed.count) emails: \(reason)")
        }
        return threads
    }

    public func fetchThread(id: String) async throws -> MailThread {
        let messages = try await conversationMessages(id)
        guard let thread = GraphParsing.thread(conversationID: id, messages: messages, account: account, myAddresses: await myAddresses()) else {
            throw MailError("That Outlook conversation is not there any more.")
        }
        return thread
    }

    /// Reply-all to the newest message not written by the user, as plain text. Called only from an explicit Send click.
    ///
    /// Uses `POST /me/messages/{id}/replyAll` with `message.body` set to the text (contentType Text), a documented
    /// alternative to `comment` (Graph refuses both at once). It was chosen over `comment` because how `comment` treats
    /// newlines in an HTML thread is unclear. Not checked live: whether Outlook still appends its quoted copy of the thread
    /// below a `message.body` reply. Graph answers 202 with no body, so the new message's id is not known: this returns an
    /// empty string. The sent copy shows up in the thread on the next fetch.
    /// `replyAll` false uses `reply`, which goes to the sender alone.
    public func sendReply(threadID: String, body: String, replyAll: Bool, attachments: [URL], answering: String?) async throws -> String {
        guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw MailError("The reply is empty.") }
        let files = try Self.fileAttachments(attachments)
        let thread = try await fetchThread(id: threadID)
        guard let target = thread.lastIncoming else { throw MailError("There is no message from someone else to reply to.") }
        // Someone wrote after the reply was written: it would go to a message, and maybe to people, the pane never showed.
        if let answering, target.id != answering { throw SendFailure.newerMessage(id: target.id, from: target.from.name ?? target.from.email) }
        var message: [String: Any] = ["body": ["contentType": "Text", "content": body]]
        if !files.isEmpty { message["attachments"] = files }
        let payload: [String: Any] = ["message": message]
        // Never retried on 429/503/504: a busy or timed-out answer can come after Graph has already sent it, so a retry could
        // send it twice. Only the 401 refresh retries, because Graph refuses those before doing anything.
        let response = try await send("POST", messageURL(target.id, replyAll ? "replyAll" : "reply"), json: payload, throwOnFailure: false, retryOnBusy: false)
        if [429, 503, 504].contains(response.status) {
            throw SendFailure.unknown("Outlook was busy (\(response.status)) and gave no clear answer.")
        }
        guard response.isSuccess else { throw GraphError.from(response) }
        return ""
    }

    /// A new plain-text email through Graph's sendMail, saved to Sent. Never retried when Outlook is busy, for the same reason
    /// a reply is not: a busy answer can come after it was sent.
    public func sendNew(to: [String], cc: [String], bcc: [String], subject: String, body: String, attachments: [URL]) async throws -> String {
        guard !to.isEmpty else { throw MailError("The email has nobody to go to.") }
        guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw MailError("The email is empty.") }
        let files = try Self.fileAttachments(attachments)
        func people(_ list: [String]) -> [[String: Any]] { list.map { ["emailAddress": ["address": $0]] } }
        var message: [String: Any] = ["subject": subject, "body": ["contentType": "Text", "content": body], "toRecipients": people(to)]
        if !cc.isEmpty { message["ccRecipients"] = people(cc) }
        if !bcc.isEmpty { message["bccRecipients"] = people(bcc) }
        if !files.isEmpty { message["attachments"] = files }
        let response = try await send("POST", URL(string: Self.graphBase + "/me/sendMail")!, json: ["message": message, "saveToSentItems": true],
                                      throwOnFailure: false, retryOnBusy: false)
        if [429, 503, 504].contains(response.status) {
            throw SendFailure.unknown("Outlook was busy (\(response.status)) and gave no clear answer.")
        }
        guard response.isSuccess else { throw GraphError.from(response) }
        return ""
    }

    /// Moves the conversation's inbox messages to the Archive folder. Never deletes; messages elsewhere are left alone.
    public func archive(threadID: String) async throws {
        let inboxMessages = try await conversationMessages(threadID, folder: "inbox", fields: "id")
        for message in inboxMessages {
            _ = try await send("POST", messageURL(message.id, "move"), json: ["destinationId": "archive"])
        }
    }

    /// Moves the conversation's archived messages back to the inbox.
    public func unarchive(threadID: String) async throws {
        let archived = try await conversationMessages(threadID, folder: "archive", fields: "id")
        for message in archived {
            _ = try await send("POST", messageURL(message.id, "move"), json: ["destinationId": "inbox"])
        }
    }

    /// Marks every unread message of the conversation read.
    public func markRead(threadID: String) async throws {
        let messages = try await conversationMessages(threadID, fields: "id,isRead")
        for message in messages where message.isRead == false {
            _ = try await send("PATCH", messageURL(message.id), json: ["isRead": true])
        }
    }

    /// Marks the newest message of the conversation unread, as Outlook's own Mark as unread does.
    public func markUnread(threadID: String) async throws {
        let messages = try await conversationMessages(threadID, fields: "id,isRead,receivedDateTime,sentDateTime")
        guard let newest = messages.max(by: { $0.date < $1.date }) else { return }
        _ = try await send("PATCH", messageURL(newest.id), json: ["isRead": false])
    }

    /// Outlook has flags, not stars: on flags the newest message, off clears the flag on every message of the conversation.
    public func setStarred(threadID: String, _ on: Bool) async throws {
        let messages = try await conversationMessages(threadID, fields: "id,receivedDateTime,sentDateTime")
        let targets = on ? Array(messages.sorted { $0.date > $1.date }.prefix(1)) : messages
        for message in targets {
            _ = try await send("PATCH", messageURL(message.id), json: ["flag": ["flagStatus": on ? "flagged" : "notFlagged"]])
        }
    }

    /// Searching all of Outlook isn't built yet; the app says it found nothing there.
    public func search(_ query: String, limit: Int) async throws -> [MailThread] { [] }

    public func attachment(messageID: String, attachmentID: String, name: String) async throws -> URL {
        throw MailError("Open it in Outlook for now.")
    }

    /// Graph takes a file inside the message itself only under 3 MB; a bigger one needs an upload session, not built yet.
    static let fileLimit = 3_000_000

    static func fileAttachments(_ files: [URL]) throws -> [[String: Any]] {
        try files.map { url in
            let data: Data
            do { data = try Data(contentsOf: url) } catch { throw MailError("Couldn't read \(url.lastPathComponent) to attach it.") }
            guard data.count < fileLimit else {
                throw MailError("\(url.lastPathComponent) is too big to send from Outlook here. Files under 3 MB work for now.")
            }
            return ["@odata.type": "#microsoft.graph.fileAttachment", "name": url.lastPathComponent,
                    "contentBytes": data.base64EncodedString()]
        }
    }

    // MARK: Requests

    /// All messages of a conversation, across folders unless `folder` is given (a well-known name like "inbox").
    /// No `$orderby`: Graph rejects ordering combined with this filter as inefficient, so they are sorted here.
    func conversationMessages(_ conversationID: String, folder: String? = nil, fields: String = GraphParsing.messageFields) async throws -> [GraphMessage] {
        let path = folder.map { "/me/mailFolders/\(URLBuilder.encode($0))/messages" } ?? "/me/messages"
        let escaped = conversationID.replacingOccurrences(of: "'", with: "''")
        var next: URL? = URLBuilder.url(Self.graphBase + path, [
            ("$filter", "conversationId eq '\(escaped)'"),
            ("$select", fields),
            ("$top", "50"),
        ])
        var all: [GraphMessage] = []
        var pages = 0
        while let url = next, pages < Self.maxConversationPages {
            let page = try await getPage(url)
            all += page.value
            // nextLink comes back already encoded; use it as given.
            next = page.nextLink.flatMap(URL.init(string:))
            pages += 1
        }
        return all
    }

    /// One page of messages. Graph documents `uniqueBody` for a single message; if a list request with it is refused (400),
    /// the same request is made once more without it, and bodies then come from `body` and the quote cutter alone.
    func getPage(_ url: URL) async throws -> GraphPage<GraphMessage> {
        var response = try await send("GET", url, throwOnFailure: false)
        let encodedField = "%2CuniqueBody"
        if response.status == 400, url.absoluteString.contains(encodedField),
           let plainer = URL(string: url.absoluteString.replacingOccurrences(of: encodedField, with: "")) {
            response = try await send("GET", plainer, throwOnFailure: false)
        }
        guard response.isSuccess else { throw GraphError.from(response) }
        return try GraphParsing.page(response.body)
    }

    func messageURL(_ id: String, _ action: String? = nil) -> URL {
        let base = Self.graphBase + "/me/messages/" + URLBuilder.encode(id)
        return URL(string: action.map { base + "/" + $0 } ?? base)!
    }

    private func myAddresses() async -> Set<String> {
        await auth.addresses(for: account.email).union([account.email.lowercased()])
    }

    /// One Graph call with the mailbox's token. A 401 refreshes the token once; 429, 503 and 504 wait for Retry-After and try
    /// again unless `retryOnBusy` is false (a send, which must never go out twice).
    func send(_ method: String, _ url: URL, json: [String: Any]? = nil, throwOnFailure: Bool = true, retryOnBusy: Bool = true) async throws -> HTTPResponse {
        let body = try json.map { try JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys]) }
        var token = try await auth.accessToken(for: account.email)
        var refreshed = false
        var retries = 0
        while true {
            var headers = [
                "Authorization": "Bearer \(token)",
                "Accept": "application/json",
                "Prefer": #"outlook.body-content-type="text""#,
            ]
            if body != nil { headers["Content-Type"] = "application/json" }
            let response: HTTPResponse
            do {
                response = try await http.send(HTTPRequest(method: method, url: url, headers: headers, body: body))
            } catch {
                Log.failure("outlook \(account.label)", "\(method) \(Self.kind(of: url)) did not finish", error)
                throw error
            }
            if !response.isSuccess, response.status != 401 || refreshed {
                Log.failure("outlook \(account.label)", "\(method) \(Self.kind(of: url)) answered \(response.status)")
            }
            if response.status == 401, !refreshed {
                refreshed = true
                token = try await auth.accessToken(for: account.email, forceRefresh: true)
                continue
            }
            if retryOnBusy, [429, 503, 504].contains(response.status), retries < Self.maxRetries {
                retries += 1
                try await sleep(Self.retryDelay(response, attempt: retries))
                continue
            }
            guard response.isSuccess || !throwOnFailure else { throw GraphError.from(response) }
            return response
        }
    }

    /// What a request was for, in one word for the log: the last part of its path that is a plain word ("messages", "replyAll",
    /// "sendMail"), never an id or a search.
    static func kind(of url: URL) -> String {
        url.pathComponents.last { $0.range(of: "^[A-Za-z]+$", options: .regularExpression) != nil } ?? "request"
    }

    /// Retry-After in seconds (or an HTTP date), else 2, 4, 8 s. Capped at two minutes.
    static func retryDelay(_ response: HTTPResponse, attempt: Int) -> TimeInterval {
        let fallback = pow(2, Double(attempt))
        guard let value = response.header("Retry-After")?.trimmingCharacters(in: .whitespaces) else { return fallback }
        if let seconds = Double(value) { return min(max(seconds, 0), 120) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        if let date = formatter.date(from: value) { return min(max(date.timeIntervalSinceNow, 0), 120) }
        return fallback
    }
}
