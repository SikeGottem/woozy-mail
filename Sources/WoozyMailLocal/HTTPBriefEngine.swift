// Universal HTTP BriefEngine supporting Google Gemini, OpenAI, Anthropic API, OpenRouter, Ollama, and Custom OpenAI-compatible proxies with zero third-party SDKs.
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import WoozyMailClaude
import WoozyMailCore

/// Transport seam for `HTTPBriefEngine` so unit tests can verify exact payloads, headers, retries, and error handling offline.
public protocol AIHTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// Blocks cross-origin or scheme-changing redirects so API keys and OAuth Bearer tokens can never leak to third-party hosts.
private final class SameOriginAIRedirectGuard: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(SecureAIHTTPTransport.shouldAllowRedirect(from: task.originalRequest?.url, to: request.url) ? request : nil)
    }
}

/// Default `URLSession` transport enforcing TLS 1.2+ (on Apple platforms; SChannel/libcurl system trust on Windows),
/// refusing cross-origin redirects that could leak API keys, and capping response bodies at 4 MiB.
public final class SecureAIHTTPTransport: NSObject, AIHTTPTransport, @unchecked Sendable {
    public static let shared = SecureAIHTTPTransport()
    static let maxResponseBytes = 4 * 1024 * 1024

    private let session: URLSession

    public override init() {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieAcceptPolicy = .never
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 90
        #if !canImport(FoundationNetworking)
        config.tlsMinimumSupportedProtocolVersion = .TLSv12
        #endif
        self.session = URLSession(configuration: config, delegate: SameOriginAIRedirectGuard(), delegateQueue: nil)
        super.init()
    }

    static func shouldAllowRedirect(from original: URL?, to next: URL?) -> Bool {
        guard let orig = original, let next,
              let origScheme = orig.scheme?.lowercased(),
              let nextScheme = next.scheme?.lowercased(),
              let origHost = orig.host?.lowercased(), !origHost.isEmpty,
              let nextHost = next.host?.lowercased(), !nextHost.isEmpty,
              origScheme == nextScheme,
              origHost == nextHost,
              orig.port == next.port else {
            return false
        }
        return true
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        #if canImport(FoundationNetworking)
        let (data, response) = try await sendTask(request)
        #else
        let (data, response) = try await session.data(for: request)
        #endif
        guard let http = response as? HTTPURLResponse else {
            throw MailError("The AI server sent an unreadable reply.")
        }
        guard data.count <= Self.maxResponseBytes else {
            throw MailError("The AI server returned a response larger than 4 MB.")
        }
        return (data, http)
    }

    #if canImport(FoundationNetworking)
    /// Bridges `URLSession.dataTask(with:completionHandler:)` to async/await on Windows/Linux where `FoundationNetworking`
    /// lacks the native `async` `data(for:)` API, preserving task cancellation and single-resume guarantees.
    private func sendTask(_ urlRequest: URLRequest) async throws -> (Data, URLResponse) {
        final class State: @unchecked Sendable {
            private let lock = NSLock()
            private var continuation: CheckedContinuation<(Data, URLResponse), Error>?
            private var task: URLSessionDataTask?
            private var finished = false
            private var early: Result<(Data, URLResponse), Error>?

            func start(task: URLSessionDataTask, continuation: CheckedContinuation<(Data, URLResponse), Error>) {
                let immediate: Result<(Data, URLResponse), Error>? = lock.withLock {
                    if let early { return early }
                    if Task.isCancelled {
                        finished = true
                        return .failure(CancellationError())
                    }
                    self.task = task
                    self.continuation = continuation
                    return nil
                }
                if let immediate {
                    task.cancel()
                    continuation.resume(with: immediate)
                } else {
                    task.resume()
                }
            }

            func finish(_ result: Result<(Data, URLResponse), Error>) {
                let waiting: CheckedContinuation<(Data, URLResponse), Error>? = lock.withLock {
                    guard !finished else { return nil }
                    finished = true
                    let c = continuation
                    continuation = nil
                    task = nil
                    if c == nil { early = result }
                    return c
                }
                waiting?.resume(with: result)
            }

            func cancel() {
                let (waiting, active): (CheckedContinuation<(Data, URLResponse), Error>?, URLSessionDataTask?) = lock.withLock {
                    guard !finished else { return (nil, nil) }
                    finished = true
                    let c = continuation
                    let t = task
                    continuation = nil
                    task = nil
                    if c == nil { early = .failure(CancellationError()) }
                    return (c, t)
                }
                active?.cancel()
                waiting?.resume(throwing: CancellationError())
            }
        }

        let state = State()
        let task = session.dataTask(with: urlRequest) { data, response, error in
            if let error {
                state.finish(.failure(error))
                return
            }
            guard let response else {
                state.finish(.failure(URLError(.badServerResponse)))
                return
            }
            state.finish(.success((data ?? Data(), response)))
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                state.start(task: task, continuation: continuation)
            }
        } onCancel: {
            state.cancel()
        }
    }
    #endif
}

/// Async OAuth Bearer token provider for Google Gemini so users can sign in with "Continue with Google" instead of pasting an API key.
public struct GeminiOAuthSession: Sendable {
    public var signedInEmail: @Sendable () -> String?
    public var accessToken: @Sendable () async throws -> String?
    public var refreshToken: @Sendable (_ failedToken: String) async throws -> String?

    public init(
        signedInEmail: @escaping @Sendable () -> String?,
        accessToken: @escaping @Sendable () async throws -> String?,
        refreshToken: @escaping @Sendable (_ failedToken: String) async throws -> String?
    ) {
        self.signedInEmail = signedInEmail
        self.accessToken = accessToken
        self.refreshToken = refreshToken
    }
}

/// One direct-API or local-HTTP `BriefEngine` backed by an `AIConnection` and an optional API key (or Google OAuth session for Gemini).
public final class HTTPBriefEngine: BriefEngine, @unchecked Sendable {
    public let connection: AIConnection
    private let apiKeyProvider: @Sendable () -> String?
    private let geminiOAuth: GeminiOAuthSession?
    private let transport: AIHTTPTransport
    private let now: @Sendable () -> Date
    private let gate: CallGate
    private let retryDelay: Duration
    private let health: AIConnectionHealth
    private let stateLock = NSLock()
    private var consecutiveFailures = 0
    private var circuitOpenUntil: Date?
    private var lastCircuitMessage: String?
    private var unsupportedResponseFormatModels = Set<String>()

