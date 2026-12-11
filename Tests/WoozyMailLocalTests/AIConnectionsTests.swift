// Unit tests for multi-provider AI connections (Gemini, Groq, Jev, OpenAI, Anthropic, OpenRouter, Ollama, Custom), OS credential chunking, config persistence, two-role routing, health alerts, and cross-thread context.
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import WoozyMailClaude
import WoozyMailCore
@testable import WoozyMailLocal

private final class StubAITransport: AIHTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    var requests: [URLRequest] = []
    var handler: @Sendable (URLRequest) throws -> (Int, String)

    init(_ handler: @escaping @Sendable (URLRequest) throws -> (Int, String)) {
        self.handler = handler
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.withLock { requests.append(request) }
        let (code, body) = try handler(request)
        let response = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: "HTTP/1.1", headerFields: nil)!
        return (Data(body.utf8), response)
    }
}

private final class StubFallbackEngine: BriefEngine, @unchecked Sendable {
    var ready: Bool
    var lastContext: DraftContext?
    var briefCalls = 0
    var draftCalls = 0

    init(ready: Bool = true) { self.ready = ready }

    func status() async -> EngineStatus { ready ? .ready : .failing(message: "unavailable") }

    func brief(for thread: MailThread, account: MailAccount, today: Date) async throws -> Brief {
        briefCalls += 1
        return Brief(
            threadKey: thread.key,
            messageID: thread.lastIncoming?.id ?? "m1",
            kind: .needsYou,
            ask: "Fallback brief",
            want: "Fallback want.",
            task: SuggestedTask(title: "Fallback task"),
            generatedAt: today
        )
    }

    func draft(for thread: MailThread, brief: Brief?, direction: String, voice: VoiceProfile) async throws -> String {
        try await draft(for: thread, brief: brief, direction: direction, voice: voice, context: .none)
    }

    func draft(for thread: MailThread, brief: Brief?, direction: String, voice: VoiceProfile, context: DraftContext) async throws -> String {
        draftCalls += 1
        lastContext = context
        return "Fallback reply."
    }

    func adjust(draft: String, instruction: String, for thread: MailThread, voice: VoiceProfile) async throws -> String {
        draftCalls += 1
        return "Fallback adjusted reply."
    }

    func compose(to name: String, subject: String, direction: String, known: Bool, voice: VoiceProfile) async throws -> String {
        draftCalls += 1
        return "Fallback composed email."
    }

    func event(for thread: MailThread, account: MailAccount, today: Date) async throws -> BriefEvent? {
        briefCalls += 1
        return BriefEvent(title: "Fallback event", date: "2026-12-15", quote: "Tuesday 15 December")
    }
}

@Suite struct AIConnectionsTests {
    private let account = MailAccount(email: "alex@example.test", kind: .gmail, label: "Work", colorIndex: 0)
    private let today = Date(timeIntervalSince1970: 1_796_900_000)

    private func sampleThread(body: String = "Hi Alex, can you approve the $480 invoice by Friday?") -> MailThread {
        let msg = MailMessage(
            id: "msg-1",
            threadID: "t-1",
            from: MailAddress(name: "Priya", email: "priya@example.test"),
            to: [MailAddress(name: "Alex", email: "alex@example.test")],
            subject: "Menu reprint invoice",
            date: today,
            bodyText: body,
            snippet: body,
            isFromMe: false
        )
        return MailThread(id: "t-1", accountID: account.id, subject: "Menu reprint invoice", messages: [msg])
    }

    @Test func baseURLValidationRequiresHTTPSExceptLoopback() {
        #expect(AIConnection.validatedBaseURL("https://generativelanguage.googleapis.com/v1beta") != nil)
        #expect(AIConnection.validatedBaseURL("http://127.0.0.1:11434/v1") != nil)
        #expect(AIConnection.validatedBaseURL("http://localhost:8080/v1") != nil)
        #expect(AIConnection.validatedBaseURL("http://[::1]:11434/v1") != nil)
        #expect(AIConnection.validatedBaseURL("http://api.openai.com/v1") == nil, "remote HTTP must be refused")
        #expect(AIConnection.validatedBaseURL("ftp://example.com") == nil)
    }

    @Test func configStorePersistsPrivatelyAndNormalizesProviders() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-ai-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("ai-connections.json")
        let store = AIConfigStore(url: file)

        var cfg = store.current
        if let idx = cfg.connections.firstIndex(where: { $0.kind == .gemini }) {
            cfg.connections[idx].enabled = true
            cfg.connections[idx].scannerModel = "gemini-2.5-flash-lite"
        }
        cfg.scanner = .connection(AIProviderKind.gemini.rawValue)
        cfg.smartAutoSort = true
        cfg.includeCrossThreadContext = true
        try store.save(cfg)

        #if !os(Windows)
        let attrs = try FileManager.default.attributesOfItem(atPath: file.nativeFilePath)
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
        #expect(perms & 0o777 == 0o600)
        #else
        #expect(FileManager.default.fileExists(atPath: file.nativeFilePath))
        #endif

