// Shows a designed email (newsletter, receipt) in its own layout on a white card: a web view with scripting off, no cookies and nothing kept after quitting, sized to its content, that hands scrolling to the reading pane and opens links in the browser. One web view is kept started ahead of time so opening an email doesn't wait for it.
import AppKit
import SwiftUI
import WebKit
import WoozyMailCore

/// The email page on a white card. Emails are designed for a white page, so the card stays white in dark mode too.
struct HTMLBody: View {
    /// A complete page from `BodyHTML.document`.
    var page: String
    /// The message's id. Its last measured height is remembered under it, so a reopened email starts at the right size.
    var key: String
    /// The earlier mail quoted under a reply, hidden unless asked for.
    var showQuotes = false
    @Environment(\.ink) private var ink
    @State private var height: CGFloat

    init(page: String, key: String, showQuotes: Bool = false) {
        self.page = page
        self.key = key
        self.showQuotes = showQuotes
        _height = State(initialValue: WebViews.heights[key] ?? 240)
    }

    var body: some View {
        WebBody(page: page, showQuotes: showQuotes, height: $height)
            .onChange(of: height) { _, now in WebViews.heights[key] = now }
            .frame(height: height)
            .frame(maxWidth: .infinity)
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: ink.radius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: ink.radius.card, style: .continuous).strokeBorder(ink.rule, lineWidth: Stroke.edge(ink)))
            .accessibilityLabel("Email in the sender's layout")
    }
}

private struct WebBody: NSViewRepresentable {
    var page: String
    var showQuotes = false
    @Binding var height: CGFloat

    func makeCoordinator() -> Coordinator { Coordinator(height: $height) }

    func makeNSView(context: Context) -> WKWebView {
        PageTiming.mark("web view asked for")
        let view = WebViews.take()
        view.navigationDelegate = context.coordinator
        view.onWidthChange = { [weak coordinator = context.coordinator] in coordinator?.measureSoon() }
        view.links.onMessage = { [weak coordinator = context.coordinator] body in coordinator?.linkMessage(body) }
        context.coordinator.view = view
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        context.coordinator.quotesShown = showQuotes
        guard context.coordinator.loaded != page else { context.coordinator.applyQuotes(); return }
        context.coordinator.loaded = page
        view.loadHTMLString(page, baseURL: nil)
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        var height: Binding<CGFloat>
        var loaded: String?
        var quotesShown = false
        private var quotesApplied = false
        /// The link under the pointer: its address and the words it shows. A click needs the words, which the navigation does not carry.
        private var hovered: (href: String, text: String)?
        weak var view: WKWebView?
        private var generation = 0

        init(height: Binding<CGFloat>) { self.height = height }

        /// Only the page we loaded may show. A clicked link opens in the browser; every other navigation is refused, so an
        /// email can never take the pane somewhere else.
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            if action.navigationType == .linkActivated {
                if let url = action.request.url {
                    // Opens at once, or asks first when its words name another site (see LinkSafety).
                    var shown = hovered?.href == url.absoluteString ? hovered?.text : nil
                    if shown == nil { shown = await focusedLinkText(in: webView) }
                    LinkStatus.shared.clicked(url, shown: shown)
                }
                return .cancel
            }
            let target = action.request.url?.absoluteString ?? ""
            return action.navigationType == .other && (target == "about:blank" || target.isEmpty) ? .allow : .cancel
        }

        /// The words of the link that has the keyboard focus, for a click made with Return rather than the pointer.
        private func focusedLinkText(in webView: WKWebView) async -> String? {
            let script = "(document.activeElement && document.activeElement.tagName === 'A') ? (document.activeElement.textContent || '').trim().slice(0, 300) : ''"
            return try? await webView.evaluateJavaScript(script, in: nil, contentWorld: .defaultClient) as? String
        }

        /// A message from the hover script: `{href, text}` over a link, `{}` when the pointer leaves it.
        func linkMessage(_ body: Any) {
            guard let dict = body as? [String: Any], let href = dict["href"] as? String, let url = URL(string: href) else {
                hovered = nil
                LinkStatus.shared.hovering(nil)
                return
            }
            hovered = (href, dict["text"] as? String ?? "")
            LinkStatus.shared.hovering(url)
        }

        /// Shows or hides the quoted earlier mail by a class on the page, then measures again: the card changes height.
        func applyQuotes() {
            guard quotesShown != quotesApplied else { return }
            quotesApplied = quotesShown
            view?.evaluateJavaScript("document.documentElement.classList.toggle('wm-quotes', \(quotesShown))") { [weak self] _, _ in self?.measureSoon() }
        }

