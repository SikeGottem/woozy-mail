// Direct Gmail REST API v1 provider backed by native GoogleAuth OAuth tokens: reads, searches, replies, sends, archives, stars, marks read/unread, and downloads quarantined attachments with zero external CLI tools.
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import WoozyMailCore

public struct GmailAPIProvider: MailProvider {
    public static let apiBase = "https://gmail.googleapis.com/gmail/v1/users/me"
    static let concurrency = 4
    static let batchSize = 12

    public let account: MailAccount
    private let auth: GoogleAuth
    private let http: GoogleHTTPSending
    let files: URL
    let state = GmailSyncState()
    private let now: @Sendable () -> Date

    public init(
        account: MailAccount,
        auth: GoogleAuth,
        http: GoogleHTTPSending = GoogleURLSessionHTTP(),
        files: URL = GmailGogProvider.launchFiles,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.account = account
        self.auth = auth
        self.http = http
        self.files = files
        self.now = now
    }

    // MARK: - MailProvider

    public var labelSyncMode: MailLabelSyncMode { .remote }

    public func fetchInbox(limit: Int) async throws -> [MailThread] {
        guard limit > 0 else { return [] }
        try checkCooldown()
        let hits = try await listThreads(query: "in:inbox", limit: limit)
        guard !hits.isEmpty else {
            state.noteSuccess(now: now())
            return []
        }
        state.forgetAll(except: Set(hits.map(\.id)))
        let (threads, failed, firstError) = await fetchThreads(hits)
        try Task.checkCancellation()
        if threads.isEmpty, let firstError { throw firstError }
        if failed.isEmpty { state.noteSuccess(now: now()) }
        if !failed.isEmpty {
            let reason = firstError?.localizedDescription ?? "it did not come back"
            throw PartialInboxFetch(
                threads: threads,
                failedThreadIDs: failed,
                message: failed.count == 1 ? "Couldn't read 1 email: \(reason)" : "Couldn't read \(failed.count) emails: \(reason)"
            )
        }
        return threads
    }

    public func search(_ query: String, limit: Int) async throws -> [MailThread] {
        try await searchReading(query, limit: limit).threads
    }

    public func searchReading(_ query: String, limit: Int) async throws -> SearchReading {
        let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty, limit > 0 else { return SearchReading(threads: []) }
        try checkCooldown()
        let hits = try await listThreads(query: words, limit: limit)
        guard !hits.isEmpty else { return SearchReading(threads: []) }
        let (threads, failed, firstError) = await fetchThreads(hits)
        try Task.checkCancellation()
        if threads.isEmpty, let firstError { throw firstError }
        return SearchReading(threads: threads, missed: failed.count)
    }

    /// Who each draft is to, its subject and when it was saved: Gmail's `metadata` format, which leaves the text out.
    public func unsentDrafts(limit: Int) async throws -> [UnsentDraft]? {
        guard limit > 0 else { return [] }
        let url = GoogleURLBuilder.url("\(Self.apiBase)/drafts", [("maxResults", String(limit))])
        let response = try await authorizedRequest(method: "GET", url: url, respectCooldown: true)
        struct Listing: Decodable {
            struct Item: Decodable { var message: GmailAPIMessage? }
            var drafts: [Item]?
        }
        guard let listing = try? JSONDecoder().decode(Listing.self, from: response.body) else {
            throw MailError("Gmail returned something unreadable for your drafts.")
        }
        let ids = (listing.drafts ?? []).compactMap { $0.message?.id }
        var drafts: [UnsentDraft] = []
        for start in stride(from: 0, to: ids.count, by: Self.concurrency) {
            let batch = Array(ids[start..<min(start + Self.concurrency, ids.count)])
            drafts += try await withThrowingTaskGroup(of: UnsentDraft?.self) { group in
                for id in batch { group.addTask { try await self.draftSummary(messageID: id) } }
                var read: [UnsentDraft] = []
                for try await draft in group { if let draft { read.append(draft) } }
                return read
            }
        }
        return drafts.sorted { $0.savedAt > $1.savedAt }
    }

