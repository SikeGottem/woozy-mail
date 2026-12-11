// A small SMTP submission client: TLS from the start or a required STARTTLS, sign-in with PLAIN or LOGIN, one message per connection, and a clear line between "not sent" and "may have gone".
import Foundation
import WoozyMailCore

struct SMTPReply: Sendable {
    var code: Int
    var lines: [String]
    var text: String { lines.joined(separator: " ") }
}

final class SMTPClient: @unchecked Sendable {
    let settings: ServerSettings
    private let connection: SecureConnection
    private(set) var extensions: Set<String> = []
    private var authMechanisms: Set<String> = []

    private init(settings: ServerSettings, connection: SecureConnection) {
        self.settings = settings
        self.connection = connection
    }

    /// Connects, secures and signs in. Anything that fails here is before a message was handed over.
    static func connect(_ settings: ServerSettings, password: Secret, timeout: TimeInterval = 60, trust: TrustPolicy = .system) async throws -> SMTPClient {
        guard settings.isUsable else { throw MailError("The SMTP server settings are incomplete.") }
        let connection = SecureConnection(host: settings.host, port: settings.port, security: settings.security, timeout: timeout, trust: trust,
                                          resourceTimeout: max(timeout * 20, 600))
        let client = SMTPClient(settings: settings, connection: connection)
        do {
            try await client.open()
            try await client.signIn(password)
            return client
        } catch {
            connection.close()
            throw error
        }
    }

    private func open() async throws {
        let greeting = try await readReply()
        guard greeting.code == 220 else { throw MailError("\(settings.host) turned the connection away.") }
        if settings.security == .startTLS {
            let hello = try await say("EHLO [127.0.0.1]", beforeTLS: true)
            guard hello.code == 250, Self.extensions(hello).contains("STARTTLS") else {
                throw MailError("\(settings.host) doesn't offer STARTTLS on port \(settings.port), so nothing was sent. Try SSL/TLS on port 465.")
            }
            let start = try await say("STARTTLS", beforeTLS: true)
            guard start.code == 220 else { throw MailError("\(settings.host) wouldn't start a secure connection, so nothing was sent.") }
            try connection.upgradeToTLS()
        }
        // What the server said before TLS is not trusted: ask again over the secure connection.
        let hello = try await say("EHLO [127.0.0.1]")
        guard hello.code == 250 else { throw MailError("\(settings.host) didn't answer as a mail server should.") }
        extensions = Self.extensions(hello)
        authMechanisms = Set(hello.lines.compactMap { line -> [String]? in
            let words = line.uppercased().split(separator: " ").map(String.init)
            return words.first == "AUTH" ? Array(words.dropFirst()) : nil
        }.flatMap { $0 })
        guard connection.isSecure else { throw MailError("Couldn't confirm a secure connection to \(settings.host).") }
    }

    private static func extensions(_ reply: SMTPReply) -> Set<String> {
        Set(reply.lines.dropFirst().compactMap { $0.uppercased().split(separator: " ").first.map(String.init) })
    }

    private func signIn(_ password: Secret) async throws {
        guard connection.isSecure else { throw MailError("Couldn't confirm a secure connection to \(settings.host).") }
        let reply: SMTPReply
        if authMechanisms.contains("PLAIN") {
            let token = Data("\0\(settings.username)\0\(password.reveal())".utf8).base64EncodedString()
            reply = try await say("AUTH PLAIN \(token)")
        } else if authMechanisms.contains("LOGIN") {
            let first = try await say("AUTH LOGIN")
            guard first.code == 334 else { throw Self.signInRefused(settings.host) }
            let second = try await say(Data(settings.username.utf8).base64EncodedString())
            guard second.code == 334 else { throw Self.signInRefused(settings.host) }
            reply = try await say(Data(password.reveal().utf8).base64EncodedString())
        } else {
            throw MailError("\(settings.host) doesn't offer a password sign-in Woozy Mail can use. It may need OAuth, which isn't supported.")
        }
        guard reply.code == 235 else { throw Self.signInRefused(settings.host) }
    }

    private static func signInRefused(_ host: String) -> MailError {
        // The server's words are not repeated: some echo what they were sent.
        MailError("\(host) didn't accept the username or app password for sending. Check them.")
    }

