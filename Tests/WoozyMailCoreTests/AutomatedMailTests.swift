// Tests the plain rules for mail nobody reads a reply to: no-reply addresses, automated headers, and how such a brief loses its reply directions without losing an action.
import Foundation
import Testing
@testable import WoozyMailCore

private func mail(from email: String, replyTo: [String] = [], automated: Bool = false, bulk: Bool = false) -> MailThread {
    let message = MailMessage(id: "m1", threadID: "t", from: MailAddress(name: "Sender", email: email), subject: "Hello",
                              date: Date(timeIntervalSince1970: 1_800_000_000), bodyText: "Hello", isAutomated: automated)
    var withReplyTo = message
    withReplyTo.replyTo = replyTo.map { MailAddress(email: $0) }
    return MailThread(id: "t", accountID: "alex@example.com", subject: "Hello", messages: [withReplyTo], isBulk: bulk)
}

private func brief(_ kind: BriefKind, ask: String, directions: [String] = ["Yes, that was me"]) -> Brief {
    Brief(threadKey: "alex@example.com/t", messageID: "m1", kind: kind, ask: ask, want: "Something.", directions: directions,
          task: SuggestedTask(title: "Do it"), generatedAt: Date(timeIntervalSince1970: 1_800_000_000))
}

@Suite struct AutomatedMailTests {
    @Test(arguments: ["no-reply@accounts.example", "noreply@example.com", "NoReply+abc@example.com", "no_reply@example.com",
                      "do-not-reply@bank.example", "donotreply@bank.example", "do_not_reply@bank.example", "notifications@github.example",
                      "notification@shop.example", "alerts.notifications@shop.example", "mailer-daemon@mail.example",
                      "MAILER-DAEMON@mail.example", "bounce@list.example", "bounces+1234@list.example", "bounce-77@list.example"])
    func noReplyAddresses(_ email: String) {
        #expect(AutomatedMail.isNoReplyAddress(email))
    }

    @Test(arguments: ["nadia@juniperskincare.example", "replies@studio.example", "noreen@example.com", "notify-me-not@example.com",
                      "bouncer.club@example.com", "daemon@example.com", "kofi@tidepool.example", "reply@example.com"])
    func peopleAreNotNoReply(_ email: String) {
        #expect(!AutomatedMail.isNoReplyAddress(email))
    }

    @Test func headersThatSayAMachineSentIt() {
        #expect(AutomatedMail.headersSayAutomated(autoSubmitted: "auto-generated", listID: nil, listUnsubscribe: nil, precedence: nil))
        #expect(AutomatedMail.headersSayAutomated(autoSubmitted: "auto-replied", listID: nil, listUnsubscribe: nil, precedence: nil))
        #expect(!AutomatedMail.headersSayAutomated(autoSubmitted: "no", listID: nil, listUnsubscribe: nil, precedence: nil), "RFC 3834: no means a person")
        #expect(AutomatedMail.headersSayAutomated(autoSubmitted: nil, listID: "<team.lists.example>", listUnsubscribe: nil, precedence: nil))
        #expect(AutomatedMail.headersSayAutomated(autoSubmitted: nil, listID: nil, listUnsubscribe: "<mailto:u@example.com>", precedence: nil))
        #expect(AutomatedMail.headersSayAutomated(autoSubmitted: nil, listID: nil, listUnsubscribe: nil, precedence: "Bulk"))
        #expect(AutomatedMail.headersSayAutomated(autoSubmitted: nil, listID: nil, listUnsubscribe: nil, precedence: "list"))
        #expect(!AutomatedMail.headersSayAutomated(autoSubmitted: nil, listID: nil, listUnsubscribe: nil, precedence: "first-class"))
        #expect(!AutomatedMail.headersSayAutomated(autoSubmitted: " ", listID: "", listUnsubscribe: nil, precedence: nil))
    }

    @Test func whoAReplyCanReach() {
        #expect(AutomatedMail.takesReply(mail(from: "nadia@juniperskincare.example")))
        #expect(!AutomatedMail.takesReply(mail(from: "no-reply@accounts.example")))
        #expect(AutomatedMail.takesReply(mail(from: "no-reply@shop.example", replyTo: ["help@shop.example"])), "a Reply-To a person reads takes it")
        #expect(!AutomatedMail.takesReply(mail(from: "no-reply@shop.example", replyTo: ["noreply@shop.example"])))
        #expect(!AutomatedMail.takesReply(mail(from: "nadia@juniperskincare.example", automated: true)), "headers said a machine sent it")
        #expect(!AutomatedMail.takesReply(mail(from: "news@figma.example", bulk: true)), "receipts and newsletters")
        let mine = MailThread(id: "t", accountID: "a", subject: "s", messages: [
            MailMessage(id: "m", threadID: "t", from: MailAddress(email: "alex@example.com"), subject: "s", date: .now, bodyText: "", isFromMe: true),
        ])
        #expect(AutomatedMail.takesReply(mine), "nothing incoming: nothing to judge")
    }

    @Test func asksThatAreOnlyForAReply() {
        #expect(AutomatedMail.asksOnlyForReply("Reply to confirm the appointment"))
        #expect(AutomatedMail.asksOnlyForReply("Respond with your preferred time"))
        #expect(AutomatedMail.asksOnlyForReply("Answer the survey question"))
        #expect(AutomatedMail.asksOnlyForReply("Write back with the booking code"))
        #expect(AutomatedMail.asksOnlyForReply("Confirm the booking by reply"))
        #expect(AutomatedMail.asksOnlyForReply("Confirm attendance by replying"))
        #expect(!AutomatedMail.asksOnlyForReply("Verify your email address"))
        #expect(!AutomatedMail.asksOnlyForReply("Pay invoice 0142"))
        #expect(!AutomatedMail.asksOnlyForReply("Check the new sign-in to your account"))
        #expect(!AutomatedMail.asksOnlyForReply("Write the December posts"))
        #expect(!AutomatedMail.asksOnlyForReply(""))
    }

    @Test func anActionStaysButLosesItsReplies() {
        let guarded = AutomatedMail.guarded(brief(.needsYou, ask: "Check the new sign-in to your account"), for: mail(from: "no-reply@accounts.example"))
        #expect(guarded.kind == .needsYou, "an automated email can still need him")
        #expect(guarded.directions.isEmpty, "but nothing is offered to say back")
        #expect(guarded.ask == "Check the new sign-in to your account")
    }

    @Test func anAskForOnlyAReplyIsJustForReading() {
        let guarded = AutomatedMail.guarded(brief(.needsYou, ask: "Reply to confirm the appointment"), for: mail(from: "notifications@dental.example"))
        #expect(guarded.kind == .fyi)
        #expect(guarded.directions.isEmpty)
    }

    @Test func mailFromAPersonIsLeftAlone() {
        let original = brief(.needsYou, ask: "Reply to confirm the appointment", directions: ["Yes", "No"])
        #expect(AutomatedMail.guarded(original, for: mail(from: "maren@fernhill.example")) == original)
        let fyi = brief(.fyi, ask: "Board photos are in the Drive", directions: [])
        #expect(AutomatedMail.guarded(fyi, for: mail(from: "no-reply@drive.example")) == fyi)
    }
}
