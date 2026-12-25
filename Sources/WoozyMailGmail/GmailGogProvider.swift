// Gmail mail provider that reads, searches, replies, sends, archives, stars, marks read or unread and fetches attachments by running the gog CLI through CommandRunning.
import Foundation
import WoozyMailCore

public struct GmailGogProvider: MailProvider {
    public let account: MailAccount
    private let runner: CommandRunning
    private let gogPath: String
    /// Threads read at once. Gmail limits how many requests one account may have open, and answers past it with 429.
    static let concurrency = 4
    /// Where fetched attachments go.
    let files: URL
    /// The cached threads and the rate-limit cooldown, kept across sync passes.
    let state = GmailSyncState()
    private let gate: GogConcurrencyGate
    private let now: @Sendable () -> Date

    public init(account: MailAccount, runner: CommandRunning = ProcessRunner()) {
        self.init(account: account, runner: runner, gogPath: GmailAccounts.resolveGogPath() ?? GmailAccounts.defaultGogPath)
    }

    public init(account: MailAccount, runner: CommandRunning, gogPath: String, files: URL = GmailGogProvider.launchFiles,
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.init(account: account, runner: runner, gogPath: gogPath, files: files, gate: .shared, now: now)
    }

    init(account: MailAccount, runner: CommandRunning, gogPath: String, files: URL = GmailGogProvider.launchFiles,
         gate: GogConcurrencyGate, now: @escaping @Sendable () -> Date = { Date() }) {
        self.account = account
        self.runner = runner
        self.gogPath = gogPath
        self.files = files
        self.gate = gate
        self.now = now
    }

    // MARK: MailProvider

    public var labelSyncMode: MailLabelSyncMode { .remote }

    /// One search, then a download only for threads that are new or changed since the last pass; the rest come from the cache.
    /// The whole inbox is always returned, so an unchanged thread never looks archived.
    public func fetchInbox(limit: Int) async throws -> [MailThread] {
        guard limit > 0 else { return [] }
        try checkCooldown()
        let search = try await gog(["gmail", "search", "in:inbox", "--max", String(limit)], respectCooldown: true)
        let hits = try GmailParsing.decodeSearch(search)
        guard !hits.isEmpty else {
            state.noteSuccess(now: now())
            return []
        }
        state.forgetAll(except: Set(hits.map(\.id)))
        let (threads, failed, firstError) = await fetchThreads(hits)
        try Task.checkCancellation()
        // If every thread failed the inbox itself is the problem, so say so. If only some did, the rest still land, and the
        // failed ones are named so their cached copies stay in the inbox instead of looking archived.
        if threads.isEmpty, let firstError { throw firstError }
        // Only a whole clean pass resets the cooldown's growth: a search that works while the reads behind it are still
        // limited must not.
        if failed.isEmpty { state.noteSuccess(now: now()) }
        if !failed.isEmpty {
            let reason = firstError?.localizedDescription ?? "it did not come back"
            throw PartialInboxFetch(threads: threads, failedThreadIDs: failed,
                                    message: failed.count == 1 ? "Couldn't read 1 email: \(reason)" : "Couldn't read \(failed.count) emails: \(reason)")
        }
        return threads
    }

    private struct ThreadFetchOutcome: Sendable {
        let index: Int
        let result: Result<MailThread, Error>
    }

    private struct ProgressiveThreadOutcome: Sendable {
        let index: Int
        let thread: MailThread?
        let error: (any Error)?
    }