    /// Nil when it was sent or thrown out between the listing and this read.
    private func draftSummary(messageID: String) async throws -> UnsentDraft? {
        let url = GoogleURLBuilder.url("\(Self.apiBase)/messages/\(GoogleURLBuilder.encode(try Self.validateID(messageID)))", [
            ("format", "metadata"), ("metadataHeaders", "To"), ("metadataHeaders", "Subject"),
        ])
        let response = try await authorizedRawRequest(method: "GET", url: url, respectCooldown: true)
        if response.status == 404 { return nil }
        guard let message = try? JSONDecoder().decode(GmailAPIMessage.self, from: try verifyResponse(response).body) else {
            throw MailError("Gmail returned something unreadable for a draft.")
        }
        guard (message.labelIds ?? ["DRAFT"]).contains("DRAFT") else { return nil }
        return GmailParsing.draft(message, id: messageID, account: account)
    }

    public func searchProgressively(_ query: String, limit: Int) -> AsyncThrowingStream<[MailThread], Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !words.isEmpty, limit > 0 else { continuation.finish(); return }
                    try checkCooldown()
                    let hits = try await listThreads(query: words, limit: limit)
                    let ids = hits.map(\.id)
                    var results: [Int: MailThread?] = [:]
                    var pending: [Int] = []
                    for (index, hit) in hits.enumerated() {
                        if let cached = state.cached(id: hit.id, fingerprint: hit.fingerprint) {
                            results[index] = .some(cached)
                        } else {
                            pending.append(index)
                        }
                    }
                    var firstError: Error?
                    var delivered = 0
                    var sent = 0
                    func flush() {
                        var end = delivered
                        while end < ids.count, results[end] != nil { end += 1 }
                        guard end > delivered, end - delivered >= Self.batchSize || end == ids.count else { return }
                        let batch = (delivered..<end).compactMap { results[$0] ?? nil }.sorted { $0.lastDate > $1.lastDate }
                        delivered = end
                        if !batch.isEmpty { sent += batch.count; continuation.yield(batch) }
                    }
                    await withTaskGroup(of: ProgressiveOutcome.self) { group in
                        var next = 0
                        func launch() {
                            guard next < pending.count, !coolingDown, !Task.isCancelled else { return }
                            let index = pending[next], hit = hits[index]
                            next += 1
                            group.addTask { [index, hit] in
                                do { return ProgressiveOutcome(index: index, thread: try await self.download(hit), error: nil) }
                                catch { return ProgressiveOutcome(index: index, thread: nil, error: error) }
                            }
                        }
                        flush()
                        for _ in 0..<min(Self.concurrency, pending.count) { launch() }
                        while let outcome = await group.next() {
                            results[outcome.index] = .some(outcome.thread)
                            if let error = outcome.error { firstError = firstError ?? error }
                            flush()
                            if Task.isCancelled { group.cancelAll(); break }
                            launch()
                        }
                    }
                    if !Task.isCancelled, delivered < ids.count {
                        for index in ids.indices where results[index] == nil { results[index] = .some(nil) }
                        flush()
                        if firstError == nil, let left = state.cooldownLeft(now: now()) { firstError = cooldownError(left) }
                    }
                    if sent == 0, let firstError { throw firstError }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func fetchThread(id: String) async throws -> MailThread {
        let raw = try await fetchRawThread(id: id, respectCooldown: false)
        return try GmailParsing.build(thread: raw, fallbackID: id, account: account)
    }

