// Checks that an invitation's calendar part becomes a file the invitation card can read: an unnamed text/calendar part is kept as invite.ics, and not twice when a named one came too.
import Foundation
import Testing
import WoozyMailCore
@testable import WoozyMailGmail

private func part(_ mime: String, name: String? = nil, attachment: String? = nil, data: String? = nil, parts: [GmailAPIPart]? = nil) -> GmailAPIPart {
    GmailAPIPart(mimeType: mime, filename: name, headers: [], body: GmailAPIBody(data: data, size: 900, attachmentId: attachment), parts: parts)
}

@Test func anUnnamedCalendarPartIsKeptAsInviteICS() {
    let message = part("multipart/alternative", parts: [part("text/plain", data: "aGk"), part("text/calendar", name: "", attachment: "cal-1")])
    let files = GmailParsing.attachments(in: message, messageID: "m1")
    #expect(files == [MailAttachment(id: "cal-1", messageID: "m1", name: "invite.ics", size: 900, mimeType: "text/calendar")])
}

@Test func googlesTwoCalendarPartsAreOneFile() {
    let message = part("multipart/mixed", parts: [
        part("multipart/alternative", parts: [part("text/plain", data: "aGk"), part("text/calendar", attachment: "cal-inline")]),
        part("application/ics", name: "invite.ics", attachment: "cal-file"),
    ])
    #expect(GmailParsing.attachments(in: message, messageID: "m1").map(\.id) == ["cal-file"])
}

@Test func aCalendarPartWithOnlyInlineDataIsNotAFile() {
    let message = part("multipart/alternative", parts: [part("text/plain", data: "aGk"), part("text/calendar", data: "QkVHSU4")])
    #expect(GmailParsing.attachments(in: message, messageID: "m1").isEmpty)
}