        /// The words are laid out as soon as the page commits, long before its images are in. Measure from here, often at first,
        /// so the card is the right height while pictures are still arriving and grows with each one that lands.
        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            PageTiming.mark("page committed")
            quotesApplied = false
            applyQuotes()
            measure(after: [0, 0.03, 0.08, 0.15, 0.25, 0.4, 0.6, 0.8, 1, 1.5, 2, 3, 4.5, 6, 9, 12])
        }

        /// Every image is in (or has failed): the height is final now.
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            PageTiming.mark("page finished")
            measure(after: [0, 0.2, 1])
        }

        private func measure(after delays: [Double]) {
            generation += 1
            let current = generation
            for delay in delays {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    guard let self, self.generation == current else { return }
                    self.measure()
                }
            }
        }

        func measureSoon() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.measure() }
        }

        private func measure() {
            // Asked by the app, not by the page: this runs although the page's own scripts are off.
            view?.evaluateJavaScript("document.body ? Math.ceil(document.body.getBoundingClientRect().height) : 0") { [weak self] value, _ in
                guard let self, let number = value as? NSNumber else { return }
                let next = min(max(CGFloat(number.doubleValue), 60), 30_000)
                PageTiming.mark("height \(Int(next))")
                if abs(next - self.height.wrappedValue) > 1 { self.height.wrappedValue = next }
            }
        }
    }
}

/// Where email web views come from. Starting one takes a moment (it runs in its own process), so one is always kept started
/// and waiting; taking it starts the next. All of them share one session that lives in memory only: a picture fetched once is
/// not fetched again until the app quits, nothing is written to disk, and no cookies are kept or sent.
@MainActor
enum WebViews {
    /// Last measured height of each email's page, by message id.
    static var heights: [String: CGFloat] = [:]

    private static let store: WKWebsiteDataStore = {
        let store = WKWebsiteDataStore.nonPersistent()
        store.httpCookieStore.setCookiePolicy(.disallow) {}
        return store
    }()

    private static var spare: PassThroughWebView?

    /// Starts the waiting web view if there isn't one. Safe to call often.
    static func warm() {
        guard spare == nil else { return }
        let view = make()
        // Loading anything at all is what launches the process.
        view.loadHTMLString("", baseURL: nil)
        spare = view
    }

    fileprivate static func take() -> PassThroughWebView {
        let view = spare ?? make()
        spare = nil
        // Not in this turn of the run loop: the email being opened draws first.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { warm() }
        return view
    }

    static func make() -> PassThroughWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = store
        // Nothing in an email may run.
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        // Show the words at once and let pictures fill in, rather than a blank card until the last picture lands.
        configuration.suppressesIncrementalRendering = false
        // The one script of ours: it reports the link under the pointer. It lives in its own world, which the email's own scripts
        // (off anyway) could never see, and the page's content security policy stays as it was.
        let links = LinkMessages()
        configuration.userContentController.add(links, contentWorld: .defaultClient, name: LinkMessages.name)
        configuration.userContentController.addUserScript(WKUserScript(source: LinkMessages.script, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .defaultClient))
        let view = PassThroughWebView(frame: .zero, configuration: configuration)
        view.links = links
        view.allowsBackForwardNavigationGestures = false
        view.allowsMagnification = false
        return view
    }
}

/// A web view that never scrolls itself: it is as tall as its page, and the wheel belongs to the reading pane around it.
final class PassThroughWebView: WKWebView {
    var onWidthChange: (() -> Void)?
    var links = LinkMessages()
    private var lastWidth: CGFloat = 0

    override func scrollWheel(with event: NSEvent) {
        nextResponder?.scrollWheel(with: event)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if abs(newSize.width - lastWidth) > 0.5 {
            lastWidth = newSize.width
            onWidthChange?()
        }
    }
}

/// With WOOZY_MAIL_TIMING set, prints how long after an email was opened each step of showing its page happened.
enum PageTiming {
    static let on = ProcessInfo.processInfo.environment["WOOZY_MAIL_TIMING"] != nil
    nonisolated(unsafe) private static var start = Date()

    static func begin(_ what: String) {
        guard on else { return }
        start = Date()
        FileHandle.standardError.write(Data("timing 0 ms: \(what)\n".utf8))
    }

    static func mark(_ what: String) {
        guard on else { return }
        FileHandle.standardError.write(Data("timing \(Int(Date().timeIntervalSince(start) * 1000)) ms: \(what)\n".utf8))
    }
}

/// Receives what the injected hover script says. A closure, set when the view is handed to an email, since views are started before there is an email.
final class LinkMessages: NSObject, WKScriptMessageHandler {
    static let name = "wmLink"
    var onMessage: ((Any) -> Void)?

    /// Posts `{href, text}` when the pointer enters a link and `{}` when it leaves one.
    static let script = """
    (function () {
      function anchor(e) { var t = e.target; while (t && t.tagName !== 'A') t = t.parentElement; return t && t.href ? t : null; }
      function post(m) { window.webkit.messageHandlers.\(name).postMessage(m); }
      document.addEventListener('mouseover', function (e) { var a = anchor(e); if (a) post({ href: a.href, text: (a.textContent || '').trim().slice(0, 300) }); }, true);
      document.addEventListener('mouseout', function (e) { if (anchor(e)) post({}); }, true);
    })();
    """

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        let body = message.body
        DispatchQueue.main.async { [weak self] in self?.onMessage?(body) }
    }
}
