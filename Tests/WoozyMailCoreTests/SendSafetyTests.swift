// Tests the rules that keep a send honest: header text is cleaned, a reply goes where Reply-To says, and a failure says whether the email can have gone.
import Foundation
import Testing
import WoozyMailCore

@Suite struct SendSafety {
    @Test func aSubjectIsOneLineWithNoControlCharacters() {
        #expect(HeaderText.oneLine("Hi\r\nBcc: eve@x.com") == "Hi Bcc: eve@x.com")
        #expect(HeaderText.oneLine("  Lunch\tplans\u{0}  ") == "Lunch plans")
        #expect(HeaderText.oneLine("Plain subject") == "Plain subject")
        #expect(ForwardText.subject("Notes\nBcc: eve@x.com") == "Fwd: Notes Bcc: eve@x.com")
    }

    @Test func onlyAPlainMailboxCountsAsAnAddress() {
        #expect(HeaderText.isMailbox("maren@fernhill.example"))
        #expect(HeaderText.isMailbox("first.last+tag@sub.host.example"))
        for odd in ["bob@x.com,eve@y.com", "bob@x.com eve@y.com", "bob", "bob@localhost", "-bob@x.com", "bob@x.com\nBcc:eve@y.com", "bob@@x.com", "<bob@x.com>", ""] {
            #expect(!HeaderText.isMailbox(odd), "\(odd)")
        }
    }

    private func thread(_ incoming: MailMessage) -> MailThread {
        MailThread(id: "t", accountID: "a", subject: "S", messages: [incoming])
    }

    @Test func aReplyGoesToReplyToWhenTheSenderNamedOne() {
        let form = MailMessage(id: "m", threadID: "t", from: MailAddress(name: "Forms", email: "no-reply@forms.example"),
                               to: [MailAddress(email: "me@example.com")], cc: [MailAddress(email: "kim@example.com")],
                               subject: "Enquiry", date: Date(), bodyText: "x", replyTo: [MailAddress(name: "Priya", email: "priya@client.example")])
        let one = ReplyRecipients.compute(thread: thread(form), me: ["me@example.com"], replyAll: false)
        #expect(one.to.map(\.email) == ["priya@client.example"] && one.cc.isEmpty)
        let all = ReplyRecipients.compute(thread: thread(form), me: ["me@example.com"], replyAll: true)
        #expect(all.to.map(\.email) == ["priya@client.example"])
        #expect(all.cc.map(\.email) == ["kim@example.com"])
    }

    @Test func anAddressThatHidesASecondOneIsLeftOut() {
        let odd = MailMessage(id: "m", threadID: "t", from: MailAddress(name: "Bob", email: "bob@x.com,eve@y.com"),
                              to: [MailAddress(email: "me@example.com"), MailAddress(email: "kim@example.com")], subject: "S", date: Date(), bodyText: "x")
        #expect(ReplyRecipients.compute(thread: thread(odd), me: ["me@example.com"], replyAll: false).to.isEmpty, "nobody, so the send is refused")
        #expect(ReplyRecipients.compute(thread: thread(odd), me: ["me@example.com"], replyAll: true).to.map(\.email) == ["kim@example.com"])
    }

    @Test func aMessageKeptBeforeReplyToWasReadStillLoads() throws {
        let old = #"{"id":"m","threadID":"t","from":{"email":"a@b.example"},"to":[],"cc":[],"subject":"S","date":0,"bodyText":"x","snippet":"","isFromMe":false}"#
        let message = try JSONDecoder().decode(MailMessage.self, from: Data(old.utf8))
        #expect(message.replyTo.isEmpty)
    }

    @Test func aFailureSaysWhetherTheEmailCanHaveGone() {
        #expect(SendFailure.from(MailError("Gmail said no.")) == .notSent("Gmail said no."))
        #expect(SendFailure.from(CommandTimedOut(tool: "gog", seconds: 90)) == .unknown("gog took longer than 90 seconds."))
        #expect(SendFailure.from(MailError("Could not reach Microsoft: timed out", noAnswer: true)) == .unknown("Could not reach Microsoft: timed out"))
        let newer = SendFailure.newerMessage(id: "m3", from: "Maren")
        #expect(SendFailure.from(newer) == newer)
        #expect(newer.localizedDescription == "Maren wrote again on this thread after your reply was written.")
    }
}