    /// Reads the threads a few at a time, taking unchanged ones from the cache. Once Gmail rate limits, nothing more is started:
    /// each extra call would only push the limit further out. Newest first; the ones that couldn't be read are named, with the
    /// first reason.
    private func fetchThreads(_ hits: [GmailParsing.SearchHit]) async -> (threads: [MailThread], failed: [String], firstError: Error?) {
        var results: [Int: Result<MailThread, Error>] = [:]
        var pending: [Int] = []
        for index in hits.indices {
            let hit = hits[index]
            if let thread = state.cached(id: hit.id, fingerprint: hit.fingerprint) { results[index] = .success(thread) } else { pending.append(index) }
        }
        await withTaskGroup(of: ThreadFetchOutcome.self) { group in
            var next = 0
            func launch() {
                guard next < pending.count, !coolingDown, !Task.isCancelled else { return }
                let index = pending[next], hit = hits[index]
                next += 1
                group.addTask { [index, hit] in
                    ThreadFetchOutcome(index: index, result: await Result { try await self.download(hit) })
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
            case nil: failed.append(hits[index].id)
            }
        }
        // Threads never started because of a cooldown still need a reason, so they don't pass as a complete inbox.
        if !failed.isEmpty, firstError == nil, let left = state.cooldownLeft(now: now()) { firstError = cooldownError(left) }
        threads.sort { $0.lastDate > $1.lastDate }
        return (threads, failed, firstError)
    }

    /// Searches all of Gmail. The query goes last, after "--", so text that starts with a dash is always words to search for and
    /// never a flag. Threads that can't be read are left out; if none can be, the first reason is thrown.
    public func search(_ query: String, limit: Int) async throws -> [MailThread] {
        try await searchReading(query, limit: limit).threads
    }

    public func searchReading(_ query: String, limit: Int) async throws -> SearchReading {
        let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty, limit > 0 else { return SearchReading(threads: []) }
        try checkCooldown()
        let out = try await run(["gmail", "search", "--max=\(limit)"] + flags + ["--", words], respectCooldown: true)
        let hits = try GmailParsing.decodeSearch(out)
        guard !hits.isEmpty else { return SearchReading(threads: []) }
        let (threads, failed, firstError) = await fetchThreads(hits)
        try Task.checkCancellation()
        if threads.isEmpty, let firstError { throw firstError }
        return SearchReading(threads: threads, missed: failed.count)
    }

    /// How many threads the first batch of a progressive search waits for, and each later one after it.
    static let batchSize = 12

    /// Like `search`, but the threads are handed over as they are read: the first `batchSize` hits together, then each next run
    /// of hits, always in the order Gmail listed them (newest first). Threads that can't be read are left out; if none can be, the
    /// first reason is thrown, after any batch that did arrive.
    public func searchProgressively(_ query: String, limit: Int) -> AsyncThrowingStream<[MailThread], Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !words.isEmpty, limit > 0 else { continuation.finish(); return }
                    try checkCooldown()
                    let out = try await run(["gmail", "search", "--max=\(limit)"] + flags + ["--", words], respectCooldown: true)
                    let hits = try GmailParsing.decodeSearch(out)
                    let ids = hits.map(\.id)
                    var results: [Int: MailThread?] = [:]
                    var pending: [Int] = []
                    for (index, hit) in hits.enumerated() {
                        if let thread = state.cached(id: hit.id, fingerprint: hit.fingerprint) { results[index] = .some(thread) } else { pending.append(index) }
                    }
                    var firstError: Error?
                    var delivered = 0, sent = 0
                    // Hand over the finished run at the front of the list once it holds a batch, or when everything is in.
                    func flush() {
                        var end = delivered
                        while end < ids.count, results[end] != nil { end += 1 }
                        guard end > delivered, end - delivered >= Self.batchSize || end == ids.count else { return }
                        let batch = (delivered..<end).compactMap { results[$0] ?? nil }.sorted { $0.lastDate > $1.lastDate }
                        delivered = end
                        if !batch.isEmpty { sent += batch.count; continuation.yield(batch) }
                    }
                    await withTaskGroup(of: ProgressiveThreadOutcome.self) { group in
                        var next = 0
                        func launch() {
                            guard next < pending.count, !coolingDown, !Task.isCancelled else { return }
                            let index = pending[next], hit = hits[index]
                            next += 1
                            group.addTask { [index, hit] in
                                do { return ProgressiveThreadOutcome(index: index, thread: try await self.download(hit), error: nil) }
                                catch { return ProgressiveThreadOutcome(index: index, thread: nil, error: error) }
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
                    // Threads a cooldown kept from starting are left out; the ones already in still go out.
                    if !Task.isCancelled, delivered < ids.count {
                        for index in ids.indices where results[index] == nil { results[index] = .some(nil) }
                        flush()
                        if firstError == nil, let left = state.cooldownLeft(now: now()) { firstError = cooldownError(left) }
                    }
                    if sent == 0, let firstError { throw firstError }
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Downloads one search hit and caches it under the hit's fingerprint.
    private func download(_ hit: GmailParsing.SearchHit) async throws -> MailThread {
        let thread = try await fetchThread(id: hit.id, respectCooldown: true)
        state.remember(thread, fingerprint: hit.fingerprint)
        return thread
    }

    public func fetchThread(id: String) async throws -> MailThread {
        try await fetchThread(id: id, respectCooldown: false)
    }

    private func fetchThread(id: String, respectCooldown: Bool) async throws -> MailThread {
        let out = try await gog(["gmail", "thread", "get", id], respectCooldown: respectCooldown)
        let thread = try GmailParsing.decodeThread(out)
        return try GmailParsing.build(thread: thread, fallbackID: id, account: account)
    }

    /// Reply all leaves the recipients to gog, which takes them from the message being answered. Just the sender names that one
    /// address, taken from the thread as fetched here, so nothing typed in the app can add a recipient.
    public func sendReply(threadID: String, body: String, replyAll: Bool, attachments: [URL], answering: String?) async throws -> String {
        guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw MailError("The reply is empty.") }
        let thread = try await fetchThread(id: threadID)
        // Someone wrote after the reply was written: it would go to a message, and maybe to people, the pane never showed.
        if let answering, let newest = thread.lastIncoming, newest.id != answering {
            throw SendFailure.newerMessage(id: newest.id, from: newest.from.name ?? newest.from.email)
        }
        let base = thread.lastIncoming.flatMap { $0.subject.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0.subject } ?? thread.subject
        let subject = Self.replySubject(base)
        // Aim at the last incoming message, so the reply threads under the person being answered.
        // --thread-id would use the thread's newest message, which may be the user's own.
        let target = thread.lastIncoming.map { ["--reply-to-message-id=\($0.id)"] } ?? ["--thread-id=\(threadID)"]
        // The people are worked out here by the same rule the reply pane shows them with, and named outright, so who it says
        // and who it goes to cannot differ. gog's own --reply-all is not used.
        let people = ReplyRecipients.compute(thread: thread, me: [account.email], replyAll: replyAll)
        guard !people.to.isEmpty else { throw MailError("There is nobody to reply to on this email.") }
        var who = ["--to=\(people.to.map(\.email).joined(separator: ","))"]
        if !people.cc.isEmpty { who.append("--cc=\(people.cc.map(\.email).joined(separator: ","))") }
        let out = try await gog(
            ["gmail", "send"] + target + who + ["--subject=\(subject)", "--body-file=-"] + Self.attachFlags(attachments),
            stdin: body
        )
        guard let id = Self.messageID(fromSendOutput: out) else { throw Self.unconfirmed }
        return id
    }

    /// gog finished without an error and without naming the message it sent: most likely the email went.
    static let unconfirmed = SendFailure.unknown("Gmail did not confirm the send.")

    /// Values go as `--flag=value`, so a subject that starts with a dash can never be read as a flag. The body goes on stdin.
    public func sendNew(to: [String], cc: [String], bcc: [String], subject: String, body: String, attachments: [URL]) async throws -> String {
        guard !to.isEmpty else { throw MailError("The email has nobody to go to.") }
        guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw MailError("The email is empty.") }
        var command = ["gmail", "send", "--to=\(to.joined(separator: ","))"]
        if !cc.isEmpty { command.append("--cc=\(cc.joined(separator: ","))") }
        if !bcc.isEmpty { command.append("--bcc=\(bcc.joined(separator: ","))") }
        command += ["--subject=\(HeaderText.oneLine(subject))", "--body-file=-"] + Self.attachFlags(attachments)
        let out = try await gog(command, stdin: body)
        guard let id = Self.messageID(fromSendOutput: out) else { throw Self.unconfirmed }
        return id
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

    public func archive(threadID: String) async throws {
        _ = try await gog(["gmail", "thread", "modify", try Self.validateID(threadID), "--remove", "INBOX"])
    }

    public func unarchive(threadID: String) async throws {
        _ = try await gog(["gmail", "thread", "modify", try Self.validateID(threadID), "--add", "INBOX"])
    }

    public func markRead(threadID: String) async throws {
        _ = try await gog(["gmail", "thread", "modify", try Self.validateID(threadID), "--remove", "UNREAD"])
    }

    public func markUnread(threadID: String) async throws {
        _ = try await gog(["gmail", "thread", "modify", try Self.validateID(threadID), "--add", "UNREAD"])
    }

    public func setStarred(threadID: String, _ on: Bool) async throws {
        _ = try await gog(["gmail", "thread", "modify", try Self.validateID(threadID), on ? "--add" : "--remove", "STARRED"])
    }

    public func fetchLabels() async throws -> [MailLabel] {
        let out = try await gog(["gmail", "labels", "list"], respectCooldown: true)
        let rawLabels = try GmailParsing.decodeLabels(Data(out.utf8))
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
        guard !cleanName.hasPrefix("-") else {
            throw MailError("Label names cannot start with '-'.")
        }
        let out = try await gog(["gmail", "labels", "create", cleanName])
        let normalizedColor = MailLabel.normalizedHex(colorHex)
        if let raw = GmailParsing.decodeLabel(Data(out.utf8)),
           var parsed = GmailParsing.parseLabel(raw, accountID: account.id) {
            if let normalizedColor { parsed.colorHex = normalizedColor }
            return parsed
        }
        if let id = Self.labelID(fromCreateOutput: out), !MailLabelSafety.isSystemLabelID(id) {
            return MailLabel(
                id: id,
                accountID: account.id,
                name: cleanName,
                colorHex: normalizedColor,
                kind: .user,
                isLocalOnly: false
            )
        }
        let all = try await fetchLabels()
        if var matched = all.first(where: { $0.name.caseInsensitiveCompare(cleanName) == .orderedSame }) {
            if let normalizedColor { matched.colorHex = normalizedColor }
            return matched
        }
        throw MailError("Gmail didn't return the created label.")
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
        guard !cleanName.hasPrefix("-") else {
            throw MailError("Label names cannot start with '-'.")
        }
        let existing = try await fetchLabels().first { $0.id == safeID }
        guard let existing, existing.name == cleanName else {
            throw MailError("Renaming Gmail labels requires native Google sign-in. Reconnect this account in Mail Accounts.")
        }
        return MailLabel(
            id: existing.id,
            accountID: account.id,
            name: existing.name,
            colorHex: MailLabel.normalizedHex(colorHex),
            kind: .user,
            isLocalOnly: false
        )
    }

    public func modifyLabels(threadID: String, add: [String], remove: [String]) async throws {
        try MailLabelSafety.validateMutation(add: add, remove: remove)
        let safeThreadID = try Self.validateID(threadID)
        let cleanAdd = try add.map { try Self.validateID($0) }
        let cleanRemove = try remove.map { try Self.validateID($0) }
        guard !cleanAdd.isEmpty || !cleanRemove.isEmpty else { return }
        var args = ["gmail", "thread", "modify", safeThreadID]
        for id in cleanAdd { args += ["--add", id] }
        for id in cleanRemove { args += ["--remove", id] }
        _ = try await gog(args)
        state.forget(id: safeThreadID)
    }

    private static func labelID(fromCreateOutput out: String) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any] else { return nil }
        if let id = obj["id"] as? String, !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return id.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let inner = obj["label"] as? [String: Any],
           let id = inner["id"] as? String, !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return id.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return nil
    }

    /// Fetches one file into this launch's own folder under the system temp folder, named safely, and reuses it if it is already
    /// there. Nothing is fetched until the file is clicked.
    public func attachment(messageID: String, attachmentID: String, name: String) async throws -> URL {
        let folder = files.appendingPathComponent(AttachmentNames.safe(messageID) + "-" + Self.shortHash(attachmentID), isDirectory: true)
        let file = folder.appendingPathComponent(AttachmentNames.safe(name))
        guard file.standardizedFileURL.deletingLastPathComponent() == folder.standardizedFileURL else {
            throw MailError("Couldn't save the file safely.")
        }
        let filePath = Self.nativePath(for: file)
        if FileManager.default.fileExists(atPath: filePath) { return file }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            throw MailError("Couldn't make a place for the file: \(error.localizedDescription)")
        }
        let temp = folder.appendingPathComponent(".\(UUID().uuidString).part")
        let tempPath = Self.nativePath(for: temp)
        defer { try? FileManager.default.removeItem(at: temp) }
        // The ids go after "--": an attachment id is base64 and can start with a dash, which would read as a flag.
        _ = try await run(["gmail", "attachment", "--out=\(tempPath)"] + flags + ["--", messageID, attachmentID])
        guard FileManager.default.fileExists(atPath: tempPath) else { throw MailError("Gmail didn't hand the file over.") }
        // Marked as downloaded before moving into the cache, so no un-quarantined or partial file ever lands at `file`.
        do { try Quarantine.mark(temp) } catch {
            throw MailError("Couldn't save the file safely: \(error.localizedDescription)")
        }
        try await Self.publishAttachment(from: temp, to: file)
        return file
    }

