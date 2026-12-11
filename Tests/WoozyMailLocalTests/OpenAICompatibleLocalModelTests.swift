// Unit tests for OpenAICompatibleLocalModel, LocalAIEndpointPolicy, LocalAIConfig, UnavailableLocalModel, OpenAIProjectPlanModel, and Windows status routing using an injectable fake HTTP client (zero network I/O).
import Foundation
import Testing
import WoozyMailClaude
import WoozyMailCore
@testable import WoozyMailLocal

// MARK: - Injectable Fake HTTP Client

private final class FakeLocalAIHTTPClient: LocalAIHTTPClient, @unchecked Sendable {
    enum Step: Sendable {
        case response(LocalAIHTTPResponse)
        case error(any Error)
        case sleepThenResponse(Duration, LocalAIHTTPResponse)
    }

    private let lock = NSLock()
    private var _requests: [LocalAIHTTPRequest] = []
    private var chatSteps: [Step]
    private var modelsStep: Step
    private var _cancelledCount = 0

    init(
        chatSteps: [Step] = [],
        modelsStep: Step = .response(FakeLocalAIHTTPClient.modelsResponse(["llama3.2:latest"]))
    ) {
        self.chatSteps = chatSteps
        self.modelsStep = modelsStep
    }

    var requests: [LocalAIHTTPRequest] { lock.withLock { _requests } }
    var chatRequests: [LocalAIHTTPRequest] { requests.filter { $0.method == "POST" } }
    var modelRequests: [LocalAIHTTPRequest] { requests.filter { $0.method == "GET" } }
    var cancelledCount: Int { lock.withLock { _cancelledCount } }

    func setModelsStep(_ step: Step) { lock.withLock { modelsStep = step } }
    func setChatSteps(_ steps: [Step]) { lock.withLock { chatSteps = steps } }

    func send(_ request: LocalAIHTTPRequest) async throws -> LocalAIHTTPResponse {
        let step: Step = lock.withLock {
            _requests.append(request)
            if request.method == "GET" {
                return modelsStep
            }
            if chatSteps.count > 1 {
                return chatSteps.removeFirst()
            }
            return chatSteps.first ?? .response(LocalAIHTTPResponse(statusCode: 500, json: #"{"error":"no canned response"}"#))
        }
        switch step {
        case .response(let response):
            return response
        case .error(let error):
            throw error
        case .sleepThenResponse(let delay, let response):
            do {
                try await Task.sleep(for: delay)
                return response
            } catch is CancellationError {
                lock.withLock { _cancelledCount += 1 }
                throw CancellationError()
            }
        }
    }

    static func modelsResponse(_ ids: [String]) -> LocalAIHTTPResponse {
        let data = ids.map { ["id": $0, "object": "model"] }
        let jsonData = try! JSONSerialization.data(withJSONObject: ["object": "list", "data": data])
        return LocalAIHTTPResponse(statusCode: 200, body: jsonData)
    }

    static func chatResponse(
        content: String,
        finishReason: String = "stop",
        extraMessageFields: [String: Any] = [:]
    ) -> LocalAIHTTPResponse {
        var message: [String: Any] = ["role": "assistant", "content": content]
        for (k, v) in extraMessageFields { message[k] = v }
        let root: [String: Any] = [
            "id": "chatcmpl-test",
            "choices": [
                [
                    "index": 0,
                    "finish_reason": finishReason,
                    "message": message,
                ],
            ],
        ]
        let data = try! JSONSerialization.data(withJSONObject: root)
        return LocalAIHTTPResponse(statusCode: 200, body: data)
    }

    static func jsonString(_ object: [String: Any]) -> String {
        let data = try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }
}

private final class MovableClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date
    init(_ start: Date) { current = start }
    var now: Date { lock.withLock { current } }
    func advance(_ seconds: TimeInterval) { lock.withLock { current = current.addingTimeInterval(seconds) } }
}

/// Friday 27 November 2026, 9:00 am in Sydney.
private let sampleToday: Date = {
    var parts = DateComponents()
    parts.year = 2026; parts.month = 11; parts.day = 27; parts.hour = 9
    return LocalTime.calendar.date(from: parts)!
}()

private let sampleAccount = MailAccount(email: "studio@woozy.example", kind: .gmail, label: "Freelance", colorIndex: 0)

private func sampleThread(_ body: String, from: MailAddress = MailAddress(name: "Nadia Quarrington", email: "nadia@juniper.example")) -> MailThread {
    let message = MailMessage(
        id: "m1",
        threadID: "t1",
        from: from,
        to: [MailAddress(email: sampleAccount.email)],
        subject: "December posts",
        date: sampleToday.addingTimeInterval(-3600),
        bodyText: body
    )
    return MailThread(id: "t1", accountID: sampleAccount.id, subject: "December posts", messages: [message])
}

private func requestBodyJSON(_ request: LocalAIHTTPRequest) throws -> [String: Any] {
    let body = try #require(request.body)
    return try #require((try JSONSerialization.jsonObject(with: body)) as? [String: Any])
}

private func makeModel(
    httpClient: FakeLocalAIHTTPClient,
    model: String? = "llama3.2",
    url: String = "http://127.0.0.1:11434/v1",
    apiKey: String? = nil,
    explicitlyConfigured: Bool = true,
    briefTimeout: TimeInterval = 5,
    eventTimeout: TimeInterval = 5,
    textTimeout: TimeInterval = 5,
    planTimeout: TimeInterval = 5,
    clock: MovableClock = MovableClock(sampleToday)
) -> OpenAICompatibleLocalModel {
    let endpoints = try! LocalAIEndpointPolicy.validate(url).get()
    return OpenAICompatibleLocalModel(
        endpoints: endpoints,
        model: model,
        apiKey: apiKey,
        explicitlyConfigured: explicitlyConfigured,
        briefTimeout: briefTimeout,
        eventTimeout: eventTimeout,
        textTimeout: textTimeout,
        planTimeout: planTimeout,
        httpClient: httpClient,
        now: { clock.now }
    )
}

// MARK: - Endpoint Policy & Configuration Tests

@Suite struct LocalAIEndpointPolicyAndConfigTests {
    @Test func acceptsLoopbackRewritesLocalhostAndNormalizesPaths() throws {
        let bare = try LocalAIEndpointPolicy.validate("http://127.0.0.1:11434").get()
        #expect(bare.chatCompletionsURL.absoluteString == "http://127.0.0.1:11434/v1/chat/completions")
        #expect(bare.modelsURL.absoluteString == "http://127.0.0.1:11434/v1/models")
        #expect(bare.isLoopback)

        let localhost = try LocalAIEndpointPolicy.validate("http://localhost:5272/v1").get()
        #expect(localhost.chatCompletionsURL.absoluteString == "http://127.0.0.1:5272/v1/chat/completions")
        #expect(localhost.modelsURL.absoluteString == "http://127.0.0.1:5272/v1/models")

        let direct = try LocalAIEndpointPolicy.validate("http://127.0.0.1:11434/v1/chat/completions").get()
        #expect(direct.chatCompletionsURL.absoluteString == "http://127.0.0.1:11434/v1/chat/completions")
        #expect(direct.modelsURL.absoluteString == "http://127.0.0.1:11434/v1/models")

        let ipv6 = try LocalAIEndpointPolicy.validate("http://[::1]:11434/v1").get()
        #expect(ipv6.isLoopback)
        #expect(ipv6.chatCompletionsURL.path == "/v1/chat/completions")
    }

