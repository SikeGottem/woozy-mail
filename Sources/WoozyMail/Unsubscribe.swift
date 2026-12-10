// Unsubscribe from a newsletter: reads the sender's List-Unsubscribe headers (RFC 2369, RFC 8058), and does the one thing they offer only on a click.
import Foundation
import AppKit
import SwiftUI
import WoozyMailCore

/// What a message's own List-Unsubscribe headers offer. Only ever built from the headers: a link in the email body is never used.
struct UnsubscribeOffer: Equatable {
    /// A filled-in email to the sender's unsubscribe address, from a mailto: entry. Never sent by itself.
    struct Mail: Equatable {
        var to: String
        var subject: String
        var body: String
    }

    /// An https address that takes the RFC 8058 one-click POST: the sender also sent `List-Unsubscribe-Post: List-Unsubscribe=One-Click`.
    var oneClick: URL?
    /// The first https address, to open in the browser.
    var web: URL?
    /// A plain http address: opened in the browser at most, never posted to.
    var insecure: URL?
    var mail: Mail?

    /// What a click does, best first: one-click, an https page, an email, a plain http page.
    enum Action: Equatable {
        case oneClick(URL)
        case openPage(URL)
        case compose(Mail)
    }

    var action: Action? {
        if let oneClick { return .oneClick(oneClick) }
        if let web { return .openPage(web) }
        if let mail { return .compose(mail) }
        if let insecure { return .openPage(insecure) }
        return nil
    }

    /// The page to open when the one-click did not work.
    var page: URL? { web ?? oneClick ?? insecure }

    /// The offer in the two header values, or nil when they offer nothing usable.
    static func parse(listUnsubscribe: String?, post: String?) -> UnsubscribeOffer? {
        guard let value = listUnsubscribe, !value.isEmpty else { return nil }
        var offer = UnsubscribeOffer()
        let oneClickSaid = (post ?? "").lowercased().replacingOccurrences(of: " ", with: "").contains("list-unsubscribe=one-click")
        for uri in entries(in: value) {
            guard let parts = URLComponents(string: uri), let scheme = parts.scheme?.lowercased() else { continue }
            switch scheme {
            case "https", "http":
                guard let url = parts.url, let host = parts.host, parts.user == nil, parts.password == nil, publicLooking(host) else { continue }
                if scheme == "https" {
                    if offer.web == nil { offer.web = url }
                    if oneClickSaid && offer.oneClick == nil { offer.oneClick = url }
                } else if offer.insecure == nil {
                    offer.insecure = url
                }
            case "mailto":
                if offer.mail == nil { offer.mail = mail(parts) }
            default:
                continue
            }
        }
        return offer.action == nil ? nil : offer
    }

    /// Each `<...>` entry, with any spaces and line breaks inside it taken out (an address has none).
    static func entries(in header: String) -> [String] {
        var found: [String] = []
        var rest = Substring(header)
        while let open = rest.firstIndex(of: "<"), let close = rest[open...].firstIndex(of: ">") {
            let inside = rest[rest.index(after: open)..<close].filter { !$0.isWhitespace }
            if !inside.isEmpty { found.append(String(inside)) }
            rest = rest[rest.index(after: close)...]
        }
        return found
    }

    /// A mailto: entry as a filled-in email: its address, and the subject and body from its query. Anything else in the query
    /// (cc, bcc, other headers) is left out. Nil when the address is not one.
    static func mail(_ parts: URLComponents) -> Mail? {
        let address = parts.percentEncodedPath.removingPercentEncoding ?? parts.path
        let valid = Recipients.read(address).valid
        guard !valid.isEmpty, valid.count <= 3 else { return nil }
        func field(_ name: String) -> String {
            parts.queryItems?.first { $0.name.lowercased() == name }?.value ?? ""
        }
        // A subject is one line; a body keeps its lines but not control characters.
        let subject = field("subject").map { $0.isNewline || $0.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) } ? " " : String($0) }.joined()
        let body = field("body").filter { $0.isNewline || !$0.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) } }
        return Mail(to: valid.joined(separator: ", "), subject: String(subject.prefix(200)).trimmingCharacters(in: .whitespaces),
                    body: String(body.prefix(2000)))
    }

    /// A real-looking public host name: not an IP address, localhost, a name with no dot or one for a private network. A header
    /// is the sender's word, and a POST must never be steered at this Mac or the network it is on.
    static func publicLooking(_ host: String) -> Bool {
        let name = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard name.contains("."), !name.contains(":"), name.count <= 253 else { return false }
        if name.allSatisfy({ $0.isNumber || $0 == "." }) { return false }
        for suffix in [".local", ".localhost", ".internal", ".lan", ".home", ".corp", ".intranet", ".test"] where name.hasSuffix(suffix) { return false }
        return name != "localhost"
    }

    /// The RFC 8058 request: a POST of `List-Unsubscribe=One-Click` as a form, with no cookies and nothing about the user.
    static func oneClickRequest(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data("List-Unsubscribe=One-Click".utf8)
        request.httpShouldHandleCookies = false
        return request
    }
}