    /// Publishes a quarantined temp file to its final cache path atomically, falling back cleanly when hard links aren't
    /// supported or when Windows antivirus briefly locks a newly created file.
    static func publishAttachment(from temp: URL, to file: URL) async throws {
        let filePath = nativePath(for: file)
        #if os(Windows)
        // Skip linkItem on Windows: swift-corelibs-foundation's linkItem behavior diverges from POSIX link(2),
        // whereas moveItem preserves the NTFS :Zone.Identifier ADS atomically on the same volume.
        if FileManager.default.fileExists(atPath: filePath) { return }
        let retryDelaysMs: [UInt64] = [10, 25, 50]
        var lastError: Error?
        for attempt in 0...retryDelaysMs.count {
            do {
                try FileManager.default.moveItem(at: temp, to: file)
                if FileManager.default.fileExists(atPath: filePath) { return }
            } catch {
                if FileManager.default.fileExists(atPath: filePath) { return }
                lastError = error
                if attempt < retryDelaysMs.count {
                    try? await Task.sleep(nanoseconds: retryDelaysMs[attempt] * 1_000_000)
                }
            }
        }
        throw MailError("Couldn't save the file safely: \(lastError?.localizedDescription ?? "unknown error")")
        #else
        do {
            try FileManager.default.linkItem(at: temp, to: file)
            return
        } catch CocoaError.fileWriteFileExists {
            if FileManager.default.fileExists(atPath: filePath) { return }
            throw MailError("Couldn't save the file safely.")
        } catch {
            if FileManager.default.fileExists(atPath: filePath) { return }
        }
        do {
            try FileManager.default.moveItem(at: temp, to: file)
        } catch CocoaError.fileWriteFileExists where FileManager.default.fileExists(atPath: filePath) {
            return
        } catch {
            if FileManager.default.fileExists(atPath: filePath) { return }
            throw MailError("Couldn't save the file safely: \(error.localizedDescription)")
        }
        #endif
    }

