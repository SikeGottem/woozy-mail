// Prints the open email, or saves it as a PDF: builds one plain page (subject, then each message with from, to and date above its words as shown) and hands it to the web view's print operation.
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WebKit
import WoozyMailCore

/// One message as it prints.
struct PrintedMessage: Equatable {
    var from: String
    var to: String
    var cc: String
    var date: String
    enum Body: Equatable {
        /// A designed email's page, from `BodyHTML.document`, with its quoted mail shown or not as on screen.
        case page(String, showQuotes: Bool)
        /// Plain text, with the quoted earlier mail when it is shown on screen.
        case text(String, quoted: String?)
    }
    var body: Body
}

enum PrintPage {
    /// The page to print. Every word of the email is escaped or comes from a page already made safe by `BodyHTML.document`,
    /// and the same content security policy applies, so printing cannot run anything or fetch more than the screen did.
    /// `allowWebPictures` overrides header inspection when provided; otherwise only our trusted `<head>` (never the email body) is inspected.
    static func document(subject: String, messages: [PrintedMessage], allowWebPictures: Bool? = nil) -> String {
        let web = allowWebPictures ?? messages.contains {
            guard case .page(let page, _) = $0.body else { return false }
            let head = page.range(of: "<body>").map { page[..<$0.lowerBound] } ?? page[...]
            return head.contains("img-src https: data:")
        }
        let policy = "default-src 'none'; img-src \(web ? "https: data:" : "data:"); style-src 'unsafe-inline'; font-src data:; form-action 'none'; base-uri 'none'"
        let quoteRule = BodyHTML.quoteSelectors.joined(separator: ", ")
        var out = """
        <!doctype html><html><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="\(policy)">
        <meta name="color-scheme" content="light only">
        <style>
        html, body { margin: 0; padding: 0; background: #fff; color: #1c1c1e; color-scheme: light only; }
        body { font: 12px/1.5 -apple-system, "SF Pro Text", "Helvetica Neue", sans-serif; word-wrap: break-word; }
        h1 { font-size: 18px; line-height: 1.3; margin: 0 0 16px; }
        .msg { margin: 0 0 22px; }
        .msg + .msg { border-top: 1px solid #c8c8cc; padding-top: 16px; }
        .head { margin: 0 0 12px; color: #48484a; }
        .head b { color: #1c1c1e; font-weight: 600; }
        .head div { margin: 0; }
        .text { white-space: pre-wrap; margin: 0; }
        .quoted { white-space: pre-wrap; margin: 12px 0 0; padding-left: 10px; border-left: 2px solid #c8c8cc; color: #636366; }
        .hq :is(\(quoteRule)) { display: none !important; }
        img { max-width: 100% !important; height: auto; }
        table { max-width: 100% !important; }
        a { color: #1f5fd1; }
        </style></head><body>
        <h1>\(escaped(subject.isEmpty ? "(no subject)" : subject))</h1>
        """
        for message in messages {
            out += "<div class=\"msg\"><div class=\"head\">"
            out += "<div><b>From:</b> \(escaped(message.from))</div>"
            if !message.to.isEmpty { out += "<div><b>To:</b> \(escaped(message.to))</div>" }
            if !message.cc.isEmpty { out += "<div><b>Cc:</b> \(escaped(message.cc))</div>" }
            out += "<div><b>Date:</b> \(escaped(message.date))</div></div>"
            switch message.body {
            case .page(let page, let showQuotes):
                let hides = BodyHTML.hidesQuotes(in: page) && !showQuotes
                out += "<div class=\"page\(hides ? " hq" : "")\">\(bodyOf(page))</div>"
            case .text(let words, let quoted):
                out += "<div class=\"text\">\(escaped(words))</div>"
                if let quoted { out += "<div class=\"quoted\">\(escaped(quoted))</div>" }
            }
            out += "</div>"
        }
        return out + "</body></html>"
    }

    /// What lies between a page's body tags.
    static func bodyOf(_ page: String) -> String {
        guard let open = page.range(of: "<body>"), let close = page.range(of: "</body>", options: .backwards), open.upperBound <= close.lowerBound else { return "" }
        return String(page[open.upperBound..<close.lowerBound])
    }

    static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// "Mon 7 Dec 2026, 9:05 am", in Sydney time like the rest of the app.
    static func dateWords(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_AU")
        formatter.timeZone = LocalTime.timeZone
        formatter.dateFormat = "EEE d MMM yyyy, h:mm a"
        return formatter.string(from: date)
    }

    static func person(_ address: MailAddress) -> String {
        guard let name = address.name?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { return address.email }
        return "\(name) <\(address.email)>"
    }
}

/// Runs one print or save-as-PDF job. The web view lives in a window nobody sees until the job ends.
@MainActor
final class EmailPrinter: NSObject, WKNavigationDelegate {
    private static var running: [EmailPrinter] = []

    private let view: PassThroughWebView
    private let window: NSWindow
    private let jobTitle: String
    private let saveTo: URL?
    private let hostWindow: NSWindow?
    private var done: ((Bool) -> Void)?
    private var completed = false
    private var timeoutWork: DispatchWorkItem?