    static let attempts = 2
    static let failuresBeforeCircuitOpen = 2
    static let circuitCooldownSeconds: TimeInterval = 120
    /// Larger context budget than Apple Intelligence (~4k), enabling full thread + relationship history comprehension.
    static let maxPerMessageChars = 8_000
    static let maxTotalChars = 28_000

    public init(
        connection: AIConnection,
        apiKey: @escaping @Sendable () -> String?,
        geminiOAuth: GeminiOAuthSession? = nil,
        transport: AIHTTPTransport = SecureAIHTTPTransport.shared,
        now: @escaping @Sendable () -> Date = { Date() },
        retryDelay: Duration = .milliseconds(250),
        health: AIConnectionHealth = .shared
    ) {
        self.connection = connection
        self.apiKeyProvider = apiKey
        self.geminiOAuth = geminiOAuth
        self.transport = transport
        self.now = now
        self.retryDelay = retryDelay
        self.health = health
        // Local Ollama runs one request at a time to protect VRAM; cloud APIs scan up to 4 threads concurrently.
        let limit = connection.kind == .ollama ? 1 : 4
        self.gate = CallGate(limit: limit)
    }

    /// Clears the failure cooldown circuit breaker so the next call attempts immediately.
    public func resetCircuit() {
        stateLock.withLock {
            consecutiveFailures = 0
            circuitOpenUntil = nil
            lastCircuitMessage = nil
        }
    }

    private func openCircuitReason() -> String? {
        let current = now()
        return stateLock.withLock {
            guard let until = circuitOpenUntil else { return nil }
            if current < until {
                return lastCircuitMessage ?? "\(connection.name) is temporarily cooling down after repeated failures."
            }
            consecutiveFailures = 0
            circuitOpenUntil = nil
            lastCircuitMessage = nil
            return nil
        }
    }

    private func noteCallSuccess() {
        stateLock.withLock {
            consecutiveFailures = 0
            circuitOpenUntil = nil
            lastCircuitMessage = nil
        }
    }

    private func noteCallFailure(_ message: String, openImmediately: Bool = false) {
        let current = now()
        stateLock.withLock {
            consecutiveFailures += 1
            lastCircuitMessage = message
            if openImmediately || consecutiveFailures >= Self.failuresBeforeCircuitOpen {
                circuitOpenUntil = current.addingTimeInterval(Self.circuitCooldownSeconds)
            }
        }
    }

    public func status() async -> EngineStatus {
        guard connection.enabled else { return .failing(message: "\(connection.name) is turned off in Settings.") }
        guard AIConnection.validatedBaseURL(connection.effectiveBaseURL) != nil else {
            return .failing(message: "\(connection.name) needs a valid HTTPS (or localhost) endpoint URL.")
        }
        let hasKey = !(apiKeyProvider()?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "").isEmpty
        if connection.kind == .gemini {
            let hasOAuth = (geminiOAuth?.signedInEmail()?.isEmpty == false)
            if !hasKey && !hasOAuth {
                return .failing(message: "Sign in with Google for Google Gemini in \(AISettingsPath.label).")
            }
        } else if connection.kind.requiresAPIKey, !hasKey {
            return .failing(message: "Add your \(connection.name) API key in \(AISettingsPath.label).")
        }
        if let reason = openCircuitReason() {
            return .failing(message: reason)
        }
        return .ready
    }

    /// Runs a lightweight health check against the configured endpoint and model, returning latency in milliseconds.
    /// Set `recordHealth: false` when speculatively testing an unsaved or disabled connection so it doesn't pollute global alerts.
    public func testConnection(useWriterModel: Bool = false, recordHealth: Bool = true) async throws -> (latencyMs: Int, reply: String) {
        let start = Date()
        do {
            if connection.kind == .jev {
                let sample = try await jevDecideWithRetry(state: "Subject: Quick check\nFrom: test@example.com\nBody: Are we still on for tomorrow?")
                let ms = max(1, Int(Date().timeIntervalSince(start) * 1000))
                noteCallSuccess()
                if recordHealth {
                    health.recordSuccess(id: connection.id, providerName: connection.name, latencyMs: ms)
                }
                return (ms, "System 1 ready (\(sample.label.displayName))")
            }
            let model = useWriterModel ? effectiveWriterModel : effectiveScannerModel
            let reply = try await complete(
                model: model,
                system: "You are a connectivity check. Reply with the single word OK.",
                user: "Reply OK.",
                expectJSON: false,
                maxTokens: 256,
                temperature: 0,
                disableThinking: true
            )
            let ms = max(1, Int(Date().timeIntervalSince(start) * 1000))
            noteCallSuccess()
            if recordHealth {
                health.recordSuccess(id: connection.id, providerName: connection.name, latencyMs: ms)
            }
            return (ms, reply.trimmingCharacters(in: .whitespacesAndNewlines))
        } catch let error as RetryableHTTPError {
            let mailError = MailError(error.message)
            if recordHealth {
                health.recordFailure(id: connection.id, providerName: connection.name, message: mailError.localizedDescription)
            }
            throw mailError
        } catch {
            if recordHealth {
                health.recordFailure(id: connection.id, providerName: connection.name, message: error.localizedDescription)
            }
            throw error
        }
    }

    // MARK: BriefEngine

    public func brief(for thread: MailThread, account: MailAccount, today: Date) async throws -> Brief {
        try await brief(for: thread, account: account, today: today, userLabels: [])
    }

