// Tests that the web view's own hover script reports the link under the pointer although the email's scripts are off, and that the quote class shows hidden quoted mail.
import AppKit
import Testing
import WebKit
@testable import WoozyMail
import WoozyMailCore

@MainActor @Suite(.serialized) struct WebLinkHover {
    private func loaded(_ html: String) async throws -> PassThroughWebView {
        _ = NSApplication.shared
        let view = WebViews.make()
        view.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        let loader = Loader()
        view.navigationDelegate = loader
        view.loadHTMLString(html, baseURL: nil)
        try await loader.finished()
        return view
    }

    final class Loader: NSObject, WKNavigationDelegate {
        private var continuation: CheckedContinuation<Void, Error>?
        func finished() async throws { try await withCheckedThrowingContinuation { continuation = $0 } }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { continuation?.resume(); continuation = nil }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { continuation?.resume(throwing: error); continuation = nil }
    }

    @Test func hoveringALinkReportsItsAddressAndWords() async throws {
        let page = BodyHTML.document(for: #"<p><a id="l" href="https://example.co/login">example.com</a></p>"#)
        let view = try await loaded(page)
        nonisolated(unsafe) var heard: [[String: Any]] = []
        view.links.onMessage = { if let body = $0 as? [String: Any] { heard.append(body) } }
        _ = try await view.evaluateJavaScript("document.getElementById('l').dispatchEvent(new MouseEvent('mouseover', { bubbles: true }))", in: nil, contentWorld: .defaultClient)
        for _ in 0..<40 where heard.isEmpty { try await Task.sleep(for: .milliseconds(25)) }
        #expect(heard.first?["href"] as? String == "https://example.co/login")
        #expect(heard.first?["text"] as? String == "example.com")
        _ = try await view.evaluateJavaScript("document.getElementById('l').dispatchEvent(new MouseEvent('mouseout', { bubbles: true }))", in: nil, contentWorld: .defaultClient)
        for _ in 0..<40 where heard.count < 2 { try await Task.sleep(for: .milliseconds(25)) }
        #expect(heard.count == 2 && heard[1]["href"] == nil)
    }

    @Test func theEmailsOwnScriptsStillCannotRun() async throws {
        let page = BodyHTML.document(for: "<p id=\"p\">x</p>") + "<script>document.title='ran'</script>"
        let view = try await loaded(page)
        #expect(view.title != "ran")
        let sees = try await view.evaluateJavaScript("typeof window.webkit === 'undefined' || typeof window.webkit.messageHandlers === 'undefined' || !window.webkit.messageHandlers.wmLink")
        #expect(sees as? Bool == true, "our message handler lives in its own world, not the email's")
    }

    @Test func theQuoteClassShowsHiddenQuotedMail() async throws {
        let page = BodyHTML.document(for: #"<p>Yes.</p><div id="q" class="gmail_quote">older mail</div>"#)
        let view = try await loaded(page)
        let hidden = "getComputedStyle(document.getElementById('q')).display"
        #expect(try await view.evaluateJavaScript(hidden) as? String == "none")
        _ = try await view.evaluateJavaScript("document.documentElement.classList.toggle('wm-quotes', true)")
        #expect(try await view.evaluateJavaScript(hidden) as? String == "block")
    }
}
