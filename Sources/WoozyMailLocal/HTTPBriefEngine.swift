// Universal HTTP BriefEngine supporting Google Gemini, OpenAI, Anthropic API, OpenRouter, Ollama, and Custom OpenAI-compatible proxies with zero third-party SDKs.
import Foundation
import WoozyMailClaude
import WoozyMailCore

/// Transport seam for `HTTPBriefEngine` so unit tests can verify exact payloads, headers, retries, and error handling offline.
public protocol AIHTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// Default `URLSession` transport enforcing TLS 1.2+ and refusing cross-origin redirects that could leak API keys.
public final class SecureAIHTTPTransport: NSObject, AIHTTPTransport, URLSessionTaskDelegate, @unchecked Sendable {
    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.tlsMinimumSupportedProtocolVersion = .TLSv12
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 90
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()

    public override init() { super.init() }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw MailError("The AI server sent an unreadable reply.")
        }
        return (data, http)
    }

    public func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        guard let orig = task.originalRequest?.url, let next = request.url,
              orig.scheme?.lowercased() == next.scheme?.lowercased(),
              orig.host?.lowercased() == next.host?.lowercased(),
              orig.port == next.port else {
            return nil
        }
        return request
    }
}

/// One direct-API or local-HTTP `BriefEngine` backed by an `AIConnection` and an optional API key.
public final class HTTPBriefEngine: BriefEngine, @unchecked Sendable {
    public let connection: AIConnection
    private let apiKeyProvider: @Sendable () -> String?
    private let transport: AIHTTPTransport
    private let now: @Sendable () -> Date
    private let gate: CallGate
    private let retryDelay: Duration

    static let attempts = 2
    /// Larger context budget than Apple Intelligence (~4k), enabling full thread + relationship history comprehension.
    static let maxPerMessageChars = 8_000
    static let maxTotalChars = 28_000

    public init(
        connection: AIConnection,
        apiKey: @escaping @Sendable () -> String?,
        transport: AIHTTPTransport = SecureAIHTTPTransport(),
        now: @escaping @Sendable () -> Date = { Date() },
        retryDelay: Duration = .milliseconds(250)
    ) {
        self.connection = connection
        self.apiKeyProvider = apiKey
        self.transport = transport
        self.now = now
        self.retryDelay = retryDelay
        // Local Ollama runs one request at a time to protect VRAM; cloud APIs scan up to 4 threads concurrently.
        let limit = connection.kind == .ollama ? 1 : 4
        self.gate = CallGate(limit: limit)
    }

    public func status() async -> EngineStatus {
        guard connection.enabled else { return .failing(message: "\(connection.name) is turned off in Settings.") }
        guard AIConnection.validatedBaseURL(connection.effectiveBaseURL) != nil else {
            return .failing(message: "\(connection.name) needs a valid HTTPS (or localhost) endpoint URL.")
        }
        if connection.kind.requiresAPIKey, (apiKeyProvider() ?? "").isEmpty {
            return .failing(message: "Add your \(connection.name) API key in Settings → Writing.")
        }
        return .ready
    }

    /// Runs a tiny 1-token health check against the configured endpoint and model, returning latency in milliseconds.
    public func testConnection(useWriterModel: Bool = false) async throws -> (latencyMs: Int, reply: String) {
        let model = useWriterModel ? effectiveWriterModel : effectiveScannerModel
        let start = Date()
        let reply = try await complete(
            model: model,
            system: "You are a connectivity check. Reply with the single word OK.",
            user: "Reply OK.",
            expectJSON: false,
            maxTokens: 16,
            temperature: 0
        )
        let ms = max(1, Int(Date().timeIntervalSince(start) * 1000))
        return (ms, reply.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    // MARK: BriefEngine

    public func brief(for thread: MailThread, account: MailAccount, today: Date) async throws -> Brief {
        try Task.checkCancellation()
        guard let newest = thread.lastIncoming ?? thread.lastMessage else { throw MailError("This thread has no messages.") }
        let payload = ThreadPayload(thread, perMessageLimit: Self.maxPerMessageChars, totalLimit: Self.maxTotalChars)
        let who = VoiceProfile.current
        let system = who.fill(Prompts.briefSystem)
        let input = who.fill(Prompts.briefInput(payload, account: account, today: today))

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
                        maxTokens: 650,
                        temperature: 0.1
                    )
                }
            } catch let error as RetryableHTTPError {
                lastProblem = error.message
                if attempt + 1 < Self.attempts { try await Task.sleep(for: retryDelay) }
                continue
            }
            // Use `repairDates: true` so cheap fast models that quote the exact phrase still get exact deterministic dates.
            if let valid = BriefValidator.validate(text, payload: payload, today: today, repairDates: true) {
                return Brief(
                    threadKey: thread.key, messageID: newest.id, kind: valid.kind, ask: valid.ask, want: valid.want,
                    deadline: valid.deadline, directions: valid.directions, task: valid.task, event: valid.event,
                    label: valid.label, importance: valid.importance, generatedAt: now()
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
        let payload = ThreadPayload(thread, perMessageLimit: Self.maxPerMessageChars, totalLimit: Self.maxTotalChars)
        let system = voice.fill(Prompts.draftSystem)
        let input = voice.fill(Prompts.draftInput(payload, brief: brief, direction: direction, voice: voice, context: context))
        let sources = ([payload.haystack, direction] + context.facts + context.history).joined(separator: "\n")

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
        if connection.kind.requiresAPIKey, (key ?? "").isEmpty {
            throw MailError("Add your \(connection.name) API key in Settings → Writing.")
        }

        let request = try buildRequest(
            base: base,
            key: key,
            model: model,
            system: system,
            user: user,
            expectJSON: expectJSON,
            maxTokens: maxTokens,
            temperature: temperature
        )

        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport.send(request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw RetryableHTTPError(message: "Could not reach \(connection.name): \(error.localizedDescription)")
        }

        let status = response.statusCode
        if status == 401 || status == 403 {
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
        model: String,
        system: String,
        user: String,
        expectJSON: Bool,
        maxTokens: Int,
        temperature: Double
    ) throws -> URLRequest {
        switch connection.kind {
        case .gemini:
            // API key is sent strictly via `x-goog-api-key` header (never in the URL query string).
            let encodedModel = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? model
            guard let url = URL(string: "\(base.absoluteString)/models/\(encodedModel):generateContent") else {
                throw MailError("Invalid Gemini model name: \(model)")
            }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if let key, !key.isEmpty { req.setValue(key, forHTTPHeaderField: "x-goog-api-key") }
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

        case .openAI, .openRouter, .ollama, .customOpenAI:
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
        }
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

        case .openAI, .openRouter, .ollama, .customOpenAI:
            guard let choices = json["choices"] as? [[String: Any]],
                  let message = choices.first?["message"] as? [String: Any] else { return nil }
            if let text = message["content"] as? String { return text }
            if let parts = message["content"] as? [[String: Any]] {
                let joined = parts.compactMap { $0["text"] as? String }.joined(separator: "\n")
                return joined.isEmpty ? nil : joined
            }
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