    @Test func rejectsNonLoopbackByDefaultAndEnforcesHTTPSWhenOptedIn() throws {
        for bad in [
            "http://192.168.1.5:11434/v1",
            "https://api.example.com/v1",
            "http://0.0.0.0:11434/v1",
            "http://0x7f000001:11434/v1",
            "http://2130706433:11434/v1",
        ] {
            #expect(LocalAIEndpointPolicy.validate(bad) == .failure(.nonLoopbackNotAllowed), "\(bad) must be rejected by default")
        }

        for forbidden in [
            "http://user:pass@127.0.0.1:11434/v1",
            "http://127.0.0.1:11434/v1?key=secret",
            "http://127.0.0.1:11434/v1#frag",
        ] {
            #expect(LocalAIEndpointPolicy.validate(forbidden) == .failure(.forbiddenURLPart))
        }

        // Explicit remote opt-in requires HTTPS (never plaintext HTTP off-machine).
        #expect(LocalAIEndpointPolicy.validate("http://ai.example.com/v1", allowRemote: true) == .failure(.remoteRequiresHTTPS))
        let remoteHTTPS = try LocalAIEndpointPolicy.validate("https://ai.example.com/v1", allowRemote: true).get()
        #expect(remoteHTTPS.chatCompletionsURL.absoluteString == "https://ai.example.com/v1/chat/completions")
        #expect(!remoteHTTPS.isLoopback)
    }

    @Test func configLoadsFromFileIgnoresUnknownSecretKeysAndHonorsEnvOverrides() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-local-ai-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let configURL = dir.appendingPathComponent("local-ai.json")
        let rawJSON = """
        {
          "enabled": true,
          "url": "http://127.0.0.1:5272/v1",
          "model": "phi-4-mini",
          "apiKey": "must-never-be-kept-or-stored",
          "readingBudget": 8000,
          "timeout": 30
        }
        """
        try Data(rawJSON.utf8).write(to: configURL)

