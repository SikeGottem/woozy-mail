// Verifies the pure-Swift RFC 6234 SHA-256 implementation against NIST FIPS 180-4 test vectors, bit-for-bit parity with CryptoKit on macOS, HTML digest caching, and Windows path normalization.
#if canImport(CryptoKit)
import CryptoKit
#endif
import Foundation
import Testing
import WoozyMailCore
@testable import WoozyMailService

private func hex(_ bytes: [UInt8]) -> String {
    let table: [UInt8] = Array("0123456789abcdef".utf8)
    var out = [UInt8]()
    out.reserveCapacity(bytes.count * 2)
    for byte in bytes {
        out.append(table[Int(byte >> 4)])
        out.append(table[Int(byte & 0x0f)])
    }
    return String(decoding: out, as: UTF8.self)
}

@Suite("Portable SHA-256 and Windows compatibility")
struct PortableSHA256Tests {
    @Test("PureSHA256 and ContentDigest match official NIST FIPS 180-4 / RFC 6234 test vectors")
    func nistTestVectors() throws {
        let vectors: [(input: String, expected: String)] = [
            ("", "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"),
            ("abc", "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"),
            // Exact 448-bit (56-byte) input that spills the 64-bit length into a second compression block.
            ("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq",
             "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1"),
            // 896-bit (112-byte) multi-block NIST vector.
            ("abcdefghbcdefghicdefghijdefghijkefghijklfghijklmghijklmnhijklmnoijklmnopjklmnopqklmnopqrlmnopqrsmnopqrstnopqrstu",
             "cf5b16a778af8380036ce59e7b0492370b249b11e8f07a51afac45037afee9d1"),
        ]

        for (input, expected) in vectors {
            let data = Data(input.utf8)
            let pureBytes = PureSHA256.hash(data)
            #expect(pureBytes.count == 32)
            #expect(hex(pureBytes) == expected, "PureSHA256 mismatch for \(input.count)-byte vector")

            let digestFromData = ContentDigest.sha256(data)
            let digestFromString = ContentDigest.sha256(input)
            #expect(digestFromData == digestFromString)
            #expect(digestFromData.hexString == expected)
            #expect(digestFromData.bytes == pureBytes)
            #expect(ContentDigest(bytes: pureBytes) == digestFromData)
        }

        // NIST 1,000,000 x 'a' long-message vector.
        let oneMillionA = Data(repeating: UInt8(ascii: "a"), count: 1_000_000)
        let expectedMillion = "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0"
        let pureMillion = PureSHA256.hash(oneMillionA)
        #expect(hex(pureMillion) == expectedMillion)
        #expect(ContentDigest.sha256(oneMillionA).hexString == expectedMillion)
    }

    @Test("PureSHA256 handles non-zero-start Data slices, raw buffers, and multi-region DataProtocol identically")
    func slicedAndDiscontiguousData() {
        struct MultiRegionBytes: DataProtocol {
            let regions: [Data]
            var startIndex: Int { 0 }
            var endIndex: Int { regions.reduce(0) { $0 + $1.count } }

            subscript(position: Int) -> UInt8 {
                var remaining = position
                for region in regions {
                    if remaining < region.count { return region[region.startIndex + remaining] }
                    remaining -= region.count
                }
                preconditionFailure("Index out of bounds")
            }
        }

        let full = Data((0..<512).map { UInt8(($0 &* 37 &+ 13) & 0xff) })
        let slice = full[73..<209] // 136 bytes, non-zero startIndex
        let contiguous = Data(slice)
        let expected = PureSHA256.hash(contiguous)
        #expect(PureSHA256.hash(slice) == expected)
        #expect(ContentDigest.sha256(slice) == ContentDigest.sha256(contiguous))
        #expect(PureSHA256.hashDigest(slice) == PureSHA256.hashDigest(contiguous))

        // Exercise UnsafeRawBufferPointer path directly (matches the #else branch of ContentDigest.sha256(_: String)).
        contiguous.withUnsafeBytes { raw in
            #expect(PureSHA256.hashDigest(raw).bytes == expected)
        }
        let emptyRaw = UnsafeRawBufferPointer(start: nil, count: 0)
        #expect(PureSHA256.hashDigest(emptyRaw).hexString == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")

        // Multi-region DataProtocol split across uneven block boundaries (including an empty middle region).
        let multi = MultiRegionBytes(regions: [
            Data(contiguous[0..<17]),
            Data(),
            Data(contiguous[17..<81]),
            Data(contiguous[81..<129]),
            Data(contiguous[129..<136]),
        ])
        #expect(PureSHA256.hashDigest(multi).bytes == expected)
    }

    #if canImport(CryptoKit)
    @Test("PureSHA256 matches CryptoKit.SHA256 bit-for-bit across all padding boundaries and large HTML payloads")
    func bitForBitParityWithCryptoKit() {
        // Every length from 0 to 260 exercises 0, 55, 56, 57, 63, 64, 65, 119, 120, 128, 192, 256 byte boundaries.
        var state: UInt64 = 0x9e3779b97f4a7c15
        func nextByte() -> UInt8 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return UInt8(truncatingIfNeeded: state >> 56)
        }

        var buffer = Data()
        buffer.reserveCapacity(260)
        for length in 0...260 {
            if length > 0 { buffer.append(nextByte()) }
            let pure = PureSHA256.hash(buffer)
            let apple = Array(CryptoKit.SHA256.hash(data: buffer))
            let digest = ContentDigest.sha256(buffer)
            #expect(pure == apple, "PureSHA256 diverged from CryptoKit at length \(length)")
            #expect(digest.bytes == apple, "ContentDigest diverged from CryptoKit at length \(length)")
            #expect(ContentDigest(bytes: pure) == digest)
        }