    /// Hands one message over. Throws `SendFailure.notSent` when the server refused it before taking it, and
    /// `SendFailure.unknown` when the message was handed over but no clear yes came back.
    func send(from: String, recipients: [String], message: Data) async throws {
        for address in [from] + recipients where !Self.isPlainAddress(address) {
            throw SendFailure.notSent("\(address) isn't an address that can be sent to.")
        }
        guard !recipients.isEmpty else { throw SendFailure.notSent("The email has nobody to go to.") }
        do {
            let mail = try await say("MAIL FROM:<\(from)>")
            guard mail.code == 250 else { throw SendFailure.notSent("\(settings.host) wouldn't send from \(from): \(Self.short(mail))") }
            for address in recipients {
                let rcpt = try await say("RCPT TO:<\(address)>")
                guard rcpt.code == 250 || rcpt.code == 251 else {
                    _ = try? await say("RSET")
                    throw SendFailure.notSent("\(settings.host) wouldn't send to \(address): \(Self.short(rcpt))")
                }
            }
            let data = try await say("DATA")
            guard data.code == 354 else { throw SendFailure.notSent("\(settings.host) wouldn't take the email: \(Self.short(data))") }
        } catch let failure as SendFailure {
            throw failure
        } catch {
            // Nothing of the message has gone yet.
            throw SendFailure.notSent(error.localizedDescription)
        }
        // Until the final "." the server holds an unfinished message, which it throws away if the connection ends: a write
        // cut off there means not sent. (The write goes in pieces, each with its own time limit, so a slow link isn't cut.)
        do {
            try await connection.write(Self.dotStuffed(message))
        } catch {
            connection.close()
            throw SendFailure.notSent("The email didn't finish going to \(settings.host), so the server dropped it and nothing was sent.")
        }
        // From the final "." on, no clear answer means it may have gone, and it is never sent again by itself.
        let done: SMTPReply
        do {
            try await connection.write(Data("\r\n.\r\n".utf8))
            // A server may check a big message before it answers the final ".": give it five times the usual wait.
            done = try await connection.patient(connection.timeout * 5) { try await readReply() }
        } catch {
            throw SendFailure.unknown("\(settings.host) gave no clear answer after the email was handed over, so it may have gone.")
        }
        guard done.code == 250 else {
            if done.code >= 500 { throw SendFailure.notSent("\(settings.host) refused the email: \(Self.short(done))") }
            throw SendFailure.unknown("\(settings.host) answered \(done.code) after taking the email, so it may have gone.")
        }
    }

    func quit() async {
        _ = try? await say("QUIT")
        connection.close()
    }

    // MARK: Wire

    /// Lines starting with "." get another "."; bare CR or LF become CRLF; trailing empty lines are dropped.
    static func dotStuffed(_ message: Data) -> Data {
        message.withUnsafeBytes { raw -> Data in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return Data() }
            var end = raw.count
            while end > 0 && (base[end - 1] == 13 || base[end - 1] == 10) {
                end -= 1
            }
            guard end > 0 else { return Data() }
            var out = Data()
            out.reserveCapacity(end + (end / 64) + 16)
            let dot = UInt8(ascii: ".")
            let crlf: [UInt8] = [13, 10]
            var i = 0
            var lineStart = true
            while i < end {
                if lineStart && base[i] == dot {
                    out.append(dot)
                }
                let runStart = i
                while i < end && base[i] != 13 && base[i] != 10 {
                    i += 1
                }
                if i > runStart {
                    out.append(base + runStart, count: i - runStart)
                }
                if i < end {
                    out.append(contentsOf: crlf)
                    if base[i] == 13 && i + 1 < end && base[i + 1] == 10 {
                        i += 2
                    } else {
                        i += 1
                    }
                    lineStart = true
                } else {
                    lineStart = false
                }
            }
            return out
        }
    }

    static func isPlainAddress(_ address: String) -> Bool {
        let (valid, invalid) = Recipients.read(address)
        return invalid.isEmpty && valid == [address]
    }

    private func say(_ line: String, beforeTLS: Bool = false) async throws -> SMTPReply {
        guard !line.contains("\r"), !line.contains("\n") else { throw MailError("That can't be sent to the mail server.") }
        try await connection.write(Data((line + "\r\n").utf8), beforeTLS: beforeTLS)
        return try await readReply()
    }

    /// One reply, read under an overall deadline and caps on its lines and bytes: a few short lines before TLS, more after.
    private func readReply() async throws -> SMTPReply {
        let secure = connection.isSecure
        let maxLines = secure ? 200 : 32
        let maxLine = secure ? 4_096 : 1_024
        return try await connection.within(secure ? connection.timeout * 4 : connection.timeout) {
            try await readReplyLines(maxLines: maxLines, maxLine: maxLine)
        }
    }

    private func readReplyLines(maxLines: Int, maxLine: Int) async throws -> SMTPReply {
        var lines: [String] = []
        while true {
            guard lines.count < maxLines else {
                connection.close()
                throw MailError("\(settings.host) sent far more than a reply, so Woozy Mail stopped reading.")
            }
            let raw = String(decoding: try await connection.readLine(maxLength: maxLine), as: UTF8.self)
            guard raw.count >= 3, let code = Int(raw.prefix(3)) else { throw MailError("\(settings.host) didn't answer as a mail server should.") }
            let rest = raw.dropFirst(4)
            lines.append(String(rest))
            if raw.count == 3 || raw[raw.index(raw.startIndex, offsetBy: 3)] != "-" { return SMTPReply(code: code, lines: lines) }
        }
    }

    private static func short(_ reply: SMTPReply) -> String { Log.scrub(String(reply.text.prefix(160))) }
}