    /// With `saveTo` the job writes a PDF there and shows no panel; without it the print panel opens over `host`.
    static func run(html: String, jobTitle: String, saveTo: URL?, host: NSWindow? = nil, finished: ((Bool) -> Void)? = nil) {
        let job = EmailPrinter(jobTitle: jobTitle, saveTo: saveTo, host: host ?? NSApp?.keyWindow)
        job.done = finished
        running.append(job)
        let timeout = DispatchWorkItem { [weak job] in job?.finish(false) }
        job.timeoutWork = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 30, execute: timeout)
        job.view.loadHTMLString(html, baseURL: nil)
    }

    private init(jobTitle: String, saveTo: URL?, host: NSWindow?) {
        self.jobTitle = jobTitle
        self.saveTo = saveTo
        self.hostWindow = host
        let info = Self.printInfo()
        let width = info.paperSize.width - info.leftMargin - info.rightMargin
        view = WebViews.make()
        view.frame = NSRect(x: 0, y: 0, width: width, height: 800)
        window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        super.init()
        view.navigationDelegate = self
    }

    static func printInfo() -> NSPrintInfo {
        let info = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo()
        info.leftMargin = 54; info.rightMargin = 54; info.topMargin = 54; info.bottomMargin = 54
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false
        return info
    }

    /// Only the page we loaded: nothing in the email can send the print view anywhere.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        let target = action.request.url?.absoluteString ?? ""
        return action.navigationType == .other && (target == "about:blank" || target.isEmpty) ? .allow : .cancel
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // A moment for pictures that were still being drawn.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [self] in
            guard !completed else { return }
            begin()
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finish(false) }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { finish(false) }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { finish(false) }

    private func begin() {
        timeoutWork?.cancel()
        timeoutWork = nil
        let info = Self.printInfo()
        if let saveTo {
            info.jobDisposition = .save
            info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = saveTo
        }
        let operation = view.printOperation(with: info)
        operation.jobTitle = jobTitle
        operation.view?.frame = NSRect(x: 0, y: 0, width: info.paperSize.width - info.leftMargin - info.rightMargin, height: info.paperSize.height - info.topMargin - info.bottomMargin)
        operation.showsPrintPanel = saveTo == nil
        operation.showsProgressPanel = saveTo == nil
        // Not run(): a web view's operation must run as a sheet or modally, or it prints blank pages.
        operation.runModal(for: saveTo == nil ? (hostWindow ?? window) : window, delegate: self, didRun: #selector(printOperationDidRun(_:success:contextInfo:)), contextInfo: nil)
    }

    @objc private func printOperationDidRun(_ operation: NSPrintOperation, success: Bool, contextInfo: UnsafeMutableRawPointer?) {
        finish(success)
    }

    private func finish(_ success: Bool) {
        guard !completed else { return }
        completed = true
        timeoutWork?.cancel()
        timeoutWork = nil
        done?(success)
        done = nil
        // Release WKWebView, user scripts, and hidden NSWindow cleanly after the print callback unwinds.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [self] in
            view.stopLoading()
            view.navigationDelegate = nil
            view.configuration.userContentController.removeAllUserScripts()
            view.configuration.userContentController.removeAllScriptMessageHandlers()
            window.contentView = nil
            window.close()
            Self.running.removeAll { $0 === self }
        }
    }
}

extension AppModel {
    /// An email is open to print: mail on show, no new email being written.
    var canPrint: Bool { openRow != nil && !compose.isOpen && mode != .home && mode != .tasks }

    /// The page for the open email: every message oldest first, in the layout and plain/designed choice on screen.
    func printablePage() -> (subject: String, html: String)? {
        guard let row = openRow else { return nil }
        let plain = showsPlainText(row.id)
        let messages = row.thread.messages.map { message -> PrintedMessage in
            let shownQuote = QuoteChoices.shared.isShown(message.id)
            let body: PrintedMessage.Body
            if !plain, let page = page(for: message.id, in: row.id) {
                body = .page(page, showQuotes: shownQuote)
            } else {
                body = .text(message.bodyText, quoted: shownQuote ? message.quotedText : nil)
            }
            return PrintedMessage(from: message.isFromMe ? "You" : PrintPage.person(message.from),
                                  to: message.to.map(PrintPage.person).joined(separator: ", "),
                                  cc: message.cc.map(PrintPage.person).joined(separator: ", "),
                                  date: PrintPage.dateWords(message.date), body: body)
        }
        let subject = row.thread.subject
        let allowWeb = !plain && loadsPictures(row.id)
        return (subject, PrintPage.document(subject: subject, messages: messages, allowWebPictures: allowWeb))
    }

    /// File > Print…: the print panel over the window.
    func printOpenEmail() {
        guard canPrint, let job = printablePage() else { return }
        EmailPrinter.run(html: job.html, jobTitle: job.subject, saveTo: nil)
    }

    /// Save as PDF…: asks where, then writes the pages there.
    func saveOpenEmailAsPDF() {
        guard canPrint, let job = printablePage() else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = Self.pdfName(for: job.subject)
        panel.canCreateDirectories = true
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in EmailPrinter.run(html: job.html, jobTitle: job.subject, saveTo: url) }
        }
    }

    /// A file name from a subject: no slashes or colons, short, ending in .pdf.
    static func pdfName(for subject: String) -> String {
        let cleaned = subject.components(separatedBy: CharacterSet(charactersIn: "/:\\\n\r\t")).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        let name = String(cleaned.replacingOccurrences(of: #" {2,}"#, with: " ", options: .regularExpression).prefix(80)).trimmingCharacters(in: .whitespaces)
        return (name.isEmpty ? "Email" : name) + ".pdf"
    }
}
