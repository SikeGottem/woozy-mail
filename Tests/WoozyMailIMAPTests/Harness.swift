// Starts a fake IMAP and a fake SMTP server on localhost with made-up mail, and an IMAPProvider pointed at them that trusts only the test certificate.
#if canImport(Network) && canImport(Security)
import Foundation
import WoozyMailCore
@testable import WoozyMailIMAP

let testPassword = "fake-app-password-1"

final class Harness {
    let imapState = FakeIMAPState()
    let smtpState = FakeSMTPState()
    let imap: FakeServer
    let smtp: FakeServer
    let files: URL
    let passwords: InMemoryPasswordStore
    let settings: IMAPAccountSettings

    static let sendDate = Date(timeIntervalSince1970: 1_796_000_000)

    init(imapSecurity: FakeSecurity = .tls, smtpSecurity: FakeSecurity = .tls, configure: (FakeIMAPState, FakeSMTPState) -> Void = { _, _ in }) throws {
        imapState.mailboxes = Fixtures.mailboxes()
        configure(imapState, smtpState)
        let istate = imapState, sstate = smtpState
        imap = try FakeServer(imapSecurity) { FakeIMAPSession(state: istate, tls: imapSecurity) }
        smtp = try FakeServer(smtpSecurity) { FakeSMTPSession(state: sstate, tls: smtpSecurity) }
        files = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-imap-files-\(UUID().uuidString)", isDirectory: true)
        passwords = InMemoryPasswordStore(["alex@mail.example.com": testPassword])
        settings = IMAPAccountSettings(
            email: "alex@mail.example.com", label: "Studio",
            imap: ServerSettings(host: "localhost", port: imap.port, security: imapSecurity == .startTLS ? .startTLS : .tls, username: "alex@mail.example.com"),
            smtp: ServerSettings(host: "localhost", port: smtp.port, security: smtpSecurity == .startTLS ? .startTLS : .tls, username: "alex@mail.example.com"))
    }

    deinit {
        imap.stop()
        smtp.stop()
        try? FileManager.default.removeItem(at: files)
    }

    func provider(trust: TrustPolicy = .test, now: Date = Harness.sendDate) -> IMAPProvider {
        IMAPProvider(settings: settings, passwords: passwords, trust: trust, timeout: 5, files: files, now: { now },
                     fromName: { "Alex Chen" }, newMessageID: { _ in "<sent-1@mail.example.com>" }, newBoundary: { "=_woozy_TEST" },
                     timeZone: TimeZone(identifier: "Australia/Sydney")!)
    }

    /// Reads the fake server's state on its own queue.
    func imapSync<T>(_ body: (FakeIMAPState) -> T) -> T { imap.queue.sync { body(imapState) } }
    func smtpSync<T>(_ body: (FakeSMTPState) -> T) -> T { smtp.queue.sync { body(smtpState) } }

    func flags(_ mailbox: String, uid: Int) -> Set<String> {
        imapSync { $0.mailbox(mailbox)?.messages.first { $0.uid == uid }?.flags ?? [] }
    }
    func uids(_ mailbox: String) -> [Int] { imapSync { $0.mailbox(mailbox)?.messages.map(\.uid) ?? [] } }
    func subjects(_ mailbox: String) -> [String] {
        imapSync { state in (state.mailbox(mailbox)?.messages ?? []).map { MailHeaders($0.full).first("Subject") ?? "" } }
    }
}

enum Fixtures {
    static let pdf = Data("%PDF-1.4 made-up plan".utf8)

    static func mailboxes() -> [FakeMailbox] {
        let inbox = FakeMailbox("INBOX", messages: [
            .mail(uid: 1, from: "Maren Holt <maren@studio.example.com>", subject: "Site walk Friday?", id: "<a1@studio.example.com>",
                  date: "Mon, 30 Nov 2026 09:00:00 +1100", flags: ["\\Seen"],
                  part: .text("Hi Alex,\nCan you do the site walk on Friday at 10?\nMaren")),
            .mail(uid: 2, from: "Letters <news@letters.example.com>", subject: "This week in tiles", id: "<n1@letters.example.com>",
                  date: "Tue, 1 Dec 2026 08:00:00 +1100", extra: ["List-Unsubscribe: <https://letters.example.com/u>", "List-Id: <tiles.letters.example.com>"],
                  flags: ["\\Seen"],
                  part: .multipart(subtype: "alternative", parts: [.text("Tiles are back."), .html("<html><body><p>Tiles are <b>back</b>.</p></body></html>")])),
            .mail(uid: 3, from: "Maren Holt <maren@studio.example.com>", subject: "Re: Site walk Friday?", id: "<a3@studio.example.com>",
                  date: "Wed, 2 Dec 2026 11:00:00 +1100", inReplyTo: "<a2@mail.example.com>",
                  references: ["<a1@studio.example.com>", "<a2@mail.example.com>"],
                  part: .multipart(subtype: "mixed", parts: [
                    .text("Great, see you then. Plan attached.\n\nOn Tue, 1 Dec 2026 at 10:00, Alex Chen <alex@mail.example.com> wrote:\n> Friday at 10 works."),
                    .file("plan.pdf", pdf),
                  ])),
            .mail(uid: 4, from: "Jo Park <jo@example.org>", subject: "Lunch", id: "<b1@example.org>", date: "Thu, 3 Dec 2026 12:00:00 +1100",
                  flags: ["\\Seen"], part: .text("Lunch next week?")),
            .mail(uid: 5, from: "Jo Park <jo@example.org>", subject: "Re: Lunch", id: "<b2@example.org>", date: "Fri, 4 Dec 2026 12:00:00 +1100",
                  part: .text("Or Thursday?")),
            .mail(uid: 6, from: "Sam Reed <sam@example.net>", subject: "Out of office", id: "<o1@example.net>", date: "Sat, 5 Dec 2026 09:00:00 +1100",
                  extra: ["Auto-Submitted: auto-replied"], flags: ["\\Seen"], part: .text("I'm away until Monday.")),
        ])
        let sent = FakeMailbox("Sent Messages", specialUse: "\\Sent", uidValidity: 8, messages: [
            .mail(uid: 1, from: "Alex Chen <alex@mail.example.com>", to: "Maren Holt <maren@studio.example.com>", subject: "Re: Site walk Friday?",
                  id: "<a2@mail.example.com>", date: "Tue, 1 Dec 2026 10:00:00 +1100", inReplyTo: "<a1@studio.example.com>",
                  references: ["<a1@studio.example.com>"], flags: ["\\Seen"], part: .text("Friday at 10 works.")),
        ])
        let archive = FakeMailbox("Old Mail", specialUse: "\\Archive", uidValidity: 9, messages: [
            .mail(uid: 1, from: "Billing <billing@example.net>", subject: "Invoice 42", id: "<c1@example.net>", date: "Mon, 2 Nov 2026 09:00:00 +1100",
                  flags: ["\\Seen"], part: .text("Invoice 42 for the tiles is attached as text: 120 dollars.")),
        ])
        return [inbox, sent, archive, FakeMailbox("Drafts", specialUse: "\\Drafts", uidValidity: 10)]
    }
}
#endif
