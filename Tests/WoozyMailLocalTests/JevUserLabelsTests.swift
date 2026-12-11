// Unit tests for Jev System 1 user-label noul questions, non-Jev LLM suggested_labels validation, and RoutingEngine preservation across fallback enrichment.
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import WoozyMailClaude
import WoozyMailCore
@testable import WoozyMailLocal

private final class CaptureAITransport: AIHTTPTransport, @unchecked Sendable {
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

private final class RecordingFallbackEngine: BriefEngine, @unchecked Sendable {
    private let lock = NSLock()
    var ready: Bool
    var briefCalls = 0
    var lastUserLabels: [MailLabel] = []
    var returnedSuggestedLabels: [SuggestedLabel]?

    init(ready: Bool = true, returnedSuggestedLabels: [SuggestedLabel]? = nil) {
        self.ready = ready
        self.returnedSuggestedLabels = returnedSuggestedLabels
    }

    func status() async -> EngineStatus { ready ? .ready : .failing(message: "unavailable") }

    func brief(for thread: MailThread, account: MailAccount, today: Date) async throws -> Brief {
        try await brief(for: thread, account: account, today: today, userLabels: [])
    }

    func brief(for thread: MailThread, account: MailAccount, today: Date, userLabels: [MailLabel]) async throws -> Brief {
        lock.withLock {
            briefCalls += 1
            lastUserLabels = userLabels
        }
        return Brief(
            threadKey: thread.key,
            messageID: thread.lastIncoming?.id ?? "m1",
            kind: .needsYou,
            ask: "Approve the $480 invoice",
            want: "Priya needs approval on the invoice by Friday.",
            deadline: BriefDeadline(date: "2026-12-18", quote: "by Friday"),
            task: SuggestedTask(title: "Approve Priya's invoice", priority: .high),
            label: .action,
            importance: .normal,
            suggestedLabels: returnedSuggestedLabels,
            generatedAt: today
        )
    }

    func draft(for thread: MailThread, brief: Brief?, direction: String, voice: VoiceProfile) async throws -> String { "Reply." }
    func draft(for thread: MailThread, brief: Brief?, direction: String, voice: VoiceProfile, context: DraftContext) async throws -> String { "Reply." }
}

@Suite struct JevUserLabelsTests {
    private let account = MailAccount(email: "alex@example.test", kind: .gmail, label: "Work", colorIndex: 0)
    private let today = Date(timeIntervalSince1970: 1_796_900_000)

    private func sampleThread(subject: String = "Receipt for cloud hosting", body: String = "Hi Alex, here is your $480 invoice. Can you approve it by Friday?") -> MailThread {
        let msg = MailMessage(
            id: "msg-1",
            threadID: "t-1",
            from: MailAddress(name: "Priya", email: "priya@example.test"),
            to: [MailAddress(name: "Alex", email: "alex@example.test")],
            subject: subject,
            date: today,
            bodyText: body,
            snippet: body,
            isFromMe: false
        )
        return MailThread(id: "t-1", accountID: account.id, subject: subject, messages: [msg])
    }

    @Test func jevRequestPayloadIncludesUserLabelNoulQuestionsWithRuleHints() async throws {
        let jevResponse = """
        {
          "answers": {
            "needs_reply": {"probability": 0.82},
            "is_noise": {"probability": 0.05},
            "category": {"choice": "finance"},
            "importance": {"choice": "high"},
            "user_label_0": {"probability": 0.93},
            "user_label_1": {"score": 0.64},
            "user_label_2": {"probability": 0.22}
          }
        }
        """
        let transport = CaptureAITransport { _ in (200, jevResponse) }
        let conn = AIConnection(kind: .jev, enabled: true)
        let engine = HTTPBriefEngine(connection: conn, apiKey: { "jv_test_key" }, transport: transport, now: { self.today })

        let userLabels = [
            // Must be filtered out by MailLabelAI.candidateLabels
            MailLabel(id: "TRASH", accountID: account.id, name: "Trash", autoApply: true),
            MailLabel(id: "INBOX", accountID: account.id, name: "Inbox", autoApply: true),
            // Plain label (sorted 3rd -> user_label_2)
            MailLabel(id: "Label_Clients", accountID: account.id, name: "Clients"),
            // Label with rule (sorted 2nd -> user_label_1)
            MailLabel(id: "Label_Tax", accountID: account.id, name: "Tax", aiRule: "Tax filings or deductions"),
            // Auto-apply label with rule (sorted 1st -> user_label_0)
            MailLabel(id: "Label_Receipts", accountID: account.id, name: "Receipts", autoApply: true, aiRule: "Invoices, receipts, or billing notices"),
        ]

        let brief = try await engine.brief(for: sampleThread(), account: account, today: today, userLabels: userLabels)

        // Inspect exact HTTP payload sent to Jev /v1/systemone.
        let req = try #require(transport.requests.first)
        let bodyData = try #require(req.httpBody)
        let body = try #require(try JSONSerialization.jsonObject(with: bodyData) as? [String: Any])
        let questions = try #require(body["questions"] as? [String: Any])

        let q0 = try #require(questions["user_label_0"] as? [String: Any])
        #expect(q0["type"] as? String == "noul")
        #expect(q0["instructions"] as? String == #"Does this email belong under the user's label "Receipts"? Rule: Invoices, receipts, or billing notices"#)

        let q1 = try #require(questions["user_label_1"] as? [String: Any])
        #expect(q1["type"] as? String == "noul")
        #expect(q1["instructions"] as? String == #"Does this email belong under the user's label "Tax"? Rule: Tax filings or deductions"#)

        let q2 = try #require(questions["user_label_2"] as? [String: Any])
        #expect(q2["type"] as? String == "noul")
        #expect(q2["instructions"] as? String == #"Does this email belong under the user's label "Clients"?"#)

        // Forbidden/system labels must never generate questions.
        #expect(questions["user_label_3"] == nil)

        // Parsed calibrated suggestions: 0.93 and 0.64 kept, 0.22 dropped (< 0.55).
        let suggested = try #require(brief.suggestedLabels)
        #expect(suggested.count == 2)
        #expect(suggested[0] == SuggestedLabel(labelID: "Label_Receipts", confidence: 0.93, autoApplied: false))
        #expect(suggested[1] == SuggestedLabel(labelID: "Label_Tax", confidence: 0.64, autoApplied: false))
    }

