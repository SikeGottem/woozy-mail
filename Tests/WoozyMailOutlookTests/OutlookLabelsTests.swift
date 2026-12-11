// Tests for OutlookGraphProvider categories parsing, masterCategories 403 fallback, PATCH mutations, and TRASH safety refusal.
import Foundation
import Testing
import WoozyMailCore
@testable import WoozyMailOutlook

@Suite("Outlook Labels")
struct OutlookLabelsTests {
    private static let account = MailAccount(
        email: "alex@contoso.example",
        kind: .outlook,
        label: "Work",
        colorIndex: 1
    )

    private static let profileResponse = HTTPResponse(
        status: 200,
        json: #"{"mail":"alex@contoso.example","userPrincipalName":"alex@contoso.example","proxyAddresses":["SMTP:alex@contoso.example"]}"#
    )

    private func makeProvider(_ http: FakeHTTP, clock: FakeClock = FakeClock()) -> OutlookGraphProvider {
        let store = InMemoryTokenStore([Self.account.email: "RT"])
        http.on("POST", "/oauth2/v2.0/token", HTTPResponse(status: 200, json: #"{"access_token":"AT-1","expires_in":3600}"#))
        http.on("GET", "/v1.0/me?$select=", Self.profileResponse)
        let auth = makeAuth(http, clock: clock, store: store)
        return OutlookGraphProvider(
            account: Self.account,
            auth: auth,
            http: http,
            now: { clock.now },
            sleep: { clock.sleep($0) }
        )
    }

    private func messageJSON(
        _ id: String,
        conversation: String,
        subject: String = "Project update",
        date: String = "2026-12-01T10:00:00Z",
        categories: [String] = [],
        draft: Bool = false,
        changeKey: String = "ck-1"
    ) -> String {
        let encodedCats = categories.map { "\"\($0)\"" }.joined(separator: ",")
        return """
        {"id":"\(id)","conversationId":"\(conversation)","changeKey":"\(changeKey)","lastModifiedDateTime":"\(date)",
         "subject":"\(subject)","from":{"emailAddress":{"name":"Nadia","address":"nadia@client.example"}},
         "toRecipients":[{"emailAddress":{"name":"Alex","address":"alex@contoso.example"}}],"ccRecipients":[],
         "receivedDateTime":"\(date)","sentDateTime":"\(date)","bodyPreview":"Hello",
         "body":{"contentType":"text","content":"Hello"},"isRead":true,"isDraft":\(draft),
         "inferenceClassification":"focused","categories":[\(encodedCats)]}
        """
    }

    private func page(_ items: [String]) -> HTTPResponse {
        HTTPResponse(status: 200, json: #"{"value":[\#(items.joined(separator: ","))]}"#)
    }

    // MARK: Parsing & Sync State

    @Test func selectFieldsIncludeCategoriesAndLabelSyncModeIsRemote() {
        let http = FakeHTTP()
        let provider = makeProvider(http)
        #expect(provider.labelSyncMode == .remote)
        #expect(GraphParsing.messageFields.split(separator: ",").contains("categories"))
        #expect(GraphParsing.inboxListFields.split(separator: ",").contains("categories"))
    }

    @Test func graphParsingNormalizesCategoriesAcrossConversationAndIgnoresDrafts() throws {
        let json = """
        {"value":[
            \(messageJSON("m1", conversation: "CONV-1", date: "2026-12-01T09:00:00Z", categories: ["Finance", "Clients", "TRASH", "INBOX"])),
            \(messageJSON("m2", conversation: "CONV-1", date: "2026-12-01T10:00:00Z", categories: ["Clients", "Urgent", "Deleted Items"])),
            \(messageJSON("m3", conversation: "CONV-1", date: "2026-12-01T11:00:00Z", categories: ["DraftOnly"], draft: true))
        ]}
        """
        let decoded = try GraphParsing.page(Data(json.utf8))
        let thread = try #require(GraphParsing.thread(
            conversationID: "CONV-1",
            messages: decoded.value,
            account: Self.account,
            myAddresses: [Self.account.email]
        ))
        #expect(thread.labelIDs == ["Clients", "Finance", "Urgent"])
    }

    @Test func syncFingerprintTracksCategoryChangesOrderInsensitively() {
        let mA = GraphMessage(id: "m1", conversationId: "c1", isRead: true, isDraft: false, categories: ["Clients", "Finance"])
        let mAReordered = GraphMessage(id: "m1", conversationId: "c1", isRead: true, isDraft: false, categories: ["Finance", "Clients"])
        let mB = GraphMessage(id: "m1", conversationId: "c1", isRead: true, isDraft: false, categories: ["Clients"])
        #expect(OutlookSyncState.fingerprint(of: [mA]) == OutlookSyncState.fingerprint(of: [mAReordered]))
        #expect(OutlookSyncState.fingerprint(of: [mA]) != OutlookSyncState.fingerprint(of: [mB]))
    }

    // MARK: fetchLabels

    @Test func fetchLabelsMapsMasterCategoriesPresetsAndFiltersSystemNames() async throws {
        let http = FakeHTTP()
        let provider = makeProvider(http)
        http.on("GET", "/me/outlook/masterCategories", HTTPResponse(
            status: 200,
            json: """
            {"value":[
                {"id":"guid-2","displayName":"Travel","color":"preset5"},
                {"id":"guid-1","displayName":"Clients","color":"preset7"},
                {"id":"guid-3","displayName":"Trash","color":"preset0"},
                {"id":"guid-4","displayName":"NoColor","color":"none"}
            ]}
            """
        ))

        let labels = try await provider.fetchLabels()
        #expect(labels.map(\.id) == ["Clients", "NoColor", "Travel"])
        #expect(labels.map(\.name) == ["Clients", "NoColor", "Travel"])
        #expect(labels[0].colorHex == "#4986e7")
        #expect(labels[1].colorHex == nil)
        #expect(labels[2].colorHex == "#2da2bb")
        #expect(labels.allSatisfy { $0.accountID == Self.account.id && !$0.isLocalOnly && $0.kind == .user })
    }

    @Test func fetchLabelsReturnsEmptyCleanlyOn403WithoutThrowing() async throws {
        let http = FakeHTTP()
        let provider = makeProvider(http)
        http.on("GET", "/me/outlook/masterCategories", HTTPResponse(
            status: 403,
            json: #"{"error":{"code":"ErrorAccessDenied","message":"Access is denied."}}"#
        ))

        let labels = try await provider.fetchLabels()
        #expect(labels.isEmpty)
        #expect(http.requests(matching: "/me/outlook/masterCategories").count == 1)
    }

    // MARK: createLabel

    @Test func createLabelHandles201AndMapsSwatchToOutlookPreset() async throws {
        let http = FakeHTTP()
        let provider = makeProvider(http)
        http.on("POST", "/me/outlook/masterCategories", HTTPResponse(
            status: 201,
            json: #"{"id":"guid-new","displayName":"Invoices","color":"preset4"}"#
        ))

        let created = try await provider.createLabel(name: "  Invoices  ", colorHex: "#16a766")
        #expect(created == MailLabel(id: "Invoices", accountID: Self.account.id, name: "Invoices", colorHex: "#16a766", isLocalOnly: false))
        let post = try #require(http.requests(matching: "/me/outlook/masterCategories").first)
        #expect(post.method == "POST")
        #expect(post.json["displayName"] as? String == "Invoices")
        #expect(post.json["color"] as? String == "preset4")
    }

    @Test func createLabelFallsBackGracefullyOn403And409() async throws {
        for status in [403, 409] {
            let http = FakeHTTP()
            let provider = makeProvider(http)
            http.on("POST", "/me/outlook/masterCategories", HTTPResponse(
                status: status,
                json: #"{"error":{"code":"ErrorAccessDenied","message":"not allowed or exists"}}"#
            ))

            let created = try await provider.createLabel(name: "Clients", colorHex: "#4986e7")
            #expect(created == MailLabel(id: "Clients", accountID: Self.account.id, name: "Clients", colorHex: "#4986e7", isLocalOnly: false))
        }
    }

    @Test func createLabelRejectsForbiddenNamesWithZeroHTTPCalls() async throws {
        let http = FakeHTTP()
        let provider = makeProvider(http)
        for forbidden in ["Trash", "Deleted Items", "SPAM", "Drafts"] {
            await #expect(throws: MailLabelSafetyError.self) {
                _ = try await provider.createLabel(name: forbidden, colorHex: "#cc3a21")
            }
        }
        #expect(http.requests.isEmpty)
    }

