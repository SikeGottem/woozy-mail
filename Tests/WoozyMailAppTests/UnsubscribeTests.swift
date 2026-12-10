// Tests Unsubscribe: List-Unsubscribe parsing, the RFC 8058 one-click POST against a fake sender, and that clicks (never the body) drive it.
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCore

private final class FakeSender: UnsubscribeSending, @unchecked Sendable {
    var requests: [URLRequest] = []
    var status = 200
    var fails = false
    func send(_ request: URLRequest) async throws -> Int {
        requests.append(request)
        if fails { throw URLError(.notConnectedToInternet) }
        return status
    }
}

private final class Opened { var urls: [URL] = [] }

struct UnsubscribeParsingTests {
    @Test func oneClickNeedsThePostHeader() {
        let h = "<https://news.example.com/u/1>"
        #expect(UnsubscribeOffer.parse(listUnsubscribe: h, post: "List-Unsubscribe=One-Click")?.action == .oneClick(URL(string: "https://news.example.com/u/1")!))
        #expect(UnsubscribeOffer.parse(listUnsubscribe: h, post: nil)?.action == .openPage(URL(string: "https://news.example.com/u/1")!))
    }

    @Test func severalEntriesWithSpacesAndFolds() {
        let h = "  <mailto:stop@example.com?subject=Unsubscribe> ,\r\n <https://news.example.com/u/\r\n 2>  "
        let offer = UnsubscribeOffer.parse(listUnsubscribe: h, post: " List-Unsubscribe=One-Click ")
        #expect(offer?.oneClick == URL(string: "https://news.example.com/u/2"))
        #expect(offer?.mail?.to == "stop@example.com")
        #expect(offer?.mail?.subject == "Unsubscribe")
    }

    @Test func mailtoQueryGivesSubjectAndBody() {
        let offer = UnsubscribeOffer.parse(listUnsubscribe: "<mailto:stop@example.org?subject=Please%20stop&body=Remove%20me%0AThanks&cc=x@example.org>", post: nil)
        #expect(offer?.action == .compose(.init(to: "stop@example.org", subject: "Please stop", body: "Remove me\nThanks")))
    }

    @Test func plainHttpIsOnlyOpenedNeverPosted() {
        let offer = UnsubscribeOffer.parse(listUnsubscribe: "<http://news.example.com/u>", post: "List-Unsubscribe=One-Click")
        #expect(offer?.oneClick == nil)
        #expect(offer?.action == .openPage(URL(string: "http://news.example.com/u")!))
    }

    @Test func httpsBeatsMailAndMailBeatsHttp() {
        #expect(UnsubscribeOffer.parse(listUnsubscribe: "<mailto:a@example.com>, <https://e.example.com/x>", post: nil)?.action == .openPage(URL(string: "https://e.example.com/x")!))
        #expect(UnsubscribeOffer.parse(listUnsubscribe: "<http://e.example.com/x>, <mailto:a@example.com>", post: nil)?.action == .compose(.init(to: "a@example.com", subject: "", body: "")))
    }

    @Test func refusesLocalHostsOddSchemesAndEmpty() {
        for h in ["<https://localhost/u>", "<https://127.0.0.1/u>", "<https://192.168.1.1/u>", "<https://[::1]/u>", "<https://printer.local/u>",
                  "<https://user:pw@news.example.com/u>", "<javascript:alert(1)>", "<ftp://news.example.com/u>", "<mailto:not-an-address>", "", "  "] {
            #expect(UnsubscribeOffer.parse(listUnsubscribe: h, post: "List-Unsubscribe=One-Click") == nil, "\(h)")
        }
        #expect(UnsubscribeOffer.parse(listUnsubscribe: nil, post: nil) == nil)
    }

    @Test func subjectCannotCarryALineBreak() {
        let offer = UnsubscribeOffer.parse(listUnsubscribe: "<mailto:a@example.com?subject=hi%0D%0ABcc:%20x@example.com>", post: nil)
        #expect(offer?.mail?.subject.contains("\n") == false)
    }

    @Test func requestIsTheRFC8058Post() {
        let r = UnsubscribeOffer.oneClickRequest(URL(string: "https://news.example.com/u/1")!)
        #expect(r.httpMethod == "POST")
        #expect(r.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded")
        #expect(String(data: r.httpBody ?? Data(), encoding: .utf8) == "List-Unsubscribe=One-Click")
        #expect(r.httpShouldHandleCookies == false)
    }
}