    /// Native filesystem path safe for external tools (`gog.exe`) and `FileManager`, avoiding Swift 6 Windows `URL.path`
    /// leading-slash formatting (`"/C:/..."`).
    static func nativePath(for url: URL) -> String {
        #if os(Windows)
        return url.withUnsafeFileSystemRepresentation { ptr in
            if let ptr { return normalizeWindowsPath(String(cString: ptr)) }
            return normalizeWindowsPath(url.path)
        }
        #else
        return url.path
        #endif
    }

    static func normalizeWindowsPath(_ raw: String) -> String {
        var path = raw
        if path.count >= 3, path.first == "/" {
            let second = path[path.index(after: path.startIndex)]
            let third = path[path.index(path.startIndex, offsetBy: 2)]
            if second.isASCII && second.isLetter && third == ":" {
                path.removeFirst()
            }
        }
        return path.replacingOccurrences(of: "/", with: "\\")
    }

    /// Where this launch keeps the files it fetched. Each launch starts a new folder, so nothing old is ever handed out.
    public static let launchFiles = FileManager.default.temporaryDirectory
        .appendingPathComponent("woozy-mail-attachments", isDirectory: true)
        .appendingPathComponent(UUID().uuidString, isDirectory: true)

    /// One `--attach=<path>` per file, as `--flag=value` so no path can be read as another flag.
    static func attachFlags(_ files: [URL]) -> [String] { files.map { "--attach=\(Self.nativePath(for: $0))" } }

