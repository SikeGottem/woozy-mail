// Reads, replies to, archives and marks read an Outlook (Microsoft 365) mailbox over Microsoft Graph v1.0, as a MailProvider.
import Foundation
import WoozyMailCore

/// Per-account thread-safe sync state: memoizes Graph `uniqueBody` 400 fallback, caches unchanged inbox conversations
/// keyed by fingerprint, and shares 429 throttle cooldown across parallel workers.
final class OutlookSyncState: @unchecked Sendable {
    static let maxCachedConversations = 200
    static let conversationCacheTTL: TimeInterval = 300

    private struct CachedConversation {
        var fingerprint: String
        var thread: MailThread
        var cachedAt: Date
        var tick: UInt64
    }

    private let lock = NSLock()
    private var uniqueBodyRejected = false
    private var cooldownUntil: Date?
    private var conversations: [String: CachedConversation] = [:]
    private var tick: UInt64 = 0

    var isUniqueBodyRejected: Bool { lock.withLock { uniqueBodyRejected } }

    func markUniqueBodyRejected() {
        lock.withLock { uniqueBodyRejected = true }
    }

    func cachedThread(for conversationID: String, fingerprint: String, now: Date) -> MailThread? {
        lock.withLock {
            guard var entry = conversations[conversationID],
                  entry.fingerprint == fingerprint,
                  now.timeIntervalSince(entry.cachedAt) < Self.conversationCacheTTL else {
                return nil
            }
            tick &+= 1
            entry.tick = tick
            conversations[conversationID] = entry
            return entry.thread
        }
    }

    func storeThread(_ thread: MailThread, for conversationID: String, fingerprint: String, now: Date) {
        lock.withLock {
            tick &+= 1
            conversations[conversationID] = CachedConversation(fingerprint: fingerprint, thread: thread, cachedAt: now, tick: tick)
            if conversations.count > Self.maxCachedConversations {
                let oldest = conversations.keys.sorted { (conversations[$0]?.tick ?? 0) < (conversations[$1]?.tick ?? 0) }
                for key in oldest.prefix(conversations.count - Self.maxCachedConversations) {
                    conversations.removeValue(forKey: key)
                }
            }
        }
    }

    func invalidate(conversationID: String) {
        lock.withLock { _ = conversations.removeValue(forKey: conversationID) }
    }

    func recordThrottle(delay: TimeInterval, now: Date) {
        guard delay > 0 else { return }
        lock.withLock {
            let until = now.addingTimeInterval(delay)
            if let existing = cooldownUntil {
                if until > existing { cooldownUntil = until }
            } else {
                cooldownUntil = until
            }
        }
    }

    func remainingCooldown(now: Date) -> TimeInterval {
        lock.withLock {
            guard let until = cooldownUntil else { return 0 }
            let remaining = until.timeIntervalSince(now)
            if remaining <= 0 { cooldownUntil = nil; return 0 }
            return remaining
        }
    }

    func clearCooldown(now: Date) {
        lock.withLock {
            if let until = cooldownUntil, until <= now { cooldownUntil = nil }
        }
    }