    public func sendReply(threadID: String, body: String, replyAll: Bool, attachments: [URL], answering: String?) async throws -> String {
        guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw MailError("The reply is empty.")
        }
        let rawThread = try await fetchRawThread(id: threadID, respectCooldown: false)
        let thread = try GmailParsing.build(thread: rawThread, fallbackID: threadID, account: account)
        if let answering, let newest = thread.lastIncoming, newest.id != answering {
            throw SendFailure.newerMessage(id: newest.id, from: newest.from.name ?? newest.from.email)
        }
        let base = thread.lastIncoming.flatMap { $0.subject.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0.subject } ?? thread.subject
        let subject = GmailGogProvider.replySubject(base)
        let people = ReplyRecipients.compute(thread: thread, me: [account.email], replyAll: replyAll)
        guard !people.to.isEmpty else { throw MailError("There is nobody to reply to on this email.") }

        // Find RFC 2822 Message-ID / References from the message we are answering so Gmail and recipients thread properly.
        let targetRawMessage = (thread.lastIncoming.flatMap { incoming in
            rawThread.messages?.first { $0.id == incoming.id }
        }) ?? rawThread.messages?.last
        let replyMessageID = targetRawMessage.flatMap { GmailParsing.header("Message-ID", in: $0)?.trimmingCharacters(in: .whitespacesAndNewlines) }
        var refs: [String] = []
        if let existingRefs = targetRawMessage.flatMap({ GmailParsing.header("References", in: $0) }) {
            refs = existingRefs.split(whereSeparator: \.isWhitespace).map(String.init)
        }
        if let replyMessageID, !replyMessageID.isEmpty, !refs.contains(replyMessageID) {
            refs.append(replyMessageID)
        }

