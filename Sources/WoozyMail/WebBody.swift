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
    /// False until the page has been laid out once. The card is not drawn before that: it used to stand there empty at a guessed
    /// height and then jump to its real one.
    @State private var laidOut = false

    init(page: String, key: String, showQuotes: Bool = false) {
        self.page = page
        self.key = key
        self.showQuotes = showQuotes
        _height = State(initialValue: WebViews.height(for: key) ?? 240)
    }

    var body: some View {
        WebBody(page: page, showQuotes: showQuotes, height: $height, laidOut: $laidOut)
            .onChange(of: height) { _, now in WebViews.rememberHeight(now, for: key) }
            .frame(height: height)
            .frame(maxWidth: .infinity)
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: ink.radius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: ink.radius.card, style: .continuous).strokeBorder(ink.rule, lineWidth: Stroke.edge(ink)))
            .opacity(laidOut ? 1 : 0)
            // A page that is slow to say so is shown anyway.
            .task {
                try? await Task.sleep(for: .milliseconds(400))
                laidOut = true
            }
            .accessibilityLabel("Email in the sender's layout")
    }
}

private struct WebBody: NSViewRepresentable {
    var page: String
    var showQuotes = false
    @Binding var height: CGFloat
    @Binding var laidOut: Bool

    func makeCoordinator() -> Coordinator { Coordinator(height: $height, laidOut: $laidOut) }

    func makeNSView(context: Context) -> PassThroughWebView {
        PageTiming.mark("web view asked for")
        let view = WebViews.take()
        view.navigationDelegate = context.coordinator
        view.onWidthChange = { [weak coordinator = context.coordinator] in coordinator?.measureSoon() }
        view.links.onMessage = { [weak coordinator = context.coordinator] body in coordinator?.linkMessage(body) }
        view.heights.onHeight = { [weak coordinator = context.coordinator] measured in coordinator?.applyMeasuredHeight(measured, laidOut: true) }
        context.coordinator.view = view
        return view
    }

    func updateNSView(_ view: PassThroughWebView, context: Context) {
        context.coordinator.quotesShown = showQuotes
        guard context.coordinator.loaded != page else { context.coordinator.applyQuotes(); return }
        context.coordinator.cancelPending()
        context.coordinator.loaded = page
        Redraws.note("page load")
        view.loadHTMLString(page, baseURL: nil)
    }

    static func dismantleNSView(_ view: PassThroughWebView, coordinator: Coordinator) {
        coordinator.cancelPending()
        coordinator.view = nil
        coordinator.loaded = nil
        view.stopLoading()
        view.navigationDelegate = nil
        view.onWidthChange = nil
        view.links.onMessage = nil
        view.heights.onHeight = nil
        LinkStatus.shared.hovering(nil)
        WebViews.recycle(view)
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        var height: Binding<CGFloat>
        var laidOut: Binding<Bool>
        var loaded: String?
        var quotesShown = false
        private var quotesApplied = false
        /// The link under the pointer: its address and the words it shows. A click needs the words, which the navigation does not carry.
        private var hovered: (href: String, text: String)?
        weak var view: PassThroughWebView?
        private var measureTask: Task<Void, Never>?

        init(height: Binding<CGFloat>, laidOut: Binding<Bool>) {
            self.height = height
            self.laidOut = laidOut
        }

        func cancelPending() {
            measureTask?.cancel()
            measureTask = nil
        }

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

        /// ResizeObserver + load listeners in `.defaultClient` push height updates automatically as content and images lay out;
        /// commit applies quotes and triggers one immediate measurement.
        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            PageTiming.mark("page committed")
            quotesApplied = false
            applyQuotes()
            measure()
        }

        /// Every image is in (or has failed): one fallback measurement confirms the final height.
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            PageTiming.mark("page finished")
            measure(laidOut: true)
            scheduleFallbackMeasure()
        }

        private func scheduleFallbackMeasure() {
            measureTask?.cancel()
            measureTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled, let self else { return }
                self.measure()
            }
        }

        func measureSoon() {
            measureTask?.cancel()
            measureTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(50))
                guard !Task.isCancelled, let self else { return }
                self.measure()
            }
        }

        /// `laidOut` when the whole page has been read: measured as it commits, it may still be only its first part.
        func applyMeasuredHeight(_ raw: Double, laidOut done: Bool = false) {
            guard raw > 0 else { return }
            let next = min(max(CGFloat(raw), 60), 30_000)
            PageTiming.mark("height \(Int(next))")
            if abs(next - height.wrappedValue) > 1 { height.wrappedValue = next }
            if done, !laidOut.wrappedValue { laidOut.wrappedValue = true }
        }

        private func measure(laidOut done: Bool = false) {
            // Asked by the app, not by the page: this runs although the page's own scripts are off.
            guard let view else { return }
            Task { @MainActor [weak self, weak view] in
                guard let self, let view,
                      let number = try? await view.evaluateJavaScript("document.body ? Math.ceil(document.body.getBoundingClientRect().height) : 0", in: nil, contentWorld: .defaultClient) as? NSNumber else { return }
                self.applyMeasuredHeight(number.doubleValue, laidOut: done)
            }
        }
    }
}