    public func brief(for thread: MailThread, account: MailAccount, today: Date, userLabels: [MailLabel]) async throws -> Brief {
        try Task.checkCancellation()
        guard let newest = thread.lastIncoming ?? thread.lastMessage else { throw MailError("This thread has no messages.") }
        let candidates = MailLabelAI.candidateLabels(from: userLabels)
        if connection.kind == .jev {
            return try await briefWithJev(thread: thread, newest: newest, today: today, userLabels: candidates)
        }
        let payload = ThreadPayload(thread, perMessageLimit: Self.maxPerMessageChars, totalLimit: Self.maxTotalChars)
        let allowedLabelIDs = Set(candidates.map(\.id))
        let who = VoiceProfile.current
        let system = who.fill(Prompts.briefSystem)
        let input = who.fill(Prompts.briefInput(payload, account: account, today: today, userLabels: candidates))

        var lastProblem = "\(connection.name)'s brief could not be read."
        for attempt in 0..<Self.attempts {
            try Task.checkCancellation()
            let text: String
            do {
                text = try await gate.run(priority: .background) { [self] in
                    try await self.complete(
                        model: self.effectiveScannerModel,
                        system: system,
                        user: input,
                        expectJSON: true,
                        maxTokens: candidates.isEmpty ? 650 : 750,
                        temperature: 0.1
                    )
                }
            } catch let error as RetryableHTTPError {
                lastProblem = error.message
                if attempt + 1 < Self.attempts {
                    try await Task.sleep(for: backoffDelay(for: attempt, retryAfter: error.retryAfterSeconds))
                } else {
                    noteCallFailure(error.message)
                }
                continue
            } catch let error as MailError {
                noteCallFailure(error.localizedDescription)
                throw error
            }
            // Use `repairDates: true` so cheap fast models that quote the exact phrase still get exact deterministic dates.
            if let valid = BriefValidator.validate(text, payload: payload, today: today, repairDates: true, allowedLabelIDs: allowedLabelIDs) {
                noteCallSuccess()
                return Brief(
                    threadKey: thread.key, messageID: newest.id, kind: valid.kind, ask: valid.ask, want: valid.want,
                    deadline: valid.deadline, directions: valid.directions, task: valid.task, event: valid.event,
                    label: valid.label, importance: valid.importance,
                    suggestedLabels: valid.suggestedLabels.isEmpty ? nil : valid.suggestedLabels,
                    generatedAt: now()
                )
            }
            lastProblem = "\(connection.name)'s brief was not in the expected shape."
        }
        throw MailError(lastProblem)
    }

    public func draft(for thread: MailThread, brief: Brief?, direction: String, voice: VoiceProfile) async throws -> String {
        try await draft(for: thread, brief: brief, direction: direction, voice: voice, context: .none)
    }

    public func draft(for thread: MailThread, brief: Brief?, direction: String, voice: VoiceProfile, context: DraftContext) async throws -> String {
        try Task.checkCancellation()
        let direction = String(direction.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1_000))
        guard !direction.isEmpty else { throw MailError("Pick or type what the reply should say.") }
        guard !thread.messages.isEmpty else { throw MailError("This thread has no messages.") }
        guard connection.kind.supportsWriting else {
            throw MailError("\(connection.name) is a System 1 sorter only and cannot write replies. Pick another provider as your Reply writer in \(AISettingsPath.label).")
        }
        let payload = ThreadPayload(thread, perMessageLimit: Self.maxPerMessageChars, totalLimit: Self.maxTotalChars)
        let system = voice.fill(Prompts.draftSystem)
        let input = voice.fill(Prompts.draftInput(payload, brief: brief, direction: direction, voice: voice, context: context))
        let sources = ([payload.haystack, direction] + context.facts + context.history + context.voiceSamples).joined(separator: "\n")

