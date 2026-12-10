// Checks that an invitation sent only as an unnamed text/calendar part is kept among an IMAP message's files, and not twice when a named calendar file came too.
import Foundation
import Testing
import WoozyMailCore
@testable import WoozyMailIMAP

@Test func anUnnamedCalendarPartIsAFile() throws {
    let text = #"(("TEXT" "PLAIN" ("CHARSET" "utf-8") NIL NIL "7BIT" 20 2 NIL NIL NIL NIL)("TEXT" "HTML" ("CHARSET" "utf-8") NIL NIL "7BIT" 40 1 NIL NIL NIL NIL)("TEXT" "CALENDAR" ("CHARSET" "utf-8" "METHOD" "REQUEST") NIL NIL "BASE64" 900 12 NIL NIL NIL NIL) "ALTERNATIVE" NIL NIL NIL NIL)"#
    let layout = BodyStructure.layout(BodyStructure.parts(try IMAPWire.parse(Data(text.utf8))[0]))
    #expect(layout.plain?.section == "1" && layout.html?.section == "2")
    #expect(layout.files.map(\.section) == ["3"])
    #expect(layout.files.first?.mimeType == "text/calendar")
}

@Test func aNamedCalendarFileIsNotDoubled() throws {
    let text = #"((("TEXT" "PLAIN" ("CHARSET" "utf-8") NIL NIL "7BIT" 20 2 NIL NIL NIL NIL)("TEXT" "CALENDAR" ("CHARSET" "utf-8") NIL NIL "7BIT" 900 12 NIL NIL NIL NIL) "ALTERNATIVE" NIL NIL NIL NIL)("APPLICATION" "ICS" ("NAME" "invite.ics") NIL NIL "BASE64" 1200 NIL ("ATTACHMENT" ("FILENAME" "invite.ics")) NIL NIL) "MIXED" NIL NIL NIL NIL)"#
    let layout = BodyStructure.layout(BodyStructure.parts(try IMAPWire.parse(Data(text.utf8))[0]))
    #expect(layout.files.map(\.section) == ["2"])
}
