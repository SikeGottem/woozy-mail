// Tests for GmailAPIProvider, GmailGogProvider, and GmailParsing user label fetching, creation, modification, and TRASH refusal.
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
import WoozyMailCore
@testable import WoozyMailGmail

private final class LabelMockGoogleHTTP: GoogleHTTPSending, @unchecked Sendable {
    private let lock = NSLock()
    private let handler: @Sendable (GoogleHTTPRequest) throws -> GoogleHTTPResponse
    private var recorded: [GoogleHTTPRequest] = []

    init(_ handler: @escaping @Sendable (GoogleHTTPRequest) throws -> GoogleHTTPResponse) {
        self.handler = handler
    }

    var requests: [GoogleHTTPRequest] { lock.withLock { recorded } }

    func send(_ request: GoogleHTTPRequest) async throws -> GoogleHTTPResponse {
        lock.withLock { recorded.append(request) }
        return try handler(request)
    }
}

@Suite struct GmailLabelsTests {
    private static let apiAccount = MailAccount(email: "ethan@gmail.com", kind: .gmail, label: "Personal", colorIndex: 0)
    private static let gogTail = ["--json", "--no-input", "--account", "Owner@Example.test"]
    private static let gogPath = "/opt/homebrew/bin/gog"

    private func makeAPIProvider(http: GoogleHTTPSending) -> GmailAPIProvider {
        let store = InMemoryGoogleTokenStore(["ethan@gmail.com": "RT-labels"])
        let auth = GoogleAuth(
            client: GoogleOAuthClient(clientID: "123.apps.googleusercontent.com", clientSecret: "sec"),
            http: http,
            store: store
        )
        return GmailAPIProvider(account: Self.apiAccount, auth: auth, http: http)
    }

    private func makeGogProvider(_ runner: FakeRunner) -> GmailGogProvider {
        GmailGogProvider(account: testAccount, runner: runner, gogPath: Self.gogPath)
    }

    // MARK: - GmailParsing

    @Test func parsingExtractsUserLabelsAcrossThreadAndStripsSystemAndDraftLabels() throws {
        let base = 1_795_000_000_000
        let m1 = Fixture.message(
            id: "m1", thread: "t1", from: "sam@example.test", ms: base,
            labels: ["INBOX", "UNREAD", "STARRED", "CATEGORY_PERSONAL", "Label_200", "Label_100"],
            plain: "First message"
        )
        let m2 = Fixture.message(
            id: "m2", thread: "t1", from: "owner@example.test", ms: base + 1000,
            labels: ["SENT", "IMPORTANT", "CATEGORY_PROMOTIONS", "Label_100", "Label_300"],
            plain: "Reply"
        )
        let draft = Fixture.message(
            id: "d1", thread: "t1", from: "owner@example.test", ms: base + 2000,
            labels: ["DRAFT", "Label_DraftOnly"],
            plain: "Unsent"
        )
        let raw = try GmailParsing.decodeThread(Fixture.thread(id: "t1", messages: [m1, m2, draft]))
        let thread = try GmailParsing.build(thread: raw, fallbackID: "t1", account: testAccount)
        #expect(thread.labelIDs == ["Label_100", "Label_200", "Label_300"])
    }