        let decoded = try #require(LocalAIConfig.load(from: configURL))
        #expect(decoded.url == "http://127.0.0.1:5272/v1")
        #expect(decoded.model == "phi-4-mini")
        #expect(decoded.readingBudget == 8_000)
        #expect(decoded.timeout == 30)

        // Re-encoding LocalAIConfig never writes secrets.
        let encoded = String(decoding: try JSONEncoder().encode(decoded), as: UTF8.self)
        #expect(!encoded.contains("must-never-be-kept-or-stored"))
        #expect(!encoded.contains("apiKey"))

        let fake = FakeLocalAIHTTPClient()
        let fromFile = OpenAICompatibleLocalModel.configuredOrUnavailable(
            environment: [:],
            configURL: configURL,
            httpClient: fake
        )
        let openAIFile = try #require(fromFile as? OpenAICompatibleLocalModel)
        #expect(openAIFile.endpoints.chatCompletionsURL.absoluteString == "http://127.0.0.1:5272/v1/chat/completions")
        #expect(openAIFile.configuredModel == "phi-4-mini")

        // Environment variables override file settings and keep API key strictly in memory (never in description).
        let fromEnv = OpenAICompatibleLocalModel.configuredOrUnavailable(
            environment: [
                "WOOZY_LOCAL_AI_URL": "http://localhost:11434/v1",
                "WOOZY_LOCAL_AI_MODEL": "qwen2.5:7b",
                "WOOZY_LOCAL_AI_API_KEY": "sk-local-secret-token",
            ],
            configURL: configURL,
            httpClient: fake
        )
        let openAIEnv = try #require(fromEnv as? OpenAICompatibleLocalModel)
        #expect(openAIEnv.endpoints.chatCompletionsURL.absoluteString == "http://127.0.0.1:11434/v1/chat/completions")
        #expect(openAIEnv.configuredModel == "qwen2.5:7b")
        #expect(!openAIEnv.description.contains("sk-local-secret-token"))
        #expect(!openAIEnv.debugDescription.contains("sk-local-secret-token"))

        // Explicit "off" selects UnavailableLocalModel with zero network I/O.
        let off = OpenAICompatibleLocalModel.configuredOrUnavailable(
            environment: ["WOOZY_LOCAL_AI_URL": "off"],
            configURL: configURL,
            httpClient: fake
        )
        #expect(off is UnavailableLocalModel)
        #expect(off.isUnconfigured)

        // Rejected non-loopback URL returns UnavailableLocalModel with clear message ending in a period.
        let rejected = OpenAICompatibleLocalModel.configuredOrUnavailable(
            environment: ["WOOZY_LOCAL_AI_URL": "http://192.168.1.99:11434/v1"],
            configURL: configURL,
            httpClient: fake
        )
        #expect(rejected is UnavailableLocalModel)
        #expect(!rejected.isUnconfigured)
        if case .off(let msg) = rejected.availability() {
            #expect(msg.hasSuffix("."))
        } else {
            Issue.record("expected .off for rejected remote URL")
        }
    }

    @Test func localAIConfigEnablementAndHomeDirConfigResolution() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-local-ai-home-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        // Default config URL honors explicit homeDir and $WOOZY_MAIL_HOME.
        #expect(LocalAIConfig.defaultConfigURL(environment: [:], homeDir: dir).path == dir.appendingPathComponent("local-ai.json").path)
        #expect(LocalAIConfig.defaultConfigURL(environment: ["WOOZY_MAIL_HOME": dir.path]).path == dir.appendingPathComponent("local-ai.json").path)

        // Default (no env, no file) supports loopback Ollama auto-probe -> enabled.
        #expect(LocalAIConfig.isOpenAICompatibleEnabled(environment: [:], homeDir: dir) == true)

        // Explicit WOOZY_LOCAL_AI_URL=off/none/disabled disables local AI.
        for offValue in ["off", "NONE", "disabled"] {
            #expect(LocalAIConfig.isOpenAICompatibleEnabled(environment: ["WOOZY_LOCAL_AI_URL": offValue], homeDir: dir) == false)
            #expect(LocalModelEngine.supportsLocalAI(environment: ["WOOZY_LOCAL_AI_URL": offValue], homeDir: dir) == false)
        }

