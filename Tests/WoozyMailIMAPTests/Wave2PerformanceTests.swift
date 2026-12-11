// Tests for Wave 2C IMAP performance and stability fixes: budget-exceeded tagged completion, cached body skips, LRU cache bounds, auth backoff, and byte-level dotStuffed/quotedPrintable parity.
#if canImport(Network) && canImport(Security)
import Foundation
import Testing
import WoozyMailCore
@testable import WoozyMailIMAP

@Suite(.serialized) struct Wave2IMAPPerformanceTests {
    // MARK: IMAP-01: budget exceeded never swallows tagged completion

    @Test func budgetExceededThrowsTooMuchPromptlyAndKeepsConnectionInStep() async throws {
        let h = try Harness()
        let client = try await IMAPClient.connect(h.settings.imap, password: Secret(testPassword), timeout: 5, trust: .test)
        defer { Task { await client.logout() } }
        _ = try await client.open("INBOX", readOnly: true)

        // 6 messages' headers far exceed 120 bytes, so budget goes negative on the first untagged FETCH line.
        // Previously readResponse swallowed the final tagged OK line too and deadlocked until commandDeadline (50s).
        let started = Date()
        await #expect(throws: IMAPClient.TooMuch.self) {
            _ = try await client.fetch("1:6", items: "UID BODY.PEEK[HEADER]", maxBytes: 120)
        }
        #expect(Date().timeIntervalSince(started) < 2.0)
        #expect(!client.isClosed, "connection should remain open and synchronized after draining to the tagged completion")

