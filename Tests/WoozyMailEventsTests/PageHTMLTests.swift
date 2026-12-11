// Tests for reading a page's title, visible words and structured data blocks without ever keeping code, styling or markup.
import Foundation
import Testing
@testable import WoozyMailEvents

struct PageHTMLTests {
    @Test func keepsOnlyTheVisibleWords() {
        let html = """
        <!DOCTYPE html><html><head><title>Ignored title</title><style>p { color: red }</style>
        <script>var secret = "SCRIPTTEXT";</script></head>
        <body><!-- COMMENTTEXT --><h1>Summer&nbsp;Gala</h1>
        <p>Food &amp; drinks &mdash; &#8220;free&#x201D; entry &lt;3</p>
        <noscript>NOSCRIPTTEXT</noscript><svg><text>SVGTEXT</text></svg><template><p>TEMPLATETEXT</p></template>
        <script type="module">import x from "y"</script><style media="print">STYLETEXT</style>
        <p>See <a href="/map" title="a > b">the <b>m</b>ap</a>.</p></body></html>
        """
        let page = PageHTML.scan(html)
        #expect(page.text == "Summer Gala\nFood & drinks — “free” entry <3\nSee the map.")
        for leak in ["SCRIPTTEXT", "COMMENTTEXT", "NOSCRIPTTEXT", "SVGTEXT", "TEMPLATETEXT", "STYLETEXT", "Ignored", "color", "import"] {
            #expect(!page.text.contains(leak), "\(leak) leaked")
        }
    }

    @Test func prefersTheOpenGraphTitle() {
        let html = #"<head><title>Plain</title><meta property="og:title" content="Gala &amp; Dinner"></head><body>x</body>"#
        #expect(PageHTML.scan(html).title == "Gala & Dinner")
        #expect(PageHTML.scan(#"<meta property="og:title" content="Fish &amp;amp; Chips">"#).title == "Fish &amp; Chips")
        #expect(PageHTML.scan("<title> Plain\n  &quot;Title&quot; </title><p>x</p>").title == "Plain \"Title\"")
        #expect(PageHTML.scan("<p>No title</p>").title == "")
    }

    @Test func anUnclosedScriptOrCommentDropsTheRest() {
        #expect(PageHTML.scan("<p>Before</p><script>steal(document.cookie); <p>After</p>").text == "Before")
        #expect(PageHTML.scan("<p>Before</p><!-- never closed <p>After</p>").text == "Before")
        #expect(PageHTML.scan("<p>Before</p><a href=\"never closed>After").text == "Before")
    }

    @Test func aScriptEndsOnlyAtARealClosingTag() {
        let html = "<script>var a = '</scripty>'; var b = 'LEAK';</script><p>After</p>"
        #expect(PageHTML.scan(html).text == "After")
    }

    @Test func escapedMarkupNeverComesBackAsTags() {
        let page = PageHTML.scan("<p>&lt;script&gt;alert(1)&lt;/script&gt; and &lt;b&gt;bold&lt;/b&gt; and a &lt; b</p>")
        #expect(!page.text.contains("<script"))
        #expect(!page.text.contains("<b>"))
        #expect(page.text.contains("alert(1)"))
        #expect(page.text.contains("a < b"))
    }

    @Test func decodesEachEntityOnce() {
        #expect(PageHTML.scan("<p>&amp;lt; &unknown; &#0; &#xD800; &#169; caf&eacute; &AMP;</p>").text == "&lt; &unknown; \u{FFFD} \u{FFFD} © café &")
    }

    @Test func blocksBreakLinesAndInlineTagsDoNot() {
        #expect(PageHTML.scan("<div>One</div><div>Two<br>Three</div><p><i>W</i>ord<span>s</span></p><td>A</td><td>B</td>").text
                == "One\nTwo\nThree\nWords\nA B")
    }

    @Test func collapsesSpaceAndDropsInvisibleCharacters() {
        #expect(PageHTML.scan("<p>  Lots \t of\u{200B}   space  </p>\n\n\n\n<p>Next\u{0007}</p>").text == "Lots of space\nNext")
    }

    @Test func capsTheText() {
        let text = PageHTML.scan("<p>" + String(repeating: "word ", count: 5_000) + "</p>").text
        #expect(text.count <= PageHTML.textLimit)
        #expect(text.hasSuffix("…"))
    }

    @Test func headTextIsNeverVisibleEvenWithoutAClosingTag() {
        #expect(PageHTML.scan("<head><title>T</title><meta charset=utf-8><p>Body text").text == "Body text")
    }

    @Test func findsEveryStructuredDataBlock() {
        let html = """
        <head><script type="application/ld+json">{"a":1}</script><script type="text/javascript">x()</script></head>
        <body><script TYPE='Application/LD+JSON; charset=utf-8'>{"b":2}</script><script type=application/ld+json>{"c":3}</script></body>
        """
        #expect(PageHTML.scan(html).structuredData == [#"{"a":1}"#, #"{"b":2}"#, #"{"c":3}"#])
    }

    @Test func aHostilePageIsReadQuickly() {
        let patterns = ["<p>", "<a b='x'>", "</scriptx>", "<!x>", "&amp;", "<", "<head>", "<title>t</title>"]
        for pattern in patterns {
            let html = String(repeating: pattern, count: 1_000_000 / pattern.count)
            let began = Date()
            _ = PageHTML.scan(html)
            #expect(Date().timeIntervalSince(began) < 5, "\(pattern) was slow")
        }
    }

    @Test func skippingAttributesOnNonMetaScriptTagsPreservesParsingParity() {
        let bigJS = String(repeating: "var x = 1;\n", count: 80_000)
        let html = """
        <html>
        <head>
            <title>Fallback Title</title>
            <META NAME="OG:TITLE" CONTENT="Real &amp; Title" />
            <script type="text/javascript">\(bigJS)</script>
            <style media="screen">body { background: #fff; }</style>
            <script type="application/ld+json">{"@type":"Event","name":"Show"}</script>
        </head>
        <body>
            <div class="card" data-expr="a > b" title='c > d'>Hello</div>
            <svg class="icon" viewBox="0 0 10 10"/><math display="inline"/>
            <p data-attr=unquoted>World</p>
        </body>
        </html>
        """
        let page = PageHTML.scan(html)
        #expect(page.title == "Real & Title")
        #expect(page.text == "Hello\nWorld")
        #expect(page.structuredData == [#"{"@type":"Event","name":"Show"}"#])

        // Oversized structured data block is dropped without keeping it, while a following small block is kept.
        let oversized = String(repeating: " ", count: PageHTML.blockLimit + 10)
        let mixed = #"<script type="application/ld+json">{\#(oversized)}</script><script type="application/ld+json">{"ok":true}</script>"#
        #expect(PageHTML.scan(mixed).structuredData == [#"{"ok":true}"#])
    }
}
