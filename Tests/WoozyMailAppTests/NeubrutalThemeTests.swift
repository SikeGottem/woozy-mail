// Tests Neubrutal's loud blocks: only Neubrutal has them, every other theme keeps Classic's event tint and type weights, a calendar's hue lands on the right loud fill, and black words read on every fill and every word colour on the open row.
import SwiftUI
import Testing
@testable import WoozyMail

@MainActor
@Suite struct NeubrutalThemeTests {
    @Test func onlyNeubrutalHasLoudBlocks() {
        for theme in Theme.all {
            for dark in [false, true] {
                for ic in [false, true] {
                    let ink = theme.ink(dark: dark, increaseContrast: ic, installed: { _ in false })
                    if theme.id == "neubrutal" {
                        #expect(ink.style.loud != nil)
                        #expect(ink.face.mediumForRegular)
                    } else {
                        #expect(ink.style.loud == nil, "\(theme.name) has no loud blocks")
                        #expect(!ink.face.mediumForRegular, "\(theme.name) keeps its regular weight")
                        // Without loud blocks the helpers hand back what Classic drew.
                        let blue = Color.hex(0x0070E0)
                        #expect(ink.eventTint(blue, 0.2) == blue.opacity(0.2 * ink.eventFill))
                        #expect(ink.loudFill(blue) == blue)
                        #expect(ink.eventEdge(blue) == blue)
                        #expect(ink.eventRingWidth == Stroke.ring)
                        // Square marks come from a loud style or from one that prints its marks (Broadsheet).
                        #expect(ink.mark.square == ink.style.printedMarks)
                    }
                }
            }
        }
    }

    @Test func aCalendarsHueLandsOnItsLoudFill() {
        let ink = Theme.neubrutal.ink(dark: false, increaseContrast: false)
        let fills = Dictionary(uniqueKeysWithValues: MailInk.neubrutalFills.map { ($0.hue, $0.colour) })
        #expect(ink.loudFill(.hex(0x8850D0)) == fills[268], "purple on pink")
        #expect(ink.loudFill(.hex(0x008C96)) == fills[182], "teal on lime")
        #expect(ink.loudFill(.hex(0x0070E0)) == fills[212], "blue on blue")
        #expect(ink.loudFill(.hex(0x888888)) == ink.style.loud?.plain, "a grey on the plain fill")
        // Every share is the solid fill; a past or unanswered block lies flat instead of standing on its shadow.
        let full = EventLook.tint(dark: false)
        #expect(ink.eventTint(.hex(0x0070E0), full) == fills[212])
        #expect(ink.eventTint(.hex(0x0070E0), full * EventLook.pastShare) == fills[212])
        #expect(ink.eventStands(full) && !ink.eventStands(full * EventLook.pastShare))
        #expect(!Theme.classic.ink(dark: false, increaseContrast: false).eventStands(full))
    }

    @Test(arguments: [false, true])
    func blockWordsReadOnEveryLoudFill(_ dark: Bool) {
        for ic in [false, true] {
            let ink = Theme.neubrutal.ink(dark: dark, increaseContrast: ic)
            let pairs = Contrast.loudPairs(ink)
            #expect(pairs.count == MailInk.neubrutalFills.count + 1 + 5)
            for pair in pairs { #expect(pair.ratio >= 4.5, "\(dark ? "dark" : "light")\(ic ? " IC" : ""): \(pair.name) \(pair.ratio)") }
        }
    }
}