        // Large UTF-8 HTML payload with diacritics, emoji, and multi-byte sequences (~180 KB).
        let htmlChunk = "<tr><td>Café résumé — 東京 — ✉️</td><td><b>Invoice #42</b> &amp; 50% due</td></tr>\n"
        let largeHTML = "<table>\n" + String(repeating: htmlChunk, count: 2000) + "</table>"
        let largeData = Data(largeHTML.utf8)
        let pureLarge = PureSHA256.hash(largeData)
        let appleLarge = Array(CryptoKit.SHA256.hash(data: largeData))
        let stringDigest = ContentDigest.sha256(largeHTML)
        #expect(pureLarge == appleLarge)
        #expect(stringDigest.bytes == appleLarge)
        #expect(stringDigest == ContentDigest.sha256(largeData))

        // Hashable / Equatable sanity: a single-character change produces a distinct digest.
        let tweakedHTML = largeHTML + " "
        let tweakedDigest = ContentDigest.sha256(tweakedHTML)
        #expect(stringDigest != tweakedDigest)
        #expect(Set([stringDigest, tweakedDigest, ContentDigest.sha256(largeData)]).count == 2)
    }
    #endif

    @Test("ContentDigest validates input length on bytes initializer")
    func digestBytesInitializerValidation() {
        #expect(ContentDigest(bytes: []) == nil)
        #expect(ContentDigest(bytes: Array(repeating: 0, count: 31)) == nil)
        #expect(ContentDigest(bytes: Array(repeating: 0, count: 33)) == nil)
        let valid = ContentDigest(bytes: Array(0..<32))
        #expect(valid?.bytes == Array(0..<32))
    }

    @Test("MailStore HTML deduplication persists updates when HTML changes and preserves cached HTML")
    func mailStoreHTMLDigestCaching() throws {
        let store = try MailStore(url: tempStore())
        var msg = message("m1", thread: "t1", at: 1)
        msg.bodyHTML = "<p>First version — café</p>"
        try store.upsert(thread("t1", [msg]), inInbox: true)
        #expect(store.bodyHTML(threadKey: "\(personal.id)/t1", messageID: "m1") == "<p>First version — café</p>")

        // Re-upserting identical HTML hits the ContentDigest cache and keeps the persisted blob intact.
        try store.upsert(thread("t1", [msg]), inInbox: true)
        #expect(store.bodyHTML(threadKey: "\(personal.id)/t1", messageID: "m1") == "<p>First version — café</p>")

        // Changing a single character produces a new ContentDigest and updates the stored HTML.
        msg.bodyHTML = "<p>First version — café!</p>"
        try store.upsert(thread("t1", [msg]), inInbox: true)
        #expect(store.bodyHTML(threadKey: "\(personal.id)/t1", messageID: "m1") == "<p>First version — café!</p>")
    }

    @Test("PortablePath normalizes Windows RFC 8089 leading-slash drive paths without altering UNC or POSIX paths")
    func windowsDrivePathNormalization() {
        #expect(PortablePath.normalizeWindowsDrivePath("/C:/Users/Alice/mail.db") == "C:/Users/Alice/mail.db")
        #expect(PortablePath.normalizeWindowsDrivePath("/c:\\Users\\Alice\\mail.db") == "c:\\Users\\Alice\\mail.db")
        #expect(PortablePath.normalizeWindowsDrivePath("/Z:") == "Z:")
        #expect(PortablePath.normalizeWindowsDrivePath("C:\\Users\\Alice\\mail.db") == "C:\\Users\\Alice\\mail.db")
        #expect(PortablePath.normalizeWindowsDrivePath("C:/Users/Alice/mail.db") == "C:/Users/Alice/mail.db")
        #expect(PortablePath.normalizeWindowsDrivePath("\\\\server\\share\\mail.db") == "\\\\server\\share\\mail.db")
        #expect(PortablePath.normalizeWindowsDrivePath("//server/share/mail.db") == "//server/share/mail.db")
        #expect(PortablePath.normalizeWindowsDrivePath("/tmp/woozy-mail/mail.db") == "/tmp/woozy-mail/mail.db")
        #expect(PortablePath.normalizeWindowsDrivePath("/a:not-a-drive") == "/a:not-a-drive")
        #expect(PortablePath.normalizeWindowsDrivePath(":memory:") == ":memory:")
        #expect(PortablePath.normalizeWindowsDrivePath("") == "")
    }

    @Test("Brief retry backoff doubles cleanly without C math pow() and caps at maxBriefBackoff")
    func backoffCalculation() {
        #expect(LiveMailService.backoff(attempts: Int.min) == 120)
        #expect(LiveMailService.backoff(attempts: 0) == 120)
        #expect(LiveMailService.backoff(attempts: 1) == 120)
        #expect(LiveMailService.backoff(attempts: 2) == 240)
        #expect(LiveMailService.backoff(attempts: 3) == 480)
        #expect(LiveMailService.backoff(attempts: 8) == 15_360)
        #expect(LiveMailService.backoff(attempts: 9) == LiveMailService.maxBriefBackoff)
        #expect(LiveMailService.backoff(attempts: 100) == LiveMailService.maxBriefBackoff)
        #expect(LiveMailService.backoff(attempts: Int.max) == LiveMailService.maxBriefBackoff)
    }
}
