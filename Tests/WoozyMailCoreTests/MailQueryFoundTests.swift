// Tests that finding a word in an email gives the same answer by the quick route as by Foundation's own search.
import Foundation
import Testing
import WoozyMailCore

struct MailQueryFoundTests {
    @Test func theQuickRouteAgreesWithFoundation() {
        let texts = ["", "a", "Invoice 42 for the tiles", "INVOICE", "Lunch at the café on Thursday?", "cafe\u{301} by the sea", "naïve résumé", "東京 invoice",
                     "e\u{301}", "tiles\u{301}", "line one\r\nline two", "ends with inv", "İstanbul", "straße", "ＷＩＤＥ", "👩‍👩‍👧 family", "emoji 👍 then word", "K\u{212A}elvin"]
        let words = ["a", "invoice", "INV", "cafe", "café", "tiles", "resume", "line", "42 for", "e", "istanbul", "strasse", "wide", "family", "word", "東京", "k",
                     "two", "inv", "longer than any of these texts could ever be, by a good way", " "]
        for text in texts {
            for word in words {
                let expected = text.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) != nil
                #expect(MailQuery.found(word, in: text) == expected, "\(word) in \(text)")
            }
        }
    }
}