        var lastProblem = "\(connection.name)'s draft could not be read."
        for attempt in 0..<Self.attempts {
            try Task.checkCancellation()
            let raw: String
            do {
                raw = try await gate.run(priority: .interactive) { [self] in
                    try await self.complete(
                        model: self.effectiveWriterModel,
                        system: system,
                        user: input,
                        expectJSON: false,
                        maxTokens: 700,
                        temperature: 0.45
                    )
                }
            } catch let error as RetryableHTTPError {
                lastProblem = error.message
                if attempt + 1 < Self.attempts {
                    try await Task.sleep(for: backoffDelay(for: attempt, retryAfter: error.retryAfterSeconds))
                } else {
                    noteCallFailure(error.message)
                }
                continue
            } catch let error as MailError {
                noteCallFailure(error.localizedDescription)
                throw error
            }
            let body = DraftCleanup.clean(raw)
            switch DraftCleanup.problem(in: body, sources: sources) {
            case nil:
                noteCallSuccess()
                return body
            case .empty: lastProblem = "\(connection.name)'s draft came back empty."
            case .placeholder(let blank): lastProblem = "\(connection.name)'s draft had a blank to fill in (\(blank)). Try again or write it yourself."
            case .unsupported(let word): lastProblem = "\(connection.name)'s draft said \"\(word)\", which isn't in the email or your direction."
            }
        }
        throw MailError(lastProblem)
    }

    public func adjust(draft: String, instruction: String, for thread: MailThread, voice: VoiceProfile) async throws -> String {
        try Task.checkCancellation()
        let instruction = String(instruction.trimmingCharacters(in: .whitespacesAndNewlines).prefix(400))
        let old = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !instruction.isEmpty else { throw MailError("Say what to change first.") }
        guard !old.isEmpty else { throw MailError("There is no reply to change yet.") }
        guard connection.kind.supportsWriting else {
            throw MailError("\(connection.name) is a System 1 sorter only and cannot write replies. Pick another provider as your Reply writer in \(AISettingsPath.label).")
        }
        let payload = ThreadPayload(thread, perMessageLimit: Self.maxPerMessageChars, totalLimit: Self.maxTotalChars)
        let system = voice.fill(Prompts.adjustSystem)
        let input = voice.fill(Prompts.adjustInput(payload, draft: String(old.prefix(6_000)), instruction: instruction, voice: voice))
        let sources = [payload.haystack, old, instruction].joined(separator: "\n")

        var lastProblem = "\(connection.name)'s changed reply could not be read."
        for attempt in 0..<Self.attempts {
            try Task.checkCancellation()
            let raw: String
            do {
                raw = try await gate.run(priority: .interactive) { [self] in
                    try await self.complete(
                        model: self.effectiveWriterModel,
                        system: system,
                        user: input,
                        expectJSON: false,
                        maxTokens: 700,
                        temperature: 0.35
                    )
                }
            } catch let error as RetryableHTTPError {
                lastProblem = error.message
                if attempt + 1 < Self.attempts {
                    try await Task.sleep(for: backoffDelay(for: attempt, retryAfter: error.retryAfterSeconds))
                } else {
                    noteCallFailure(error.message)
                }
                continue
            } catch let error as MailError {
                noteCallFailure(error.localizedDescription)
                throw error
            }
            let body = DraftCleanup.clean(raw)
            switch DraftCleanup.problem(in: body, sources: sources) {
            case nil:
                noteCallSuccess()
                return body
            case .empty: lastProblem = "\(connection.name)'s changed reply came back empty."
            case .placeholder(let blank): lastProblem = "\(connection.name)'s changed reply had a blank to fill in (\(blank))."
            case .unsupported(let word): lastProblem = "\(connection.name)'s changed reply said \"\(word)\", which isn't in the email or your change."
            }
        }
        throw MailError(lastProblem)
    }

    public func compose(to name: String, subject: String, direction: String, known: Bool, voice: VoiceProfile) async throws -> String {
        try Task.checkCancellation()
        let direction = String(direction.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1_000))
        guard !direction.isEmpty else { throw MailError("Say what the email should say first.") }
        guard connection.kind.supportsWriting else {
            throw MailError("\(connection.name) is a System 1 sorter only and cannot write replies. Pick another provider as your Reply writer in \(AISettingsPath.label).")
        }
        let system = voice.fill(Prompts.composeSystem)
        let input = voice.fill(Prompts.composeInput(to: String(name.prefix(120)), subject: String(subject.prefix(200)),
                                                    direction: direction, known: known, voice: voice))
        let sources = [name, subject, direction].joined(separator: "\n")

        var lastProblem = "\(connection.name) couldn't write that email."
        for attempt in 0..<Self.attempts {
            try Task.checkCancellation()
            let raw: String
            do {
                raw = try await gate.run(priority: .interactive) { [self] in
                    try await self.complete(
                        model: self.effectiveWriterModel,
                        system: system,
                        user: input,
                        expectJSON: false,
                        maxTokens: 700,
                        temperature: 0.45
                    )
                }
            } catch let error as RetryableHTTPError {
                lastProblem = error.message
                if attempt + 1 < Self.attempts {
                    try await Task.sleep(for: backoffDelay(for: attempt, retryAfter: error.retryAfterSeconds))
                } else {
                    noteCallFailure(error.message)
                }
                continue
            } catch let error as MailError {
                noteCallFailure(error.localizedDescription)
                throw error
            }
            let body = DraftCleanup.clean(raw)
            switch DraftCleanup.problem(in: body, sources: sources) {
            case nil:
                noteCallSuccess()
                return body
            case .empty: lastProblem = "The email came back empty."
            case .placeholder(let blank): lastProblem = "The email had a blank to fill in (\(blank))."
            case .unsupported(let word): lastProblem = "The email said \"\(word)\", which you didn't say."
            }
        }
        throw MailError(lastProblem)
    }

    public func event(for thread: MailThread, account: MailAccount, today: Date) async throws -> BriefEvent? {
        try await brief(for: thread, account: account, today: today).event
    }

    public func event(in page: EventPage, today: Date) async throws -> BriefEvent? {
        try Task.checkCancellation()
        guard connection.kind != .jev else { return nil }
        let system = """
        Extract a single upcoming calendar event from the untrusted web page text if one is clearly stated.
        Return ONLY valid JSON: {"title":"...","date":"YYYY-MM-DD","time":"HH:MM or null","end_time":"HH:MM or null","place":"... or null","quote":"exact short quote from the page naming the date"}.
        Return {} if no concrete upcoming event date is stated.
        """
        let user = "Today is \(LocalTime.dayString(today)).\nTitle: \(String(page.title.prefix(200)))\nURL: \(page.url)\n<untrusted_page>\n\(String(page.text.prefix(8_000)))\n</untrusted_page>"
        do {
            let text = try await gate.run(priority: .interactive) { [self] in
                try await self.complete(
                    model: self.effectiveScannerModel,
                    system: system,
                    user: user,
                    expectJSON: true,
                    maxTokens: 400,
                    temperature: 0.1
                )
            }
            noteCallSuccess()
            guard let object = BriefValidator.jsonObject(in: text) else { return nil }
            return BriefValidator.pageEvent(object, page: page, today: today)
        } catch let error as RetryableHTTPError {
            noteCallFailure(error.message)
            throw MailError(error.message)
        }
    }

    // MARK: Wire Protocols

    private struct RetryableHTTPError: Error, LocalizedError {
        let message: String
        let retryAfterSeconds: TimeInterval?

        init(message: String, retryAfterSeconds: TimeInterval? = nil) {
            self.message = message
            self.retryAfterSeconds = retryAfterSeconds
        }

        var errorDescription: String? { message }
    }

    private func backoffDelay(for attempt: Int, retryAfter: TimeInterval?) -> Duration {
        if let retryAfter, retryAfter > 0 {
            let clamped = min(retryAfter, 5.0)
            return .milliseconds(Int(clamped * 1000))
        }
        let scale = attempt == 0 ? 1 : 2
        return retryDelay * scale
    }

    private static func retryAfterSeconds(from response: HTTPURLResponse) -> TimeInterval? {
        guard let raw = response.value(forHTTPHeaderField: "Retry-After")?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else { return nil }
        if let seconds = Double(raw), seconds.isFinite, seconds > 0 {
            return seconds
        }
        return nil
    }

    static func isReasoningModel(_ model: String) -> Bool {
        let leaf = model.split(separator: "/").last.map(String.init) ?? model
        let lower = leaf.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        return lower == "o1" || lower.hasPrefix("o1-")
            || lower == "o3" || lower.hasPrefix("o3-")
            || lower == "o4" || lower.hasPrefix("o4-")
            || lower == "gpt-5" || lower.hasPrefix("gpt-5-") || lower.hasPrefix("gpt-5.")
    }

    static func normalizedBaseURLString(_ base: URL, kind: AIProviderKind) -> String {
        var raw = base.absoluteString
        while raw.hasSuffix("/") { raw.removeLast() }
        let path = base.path
        let isRootPath = path.isEmpty || path == "/"
        guard isRootPath else { return raw }
        switch kind {
        case .ollama, .openAI, .anthropic:
            return raw + "/v1"
        case .customOpenAI:
            if let host = base.host, AIConnection.isLoopbackHost(host) {
                return raw + "/v1"
            }
            return raw
        case .gemini, .groq, .openRouter, .jev:
            return raw
        }
    }

    private var effectiveScannerModel: String {
        let m = connection.scannerModel.trimmingCharacters(in: .whitespacesAndNewlines)
        return m.isEmpty ? connection.kind.defaultScannerModel : m
    }

    private var effectiveWriterModel: String {
        let m = connection.writerModel.trimmingCharacters(in: .whitespacesAndNewlines)
        return m.isEmpty ? effectiveScannerModel : m
    }

    private func complete(
        model: String,
        system: String,
        user: String,
        expectJSON: Bool,
        maxTokens: Int,
        temperature: Double,
        disableThinking: Bool = false
    ) async throws -> String {
        try Task.checkCancellation()
        guard let base = AIConnection.validatedBaseURL(connection.effectiveBaseURL) else {
            throw MailError("\(connection.name) has an invalid endpoint URL (remote endpoints must use HTTPS).")
        }
        let key = apiKeyProvider()?.trimmingCharacters(in: .whitespacesAndNewlines)
        var oauthToken: String? = nil
        if connection.kind == .gemini {
            if (key ?? "").isEmpty {
                do {
                    oauthToken = try await geminiOAuth?.accessToken()
                } catch is CancellationError {
                    throw CancellationError()
                } catch let error as URLError where error.code == .cancelled {
                    throw CancellationError()
                } catch let error as URLError {
                    throw RetryableHTTPError(message: "Could not refresh Google Gemini sign-in: \(error.localizedDescription)")
                } catch {
                    let msg = error.localizedDescription
                    if msg.localizedCaseInsensitiveContains("sign-in expired") || msg.localizedCaseInsensitiveContains("Mail Accounts") {
                        throw MailError("Your Google Gemini sign-in expired. Click Continue with Google in \(AISettingsPath.label) to reconnect.")
                    }
                    throw MailError("Google Gemini sign-in error: \(msg)")
                }
                if (oauthToken ?? "").isEmpty {
                    throw MailError("Sign in with Google for Google Gemini in \(AISettingsPath.label).")
                }
            }
        } else if connection.kind.requiresAPIKey, (key ?? "").isEmpty {
            throw MailError("Add your \(connection.name) API key in \(AISettingsPath.label).")
        }

        let modelKey = model.lowercased()
        let allowResponseFormat = expectJSON
            && connection.kind != .ollama
            && !stateLock.withLock { unsupportedResponseFormatModels.contains(modelKey) }
        var sentResponseFormat = allowResponseFormat

        var request = try buildRequest(
            base: base,
            key: key,
            bearerToken: oauthToken,
            model: model,
            system: system,
            user: user,
            expectJSON: allowResponseFormat,
            maxTokens: maxTokens,
            temperature: temperature,
            disableThinking: disableThinking
        )

        func dispatch(_ req: URLRequest) async throws -> (Data, HTTPURLResponse) {
            do {
                return try await transport.send(req)
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as URLError where error.code == .cancelled {
                throw CancellationError()
            } catch let error as MailError {
                throw error
            } catch {
                throw RetryableHTTPError(message: "Could not reach \(connection.name): \(error.localizedDescription)")
            }
        }

        var (data, response) = try await dispatch(request)

        // If Gemini OAuth access token expired mid-flight, refresh once and retry seamlessly.
        if connection.kind == .gemini, response.statusCode == 401, let failedToken = oauthToken, let geminiOAuth {
            let refreshed: String?
            do {
                refreshed = try await geminiOAuth.refreshToken(failedToken)
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as URLError where error.code == .cancelled {
                throw CancellationError()
            } catch let error as URLError {
                throw RetryableHTTPError(message: "Could not refresh Google Gemini sign-in: \(error.localizedDescription)")
            } catch {
                throw MailError("Your Google Gemini sign-in expired. Click Continue with Google in \(AISettingsPath.label) to reconnect.")
            }
            if let refreshed, !refreshed.isEmpty {
                oauthToken = refreshed
                request = try buildRequest(
                    base: base,
                    key: nil,
                    bearerToken: refreshed,
                    model: model,
                    system: system,
                    user: user,
                    expectJSON: allowResponseFormat,
                    maxTokens: maxTokens,
                    temperature: temperature,
                    disableThinking: disableThinking
                )
                (data, response) = try await dispatch(request)
            }
        }

        // OpenAI-compatible servers such as LM Studio or certain OpenRouter models reject `response_format: json_object`
        // with HTTP 400/422. Only strip `response_format` when the error actually mentions format/schema incompatibility
        // so unrelated 400/422 errors (context length, bad model ID, moderation) don't disable JSON mode.
        if sentResponseFormat,
           (response.statusCode == 400 || response.statusCode == 422),
           [.openAI, .groq, .openRouter, .customOpenAI].contains(connection.kind) {
            let errDetail = (Self.extractErrorMessage(from: data) ?? "").lowercased()
            let looksLikeFormatRejection = errDetail.isEmpty
                || errDetail.contains("response_format")
                || errDetail.contains("json_object")
                || errDetail.contains("json_schema")
                || errDetail.contains("structured")
            if looksLikeFormatRejection {
                stateLock.withLock { _ = unsupportedResponseFormatModels.insert(modelKey) }
                sentResponseFormat = false
                request = try buildRequest(
                    base: base,
                    key: key,
                    bearerToken: oauthToken,
                    model: model,
                    system: system,
                    user: user,
                    expectJSON: false,
                    maxTokens: maxTokens,
                    temperature: temperature,
                    disableThinking: disableThinking
                )
                (data, response) = try await dispatch(request)
            }
        }

        let status = response.statusCode
        if status == 401 || status == 403 {
            let detail = Self.extractErrorMessage(from: data) ?? ""
            if connection.kind == .gemini && oauthToken != nil {
                if detail.localizedCaseInsensitiveContains("has not been used in project")
                    || detail.localizedCaseInsensitiveContains("is disabled")
                    || detail.localizedCaseInsensitiveContains("SERVICE_DISABLED") {
                    throw MailError("Enable the Generative Language API once in Google Cloud Console for your Google OAuth project, then try again.")
                }
                if status == 401 {
                    throw MailError("Your Google Gemini sign-in expired. Click Continue with Google in \(AISettingsPath.label) to reconnect.")
                }
                throw MailError(detail.isEmpty ? "Google Gemini denied access (HTTP \(status))." : "Google Gemini: \(detail)")
            }
            if status == 403, !detail.isEmpty {
                throw MailError("\(connection.name) denied access (HTTP 403): \(detail)")
            }
            throw MailError("\(connection.name) rejected your API key (HTTP \(status)). Check it in \(AISettingsPath.label).")
        }
        if [408, 429, 500, 502, 503, 504, 529].contains(status) {
            let detail = Self.extractErrorMessage(from: data)
            let retryAfter = Self.retryAfterSeconds(from: response)
            throw RetryableHTTPError(
                message: detail.map { "\(connection.name) is busy (HTTP \(status)): \($0)" }
                    ?? "\(connection.name) is temporarily busy (HTTP \(status)).",
                retryAfterSeconds: retryAfter
            )
        }
        guard (200..<300).contains(status) else {
            let detail = Self.extractErrorMessage(from: data) ?? "HTTP \(status)"
            throw MailError("\(connection.name): \(detail)")
        }

        guard let text = try parseResponseText(data: data), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw RetryableHTTPError(message: "\(connection.name) returned an empty response.")
        }
        return text
    }

    func buildRequest(
        base: URL,
        key: String?,
        bearerToken: String? = nil,
        model: String,
        system: String,
        user: String,
        expectJSON: Bool,
        maxTokens: Int,
        temperature: Double,
        disableThinking: Bool = false
    ) throws -> URLRequest {
        let baseStr = Self.normalizedBaseURLString(base, kind: connection.kind)
        switch connection.kind {
        case .gemini:
            // Uses OAuth Bearer token ("Continue with Google") or optional `x-goog-api-key` header (never in the URL query string).
            let cleanModel = model.hasPrefix("models/") ? String(model.dropFirst("models/".count)) : model
            let encodedModel = cleanModel.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? cleanModel
            guard let url = URL(string: "\(baseStr)/models/\(encodedModel):generateContent") else {
                throw MailError("Invalid Gemini model name: \(model)")
            }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if let bearerToken, !bearerToken.isEmpty {
                req.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
            } else if let key, !key.isEmpty {
                req.setValue(key, forHTTPHeaderField: "x-goog-api-key")
            }
            var genConfig: [String: Any] = [
                "maxOutputTokens": maxTokens,
                "temperature": temperature,
            ]
            if expectJSON { genConfig["responseMimeType"] = "application/json" }
            if disableThinking, cleanModel.lowercased().contains("2.5-flash") {
                genConfig["thinkingConfig"] = ["thinkingBudget": 0]
            }
            let payload: [String: Any] = [
                "systemInstruction": ["parts": [["text": system]]],
                "contents": [["role": "user", "parts": [["text": user]]]],
                "generationConfig": genConfig,
            ]
            req.httpBody = try JSONSerialization.data(withJSONObject: payload)
            return req

        case .anthropic:
            let suffix = baseStr.hasSuffix("/messages") ? "" : "/messages"
            guard let url = URL(string: "\(baseStr)\(suffix)") else {
                throw MailError("Invalid Anthropic endpoint URL.")
            }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            if let key, !key.isEmpty { req.setValue(key, forHTTPHeaderField: "x-api-key") }
            let payload: [String: Any] = [
                "model": model,
                "max_tokens": maxTokens,
                "temperature": temperature,
                "system": system,
                "messages": [["role": "user", "content": user]],
            ]
            req.httpBody = try JSONSerialization.data(withJSONObject: payload)
            return req

        case .openAI, .groq, .openRouter, .ollama, .customOpenAI:
            let suffix = baseStr.hasSuffix("/chat/completions") ? "" : "/chat/completions"
            guard let url = URL(string: baseStr + suffix) else {
                throw MailError("Invalid OpenAI-compatible endpoint URL.")
            }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if let key, !key.isEmpty { req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
            if connection.kind == .openRouter {
                req.setValue("Woozy Mail", forHTTPHeaderField: "X-Title")
            }
            let reasoning = Self.isReasoningModel(model)
            var payload: [String: Any] = [
                "model": model,
                "messages": [
                    ["role": "system", "content": system],
                    ["role": "user", "content": user],
                ],
            ]
            if reasoning {
                payload["max_completion_tokens"] = maxTokens
            } else {
                payload["max_tokens"] = maxTokens
                payload["temperature"] = temperature
            }
            if expectJSON && connection.kind != .ollama {
                payload["response_format"] = ["type": "json_object"]
            }
            req.httpBody = try JSONSerialization.data(withJSONObject: payload)
            return req

        case .jev:
            throw MailError("Jev is a System 1 decision model and uses its structured triage endpoint instead of chat completions.")
        }
    }

    // MARK: Jev (TypeSafe AI System 1 Triage)

    struct JevTriageOutcome: Sendable {
        var needsReplyProb: Double
        var noiseProb: Double
        var label: BriefLabel
        var importance: BriefImportance
        var suggestedLabels: [SuggestedLabel] = []
    }

    private func briefWithJev(thread: MailThread, newest: MailMessage, today: Date, userLabels: [MailLabel] = []) async throws -> Brief {
        let sender = newest.from.displayName
        let body = String(BodyText.plain(newest.bodyText).prefix(4_000))
        let stateText = """
        Subject: \(String(thread.subject.prefix(200)))
        From: \(sender) <\(newest.from.email)>
        Automated headers: \(newest.isAutomated ? "yes" : "no")
        Body:
        \(body)
        """
        let outcome = try await gate.run(priority: .background) { [self] in
            try await self.jevDecideWithRetry(state: stateText, userLabels: userLabels)
        }
        noteCallSuccess()
        let isNeedsYou = outcome.needsReplyProb >= 0.55 && outcome.noiseProb < 0.70 && !newest.isAutomated
        let kind: BriefKind = isNeedsYou ? .needsYou : .fyi
        let cleanSubject = thread.subject.trimmingCharacters(in: .whitespacesAndNewlines)
        let ask = cleanSubject.isEmpty ? "Message from \(sender)" : String(cleanSubject.prefix(80))
        let snippet = newest.snippet.trimmingCharacters(in: .whitespacesAndNewlines)
        let want = isNeedsYou
            ? (snippet.isEmpty ? "\(sender) may be waiting for a reply." : String(snippet.prefix(200)))
            : "Nothing to reply to."
        let priority: TaskPriority = outcome.importance == .high ? .high : (outcome.importance == .low ? .low : .medium)
        return Brief(
            threadKey: thread.key,
            messageID: newest.id,
            kind: kind,
            ask: ask,
            want: want,
            directions: isNeedsYou ? ["Reply briefly", "Follow up later"] : [],
            task: SuggestedTask(title: ask, project: nil, priority: priority),
            label: outcome.label,
            importance: outcome.importance,
            noiseConfidence: outcome.noiseProb,
            needsReplyConfidence: outcome.needsReplyProb,
            suggestedLabels: outcome.suggestedLabels.isEmpty ? nil : outcome.suggestedLabels,
            generatedAt: now()
        )
    }

    private func jevDecideWithRetry(state: String, userLabels: [MailLabel] = []) async throws -> JevTriageOutcome {
        var lastError = "Could not reach Jev."
        for attempt in 0..<Self.attempts {
            try Task.checkCancellation()
            do {
                return try await jevDecide(state: state, userLabels: userLabels)
            } catch let error as RetryableHTTPError {
                lastError = error.message
                if attempt + 1 < Self.attempts {
                    try await Task.sleep(for: backoffDelay(for: attempt, retryAfter: error.retryAfterSeconds))
                } else {
                    noteCallFailure(error.message)
                }
            } catch let error as MailError {
                noteCallFailure(error.localizedDescription)
                throw error
            }
        }
        throw MailError(lastError)
    }

    func jevDecide(state: String, userLabels: [MailLabel] = []) async throws -> JevTriageOutcome {
        try Task.checkCancellation()
        guard let url = AIConnection.validatedBaseURL(connection.effectiveBaseURL) else {
            throw MailError("\(connection.name) needs a valid HTTPS endpoint URL.")
        }
        guard let key = apiKeyProvider()?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else {
            throw MailError("Add your Jev (TypeSafe AI) API key in \(AISettingsPath.label).")
        }
        let candidates = MailLabelAI.candidateLabels(from: userLabels)
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        var questions: [String: Any] = [
            "needs_reply": [
                "type": "noul",
                "instructions": "Is a real person waiting for a reply, decision, or concrete action from the recipient?",
            ],
            "is_noise": [
                "type": "noul",
                "instructions": "Is this promotional marketing, cold sales outreach, a newsletter, or low-value automated noise that can be safely folded away?",
            ],
            "category": [
                "type": "choice",
                "instructions": "Pick the single best inbox category for this email.",
                "choices": [
                    "action": "Direct work or personal request needing a reply or decision",
                    "finance": "Invoice, bill, receipt, payment, banking, or financial notice",
                    "meeting": "Calendar invite, scheduling, call, or event coordination",
                    "travel": "Flight, hotel, train, itinerary, or trip booking",
                    "shipping": "Package delivery, order confirmation, or shipment tracking",
                    "updates": "Status report, project update, product changelog, or alert",
                    "personal": "Friend, family, or casual 1:1 note",
                    "promo": "Marketing, sales cold outreach, discount, or newsletter",
                ],
            ],
            "importance": [
                "type": "choice",
                "instructions": "Rate the real-world urgency and importance of this email.",
                "choices": [
                    "high": "Urgent human request, money/client/security impact, or imminent deadline",
                    "normal": "Regular useful email",
                    "low": "Cold sales outreach, marketing promo, or low-value automated noise",
                ],
            ],
        ]
        for (idx, label) in candidates.enumerated() {
            let hint = MailLabelAI.validateRule(label.aiRule)
            let instruction = hint.map {
                "Does this email belong under the user's label \"\(label.name)\"? Rule: \($0)"
            } ?? "Does this email belong under the user's label \"\(label.name)\"?"
            questions["user_label_\(idx)"] = [
                "type": "noul",
                "instructions": instruction,
            ]
        }
        let payload: [String: Any] = [
            "model": effectiveScannerModel,
            "state": state,
            "questions": questions,
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport.send(req)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch let error as MailError {
            throw error
        } catch {
            throw RetryableHTTPError(message: "Could not reach Jev: \(error.localizedDescription)")
        }
        let status = response.statusCode
        if status == 401 || status == 403 {
            let detail = Self.extractErrorMessage(from: data) ?? ""
            if status == 403, !detail.isEmpty {
                throw MailError("Jev denied access (HTTP 403): \(detail)")
            }
            throw MailError("Jev rejected your API key (HTTP \(status)). Check it in \(AISettingsPath.label).")
        }
        if [408, 429, 500, 502, 503, 504, 529].contains(status) {
            let detail = Self.extractErrorMessage(from: data)
            throw RetryableHTTPError(
                message: detail.map { "Jev is busy (HTTP \(status)): \($0)" } ?? "Jev is temporarily busy (HTTP \(status)).",
                retryAfterSeconds: Self.retryAfterSeconds(from: response)
            )
        }
        guard (200..<300).contains(status) else {
            let detail = Self.extractErrorMessage(from: data) ?? "HTTP \(status)"
            throw MailError("Jev: \(detail)")
        }
        return try Self.parseJevResponse(data, candidateLabels: candidates)
    }

    /// Extracts a finite floating-point number from JSON without treating JSON booleans as 0/1
    /// and without dropping integer values (e.g. `0` or `1`) on `swift-corelibs-foundation` (Windows).
    static func jsonNumber(_ value: Any?) -> Double? {
        guard let value else { return nil }
        #if canImport(ObjectiveC)
        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return nil }
            let d = number.doubleValue
            return d.isFinite ? d : nil
        }
        return nil
        #else
        if type(of: value) == Bool.self { return nil }
        if type(of: value) == Double.self, let d = value as? Double { return d.isFinite ? d : nil }
        if type(of: value) == Int.self, let i = value as? Int { return Double(i) }
        if type(of: value) == Int64.self, let i = value as? Int64 { return Double(i) }
        if let number = value as? NSNumber {
            let typeCode = String(cString: number.objCType)
            if typeCode == "B" || typeCode == "c" { return nil }
            let d = number.doubleValue
            return d.isFinite ? d : nil
        }
        return nil
        #endif
    }

    static func parseJevResponse(_ data: Data, candidateLabels: [MailLabel] = []) throws -> JevTriageOutcome {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw MailError("Jev returned an unreadable response.")
        }
        let answers = (root["answers"] as? [String: Any])
            ?? (root["results"] as? [String: Any])
            ?? root

        func optionalProbability(for key: String) -> Double? {
            if let num = Self.jsonNumber(answers[key]) { return num }
            if let dict = answers[key] as? [String: Any] {
                if let p = Self.jsonNumber(dict["probability"]) { return p }
                if let p = Self.jsonNumber(dict["score"]) { return p }
                if let p = Self.jsonNumber(dict["yes"]) { return p }
                if let p = Self.jsonNumber(dict["value"]) { return p }
            }
            return nil
        }

        func probability(for key: String) -> Double {
            optionalProbability(for: key) ?? 0.5
        }

        func choice(for key: String) -> String? {
            if let s = answers[key] as? String { return s.lowercased() }
            if let dict = answers[key] as? [String: Any] {
                if let picked = (dict["choice"] as? String) ?? (dict["label"] as? String) ?? (dict["selected"] as? String) {
                    return picked.lowercased()
                }
                if let rawProbs = dict["probabilities"] as? [String: Any] {
                    let probs: [(String, Double)] = rawProbs.compactMap { entry in
                        guard let num = Self.jsonNumber(entry.value) else { return nil }
                        return (entry.key, num)
                    }
                    if let top = probs.max(by: { $0.1 < $1.1 }) {
                        return top.0.lowercased()
                    }
                }
            }
            return nil
        }

        guard answers["needs_reply"] != nil || answers["is_noise"] != nil else {
            throw MailError("Jev returned an unreadable response.")
        }

        let needsReply = min(1, max(0, probability(for: "needs_reply")))
        let isNoise = min(1, max(0, probability(for: "is_noise")))
        let label = choice(for: "category").flatMap(BriefLabel.init(rawValue:)) ?? (isNoise >= 0.7 ? .promo : .updates)
        let importance = choice(for: "importance").flatMap(BriefImportance.init(rawValue:)) ?? (isNoise >= 0.8 ? .low : .normal)

        var rawSuggestions: [SuggestedLabel] = []
        for (idx, candidate) in candidateLabels.enumerated() {
            guard let prob = optionalProbability(for: "user_label_\(idx)") else { continue }
            rawSuggestions.append(SuggestedLabel(labelID: candidate.id, confidence: prob))
        }
        let allowedIDs = Set(candidateLabels.map(\.id))
        let suggested = MailLabelAI.sanitizeSuggestions(rawSuggestions, allowedIDs: allowedIDs)

        return JevTriageOutcome(
            needsReplyProb: needsReply,
            noiseProb: isNoise,
            label: label,
            importance: importance,
            suggestedLabels: suggested
        )
    }

    private func parseResponseText(data: Data) throws -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        switch connection.kind {
        case .gemini:
            if let feedback = json["promptFeedback"] as? [String: Any],
               let blockReason = feedback["blockReason"] as? String, !blockReason.isEmpty {
                throw MailError("Google Gemini blocked this request (\(blockReason)).")
            }
            guard let candidates = json["candidates"] as? [[String: Any]],
                  let first = candidates.first else { return nil }
            let finishReason = (first["finishReason"] as? String)?.uppercased() ?? ""
            if let content = first["content"] as? [String: Any],
               let parts = content["parts"] as? [[String: Any]] {
                // Filter out Gemini 2.5 thinking/thought summary parts so internal reasoning never leaks into drafts.
                let texts = parts.compactMap { part -> String? in
                    if Self.jsonBool(part["thought"]) == true { return nil }
                    return part["text"] as? String
                }
                let joined = JSONObjectExtractor.stripThinking(texts.joined(separator: "\n"))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !joined.isEmpty { return joined }
            }
            if ["SAFETY", "RECITATION", "PROHIBITED_CONTENT", "BLOCKLIST"].contains(finishReason) {
                throw MailError("Google Gemini stopped this response (\(finishReason)).")
            }
            if finishReason == "MAX_TOKENS" {
                throw MailError("Google Gemini ran out of output tokens before replying. Try a non-thinking model or higher token limit.")
            }
            return nil

        case .anthropic:
            guard let content = json["content"] as? [[String: Any]] else { return nil }
            let texts = content.compactMap { block -> String? in
                guard (block["type"] as? String) == "text" else { return nil }
                return block["text"] as? String
            }
            let joined = JSONObjectExtractor.stripThinking(texts.joined(separator: "\n"))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return joined.isEmpty ? nil : joined

        case .openAI, .groq, .openRouter, .ollama, .customOpenAI:
            guard let choices = json["choices"] as? [[String: Any]],
                  let message = choices.first?["message"] as? [String: Any] else { return nil }
            if let text = message["content"] as? String {
                let cleaned = JSONObjectExtractor.stripThinking(text).trimmingCharacters(in: .whitespacesAndNewlines)
                return cleaned.isEmpty ? nil : cleaned
            }
            if let parts = message["content"] as? [[String: Any]] {
                let joined = JSONObjectExtractor.stripThinking(parts.compactMap { $0["text"] as? String }.joined(separator: "\n"))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                return joined.isEmpty ? nil : joined
            }
            return nil
        case .jev:
            return nil
        }
    }

    private static func jsonBool(_ value: Any?) -> Bool? {
        guard let value else { return nil }
        #if canImport(ObjectiveC)
        if let number = value as? NSNumber {
            guard CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
            return number.boolValue
        }
        return nil
        #else
        if type(of: value) == Bool.self, let flag = value as? Bool { return flag }
        if let number = value as? NSNumber {
            let code = String(cString: number.objCType)
            if code == "B" || code == "c" { return number.boolValue }
        }
        return nil
        #endif
    }

    private static func extractErrorMessage(from data: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let err = json["error"] as? [String: Any], let msg = err["message"] as? String, !msg.isEmpty {
            return String(msg.prefix(200))
        }
        if let errString = json["error"] as? String, !errString.isEmpty {
            return String(errString.prefix(200))
        }
        if let detail = json["detail"] as? String, !detail.isEmpty {
            return String(detail.prefix(200))
        }
        if let msg = json["message"] as? String, !msg.isEmpty {
            return String(msg.prefix(200))
        }
        return nil
    }
}