    @Test func jevParseResponseHandlesWindowsSafeNumbersBooleansAndCapsAtThree() throws {
        let candidates = [
            MailLabel(id: "Label_0", accountID: account.id, name: "Zero"),
            MailLabel(id: "Label_1", accountID: account.id, name: "One"),
            MailLabel(id: "Label_2", accountID: account.id, name: "Two"),
            MailLabel(id: "Label_3", accountID: account.id, name: "Three"),
            MailLabel(id: "Label_4", accountID: account.id, name: "Four"),
            MailLabel(id: "Label_5", accountID: account.id, name: "Five"),
            MailLabel(id: "TRASH", accountID: account.id, name: "Trash"),
        ]
        // Mix of integer 1, bool true (must be rejected!), flat float, yes/value dict keys, and TRASH.
        let json = Data("""
        {
          "answers": {
            "needs_reply": 0.2,
            "is_noise": 0.1,
            "category": "finance",
            "importance": "normal",
            "user_label_0": true,
            "user_label_1": 1,
            "user_label_2": {"yes": 0.72},
            "user_label_3": {"value": 0.85},
            "user_label_4": 0.61,
            "user_label_5": {"probability": false},
            "user_label_6": 0.99
          }
        }
        """.utf8)

        let outcome = try HTTPBriefEngine.parseJevResponse(json, candidateLabels: candidates)
        // Booleans (user_label_0, user_label_5) and TRASH (user_label_6) must be dropped; top 3 numeric kept in descending order.
        #expect(outcome.suggestedLabels.count == 3)
        #expect(outcome.suggestedLabels[0] == SuggestedLabel(labelID: "Label_1", confidence: 1.0, autoApplied: false))
        #expect(outcome.suggestedLabels[1] == SuggestedLabel(labelID: "Label_3", confidence: 0.85, autoApplied: false))
        #expect(outcome.suggestedLabels[2] == SuggestedLabel(labelID: "Label_2", confidence: 0.72, autoApplied: false))
    }