/// Where email web views come from. Starting one takes a moment (it runs in its own process), so a small bounded pool
/// is kept warm and recycled when emails close. All of them share one session that lives in memory only: a picture fetched once
/// is not fetched again until the app quits, nothing is written to disk, and no cookies are kept or sent.
@MainActor
enum WebViews {
    /// Bounded LRU cache (max 500 entries) of last measured heights, by message id.
    private static let maxHeights = 500
    private static var heightsStore: [String: CGFloat] = [:]
    private static var heightsOrder: [String] = []

    static func height(for key: String) -> CGFloat? {
        heightsStore[key]
    }

    static func rememberHeight(_ height: CGFloat, for key: String) {
        if heightsStore[key] != nil {
            heightsOrder.removeAll { $0 == key }
        }
        heightsStore[key] = height
        heightsOrder.append(key)
        while heightsOrder.count > maxHeights {
            let oldest = heightsOrder.removeFirst()
            heightsStore.removeValue(forKey: oldest)
        }
    }

    private static let store: WKWebsiteDataStore = {
        let store = WKWebsiteDataStore.nonPersistent()
        store.httpCookieStore.setCookiePolicy(.disallow) {}
        return store
    }()

    private static let poolLimit = 3
    private static var pool: [PassThroughWebView] = []
    private static var warmTask: Task<Void, Never>?

    /// Starts one waiting web view if the pool is empty. Safe to call often.
    static func warm() {
        guard pool.isEmpty else { return }
        let view = make()
        // Loading anything at all is what launches the process.
        view.loadHTMLString("", baseURL: nil)
        pool.append(view)
    }

    fileprivate static func take() -> PassThroughWebView {
        let view = pool.isEmpty ? make() : pool.removeLast()
        if pool.isEmpty {
            warmTask?.cancel()
            warmTask = Task {
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled else { return }
                warm()
            }
        }
        return view
    }

    /// Returns a dismantled web view to the bounded pool, or tears down its message handlers when the pool is full.
    fileprivate static func recycle(_ view: PassThroughWebView) {
        if pool.count < poolLimit {
            view.loadHTMLString("", baseURL: nil)
            pool.append(view)
        } else {
            let controller = view.configuration.userContentController
            controller.removeScriptMessageHandler(forName: LinkMessages.name, contentWorld: .defaultClient)
            controller.removeScriptMessageHandler(forName: HeightMessages.name, contentWorld: .defaultClient)
            controller.removeAllUserScripts()
        }
    }

    static func make() -> PassThroughWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = store
        // Nothing in an email may run.
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        // Show the words at once and let pictures fill in, rather than a blank card until the last picture lands.
        configuration.suppressesIncrementalRendering = false
        // Our scripts live in `.defaultClient`, isolated from the email's world (whose scripts are off anyway),
        // keeping the page's content security policy intact.
        let links = LinkMessages()
        let heights = HeightMessages()
        configuration.userContentController.add(links, contentWorld: .defaultClient, name: LinkMessages.name)
        configuration.userContentController.add(heights, contentWorld: .defaultClient, name: HeightMessages.name)
        configuration.userContentController.addUserScript(WKUserScript(source: LinkMessages.script, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .defaultClient))
        configuration.userContentController.addUserScript(WKUserScript(source: HeightMessages.script, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
        let view = PassThroughWebView(frame: .zero, configuration: configuration)
        view.links = links
        view.heights = heights
        view.allowsBackForwardNavigationGestures = false
        view.allowsMagnification = false
        return view
    }
}

/// A web view that never scrolls itself: it is as tall as its page, and the wheel belongs to the reading pane around it.
final class PassThroughWebView: WKWebView {
    var onWidthChange: (() -> Void)?
    var links = LinkMessages()
    var heights = HeightMessages()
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

/// Receives height updates from a `ResizeObserver` + image/window `load` listeners in `.defaultClient`,
/// eliminating polling timer storms when rendering designed emails.
final class HeightMessages: NSObject, WKScriptMessageHandler {
    static let name = "wmHeight"
    var onHeight: ((Double) -> Void)?

    static let script = """
    (function () {
      var last = 0;
      var scheduled = false;
      function send() {
        scheduled = false;
        if (!document.body) return;
        var h = Math.ceil(document.body.getBoundingClientRect().height);
        if (h > 0 && Math.abs(h - last) > 1) {
          last = h;
          window.webkit.messageHandlers.\(name).postMessage(h);
        }
      }
      function queue() {
        if (!scheduled) { scheduled = true; requestAnimationFrame(send); }
      }
      if (document.body && typeof ResizeObserver !== 'undefined') {
        new ResizeObserver(queue).observe(document.body);
      }
      window.addEventListener('load', queue);
      document.addEventListener('load', function (e) { if (e.target && e.target.tagName === 'IMG') queue(); }, true);
      queue();
    })();
    """

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let number = message.body as? NSNumber else { return }
        let value = number.doubleValue
        DispatchQueue.main.async { [weak self] in self?.onHeight?(value) }
    }
}
