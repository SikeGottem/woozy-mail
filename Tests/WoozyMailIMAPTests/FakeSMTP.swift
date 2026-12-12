// A scripted fake SMTP submission server for the tests: EHLO, STARTTLS, AUTH PLAIN and LOGIN, MAIL, RCPT, DATA; it keeps each message's envelope and exact bytes, and can refuse a recipient or vanish after the data.
#if canImport(Network) && canImport(Security)
import Foundation
@testable import WoozyMailIMAP

struct ReceivedMail: Sendable {
    var from: String
    var recipients: [String]
    /// The DATA bytes as they came, dot-stuffing included, without the final "." line.
    var data: Data
}

final class FakeSMTPState: @unchecked Sendable {
    var user = "alex@mail.example.com"
    var password = "fake-app-password-1"
    var mechanisms = ["PLAIN", "LOGIN"]
    var offerStartTLS = true
    var refuseRecipient: String?
    /// Closes the connection after the message's final "." instead of answering.
    var vanishAfterData = false
    /// Extra "250-" lines in the EHLO answer, before or after TLS.
    var extraEhloLines = 0
    var received: [ReceivedMail] = []
    /// Stops reading once DATA starts, so a big message never finishes going.
    var stallInData = false
    /// Extra time per 64 KiB read during DATA, regardless of how TLS groups the bytes.
    var dataReadDelay: TimeInterval = 0
    var authUser: String?
}

final class FakeSMTPSession: FakeSession {
    var link: FakeLink!
    let state: FakeSMTPState
    let tls: FakeSecurity
    private let buffer = LineBuffer()
    private var inData = false
    private var data = Data()
    private var from = ""
    private var recipients: [String] = []
    private var authed = false
    private var loginStep = 0
    private var loginUser = ""

    init(state: FakeSMTPState, tls: FakeSecurity) { self.state = state; self.tls = tls }

    func started() { link.send("220 smtp.mail.example.com fake ESMTP\r\n") }

    func received(_ bytes: Data) {
        buffer.append(bytes)
        while let raw = buffer.nextLine() {
            if inData {
                if raw == Data(".".utf8) {
                    inData = false
                    link.receiveDelay = 0
                    state.received.append(ReceivedMail(from: from, recipients: recipients, data: data))
                    if state.vanishAfterData { link.close(); return }
                    link.send("250 2.0.0 queued\r\n")
                } else {
                    data.append(raw)
                    data.append(Data("\r\n".utf8))
                }
                continue
            }
            let line = String(decoding: raw, as: UTF8.self)
            if loginStep > 0 {
                let decoded = String(decoding: Data(base64Encoded: line) ?? Data(), as: UTF8.self)
                if loginStep == 1 { loginUser = decoded; loginStep = 2; link.send("334 UGFzc3dvcmQ6\r\n") } else {
                    loginStep = 0
                    finish(user: loginUser, pass: decoded)
                }
                continue
            }
            let upper = line.uppercased()
            if upper.hasPrefix("EHLO") {
                var lines = ["250-smtp.mail.example.com"] + Array(repeating: "250-X-PADDING", count: state.extraEhloLines)
                if link.isSecure { lines.append("250-AUTH " + state.mechanisms.joined(separator: " ")) }
                else if state.offerStartTLS && tls == .startTLS { lines.append("250-STARTTLS") }
                lines.append("250 8BITMIME")
                link.send(lines.joined(separator: "\r\n") + "\r\n")
            } else if upper == "STARTTLS" {
                guard tls == .startTLS, !link.isSecure else { link.send("502 no\r\n"); continue }
                link.startTLS(reply: "220 go ahead\r\n", session: self)
            } else if upper.hasPrefix("AUTH PLAIN ") {
                guard link.isSecure else { link.send("538 encryption required\r\n"); continue }
                let token = Data(base64Encoded: String(line.dropFirst(11))) ?? Data()
                let parts = token.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
                finish(user: parts.count == 3 ? parts[1] : "", pass: parts.count == 3 ? parts[2] : "")
            } else if upper == "AUTH LOGIN" {
                guard link.isSecure else { link.send("538 encryption required\r\n"); continue }
                loginStep = 1
                link.send("334 VXNlcm5hbWU6\r\n")
            } else if upper.hasPrefix("MAIL FROM:") {
                guard authed else { link.send("530 sign in first\r\n"); continue }
                from = String(line.dropFirst(10)).trimmingCharacters(in: CharacterSet(charactersIn: "<> "))
                recipients = []
                link.send("250 ok\r\n")
            } else if upper.hasPrefix("RCPT TO:") {
                let to = String(line.dropFirst(8)).trimmingCharacters(in: CharacterSet(charactersIn: "<> "))
                if to == state.refuseRecipient { link.send("550 5.1.1 no such user\r\n"); continue }
                recipients.append(to)
                link.send("250 ok\r\n")
            } else if upper == "DATA" {
                inData = true
                data = Data()
                link.send("354 go on\r\n")
                if state.stallInData { link.paused = true }
                link.receiveDelay = state.dataReadDelay
            } else if upper == "RSET" {
                recipients = []
                link.send("250 ok\r\n")
            } else if upper == "QUIT" {
                link.send("221 bye\r\n")
                link.close()
            } else {
                link.send("500 what\r\n")
            }
        }
    }

    private func finish(user: String, pass: String) {
        if user == state.user && pass == state.password {
            authed = true
            state.authUser = user
            link.send("235 ok\r\n")
        } else {
            link.send("535 5.7.8 bad credentials\r\n")
        }
    }
}
#endif