        let raw = try GmailMIMEBuilder.buildRaw(
            from: account.email,
            to: people.to.map(\.email),
            cc: people.cc.map(\.email),
            subject: subject,
            body: body,
            inReplyTo: replyMessageID,
            references: refs,
            attachments: attachments
        )
        let payload = try JSONSerialization.data(withJSONObject: ["raw": raw, "threadId": threadID])
        let response = try await authorizedRequest(
            method: "POST",
            url: URL(string: "\(Self.apiBase)/messages/send")!,
            headers: ["Content-Type": "application/json", "Accept": "application/json"],
            body: payload,
            respectCooldown: false
        )
        state.forget(id: threadID)
        guard let id = Self.extractMessageID(from: response.body) else {
            throw GmailGogProvider.unconfirmed
        }
        return id
    }

    public func sendNew(to: [String], cc: [String], bcc: [String], subject: String, body: String, attachments: [URL]) async throws -> String {
        guard !to.isEmpty else { throw MailError("The email has nobody to go to.") }
        guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw MailError("The email is empty.") }
        let raw = try GmailMIMEBuilder.buildRaw(
            from: account.email,
            to: to,
            cc: cc,
            bcc: bcc,
            subject: subject,
            body: body,
            attachments: attachments
        )
        let payload = try JSONSerialization.data(withJSONObject: ["raw": raw])
        let response = try await authorizedRequest(
            method: "POST",
            url: URL(string: "\(Self.apiBase)/messages/send")!,
            headers: ["Content-Type": "application/json", "Accept": "application/json"],
            body: payload,
            respectCooldown: false
        )
        guard let id = Self.extractMessageID(from: response.body) else {
            throw GmailGogProvider.unconfirmed
        }
        return id
    }

    public func archive(threadID: String) async throws {
        try await modifyThread(threadID, add: [], remove: ["INBOX"])
    }

    public func unarchive(threadID: String) async throws {
        try await modifyThread(threadID, add: ["INBOX"], remove: [])
    }

    public func markRead(threadID: String) async throws {
        try await modifyThread(threadID, add: [], remove: ["UNREAD"])
    }

    public func markUnread(threadID: String) async throws {
        try await modifyThread(threadID, add: ["UNREAD"], remove: [])
    }

    public func setStarred(threadID: String, _ on: Bool) async throws {
        try await modifyThread(threadID, add: on ? ["STARRED"] : [], remove: on ? [] : ["STARRED"])
    }

    public func fetchLabels() async throws -> [MailLabel] {
        let url = URL(string: "\(Self.apiBase)/labels")!
        let response = try await authorizedRequest(method: "GET", url: url, respectCooldown: true)
        let rawLabels = try GmailParsing.decodeLabels(response.body)
        return rawLabels
            .compactMap { GmailParsing.parseLabel($0, accountID: account.id) }
            .sorted { lhs, rhs in
                let cmp = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
                if cmp != .orderedSame { return cmp == .orderedAscending }
                return lhs.id < rhs.id
            }
    }

    public func createLabel(name: String, colorHex: String?) async throws -> MailLabel {
        let cleanName = try MailLabelSafety.validateLabelName(name)
        var body: [String: Any] = [
            "name": cleanName,
            "labelListVisibility": "labelShow",
            "messageListVisibility": "show",
        ]
        let swatch = MailLabelPalette.nearestSwatch(for: colorHex)
        if let swatch {
            body["color"] = [
                "backgroundColor": swatch.hex,
                "textColor": swatch.gmailTextHex,
            ]
        }
        let payload = try JSONSerialization.data(withJSONObject: body)
        let response = try await authorizedRawRequest(
            method: "POST",
            url: URL(string: "\(Self.apiBase)/labels")!,
            headers: ["Content-Type": "application/json", "Accept": "application/json"],
            body: payload,
            respectCooldown: false
        )
        if response.status == 409 {
            throw MailError("A label named \"\(cleanName)\" already exists.")
        }
        let checked = try verifyResponse(response)
        guard let raw = GmailParsing.decodeLabel(checked.body),
              var label = GmailParsing.parseLabel(raw, accountID: account.id) else {
            throw MailError("Gmail didn't return the created label.")
        }
        if label.colorHex == nil, let swatch { label.colorHex = swatch.hex }
        return label
    }

    public func updateLabel(id: String, name: String, colorHex: String?) async throws -> MailLabel {
        let trimmedID = id.trimmingCharacters(in: .whitespacesAndNewlines)
        if MailLabelSafety.isForbiddenSafetyLabel(trimmedID) {
            throw MailLabelSafetyError(
                "Woozy Mail never modifies Trash, Spam, or Drafts labels.",
                forbiddenLabelID: trimmedID
            )
        }
        if MailLabelSafety.isSystemLabelID(trimmedID) {
            throw MailError("System label '\(trimmedID)' cannot be modified.")
        }
        let safeID = try Self.validateID(trimmedID)
        let cleanName = try MailLabelSafety.validateLabelName(name)
        var body: [String: Any] = ["name": cleanName]
        let swatch = MailLabelPalette.nearestSwatch(for: colorHex)
        if let swatch {
            body["color"] = [
                "backgroundColor": swatch.hex,
                "textColor": swatch.gmailTextHex,
            ]
        }
        let payload = try JSONSerialization.data(withJSONObject: body)
        let url = URL(string: "\(Self.apiBase)/labels/\(GoogleURLBuilder.encode(safeID))")!
        let response = try await authorizedRawRequest(
            method: "PATCH",
            url: url,
            headers: ["Content-Type": "application/json", "Accept": "application/json"],
            body: payload,
            respectCooldown: false
        )
        if response.status == 409 {
            throw MailError("A label named \"\(cleanName)\" already exists.")
        }
        let checked = try verifyResponse(response)
        guard let raw = GmailParsing.decodeLabel(checked.body),
              var label = GmailParsing.parseLabel(raw, accountID: account.id) else {
            throw MailError("Gmail didn't return the updated label.")
        }
        if label.colorHex == nil, let swatch { label.colorHex = swatch.hex }
        return label
    }

    public func modifyLabels(threadID: String, add: [String], remove: [String]) async throws {
        try MailLabelSafety.validateMutation(add: add, remove: remove)
        let cleanAdd = try add.map { try Self.validateID($0) }
        let cleanRemove = try remove.map { try Self.validateID($0) }
        guard !cleanAdd.isEmpty || !cleanRemove.isEmpty else { return }
        try await modifyThread(threadID, add: cleanAdd, remove: cleanRemove)
    }

    public func attachment(messageID: String, attachmentID: String, name: String) async throws -> URL {
        let folder = files.appendingPathComponent(AttachmentNames.safe(messageID) + "-" + GmailGogProvider.shortHash(attachmentID), isDirectory: true)
        let file = folder.appendingPathComponent(AttachmentNames.safe(name))
        guard file.standardizedFileURL.deletingLastPathComponent() == folder.standardizedFileURL else {
            throw MailError("Couldn't save the file safely.")
        }
        let filePath = GmailGogProvider.nativePath(for: file)
        if FileManager.default.fileExists(atPath: filePath) { return file }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            throw MailError("Couldn't make a place for the file: \(error.localizedDescription)")
        }

        let safeMsg = GoogleURLBuilder.encode(messageID)
        let safeAtt = GoogleURLBuilder.encode(attachmentID)
        let url = URL(string: "\(Self.apiBase)/messages/\(safeMsg)/attachments/\(safeAtt)")!
        let response = try await authorizedRequest(method: "GET", url: url, respectCooldown: false)
        struct AttachmentBody: Decodable { var data: String? }
        guard let decoded = try? JSONDecoder().decode(AttachmentBody.self, from: response.body),
              let encoded = decoded.data,
              let bytes = Self.decodeBase64URL(encoded) else {
            throw MailError("Gmail didn't hand the file over.")
        }

        let temp = folder.appendingPathComponent(".\(UUID().uuidString).part")
        defer { try? FileManager.default.removeItem(at: temp) }
        do {
            try GmailAtomicFile.writeNewFile(bytes, to: temp)
            try Quarantine.mark(temp)
        } catch {
            throw MailError("Couldn't save the file safely: \(error.localizedDescription)")
        }
        try await GmailGogProvider.publishAttachment(from: temp, to: file)
        return file
    }

    // MARK: - Internal API helpers

    private struct ThreadFetchOutcome: Sendable {
        let index: Int
        let result: Result<MailThread, Error>
    }

    private struct ProgressiveOutcome: Sendable {
        let index: Int
        let thread: MailThread?
        let error: (any Error)?
    }

    private func listThreads(query: String, limit: Int) async throws -> [GmailParsing.SearchHit] {
        let url = GoogleURLBuilder.url("\(Self.apiBase)/threads", [
            ("q", query),
            ("maxResults", String(limit)),
        ])
        let response = try await authorizedRequest(method: "GET", url: url, respectCooldown: true)
        struct ListPayload: Decodable {
            struct Item: Decodable {
                var id: String?
                var historyId: String?
            }
            var threads: [Item]?
        }
        guard let payload = try? JSONDecoder().decode(ListPayload.self, from: response.body) else {
            throw MailError("Gmail returned something unreadable for the inbox search.")
        }
        return (payload.threads ?? []).compactMap { item in
            guard let id = item.id, !id.isEmpty else { return nil }
            return GmailParsing.SearchHit(id: id, fingerprint: item.historyId ?? "")
        }
    }

    private func fetchThreads(_ hits: [GmailParsing.SearchHit]) async -> (threads: [MailThread], failed: [String], firstError: Error?) {
        var results: [Int: Result<MailThread, Error>] = [:]
        var pending: [Int] = []
        for index in hits.indices {
            let hit = hits[index]
            if let cached = state.cached(id: hit.id, fingerprint: hit.fingerprint) {
                results[index] = .success(cached)
            } else {
                pending.append(index)
            }
        }
        await withTaskGroup(of: ThreadFetchOutcome.self) { group in
            var next = 0
            func launch() {
                guard next < pending.count, !coolingDown, !Task.isCancelled else { return }
                let index = pending[next], hit = hits[index]
                next += 1
                group.addTask { [index, hit] in
                    let res: Result<MailThread, Error>
                    do { res = .success(try await self.download(hit)) } catch { res = .failure(error) }
                    return ThreadFetchOutcome(index: index, result: res)
                }
            }
            for _ in 0..<min(Self.concurrency, pending.count) { launch() }
            while let outcome = await group.next() {
                results[outcome.index] = outcome.result
                if Task.isCancelled { group.cancelAll(); break }
                launch()
            }
        }
        var threads: [MailThread] = []
        var failed: [String] = []
        var firstError: Error?
        for index in hits.indices {
            switch results[index] {
            case .success(let thread): threads.append(thread)
            case .failure(let error):
                firstError = firstError ?? error
                failed.append(hits[index].id)
            case nil:
                failed.append(hits[index].id)
            }
        }
        if !failed.isEmpty, firstError == nil, let left = state.cooldownLeft(now: now()) {
            firstError = cooldownError(left)
        }
        threads.sort { $0.lastDate > $1.lastDate }
        return (threads, failed, firstError)
    }

    private func download(_ hit: GmailParsing.SearchHit) async throws -> MailThread {
        let raw = try await fetchRawThread(id: hit.id, respectCooldown: true)
        let thread = try GmailParsing.build(thread: raw, fallbackID: hit.id, account: account)
        state.remember(thread, fingerprint: hit.fingerprint)
        return thread
    }

    private func fetchRawThread(id: String, respectCooldown: Bool) async throws -> GmailAPIThread {
        let safeID = GoogleURLBuilder.encode(try Self.validateID(id))
        let url = GoogleURLBuilder.url("\(Self.apiBase)/threads/\(safeID)", [("format", "full")])
        let response = try await authorizedRequest(method: "GET", url: url, respectCooldown: respectCooldown)
        guard let thread = try? JSONDecoder().decode(GmailAPIThread.self, from: response.body),
              thread.messages != nil else {
            throw MailError("Gmail returned something unreadable for this thread.")
        }
        return thread
    }

    private func modifyThread(_ threadID: String, add: [String], remove: [String]) async throws {
        for lid in add + remove where MailLabelSafety.isForbiddenSafetyLabel(lid) {
            throw MailLabelSafetyError(
                "Woozy Mail never moves mail to Trash, Spam, or Drafts.",
                forbiddenLabelID: lid
            )
        }
        let safeID = GoogleURLBuilder.encode(try Self.validateID(threadID))
        let url = URL(string: "\(Self.apiBase)/threads/\(safeID)/modify")!
        var body: [String: Any] = [:]
        if !add.isEmpty { body["addLabelIds"] = add }
        if !remove.isEmpty { body["removeLabelIds"] = remove }
        let data = try JSONSerialization.data(withJSONObject: body)
        _ = try await authorizedRequest(
            method: "POST",
            url: url,
            headers: ["Content-Type": "application/json", "Accept": "application/json"],
            body: data,
            respectCooldown: false
        )
        state.forget(id: threadID)
    }

    private func authorizedRawRequest(
        method: String,
        url: URL,
        headers: [String: String] = ["Accept": "application/json"],
        body: Data? = nil,
        respectCooldown: Bool
    ) async throws -> GoogleHTTPResponse {
        if respectCooldown { try checkCooldown() }
        var token = try await auth.accessToken(for: account.email)
        var reqHeaders = headers
        reqHeaders["Authorization"] = "Bearer \(token)"
        var response = try await http.send(GoogleHTTPRequest(method: method, url: url, headers: reqHeaders, body: body))

        // Retry once on 401 with a coalesced token refresh.
        if response.status == 401 {
            token = try await auth.accessToken(for: account.email, failedToken: token)
            reqHeaders["Authorization"] = "Bearer \(token)"
            response = try await http.send(GoogleHTTPRequest(method: method, url: url, headers: reqHeaders, body: body))
        }
        return response
    }

    private func verifyResponse(_ response: GoogleHTTPResponse) throws -> GoogleHTTPResponse {
        if response.isSuccess { return response }
        if Self.isRateLimit(response) {
            state.noteRateLimit(now: now(), retryAfter: Self.retryAfter(response, now: now()))
            let err = state.cooldownLeft(now: now()).map(cooldownError) ?? MailError("Gmail is rate limiting \(account.email). Try again in a minute.")
            throw err
        }
        throw Self.error(from: response, email: account.email)
    }

    private func authorizedRequest(
        method: String,
        url: URL,
        headers: [String: String] = ["Accept": "application/json"],
        body: Data? = nil,
        respectCooldown: Bool
    ) async throws -> GoogleHTTPResponse {
        let response = try await authorizedRawRequest(
            method: method,
            url: url,
            headers: headers,
            body: body,
            respectCooldown: respectCooldown
        )
        return try verifyResponse(response)
    }

    // MARK: - Error & Rate Limit Handling

    private var coolingDown: Bool { state.cooldownLeft(now: now()) != nil }

    private func checkCooldown() throws {
        if let left = state.cooldownLeft(now: now()) { throw cooldownError(left) }
    }

    private func cooldownError(_ seconds: TimeInterval) -> MailError {
        let minutes = Int((seconds / 60).rounded(.up))
        return MailError("Gmail is rate limiting \(account.email). Trying again in \(minutes <= 1 ? "a minute" : "\(minutes) minutes").")
    }

    private static func validateID(_ id: String) throws -> String {
        guard !id.isEmpty,
              !id.hasPrefix("-"),
              !id.contains(where: \.isWhitespace),
              !id.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else {
            throw MailError("Invalid Gmail message or thread identifier.")
        }
        return id
    }

    static func isRateLimit(_ response: GoogleHTTPResponse) -> Bool {
        if response.status == 429 { return true }
        guard response.status == 403 else { return false }
        let lower = String(decoding: response.body, as: UTF8.self).lowercased()
        return lower.contains("ratelimitexceeded") || lower.contains("userratelimitexceeded") || lower.contains("quota")
    }

    static func retryAfter(_ response: GoogleHTTPResponse, now: Date) -> Date? {
        if let header = response.header("retry-after")?.trimmingCharacters(in: .whitespaces),
           let seconds = TimeInterval(header), seconds > 0 {
            return now.addingTimeInterval(seconds)
        }
        return nil
    }

    static func error(from response: GoogleHTTPResponse, email: String) -> MailError {
        if response.status == 401 {
            return MailError("Google sign-in expired for \(email). Open Mail Accounts and click Continue with Google to reconnect.")
        }
        if [502, 503, 504].contains(response.status) {
            return MailError("Could not reach Gmail right now (HTTP \(response.status)).", noAnswer: true)
        }
        let message = extractGoogleErrorMessage(from: response.body)
        if let message, !message.isEmpty {
            return MailError("Gmail failed for \(email): \(String(message.prefix(160)))")
        }
        return MailError("Gmail failed for \(email) (HTTP \(response.status)).")
    }

    static func extractGoogleErrorMessage(from data: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let err = obj["error"] as? [String: Any], let msg = err["message"] as? String { return msg }
        if let msg = obj["error_description"] as? String { return msg }
        return nil
    }

    static func extractMessageID(from data: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let id = obj["id"] as? String, !id.isEmpty { return id }
        return nil
    }

    static func decodeBase64URL(_ text: String) -> Data? {
        var standard = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let remainder = standard.count % 4
        if remainder > 0 { standard += String(repeating: "=", count: 4 - remainder) }
        return Data(base64Encoded: standard, options: .ignoreUnknownCharacters)
    }
}
