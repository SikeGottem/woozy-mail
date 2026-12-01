// Tests reading the To and Cc fields: separators, "Name <address>", repeats, and that only a plain complete address is accepted.
import Foundation
import Testing
import WoozyMailCore

@Suite struct RecipientsTests {
    @Test func addressesAreReadInOrderWithoutRepeats() {
        let read = Recipients.read("maren@fernhill.example, Nadia Lim <nadia@juniper.example>; MAREN@fernhill.example\nkofi@tidepool.example")
        #expect(read.valid == ["maren@fernhill.example", "nadia@juniper.example", "kofi@tidepool.example"])
        #expect(read.invalid.isEmpty)
    }

    @Test func anythingThatIsNotAPlainAddressIsRefused() {
        let read = Recipients.read("maren, --bcc=x@y.com, a@b, a b@c.com, ok@site.co")
        #expect(read.valid == ["ok@site.co"])
        #expect(read.invalid == ["maren", "--bcc=x@y.com", "a@b", "a b@c.com"])
    }

    @Test func emptyAndTrailingSeparatorsAreNothing() {
        #expect(Recipients.read(" , ;\n").valid.isEmpty)
        #expect(Recipients.read("maren@fernhill.example, ").valid == ["maren@fernhill.example"])
    }
}
