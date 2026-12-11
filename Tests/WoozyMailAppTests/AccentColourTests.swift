// Tests the picked accent colour: hex keeping, the derivation's contrast floors for awkward colours on every theme, appearance and Increase Contrast, that only lightness moves, that status colours stay, persistence and reset, and the command bar's way to it.
import Foundation
import SwiftUI
import Testing
@testable import WoozyMail
import WoozyMailCore

@MainActor
@Suite struct AccentColourTests {
    /// Pure yellow, near-white, near-black, mid grey, saturated red, hot pink, lime and deep purple.
    nonisolated static let spread = ["#FFFF00", "#FAFAFA", "#0A0A0A", "#808080", "#FF0000", "#FF2D95", "#C6F21B", "#4B1C8C"]

    private func model(defaults: UserDefaults? = nil) -> AppModel {
        AppModel(service: SampleMailService(now: snapshotNow, draftDelay: .zero), clock: { snapshotNow }, defaults: defaults)
    }

    private func freshDefaults() -> UserDefaults {
        let name = "accent-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func hexReadsAndWritesSixDigitColoursOnly() {
        #expect(AccentColour.parse("#FF2D95").map(AccentColour.hex) == "#FF2D95")
        #expect(AccentColour.parse("ff2d95").map(AccentColour.hex) == "#FF2D95")
        #expect(AccentColour.parse(nil) == nil)
        #expect(AccentColour.parse("#FFF") == nil)
        #expect(AccentColour.parse("pink") == nil)
        #expect(AccentColour.hex(.init(1, 0.5, 0)) == "#FF8000")
    }

    @Test func lightnessRoundTripsThroughHSL() {
        for hex in Self.spread {
            let c = AccentColour.parse(hex)!
            let (h, s, l) = AccentColour.hsl(c)
            let back = AccentColour.rgb(h, s, l)
            #expect(abs(back.r - c.r) < 0.002 && abs(back.g - c.g) < 0.002 && abs(back.b - c.b) < 0.002, "\(hex)")
        }
    }

    /// Every colour in the spread, plus each theme's own accent, on every theme in light, dark and both with Increase
    /// Contrast: the fill, the ink on it, the words and the toast's doing-word all meet their floors on every surface.
    @Test(arguments: Theme.all.map(\.id))
    nonisolated func everyPickedColourStaysReadable(_ id: String) {
        let theme = Theme.named(id)
        for dark in [false, true] {
            for ic in [false, true] {
                let own = Contrast.RGBA(theme.ink(dark: dark, increaseContrast: ic, installed: { _ in false }).accent)
                for picked in Self.spread.compactMap(AccentColour.parse) + [own] {
                    let ink = theme.ink(dark: dark, increaseContrast: ic, accent: picked, installed: { _ in false })
                    let floors = AccentColour.floors(increaseContrast: ic)
                    let mode = "\(theme.name) \(dark ? "dark" : "light")\(ic ? " + IC" : "") with \(AccentColour.hex(picked))"
                    let fill = Contrast.RGBA(ink.accent)
                    for surface in AccentColour.surfaces(ink) {
                        #expect(Contrast.ratio(fill, on: surface) >= floors.fill - 0.001, "\(mode): fill on a surface")
                        #expect(Contrast.ratio(.init(ink.accentText), on: surface) >= floors.text - 0.001, "\(mode): words on a surface")
                    }
                    #expect(Contrast.ratio(.init(ink.onAccent), on: fill) >= 4.5, "\(mode): ink on the fill")
                    if let toast = ink.toast {
                        #expect(Contrast.ratio(.init(toast.action), on: .init(toast.fill)) >= floors.text - 0.001, "\(mode): toast word")
                    }
                    // The whole theme still passes its own contrast suite with the picked colour on.
                    for pair in Contrast.pairs(ink) where pair.ratio < pair.minimum {
                        Issue.record("\(mode): \(pair.name) is \(String(format: "%.2f", pair.ratio)):1")
                    }
                }
            }
        }
    }