        // Next command on the exact same connection succeeds cleanly.
        let noop = try await client.command([.text("NOOP")])
        #expect(noop.status == "OK")
    }

    // MARK: IMAP-02: cached bodies skip redundant EXAMINE/NOOP round-trips

    @Test func cachedBodiesSkipRedundantExamineAndNoopRoundTrips() async throws {
        let h = try Harness()
        let provider = h.provider()

        let first = try await provider.fetchInbox(limit: 10)
        #expect(first.count == 4)

        h.imapSync { $0.log.removeAll() }
        let second = try await provider.fetchInbox(limit: 10)
        #expect(second.map(\.id) == first.map(\.id))
        #expect(second.flatMap(\.messages).map(\.bodyText) == first.flatMap(\.messages).map(\.bodyText))

        let commands = h.imapSync { $0.log }
        let examineOrNoop = commands.filter { $0 == "EXAMINE" || $0 == "NOOP" }
        let uidFetches = commands.filter { $0 == "UID FETCH" }
        // Only one EXAMINE/NOOP for INBOX and one for Sent Messages during window discovery; zero per-message round-trips.
        #expect(examineOrNoop.count <= 2, "expected at most 2 EXAMINE/NOOP commands, got \(commands)")
        #expect(uidFetches.isEmpty, "all bodies are cached so no UID FETCH should be sent, got \(commands)")
    }

    // MARK: IMAP-03: bounded LRU cache eviction

    @Test func sessionBodyCacheEnforcesEntryAndByteBudgets() async throws {
        let h = try Harness()
        let session = IMAPSession(settings: h.settings, passwords: h.passwords, trust: .test, timeout: 5)
        var bodies: [MessageLocation: StoredBody] = [:]
        for uid in 1...(IMAPSession.maxBodyEntries + 25) {
            let loc = MessageLocation(mailbox: "INBOX", uidValidity: 1, uid: uid)
            bodies[loc] = StoredBody(text: "Message \(uid)", html: nil, quoted: nil)
        }
        await session.commitCaches(bodies: bodies)
        #expect(session.bodies.count == IMAPSession.maxBodyEntries)

        // Byte budget enforcement: storing many 1 MB HTML bodies must evict down to <= maxBodyBytes.
        let bigHTML = String(repeating: "a", count: 1_000_000)
        var bigBodies: [MessageLocation: StoredBody] = [:]
        for uid in 1...24 {
            let loc = MessageLocation(mailbox: "Archive", uidValidity: 2, uid: uid)
            bigBodies[loc] = StoredBody(text: "Big \(uid)", html: bigHTML, quoted: nil)
        }
        await session.commitCaches(bodies: bigBodies)
        let totalBytes = session.bodies.values.reduce(0) { $0 + $1.utf8ByteCount }
        #expect(totalBytes <= IMAPSession.maxBodyBytes)
    }

    // MARK: OUTLOOK-02 (IMAP part): per-account auth backoff

    @Test func authFailureBacksOffBackgroundPollsAndClearsOnPasswordUpdate() async throws {
        let h = try Harness()
        try h.passwords.setPassword("wrong-password", for: h.settings.email)
        let provider = h.provider()

        // First background poll tries to authenticate and fails.
        await #expect(throws: MailError.self) { _ = try await provider.fetchInbox(limit: 5) }
        let authAfterFirst = h.imapSync { $0.log.filter { $0 == "AUTHENTICATE" || $0 == "LOGIN" }.count }
        #expect(authAfterFirst == 1)

        // Immediate second background poll hits backoff and does NOT hammer the server.
        await #expect(throws: MailError.self) { _ = try await provider.fetchInbox(limit: 5) }
        let authAfterSecond = h.imapSync { $0.log.filter { $0 == "AUTHENTICATE" || $0 == "LOGIN" }.count }
        #expect(authAfterSecond == 1)

        // Updating the password in the store immediately clears backoff and succeeds.
        try h.passwords.setPassword(testPassword, for: h.settings.email)
        let threads = try await provider.fetchInbox(limit: 5)
        #expect(threads.count == 4)
    }

    // MARK: IMAP-06: dotStuffed & quotedPrintable byte-for-byte parity

    private static func referenceDotStuffed(_ message: Data) -> Data {
        let text = String(decoding: message, as: UTF8.self)
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n")
        var body = lines.map { $0.hasPrefix(".") ? "." + $0 : $0 }
        while body.last == "" { body.removeLast() }
        return Data(body.joined(separator: "\r\n").utf8)
    }

    private static func referenceQuotedPrintable(_ text: String) -> String {
        let normalised = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var out: [String] = []
        for line in normalised.components(separatedBy: "\n") {
            var encoded: [String] = []
            let bytes = Array(line.utf8)
            for (index, byte) in bytes.enumerated() {
                let last = index == bytes.count - 1
                if byte == UInt8(ascii: "=") || byte > 126 || (byte < 32 && byte != 9) || (last && (byte == 32 || byte == 9)) {
                    encoded.append(String(format: "=%02X", byte))
                } else {
                    encoded.append(String(Character(Unicode.Scalar(byte))))
                }
            }
            var current = ""
            for piece in encoded {
                if current.count + piece.count > 75 {
                    out.append(current + "=")
                    current = ""
                }
                current += piece
            }
            out.append(current)
        }
        return out.joined(separator: "\r\n")
    }

    @Test func dotStuffedMatchesReferenceByteForByte() {
        let samples = [
            "",
            "\r\n",
            "\r\n\r\n",
            "\n\n",
            ".",
            "..",
            ".a\r\nb\n..c\r\n",
            "a\r\n\r\nb\r\n\r\n",
            "\r\n.leading\rsingle\r\r\n.end.",
            "Header: value\r\n\r\n.dot\r\n..\r\nplain\r\n.\r\n\r\n",
            String(repeating: ".line with dots...\r\nnormal line\n", count: 200),
        ]
        for sample in samples {
            let input = Data(sample.utf8)
            #expect(SMTPClient.dotStuffed(input) == Self.referenceDotStuffed(input), "mismatch for \(sample.debugDescription)")
        }
    }

    @Test func quotedPrintableMatchesReferenceByteForByte() {
        let samples = [
            "",
            "\n",
            "\r\n",
            "plain text",
            "trailing space \nnext\t\r\nend ",
            "equals = sign == café ☕\r\n" + String(repeating: "a", count: 75) + "\n" + String(repeating: "b", count: 76),
            String(repeating: "word ", count: 40) + "\nend = é \r\t\u{01}\u{7F}\n.dot",
            String(repeating: "é", count: 50) + " \r\n" + String(repeating: "=", count: 40),
        ]
        for sample in samples {
            #expect(OutgoingMessage.quotedPrintable(sample) == Self.referenceQuotedPrintable(sample), "mismatch for \(sample.debugDescription)")
        }
    }

    @Test func base64DecodesPaddedUnpaddedAndWhitespace() {
        #expect(String(decoding: MIME.base64(Data("aGVs\r\nbG8=".utf8)), as: UTF8.self) == "hello")
        #expect(String(decoding: MIME.base64(Data("aGVsbG8".utf8)), as: UTF8.self) == "hello")
        #expect(MIME.base64(Data()).isEmpty)
    }
}
#endif