    // MARK: updateLabel

    @Test func updateLabelPatchesColorOnlyRejectsRenameAndHandles403Fallback() async throws {
        // 1. Permitted PATCH updates color ONLY (Graph v1.0 masterCategories displayName is immutable).
        let http = FakeHTTP()
        let provider = makeProvider(http)
        http.on("GET", "/me/outlook/masterCategories", HTTPResponse(
            status: 200,
            json: #"{"value":[{"id":"guid-clients","displayName":"Clients","color":"preset7"}]}"#
        ))
        http.on("PATCH", "/me/outlook/masterCategories/guid-clients", HTTPResponse(
            status: 200,
            json: #"{"id":"guid-clients","displayName":"Clients","color":"preset4"}"#
        ))

        let updated = try await provider.updateLabel(id: "Clients", name: "Clients", colorHex: "#16a766")
        #expect(updated == MailLabel(id: "Clients", accountID: Self.account.id, name: "Clients", colorHex: "#16a766", isLocalOnly: false))
        let patch = try #require(http.requests.first { $0.method == "PATCH" })
        #expect(patch.url.absoluteString == "https://graph.microsoft.com/v1.0/me/outlook/masterCategories/guid-clients")
        #expect(patch.json["color"] as? String == "preset4")
        #expect(patch.json["displayName"] == nil)
        #expect(http.requests.allSatisfy { $0.method != "DELETE" })

        // 2. Attempting to rename an Outlook category fails clearly before any HTTP call.
        let httpRename = FakeHTTP()
        let providerRename = makeProvider(httpRename)
        await #expect(throws: MailError.self) {
            _ = try await providerRename.updateLabel(id: "Clients", name: "VIP Clients", colorHex: "#16a766")
        }
        #expect(httpRename.requests.isEmpty)