/// Sends the one-click POST and says the status code. Tests hand in a fake; the live one never follows a redirect.
protocol UnsubscribeSending: Sendable {
    func send(_ request: URLRequest) async throws -> Int
}

struct URLSessionUnsubscribeSender: UnsubscribeSending {
    private final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    }

    func send(_ request: URLRequest) async throws -> Int {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 20
        let session = URLSession(configuration: configuration, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (_, response) = try await session.data(for: request)
        return (response as? HTTPURLResponse)?.statusCode ?? 0
    }
}

/// Where each email's Unsubscribe stands, by thread key. Nothing here acts without a click.
@MainActor @Observable
final class UnsubscribeState {
    enum Step: Equatable {
        case confirming
        case sending
        case done
        case failed(String)
    }

    var steps: [String: Step] = [:]
    @ObservationIgnored var sender: UnsubscribeSending = URLSessionUnsubscribeSender()
    @ObservationIgnored var openPage: (URL) -> Void = { NSWorkspace.shared.open($0) }

    /// Sends the POST for a confirmed one-click unsubscribe and records how it went. 2xx is done; anything else is a plain failure.
    func send(_ url: URL, for key: String) async {
        guard steps[key] == .confirming else { return }
        steps[key] = .sending
        do {
            let status = try await sender.send(UnsubscribeOffer.oneClickRequest(url))
            steps[key] = (200..<300).contains(status) ? .done : .failed("They didn't take it.")
        } catch {
            steps[key] = .failed("Couldn't reach them.")
        }
    }
}

extension AppModel {
    /// The newest incoming message's offer, from its headers alone.
    func unsubscribeOffer(for row: InboxRow) -> UnsubscribeOffer? {
        guard let message = row.thread.lastIncoming else { return nil }
        return UnsubscribeOffer.parse(listUnsubscribe: message.listUnsubscribe, post: message.listUnsubscribePost)
    }

    /// Unsubscribe was clicked. One-click asks first; a page opens in the browser; an email opens in compose, unsent.
    func unsubscribeClick(_ row: InboxRow) {
        guard let action = unsubscribeOffer(for: row)?.action else { return }
        switch action {
        case .oneClick: unsubscribe.steps[row.id] = .confirming
        case .openPage(let url): unsubscribe.openPage(url)
        case .compose(let mail):
            guard compose.isEmpty else {
                showToast("Send or discard the email you're writing first.")
                startCompose()
                return
            }
            show(.mail)
            commandOpen = false
            compose.startPrefilled(accountID: row.thread.accountID, to: mail.to, subject: mail.subject, body: mail.body)
        }
    }

    func confirmUnsubscribe(_ row: InboxRow) async {
        guard case .oneClick(let url)? = unsubscribeOffer(for: row)?.action else { return }
        await unsubscribe.send(url, for: row.id)
    }

    func cancelUnsubscribe(_ row: InboxRow) { unsubscribe.steps[row.id] = nil }

    func openUnsubscribePage(_ row: InboxRow) {
        if let page = unsubscribeOffer(for: row)?.page { unsubscribe.openPage(page) }
    }
}

/// The quiet Unsubscribe line under the sender, only on mail whose headers offer it.
struct UnsubscribeLine: View {
    @Bindable var model: AppModel
    var row: InboxRow
    @Environment(\.ink) private var ink

    var body: some View {
        if let offer = model.unsubscribeOffer(for: row) {
            let step = model.unsubscribe.steps[row.id]
            let name = (row.thread.lastIncoming?.from.displayName).flatMap { $0.isEmpty ? nil : $0 } ?? "this sender"
            HStack(spacing: Space.m) {
                switch step {
                case nil:
                    TextButton(title: "Unsubscribe", tone: .quiet, help: "Stops this sender's emails. Only the sender's own unsubscribe address is used.") {
                        model.unsubscribeClick(row)
                    }
                case .confirming:
                    Text("Unsubscribe from \(name)?").type(.note).foregroundStyle(ink.secondary).lineLimit(1)
                    TextButton(title: "Unsubscribe", tone: .accent) { Task { await model.confirmUnsubscribe(row) } }
                    TextButton(title: "Cancel", tone: .quiet) { model.cancelUnsubscribe(row) }
                case .sending:
                    TextButton(title: "Unsubscribing…", tone: .quiet, busy: true) {}
                case .done:
                    Text("Unsubscribed").type(.note, .semibold).foregroundStyle(ink.secondary)
                    if !model.isArchived(row.id) {
                        TextButton(title: "Archive it too", tone: .accent, help: "Archive, E") { Task { await model.archive(row.id) } }
                    }
                case .failed(let why):
                    Text("\(why) You're still subscribed.").type(.note).foregroundStyle(ink.red).lineLimit(2)
                    if offer.page != nil {
                        TextButton(title: "Open the page", tone: .accent, leaves: true) { model.openUnsubscribePage(row) }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain)
        }
    }
}
