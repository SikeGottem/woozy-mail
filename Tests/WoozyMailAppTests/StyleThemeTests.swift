// Tests the style hooks and the Noir theme: the four colour themes keep Classic's style, Noir's roles and drawing choices, its font and fallback, that letter case is only drawn (the words underneath stay as written), and Noir's words, inverted rows, red and Home holding their contrast in every mode and with picked accents.
import AppKit
import Foundation
import SwiftUI
import Testing
@testable import WoozyMail
import WoozyMailCore

@MainActor
@Suite struct StyleThemeTests {
    private func model() -> AppModel {
        AppModel(service: SampleMailService(now: snapshotNow, draftDelay: .zero), clock: { snapshotNow })
    }

    @Test func noirIsRegisteredAfterTheColourThemes() {
        #expect(Array(Theme.all.map(\.id).prefix(5)) == ["classic", "bento", "graphite", "amber-glass", "noir"])
        #expect(Theme.named("noir").name == "Noir")
    }

    @Test func theColourThemesKeepClassicsStyle() {
        for theme in Theme.all where ["classic", "bento", "graphite", "amber-glass"].contains(theme.id) {
            for dark in [false, true] {
                for ic in [false, true] {
                    let ink = theme.ink(dark: dark, increaseContrast: ic, installed: { _ in false })
                    #expect(ink.style == .classic, "\(theme.name) draws as Classic beyond its colours")
                    #expect(!ink.style.isStyled)
                    #expect(ink.eventFill == 1)
                }
            }
        }
    }

    @Test func classicsStyleDefaultsChangeNothing() {
        let style = ThemeStyle.classic
        for role in [ThemeStyle.Role.display, .label, .body] {
            let type = style.type(role)
            #expect(type.weight == nil && type.scale == 1 && !type.uppercase && type.tracking == nil && type.lineSpacing == nil)
        }
        #expect(style.controls == .filled && style.primary == .filled && style.cards == .filled && !style.rowRules)
        #expect(style.selection == .wash && style.focus == .ring && style.iconWeight == nil && style.links == .accent)
        #expect(!style.greyscale && style.grain == 0 && style.dots == .hues && style.homePanel == .deepColour)
        // Through the ink: Classic's fonts and tracking are what they were.
        let classic = Theme.classic.ink(dark: false, increaseContrast: false)
        #expect(classic.font(.title, .bold, role: .display) == .system(size: 22, weight: .bold))
        #expect(classic.font(.note, .semibold, role: .label) == .system(size: 14, weight: .semibold))
        #expect(classic.tracking(.title, role: .display) == -0.2)
        #expect(classic.lineSpacing(.body, role: .body) == 3)
        #expect(classic.displayFont(size: 64, weight: .heavy) == .system(size: 64, weight: .heavy))
    }

    @Test func noirDrawsInStyleNotOnlyColour() {
        for dark in [false, true] {
            let ink = Theme.noir.ink(dark: dark, increaseContrast: false, installed: { _ in true })
            #expect(ink.style.isStyled)
            #expect(ink.style.display.uppercase && ink.style.display.weight == .light && ink.style.display.scale > 1)
            #expect(ink.style.label.uppercase && ink.style.label.weight == .regular)
            #expect(!ink.style.body.uppercase, "running text and names stay as written")
            #expect(ink.radius == RadiusScale(compact: 0, control: 0, card: 0, box: 0, sheet: 0, modal: 0))
            #expect(ink.sheet.shadows.isEmpty && ink.floatingShadows.isEmpty && ink.modalShadows.isEmpty && ink.objectShadows.isEmpty)
            #expect(ink.style.cards == .ruled && ink.style.controls == .lined && ink.style.selection == .inverted)
            #expect(ink.style.primary == .dot && ink.style.links == .underlinedInk && ink.style.dots == .ink)
            #expect(ink.eventFill == 0)
            // Ink and ground are pure black and white.
            #expect(Contrast.RGBA(ink.paper) == (dark ? .init(0, 0, 0) : .init(1, 1, 1)))
            #expect(Contrast.RGBA(ink.primary) == (dark ? .init(1, 1, 1) : .init(0, 0, 0)))
            // Its marks have no hue.
            for dot in ink.dots {
                let c = Contrast.RGBA(dot)
                #expect(abs(c.r - c.g) < 0.01 && abs(c.g - c.b) < 0.01)
            }
            #expect(ink.doneMark == ink.primary)
            #expect(ink.choiceMark == ink.primary)
        }
        // Grain only where it may be drawn.
        #expect(Theme.noir.ink(dark: true, increaseContrast: false).style.grain > 0)
        #expect(Theme.noir.ink(dark: true, increaseContrast: true).style.grain == 0)
    }

