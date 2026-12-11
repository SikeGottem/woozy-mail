// Proves the security rules against the fake servers: the app's own trust check refuses the test certificate, a server without TLS is refused, STARTTLS is required and safe, and the password never shows up in the clear, an error, the log or accounts.json.
#if canImport(Network) && canImport(Security)
import Foundation
import Testing
import WoozyMailCore
@testable import WoozyMailIMAP

private func plainSettings(port: Int, security: ServerSecurity) -> ServerSettings {
    ServerSettings(host: "localhost", port: port, security: security, username: "alex@mail.example.com")
}

@Suite(.serialized) struct SecurityTests {
    @Test func productionTrustRefusesTheTestCertificateOnIMAP() async throws {
        let h = try Harness()
        await #expect {
            _ = try await IMAPClient.connect(h.settings.imap, password: Secret(testPassword), timeout: 5, trust: .system)
        } throws: { error in
            (error as? MailError)?.message.contains("isn't trusted") == true
        }
        // The handshake never finished, so the server never decrypted a single command.
        #expect(h.imap.secureBytes.isEmpty)
        #expect(!h.imap.clearText.contains(testPassword))
    }

    @Test func productionTrustRefusesTheTestCertificateOnSMTP() async throws {
        let h = try Harness()
        await #expect {
            _ = try await SMTPClient.connect(h.settings.smtp, password: Secret(testPassword), timeout: 5, trust: .system)
        } throws: { untrusted($0) }
        #expect(h.smtp.secureBytes.isEmpty)
        #expect(h.smtpSync { $0.authUser } == nil)
    }

    @Test func theAppsOwnProviderUsesTheSystemTrustStore() async throws {
        let h = try Harness()
        // The public initialiser: the only one the app can call.
        let provider = IMAPProvider(settings: h.settings, passwords: h.passwords)
        await #expect { _ = try await provider.fetchInbox(limit: 5) } throws: { untrusted($0) }
        #expect(h.imap.secureBytes.isEmpty)
    }

    @Test func aServerThatNeverDoesTLSIsRefused() async throws {
        let state = FakeIMAPState()
        let server = try FakeServer(.plainOnly) { FakeIMAPSession(state: state, tls: .plainOnly) }
        defer { server.stop() }
        await #expect(throws: MailError.self) {
            _ = try await IMAPClient.connect(plainSettings(port: server.port, security: .tls), password: Secret(testPassword), timeout: 3, trust: .test)
        }
        // All it ever got was the start of a TLS handshake: no command, no name, no password.
        #expect(!server.clearText.contains("LOGIN"))
        #expect(!server.clearText.contains("AUTHENTICATE"))
        #expect(!server.clearText.contains(testPassword))
        #expect(!server.clearText.contains(Data("\0alex@mail.example.com\0\(testPassword)".utf8).base64EncodedString()))
    }

    @Test func aServerWithoutSTARTTLSIsRefusedBeforeSigningIn() async throws {
        let h = try Harness(imapSecurity: .startTLS) { imap, _ in imap.offerStartTLS = false }
        await #expect {
            _ = try await IMAPClient.connect(h.settings.imap, password: Secret(testPassword), timeout: 5, trust: .test)
        } throws: { error in
            (error as? MailError)?.message.contains("STARTTLS") == true
        }
        #expect(h.imap.clearText == "W1 CAPABILITY\r\n")
        #expect(h.imap.secureBytes.isEmpty)
    }

    @Test func aRefusedSTARTTLSStopsEverything() async throws {
        let h = try Harness(imapSecurity: .startTLS) { imap, _ in imap.refuseStartTLS = true }
        await #expect(throws: MailError.self) {
            _ = try await IMAPClient.connect(h.settings.imap, password: Secret(testPassword), timeout: 5, trust: .test)
        }
        #expect(h.imap.clearText == "W1 CAPABILITY\r\nW2 STARTTLS\r\n")
    }

    @Test func plainTextSlippedInAfterTheSTARTTLSYesIsRefused() async throws {
        let h = try Harness(imapSecurity: .startTLS) { imap, _ in imap.injectAfterStartTLS = true }
        await #expect {
            _ = try await IMAPClient.connect(h.settings.imap, password: Secret(testPassword), timeout: 5, trust: .test)
        } throws: { error in
            (error as? MailError)?.message.contains("unexpected data") == true
        }
        #expect(!h.imap.clearText.contains("AUTHENTICATE"))
        #expect(h.imap.secureBytes.isEmpty)
    }

    @Test func preauthOnAPlainConnectionIsRefused() async throws {
        let h = try Harness(imapSecurity: .startTLS) { imap, _ in imap.greeting = "* PREAUTH welcome" }
        await #expect(throws: MailError.self) {
            _ = try await IMAPClient.connect(h.settings.imap, password: Secret(testPassword), timeout: 5, trust: .test)
        }
        #expect(h.imap.clearBytes.isEmpty)
    }

    @Test func startTLSSignsInOnlyAfterTheUpgrade() async throws {
        let h = try Harness(imapSecurity: .startTLS, smtpSecurity: .startTLS)
        let client = try await IMAPClient.connect(h.settings.imap, password: Secret(testPassword), timeout: 5, trust: .test)
        await client.logout()
        #expect(h.imap.clearText == "W1 CAPABILITY\r\nW2 STARTTLS\r\n")
        #expect(h.imap.secureText.contains("AUTHENTICATE PLAIN"))
        // Capabilities were asked for again over TLS, not taken from before it.
        #expect(h.imap.secureText.hasPrefix("W3 CAPABILITY\r\n"))

        let smtp = try await SMTPClient.connect(h.settings.smtp, password: Secret(testPassword), timeout: 5, trust: .test)
        await smtp.quit()
        #expect(h.smtp.clearText == "EHLO [127.0.0.1]\r\nSTARTTLS\r\n")
        #expect(h.smtp.secureText.hasPrefix("EHLO [127.0.0.1]\r\nAUTH PLAIN "))
        #expect(h.smtpSync { $0.authUser } == "alex@mail.example.com")
    }

    @Test func afterSTARTTLSNothingGoesUntilTheCertificatePasses() async throws {
        let h = try Harness(imapSecurity: .startTLS, smtpSecurity: .startTLS)
        await #expect {
            _ = try await IMAPClient.connect(h.settings.imap, password: Secret(testPassword), timeout: 5, trust: .system)
        } throws: { untrusted($0) }
        await #expect {
            _ = try await SMTPClient.connect(h.settings.smtp, password: Secret(testPassword), timeout: 5, trust: .system)
        } throws: { untrusted($0) }
        // The command written straight after the upgrade was held by the TLS layer and dropped when the certificate failed.
        #expect(h.imap.clearText == "W1 CAPABILITY\r\nW2 STARTTLS\r\n")
        #expect(h.imap.secureBytes.isEmpty)
        #expect(h.smtp.clearText == "EHLO [127.0.0.1]\r\nSTARTTLS\r\n")
        #expect(h.smtp.secureBytes.isEmpty)
        // What did travel after the upgrade was the TLS handshake only: records starting 16 03, no words, no password.
        for relayed in [h.imap.relayedBytes, h.smtp.relayedBytes] {
            #expect(relayed.count > 5)
            #expect(Array(relayed.prefix(2)) == [0x16, 0x03])
            #expect(isOpaque(relayed))
        }
    }

    @Test func smtpWithoutSTARTTLSIsRefusedBeforeSigningIn() async throws {
        let h = try Harness(smtpSecurity: .startTLS) { _, smtp in smtp.offerStartTLS = false }
        await #expect {
            _ = try await SMTPClient.connect(h.settings.smtp, password: Secret(testPassword), timeout: 5, trust: .test)
        } throws: { error in
            (error as? MailError)?.message.contains("STARTTLS") == true
        }
        #expect(h.smtp.clearText == "EHLO [127.0.0.1]\r\n")
    }

    @Test func nothingButTheHandshakeIsWrittenBeforeTLS() async throws {
        let state = FakeIMAPState()
        let server = try FakeServer(.startTLS) { FakeIMAPSession(state: state, tls: .startTLS) }
        defer { server.stop() }
        let connection = SecureConnection(host: "localhost", port: server.port, security: .startTLS, timeout: 5, trust: .test)
        defer { connection.close() }
        _ = try await connection.readLine()
        await #expect(throws: MailError.self) { try await connection.write(Data("W1 LOGIN a b\r\n".utf8)) }
        #expect(server.clearBytes.isEmpty)
    }

    @Test func aWrongPasswordIsNeverRepeatedAnywhere() async throws {
        let sentinel = "sentinel-Pa55\"word\\x"
        let h = try Harness()
        let lines = LockedLines()
        Log.use { lines.append($0) }
        defer { Log.use(nil) }
        try h.passwords.setPassword(sentinel, for: h.settings.email)
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-imap-home-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: home) }
        try IMAPAccounts.upsert(h.settings, home: home)

        var message = ""
        do { _ = try await h.provider().fetchInbox(limit: 5) } catch { message = "\(error) \(error.localizedDescription)" }
        #expect(message.contains("didn't accept the username or app password"))
        var sendMessage = ""
        do { _ = try await h.provider().sendNew(to: ["jo@example.org"], cc: [], bcc: [], subject: "Hi", body: "Hello", attachments: []) }
        catch { sendMessage = "\(error) \(error.localizedDescription)" }
        #expect(sendMessage.contains("didn't accept"))
        #expect(h.smtpSync { $0.received.isEmpty })

        let file = try String(contentsOf: IMAPAccounts.file(home: home), encoding: .utf8)
        for text in [message, sendMessage, file, lines.all.joined(separator: "\n")] {
            #expect(!text.contains(sentinel))
            #expect(!text.contains("sentinel"))
        }
        #expect(!file.lowercased().contains("password"))
        #expect(String(describing: Secret(sentinel)) == "<hidden>")
        #expect(String(reflecting: Secret(sentinel)) == "<hidden>")
    }

    @Test func loginWithAPasswordThatNeedsQuotingWorks() async throws {
        let tricky = "a\"b\\c d{3}"
        let h = try Harness { imap, _ in
            imap.capabilities.removeAll { $0.hasPrefix("AUTH=") || $0 == "SASL-IR" }
            imap.password = tricky
        }
        let client = try await IMAPClient.connect(h.settings.imap, password: Secret(tricky), timeout: 5, trust: .test)
        await client.logout()
        #expect(h.imapSync { $0.log.contains("LOGIN") })
    }

    @Test func authenticateWithoutSASLIRWaitsForTheGoAhead() async throws {
        let h = try Harness { imap, _ in imap.capabilities.removeAll { $0 == "SASL-IR" } }
        let client = try await IMAPClient.connect(h.settings.imap, password: Secret(testPassword), timeout: 5, trust: .test)
        await client.logout()
        #expect(h.imap.secureText.contains("AUTHENTICATE PLAIN\r\n"))
    }

    @Test func smtpLoginMechanismWorks() async throws {
        let h = try Harness { _, smtp in smtp.mechanisms = ["LOGIN"] }
        let client = try await SMTPClient.connect(h.settings.smtp, password: Secret(testPassword), timeout: 5, trust: .test)
        await client.quit()
        #expect(h.smtpSync { $0.authUser } == "alex@mail.example.com")
    }

    @Test func noPasswordSavedSaysSoPlainly() async throws {
        let h = try Harness()
        try h.passwords.removePassword(for: h.settings.email)
        await #expect {
            _ = try await h.provider().fetchInbox(limit: 5)
        } throws: { error in
            (error as? MailError)?.message.contains("no password saved") == true
        }
        #expect(h.imap.secureBytes.isEmpty)
    }

    @Test func aClosedPortSaysSoPlainly() async throws {
        // Port 1 on this Mac: nothing listens there, and nothing leaves the machine.
        let settings = ServerSettings(host: "localhost", port: 1, security: .tls, username: "x@example.com")
        await #expect(throws: MailError.self) {
            _ = try await IMAPClient.connect(settings, password: Secret("x"), timeout: 3, trust: .test)
        }
    }
}

/// The reason a refused certificate gives, as the user reads it.
func untrusted(_ error: Error) -> Bool {
    (error as? MailError)?.message.contains("isn't trusted") == true
}

/// No command word, no address and no password anywhere in these bytes.
func isOpaque(_ data: Data) -> Bool {
    let text = String(decoding: data, as: UTF8.self)
    let base64 = Data("\0alex@mail.example.com\0\(testPassword)".utf8).base64EncodedString()
    return !["CAPABILITY", "AUTH", "LOGIN", "EHLO", "alex@mail.example.com", testPassword, base64].contains { text.contains($0) }
}

final class LockedLines: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []
    func append(_ line: String) { lock.withLock { lines.append(line) } }
    var all: [String] { lock.withLock { lines } }
}
#endif