    @Test func onlyLightnessMovesAndOnlyAsFarAsNeeded() {
        let classic = Theme.classic.ink(dark: false, increaseContrast: false)
        let surfaces = AccentColour.surfaces(classic)
        // A colour that already reads is left exactly as picked.
        let deep = AccentColour.parse("#4B1C8C")!
        let kept = AccentColour.derive(deep, surfaces: surfaces, dark: false, increaseContrast: false)
        #expect(kept.fill == deep && kept.text == deep)
        #expect(kept.onFill == .init(1, 1, 1))
        // Yellow on white is darkened, keeps its hue, and takes black words: the black-ink path.
        let yellow = AccentColour.parse("#FFFF00")!
        let moved = AccentColour.derive(yellow, surfaces: surfaces, dark: false, increaseContrast: false)
        #expect(abs(AccentColour.hsl(moved.fill).h - AccentColour.hsl(yellow).h) < 0.01)
        #expect(AccentColour.hsl(moved.fill).l < AccentColour.hsl(yellow).l)
        #expect(moved.onFill == .init(0, 0, 0))
        // Words are darker than the fill: they need 4.5:1 where the fill needs 3:1.
        #expect(AccentColour.hsl(moved.text).l < AccentColour.hsl(moved.fill).l)
        // In dark mode a dark pick is lightened instead.
        let darkInk = Theme.classic.ink(dark: true, increaseContrast: false)
        let lifted = AccentColour.derive(deep, surfaces: AccentColour.surfaces(darkInk), dark: true, increaseContrast: false)
        #expect(AccentColour.hsl(lifted.text).l > AccentColour.hsl(deep).l)
    }

    @Test func increaseContrastFirmsTheDerivedColours() {
        let pink = AccentColour.parse("#FF2D95")!
        let plain = Theme.classic.ink(dark: false, increaseContrast: false, accent: pink)
        let firm = Theme.classic.ink(dark: false, increaseContrast: true, accent: pink)
        let white = Contrast.RGBA(1, 1, 1)
        #expect(Contrast.ratio(.init(firm.accentText), on: white) >= 7)
        #expect(Contrast.ratio(.init(firm.accent), on: white) > Contrast.ratio(.init(plain.accent), on: white))
    }

    @Test(arguments: Theme.all.map(\.id))
    nonisolated func statusColoursNeverChange(_ id: String) {
        let theme = Theme.named(id)
        for dark in [false, true] {
            let own = theme.ink(dark: dark, increaseContrast: false)
            let red = theme.ink(dark: dark, increaseContrast: false, accent: AccentColour.parse("#FF0000"))
            #expect(red.red == own.red && red.amber == own.amber && red.green == own.green)
            #expect(red.primary == own.primary && red.paper == own.paper && red.ground == own.ground)
        }
    }

    @Test func noPickLeavesTheThemeExactlyAsItIs() {
        for theme in Theme.all {
            let own = theme.ink(dark: false, increaseContrast: false)
            let none = theme.ink(dark: false, increaseContrast: false, accent: nil)
            #expect(own == none)
        }
    }

    // MARK: Keeping it

    @Test func thePickIsKeptAsHexAndResetForgetsIt() {
        let defaults = freshDefaults()
        let first = model(defaults: defaults)
        #expect(first.accentHex == nil)
        first.setAccent("#ff2d95")
        #expect(first.accentHex == "#FF2D95")
        #expect(defaults.string(forKey: AppModel.accentKey) == "#FF2D95")
        #expect(model(defaults: defaults).accentHex == "#FF2D95", "read at launch")
        first.setAccent(nil)
        #expect(first.accentHex == nil)
        #expect(defaults.string(forKey: AppModel.accentKey) == nil)
        #expect(model(defaults: defaults).accentHex == nil)
        defaults.set("not a colour", forKey: AppModel.accentKey)
        #expect(model(defaults: defaults).accentHex == nil)
    }

    @Test func picturesAndTheDemoKeepNothing() {
        let model = model()
        #expect(model.accentHex == nil)
        model.setAccent("#C6F21B")
        #expect(model.accentHex == "#C6F21B")
        model.setAccent("nonsense")
        #expect(model.accentHex == nil)
    }

    @Test func theAccentIsOneForEveryTheme() {
        let model = model()
        model.setAccent("#4B1C8C")
        model.setTheme("graphite")
        #expect(model.accentHex == "#4B1C8C")
        model.setTheme("bento")
        #expect(model.accentHex == "#4B1C8C")
    }

    @Test func theCommandBarOpensSettingsAtTheRow() async {
        let model = model()
        model.openCommandBar()
        #expect(!model.commandItems.contains { $0.id == "accent-colour" })
        model.commandQuery = "nadia"
        #expect(!model.commandItems.contains { $0.id.hasPrefix("theme-") || $0.id == "accent-colour" }, "no theme words in a search")
        model.commandQuery = "accent"
        let item = model.commandItems.first { $0.id == "accent-colour" }
        #expect(item != nil)
        if let item { await model.run(item) }
        #expect(model.setup?.showsThemes == true)
        #expect(model.setup?.atAccent == true)
    }
}