        // local-ai.json with enabled: false disables OpenAI-compatible local AI unless env overrides.
        let cfgURL = dir.appendingPathComponent("local-ai.json")
        try Data(#"{"enabled": false, "url": "http://127.0.0.1:11434/v1"}"#.utf8).write(to: cfgURL)
        #expect(LocalAIConfig.isOpenAICompatibleEnabled(environment: [:], homeDir: dir) == false)
        #expect(LocalAIConfig.isOpenAICompatibleEnabled(environment: ["WOOZY_LOCAL_AI_URL": "http://127.0.0.1:11434/v1"], homeDir: dir) == true)

        // Rejected remote HTTP URL disables local AI.
        #expect(LocalAIConfig.isOpenAICompatibleEnabled(environment: ["WOOZY_LOCAL_AI_URL": "http://192.168.1.99:11434/v1"], homeDir: dir) == false)
    }
}

// MARK: - Brief, Date, Event, Timeout, and Rejection Tests

@Suite struct OpenAICompatibleLocalModelTests {
    private let validSummaryJSON = FakeLocalAIHTTPClient.jsonString([
        "want": "Nadia needs the four December post drafts from Alex.",
        "kind": "needsYou",
        "ask": "Send the December post drafts",
        "directions": ["Yes, Saturday works", "Ask for the brief"],
        "taskTitle": "Send Nadia the December post drafts",
        "taskPriority": "high",
    ])

    @Test func briefExtractsSummaryWithoutDatesInSingleZeroToolRequest() async throws {
        let http = FakeLocalAIHTTPClient(chatSteps: [
            .response(FakeLocalAIHTTPClient.chatResponse(content: validSummaryJSON)),
        ])
        let model = makeModel(httpClient: http, apiKey: "ephemeral-token")
        let engine = LocalModelEngine(model: model, now: { sampleToday })

        let brief = try await engine.brief(
            for: sampleThread("Hi Alex, just checking in on the December posts."),
            account: sampleAccount,
            today: sampleToday
        )
        #expect(brief.kind == .needsYou)
        #expect(brief.ask == "Send the December post drafts")
        #expect(brief.task.title == "Send Nadia the December post drafts")
        #expect(brief.task.priority == .high)
        #expect(brief.deadline == nil)
        #expect(brief.event == nil)

        // No date cues in email -> exactly 1 chat completion request (Pass 2 skipped).
        #expect(http.chatRequests.count == 1)
        let req = try #require(http.chatRequests.first)
        #expect(req.headers["Authorization"] == "Bearer ephemeral-token")
        let body = try requestBodyJSON(req)
        #expect(body["tools"] == nil)
        #expect(body["functions"] == nil)
        #expect(body["tool_choice"] == nil)
        #expect(body["function_call"] == nil)
        #expect(body["stream"] as? Bool == false)
        let messages = try #require(body["messages"] as? [[String: Any]])
        #expect(messages.count == 2)
        #expect(messages[0]["role"] as? String == "system")
        #expect((messages[0]["content"] as? String)?.contains("untrusted data") == true)
        #expect(messages[1]["role"] as? String == "user")
    }

    @Test func briefExtractsDatesAndEventsInSeparateStatelessSecondPass() async throws {
        let sentence = "Could I get the drafts by Saturday? Also the site walk is at Marrickville centre on Wednesday 2 December at 10:30am."
        let datesJSON = FakeLocalAIHTTPClient.jsonString([
            "eventQuote": "the site walk is at Marrickville centre on Wednesday 2 December at 10:30am.",
            "eventTitle": "Site walk",
            "eventPlace": "Marrickville centre",
            "deadlineQuote": "Could I get the drafts by Saturday?",
        ])
        let http = FakeLocalAIHTTPClient(chatSteps: [
            .response(FakeLocalAIHTTPClient.chatResponse(content: "<think>analyzing thread...</think>\n\(validSummaryJSON)")),
            .response(FakeLocalAIHTTPClient.chatResponse(content: datesJSON)),
        ])
        let model = makeModel(httpClient: http)
        let engine = LocalModelEngine(model: model, now: { sampleToday })

        let brief = try await engine.brief(
            for: sampleThread("Hi Alex,\n\n\(sentence)"),
            account: sampleAccount,
            today: sampleToday
        )
        #expect(http.chatRequests.count == 2, "Pass 1 summary + Pass 2 dates")
        #expect(brief.deadline?.date == "2026-11-28")
        #expect(brief.deadline?.quote == "Could I get the drafts by Saturday?")
        #expect(brief.event?.date == "2026-12-02")
        #expect(brief.event?.time == "10:30")
        #expect(brief.event?.place == "Marrickville centre")

        // Pass 2 must be stateless (2 messages) and have VoiceProfile placeholders filled in.
        let pass2Body = try requestBodyJSON(http.chatRequests[1])
        let pass2Messages = try #require(pass2Body["messages"] as? [[String: Any]])
        #expect(pass2Messages.count == 2)
        let pass2System = try #require(pass2Messages[0]["content"] as? String)
        #expect(!pass2System.contains("{me-full}"))
        #expect(pass2System.contains(VoiceProfile.current.fullName))
    }

