// Checks Graph JSON parsing into threads and the exact requests for fetch, reply, archive and mark read, with made-up fixtures.
import Foundation
import Testing
import WoozyMailCore
@testable import WoozyMailOutlook

private let account = MailAccount(email: "z1234567@ad.northfield.example", kind: .outlook, label: "Northfield", colorIndex: 2)
private let weirdConversation = "AAQkAD+abc/def=="

private func message(_ id: String, conversation: String, from: String, name: String = "", subject: String, at date: String,
                     body: String, unique: String? = nil, read: Bool = true, draft: Bool = false, inference: String = "focused") -> String {
    func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "\n", with: "\\n")
    }
    let uniqueJSON = unique.map { #","uniqueBody":{"contentType":"text","content":"\#(esc($0))"}"# } ?? ""
    return """
    {"id":"\(id)","conversationId":"\(conversation)","subject":"\(esc(subject))",
     "from":{"emailAddress":{"name":"\(name)","address":"\(from)"}},
     "toRecipients":[{"emailAddress":{"name":"Alex Chen","address":"z1234567@ad.northfield.example"}}],"ccRecipients":[],
     "receivedDateTime":"\(date)","sentDateTime":"\(date)","bodyPreview":"\(esc(String(body.prefix(40))))",
     "body":{"contentType":"text","content":"\(esc(body))"}\(uniqueJSON),
     "isRead":\(read),"isDraft":\(draft),"inferenceClassification":"\(inference)",
     "webLink":"https://outlook.office365.com/owa/?ItemID=\(id)&exvsurl=1&viewmodel=ReadMessageItem","parentFolderId":"INBOX"}
    """
}