    @Test func noirUsesHelveticaNeueAndFallsBackToTheSystemFace() {
        let installed = Theme.noir.face(installed: { $0 == "Helvetica Neue" })
        #expect(installed.family == "Helvetica Neue")
        let missing = Theme.noir.face(installed: { _ in false })
        #expect(missing.family == nil && missing.design == .default)
        #expect(!Theme.noir.hasItsFont(installed: { _ in false }))
        // It ships with macOS, so this Mac has it.
        #expect(Theme.noir.hasItsFont())
    }

    @Test func letterCaseIsDrawnNeverWritten() async {
        let service = SampleMailService(now: snapshotNow, draftDelay: .zero)
        let model = AppModel(service: service, clock: { snapshotNow })
        model.apply(service.current)
        let before = (model.commandItems.map(\.label), model.navigable.map(\.senderName))
        model.setTheme("noir")
        model.openCommandBar()
        model.closeCommandBar()
        let after = (model.commandItems.map(\.label), model.navigable.map(\.senderName))
        #expect(before.0 == after.0 && before.1 == after.1, "no word in the model is uppercased by the theme")
        #expect(after.1.contains { $0 != $0.uppercased() })
        // The size and tracking change with the role; the string the Text is given never does.
        let ink = Theme.noir.ink(dark: true, increaseContrast: false, installed: { _ in true })
        #expect(abs(ink.tracking(.note, role: .label) - 0.02 * 14) < 0.001)
        #expect(abs(ink.tracking(.title, role: .display) - (0.012 * 22 * 1.25)) < 0.001)
    }

    @Test(arguments: [false, true])
    func noirsRedReadsOnBlackAndOnWhite(_ ic: Bool) {
        let dark = Theme.noir.ink(dark: true, increaseContrast: ic)
        let light = Theme.noir.ink(dark: false, increaseContrast: ic)
        #expect(Contrast.ratio(.init(dark.red), on: .init(0, 0, 0)) >= 4.5)
        #expect(Contrast.ratio(.init(light.red), on: .init(1, 1, 1)) >= 4.5)
        #expect(Contrast.ratio(.init(1, 1, 1), on: .init(dark.accent)) >= 4.5, "white words on the red fill")
        #expect(Contrast.ratio(.init(1, 1, 1), on: .init(light.accent)) >= 4.5)
        #expect(Contrast.ratio(.init(dark.accent), on: .init(0, 0, 0)) >= 3, "the red dot against black")
        #expect(Contrast.ratio(.init(light.accent), on: .init(1, 1, 1)) >= 3)
        // Increase Contrast makes the rules firmer.
        #expect(Contrast.RGBA(dark.rule).a > Contrast.RGBA(Theme.noir.ink(dark: true, increaseContrast: false).rule).a || ic == false)
    }