    /// A short, stable name for a long attachment id, so two files with one name in one email never meet.
    static func shortHash(_ text: String) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in text.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
        return String(hash, radix: 16)
    }

    // MARK: Helpers

    /// The exact argument array for a gog call: the command, then the flags every call carries.
    func arguments(_ command: [String]) -> [String] {
        command + flags
    }

    /// The flags every call carries.
    private var flags: [String] { ["--json", "--no-input", "--account", account.email] }

    private func gog(_ command: [String], stdin: String? = nil, respectCooldown: Bool = false) async throws -> String {
        try await run(arguments(command), stdin: stdin, respectCooldown: respectCooldown)
    }

    /// Runs gog with exactly these arguments.
    private func run(_ arguments: [String], stdin: String? = nil, respectCooldown: Bool = false) async throws -> String {
        let runner = self.runner
        let gogPath = self.gogPath
        let account = self.account
        let state = self.state
        let now = self.now
        let result: ShellResult
        do {
            result = try await gate.withPermit {
                if respectCooldown, let left = state.cooldownLeft(now: now()) {
                    throw Self.cooldownError(left, email: account.email)
                }
                let output = try await runner.run(gogPath, arguments, stdin: stdin, environment: nil, timeout: 90)
                if !output.succeeded, Self.isRateLimit(output) {
                    state.noteRateLimit(now: now(), retryAfter: Self.retryAfter(output))
                }
                return output
            }
        } catch let error as MailError {
            throw error
        } catch let error as CommandTimedOut {
            // Kept as it is: for a send, a timeout means the email may have gone.
            Log.failure("gmail \(account.label)", "\(Log.verb(arguments)) timed out", error)
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            Log.failure("gmail \(account.label)", "\(Log.verb(arguments)) could not run", error)
            throw MailError("Could not run gog: \(error.localizedDescription)")
        }
        guard result.succeeded else {
            let error = Self.error(from: result, account: account)
            // The command's own words and gog's first line, never what it was run on.
            Log.failure("gmail \(account.label)", "\(Log.verb(arguments)) exited \(result.status)", error)
            guard Self.isRateLimit(result) else { throw error }
            throw state.cooldownLeft(now: now()).map(cooldownError) ?? error
        }
        return result.stdout
    }

    // MARK: Rate limits

    private var coolingDown: Bool { state.cooldownLeft(now: now()) != nil }

    /// Reads are not sent to Gmail while it is rate limiting this account. Sends, archives and the like still go, since only a
    /// click starts them and they should fail honestly rather than be held back.
    private func checkCooldown() throws {
        if let left = state.cooldownLeft(now: now()) { throw cooldownError(left) }
    }

    private func cooldownError(_ seconds: TimeInterval) -> MailError {
        Self.cooldownError(seconds, email: account.email)
    }

    private static func cooldownError(_ seconds: TimeInterval, email: String) -> MailError {
        let minutes = Int((seconds / 60).rounded(.up))
        return MailError("Gmail is rate limiting \(email). Trying again in \(minutes <= 1 ? "a minute" : "\(minutes) minutes").")
    }

    static func isRateLimit(_ result: ShellResult) -> Bool {
        guard !isSignedOut(result) else { return false }
        let lower = detail(result).lowercased()
        return ["rate limit", "ratelimit", "429", "quota", "too many requests", "too many concurrent"].contains { lower.contains($0) }
    }

    private static let retryAfterRegex = try! NSRegularExpression(pattern: #"retry after\s+(\d{4}-\d{2}-\d{2}T[0-9:.]+Z)"#, options: [.caseInsensitive])
    private static let replyPrefixRegex = try! NSRegularExpression(pattern: #"^re\s*:"#, options: [.caseInsensitive])

    /// Gmail's own unblock time, from text like "User-rate limit exceeded.  Retry after 2026-11-28T07:22:13.859Z".
    static func retryAfter(_ result: ShellResult) -> Date? {
        let text = detail(result)
        let ns = text as NSString
        guard let match = retryAfterRegex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let stamp = ns.substring(with: match.range(at: 1))
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return withFraction.date(from: stamp) ?? ISO8601DateFormatter().date(from: stamp)
    }

    private static func detail(_ result: ShellResult) -> String {
        (result.stderr.isEmpty ? result.stdout : result.stderr).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isSignedOut(_ result: ShellResult) -> Bool {
        let lower = detail(result).lowercased()
        let signedOutHints = ["no auth", "not authenticated", "unauthorized", "invalid_grant", "token has been expired", "token expired",
                              "refresh token", "no credentials", "missing credentials", "no token", "re-authenticate", "reauth", "login required", "auth add", "(401)", "401 "]
        return signedOutHints.contains { lower.contains($0) }
    }

    static func error(from result: ShellResult, account: MailAccount) -> MailError {
        let detail = detail(result)
        let lower = detail.lowercased()
        if isSignedOut(result) {
            return MailError("Gmail is signed out for \(account.email). Run: gog auth add \(account.email)")
        }
        if isRateLimit(result) {
            return MailError("Gmail is rate limiting \(account.email). Try again in a minute.")
        }
        if lower.contains("no such host") || lower.contains("network is unreachable") || lower.contains("connection refused")
            || lower.contains("connectex") || lower.contains("dial tcp") {
            return MailError("Could not reach Gmail. Check the internet connection.")
        }
        // Mid-flight timeouts, dropped connections, or 502/503/504 mean a send may already have reached Gmail.
        let ambiguous = ["timeout", "deadline exceeded", "connection reset", "unexpected eof", "broken pipe", "eof",
                         "wsarecv", "wsasend", "502 ", "503 ", "504 ", "(502)", "(503)", "(504)", "connection"]
        if ambiguous.contains(where: { lower.contains($0) }) {
            return MailError("Could not reach Gmail. Check the internet connection.", noAnswer: true)
        }
        let firstLine = detail.split(whereSeparator: \.isNewline).first.map(String.init) ?? "exit code \(result.status)"
        return MailError("Gmail failed for \(account.email): \(String(firstLine.prefix(160)))")
    }

    static func replySubject(_ subject: String) -> String {
        let trimmed = HeaderText.oneLine(subject)
        if trimmed.isEmpty { return "Re: (no subject)" }
        let ns = trimmed as NSString
        if replyPrefixRegex.firstMatch(in: trimmed, range: NSRange(location: 0, length: ns.length)) != nil { return trimmed }
        return "Re: \(trimmed)"
    }

    /// gog prints the sent message as JSON; the id is at "id", "messageId", or inside a "message" object.
    static func messageID(fromSendOutput out: String) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any] else { return nil }
        for key in ["id", "messageId", "message_id"] {
            if let id = object[key] as? String, !id.isEmpty { return id }
        }
        if let inner = object["message"] as? [String: Any], let id = inner["id"] as? String, !id.isEmpty { return id }
        return nil
    }
}

