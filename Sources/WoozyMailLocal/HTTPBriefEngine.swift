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

/// Default `URLSession` transport enforcing TLS 1.2+ (on Apple platforms; SChannel/libcurl system trust on Windows)
/// and refusing cross-origin redirects that could leak API keys.
public final class SecureAIHTTPTransport: NSObject, AIHTTPTransport, URLSessionTaskDelegate, @unchecked Sendable {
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
        return (data, http)
    }

    public func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(Self.shouldAllowRedirect(from: task.originalRequest?.url, to: request.url) ? request : nil)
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

    static let attempts = 2
    /// Larger context budget than Apple Intelligence (~4k), enabling full thread + relationship history comprehension.
    static let maxPerMessageChars = 8_000
    static let maxTotalChars = 28_000

    public init(
        connection: AIConnection,
        apiKey: @escaping @Sendable () -> String?,
        geminiOAuth: GeminiOAuthSession? = nil,
        transport: AIHTTPTransport = SecureAIHTTPTransport(),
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

    public func status() async -> EngineStatus {
        guard connection.enabled else { return .failing(message: "\(connection.name) is turned off in Settings.") }
        guard AIConnection.validatedBaseURL(connection.effectiveBaseURL) != nil else {
            return .failing(message: "\(connection.name) needs a valid HTTPS (or localhost) endpoint URL.")
        }
        let hasKey = !(apiKeyProvider()?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "").isEmpty
        if connection.kind == .gemini {
            let hasOAuth = (geminiOAuth?.signedInEmail()?.isEmpty == false)
            if !hasKey && !hasOAuth {
                return .failing(message: "Sign in with Google for Google Gemini in Settings → Writing.")
            }
            return .ready
        }
        if connection.kind.requiresAPIKey, !hasKey {
            return .failing(message: "Add your \(connection.name) API key in Settings → Writing.")
        }
        return .ready
    }

    /// Runs a tiny health check against the configured endpoint and model, returning latency in milliseconds
    /// and updating `AIConnectionHealth.shared`.
    public func testConnection(useWriterModel: Bool = false) async throws -> (latencyMs: Int, reply: String) {
        let start = Date()
        do {
            if connection.kind == .jev {
                let sample = try await jevDecide(state: "Subject: Quick check\nFrom: test@example.com\nBody: Are we still on for tomorrow?")
                let ms = max(1, Int(Date().timeIntervalSince(start) * 1000))
                health.recordSuccess(id: connection.id, providerName: connection.name, latencyMs: ms)
                return (ms, "System 1 ready (\(sample.label.displayName))")
            }
            let model = useWriterModel ? effectiveWriterModel : effectiveScannerModel
            let reply = try await complete(
                model: model,
                system: "You are a connectivity check. Reply with the single word OK.",
                user: "Reply OK.",
                expectJSON: false,
                maxTokens: 16,
                temperature: 0
            )
            let ms = max(1, Int(Date().timeIntervalSince(start) * 1000))
            health.recordSuccess(id: connection.id, providerName: connection.name, latencyMs: ms)
            return (ms, reply.trimmingCharacters(in: .whitespacesAndNewlines))
        } catch {
            health.recordFailure(id: connection.id, providerName: connection.name, message: error.localizedDescription)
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
                if attempt + 1 < Self.attempts { try await Task.sleep(for: retryDelay) }
                continue
            }
            // Use `repairDates: true` so cheap fast models that quote the exact phrase still get exact deterministic dates.
            if let valid = BriefValidator.validate(text, payload: payload, today: today, repairDates: true, allowedLabelIDs: allowedLabelIDs) {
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
            throw MailError("\(connection.name) is a System 1 sorter only and cannot write replies. Pick another provider as your Reply writer in Settings → Writing.")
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
                if attempt + 1 < Self.attempts { try await Task.sleep(for: retryDelay) }
                continue
            }
            let body = DraftCleanup.clean(raw)
            switch DraftCleanup.problem(in: body, sources: sources) {
            case nil: return body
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
            throw MailError("\(connection.name) is a System 1 sorter only and cannot write replies. Pick another provider as your Reply writer in Settings → Writing.")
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
                if attempt + 1 < Self.attempts { try await Task.sleep(for: retryDelay) }
                continue
            }
            let body = DraftCleanup.clean(raw)
            switch DraftCleanup.problem(in: body, sources: sources) {
            case nil: return body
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
            throw MailError("\(connection.name) is a System 1 sorter only and cannot write replies. Pick another provider as your Reply writer in Settings → Writing.")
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
                if attempt + 1 < Self.attempts { try await Task.sleep(for: retryDelay) }
                continue
            }
            let body = DraftCleanup.clean(raw)
            switch DraftCleanup.problem(in: body, sources: sources) {
            case nil: return body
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

    // MARK: Wire Protocols

    private struct RetryableHTTPError: Error { let message: String }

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
        temperature: Double
    ) async throws -> String {
        try Task.checkCancellation()
        guard let base = AIConnection.validatedBaseURL(connection.effectiveBaseURL) else {
            throw MailError("\(connection.name) has an invalid endpoint URL (remote endpoints must use HTTPS).")
        }
        let key = apiKeyProvider()?.trimmingCharacters(in: .whitespacesAndNewlines)
        var oauthToken: String? = nil
        if connection.kind == .gemini {
            if (key ?? "").isEmpty {
                oauthToken = try await geminiOAuth?.accessToken()
                if (oauthToken ?? "").isEmpty {
                    throw MailError("Sign in with Google for Google Gemini in Settings → Writing.")
                }
            }
        } else if connection.kind.requiresAPIKey, (key ?? "").isEmpty {
            throw MailError("Add your \(connection.name) API key in Settings → Writing.")
        }

        var request = try buildRequest(
            base: base,
            key: key,
            bearerToken: oauthToken,
            model: model,
            system: system,
            user: user,
            expectJSON: expectJSON,
            maxTokens: maxTokens,
            temperature: temperature
        )

        func dispatch(_ req: URLRequest) async throws -> (Data, HTTPURLResponse) {
            do {
                return try await transport.send(req)
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as URLError where error.code == .cancelled {
                throw CancellationError()
            } catch {
                throw RetryableHTTPError(message: "Could not reach \(connection.name): \(error.localizedDescription)")
            }
        }

        var (data, response) = try await dispatch(request)

        // If Gemini OAuth access token expired mid-flight, refresh once and retry seamlessly.
        if connection.kind == .gemini, response.statusCode == 401, let failedToken = oauthToken, let geminiOAuth {
            if let refreshed = try await geminiOAuth.refreshToken(failedToken), !refreshed.isEmpty {
                oauthToken = refreshed
                request = try buildRequest(
                    base: base,
                    key: nil,
                    bearerToken: refreshed,
                    model: model,
                    system: system,
                    user: user,
                    expectJSON: expectJSON,
                    maxTokens: maxTokens,
                    temperature: temperature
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
                    throw MailError("Your Google Gemini sign-in expired. Click Continue with Google in Settings → Writing to reconnect.")
                }
                throw MailError(detail.isEmpty ? "Google Gemini denied access (HTTP \(status))." : "Google Gemini: \(detail)")
            }
            throw MailError("\(connection.name) rejected your API key (HTTP \(status)). Check it in Settings → Writing.")
        }
        if status == 429 || status == 500 || status == 502 || status == 503 || status == 504 {
            let detail = Self.extractErrorMessage(from: data)
            throw RetryableHTTPError(message: detail.map { "\(connection.name) is busy (HTTP \(status)): \($0)" }
                ?? "\(connection.name) is temporarily busy (HTTP \(status)).")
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
        temperature: Double
    ) throws -> URLRequest {
        switch connection.kind {
        case .gemini:
            // Uses OAuth Bearer token ("Continue with Google") or optional `x-goog-api-key` header (never in the URL query string).
            let encodedModel = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? model
            guard let url = URL(string: "\(base.absoluteString)/models/\(encodedModel):generateContent") else {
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
            let payload: [String: Any] = [
                "systemInstruction": ["parts": [["text": system]]],
                "contents": [["role": "user", "parts": [["text": user]]]],
                "generationConfig": genConfig,
            ]
            req.httpBody = try JSONSerialization.data(withJSONObject: payload)
            return req

        case .anthropic:
            guard let url = URL(string: "\(base.absoluteString)/messages") else {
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
            let suffix = base.absoluteString.hasSuffix("/chat/completions") ? "" : "/chat/completions"
            guard let url = URL(string: base.absoluteString + suffix) else {
                throw MailError("Invalid OpenAI-compatible endpoint URL.")
            }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if let key, !key.isEmpty { req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
            if connection.kind == .openRouter {
                req.setValue("Woozy Mail", forHTTPHeaderField: "X-Title")
            }
            var payload: [String: Any] = [
                "model": model,
                "max_tokens": maxTokens,
                "temperature": temperature,
                "messages": [
                    ["role": "system", "content": system],
                    ["role": "user", "content": user],
                ],
            ]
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
            try await self.jevDecide(state: stateText, userLabels: userLabels)
        }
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

    func jevDecide(state: String, userLabels: [MailLabel] = []) async throws -> JevTriageOutcome {
        try Task.checkCancellation()
        guard let url = AIConnection.validatedBaseURL(connection.effectiveBaseURL) else {
            throw MailError("\(connection.name) needs a valid HTTPS endpoint URL.")
        }
        guard let key = apiKeyProvider()?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else {
            throw MailError("Add your Jev (TypeSafe AI) API key in Settings → Writing.")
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
        }
        let status = response.statusCode
        if status == 401 || status == 403 {
            throw MailError("Jev rejected your API key (HTTP \(status)). Check it in Settings → Writing.")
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
            guard let candidates = json["candidates"] as? [[String: Any]],
                  let content = candidates.first?["content"] as? [String: Any],
                  let parts = content["parts"] as? [[String: Any]] else { return nil }
            let texts = parts.compactMap { $0["text"] as? String }
            return texts.isEmpty ? nil : texts.joined(separator: "\n")

        case .anthropic:
            guard let content = json["content"] as? [[String: Any]] else { return nil }
            let texts = content.compactMap { block -> String? in
                guard (block["type"] as? String) == "text" else { return nil }
                return block["text"] as? String
            }
            return texts.isEmpty ? nil : texts.joined(separator: "\n")

        case .openAI, .groq, .openRouter, .ollama, .customOpenAI:
            guard let choices = json["choices"] as? [[String: Any]],
                  let message = choices.first?["message"] as? [String: Any] else { return nil }
            if let text = message["content"] as? String { return text }
            if let parts = message["content"] as? [[String: Any]] {
                let joined = parts.compactMap { $0["text"] as? String }.joined(separator: "\n")
                return joined.isEmpty ? nil : joined
            }
            return nil
        case .jev:
            return nil
        }
    }

    private static func extractErrorMessage(from data: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let err = json["error"] as? [String: Any], let msg = err["message"] as? String, !msg.isEmpty {
            return String(msg.prefix(200))
        }
        if let msg = json["message"] as? String, !msg.isEmpty {
            return String(msg.prefix(200))
        }
        return nil
    }
}