        // 3. HTTP 403 still allows local swatch recolor when name is unchanged.
        let http403 = FakeHTTP()
        let provider403 = makeProvider(http403)
        http403.on("GET", "/me/outlook/masterCategories", HTTPResponse(status: 403, json: #"{"error":{"code":"ErrorAccessDenied"}}"#))
        let recolored = try await provider403.updateLabel(id: "Clients", name: "Clients", colorHex: "#eaa041")
        #expect(recolored == MailLabel(id: "Clients", accountID: Self.account.id, name: "Clients", colorHex: "#eaa041", isLocalOnly: false))

        // 4. Forbidden safety ID or name fails with 0 HTTP calls.
        let httpSafety = FakeHTTP()
        let providerSafety = makeProvider(httpSafety)
        await #expect(throws: MailLabelSafetyError.self) {
            _ = try await providerSafety.updateLabel(id: "TRASH", name: "Clients", colorHex: nil)
        }
        await #expect(throws: MailLabelSafetyError.self) {
            _ = try await providerSafety.updateLabel(id: "Clients", name: "Deleted Items", colorHex: nil)
        }
        #expect(httpSafety.requests.isEmpty)
    }

    // MARK: modifyLabels

    @Test func modifyLabelsPatchesChangedMessagesOnlyAndInvalidatesCache() async throws {
        let http = FakeHTTP()
        let clock = FakeClock()
        let provider = makeProvider(http, clock: clock)

        let m1Initial = messageJSON("m1", conversation: "CONV-1", date: "2026-12-01T09:00:00Z", categories: ["Finance"])
        let m2Initial = messageJSON("m2", conversation: "CONV-1", date: "2026-12-01T10:00:00Z", categories: ["Clients"])
        let m1Updated = messageJSON("m1", conversation: "CONV-1", date: "2026-12-01T09:00:00Z", categories: ["Clients"])

        // Prime inbox cache first.
        http.on("GET", "/me/mailFolders/inbox/messages?$select=", page([m1Initial, m2Initial]), page([m1Initial, m2Initial]))
        http.on(
            "GET",
            "conversationId eq 'CONV-1'",
            page([m1Initial, m2Initial]), // initial inbox fetch
            page([m1Initial, m2Initial]), // modifyLabels conversation lookup
            page([m1Updated, m2Initial])  // post-invalidation inbox fetch
        )
        http.on("PATCH", "/me/messages/", HTTPResponse(status: 200, json: "{}"))

        let first = try await provider.fetchInbox(limit: 10)
        #expect(first.first?.labelIDs == ["Clients", "Finance"])
        let convCallsBeforeModify = http.requests(matching: "conversationId eq 'CONV-1'").count

        // Add "Clients", remove "Finance": m1 changes (["Finance"] -> ["Clients"]), m2 is unchanged (already ["Clients"]).
        try await provider.modifyLabels(threadID: "CONV-1", add: ["Clients"], remove: ["Finance"])

        let lookup = try #require(http.requests(matching: "conversationId eq 'CONV-1'").dropFirst(convCallsBeforeModify).first)
        #expect((lookup.url.absoluteString.removingPercentEncoding ?? "").contains("$select=id,categories"))

        let patches = http.requests.filter { $0.method == "PATCH" }
        #expect(patches.map(\.url.absoluteString) == ["https://graph.microsoft.com/v1.0/me/messages/m1"])
        #expect(patches.first?.json["categories"] as? [String] == ["Clients"])
        #expect(http.requests.allSatisfy { $0.method != "DELETE" })

        // Next fetchInbox must re-fetch CONV-1 because modifyLabels invalidated the cache entry.
        clock.advance(10)
        let second = try await provider.fetchInbox(limit: 10)
        #expect(second.first?.labelIDs == ["Clients"])
        #expect(http.requests(matching: "conversationId eq 'CONV-1'").count == convCallsBeforeModify + 2)
    }

    @Test func modifyLabelsRefusesTrashAndDeletedItemsWithZeroHTTPCalls() async throws {
        let http = FakeHTTP()
        let provider = makeProvider(http)

        let forbiddenCases: [([String], [String])] = [
            (["TRASH"], []),
            ([], ["TRASH"]),
            (["trash"], []),
            (["Deleted Items"], []),
            ([], ["Deleted Items"]),
            (["SPAM"], []),
            (["Junk Email"], []),
            (["DRAFT"], []),
        ]

        for (add, remove) in forbiddenCases {
            await #expect(throws: MailLabelSafetyError.self) {
                try await provider.modifyLabels(threadID: "CONV-1", add: add, remove: remove)
            }
        }

        await #expect(throws: MailError.self) {
            try await provider.modifyLabels(threadID: "CONV-1", add: ["INBOX"], remove: [])
        }
        #expect(http.requests.isEmpty, "safety rejections must happen before any HTTP or token request")
    }

    // MARK: OutlookSearch

    @Test func searchBuildsCategoryFilterWithSingleQuoteEscapingAndFetchesThreads() async throws {
        let clientsURL = try #require(OutlookGraphProvider.searchURL(MailQuery("label:Clients"), top: 25))
        let decodedClients = clientsURL.absoluteString.removingPercentEncoding ?? ""
        #expect(decodedClients.hasPrefix("https://graph.microsoft.com/v1.0/me/messages?"))
        #expect(decodedClients.contains("$filter=categories/any(c:c eq 'Clients')"))
        #expect(!decodedClients.contains("$orderby"))
        #expect(decodedClients.contains("$top=25"))

        let quoteURL = try #require(OutlookGraphProvider.searchURL(MailQuery(#"label:"O'Reilly""#), top: 25))
        let decodedQuote = quoteURL.absoluteString.removingPercentEncoding ?? ""
        #expect(decodedQuote.contains("$filter=categories/any(c:c eq 'O''Reilly')"))
        #expect(!decodedQuote.contains("$orderby"))

        // End-to-end provider search with label:Clients.
        let http = FakeHTTP()
        let provider = makeProvider(http)
        let hit = messageJSON("m1", conversation: "CONV-1", subject: "Client proposal", categories: ["Clients"])
        let excludedHit = messageJSON("m2", conversation: "CONV-2", subject: "Receipt", categories: ["Clients", "Receipts"])
        http.on("GET", "categories/any(c:c eq 'Clients')", page([hit, excludedHit]))
        http.on("GET", "conversationId eq 'CONV-1'", page([hit]))
        http.on("GET", "conversationId eq 'CONV-2'", page([excludedHit]))

        let found = try await provider.search("label:Clients -label:Receipts", limit: 10)
        #expect(found.map(\.id) == ["CONV-1"])
        #expect(found.first?.labelIDs == ["Clients"])
    }

    @Test func searchFallsBackSafelyForCompoundLabelQueriesWithZeroHTTPCalls() async throws {
        let http = FakeHTTP()
        let provider = makeProvider(http)

        for compound in ["label:Clients invoice", "-label:Receipts invoice", "label:Clients label:Urgent"] {
            #expect(OutlookGraphProvider.searchURL(MailQuery(compound), top: 25) == nil, "\(compound)")
            let results = try await provider.search(compound, limit: 10)
            #expect(results.isEmpty, "\(compound)")
        }
        #expect(http.requests.isEmpty)
    }
}