        let reloaded = AIConfigStore(url: file).current
        #expect(reloaded.scanner == .connection("gemini"))
        #expect(reloaded.connections.count == AIProviderKind.allCases.count)
        #expect(reloaded.connection(id: "gemini")?.enabled == true)
    }

    @Test func geminiUsesHeaderKeyAndParsesSmartLabelAndImportance() async throws {
        let briefJSON = """
        {"kind":"needsYou","ask":"Approve the $480 reprint invoice","want":"Priya needs approval on the $480 menu reprint invoice.","label":"finance","importance":"high","deadline":null,"event":null,"directions":["Approve the invoice","Ask for breakdown"],"task":{"title":"Approve Priya's $480 menu reprint invoice","project":"Menu","priority":"high"}}
        """
        let escaped = briefJSON.replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "\n", with: "")
        let transport = StubAITransport { _ in
            (200, #"{"candidates":[{"content":{"parts":[{"text":"\#(escaped)"}]}}]}"#)
        }
        let conn = AIConnection(kind: .gemini, scannerModel: "gemini-2.5-flash-lite", enabled: true)
        let engine = HTTPBriefEngine(connection: conn, apiKey: { "gem-secret-key" }, transport: transport, now: { self.today })

        let brief = try await engine.brief(for: sampleThread(), account: account, today: today)
        #expect(brief.kind == .needsYou)
        #expect(brief.label == .finance)
        #expect(brief.importance == .high)
        #expect(brief.ask.contains("Approve"))

        let req = try #require(transport.requests.first)
        #expect(req.value(forHTTPHeaderField: "x-goog-api-key") == "gem-secret-key")
        #expect(req.url?.absoluteString.contains("gem-secret-key") == false, "API key must never appear in URL")
        #expect(req.url?.absoluteString.contains("gemini-2.5-flash-lite:generateContent") == true)
    }

    @Test func anthropicAndOpenAIProtocolsWorkCleanly() async throws {
        let anthropicTransport = StubAITransport { _ in
            (200, #"{"content":[{"type":"text","text":"Hi Priya,\n\nApproved — please go ahead with the $480 menu reprint.\n\nCheers,\nAlex"}]}"#)
        }
        let anthropicConn = AIConnection(kind: .anthropic, writerModel: "claude-sonnet-4-6", enabled: true)
        let anthropic = HTTPBriefEngine(connection: anthropicConn, apiKey: { "ant-key" }, transport: anthropicTransport)

        let ctx = DraftContext(history: ["[2026-12-01] \"Menu design\" — Priya sent final proofs; you approved them."])
        let reply = try await anthropic.draft(for: sampleThread(), brief: nil, direction: "approve the $480 reprint", voice: .sample, context: ctx)
        #expect(reply.contains("480"))
        let antReq = try #require(anthropicTransport.requests.first)
        #expect(antReq.value(forHTTPHeaderField: "x-api-key") == "ant-key")
        #expect(antReq.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01")
        let bodyString = String(decoding: antReq.httpBody ?? Data(), as: UTF8.self)
        #expect(bodyString.contains("related_history"))
        #expect(bodyString.contains("Menu design"))

        let openAITransport = StubAITransport { _ in
            (200, #"{"choices":[{"message":{"content":"OK"}}]}"#)
        }
        let ollamaConn = AIConnection(kind: .ollama, scannerModel: "qwen3:4b", enabled: true)
        let ollama = HTTPBriefEngine(connection: ollamaConn, apiKey: { nil }, transport: openAITransport)
        let check = try await ollama.testConnection()
        #expect(check.reply == "OK")
        #expect(openAITransport.requests.first?.url?.absoluteString == "http://127.0.0.1:11434/v1/chat/completions")
    }

    @Test func routingEngineSplitsScannerAndWriterAndRescuesUnavailableLocal() async throws {
        let briefJSON = """
        {"kind":"fyi","ask":"Weekly promo newsletter","want":"Nothing to reply to.","label":"promo","importance":"low","deadline":null,"event":null,"directions":[],"task":{"title":"Review weekly promo","project":null,"priority":"low"}}
        """
        let escaped = briefJSON.replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "\n", with: "")
        let transport = StubAITransport { req in
            if req.url?.absoluteString.contains("generateContent") == true {
                return (200, #"{"candidates":[{"content":{"parts":[{"text":"\#(escaped)"}]}}]}"#)
            }
            return (200, #"{"choices":[{"message":{"content":"Hi Priya,\n\nSounds good on the $480 reprint.\n\nCheers,\nAlex"}}]}"#)
        }

        let keys = InMemoryAIKeyStore(["gemini": "gem-k", "openai": "oa-k"])
        var cfg = AIRoutingConfig()
        if let g = cfg.connections.firstIndex(where: { $0.kind == .gemini }) { cfg.connections[g].enabled = true }
        if let o = cfg.connections.firstIndex(where: { $0.kind == .openAI }) { cfg.connections[o].enabled = true }
        cfg.scanner = .connection("gemini")
        cfg.writer = .connection("openAI")
        let configStore = AIConfigStore(initial: cfg)
        let fallback = StubFallbackEngine(ready: false)

        let router = RoutingEngine(fallback: fallback, configStore: configStore, keyStore: keys, transport: transport, now: { self.today })
        #expect(await router.status() == .ready, "enabled HTTP scanner makes engine ready even when Apple Intelligence is off (Windows/Intel)")

        let scanned = try await router.brief(for: sampleThread(), account: account, today: today)
        #expect(scanned.label == .promo)
        #expect(scanned.importance == .low)

        let drafted = try await router.draft(for: sampleThread(), brief: nil, direction: "say sounds good on $480", voice: .sample, context: .none)
        #expect(drafted.contains("480"))
        #expect(fallback.briefCalls == 0)
        #expect(fallback.draftCalls == 0)
    }

    @Test func jevSystemOneCalibratedTriageAndBrokenWriterAlertWork() async throws {
        let health = AIConnectionHealth()
        let jevJSON = #"{"answers":{"needs_reply":{"probability":0.08},"is_noise":{"probability":0.94},"category":{"choice":"promo"},"importance":{"choice":"low"}}}"#
        let transport = StubAITransport { req in
            if req.url?.absoluteString.contains("systemone") == true {
                return (200, jevJSON)
            }
            return (401, #"{"error":{"message":"Invalid API key"}}"#)
        }
        let keys = InMemoryAIKeyStore(["jev": "jv_live_test", "groq": "bad-key"])
        var cfg = AIRoutingConfig()
        if let j = cfg.connections.firstIndex(where: { $0.kind == .jev }) { cfg.connections[j].enabled = true }
        if let g = cfg.connections.firstIndex(where: { $0.kind == .groq }) { cfg.connections[g].enabled = true }
        cfg.scanner = .connection("jev")
        cfg.writer = .connection("groq")
        let fallback = StubFallbackEngine(ready: true)

        let router = RoutingEngine(fallback: fallback, configStore: AIConfigStore(initial: cfg), keyStore: keys, transport: transport, health: health, now: { self.today })
        // Confident noise from Jev folds immediately with 0 fallback generative calls!
        let brief = try await router.brief(for: sampleThread(body: "50% off limited time sale!"), account: account, today: today)
        #expect(brief.kind == .fyi)
        #expect(brief.label == .promo)
        #expect(brief.importance == .low)
        #expect((brief.noiseConfidence ?? 0) >= 0.90)
        #expect(fallback.briefCalls == 0, "confident Jev noise must skip generative LLM")

        // Broken explicitly selected Groq writer surfaces clear error and records health alert instead of silently falling back!
        await #expect(throws: MailError.self) {
            _ = try await router.draft(for: sampleThread(), brief: nil, direction: "yes", voice: .sample, context: .none)
        }
        #expect(fallback.draftCalls == 0, "broken explicit API writer must not silently fall back")
        #expect(health.state(for: "groq")?.isBroken == true)
        #expect(health.activeAlert?.providerName == "Groq (Fast Free)")
    }

    @Test func geminiWorksWithGoogleOAuthBearerTokenAndRefreshesOn401() async throws {
        let transport = StubAITransport { req in
            let auth = req.value(forHTTPHeaderField: "Authorization") ?? ""
            #expect(req.value(forHTTPHeaderField: "x-goog-api-key") == nil, "OAuth requests must not mix API key header")
            if auth == "Bearer stale-token" {
                return (401, #"{"error":{"message":"Invalid Credentials"}}"#)
            }
            #expect(auth == "Bearer fresh-token")
            return (200, #"{"candidates":[{"content":{"parts":[{"text":"OK"}]}}]}"#)
        }
        let oauth = GeminiOAuthSession(
            signedInEmail: { "ethan@gmail.com" },
            accessToken: { "stale-token" },
            refreshToken: { failed in
                #expect(failed == "stale-token")
                return "fresh-token"
            }
        )
        let conn = AIConnection(kind: .gemini, enabled: true)
        let engine = HTTPBriefEngine(connection: conn, apiKey: { nil }, geminiOAuth: oauth, transport: transport, now: { self.today })

        #expect(await engine.status() == .ready, "Gemini OAuth sign-in must be ready without an API key")
        let result = try await engine.testConnection()
        #expect(result.reply == "OK")
        #expect(transport.requests.count == 2)
    }

    @Test func allProviderPresetsExposeValidDefaultsAndWireProtocols() async throws {
        for kind in AIProviderKind.allCases {
            let conn = AIConnection(kind: kind, enabled: true)
            #expect(AIConnection.validatedBaseURL(conn.effectiveBaseURL) != nil, "\(kind.rawValue) default URL must pass validation")
            #expect(!conn.scannerModel.isEmpty)
            #expect(!conn.writerModel.isEmpty)
            #expect(!kind.suggestedModels.isEmpty)
        }
        #expect(AIProviderKind.jev.supportsWriting == false)
        #expect(AIProviderKind.ollama.requiresAPIKey == false)
        #expect(AIProviderKind.customOpenAI.requiresAPIKey == false)
        #expect(AIProviderKind.groq.requiresAPIKey == true)
        #expect(AIProviderKind.openRouter.requiresAPIKey == true)

        // OpenRouter sets X-Title and Bearer key; Groq & Custom OpenAI (e.g. LM Studio) send OpenAI chat completions.
        let transport = StubAITransport { _ in
            (200, #"{"choices":[{"message":{"content":"OK"}}]}"#)
        }
        let health = AIConnectionHealth()

        let openRouter = HTTPBriefEngine(
            connection: AIConnection(kind: .openRouter, enabled: true),
            apiKey: { "or-key" },
            transport: transport,
            health: health
        )
        _ = try await openRouter.testConnection()
        let orReq = try #require(transport.requests.last)
        #expect(orReq.url?.absoluteString == "https://openrouter.ai/api/v1/chat/completions")
        #expect(orReq.value(forHTTPHeaderField: "Authorization") == "Bearer or-key")
        #expect(orReq.value(forHTTPHeaderField: "X-Title") == "Woozy Mail")

        let groq = HTTPBriefEngine(
            connection: AIConnection(kind: .groq, enabled: true),
            apiKey: { "gsk-free" },
            transport: transport,
            health: health
        )
        _ = try await groq.testConnection()
        let groqReq = try #require(transport.requests.last)
        #expect(groqReq.url?.absoluteString == "https://api.groq.com/openai/v1/chat/completions")
        #expect(groqReq.value(forHTTPHeaderField: "Authorization") == "Bearer gsk-free")

        let lmStudio = HTTPBriefEngine(
            connection: AIConnection(kind: .customOpenAI, baseURL: "http://127.0.0.1:1234/v1/", scannerModel: "qwen3-8b", enabled: true),
            apiKey: { nil },
            transport: transport,
            health: health
        )
        #expect(await lmStudio.status() == .ready, "Custom localhost LM Studio should be ready without an API key")
        _ = try await lmStudio.testConnection()
        let lmReq = try #require(transport.requests.last)
        #expect(lmReq.url?.absoluteString == "http://127.0.0.1:1234/v1/chat/completions")
        #expect(lmReq.value(forHTTPHeaderField: "Authorization") == nil)
    }

    @Test func routingAutomaticWindowsFallbackSkipsSorterOnlyJevForWritingAndRespectsHistoryToggle() async throws {
        let transport = StubAITransport { req in
            if req.url?.absoluteString.contains("systemone") == true {
                return (200, #"{"answers":{"needs_reply":{"probability":0.91},"is_noise":{"probability":0.05},"category":{"choice":"finance"},"importance":{"choice":"high"}}}"#)
            }
            return (200, #"{"choices":[{"message":{"content":"Hi Priya,\n\nApproved on the $480 reprint.\n\nCheers,\nAlex"}}]}"#)
        }
        let keys = InMemoryAIKeyStore(["jev": "jv_key", "openai": "oa_key"])
        var cfg = AIRoutingConfig()
        // Jev appears before OpenAI in defaultConnections; automatic writing must skip Jev and pick OpenAI.
        if let j = cfg.connections.firstIndex(where: { $0.kind == .jev }) { cfg.connections[j].enabled = true }
        if let o = cfg.connections.firstIndex(where: { $0.kind == .openAI }) { cfg.connections[o].enabled = true }
        cfg.scanner = .connection("jev")
        cfg.writer = .automatic
        cfg.includeCrossThreadContext = false

        let unavailableLocal = StubFallbackEngine(ready: false)
        let health = AIConnectionHealth()
        let router = RoutingEngine(
            fallback: unavailableLocal,
            configStore: AIConfigStore(initial: cfg),
            keyStore: keys,
            transport: transport,
            health: health,
            now: { self.today }
        )

        let ctx = DraftContext(
            facts: ["Budget is $480"],
            history: ["[2026-12-01] Secret prior history that must be stripped when toggle is off"],
            voiceSamples: ["Sounds good, go ahead."]
        )
        let reply = try await router.draft(for: sampleThread(), brief: nil, direction: "approve $480", voice: .sample, context: ctx)
        #expect(reply.contains("480"))
        let draftReq = try #require(transport.requests.last)
        #expect(draftReq.url?.absoluteString.contains("api.openai.com") == true)
        let body = String(decoding: draftReq.httpBody ?? Data(), as: UTF8.self)
        #expect(body.contains("Budget is $480"))
        #expect(!body.contains("Secret prior history"))

        let adjusted = try await router.adjust(draft: reply, instruction: "keep $480 short", for: sampleThread(), voice: .sample)
        #expect(adjusted.contains("480"))

        let composed = try await router.compose(to: "Priya", subject: "Menu reprint $480", direction: "approve $480 reprint", known: true, voice: .sample)
        #expect(composed.contains("480"))
    }

    @Test func jevHighImportanceEnrichesWithFallbackAndPreservesCalibratedMetadata() async throws {
        let transport = StubAITransport { _ in
            (200, #"{"answers":{"needs_reply":{"probability":0.88},"is_noise":{"probability":0.06},"category":{"choice":"finance"},"importance":{"choice":"high"}}}"#)
        }
        let keys = InMemoryAIKeyStore(["jev": "jv_key"])
        var cfg = AIRoutingConfig()
        if let j = cfg.connections.firstIndex(where: { $0.kind == .jev }) { cfg.connections[j].enabled = true }
        cfg.scanner = .connection("jev")

        let fallback = StubFallbackEngine(ready: true)
        let router = RoutingEngine(
            fallback: fallback,
            configStore: AIConfigStore(initial: cfg),
            keyStore: keys,
            transport: transport,
            health: AIConnectionHealth(),
            now: { self.today }
        )

        let brief = try await router.brief(for: sampleThread(), account: account, today: today)
        #expect(fallback.briefCalls == 1, "high-importance human mail from Jev should enrich with fallback prose")
        #expect(brief.ask == "Fallback brief")
        #expect(brief.label == .finance)
        #expect(brief.importance == .high)
        #expect((brief.needsReplyConfidence ?? 0) >= 0.85)
        #expect((brief.noiseConfidence ?? 1) <= 0.10)
    }

    @Test func healthAlertsTrackFallbackRecoveryTruncationAndExplicitAdjustComposeFailures() async throws {
        let health = AIConnectionHealth()
        let longError = "Line 1\nLine 2\r" + String(repeating: "x", count: 220)
        health.recordFailure(id: "Groq", providerName: "Groq (Fast Free)", message: longError, fellBackToOnDevice: true)

        let broken = try #require(health.state(for: "groq"))
        #expect(broken.isBroken)
        let msg = try #require(broken.message)
        #expect(!msg.contains("\n") && !msg.contains("\r"))
        #expect(msg.count <= 180)
        #expect(msg.hasSuffix("…"))
        #expect(health.activeAlert?.summary.contains("used the smaller on-device model instead") == true)

        // Recording success for a different provider must not clear Groq's active alert.
        health.recordSuccess(id: "openai", providerName: "OpenAI", latencyMs: 140)
        #expect(health.activeAlert?.providerName == "Groq (Fast Free)")
        #expect(health.state(for: "openai")?.isBroken == false)

        // Recording success for Groq clears its alert.
        health.recordSuccess(id: "groq", providerName: "Groq (Fast Free)", latencyMs: 95)
        #expect(health.activeAlert == nil)

        // Scanner failure with ready fallback records fellBackToOnDevice = true and still returns fallback brief.
        let failingTransport = StubAITransport { _ in (401, #"{"error":{"message":"Bad key"}}"#) }
        var cfg = AIRoutingConfig()
        if let g = cfg.connections.firstIndex(where: { $0.kind == .groq }) { cfg.connections[g].enabled = true }
        cfg.scanner = .connection("groq")
        cfg.writer = .connection("groq")
        let fallback = StubFallbackEngine(ready: true)
        let router = RoutingEngine(
            fallback: fallback,
            configStore: AIConfigStore(initial: cfg),
            keyStore: InMemoryAIKeyStore(["groq": "bad"]),
            transport: failingTransport,
            health: health,
            now: { self.today }
        )

        let brief = try await router.brief(for: sampleThread(), account: account, today: today)
        #expect(brief.ask == "Fallback brief")
        #expect(health.activeAlert?.fellBackToOnDevice == true)

        // Explicit writer failures in adjust & compose must record fellBackToOnDevice = false without falling back.
        await #expect(throws: MailError.self) {
            _ = try await router.adjust(draft: "Hi Priya, yes.", instruction: "shorter", for: sampleThread(), voice: .sample)
        }
        #expect(fallback.draftCalls == 0)
        #expect(health.activeAlert?.fellBackToOnDevice == false)

        health.dismissAlert()
        #expect(health.activeAlert == nil)

        await #expect(throws: MailError.self) {
            _ = try await router.compose(to: "Priya", subject: "Hi", direction: "say hi", known: true, voice: .sample)
        }
        #expect(fallback.draftCalls == 0)
        #expect(health.activeAlert?.providerName == "Groq (Fast Free)")
        health.clear(id: "groq")
        #expect(health.state(for: "groq") == nil)
    }

    @Test func jevResponseParserHandlesIntegersAndRejectsBooleansPortably() throws {
        // Integers 0 / 1 in JSON must parse cleanly as 0.0 / 1.0 (important on swift-corelibs-foundation).
        let intPayload = Data(#"{"answers":{"needs_reply":1,"is_noise":0,"category":{"probabilities":{"finance":1,"promo":0}},"importance":{"choice":"high"}}}"#.utf8)
        let parsedInt = try HTTPBriefEngine.parseJevResponse(intPayload)
        #expect(parsedInt.needsReplyProb == 1.0)
        #expect(parsedInt.noiseProb == 0.0)
        #expect(parsedInt.label == .finance)
        #expect(parsedInt.importance == .high)

        // Booleans true / false must NEVER be coerced into 1.0 / 0.0 probabilities (Windows NSNumber/Bool trap).
        let boolPayload = Data(#"{"answers":{"needs_reply":true,"is_noise":false,"category":{"choice":"updates"},"importance":{"choice":"normal"}}}"#.utf8)
        let parsedBool = try HTTPBriefEngine.parseJevResponse(boolPayload)
        #expect(parsedBool.needsReplyProb == 0.5)
        #expect(parsedBool.noiseProb == 0.5)

        // Direct jsonNumber verification against NSNumber booleans vs numbers.
        #expect(HTTPBriefEngine.jsonNumber(NSNumber(value: true)) == nil)
        #expect(HTTPBriefEngine.jsonNumber(NSNumber(value: false)) == nil)
        #expect(HTTPBriefEngine.jsonNumber(NSNumber(value: 1)) == 1.0)
        #expect(HTTPBriefEngine.jsonNumber(NSNumber(value: 0)) == 0.0)
        #expect(HTTPBriefEngine.jsonNumber(0.75) == 0.75)
    }

    @Test func secureAIHTTPTransportRedirectGuardBlocksCrossOriginAndDowngrades() {
        let orig = URL(string: "https://api.openai.com/v1/chat/completions")!
        #expect(SecureAIHTTPTransport.shouldAllowRedirect(from: orig, to: URL(string: "https://api.openai.com/v2/chat/completions")))
        #expect(!SecureAIHTTPTransport.shouldAllowRedirect(from: orig, to: URL(string: "https://evil.example/v1/chat/completions")))
        #expect(!SecureAIHTTPTransport.shouldAllowRedirect(from: orig, to: URL(string: "http://api.openai.com/v1/chat/completions")))
        #expect(!SecureAIHTTPTransport.shouldAllowRedirect(from: orig, to: URL(string: "https://api.openai.com:8443/v1/chat/completions")))
        #expect(!SecureAIHTTPTransport.shouldAllowRedirect(from: orig, to: nil))
    }

    @Test func windowsAICredentialChunkingHandlesShortLongManifestPrefixAndCleanup() throws {
        var vault: [String: [UInt8]] = [:]
        let base = AICredentialChunking.targetName(service: "Woozy Mail AI", connectionID: "OpenAI")
        #expect(base == "Woozy Mail AI:openai")

        let readEntry: (String) throws -> [UInt8]? = { vault[$0] }
        let writeEntry: (String, [UInt8]) throws -> Void = { vault[$0] = $1 }
        let deleteEntry: (String) throws -> Bool = { vault.removeValue(forKey: $0) != nil }

        // Short key stores in a single entry and trims whitespace.
        try AICredentialChunking.write(key: "  sk-short-123  \n", baseTarget: base, writeEntry: writeEntry, deleteEntry: deleteEntry)
        #expect(vault.keys.sorted() == [base])
        #expect(try AICredentialChunking.read(baseTarget: base, readEntry: readEntry) == "sk-short-123")

        // Key starting with manifest prefix "WZM1:" is safely chunked instead of colliding with manifest format.
        try AICredentialChunking.write(key: "WZM1:literal-api-key", baseTarget: base, writeEntry: writeEntry, deleteEntry: deleteEntry)
        #expect(vault.keys.contains("\(base)#1"))
        #expect(try AICredentialChunking.read(baseTarget: base, readEntry: readEntry) == "WZM1:literal-api-key")

        // Long proxy bearer JWT (> 2560 bytes) chunks across 3 entries and round-trips identically.
        let longJWT = String(repeating: "aB3-", count: 1_200) // 4800 bytes -> 3 chunks
        try AICredentialChunking.write(key: longJWT, baseTarget: base, writeEntry: writeEntry, deleteEntry: deleteEntry)
        #expect(vault.keys.contains("\(base)#1"))
        #expect(vault.keys.contains("\(base)#2"))
        #expect(vault.keys.contains("\(base)#3"))
        #expect(try AICredentialChunking.read(baseTarget: base, readEntry: readEntry) == longJWT)

        // Shrinking back to a short key cleans up stale trailing chunks.
        try AICredentialChunking.write(key: "sk-tiny", baseTarget: base, writeEntry: writeEntry, deleteEntry: deleteEntry)
        #expect(vault.keys.sorted() == [base])
        #expect(try AICredentialChunking.read(baseTarget: base, readEntry: readEntry) == "sk-tiny")

        // Writing whitespace-only removes the credential completely.
        try AICredentialChunking.write(key: "   ", baseTarget: base, writeEntry: writeEntry, deleteEntry: deleteEntry)
        #expect(vault.isEmpty)
        #expect(try AICredentialChunking.read(baseTarget: base, readEntry: readEntry) == nil)

        // Damaged manifest and incomplete chunk set fail with redacted MailError.
        vault[base] = Array("WZM1:notanumber".utf8)
        #expect(throws: MailError.self) {
            _ = try AICredentialChunking.read(baseTarget: base, readEntry: readEntry)
        }
        vault[base] = Array("WZM1:2".utf8)
        vault["\(base)#1"] = Array("part1".utf8)
        #expect(throws: MailError.self) {
            _ = try AICredentialChunking.read(baseTarget: base, readEntry: readEntry)
        }

        // Oversized credential (> 16 * 2048 bytes) is rejected cleanly.
        let huge = String(repeating: "z", count: 40_000)
        #expect(throws: MailError.self) {
            try AICredentialChunking.write(key: huge, baseTarget: base, writeEntry: writeEntry, deleteEntry: deleteEntry)
        }
    }

    @Test func inMemoryKeyStoreTrimsWhitespaceAndNormalizesCase() throws {
        let store = InMemoryAIKeyStore(["OpenAI": "  sk-init  "])
        #expect(try store.apiKey(for: "openai") == "sk-init")
        try store.setAPIKey("  sk-updated\n", for: "OPENAI")
        #expect(try store.apiKey(for: "OpenAI") == "sk-updated")
        try store.setAPIKey("   ", for: "openai")
        #expect(try store.apiKey(for: "openai") == nil)
    }

    @Test func preferredEngineWindowsStatusSurfacesActionableStates() {
        #expect(PreferredEngine.resolveWindowsStatus(local: .ready, claude: .missing) == .ready)
        #expect(PreferredEngine.resolveWindowsStatus(local: .missing, claude: .ready) == .ready)
        #expect(PreferredEngine.resolveWindowsStatus(local: .missing, claude: .signedOut(fix: "codex login")) == .signedOut(fix: "codex login"))
        #expect(PreferredEngine.resolveWindowsStatus(local: .missing, claude: .failing(message: "broken")) == .failing(message: "broken"))
        #expect(PreferredEngine.resolveWindowsStatus(local: .missing, claude: .missing) == .missing)
        #expect(PreferredEngine.resolveWindowsStatus(local: .failing(message: "ollama down"), claude: .missing) == .failing(message: "ollama down"))
    }

    @Test func testConnectionSurfacesActionableErrorsAndSupportsReasoningAndFallbackModels() async throws {
        // LLM-01: Network error in testConnection surfaces real diagnostic message (never opaque RetryableHTTPError error 1).
        let offlineTransport = StubAITransport { _ in throw URLError(.cannotConnectToHost) }
        let health = AIConnectionHealth()
        let ollama = HTTPBriefEngine(
            connection: AIConnection(kind: .ollama, baseURL: "http://127.0.0.1:11434", enabled: true),
            apiKey: { nil },
            transport: offlineTransport,
            health: health
        )
        do {
            _ = try await ollama.testConnection(recordHealth: false)
            Issue.record("Expected MailError")
        } catch let err as MailError {
            #expect(err.localizedDescription.contains("Could not reach Ollama"))
            #expect(!err.localizedDescription.contains("RetryableHTTPError"))
        }
        #expect(health.activeAlert == nil, "speculative test with recordHealth: false must not pollute global alert")
        #expect(offlineTransport.requests.first?.url?.absoluteString == "http://127.0.0.1:11434/v1/chat/completions", "bare Ollama URL must normalize to /v1")

        // LLM-02: Gemini 2.5 Flash testConnection disables thinking and filters out thought:true parts.
        let geminiTransport = StubAITransport { _ in
            (200, #"{"candidates":[{"content":{"parts":[{"text":"internal reasoning","thought":true},{"text":"OK"}]}}]}"#)
        }
        let gemini = HTTPBriefEngine(
            connection: AIConnection(kind: .gemini, scannerModel: "models/gemini-2.5-flash", enabled: true),
            apiKey: { "gem-key" },
            transport: geminiTransport,
            health: health
        )
        let gemRes = try await gemini.testConnection(recordHealth: false)
        #expect(gemRes.reply == "OK")
        let gemReq = try #require(geminiTransport.requests.first)
        #expect(gemReq.url?.absoluteString.contains("/models/gemini-2.5-flash:generateContent") == true)
        let gemBody = String(decoding: gemReq.httpBody ?? Data(), as: UTF8.self)
        #expect(gemBody.contains("thinkingBudget"))
        #expect(gemBody.contains("256"))

        // LLM-03: OpenAI reasoning model (o3-mini) uses max_completion_tokens and omits temperature.
        let reasoningTransport = StubAITransport { _ in
            (200, #"{"choices":[{"message":{"content":"<think>thinking</think>OK"}}]}"#)
        }
        let o3 = HTTPBriefEngine(
            connection: AIConnection(kind: .openAI, scannerModel: "o3-mini", enabled: true),
            apiKey: { "sk-test" },
            transport: reasoningTransport,
            health: health
        )
        let o3Res = try await o3.testConnection(recordHealth: false)
        #expect(o3Res.reply == "OK")
        let o3Body = try #require(try JSONSerialization.jsonObject(with: reasoningTransport.requests.first!.httpBody!) as? [String: Any])
        #expect(o3Body["max_completion_tokens"] as? Int == 256)
        #expect(o3Body["max_tokens"] == nil)
        #expect(o3Body["temperature"] == nil)

        // LLM-03: LM Studio HTTP 400 on response_format: json_object falls back automatically without response_format.
        let lmTransport = StubAITransport { req in
            let body = String(decoding: req.httpBody ?? Data(), as: UTF8.self)
            if body.contains("json_object") {
                return (400, #"{"error":{"message":"'response_format.type' must be 'json_schema' or 'text'"}}"#)
            }
            let briefJSON = #"{"kind":"fyi","ask":"Test update","want":"Nothing to reply to.","task":{"title":"Check update","project":null,"priority":"low"}}"#
            let escaped = briefJSON.replacingOccurrences(of: "\"", with: "\\\"")
            return (200, #"{"choices":[{"message":{"content":"\#(escaped)"}}]}"#)
        }
        let lm = HTTPBriefEngine(
            connection: AIConnection(id: "lm-studio", kind: .customOpenAI, baseURL: "http://127.0.0.1:1234", scannerModel: "local-model", enabled: true),
            apiKey: { nil },
            transport: lmTransport,
            health: health
        )
        let lmBrief = try await lm.brief(for: sampleThread(), account: account, today: today)
        #expect(lmBrief.ask == "Test update")
        #expect(lmTransport.requests.count == 2, "should retry once without response_format")
        // Second call remembers incompatibility and sends zero response_format on first attempt.
        _ = try await lm.brief(for: sampleThread(), account: account, today: today)
        #expect(lmTransport.requests.count == 3)

        // Unrelated HTTP 400 (context length exceeded) must NOT strip response_format or issue a duplicate request.
        let ctxTransport = StubAITransport { _ in
            (400, #"{"error":{"message":"maximum context length exceeded"}}"#)
        }
        let oa = HTTPBriefEngine(
            connection: AIConnection(kind: .openAI, enabled: true),
            apiKey: { "sk-test" },
            transport: ctxTransport,
            health: health
        )
        await #expect(throws: MailError.self) {
            _ = try await oa.brief(for: sampleThread(), account: account, today: today)
        }
        #expect(ctxTransport.requests.count == 1, "unrelated 400 must not retry without response_format")
    }

    @Test func urlValidationSecretScrubbingHealthClearAndAnthropic529RetryWork() async throws {
        // LLM-06: Reject embedded credentials, query strings, fragments, and wildcard bind addresses.
        #expect(AIConnection.validatedBaseURL("https://user:pass@api.openai.com/v1") == nil)
        #expect(AIConnection.validatedBaseURL("https://api.openai.com/v1?api_key=sk-123") == nil)
        #expect(AIConnection.validatedBaseURL("https://api.openai.com/v1#frag") == nil)
        #expect(AIConnection.validatedBaseURL("http://0.0.0.0:11434/v1") == nil)

        // LLM-12: Log.scrub and AIConnectionHealth redact API keys & Bearer tokens echoed in errors.
        let leaked = "Incorrect API key provided: sk-proj-abc1234567890xyz and Bearer eyJhbGciOiJIUzI1NiJ9"
        let scrubbedLog = Log.scrub(leaked)
        #expect(!scrubbedLog.contains("sk-proj-abc"))
        #expect(!scrubbedLog.contains("eyJhbGci"))

        let health = AIConnectionHealth()
        health.recordFailure(id: "openai", providerName: "OpenAI", message: leaked)
        #expect(health.activeAlert?.connectionID == "openai")
        #expect(health.activeAlert?.detail.contains("sk-proj-abc") == false)
        // LLM-08 & AI-09: clear(id:) removes both states[id] AND matching activeAlert.
        health.clear(id: "openai")
        #expect(health.state(for: "openai") == nil)
        #expect(health.activeAlert == nil)

        // LLM-10: Anthropic HTTP 529 overloaded retries and succeeds, and Ollama string error is extracted cleanly.
        final class CounterBox: @unchecked Sendable {
            private let lock = NSLock()
            private var value = 0
            func next() -> Int { lock.withLock { value += 1; return value } }
        }
        let counter = CounterBox()
        let retryTransport = StubAITransport { _ in
            let n = counter.next()
            if n == 1 {
                return (529, #"{"error":{"type":"overloaded_error","message":"Overloaded"}}"#)
            }
            return (200, #"{"content":[{"type":"text","text":"Hi Priya,\n\nApproved on the $480 reprint.\n\nCheers,\nAlex"}]}"#)
        }
        let anthropic = HTTPBriefEngine(
            connection: AIConnection(kind: .anthropic, enabled: true),
            apiKey: { "sk-ant-test" },
            transport: retryTransport,
            retryDelay: .milliseconds(1),
            health: health
        )
        let reply = try await anthropic.draft(for: sampleThread(), brief: nil, direction: "approve $480", voice: .sample)
        #expect(reply.contains("480"))
        #expect(retryTransport.requests.count == 2)

        // Ollama string error format {"error": "model 'foo' not found"} is surfaced verbatim.
        let ollamaErrTransport = StubAITransport { _ in
            (404, #"{"error":"model 'foo:latest' not found"}"#)
        }
        let ollama404 = HTTPBriefEngine(
            connection: AIConnection(kind: .ollama, scannerModel: "foo:latest", enabled: true),
            apiKey: { nil },
            transport: ollamaErrTransport,
            health: health
        )
        do {
            _ = try await ollama404.testConnection(recordHealth: false)
            Issue.record("Expected 404 MailError")
        } catch let err as MailError {
            #expect(err.localizedDescription.contains("model 'foo:latest' not found"))
        }
    }
}