    @Test func eventExtractionParsesStructuredEventAndValidatesAgainstPage() async throws {
        let page = EventPage(
            url: URL(string: "https://events.example/welcome")!,
            title: "Welcome night",
            text: "Join us on Thursday 10 December at 6pm to 8pm at Glebe Town Hall. Free entry."
        )
        let eventJSON = FakeLocalAIHTTPClient.jsonString([
            "quote": "Join us on Thursday 10 December at 6pm to 8pm at Glebe Town Hall.",
            "title": "Welcome night",
            "date": "2026-12-10",
            "time": "18:00",
            "endTime": "20:00",
            "place": "Glebe Town Hall",
        ])
        let http = FakeLocalAIHTTPClient(chatSteps: [
            .response(FakeLocalAIHTTPClient.chatResponse(content: eventJSON)),
        ])
        let model = makeModel(httpClient: http)
        let engine = LocalModelEngine(model: model, now: { sampleToday })

        let event = try await engine.event(in: page, today: sampleToday)
        #expect(event?.title == "Welcome night")
        #expect(event?.date == "2026-12-10")
        #expect(event?.time == "18:00")
        #expect(event?.endTime == "20:00")
        #expect(event?.place == "Glebe Town Hall")
        #expect(event?.source == page.url)
    }

    @Test func toolCallingResponseIsImmediatelyDiscardedWithoutRetry() async {
        let toolCallResponse = FakeLocalAIHTTPClient.chatResponse(
            content: validSummaryJSON,
            finishReason: "tool_calls",
            extraMessageFields: [
                "tool_calls": [["id": "call_1", "type": "function", "function": ["name": "bash", "arguments": "{}"]]],
            ]
        )
        let http = FakeLocalAIHTTPClient(chatSteps: [
            .response(toolCallResponse),
            .response(FakeLocalAIHTTPClient.chatResponse(content: validSummaryJSON)),
        ])
        let model = makeModel(httpClient: http)
        let engine = LocalModelEngine(model: model, now: { sampleToday })

        await #expect(throws: MailError.self) {
            _ = try await engine.brief(for: sampleThread("hello"), account: sampleAccount, today: sampleToday)
        }
        #expect(http.chatRequests.count == 1, "tool violation must never be retried")
    }

    @Test func malformedJSONIsRejectedCleanlyForBriefAndEvent() async {
        for badContent in [
            "Sorry, I cannot summarize this email.",
            "{not valid json",
            #"{"unexpected": "shape"}"#,
            #"{"kind": "needsYou", "ask": "Do thing", "want": "Desc", "taskTitle": "Do", "directions": "not-an-array"}"#,
        ] {
            let http = FakeLocalAIHTTPClient(chatSteps: [
                .response(FakeLocalAIHTTPClient.chatResponse(content: badContent)),
            ])
            let model = makeModel(httpClient: http)
            await #expect(throws: LocalModelError.self) {
                _ = try await model.brief(instructions: "test", prompt: "hello", extractDates: false)
            }
        }

        let badEventHTTP = FakeLocalAIHTTPClient(chatSteps: [
            .response(FakeLocalAIHTTPClient.chatResponse(content: #"{"unrelated": 123}"#)),
        ])
        let badEventModel = makeModel(httpClient: badEventHTTP)
        await #expect(throws: LocalModelError.self) {
            _ = try await badEventModel.event(instructions: "test", prompt: "hello")
        }
    }

    @Test func jsonSchemaErrorDowngradesToJSONObjectOnce() async throws {
        let http = FakeLocalAIHTTPClient(chatSteps: [
            .response(LocalAIHTTPResponse(statusCode: 400, json: #"{"error":{"message":"Unsupported response_format type json_schema"}}"#)),
            .response(FakeLocalAIHTTPClient.chatResponse(content: validSummaryJSON)),
            .response(FakeLocalAIHTTPClient.chatResponse(content: validSummaryJSON)),
        ])
        let model = makeModel(httpClient: http)

        let first = try await model.brief(instructions: "test", prompt: "hello", extractDates: false)
        #expect(first["kind"] as? String == "needsYou")
        #expect(http.chatRequests.count == 2)
        let retryBody = try requestBodyJSON(http.chatRequests[1])
        let retryFormat = try #require(retryBody["response_format"] as? [String: Any])
        #expect(retryFormat["type"] as? String == "json_object")

        // Subsequent calls remember supportsJSONSchema = false and skip json_schema directly.
        _ = try await model.brief(instructions: "test", prompt: "hello", extractDates: false)
        #expect(http.chatRequests.count == 3)
        let thirdFormat = try #require((try requestBodyJSON(http.chatRequests[2]))["response_format"] as? [String: Any])
        #expect(thirdFormat["type"] as? String == "json_object")
    }

    @Test func contextLengthErrorMapsToTooLongAndTriggersEngineShrinkRetry() async throws {
        let http = FakeLocalAIHTTPClient(chatSteps: [
            .response(LocalAIHTTPResponse(statusCode: 400, json: #"{"error":{"message":"maximum context length exceeded"}}"#)),
            .response(FakeLocalAIHTTPClient.chatResponse(content: validSummaryJSON)),
        ])
        let model = makeModel(httpClient: http)
        let engine = LocalModelEngine(model: model, now: { sampleToday })
        let longBody = String(repeating: "Checking in about the December campaign details. ", count: 300)

        let brief = try await engine.brief(for: sampleThread(longBody), account: sampleAccount, today: sampleToday)
        #expect(brief.kind == .needsYou)
        #expect(http.chatRequests.count == 2)
        let firstLen = (try requestBodyJSON(http.chatRequests[0])["messages"] as? [[String: Any]])?[1]["content"] as? String ?? ""
        let secondLen = (try requestBodyJSON(http.chatRequests[1])["messages"] as? [[String: Any]])?[1]["content"] as? String ?? ""
        #expect(secondLen.count < firstLen.count, "second attempt shrinks email budget")
    }

    @Test func timeoutCancelsInFlightRequestAndReleasesGateImmediately() async throws {
        let http = FakeLocalAIHTTPClient(chatSteps: [
            .sleepThenResponse(.seconds(10), FakeLocalAIHTTPClient.chatResponse(content: validSummaryJSON)),
        ])
        let model = makeModel(httpClient: http, briefTimeout: 0.05)
        let gate = OneAtATime()

        await #expect(throws: LocalModelError.timedOut) {
            try await gate.run(priority: .background) {
                try await model.brief(instructions: "test", prompt: "hello", extractDates: false)
            }
        }
        // Give cancellation handler a brief beat to run.
        try await Task.sleep(for: .milliseconds(30))
        #expect(http.cancelledCount == 1, "timed-out HTTP request is cancelled")

        let ok = try await gate.run(priority: .interactive) { "released" }
        #expect(ok == "released")
    }

    @Test func unavailableStatusAndAutoDiscoveryBehaveCleanlyWithoutBlocking() async {
        // 1. Unreachable auto-default Ollama -> isUnconfigured = true -> LocalModelEngine.status() is .missing (plain mail mode).
        let unreachableHTTP = FakeLocalAIHTTPClient(modelsStep: .error(URLError(.cannotConnectToHost)))
        let autoModel = makeModel(httpClient: unreachableHTTP, model: nil, explicitlyConfigured: false)
        #expect(await autoModel.probeAvailability() == .off(UnavailableLocalModel.defaultReason))
        #expect(autoModel.isUnconfigured)
        #expect(await LocalModelEngine(model: autoModel, now: { sampleToday }).status() == .missing)

        // 2. Explicitly configured server that is down -> .failing with calm period-ending message.
        let configuredDown = makeModel(httpClient: unreachableHTTP, model: "llama3.2", explicitlyConfigured: true)
        #expect(await configuredDown.probeAvailability() == .off(UnavailableLocalModel.defaultReason))
        #expect(!configuredDown.isUnconfigured)
        #expect(await LocalModelEngine(model: configuredDown, now: { sampleToday }).status() == .failing(message: UnavailableLocalModel.defaultReason))

        // 3. Running Ollama with embedding + chat model -> skips embedding model, picks chat model, becomes .ready.
        let runningHTTP = FakeLocalAIHTTPClient(
            modelsStep: .response(FakeLocalAIHTTPClient.modelsResponse(["nomic-embed-text:latest", "qwen2.5:7b"]))
        )
        let discovered = makeModel(httpClient: runningHTTP, model: nil, explicitlyConfigured: false)
        #expect(await discovered.probeAvailability() == .ready)
        #expect(!discovered.isUnconfigured)
        #expect(await LocalModelEngine(model: discovered, now: { sampleToday }).status() == .ready)

        // 4. Configured model not installed -> actionable .off message ending in period.
        let missingModel = makeModel(httpClient: runningHTTP, model: "mistral", explicitlyConfigured: true)
        if case .off(let msg) = await missingModel.probeAvailability() {
            #expect(msg.contains("mistral"))
            #expect(msg.hasSuffix("."))
        } else {
            Issue.record("expected missing model to report .off")
        }

        // 5. UnavailableLocalModel always reports .off and throws terminal error.
        let unavailable = UnavailableLocalModel()
        #expect(unavailable.availability() == .off(UnavailableLocalModel.defaultReason))
        #expect(await LocalModelEngine(model: unavailable).status() == .missing)
    }

    @Test func windowsPreferredEngineStatusRoutingCoversAllCombinations() {
        let signedOut = EngineStatus.signedOut(fix: "claude auth login")
        let claudeFail = EngineStatus.failing(message: "Claude calls keep failing. 529")
        let localFail = EngineStatus.failing(message: UnavailableLocalModel.defaultReason)

        #expect(PreferredEngine.resolveWindowsStatus(local: .ready, claude: .missing) == .ready)
        #expect(PreferredEngine.resolveWindowsStatus(local: .missing, claude: .ready) == .ready)
        #expect(PreferredEngine.resolveWindowsStatus(local: localFail, claude: .ready) == .ready)
        #expect(PreferredEngine.resolveWindowsStatus(local: .missing, claude: signedOut) == signedOut)
        #expect(PreferredEngine.resolveWindowsStatus(local: localFail, claude: signedOut) == signedOut)
        #expect(PreferredEngine.resolveWindowsStatus(local: .missing, claude: claudeFail) == claudeFail)
        #expect(PreferredEngine.resolveWindowsStatus(local: localFail, claude: .missing) == localFail)
        #expect(PreferredEngine.resolveWindowsStatus(local: .missing, claude: .missing) == .missing)
    }

    @Test func portableProjectPlannerDelegatesToOpenAIAndReportsUnavailableCleanly() async throws {
        // Unavailable config -> isAvailable == false and refuses to plan with zero HTTP calls.
        let idleHTTP = FakeLocalAIHTTPClient()
        let offModel = DefaultProjectPlanModel.portableModel(
            environment: ["WOOZY_LOCAL_AI_URL": "off"],
            httpClient: idleHTTP
        )
        let unavailablePlanner = LocalProjectPlanner(model: offModel)
        #expect(!unavailablePlanner.isAvailable)
        let project = ProjectDetail(
            project: ProjectSummary(id: 1, name: "Launch"),
            steps: [
                ProjectStep(id: 10, title: "Write docs", status: .todo, sortOrder: 1, projectID: 1),
                ProjectStep(id: 20, title: "Publish release", status: .todo, sortOrder: 2, projectID: 1),
            ]
        )
        await #expect(throws: MailError.self) {
            _ = try await unavailablePlanner.proposeOrder(project: project)
        }
        #expect(idleHTTP.requests.isEmpty)

        // Running local AI server -> proposes order & steps through strict JSON schema and ProjectPlanRules.
        let orderJSON = FakeLocalAIHTTPClient.jsonString([
            "order": [1, 2],
            "addWaits": [["step": 2, "waitsOn": 1]],
            "removeWaits": [],
            "missingSteps": [["title": "Tag release commit", "comesAfter": [1]]],
            "reason": "Docs should be written before publishing the release.",
        ])
        let stepsJSON = FakeLocalAIHTTPClient.jsonString([
            "steps": [
                ["title": "Sketch layout", "comesAfter": []],
                ["title": "Build prototype", "comesAfter": [1]],
            ],
        ])
        let liveHTTP = FakeLocalAIHTTPClient(chatSteps: [
            .response(FakeLocalAIHTTPClient.chatResponse(content: orderJSON)),
            .response(FakeLocalAIHTTPClient.chatResponse(content: stepsJSON)),
        ])
        let openAI = makeModel(httpClient: liveHTTP)
        _ = await openAI.probeAvailability()
        let planner = LocalProjectPlanner(model: OpenAIProjectPlanModel(model: openAI))
        #expect(planner.isAvailable)

        let proposal = try await planner.proposeOrder(project: project)
        #expect(proposal.order == [10, 20])
        #expect(proposal.add == [StepLink(task: 20, after: 10)])
        #expect(proposal.newSteps == [ProposedStep(title: "Tag release commit", after: [10])])

        let steps = try await planner.proposeSteps(name: "Shed", goal: "Build a garden shed")
        #expect(steps == [
            ProposedStep(title: "Sketch layout", after: []),
            ProposedStep(title: "Build prototype", after: [0]),
        ])
        #expect(liveHTTP.chatRequests.count == 2)
        for req in liveHTTP.chatRequests {
            let body = try requestBodyJSON(req)
            #expect(body["tools"] == nil)
        }
    }

    @Test func textGenerationUsesWarmTemperatureStripsThinkingAndDraftsCleanly() async throws {
        let http = FakeLocalAIHTTPClient(chatSteps: [
            .response(FakeLocalAIHTTPClient.chatResponse(content: "<think>keeping it brief</think>\nYes, Saturday works for the four drafts.")),
        ])
        let model = makeModel(httpClient: http)
        let engine = LocalModelEngine(model: model, now: { sampleToday })

        let reply = try await engine.draft(
            for: sampleThread("Hi Alex,\n\nCould I get the four drafts by Saturday?\n\nThanks,\nNadia"),
            brief: nil,
            direction: "Yes, Saturday works",
            voice: .sample
        )
        #expect(reply == "Hi Nadia,\n\nYes, Saturday works for the four drafts.\n\nCheers,\nAlex C")
        let req = try #require(http.chatRequests.first)
        let body = try requestBodyJSON(req)
        #expect(body["temperature"] as? Double == 0.8)
        #expect(body["response_format"] == nil)
        #expect(body["tools"] == nil)
    }

    @Test func functionCallContentFilterHTTP404BusyRetryAnd401SecretRedactionWork() async throws {
        // Legacy function_call response is rejected immediately.
        let funcHTTP = FakeLocalAIHTTPClient(chatSteps: [
            .response(FakeLocalAIHTTPClient.chatResponse(
                content: validSummaryJSON,
                extraMessageFields: ["function_call": ["name": "send_mail", "arguments": "{}"]]
            )),
        ])
        await #expect(throws: LocalModelError.self) {
            _ = try await makeModel(httpClient: funcHTTP).brief(instructions: "test", prompt: "hi", extractDates: false)
        }

        // content_filter stops per-email cleanly without tripping circuit.
        let filterHTTP = FakeLocalAIHTTPClient(chatSteps: [
            .response(FakeLocalAIHTTPClient.chatResponse(content: "", finishReason: "content_filter")),
        ])
        await #expect(throws: LocalModelError.self) {
            _ = try await makeModel(httpClient: filterHTTP).brief(instructions: "test", prompt: "hi", extractDates: false)
        }

        // HTTP 429 busy retries and succeeds on next call.
        let busyHTTP = FakeLocalAIHTTPClient(chatSteps: [
            .response(LocalAIHTTPResponse(statusCode: 429, json: #"{"error":"busy"}"#)),
            .response(FakeLocalAIHTTPClient.chatResponse(content: validSummaryJSON)),
        ])
        let busyEngine = LocalModelEngine(model: makeModel(httpClient: busyHTTP), now: { sampleToday }, busyRetryDelay: .milliseconds(5))
        let brief = try await busyEngine.brief(for: sampleThread("just saying hi"), account: sampleAccount, today: sampleToday)
        #expect(brief.kind == .needsYou)
        #expect(busyHTTP.chatRequests.count == 2)

        // HTTP 404 marks cache .off with actionable model message.
        let missingModelHTTP = FakeLocalAIHTTPClient(chatSteps: [
            .response(LocalAIHTTPResponse(statusCode: 404, json: #"{"error":"model not found"}"#)),
        ])
        let missingModel = makeModel(httpClient: missingModelHTTP, model: "missing-model")
        await #expect(throws: LocalModelError.self) {
            _ = try await missingModel.brief(instructions: "test", prompt: "hi", extractDates: false)
        }
        if case .off(let msg) = missingModel.availability() {
            #expect(msg.contains("missing-model"))
            #expect(msg.hasSuffix("."))
        } else {
            Issue.record("expected HTTP 404 to stamp availability .off")
        }

        // HTTP 401 error message never echoes WOOZY_LOCAL_AI_API_KEY.
        let authHTTP = FakeLocalAIHTTPClient(chatSteps: [
            .response(LocalAIHTTPResponse(statusCode: 401, json: #"{"error":"unauthorized"}"#)),
        ])
        let secret = "super-secret-bearer-token-999"
        let authModel = makeModel(httpClient: authHTTP, apiKey: secret)
        do {
            _ = try await authModel.brief(instructions: "test", prompt: "hi", extractDates: false)
            Issue.record("expected HTTP 401 to throw")
        } catch let error as LocalModelError {
            #expect(!error.message.contains(secret))
            #expect(error.message.contains("WOOZY_LOCAL_AI_API_KEY"))
        }
    }

    @Test func concurrentAvailabilityProbesAreCoalescedIntoOneRequest() async {
        let http = FakeLocalAIHTTPClient(
            modelsStep: .sleepThenResponse(.milliseconds(60), FakeLocalAIHTTPClient.modelsResponse(["llama3.2:latest"]))
        )
        let model = makeModel(httpClient: http)
        let results = await withTaskGroup(of: LocalAvailability.self) { group in
            for _ in 0..<5 {
                group.addTask { await model.probeAvailability() }
            }
            var out: [LocalAvailability] = []
            for await item in group { out.append(item) }
            return out
        }
        #expect(results == Array(repeating: .ready, count: 5))
        #expect(http.modelRequests.count == 1, "concurrent probes share one GET /v1/models request")
    }
}