private func page(_ messages: [String], next: String? = nil) -> HTTPResponse {
    let link = next.map { #","@odata.nextLink":"\#($0)""# } ?? ""
    return HTTPResponse(status: 200, json: #"{"value":[\#(messages.joined(separator: ","))]\#(link)}"#)
}

private let tutorAsk = message("m1", conversation: "CONV-A", from: "tutor@northfield.example", name: "Priya Tutor", subject: "Economics group report",
                               at: "2026-11-24T01:00:00Z", body: "Hi Alex,\nCan you send your section by Friday 28 November?\nThanks,\nPriya")
private let myReply = message("m2", conversation: "CONV-A", from: "Alias@student.northfield.example", name: "Alex Chen", subject: "RE: Economics group report",
                              at: "2026-11-24T03:00:00Z",
                              body: "Will do.\n\n________________________________\nFrom: Priya Tutor <tutor@northfield.example>\nSent: Monday\nCan you send your section",
                              unique: "Will do.")
private let tutorFollowUp = message("m3", conversation: "CONV-A", from: "tutor@northfield.example", name: "Priya Tutor", subject: "RE: Economics group report",
                                    at: "2026-11-25T02:00:00.1234567Z",
                                    body: "Also add the references.\n\nOn Tue, 24 Nov 2026 at 2:00 pm, Alex Chen wrote:\n> Will do.", read: false)
private let draft = message("m4", conversation: "CONV-A", from: "z1234567@ad.northfield.example", subject: "RE: Economics group report",
                            at: "2026-11-25T05:00:00Z", body: "half-written", draft: true)
private let newsletter = message("n1", conversation: "CONV-B", from: "noreply@campus.example.com", name: "Campus News", subject: "This week on campus",
                                 at: "2026-11-25T00:00:00Z", body: "Events<https://track.example.com/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa> this week", inference: "other")
private let weird = message("w1", conversation: weirdConversation, from: "friend@example.com", name: "Sam", subject: "Lunch?",
                            at: "2026-11-23T00:00:00Z", body: "Lunch on Thursday?", read: false)

private let meProfile = HTTPResponse(status: 200, json: #"{"mail":"z1234567@ad.northfield.example","userPrincipalName":"z1234567@ad.northfield.example","proxyAddresses":["SMTP:z1234567@ad.northfield.example","smtp:alias@student.northfield.example"]}"#)

private func signedInProvider(_ http: FakeHTTP, tokens: HTTPResponse...) -> OutlookGraphProvider {
    let clock = FakeClock()
    let store = InMemoryTokenStore([account.email: "RT"])
    http.on("POST", "/oauth2/v2.0/token", tokens.isEmpty ? [HTTPResponse(status: 200, json: #"{"access_token":"AT-1","expires_in":3600}"#)] : tokens)
    http.on("GET", "/v1.0/me?$select=", meProfile)
    let auth = makeAuth(http, clock: clock, store: store)
    return OutlookGraphProvider(account: account, auth: auth, http: http, sleep: { clock.sleep($0) })
}

@Test func inboxGroupsByConversationAndFetchesWholeThreads() async throws {
    let http = FakeHTTP()
    let provider = signedInProvider(http)
    http.on("GET", "/me/mailFolders/inbox/messages?$select=", page([tutorFollowUp, newsletter, tutorAsk, weird]))
    http.on("GET", "conversationId eq 'CONV-A'", page([tutorAsk, tutorFollowUp, myReply, draft]))
    http.on("GET", "conversationId eq 'CONV-B'", page([newsletter]))
    http.on("GET", "conversationId eq '\(weirdConversation)'", page([weird]))

    let threads = try await provider.fetchInbox(limit: 10)
    #expect(threads.map(\.id) == ["CONV-A", "CONV-B", weirdConversation])

    let a = threads[0]
    #expect(a.accountID == "z1234567@ad.northfield.example")
    #expect(a.key == "z1234567@ad.northfield.example/CONV-A")
    #expect(a.subject == "Economics group report")
    #expect(a.messages.map(\.id) == ["m1", "m2", "m3"])  // oldest first, draft left out
    #expect(a.messages.map(\.isFromMe) == [false, true, false])  // the reply came from an alias
    #expect(a.messages[0].from.displayName == "Priya Tutor")
    #expect(a.messages[0].bodyText.contains("by Friday 28 November"))
    #expect(a.messages[1].bodyText == "Will do.")  // uniqueBody, not the quoted copy
    #expect(a.messages[2].bodyText == "Also add the references.")  // quoted "On … wrote:" cut
    #expect(a.isUnread)
    #expect(!a.isBulk)
    #expect(!a.isReplied)
    #expect(a.lastIncoming?.id == "m3")
    #expect(a.webURL?.absoluteString.contains("ItemID=m3") == true)

    let b = threads[1]
    #expect(b.isBulk)
    #expect(!b.isUnread)
    // The tracking address stays the link target, but what is read is only the site name.
    #expect(!BodyText.plain(b.messages[0].bodyText).contains("aaaaaaaa"))

    // Requests: the inbox list asks for plain text, newest first, and the odd conversation id is strictly encoded.
    let list = http.requests(matching: "/me/mailFolders/inbox/messages?$select=")[0]
    #expect(list.headers["Prefer"] == #"outlook.body-content-type="text""#)
    #expect(list.headers["Authorization"] == "Bearer AT-1")
    #expect(list.url.absoluteString.contains("$orderby=receivedDateTime%20desc"))
    #expect(list.url.absoluteString.contains("$top=20"))
    let odd = http.requests(matching: "conversationId eq '\(weirdConversation)'")[0].url.absoluteString
    #expect(odd.contains("conversationId%20eq%20%27AAQkAD%2Babc%2Fdef%3D%3D%27"))
    #expect(!odd.contains("+"))
    #expect(odd.hasPrefix("https://graph.microsoft.com/v1.0/me/messages?$filter="))
}

@Test func inboxFollowsNextLinkAsGivenAndRespectsTheLimit() async throws {
    let http = FakeHTTP()
    let provider = signedInProvider(http)
    let next = "https://graph.microsoft.com/v1.0/me/mailFolders/inbox/messages?%24select=id&%24skip=10&%24top=10"
    http.on("GET", "$skip=10", page([weird]))
    http.on("GET", "/me/mailFolders/inbox/messages?$select=", page([tutorFollowUp, tutorAsk], next: next))
    http.on("GET", "conversationId eq", HTTPResponse(status: 500, json: #"{"error":{"code":"ErrorInternalServerError","message":"boom"}}"#))

    // Every conversation fetch failed, so the inbox itself is the problem and the error is thrown as it is.
    await #expect(throws: MailError.self) { try await provider.fetchInbox(limit: 2) }
    #expect(http.requests.contains { $0.url.absoluteString == next })

    // With a limit of one, the first page is enough.
    let http2 = FakeHTTP()
    let provider2 = signedInProvider(http2)
    http2.on("GET", "/me/mailFolders/inbox/messages?$select=", page([tutorFollowUp], next: next))
    http2.on("GET", "conversationId eq", page([tutorFollowUp]))
    _ = try await provider2.fetchInbox(limit: 1)
    #expect(http2.requests(matching: "$skip=10").isEmpty)
}

@Test func aConversationThatCantBeFetchedIsNamedNotBuiltFromInboxCopies() async throws {
    let http = FakeHTTP()
    let provider = signedInProvider(http)
    http.on("GET", "/me/mailFolders/inbox/messages?$select=", page([tutorFollowUp, newsletter, tutorAsk]))
    http.on("GET", "conversationId eq 'CONV-A'", HTTPResponse(status: 500, json: #"{"error":{"code":"ErrorInternalServerError","message":"boom"}}"#))
    http.on("GET", "conversationId eq 'CONV-B'", page([newsletter]))
    do {
        _ = try await provider.fetchInbox(limit: 10)
        Issue.record("a conversation that failed must not pass as a complete inbox")
    } catch let error as PartialInboxFetch {
        // CONV-A's inbox copies lack Alex's reply in Sent Items; built from them it would wrongly look unanswered.
        #expect(error.threads.map(\.id) == ["CONV-B"])
        #expect(error.failedThreadIDs == ["CONV-A"])
    }
}

@Test func aBusyAnswerToReplyAllIsNeverRetried() async throws {
    for status in [429, 503, 504] {
        let http = FakeHTTP()
        let provider = signedInProvider(http)
        http.on("GET", "conversationId eq 'CONV-A'", page([tutorAsk, myReply, tutorFollowUp]))
        http.on("POST", "/replyAll", HTTPResponse(status: status, headers: ["Retry-After": "1"]), HTTPResponse(status: 202))
        do {
            _ = try await provider.sendReply(threadID: "CONV-A", body: "Hi Priya, added.")
            Issue.record("a \(status) must not count as sent")
        } catch {
            // No clear answer is "unknown", never "not sent": the app then says it may have gone.
            guard case SendFailure.unknown = error else { Issue.record("a \(status) should be an unknown outcome, got \(error)"); continue }
        }
        #expect(http.requests(matching: "/replyAll").count == 1, "a \(status) may come after Graph already sent it")
    }

    // A 401 is refused before anything is sent, so it still refreshes and tries once more.
    let http = FakeHTTP()
    let provider = signedInProvider(http, tokens: HTTPResponse(status: 200, json: #"{"access_token":"AT-1","expires_in":3600}"#),
                                     HTTPResponse(status: 200, json: #"{"access_token":"AT-2","expires_in":3600}"#))
    http.on("GET", "conversationId eq 'CONV-A'", page([tutorAsk, myReply, tutorFollowUp]))
    http.on("POST", "/replyAll", HTTPResponse(status: 401), HTTPResponse(status: 202))
    _ = try await provider.sendReply(threadID: "CONV-A", body: "Hi Priya, added.")
    #expect(http.requests(matching: "/replyAll").count == 2)
}

@Test func replyGoesToTheLastIncomingMessageAsPlainText() async throws {
    let http = FakeHTTP()
    let provider = signedInProvider(http)
    http.on("GET", "conversationId eq 'CONV-A'", page([tutorAsk, myReply, tutorFollowUp]))
    http.on("POST", "/replyAll", HTTPResponse(status: 202))

    let id = try await provider.sendReply(threadID: "CONV-A", body: "Hi Priya,\n\nAdded.\n\nCheers,\nAlex C")
    #expect(id == "")
    let post = try #require(http.requests(matching: "/replyAll").first)
    #expect(post.method == "POST")
    #expect(post.url.absoluteString == "https://graph.microsoft.com/v1.0/me/messages/m3/replyAll")
    #expect(post.headers["Content-Type"] == "application/json")
    let body = (post.json["message"] as? [String: Any])?["body"] as? [String: Any]
    #expect(body?["contentType"] as? String == "Text")
    #expect(body?["content"] as? String == "Hi Priya,\n\nAdded.\n\nCheers,\nAlex C")

    await #expect(throws: MailError.self) { try await provider.sendReply(threadID: "CONV-A", body: "  \n") }
}

@Test func archiveMovesOnlyInboxMessagesAndMarkReadPatchesUnreadOnes() async throws {
    let http = FakeHTTP()
    let provider = signedInProvider(http)
    http.on("GET", "/me/mailFolders/inbox/messages?$filter=conversationId eq 'CONV-A'", page([tutorAsk, tutorFollowUp]))
    http.on("GET", "/me/messages?$filter=conversationId eq 'CONV-A'", page([tutorAsk, myReply, tutorFollowUp]))
    http.on("POST", "/move", HTTPResponse(status: 201, json: #"{"id":"moved"}"#))
    http.on("PATCH", "/me/messages/", HTTPResponse(status: 200, json: #"{"id":"m3","isRead":true}"#))

    try await provider.archive(threadID: "CONV-A")
    let moves = http.requests(matching: "/move")
    #expect(moves.map(\.url.absoluteString) == [
        "https://graph.microsoft.com/v1.0/me/messages/m1/move",
        "https://graph.microsoft.com/v1.0/me/messages/m3/move",
    ])
    #expect(moves.allSatisfy { $0.json["destinationId"] as? String == "archive" })
    #expect(http.requests.allSatisfy { $0.method != "DELETE" })

    try await provider.markRead(threadID: "CONV-A")
    let patches = http.requests.filter { $0.method == "PATCH" }
    #expect(patches.map(\.url.absoluteString) == ["https://graph.microsoft.com/v1.0/me/messages/m3"])
    #expect(patches.first?.json["isRead"] as? Bool == true)
}

@Test func unauthorizedRefreshesOnceAndThrottlingWaits() async throws {
    let http = FakeHTTP()
    let clock = FakeClock()
    let store = InMemoryTokenStore([account.email: "RT"])
    http.on("POST", "/token", HTTPResponse(status: 200, json: #"{"access_token":"AT-1","expires_in":3600}"#),
            HTTPResponse(status: 200, json: #"{"access_token":"AT-2","expires_in":3600}"#))
    http.on("GET", "/v1.0/me?$select=", meProfile)
    http.on("GET", "conversationId eq 'CONV-A'",
            HTTPResponse(status: 401, json: #"{"error":{"code":"InvalidAuthenticationToken","message":"Access token has expired."}}"#),
            HTTPResponse(status: 429, headers: ["Retry-After": "7"], json: #"{"error":{"code":"TooManyRequests"}}"#),
            page([tutorAsk]))
    let auth = makeAuth(http, clock: clock, store: store)
    let provider = OutlookGraphProvider(account: account, auth: auth, http: http, sleep: { clock.sleep($0) })

    let thread = try await provider.fetchThread(id: "CONV-A")
    #expect(thread.messages.map(\.id) == ["m1"])
    let calls = http.requests(matching: "conversationId eq 'CONV-A'")
    #expect(calls.map { $0.headers["Authorization"] } == ["Bearer AT-1", "Bearer AT-2", "Bearer AT-2"])
    #expect(clock.sleeps == [7])

    // A second 401 in a row is not retried forever.
    let http2 = FakeHTTP()
    let provider2 = signedInProvider(http2)
    http2.on("GET", "conversationId eq", HTTPResponse(status: 401, json: #"{"error":{"message":"nope"}}"#))
    await #expect(throws: MailError.self) { try await provider2.fetchThread(id: "CONV-A") }
    #expect(http2.requests(matching: "conversationId eq").count == 2)
}

@Test func retryAfterParsing() {
    #expect(OutlookGraphProvider.retryDelay(HTTPResponse(status: 429, headers: ["retry-after": "3"]), attempt: 1) == 3)
    #expect(OutlookGraphProvider.retryDelay(HTTPResponse(status: 429, headers: ["Retry-After": "9999"]), attempt: 1) == 120)
    #expect(OutlookGraphProvider.retryDelay(HTTPResponse(status: 503), attempt: 2) == 4)
}

@Test func bodyCleanerCutsOutlookQuotesAndCapsLength() {
    let outlook = "Sounds good, see you then.\r\n\r\nGet Outlook for iOS\r\n________________________________\r\nFrom: Sam <s@x.com>\r\nSent: Monday\r\nOld text"
    #expect(OutlookBodyCleaner.clean(outlook, isHTML: false) == "Sounds good, see you then.")
    let original = "Thanks\n-----Original Message-----\nFrom: x"
    #expect(OutlookBodyCleaner.clean(original, isHTML: false) == "Thanks")
    let signature = "See attached.\n-- \nPriya | Tutor | 0400 000 000"
    #expect(OutlookBodyCleaner.clean(signature, isHTML: false) == "See attached.")
    let html = "<html><head><style>p{}</style></head><body><p>Hi&nbsp;Alex &amp; team</p><br><p>Due 1 Dec</p><div id=\"divRplyFwdMsg\">From: old</div></body></html>"
    #expect(OutlookBodyCleaner.clean(html, isHTML: true) == "Hi Alex & team\n\nDue 1 Dec")
    let long = String(repeating: "word ", count: 5000)
    let capped = OutlookBodyCleaner.clean(long, isHTML: false)
    #expect(capped.count <= OutlookBodyCleaner.limit + 3)
    #expect(BodyText.wasCut(capped))
    #expect(GraphParsing.isNoReply("no-reply@moodle.northfield.example"))
    #expect(!GraphParsing.isNoReply("nadia@juniperskincare.example"))
}

@Test func listRefusingUniqueBodyIsRetriedWithoutIt() async throws {
    let http = FakeHTTP()
    let provider = signedInProvider(http)
    http.on("GET", "uniqueBody", HTTPResponse(status: 400, json: #"{"error":{"code":"ErrorInvalidProperty","message":"uniqueBody not allowed"}}"#))
    http.on("GET", "conversationId eq 'CONV-A'", page([tutorAsk]))
    let thread = try await provider.fetchThread(id: "CONV-A")
    #expect(thread.messages.map(\.id) == ["m1"])
    let calls = http.requests(matching: "conversationId eq 'CONV-A'")
    #expect(calls.count == 2)
    #expect(calls[1].url.absoluteString.contains("body%2CisRead"))
    #expect(!calls[1].url.absoluteString.contains("uniqueBody"))
}

@Test func replyToTheSenderOnlyUsesReply() async throws {
    let http = FakeHTTP()
    let provider = signedInProvider(http)
    http.on("GET", "conversationId eq 'CONV-A'", page([tutorAsk, myReply, tutorFollowUp]))
    http.on("POST", "/reply", HTTPResponse(status: 202))
    _ = try await provider.sendReply(threadID: "CONV-A", body: "Thanks", replyAll: false, attachments: [])
    #expect(http.requests(matching: "/m3/reply").first?.url.absoluteString == "https://graph.microsoft.com/v1.0/me/messages/m3/reply")
    #expect(http.requests(matching: "/replyAll").isEmpty)
}

@Test func markUnreadPatchesTheNewestAndStarFlags() async throws {
    let http = FakeHTTP()
    let provider = signedInProvider(http)
    http.on("GET", "conversationId eq 'CONV-A'", page([tutorAsk, myReply, tutorFollowUp]))
    http.on("PATCH", "/me/messages/", HTTPResponse(status: 200, json: "{}"))
    try await provider.markUnread(threadID: "CONV-A")
    let unread = http.requests(matching: "/me/messages/m3")
    #expect(unread.count == 1)
    #expect(unread.first?.json["isRead"] as? Bool == false)

    try await provider.setStarred(threadID: "CONV-A", true)
    let flagged = http.requests(matching: "/me/messages/m3").last
    #expect((flagged?.json["flag"] as? [String: Any])?["flagStatus"] as? String == "flagged")

    try await provider.setStarred(threadID: "CONV-A", false)
    let cleared = http.requests(matching: "/me/messages/").filter { $0.method == "PATCH" && ($0.json["flag"] as? [String: Any])?["flagStatus"] as? String == "notFlagged" }
    #expect(cleared.count == 3, "every message of the conversation loses its flag")
}

@Test func attachmentsSayToUseOutlook() async throws {
    let provider = signedInProvider(FakeHTTP())
    await #expect(throws: MailError("Open it in Outlook for now.")) { _ = try await provider.attachment(messageID: "m1", attachmentID: "a", name: "x.pdf") }
}

// MARK: Search

@Test func searchAsksGraphWithKQLAndNoOrderingThenFetchesWholeConversations() async throws {
    let http = FakeHTTP()
    let provider = signedInProvider(http)
    // Graph hands hits back newest sent first; the follow-up is the hit, the ask and the reply come with its conversation.
    http.on("GET", "$search=", page([tutorFollowUp, weird]))
    http.on("GET", "conversationId eq 'CONV-A'", page([tutorAsk, tutorFollowUp, myReply, draft]))
    http.on("GET", "conversationId eq '\(weirdConversation)'", page([weird]))

    let found = try await provider.search("from:tutor@northfield.example references", limit: 30)
    // Graph decides what the words match; every hit it sends is kept, newest conversation first.
    #expect(found.map(\.id) == ["CONV-A", weirdConversation])
    let request = try #require(http.requests(matching: "$search=").first)
    let decoded = request.url.absoluteString.removingPercentEncoding ?? ""
    #expect(decoded.contains(#"$search="references from:tutor@northfield.example""#))
    #expect(!decoded.contains("$orderby"))
    #expect(!decoded.contains("$filter"))
    #expect(decoded.hasPrefix("https://graph.microsoft.com/v1.0/me/messages?"))
    #expect(found.first?.messages.map(\.id) == ["m1", "m2", "m3"], "the whole conversation, the user's reply included")
}

@Test func searchSortsNewestFirstAndChecksUnreadAndDatesItself() async throws {
    let http = FakeHTTP()
    let provider = signedInProvider(http)
    http.on("GET", "$search=", page([weird, tutorFollowUp, tutorAsk]))
    http.on("GET", "conversationId eq 'CONV-A'", page([tutorAsk, tutorFollowUp, myReply]))
    http.on("GET", "conversationId eq '\(weirdConversation)'", page([weird]))

    // Both conversations hold an unread hit; Graph's order is not trusted, newest comes first.
    let unread = try await provider.search("lunch is:unread", limit: 30)
    #expect(unread.map(\.id) == ["CONV-A", weirdConversation])
    let decoded = http.requests(matching: "$search=").first?.url.absoluteString.removingPercentEncoding ?? ""
    #expect(decoded.contains(#"$search="lunch""#), "is:unread is not KQL: it is checked here")

    // after: 2026-11-24 in Sydney leaves out the lunch message of the 23rd (11 am Sydney).
    let recent = try await provider.search("lunch after:2026-11-24", limit: 30)
    #expect(recent.map(\.id) == ["CONV-A"])
}

@Test func searchQuotesPhrasesAndNarrowsToAFolder() async throws {
    #expect(OutlookGraphProvider.kql(MailQuery(#"subject:"group report" -draft has:attachment"#)) == #"subject:\"group report\" hasAttachments:true -draft"#)
    #expect(OutlookGraphProvider.kql(MailQuery("to:priya \"Friday 28\"")) == #"\"Friday 28\" recipients:priya"#)
    #expect(OutlookGraphProvider.kql(MailQuery("is:unread before:2026-01-01")) == nil, "Graph needs a word")
    #expect(OutlookGraphProvider.folderPath(MailQuery("in:sent report")) == "/me/mailFolders/sentitems/messages")
    #expect(OutlookGraphProvider.folderPath(MailQuery("-in:inbox -in:sent -in:drafts -in:spam -in:trash report")) == "/me/mailFolders/archive/messages")
    #expect(OutlookGraphProvider.folderPath(MailQuery("-in:inbox report")) == nil)

    let http = FakeHTTP()
    let provider = signedInProvider(http)
    http.on("GET", "$search=", page([]))
    _ = try await provider.search("in:sent \"group report\"", limit: 10)
    let decoded = http.requests(matching: "$search=").first?.url.absoluteString.removingPercentEncoding ?? ""
    #expect(decoded.contains(#"/me/mailFolders/sentitems/messages?$search="\"group report\"""#))
    #expect(decoded.contains("$top=25"))
}

@Test func aSearchGraphCannotTakeAsksNothing() async throws {
    let http = FakeHTTP()
    let provider = signedInProvider(http)
    for query in ["is:important invoice", "label:work invoice", "invoice OR receipt", "   "] {
        #expect(try await provider.search(query, limit: 30).isEmpty, "\(query)")
    }
    #expect(http.requests(matching: "/me/messages").isEmpty && http.requests(matching: "/mailFolders/").isEmpty)
}

@Test func folderAndStarredViewsPopulateAndPreserveStars() async throws {
    let http = FakeHTTP()
    let provider = signedInProvider(http)
    let flaggedMessage = #"{"id":"M1","conversationId":"C1","subject":"Flagged note","from":{"emailAddress":{"name":"Sam","address":"sam@example.test"}},"receivedDateTime":"2026-12-10T01:00:00Z","bodyPreview":"hi","isRead":true,"isDraft":false,"flag":{"flagStatus":"flagged"}}"#
    http.on("GET", "flag%2FflagStatus", HTTPResponse(status: 200, json: "{\"value\":[\(flaggedMessage)]}"))
    http.on("GET", "conversationId", HTTPResponse(status: 200, json: "{\"value\":[\(flaggedMessage)]}"))
    let starred = try await provider.search("is:starred", limit: 10)
    #expect(starred.count == 1)
    #expect(starred.first?.isStarred == true)

    let sentURL = OutlookGraphProvider.searchURL(MailQuery("in:sent newer_than:60d"), top: 25)
    #expect(sentURL?.absoluteString.contains("/me/mailFolders/sentitems/messages") == true)
    let archivedURL = OutlookGraphProvider.searchURL(MailQuery("-in:inbox -in:sent"), top: 25)
    #expect(archivedURL?.absoluteString.contains("/me/mailFolders/archive/messages") == true)
}

@Test func aSearchThatGraphRefusesSaysWhy() async throws {
    let http = FakeHTTP()
    let provider = signedInProvider(http)
    http.on("GET", "$search=", HTTPResponse(status: 400, json: #"{"error":{"code":"BadRequest","message":"Syntax error"}}"#))
    await #expect(throws: MailError("Outlook: Syntax error")) { _ = try await provider.search("invoice", limit: 10) }
}

@Test func newEmailCarriesBccAndSmallFiles() async throws {
    let http = FakeHTTP()
    let provider = signedInProvider(http)
    http.on("POST", "/sendMail", HTTPResponse(status: 202))
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-outlook-\(UUID().uuidString).txt")
    try Data("hello".utf8).write(to: file)
    _ = try await provider.sendNew(to: ["a@x.example"], cc: [], bcc: ["b@y.example"], subject: "Hi", body: "Hello", attachments: [file])
    let message = try #require(http.requests(matching: "/sendMail").first?.json["message"] as? [String: Any])
    #expect((message["bccRecipients"] as? [[String: Any]])?.count == 1)
    let files = try #require(message["attachments"] as? [[String: Any]])
    #expect(files.first?["contentBytes"] as? String == Data("hello".utf8).base64EncodedString())
    #expect(files.first?["@odata.type"] as? String == "#microsoft.graph.fileAttachment")
}

@Test func outlookKeepsTheQuotedEarlierMailItCuts() {
    let reply = "Yes, Friday works.\n\n________________________________\nFrom: Sam Example <sam@example.test>\nSent: Thursday\nSubject: Friday?\n\nAre you free Friday?"
    #expect(OutlookBodyCleaner.clean(reply, isHTML: false) == "Yes, Friday works.")
    #expect(OutlookBodyCleaner.quoted(reply, isHTML: false)?.contains("Are you free Friday?") == true)
    #expect(OutlookBodyCleaner.quoted("Just a note.", isHTML: false) == nil)
    let html = #"<div>Yes.</div><div id="divRplyFwdMsg">From: Sam</div><div>Are you free Friday?</div>"#
    #expect(OutlookBodyCleaner.clean(html, isHTML: true) == "Yes.")
    #expect(OutlookBodyCleaner.quoted(html, isHTML: true)?.contains("Are you free Friday?") == true)
}

@Test func unsentDraftsComeFromTheDraftsFolderWithoutTheirText() async throws {
    let http = FakeHTTP()
    let provider = signedInProvider(http)
    http.on("GET", "/me/mailFolders/drafts/messages", page([draft]))
    let drafts = try #require(try await provider.unsentDrafts(limit: 10))
    #expect(drafts.map(\.to) == [["Alex Chen"]] && drafts.first?.subject == "RE: Economics group report")
    #expect(drafts.first?.webURL != nil)
    let asked = try #require(http.requests.first { $0.url.absoluteString.contains("mailFolders/drafts") }).url.absoluteString
    #expect(!asked.contains("body"))
}