    @Test func invertedRowsAreChecked() {
        for dark in [false, true] {
            let ink = Theme.noir.ink(dark: dark, increaseContrast: false)
            let pairs = Contrast.pairs(ink).filter { $0.name.contains("inverted block") }
            #expect(pairs.count == 2)
            for pair in pairs { #expect(pair.ratio >= 4.5, "\(pair.name) \(pair.ratio)") }
        }
    }

    @Test(arguments: [false, true])
    func homeOnNoirsGroundKeepsItsWordsReadable(_ dark: Bool) {
        let ink = Theme.noir.ink(dark: dark, increaseContrast: false)
        let bare = HomeLook.make(ink: ink)
        #expect(bare.ground == Contrast.RGBA(ink.paper).over(.init(1, 1, 1)))
        #expect(bare.card.a == 0, "no card fills")
        // Over a picture, the lightest and the darkest it could be.
        let pictured = HomeLook.make(ink: ink, picture: (bright: .init(1, 1, 1), dark: .init(0, 0, 0)))
        for look in [bare, pictured] {
            for pair in HomeLook.pairs(ink: ink, look: look) where pair.name.contains("panel") {
                #expect(pair.ratio >= 4.5, "\(dark ? "dark" : "light"): \(pair.name) \(pair.ratio)")
            }
        }
    }

    @Test func risoPrintsItsFloodsOpenRowAndEventsInTwoInksAndTheyAllRead() {
        for dark in [false, true] {
            for ic in [false, true] {
                let ink = Theme.riso.ink(dark: dark, increaseContrast: ic)
                #expect(ink.style.flood != nil && ink.style.eventInks != nil && ink.style.blockSegments && ink.style.flatTools)
                #expect(ink.eventFill == 0, "events are printed, not tinted")
                let pairs = Contrast.pairs(ink)
                #expect(pairs.contains { $0.name.hasPrefix("flood: ") })
                #expect(pairs.contains { $0.name == "flood: words on the open block" })
                #expect(pairs.contains { $0.name.hasPrefix("event words on the") })
                for pair in pairs { #expect(pair.ratio >= pair.minimum, "\(dark ? "dark" : "light")\(ic ? " IC" : ""): \(pair.name) \(pair.ratio)") }
                // On the flood the words are knocked out to the paper and the open row is the second ink.
                let flooded = ink.onFlood
                #expect(Contrast.RGBA(flooded.primary) == Contrast.RGBA(.hex(0xFBF8F1)))
                #expect(flooded.style.openBlock?.colour == ink.accent)
                // A calendar's hue goes to one of the two inks.
                let events = ink.style.eventInks!
                #expect(ink.eventBlock(.hex(0x3478F6), share: 1) == events.first)
                #expect(ink.eventBlock(.hex(0x8E5BD9), share: 1) == events.second)
                #expect(ink.eventBlock(.hex(0x0F9D8F), share: 1) == events.firstScreen)
                #expect(ink.eventBlock(.hex(0x8E5BD9), share: 0.5) == events.secondScreen)
            }
        }
        // Every other theme keeps Classic's ground panes, rows and event tints.
        for theme in Theme.all where theme.id != Theme.riso.id {
            let ink = theme.ink(dark: false, increaseContrast: false)
            #expect(ink.style.flood == nil && ink.style.openBlock == nil && ink.style.eventInks == nil && !ink.style.flatTools)
            #expect(ink.onFlood == ink && ink.eventBlock(.hex(0x3478F6), share: 1) == nil)
            #expect(ink.calendarMark(.hex(0x3478F6)) == .hex(0x3478F6))
        }
    }

    @Test func aPickedAccentReplacesNoirsRed() {
        let pink = AccentColour.parse("#FF2D95")!
        let ink = Theme.noir.ink(dark: true, increaseContrast: false, accent: pink)
        #expect(ink.accent != Theme.noir.ink(dark: true, increaseContrast: false).accent)
        #expect(ink.red == Theme.noir.ink(dark: true, increaseContrast: false).red, "the fault red stays")
        for pair in Contrast.pairs(ink) { #expect(pair.ratio >= pair.minimum, "\(pair.name)") }
    }

    // MARK: - Editorial

    /// Broadsheet's Home lies on the page itself: its words read there, bare and over the lightest and darkest picture.
    @Test(arguments: [false, true])
    func homeOnBroadsheetsPageKeepsItsWordsReadable(_ dark: Bool) {
        for ic in [false, true] {
            let ink = Theme.editorial.ink(dark: dark, increaseContrast: ic)
            let bare = HomeLook.make(ink: ink)
            let pictured = HomeLook.make(ink: ink, picture: (bright: .init(1, 1, 1), dark: .init(0, 0, 0)))
            for look in [bare, pictured] {
                for pair in HomeLook.pairs(ink: ink, look: look) where pair.name.contains("panel") {
                    #expect(pair.ratio >= 4.5, "\(dark ? "dark" : "light")\(ic ? ", contrast" : ""): \(pair.name) \(pair.ratio)")
                }
            }
        }
    }

    /// Broadsheet's new hooks are its own: every other theme leaves them off.
    @Test func onlyBroadsheetPrintsItsMarksAndRulesItsColumns() {
        for theme in Theme.all {
            let style = theme.ink(dark: false, increaseContrast: false).style
            #expect(style.printedMarks == (theme.id == Theme.editorial.id), "\(theme.id)")
            #expect(style.columnRules == (theme.id == Theme.editorial.id), "\(theme.id)")
        }
    }
}

