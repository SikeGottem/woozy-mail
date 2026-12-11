// Tests Windows portability in WoozyMailEvents: pure-Swift BSD inet_aton literal detection and portable IANA charset decoding.
import Foundation
import Testing
@testable import WoozyMailEvents

@Suite("Events Windows portability")
struct EventsWindowsPortabilityTests {
    @Test(arguments: [
        "0", "0.0.0.0", "127.0.0.1", "255.255.255.255", "2130706433", "3232235777",
        "0x7f000001", "0X7F000001", "0x7F.0.0.1", "0177.0.0.1", "127.1", "10.1", "127.0.1", "0xffffffff",
    ])
    func bsdIPv4LiteralMatchesValidLegacyForms(_ host: String) {
        #expect(AddressPolicy.isBSDIPv4Literal(host))
        #expect(AddressPolicy.isIPLiteral(host))
    }

    @Test(arguments: [
        "", "events.example.com", "0x", "08.0.0.1", "256.0.0.1", "1.2.3.999",
        "0x100000000", "4294967296", "1.2.3.4.5", ".127.0.0.1", "127.0.0.1.", "127..0.1", "example.0x10",
    ])
    func bsdIPv4LiteralRejectsNonIPv4Strings(_ host: String) {
        #expect(!AddressPolicy.isBSDIPv4Literal(host))
    }

    @Test func portableCharsetDecodingHandlesCommonWebEncodings() {
        var cp1252 = Data("Caf".utf8)
        cp1252.append(0xE9)
        #expect(EventPageReader.decodeWithPortableCharset(cp1252, charset: "windows-1252") == "Café")
        #expect(EventPageReader.decodeWithPortableCharset(cp1252, charset: "ISO-8859-1") == "Café")
        #expect(EventPageReader.decodeWithPortableCharset(Data("Hello".utf8), charset: "us-ascii") == "Hello")
        #expect(EventPageReader.decodeWithPortableCharset(Data("Hello".utf8), charset: "unknown-charset-xyz") == nil)

        // Verify Windows code-page mappings for extended web charsets.
        #expect(EventPageReader.windowsCodePage(for: "windows-1252") == 1252)
        #expect(EventPageReader.windowsCodePage(for: "iso-8859-15") == 28605)
        #expect(EventPageReader.windowsCodePage(for: "shift_jis") == 932)
        #expect(EventPageReader.windowsCodePage(for: "gbk") == 936)
        #expect(EventPageReader.windowsCodePage(for: "gb18030") == 54936)
        #expect(EventPageReader.windowsCodePage(for: "euc-kr") == 51949)
        #expect(EventPageReader.windowsCodePage(for: "big5") == 950)
        #expect(EventPageReader.windowsCodePage(for: "koi8-r") == 20866)
    }
}