    @Test func parsingFiltersSystemAndForbiddenLabelsAndDecodesBothShapes() throws {
        let wrapped = Data(#"""
        {
          "labels": [
            {"id": "INBOX", "name": "INBOX", "type": "system"},
            {"id": "TRASH", "name": "TRASH", "type": "system"},
            {"id": "SPAM", "name": "SPAM", "type": "user"},
            {"id": "Label_1", "name": "Clients", "type": "user", "color": {"backgroundColor": "#4986E7", "textColor": "#ffffff"}},
            {"id": "Label_2", "name": "Receipts", "type": "user"}
          ]
        }
        """#.utf8)
        let parsedWrapped = try GmailParsing.decodeLabels(wrapped).compactMap {
            GmailParsing.parseLabel($0, accountID: Self.apiAccount.id)
        }
        #expect(parsedWrapped.count == 2)
        #expect(parsedWrapped[0] == MailLabel(id: "Label_1", accountID: "ethan@gmail.com", name: "Clients", colorHex: "#4986e7", kind: .user, isLocalOnly: false))
        #expect(parsedWrapped[1] == MailLabel(id: "Label_2", accountID: "ethan@gmail.com", name: "Receipts", colorHex: nil, kind: .user, isLocalOnly: false))

        let bare = Data(#"[{"id":"Label_9","name":"Design","type":"user"}]"#.utf8)
        let parsedBare = try GmailParsing.decodeLabels(bare).compactMap {
            GmailParsing.parseLabel($0, accountID: Self.apiAccount.id)
        }
        #expect(parsedBare.map(\.id) == ["Label_9"])

        #expect(throws: MailError.self) {
            _ = try GmailParsing.decodeLabels(Data(#"{"unexpected":true}"#.utf8))
        }
    }

    // MARK: - GmailAPIProvider

    @Test func apiFetchLabelsListsFiltersSystemAndSortsAlphabetically() async throws {
        let http = LabelMockGoogleHTTP { req in
            if req.url.absoluteString.contains("oauth2.googleapis.com/token") {
                return GoogleHTTPResponse(status: 200, json: #"{"access_token":"AT-1","expires_in":3600}"#)
            }
            if req.method == "GET", req.url.absoluteString == "\(GmailAPIProvider.apiBase)/labels" {
                return GoogleHTTPResponse(status: 200, json: #"""
                {
                  "labels": [
                    {"id": "INBOX", "name": "INBOX", "type": "system"},
                    {"id": "TRASH", "name": "TRASH", "type": "system"},
                    {"id": "CATEGORY_UPDATES", "name": "CATEGORY_UPDATES", "type": "system"},
                    {"id": "Label_2", "name": "Travel", "type": "user", "color": {"backgroundColor": "#2da2bb", "textColor": "#ffffff"}},
                    {"id": "Label_1", "name": "clients", "type": "user", "color": {"backgroundColor": "#4986e7", "textColor": "#ffffff"}},
                    {"id": "Label_3", "name": "Invoices", "type": "user"}
                  ]
                }
                """#)
            }
            return GoogleHTTPResponse(status: 404, json: "{}")
        }

        let provider = makeAPIProvider(http: http)
        #expect(provider.labelSyncMode == .remote)
        let labels = try await provider.fetchLabels()
        #expect(labels.map(\.id) == ["Label_1", "Label_3", "Label_2"])
        #expect(labels.map(\.name) == ["clients", "Invoices", "Travel"])
        #expect(labels[0].colorHex == "#4986e7")
        #expect(labels[1].colorHex == nil)
        #expect(labels[2].colorHex == "#2da2bb")
        #expect(labels.allSatisfy { $0.accountID == "ethan@gmail.com" && !$0.isLocalOnly })
    }

    @Test func apiCreateLabelSnapsColorHandles409AndRejectsForbiddenNames() async throws {
        let http = LabelMockGoogleHTTP { req in
            if req.url.absoluteString.contains("oauth2.googleapis.com/token") {
                return GoogleHTTPResponse(status: 200, json: #"{"access_token":"AT-1","expires_in":3600}"#)
            }
            if req.method == "POST", req.url.absoluteString == "\(GmailAPIProvider.apiBase)/labels" {
                let obj = (try? JSONSerialization.jsonObject(with: req.body ?? Data()) as? [String: Any]) ?? [:]
                let name = obj["name"] as? String ?? ""
                if name == "Duplicate" {
                    return GoogleHTTPResponse(status: 409, json: #"{"error":{"code":409,"message":"Label name exists or conflicts"}}"#)
                }
                if name == "NoColor" {
                    return GoogleHTTPResponse(status: 200, json: #"{"id":"Label_51","name":"NoColor","type":"user"}"#)
                }
                return GoogleHTTPResponse(
                    status: 200,
                    json: #"{"id":"Label_50","name":"Clients","type":"user","color":{"backgroundColor":"\#(MailLabelPalette.swatches[7].hex)","textColor":"\#(MailLabelPalette.swatches[7].gmailTextHex)"}}"#
                )
            }
            return GoogleHTTPResponse(status: 404, json: "{}")
        }

        let provider = makeAPIProvider(http: http)

        // Forbidden name rejected before any HTTP call (even before OAuth token).
        await #expect(throws: MailLabelSafetyError.self) {
            _ = try await provider.createLabel(name: "Trash", colorHex: "#4986e7")
        }
        await #expect(throws: MailLabelSafetyError.self) {
            _ = try await provider.createLabel(name: "SPAM", colorHex: nil)
        }
        #expect(http.requests.isEmpty)

        // Arbitrary hex "#4986e8" snaps to Cobalt ("#4986e7" / "#ffffff").
        let created = try await provider.createLabel(name: "  Clients  ", colorHex: "#4986e8")
        #expect(created == MailLabel(id: "Label_50", accountID: "ethan@gmail.com", name: "Clients", colorHex: "#4986e7"))

        let postReq = try #require(http.requests.first { $0.method == "POST" && $0.url.absoluteString.hasSuffix("/labels") })
        let postBody = try #require(postReq.body)
        let payload = try #require(JSONSerialization.jsonObject(with: postBody) as? [String: Any])
        #expect(payload["name"] as? String == "Clients")
        #expect(payload["labelListVisibility"] as? String == "labelShow")
        #expect(payload["messageListVisibility"] as? String == "show")
        let color = try #require(payload["color"] as? [String: String])
        #expect(color["backgroundColor"] == "#4986e7")
        #expect(color["textColor"] == "#ffffff")

        // Nil color omits "color" field completely.
        let plain = try await provider.createLabel(name: "NoColor", colorHex: nil)
        #expect(plain.id == "Label_51" && plain.colorHex == nil)
        let plainReq = try #require(http.requests.last)
        let plainBody = try #require(plainReq.body)
        let plainPayload = try #require(JSONSerialization.jsonObject(with: plainBody) as? [String: Any])
        #expect(plainPayload["color"] == nil)

        // HTTP 409 maps to user-friendly duplicate label error.
        do {
            _ = try await provider.createLabel(name: "Duplicate", colorHex: nil)
            Issue.record("Expected 409 conflict to throw MailError")
        } catch let error as MailError {
            #expect(error.message == #"A label named "Duplicate" already exists."#)
        }
    }

    @Test func apiUpdateLabelSendsPatchAndEnforcesSafetyGuards() async throws {
        let http = LabelMockGoogleHTTP { req in
            if req.url.absoluteString.contains("oauth2.googleapis.com/token") {
                return GoogleHTTPResponse(status: 200, json: #"{"access_token":"AT-1","expires_in":3600}"#)
            }
            if req.method == "PATCH", req.url.absoluteString == "\(GmailAPIProvider.apiBase)/labels/Label_10" {
                return GoogleHTTPResponse(
                    status: 200,
                    json: ##"{"id":"Label_10","name":"VIP Clients","type":"user","color":{"backgroundColor":"#16a766","textColor":"#ffffff"}}"##
                )
            }
            return GoogleHTTPResponse(status: 404, json: "{}")
        }

        let provider = makeAPIProvider(http: http)

        await #expect(throws: MailLabelSafetyError.self) {
            _ = try await provider.updateLabel(id: "TRASH", name: "Renamed", colorHex: nil)
        }
        await #expect(throws: MailLabelSafetyError.self) {
            _ = try await provider.updateLabel(id: "Label_10", name: "Spam", colorHex: nil)
        }
        await #expect(throws: MailError.self) {
            _ = try await provider.updateLabel(id: "INBOX", name: "Renamed", colorHex: nil)
        }
        await #expect(throws: MailError.self) {
            _ = try await provider.updateLabel(id: "-bad", name: "Renamed", colorHex: nil)
        }
        #expect(http.requests.isEmpty)

        let updated = try await provider.updateLabel(id: "Label_10", name: "VIP Clients", colorHex: "#16a766")
        #expect(updated == MailLabel(id: "Label_10", accountID: "ethan@gmail.com", name: "VIP Clients", colorHex: "#16a766"))

        let patchReq = try #require(http.requests.first { $0.method == "PATCH" })
        #expect(patchReq.url.absoluteString == "\(GmailAPIProvider.apiBase)/labels/Label_10")
        let patchBody = try #require(patchReq.body)
        let payload = try #require(JSONSerialization.jsonObject(with: patchBody) as? [String: Any])
        #expect(payload["name"] as? String == "VIP Clients")
        let color = try #require(payload["color"] as? [String: String])
        #expect(color["backgroundColor"] == "#16a766")
        #expect(color["textColor"] == "#ffffff")
    }

    @Test func apiModifyLabelsSendsPostInvalidatesCacheAndNoOpsWhenEmpty() async throws {
        let http = LabelMockGoogleHTTP { req in
            if req.url.absoluteString.contains("oauth2.googleapis.com/token") {
                return GoogleHTTPResponse(status: 200, json: #"{"access_token":"AT-1","expires_in":3600}"#)
            }
            if req.method == "POST", req.url.absoluteString == "\(GmailAPIProvider.apiBase)/threads/t-9/modify" {
                return GoogleHTTPResponse(status: 200, json: #"{"id":"t-9"}"#)
            }
            return GoogleHTTPResponse(status: 404, json: "{}")
        }

        let provider = makeAPIProvider(http: http)
        let msg = MailMessage(
            id: "m1", threadID: "t-9", from: MailAddress(email: "sam@example.test"),
            to: [MailAddress(email: "ethan@gmail.com")], cc: [], subject: "Hi",
            date: Date(timeIntervalSince1970: 1_765_440_000), bodyText: "Hello", snippet: "Hello", isFromMe: false
        )
        let cachedThread = MailThread(id: "t-9", accountID: "ethan@gmail.com", subject: "Hi", messages: [msg], labelIDs: ["Label_2"])
        provider.state.remember(cachedThread, fingerprint: "hist-1")
        #expect(provider.state.cached(id: "t-9", fingerprint: "hist-1") != nil)

        // Empty mutation makes zero HTTP requests.
        try await provider.modifyLabels(threadID: "t-9", add: [], remove: [])
        #expect(http.requests.isEmpty)

        try await provider.modifyLabels(threadID: "t-9", add: ["Label_1"], remove: ["Label_2"])
        let modReq = try #require(http.requests.first { $0.url.absoluteString.contains("/threads/t-9/modify") })
        #expect(modReq.method == "POST")
        let modBody = try #require(modReq.body)
        let body = try #require(JSONSerialization.jsonObject(with: modBody) as? [String: Any])
        #expect(body["addLabelIds"] as? [String] == ["Label_1"])
        #expect(body["removeLabelIds"] as? [String] == ["Label_2"])

        // Cache entry must be invalidated so next sync reloads fresh labels.
        #expect(provider.state.cached(id: "t-9", fingerprint: "hist-1") == nil)
    }

    @Test func apiModifyLabelsRefusesTrashSpamDraftAndSystemLabelsWithZeroHTTPCalls() async {
        let http = LabelMockGoogleHTTP { _ in
            Issue.record("No HTTP request may be issued for forbidden or system label mutations")
            return GoogleHTTPResponse(status: 500, json: "{}")
        }
        let provider = makeAPIProvider(http: http)

        for forbidden in ["TRASH", "trash", "SPAM", "DRAFT", "BIN", "DELETED"] {
            await #expect(throws: MailLabelSafetyError.self) {
                try await provider.modifyLabels(threadID: "t1", add: [forbidden], remove: [])
            }
            await #expect(throws: MailLabelSafetyError.self) {
                try await provider.modifyLabels(threadID: "t1", add: [], remove: [forbidden])
            }
        }

        for reserved in ["INBOX", "UNREAD", "STARRED", "CATEGORY_PROMOTIONS"] {
            await #expect(throws: MailError.self) {
                try await provider.modifyLabels(threadID: "t1", add: [reserved], remove: [])
            }
        }

        await #expect(throws: MailError.self) {
            try await provider.modifyLabels(threadID: "t1", add: ["-injected"], remove: [])
        }

        #expect(http.requests.isEmpty)
    }

    // MARK: - GmailGogProvider

    @Test func gogFetchCreateUpdateAndModifyLabelsUseExactArgvArraysAndForgetCache() async throws {
        let listJSON = #"""
        {
          "labels": [
            {"id": "INBOX", "name": "INBOX", "type": "system"},
            {"id": "Label_2", "name": "Work", "type": "user", "color": {"backgroundColor": "#16a766"}},
            {"id": "Label_1", "name": "Clients", "type": "user"}
          ]
        }
        """#
        let runner = FakeRunner { args in
            if args.starts(with: ["gmail", "labels", "list"]) {
                return ok(listJSON)
            }
            if args.starts(with: ["gmail", "labels", "create"]) {
                let name = args[3]
                if name == "Minimal" {
                    return ok(#"{"ok":true}"#)
                }
                return ok(#"{"id":"Label_99","name":"\#(name)","type":"user"}"#)
            }
            if args.starts(with: ["gmail", "thread", "modify"]) {
                return ok("{}")
            }
            return fail("unexpected \(args)")
        }

        let provider = makeGogProvider(runner)
        #expect(provider.labelSyncMode == .remote)

        // 1. fetchLabels
        let labels = try await provider.fetchLabels()
        #expect(labels.map(\.id) == ["Label_1", "Label_2"])
        #expect(labels.map(\.name) == ["Clients", "Work"])
        #expect(runner.calls[0] == RecordedCall(
            executable: Self.gogPath,
            arguments: ["gmail", "labels", "list"] + Self.gogTail,
            stdin: nil
        ))

        // 2. createLabel
        let created = try await provider.createLabel(name: "Finance", colorHex: "#4986E7")
        #expect(created == MailLabel(id: "Label_99", accountID: testAccount.id, name: "Finance", colorHex: "#4986e7"))
        #expect(runner.calls[1] == RecordedCall(
            executable: Self.gogPath,
            arguments: ["gmail", "labels", "create", "Finance"] + Self.gogTail,
            stdin: nil
        ))

        // 3. updateLabel (color-only succeeds; rename throws clear sign-in error)
        let recolored = try await provider.updateLabel(id: "Label_1", name: "Clients", colorHex: "#cc3a21")
        #expect(recolored == MailLabel(id: "Label_1", accountID: testAccount.id, name: "Clients", colorHex: "#cc3a21"))
        await #expect(throws: MailError.self) {
            _ = try await provider.updateLabel(id: "Label_1", name: "Renamed", colorHex: "#cc3a21")
        }

        // 4. modifyLabels + cache invalidation
        let msg = MailMessage(
            id: "m1", threadID: "t42", from: MailAddress(email: "sam@example.test"),
            to: [MailAddress(email: testAccount.email)], cc: [], subject: "Hi",
            date: Date(timeIntervalSince1970: 1_765_440_000), bodyText: "Body", snippet: "Body", isFromMe: false
        )
        let thread = MailThread(id: "t42", accountID: testAccount.id, subject: "Hi", messages: [msg])
        provider.state.remember(thread, fingerprint: "fp-42")
        #expect(provider.state.cached(id: "t42", fingerprint: "fp-42") != nil)

        try await provider.modifyLabels(threadID: "t42", add: ["Label_1"], remove: ["Label_2"])
        #expect(runner.calls.last == RecordedCall(
            executable: Self.gogPath,
            arguments: ["gmail", "thread", "modify", "t42", "--add", "Label_1", "--remove", "Label_2"] + Self.gogTail,
            stdin: nil
        ))
        #expect(provider.state.cached(id: "t42", fingerprint: "fp-42") == nil)
    }

    @Test func gogCreateLabelReListsWhenCreateReturnsMinimalJSON() async throws {
        let runner = FakeRunner { args in
            if args.starts(with: ["gmail", "labels", "create"]) {
                return ok("{}")
            }
            if args.starts(with: ["gmail", "labels", "list"]) {
                return ok(#"[{"id":"Label_77","name":"Receipts","type":"user"}]"#)
            }
            return fail("unexpected \(args)")
        }
        let provider = makeGogProvider(runner)
        let created = try await provider.createLabel(name: "Receipts", colorHex: "#eaa041")
        #expect(created == MailLabel(id: "Label_77", accountID: testAccount.id, name: "Receipts", colorHex: "#eaa041"))
        #expect(runner.calls.count == 2)
        #expect(runner.calls[0].arguments == ["gmail", "labels", "create", "Receipts"] + Self.gogTail)
        #expect(runner.calls[1].arguments == ["gmail", "labels", "list"] + Self.gogTail)
    }

    @Test func gogRejectsTrashSpamDraftAndFlagInjectionWithZeroSubprocessCalls() async {
        let runner = FakeRunner { _ in
            Issue.record("gog must never be spawned for forbidden labels or flag injection")
            return fail("should not run")
        }
        let provider = makeGogProvider(runner)

        for forbidden in ["TRASH", "trash", "SPAM", "DRAFT"] {
            await #expect(throws: MailLabelSafetyError.self) {
                try await provider.modifyLabels(threadID: "t1", add: [forbidden], remove: [])
            }
            await #expect(throws: MailLabelSafetyError.self) {
                try await provider.modifyLabels(threadID: "t1", add: [], remove: [forbidden])
            }
        }

        // Flag injection, whitespace, and NUL injection checks across createLabel, updateLabel, modifyLabels.
        await #expect(throws: MailError.self) {
            _ = try await provider.createLabel(name: "-foo", colorHex: nil)
        }
        await #expect(throws: MailLabelSafetyError.self) {
            _ = try await provider.createLabel(name: "Trash", colorHex: nil)
        }
        await #expect(throws: MailLabelSafetyError.self) {
            _ = try await provider.updateLabel(id: "TRASH", name: "Safe", colorHex: nil)
        }
        await #expect(throws: MailError.self) {
            try await provider.modifyLabels(threadID: "t1", add: ["-foo"], remove: [])
        }
        await #expect(throws: MailError.self) {
            try await provider.modifyLabels(threadID: "-t1", add: ["Label_1"], remove: [])
        }
        await #expect(throws: MailError.self) {
            try await provider.modifyLabels(threadID: "t1", add: ["Label 1"], remove: [])
        }
        await #expect(throws: MailError.self) {
            try await provider.modifyLabels(threadID: "t1", add: ["Label_1\0bad"], remove: [])
        }

        #expect(runner.calls.isEmpty)
    }
}
