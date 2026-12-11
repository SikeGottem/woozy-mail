// Tests colours of one's own on a theme: that nothing picked leaves every theme as it is, that picked panels, background and text are worn, that words stay readable whatever is picked, that a flood takes the background, and that the picks are kept per theme and appearance.
import AppKit
import Foundation
import SwiftUI
import Testing
@testable import WoozyMail

@MainActor
@Suite struct ThemeColoursTests {
    private typealias RGBA = Contrast.RGBA
    private let white = Contrast.RGBA(1, 1, 1)

    private nonisolated func ratio(_ text: Color, on ground: Color) -> Double {
        Contrast.ratio(RGBA(text), on: RGBA(ground).over(Contrast.RGBA(1, 1, 1)))
    }

    @Test func nothingPickedLeavesEveryThemeAsItIs() {
        for theme in Theme.all {
            for dark in [false, true] {
                let plain = theme.ink(dark: dark, increaseContrast: false)
                #expect(theme.ink(dark: dark, increaseContrast: false, colours: ThemeColours()) == plain, "\(theme.name)")
                #expect(theme.ink(dark: dark, increaseContrast: false, colours: nil) == plain, "\(theme.name)")
            }
        }
    }

    @Test func pickedPanelsBackgroundAndTextAreWorn() {
        let colours = ThemeColours(background: "#102030", panels: "#0A0F14", text: "#E8F0FF")
        let ink = Theme.classic.ink(dark: false, increaseContrast: false, colours: colours)
        #expect(AccentColour.hex(RGBA(ink.paper)) == "#0A0F14")
        #expect(AccentColour.hex(RGBA(ink.ground.base)) == "#102030")
        #expect(AccentColour.hex(RGBA(ink.primary)) == "#E8F0FF")
        #expect(ink.isDark, "dark panels make the ink dark, so the Mac's own controls match")
        #expect(!ink.askedDark, "the picks are still kept under light")
    }

    @Test nonisolated func wordsStayReadableWhateverIsPicked() {
        let white = Contrast.RGBA(1, 1, 1)
        // Every theme, both appearances, against awkward picks: text the same as the panels, a mid grey, clashing surfaces.
        let picks = [
            ThemeColours(panels: "#000000", text: "#000000"),
            ThemeColours(panels: "#FFFFFF", text: "#FFFFFF"),
            ThemeColours(background: "#777777", panels: "#808080", text: "#888888"),
            ThemeColours(background: "#FF00AA", panels: "#FFF000"),
            ThemeColours(panels: "#1B2A3C"),
            ThemeColours(text: "#FF4400"),
        ]
        for theme in Theme.all {
            for dark in [false, true] {
                for colours in picks {
                    let ink = theme.ink(dark: dark, increaseContrast: false, colours: colours)
                    let label = "\(theme.name) \(dark ? "dark" : "light") \(colours)"
                    #expect(ratio(ink.primary, on: ink.paper) >= 4.5, "words on panels: \(label)")
                    #expect(Contrast.ratio(RGBA(ink.secondary), on: RGBA(ink.paper).over(white)) >= 4.5, "notes on panels: \(label)")
                    #expect(ratio(ink.accentText, on: ink.paper) >= 4.5, "accent words on panels: \(label)")
                    #expect(ratio(ink.red, on: ink.paper) >= 4.5, "red on panels: \(label)")
                    if ink.style.flood == nil {
                        #expect(ratio(ink.primary, on: ink.ground.base) >= 4.5, "words on the background: \(label)")
                    }
                    if colours.panels != nil {
                        #expect(ink.sheet.glass == nil, "custom panels replace translucent glass: \(label)")
                    }
                }
            }
        }
    }

    @Test func aFloodTakesThePickedBackgroundAndKeepsItsWordsReadable() {
        for hex in ["#0B6B3A", "#F4E04D", "#7A1FA2", "#FFFFFF", "#000000"] {
            let ink = Theme.named("riso").ink(dark: false, increaseContrast: false, colours: ThemeColours(background: hex))
            let flood = try! #require(ink.style.flood)
            #expect(AccentColour.hex(RGBA(flood.block)) == hex)
            #expect(ratio(flood.words, on: flood.block) >= 4.5, "flood words on \(hex)")
            #expect(ratio(flood.accentWords, on: flood.block) >= 4.5, "flood accent words on \(hex)")
            #expect(ratio(flood.mark, on: flood.block) >= 3, "flood marks on \(hex)")
        }
    }

    @Test func aThemesOwnAccentBeatsTheOneForEveryTheme() {
        let everywhere = AccentColour.parse("#00AA00")
        let own = Theme.classic.ink(dark: false, increaseContrast: false, accent: everywhere, colours: ThemeColours(accent: "#AA0000"))
        let shared = Theme.classic.ink(dark: false, increaseContrast: false, accent: everywhere)
        #expect(own.accent != shared.accent)
        #expect(own.paper == shared.paper, "an accent alone recolours nothing else")
    }

    @Test func picksAreKeptPerThemeAndAppearance() {
        let name = "theme-colours-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }
        let model = AppModel(service: SampleMailService(now: snapshotNow, draftDelay: .zero), clock: { snapshotNow }, defaults: defaults)
        model.setTheme("riso")
        model.setThemeColour(.background, "#0b6b3a", dark: false)
        model.setThemeColour(.panels, "not a colour", dark: false)
        #expect(model.colours(dark: false) == ThemeColours(background: "#0B6B3A"))
        #expect(model.colours(dark: true).isEmpty, "dark keeps its own")
        model.setTheme("noir")
        #expect(model.colours(dark: false).isEmpty, "another theme keeps its own")
        #expect(AppModel.savedThemeColours(defaults) == ["riso": ThemeColours(background: "#0B6B3A")])
        model.setTheme("riso")
        model.resetThemeColours(dark: false)
        #expect(AppModel.savedThemeColours(defaults).isEmpty)
    }
}