    /// Stable fingerprint of a conversation's inbox messages from lightweight listing fields.
    static func fingerprint(of messages: [GraphMessage]) -> String {
        let sortedMessages = messages.sorted { $0.id < $1.id }
        let entries: [String] = sortedMessages.map { m in
            let readFlag: String = m.isRead.map { $0 ? "1" : "0" } ?? ""
            let draftFlag: String = m.isDraft.map { $0 ? "1" : "0" } ?? ""
            let categories: String = (m.categories ?? []).sorted().joined(separator: "\u{1D}")
            let fields: [String] = [
                m.id,
                m.changeKey ?? "",
                m.lastModifiedDateTime ?? "",
                m.receivedDateTime ?? "",
                m.sentDateTime ?? "",
                readFlag,
                draftFlag,
                m.flag?.flagStatus ?? "",
                categories,
            ]
            return fields.joined(separator: "\u{1F}")
        }
        return entries.joined(separator: "\u{1E}")
    }
}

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
    private let now: @Sendable () -> Date
    private let sleep: @Sendable (TimeInterval) async throws -> Void
    private let state = OutlookSyncState()

    public init(account: MailAccount, auth: OutlookAuth) {
        self.init(account: account, auth: auth, http: URLSessionHTTP())
    }

    /// The seam tests use: a fake HTTP sender, optional clock, and a sleep that returns at once.
    public init(account: MailAccount, auth: OutlookAuth, http: HTTPSending,
                now: @escaping @Sendable () -> Date = { Date() },
                sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(nanoseconds: UInt64(max(0, $0) * 1_000_000_000)) }) {
        self.account = account
        self.auth = auth
        self.http = http
        self.now = now
        self.sleep = sleep
    }

    // MARK: MailProvider

    public var labelSyncMode: MailLabelSyncMode { .remote }

    /// Newest inbox messages, grouped by conversation; each conversation is then fetched whole across folders, so the
    /// user's own sent replies are in it. Unchanged conversations are served from cache; if some conversations cannot be
    /// fetched, this throws `PartialInboxFetch` with the rest.
    public func fetchInbox(limit: Int) async throws -> [MailThread] {
        guard limit > 0 else { return [] }
        var inbox: [GraphMessage] = []
        var seenConversations: Set<String> = []
        var next: URL? = URLBuilder.url(Self.graphBase + "/me/mailFolders/inbox/messages", [
            ("$select", GraphParsing.inboxListFields),
            ("$orderby", "receivedDateTime desc"),
            ("$top", String(min(100, max(10, limit * 2)))),
        ])
        var pages = 0
        while let url = next, pages < Self.maxInboxPages, seenConversations.count < limit {
            try Task.checkCancellation()
            let page = try await getPage(url)
            inbox += page.value
            for message in page.value where message.isDraft != true {
                seenConversations.insert(message.conversation)
            }
            next = page.nextLink.flatMap(Self.validatedGraphURL)
            pages += 1
        }
        let conversations = Array(GraphParsing.group(inbox).prefix(limit))
        let currentTime = now()
        var cachedThreads: [Int: MailThread] = [:]
        var fingerprints: [Int: String] = [:]
        var toFetch: [(index: Int, id: String)] = []
        for (index, conversation) in conversations.enumerated() {
            let fp = OutlookSyncState.fingerprint(of: conversation.messages)
            fingerprints[index] = fp
            if let cached = state.cachedThread(for: conversation.id, fingerprint: fp, now: currentTime) {
                cachedThreads[index] = cached
            } else {
                toFetch.append((index, conversation.id))
            }
        }

        let mine = toFetch.isEmpty ? Set<String>() : await myAddresses()

        struct ConversationFetchOutcome: Sendable {
            let index: Int
            let messages: [GraphMessage]?
            let error: (any Error)?
        }

        var full: [Int: [GraphMessage]] = [:]
        var failures: [Int: Error] = [:]
        if !toFetch.isEmpty {
            await withTaskGroup(of: ConversationFetchOutcome.self) { group in
                var nextOffset = 0
                func addNext() {
                    guard !Task.isCancelled, nextOffset < toFetch.count else { return }
                    let target = toFetch[nextOffset]
                    nextOffset += 1
                    group.addTask { [index = target.index, id = target.id] in
                        do {
                            try Task.checkCancellation()
                            return ConversationFetchOutcome(index: index, messages: try await self.conversationMessages(id), error: nil)
                        } catch {
                            return ConversationFetchOutcome(index: index, messages: nil, error: error)
                        }
                    }
                }
                for _ in 0..<Self.parallelConversations { addNext() }
                while let outcome = await group.next() {
                    if let messages = outcome.messages {
                        full[outcome.index] = messages
                    } else if let error = outcome.error {
                        failures[outcome.index] = error
                    }
                    if Task.isCancelled {
                        group.cancelAll()
                    } else {
                        addNext()
                    }
                }
            }
        }
        try Task.checkCancellation()

        // A conversation whose whole fetch failed is left out rather than built from its inbox copies alone: those lack the user's
        // replies in Sent Items, so it would wrongly look unanswered. It is named instead, so its cached copy stays as it was.
        var threads: [MailThread] = []
        var failed: [String] = []
        for (index, conversation) in conversations.enumerated() {
            if let cached = cachedThreads[index] {
                threads.append(cached)
                continue
            }
            if failures[index] != nil { failed.append(conversation.id); continue }
            let messages = full[index].flatMap { $0.isEmpty ? nil : $0 } ?? conversation.messages
            if let thread = GraphParsing.thread(conversationID: conversation.id, messages: messages, account: account, myAddresses: mine) {
                threads.append(thread)
                if let fp = fingerprints[index] {
                    state.storeThread(thread, for: conversation.id, fingerprint: fp, now: currentTime)
                }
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
        state.invalidate(conversationID: threadID)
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
        state.invalidate(conversationID: threadID)
    }

    /// Moves the conversation's archived messages back to the inbox.
    public func unarchive(threadID: String) async throws {
        let archived = try await conversationMessages(threadID, folder: "archive", fields: "id")
        for message in archived {
            _ = try await send("POST", messageURL(message.id, "move"), json: ["destinationId": "inbox"])
        }
        state.invalidate(conversationID: threadID)
    }

    /// Marks every unread message of the conversation read.
    public func markRead(threadID: String) async throws {
        let messages = try await conversationMessages(threadID, fields: "id,isRead")
        for message in messages where message.isRead == false {
            _ = try await send("PATCH", messageURL(message.id), json: ["isRead": true])
        }
        state.invalidate(conversationID: threadID)
    }

    /// Marks the newest message of the conversation unread, as Outlook's own Mark as unread does.
    public func markUnread(threadID: String) async throws {
        let messages = try await conversationMessages(threadID, fields: "id,isRead,receivedDateTime,sentDateTime")
        guard let newest = messages.max(by: { $0.date < $1.date }) else { return }
        _ = try await send("PATCH", messageURL(newest.id), json: ["isRead": false])
        state.invalidate(conversationID: threadID)
    }

    /// Outlook has flags, not stars: on flags the newest message, off clears the flag on every message of the conversation.
    public func setStarred(threadID: String, _ on: Bool) async throws {
        let messages = try await conversationMessages(threadID, fields: "id,receivedDateTime,sentDateTime")
        let targets = on ? Array(messages.sorted { $0.date > $1.date }.prefix(1)) : messages
        for message in targets {
            _ = try await send("PATCH", messageURL(message.id), json: ["flag": ["flagStatus": on ? "flagged" : "notFlagged"]])
        }
        state.invalidate(conversationID: threadID)
    }

    public func attachment(messageID: String, attachmentID: String, name: String) async throws -> URL {
        throw MailError("Open it in Outlook for now.")
    }

    // MARK: Labels (Outlook Categories)

    private static let masterCategoriesURL = URL(string: graphBase + "/me/outlook/masterCategories")!

    private static func masterCategoryURL(_ id: String) -> URL {
        URL(string: graphBase + "/me/outlook/masterCategories/" + URLBuilder.encode(id))!
    }

    /// Reads `/me/outlook/masterCategories`. Returns `nil` cleanly when HTTP 403 indicates `MailboxSettings.Read` is not consented.
    private func fetchMasterCategories() async throws -> [GraphMasterCategory]? {
        var next: URL? = Self.masterCategoriesURL
        var pages = 0
        var all: [GraphMasterCategory] = []
        while let url = next, pages < Self.maxInboxPages {
            let response = try await send("GET", url, throwOnFailure: false)
            if response.status == 403 { return nil }
            guard response.isSuccess else { throw GraphError.from(response) }
            let page: GraphPage<GraphMasterCategory>
            do {
                page = try JSONDecoder().decode(GraphPage<GraphMasterCategory>.self, from: response.body)
            } catch {
                throw MailError("Outlook sent back categories this app cannot read.")
            }
            all += page.value
            next = page.nextLink.flatMap(Self.validatedGraphURL)
            pages += 1
        }
        return all
    }

    /// Lists Outlook master categories as user labels. Falls back cleanly to `[]` on HTTP 403 (`MailboxSettings.Read` not consented).
    public func fetchLabels() async throws -> [MailLabel] {
        guard let raw = try await fetchMasterCategories() else { return [] }
        var seen = Set<String>()
        var labels: [MailLabel] = []
        for cat in raw {
            let name = cat.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, !MailLabelSafety.isSystemLabelID(name), seen.insert(name).inserted else { continue }
            labels.append(MailLabel(
                id: name,
                accountID: account.id,
                name: name,
                colorHex: MailLabelPalette.hex(forOutlookPreset: cat.color),
                kind: .user,
                isLocalOnly: false
            ))
        }
        return labels.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Creates an Outlook master category when permitted; falls back cleanly on 403 (missing `MailboxSettings.ReadWrite`) or 409 (already exists)
    /// since `PATCH /me/messages/{id}` accepts any category string under `Mail.ReadWrite`.
    public func createLabel(name: String, colorHex: String?) async throws -> MailLabel {
        let cleanName = try MailLabelSafety.validateLabelName(name)
        let normalizedColor = MailLabel.normalizedHex(colorHex)
        let preset = MailLabelPalette.nearestSwatch(for: normalizedColor)?.outlookPreset ?? "preset7"
        let response = try await send(
            "POST",
            Self.masterCategoriesURL,
            json: ["displayName": cleanName, "color": preset],
            throwOnFailure: false
        )
        if response.isSuccess {
            let created = try? JSONDecoder().decode(GraphMasterCategory.self, from: response.body)
            let resolved = created?.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            let finalName = (resolved?.isEmpty == false) ? resolved! : cleanName
            let finalColor = normalizedColor ?? MailLabelPalette.hex(forOutlookPreset: created?.color)
            return MailLabel(id: finalName, accountID: account.id, name: finalName, colorHex: finalColor, kind: .user, isLocalOnly: false)
        }
        if response.status == 403 || response.status == 409 {
            return MailLabel(id: cleanName, accountID: account.id, name: cleanName, colorHex: normalizedColor, kind: .user, isLocalOnly: false)
        }
        throw GraphError.from(response)
    }

    /// Updates an Outlook category color in masterCategories when permitted (with 403 local swatch fallback).
    /// Microsoft Graph v1.0 `PATCH /me/outlook/masterCategories/{id}` only supports patching `color` (`displayName` is immutable),
    /// so category renames are rejected clearly before any HTTP call.
    public func updateLabel(id: String, name: String, colorHex: String?) async throws -> MailLabel {
        let cleanID = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanID.isEmpty else { throw MailError("Label ID cannot be empty.") }
        if MailLabelSafety.isForbiddenSafetyLabel(cleanID) {
            throw MailLabelSafetyError(
                "Woozy Mail never moves mail to Trash, Spam, or Drafts via labels. Use Archive instead.",
                forbiddenLabelID: cleanID
            )
        }
        if MailLabelSafety.isSystemLabelID(cleanID) {
            throw MailError("System label '\(cleanID)' cannot be edited here.")
        }
        let cleanName = try MailLabelSafety.validateLabelName(name)
        let normalizedColor = MailLabel.normalizedHex(colorHex)
        if cleanID != cleanName {
            throw MailError("Outlook doesn't support renaming categories. Create a new label or update this category's color instead.")
        }

        guard let categories = try await fetchMasterCategories() else {
            return MailLabel(id: cleanID, accountID: account.id, name: cleanID, colorHex: normalizedColor, kind: .user, isLocalOnly: false)
        }

        guard let master = categories.first(where: { $0.displayName.caseInsensitiveCompare(cleanID) == .orderedSame || $0.id == cleanID }) else {
            return MailLabel(id: cleanID, accountID: account.id, name: cleanID, colorHex: normalizedColor, kind: .user, isLocalOnly: false)
        }

        var payload: [String: Any] = [:]
        if let preset = MailLabelPalette.nearestSwatch(for: normalizedColor)?.outlookPreset {
            payload["color"] = preset
        }
        if !payload.isEmpty {
            let response = try await send("PATCH", Self.masterCategoryURL(master.id), json: payload, throwOnFailure: false)
            if response.status == 403 {
                return MailLabel(id: cleanID, accountID: account.id, name: cleanID, colorHex: normalizedColor, kind: .user, isLocalOnly: false)
            }
            guard response.isSuccess else { throw GraphError.from(response) }
        }
        let finalColor = normalizedColor ?? MailLabelPalette.hex(forOutlookPreset: master.color)
        return MailLabel(id: cleanID, accountID: account.id, name: cleanID, colorHex: finalColor, kind: .user, isLocalOnly: false)
    }

    /// Applies and/or removes Outlook categories across every message in the conversation. Rejects TRASH/Deleted Items/SPAM/DRAFT before any HTTP call.
    public func modifyLabels(threadID: String, add: [String], remove: [String]) async throws {
        try MailLabelSafety.validateMutation(add: add, remove: remove)
        let cleanAdd = MailLabelSafety.normalizeUserLabelIDs(add)
        let cleanRemove = MailLabelSafety.normalizeUserLabelIDs(remove)
        let cleanRemoveLower = Set(cleanRemove.map { $0.lowercased() })
        let effectiveAdd = cleanAdd.filter { !cleanRemoveLower.contains($0.lowercased()) }
        guard !effectiveAdd.isEmpty || !cleanRemove.isEmpty else { return }

        let messages = try await conversationMessages(threadID, fields: "id,categories")
        for message in messages {
            let existing = MailLabelSafety.normalizeUserLabelIDs(message.categories ?? [])
            let kept = existing.filter { !cleanRemoveLower.contains($0.lowercased()) }
            let updated = MailLabelSafety.normalizeUserLabelIDs(kept + effectiveAdd)
            if updated == existing { continue }
            _ = try await send("PATCH", messageURL(message.id), json: ["categories": updated])
        }
        state.invalidate(conversationID: threadID)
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
        let effectiveFields = (state.isUniqueBodyRejected && fields.contains(",uniqueBody"))
            ? fields.replacingOccurrences(of: ",uniqueBody", with: "")
            : fields
        var next: URL? = URLBuilder.url(Self.graphBase + path, [
            ("$filter", "conversationId eq '\(escaped)'"),
            ("$select", effectiveFields),
            ("$top", "50"),
        ])
        var all: [GraphMessage] = []
        var pages = 0
        while let url = next, pages < Self.maxConversationPages {
            let page = try await getPage(url)
            all += page.value
            // nextLink comes back already encoded; use it as given.
            next = page.nextLink.flatMap(Self.validatedGraphURL)
            pages += 1
        }
        return all
    }

    /// One page of messages. Graph documents `uniqueBody` for a single message; if a list request with it is refused (400),
    /// the rejection is remembered for this account and the same request is made once more without it, so bodies come from
    /// `body` and the quote cutter alone.
    func getPage(_ url: URL) async throws -> GraphPage<GraphMessage> {
        let encodedField = "%2CuniqueBody"
        var target = url
        if state.isUniqueBodyRejected, target.absoluteString.contains(encodedField),
           let plainer = URL(string: target.absoluteString.replacingOccurrences(of: encodedField, with: "")) {
            target = plainer
        }
        var response = try await send("GET", target, throwOnFailure: false)
        if response.status == 400, target.absoluteString.contains(encodedField),
           let plainer = URL(string: target.absoluteString.replacingOccurrences(of: encodedField, with: "")) {
            state.markUniqueBodyRejected()
            response = try await send("GET", plainer, throwOnFailure: false)
        }
        guard response.isSuccess else { throw GraphError.from(response) }
        return try GraphParsing.page(response.body)
    }

    /// Only follows Microsoft Graph `@odata.nextLink` URLs on `https://graph.microsoft.com` with no custom port,
    /// preventing OAuth Bearer token leakage to third-party or downgraded hosts.
    static func validatedGraphURL(_ raw: String) -> URL? {
        guard let url = URL(string: raw),
              url.scheme?.lowercased() == "https",
              url.host?.lowercased() == "graph.microsoft.com",
              url.port == nil else { return nil }
        return url
    }

    func messageURL(_ id: String, _ action: String? = nil) -> URL {
        let base = Self.graphBase + "/me/messages/" + URLBuilder.encode(id)
        return URL(string: action.map { base + "/" + $0 } ?? base)!
    }

    func myAddresses() async -> Set<String> {
        await auth.addresses(for: account.email).union([account.email.lowercased()])
    }

    /// One Graph call with the mailbox's token. A 401 refreshes the token once (coalesced by `failedToken`); 429, 503 and
    /// 504 wait for Retry-After (sharing 429 cooldown across parallel workers) and try again unless `retryOnBusy` is false
    /// (a send, which must never go out twice).
    func send(_ method: String, _ url: URL, json: [String: Any]? = nil, throwOnFailure: Bool = true, retryOnBusy: Bool = true) async throws -> HTTPResponse {
        let body = try json.map { try JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys]) }
        if retryOnBusy {
            let wait = state.remainingCooldown(now: now())
            if wait > 0 {
                try Task.checkCancellation()
                try await sleep(wait)
                try Task.checkCancellation()
            }
        }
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
            if response.isSuccess {
                state.clearCooldown(now: now())
                return response
            }
            if response.status != 401 || refreshed {
                Log.failure("outlook \(account.label)", "\(method) \(Self.kind(of: url)) answered \(response.status)")
            }
            if response.status == 401, !refreshed {
                refreshed = true
                token = try await auth.accessToken(for: account.email, failedToken: token)
                continue
            }
            if retryOnBusy, [429, 503, 504].contains(response.status), retries < Self.maxRetries {
                retries += 1
                let delay = Self.retryDelay(response, attempt: retries)
                if response.status == 429 {
                    state.recordThrottle(delay: delay, now: now())
                }
                try await sleep(delay)
                continue
            }
            guard !throwOnFailure else { throw GraphError.from(response) }
            return response
        }
    }

    private static let httpDateLock = NSLock()
    private static let httpDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return f
    }()

    /// What a request was for, in one word for the log: the last part of its path that is a plain word ("messages", "replyAll",
    /// "sendMail"), never an id or a search.
    static func kind(of url: URL) -> String {
        url.pathComponents.last { $0.range(of: "^[A-Za-z]+$", options: .regularExpression) != nil } ?? "request"
    }

    /// Retry-After in seconds (or an HTTP date), else 2, 4, 8 s. Capped at two minutes.
    static func retryDelay(_ response: HTTPResponse, attempt: Int) -> TimeInterval {
        let fallback = Double(1 << min(max(attempt, 0), 30))
        guard let value = response.header("Retry-After")?.trimmingCharacters(in: .whitespaces) else { return fallback }
        if let seconds = Double(value) { return min(max(seconds, 0), 120) }
        if let date = httpDateLock.withLock({ httpDateFormatter.date(from: value) }) {
            return min(max(date.timeIntervalSinceNow, 0), 120)
        }
        return fallback
    }
}