@MainActor
struct UnsubscribeFlowTests {
    private let key = "\(SampleMailService.freelance.id)/bulk-1"

    private func make() -> (AppModel, FakeSender, Opened) {
        let sample = SampleMailService(scenario: .standard, now: snapshotNow, draftDelay: .zero)
        let model = AppModel(service: sample, clock: { snapshotNow })
        model.archiveGrace = .zero
        model.autoDraft = false
        model.apply(sample.current)
        let sender = FakeSender()
        let opened = Opened()
        model.unsubscribe.sender = sender
        model.unsubscribe.openPage = { opened.urls.append($0) }
        return (model, sender, opened)
    }

    @Test func oneClickAsksFirstThenPostsOnConfirm() async throws {
        let (model, sender, _) = make()
        let row = try #require(model.row(key))
        model.unsubscribeClick(row)
        #expect(model.unsubscribe.steps[key] == .confirming)
        #expect(sender.requests.isEmpty)
        await model.confirmUnsubscribe(row)
        #expect(sender.requests.count == 1)
        #expect(sender.requests[0].url?.host == "news.example.com")
        #expect(model.unsubscribe.steps[key] == .done)
    }

    @Test func cancelSendsNothing() async throws {
        let (model, sender, _) = make()
        let row = try #require(model.row(key))
        model.unsubscribeClick(row)
        model.cancelUnsubscribe(row)
        await model.confirmUnsubscribe(row)
        #expect(sender.requests.isEmpty)
        #expect(model.unsubscribe.steps[key] == nil)
    }

    @Test func aRefusalOrNoNetworkIsAPlainFailureWithAPage() async throws {
        let (model, sender, opened) = make()
        let row = try #require(model.row(key))
        sender.status = 500
        model.unsubscribeClick(row)
        await model.confirmUnsubscribe(row)
        guard case .failed? = model.unsubscribe.steps[key] else { Issue.record("not failed"); return }
        sender.fails = true
        model.unsubscribe.steps[key] = .confirming
        await model.confirmUnsubscribe(row)
        guard case .failed? = model.unsubscribe.steps[key] else { Issue.record("not failed"); return }
        model.openUnsubscribePage(row)
        #expect(opened.urls == [URL(string: "https://news.example.com/unsubscribe/one-click?u=demo")!])
    }

    @Test func webOnlyOpensTheBrowserAndFetchesNothing() throws {
        let (model, sender, opened) = make()
        let row = try #require(model.row("\(SampleMailService.personal.id)/bulk-7") ?? model.row("\(SampleMailService.freelance.id)/bulk-7"))
        model.unsubscribeClick(row)
        #expect(opened.urls.count == 1)
        #expect(sender.requests.isEmpty)
        #expect(model.unsubscribe.steps[row.id] == nil)
    }

    @Test func mailtoOpensComposeFilledAndUnsent() throws {
        let (model, sender, _) = make()
        let row = try #require(model.row("\(SampleMailService.personal.id)/bulk-3") ?? model.row("\(SampleMailService.freelance.id)/bulk-3"))
        model.unsubscribeClick(row)
        #expect(model.compose.isOpen)
        #expect(model.compose.to == "unsubscribe@billing.example.com")
        #expect(model.compose.subject == "Unsubscribe me")
        #expect(model.compose.body == "Please stop these emails.")
        #expect(model.compose.accountID == row.thread.accountID)
        #expect(!model.compose.sending)
        #expect(sender.requests.isEmpty)
    }

    @Test func unsubscribingAloneNeverArchives() async throws {
        let (model, _, _) = make()
        let row = try #require(model.row(key))
        model.unsubscribeClick(row)
        await model.confirmUnsubscribe(row)
        #expect(!model.hiddenKeys.contains(key))
        #expect(!model.isArchived(key))
    }

    @Test func nothingOfferedWithoutHeaders() throws {
        let (model, _, _) = make()
        let row = try #require(model.row("\(SampleMailService.personal.id)/bulk-0") ?? model.row("\(SampleMailService.freelance.id)/bulk-0"))
        #expect(model.unsubscribeOffer(for: row) == nil)
    }
}
