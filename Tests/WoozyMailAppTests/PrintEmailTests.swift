// Tests the print page (header, escaped words, quotes as on screen, locked-down policy) and that Save as PDF really writes a PDF with the email's words in it.
import AppKit
import PDFKit
import Testing
@testable import WoozyMail
import WoozyMailCore

@MainActor @Suite(.serialized) struct PrintEmail {
    private let plain = PrintedMessage(from: "Sam Example <sam@example.org>", to: "Ana <ana@example.com>, bo@example.com", cc: "", date: "Mon 7 Dec 2026, 9:05 am",
                                       body: .text("Friday works <b>fine</b> & more.", quoted: nil))

    @Test func theHeaderComesFirstAndEveryWordIsEscaped() {
        let html = PrintPage.document(subject: "Plans <now>", messages: [plain])
        #expect(html.contains("<h1>Plans &lt;now&gt;</h1>"))
        #expect(html.contains("<b>From:</b> Sam Example &lt;sam@example.org&gt;"))
        #expect(html.contains("<b>To:</b> Ana &lt;ana@example.com&gt;, bo@example.com"))
        #expect(html.contains("<b>Date:</b> Mon 7 Dec 2026, 9:05 am"))
        #expect(!html.contains("<b>Cc:</b>"), "no Cc line when there is none")
        #expect(html.contains("Friday works &lt;b&gt;fine&lt;/b&gt; &amp; more."))
        #expect(!html.contains("<script"))
        #expect(html.contains("default-src 'none'"))
        #expect(html.contains("img-src data:"), "a plain text email fetches no pictures")
    }

    @Test func quotedTextPrintsOnlyWhenShownOnScreen() {
        var shown = plain
        shown.body = .text("Yes.", quoted: "Are you free?")
        #expect(PrintPage.document(subject: "s", messages: [shown]).contains("Are you free?"))
        var hidden = plain
        hidden.body = .text("Yes.", quoted: nil)
        #expect(!PrintPage.document(subject: "s", messages: [hidden]).contains("Are you free?"))
    }

    @Test func aDesignedPageKeepsItsBodyAndItsQuoteRule() {
        let page = BodyHTML.document(for: #"<p>Yes.</p><div class="gmail_quote">older</div>"#)
        var message = plain
        message.body = .page(page, showQuotes: false)
        let hiding = PrintPage.document(subject: "s", messages: [message])
        #expect(hiding.contains("<p>Yes.</p>"))
        #expect(hiding.contains(#"class="page hq""#))
        message.body = .page(page, showQuotes: true)
        #expect(!PrintPage.document(subject: "s", messages: [message]).contains(#"class="page hq""#))
        #expect(hiding.contains("img-src https: data:"), "the page's own picture rule carries over")
        let off = BodyHTML.withoutWebPictures(page)
        message.body = .page(off, showQuotes: false)
        #expect(PrintPage.document(subject: "s", messages: [message]).contains("img-src data:;"))
        // An untrusted email body mentioning "img-src https: data:" must never re-enable remote images when blocked.
        let spoofed = BodyHTML.withoutWebPictures(BodyHTML.document(for: "<p>img-src https: data:</p>"))
        message.body = .page(spoofed, showQuotes: false)
        #expect(PrintPage.document(subject: "s", messages: [message]).contains("img-src data:;"))
        #expect(PrintPage.document(subject: "s", messages: [message], allowWebPictures: false).contains("img-src data:;"))
    }

    @Test func aPdfNameIsSafe() {
        #expect(AppModel.pdfName(for: "Re: Plans/Friday") == "Re Plans Friday.pdf")
        #expect(AppModel.pdfName(for: "  ") == "Email.pdf")
        #expect(AppModel.pdfName(for: String(repeating: "a", count: 200)).count == 84)
    }

    @Test func saveAsPdfWritesAPdfWithTheWords() async throws {
        _ = NSApplication.shared
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("wm-print-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("out.pdf")
        let html = PrintPage.document(subject: "Printing check", messages: [plain])
        let ok = await withCheckedContinuation { continuation in
            EmailPrinter.run(html: html, jobTitle: "Printing check", saveTo: url, host: nil) { continuation.resume(returning: $0) }
        }
        #expect(ok)
        let pdf = try #require(PDFDocument(url: url))
        #expect(pdf.pageCount >= 1)
        let text = pdf.string ?? ""
        #expect(text.contains("Printing check"))
        #expect(text.contains("Friday works"))
        #expect(text.contains("sam@example.org"))
    }
}