/// Shared cancellation-aware concurrency gate limiting total concurrent `gog` spawns across all Gmail accounts.
actor GogConcurrencyGate {
    static let defaultLimit = 6
    static let shared = GogConcurrencyGate(limit: defaultLimit)

    private let limit: Int
    private var inFlight = 0
    private var waiters: [(id: UUID, continuation: CheckedContinuation<Void, Error>)] = []

    init(limit: Int = defaultLimit) {
        self.limit = max(1, limit)
    }

    func withPermit<T: Sendable>(_ operation: @Sendable () async throws -> T) async throws -> T {
        try await acquire()
        defer { release() }
        try Task.checkCancellation()
        return try await operation()
    }

    private func acquire() async throws {
        try Task.checkCancellation()
        if inFlight < limit {
            inFlight += 1
            return
        }
        let waiterID = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                } else if inFlight < limit {
                    inFlight += 1
                    continuation.resume()
                } else {
                    waiters.append((waiterID, continuation))
                }
            }
        } onCancel: {
            Task { await self.cancelWaiter(id: waiterID) }
        }
    }

    private func cancelWaiter(id: UUID) {
        guard let index = waiters.firstIndex(where: { $0.id == id }) else { return }
        let waiter = waiters.remove(at: index)
        waiter.continuation.resume(throwing: CancellationError())
    }

    private func release() {
        if !waiters.isEmpty {
            let next = waiters.removeFirst()
            // Hand off the permit directly (inFlight stays unchanged).
            next.continuation.resume()
            return
        }
        inFlight = max(0, inFlight - 1)
    }
}

private extension Result where Failure == Error {
    init(_ body: () async throws -> Success) async {
        do { self = .success(try await body()) } catch { self = .failure(error) }
    }
}