    @Test func nonJevHTTPScannerIncludesUserLabelsPromptAndSanitizesSuggestions() async throws {
        let briefJSON = """
        {"kind":"needsYou","ask":"Approve the $480 invoice","want":"Priya asks you to approve the invoice.","label":"finance","importance":"high","deadline":null,"event":null,"directions":["Approve invoice"],"task":{"title":"Approve $480 invoice","project":null,"priority":"high"},"suggested_labels":[{"id":"TRASH","confidence":0.99},{"id":"Unknown_99","confidence":0.95},{"id":"Label_Bool","confidence":true},{"id":"Label_Receipts","confidence":0.91},{"id":"Label_Tax","confidence":0.50},{"id":"Label_Clients","confidence":0.66}]}
        """
        let escaped = briefJSON.replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "\n", with: "")
        let transport = CaptureAITransport { _ in
            (200, #"{"candidates":[{"content":{"parts":[{"text":"\#(escaped)"}]}}]}"#)
        }
        let conn = AIConnection(kind: .gemini, scannerModel: "gemini-2.5-flash-lite", enabled: true)
        let engine = HTTPBriefEngine(connection: conn, apiKey: { "gem-key" }, transport: transport, now: { self.today })

        let labels = [
            MailLabel(id: "Label_Receipts", accountID: account.id, name: "Receipts", autoApply: true, aiRule: "Invoices or receipts"),
            MailLabel(id: "Label_Clients", accountID: account.id, name: "Clients"),
            MailLabel(id: "Label_Tax", accountID: account.id, name: "Tax"),
            MailLabel(id: "Label_Bool", accountID: account.id, name: "BoolTest"),
            MailLabel(id: "SPAM", accountID: account.id, name: "Spam"),
        ]

        let brief = try await engine.brief(for: sampleThread(), account: account, today: today, userLabels: labels)

        // Prompt includes user_labels block with id, name, rule, and never SPAM.
        let req = try #require(transport.requests.first)
        let bodyString = String(decoding: req.httpBody ?? Data(), as: UTF8.self)
        #expect(bodyString.contains("user_labels"))
        #expect(bodyString.contains("Label_Receipts"))
        #expect(bodyString.contains("Invoices or receipts"))
        #expect(!bodyString.contains(#""id":"SPAM""#))

        // Validated suggestions keep only valid numeric >= 0.55 user labels.
        let suggested = try #require(brief.suggestedLabels)
        #expect(suggested == [
            SuggestedLabel(labelID: "Label_Receipts", confidence: 0.91, autoApplied: false),
            SuggestedLabel(labelID: "Label_Clients", confidence: 0.66, autoApplied: false),
        ])
    }

    @Test func routingEnginePreservesJevSuggestedLabelsWhenFallbackEnrichesProseAndDeadlines() async throws {
        let jevJSON = """
        {
          "answers": {
            "needs_reply": {"probability": 0.91},
            "is_noise": {"probability": 0.04},
            "category": {"choice": "finance"},
            "importance": {"choice": "high"},
            "user_label_0": {"probability": 0.94},
            "user_label_1": {"probability": 0.68}
          }
        }
        """
        let transport = CaptureAITransport { _ in (200, jevJSON) }
        let keys = InMemoryAIKeyStore(["jev": "jv_live_test"])
        var cfg = AIRoutingConfig()
        if let j = cfg.connections.firstIndex(where: { $0.kind == .jev }) { cfg.connections[j].enabled = true }
        cfg.scanner = .connection("jev")

        // Fallback returns different/nil suggestedLabels and richer prose + deadline.
        let fallback = RecordingFallbackEngine(
            ready: true,
            returnedSuggestedLabels: [SuggestedLabel(labelID: "Label_Other", confidence: 0.60)]
        )
        let router = RoutingEngine(
            fallback: fallback,
            configStore: AIConfigStore(initial: cfg),
            keyStore: keys,
            transport: transport,
            now: { self.today }
        )

        let labels = [
            MailLabel(id: "Label_Receipts", accountID: account.id, name: "Receipts", autoApply: true, aiRule: "Invoices"),
            MailLabel(id: "Label_Clients", accountID: account.id, name: "Clients"),
        ]

        let enriched = try await router.brief(for: sampleThread(), account: account, today: today, userLabels: labels)

        // Fallback ran to enrich prose & deadline...
        #expect(fallback.briefCalls == 1)
        #expect(fallback.lastUserLabels == labels)
        #expect(enriched.ask == "Approve the $480 invoice")
        #expect(enriched.deadline?.date == "2026-12-18")
        // ...while Jev's calibrated category, importance, confidences, AND suggestedLabels were all preserved!
        #expect(enriched.label == .finance)
        #expect(enriched.importance == .high)
        #expect(enriched.needsReplyConfidence == 0.91)
        #expect(enriched.noiseConfidence == 0.04)
        #expect(enriched.suggestedLabels == [
            SuggestedLabel(labelID: "Label_Receipts", confidence: 0.94, autoApplied: false),
            SuggestedLabel(labelID: "Label_Clients", confidence: 0.68, autoApplied: false),
        ])
    }

    @Test func briefValidatorRejectsMalformedAndBooleanConfidencesInSuggestedLabels() throws {
        let payload = ThreadPayload(sampleThread())
        let json: [String: Any] = [
            "kind": "needsYou",
            "ask": "Approve invoice",
            "want": "Priya needs approval.",
            "task": ["title": "Approve invoice", "priority": "medium"],
            "suggested_labels": [
                ["id": "Label_A", "confidence": NSNumber(value: true)],
                ["id": "Label_B", "confidence": 0.77],
                ["id": "TRASH", "confidence": 0.99],
                ["id": "Label_C", "confidence": "0.90"],
                ["label_id": "Label_D", "confidence": 0.83],
            ],
        ]
        let valid = try #require(
            BriefValidator.validate(json, payload: payload, today: today, allowedLabelIDs: ["Label_A", "Label_B", "Label_C", "Label_D", "TRASH"])
        )
        #expect(valid.suggestedLabels == [
            SuggestedLabel(labelID: "Label_D", confidence: 0.83, autoApplied: false),
            SuggestedLabel(labelID: "Label_B", confidence: 0.77, autoApplied: false),
        ])
    }
}
