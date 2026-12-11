// Tests the themes: the registry, the chosen theme kept in defaults, Classic's colours unchanged value for value, every theme's words clearing 4.5:1 on every ground, the font fallback, and the command bar's theme entries.
import AppKit
import Foundation
import SwiftUI
import Testing
@testable import WoozyMail
import WoozyMailCore

@MainActor
@Suite struct ThemeTests {
    private func model(defaults: UserDefaults? = nil) -> AppModel {
        AppModel(service: SampleMailService(now: snapshotNow, draftDelay: .zero), clock: { snapshotNow }, defaults: defaults)
    }

    private func freshDefaults() -> UserDefaults {
        let name = "theme-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    // MARK: Registry

    @Test func classicComesFirstAndIdsAreUnique() {
        #expect(Theme.all.first?.id == "classic")
        #expect(Set(Theme.all.map(\.id)).count == Theme.all.count)
        #expect(Set(Theme.all.map(\.name)).count == Theme.all.count)
        #expect(Theme.all.contains { $0.id == "bento" && $0.name == "Bento" })
        for theme in Theme.all {
            #expect(!theme.summary.isEmpty)
            #expect(Theme.named(theme.id).id == theme.id)
        }
    }

    @Test func anUnknownOrMissingIdIsClassic() {
        #expect(Theme.named(nil).id == "classic")
        #expect(Theme.named("no-such-theme").id == "classic")
    }

    @Test func everyThemeKeepsEightDotsInClassicsSlots() {
        for theme in Theme.all {
            for dark in [false, true] {
                for ic in [false, true] {
                    let ink = theme.ink(dark: dark, increaseContrast: ic, installed: { _ in false })
                    #expect(ink.dots.count == 8, "\(theme.id): a project's dot is FNV-1a modulo 8")
                    #expect(ink.themeID == theme.id)
                }
            }
        }
    }

    // MARK: Choosing and keeping

    @Test func picturesTestsAndTheDemoWearClassicAndKeepNothing() {
        let model = model()
        #expect(model.themeID == "classic")
        model.setTheme("bento")
        #expect(model.themeID == "bento")
        #expect(model.theme.name == "Bento")
    }

    @Test func theChosenThemeIsKeptAndReadBackAtLaunch() {
        let defaults = freshDefaults()
        let first = model(defaults: defaults)
        #expect(first.themeID == "classic")
        first.setTheme("bento")
        #expect(defaults.string(forKey: AppModel.themeKey) == "bento")
        // Read in init, before the window draws, so a launch never shows Classic first.
        #expect(model(defaults: defaults).themeID == "bento")
        defaults.set("gone-theme", forKey: AppModel.themeKey)
        #expect(model(defaults: defaults).themeID == "classic")
    }

    @Test func anUnknownIdIsNotWorn() {
        let model = model()
        model.setTheme("no-such-theme")
        #expect(model.themeID == "classic")
    }

    @Test func settingsShowsTheThemesButTheFirstLaunchDoesNot() {
        let model = model()
        model.openSetup()
        #expect(model.setup?.showsThemes == true)
        #expect(SetupState(.sample, canCancel: false).showsThemes == false)
        #expect(SetupState(.sample, canCancel: true).showsThemes == false)
    }

    @Test func theCommandBarOffersThemesOnlyOnceSomethingIsTyped() async {
        let model = model()
        model.openCommandBar()
        #expect(!model.commandItems.contains { $0.id.hasPrefix("theme-") }, "the bar's first list stays as it was")
        model.commandQuery = "theme"
        let items = model.commandItems
        #expect(items.filter { $0.id.hasPrefix("theme-") }.count == Theme.all.count)
        #expect(items.first { $0.id == "theme-classic" }?.hint == "In use")
        #expect(items.last.map { if case .searchAll = $0.action { true } else { false } } == true, "Search all mail stays last")
        model.commandQuery = "bento"
        let bento = try? #require(model.commandItems.first { $0.id == "theme-bento" })
        if let bento { await model.run(bento) }
        #expect(model.themeID == "bento")
        #expect(!model.commandOpen)
    }

    // MARK: Classic unchanged

    /// Today's Ink.swift values, written out by hand: a change to Classic's colours fails here.
    @Test func classicsColoursAreTheSameValuesAsBefore() {
        func rgba(_ color: Color) -> [Int] {
            let c = Contrast.RGBA(color)
            return [c.r, c.g, c.b, c.a].map { Int(($0 * 1000).rounded()) }
        }
        func value(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> [Int] {
            [r / 255, g / 255, b / 255, a].map { Int(($0 * 1000).rounded()) }
        }
        let light = Theme.classic.ink(dark: false, increaseContrast: false)
        #expect(rgba(light.primary) == value(0, 0, 0, 0.92))
        #expect(rgba(light.secondary) == value(0, 0, 0, 0.72))
        #expect(rgba(light.accent) == value(0, 88, 208))
        #expect(rgba(light.accentText) == value(0, 88, 208))
        #expect(rgba(light.amber) == value(156, 84, 0))
        #expect(rgba(light.red) == value(190, 30, 30))
        #expect(rgba(light.green) == value(20, 140, 70))
        #expect(rgba(light.surface) == value(250, 250, 252))
        #expect(rgba(light.sidebar) == value(240, 240, 244))
        #expect(rgba(light.paper) == value(255, 255, 255))
        #expect(rgba(light.raised) == value(255, 255, 255))
        #expect(rgba(light.rim) == value(0, 0, 0, 0.10))
        #expect(rgba(light.wash) == value(0, 0, 0, 0.05))
        #expect(rgba(light.card) == value(0, 0, 0, 0.05))
        #expect(rgba(light.rule) == value(0, 0, 0, 0.12))
        #expect(rgba(light.selection) == value(0, 0, 0, 0.085))
        #expect(rgba(light.hover) == value(0, 0, 0, 0.03))
        #expect(rgba(light.veil) == value(0, 0, 0, 0.06))
        #expect(rgba(light.dots[0]) == value(0, 112, 224))
        #expect(rgba(light.dots[7]) == value(0, 130, 190))
        #expect(light.ground == .flat(light.sidebar))
        #expect(light.radius == RadiusScale(compact: 7, control: 10, card: 12, box: 14, sheet: 16, modal: 24))
        #expect(light.hairline == 0.5)
        #expect(light.toast == nil)
        #expect(light.face == .system)
        #expect(light.sheet.edgeWidth == 0.5 && light.sheet.shadows.count == 1)
        #expect(light.sheet.shadows[0].radius == 5 && light.sheet.shadows[0].y == 1)
        #expect(light.floatingShadows.map(\.radius) == [18, 2] && light.floatingShadows.map(\.y) == [6, 1])
        #expect(light.modalShadows.map(\.radius) == [32, 3] && light.modalShadows.map(\.y) == [16, 2])
        #expect(light.objectShadows.isEmpty)

        let dark = Theme.classic.ink(dark: true, increaseContrast: false)
        #expect(rgba(dark.primary) == value(255, 255, 255, 0.95))
        #expect(rgba(dark.secondary) == value(255, 255, 255, 0.72))
        #expect(rgba(dark.accent) == value(120, 180, 255))
        #expect(rgba(dark.sidebar) == value(21, 21, 23))
        #expect(rgba(dark.paper) == value(34, 34, 37))
        #expect(rgba(dark.raised) == value(40, 40, 43))
        #expect(rgba(dark.selection) == value(255, 255, 255, 0.13))
        #expect(rgba(dark.dots[0]) == value(100, 170, 255))

        let contrast = Theme.classic.ink(dark: false, increaseContrast: true)
        #expect(rgba(contrast.primary) == value(0, 0, 0, 1))
        #expect(rgba(contrast.rule) == value(0, 0, 0, 0.45))
        #expect(rgba(contrast.selection) == value(0, 0, 0, 0.16))
        #expect(contrast.hairline == 1)
        let darkContrast = Theme.classic.ink(dark: true, increaseContrast: true)
        #expect(rgba(darkContrast.selection) == value(255, 255, 255, 0.22))
        #expect(rgba(darkContrast.rim) == value(255, 255, 255, 0.3))
    }

    @Test func classicDrawsTheSystemFont() {
        #expect(Theme.classic.ink(dark: false, increaseContrast: false).font(.body, .semibold) == .system(size: 16, weight: .semibold))
        #expect(Theme.classic.ink(dark: false, increaseContrast: false).tracking(.title) == -0.2)
        #expect(Theme.classic.ink(dark: false, increaseContrast: false).tracking(.body) == 0)
    }

    // MARK: Contrast

    @Test func theContrastMathsMatchesWCAG() {
        #expect(abs(Contrast.ratio(.init(0, 0, 0), on: .init(1, 1, 1)) - 21) < 0.01)
        #expect(abs(Contrast.ratio(.init(1, 1, 1), on: .init(1, 1, 1)) - 1) < 0.001)
        // #767676 is the classic 4.54:1 grey on white.
        let grey = 0x76 / 255.0
        #expect(abs(Contrast.ratio(.init(grey, grey, grey), on: .init(1, 1, 1)) - 4.54) < 0.01)
        // See-through words are laid over the ground first.
        #expect(Contrast.ratio(.init(0, 0, 0, 0.5), on: .init(1, 1, 1)) < 4)
    }

    @Test(arguments: Theme.all.map(\.id))
    nonisolated func everyThemesWordsClearFourAndAHalfToOneOnEveryGround(_ id: String) {
        let theme = Theme.named(id)
        for dark in [false, true] {
            for ic in [false, true] {
                let ink = theme.ink(dark: dark, increaseContrast: ic, installed: { _ in false })
                for pair in Contrast.pairs(ink) {
                    let mode = "\(dark ? "dark" : "light")\(ic ? " + Increase Contrast" : "")"
                    #expect(pair.ratio >= pair.minimum, "\(theme.name) \(mode): \(pair.name) is \(String(format: "%.2f", pair.ratio)):1")
                }
            }
        }
    }

    @Test(arguments: Theme.all.map(\.id))
    nonisolated func increaseContrastNeverWeakensAnEdge(_ id: String) {
        let theme = Theme.named(id)
        for dark in [false, true] {
            let plain = theme.ink(dark: dark, increaseContrast: false, installed: { _ in false })
            let firm = theme.ink(dark: dark, increaseContrast: true, installed: { _ in false })
            #expect(firm.hairline >= plain.hairline)
            let ground = Contrast.RGBA(plain.paper)
            #expect(Contrast.ratio(.init(firm.rule), on: ground) >= Contrast.ratio(.init(plain.rule), on: ground), "\(theme.name): the rule")
            #expect(Contrast.ratio(.init(firm.secondary), on: ground) >= Contrast.ratio(.init(plain.secondary), on: ground) - 0.01,
                    "\(theme.name): secondary words")
            if case .wash = firm.ground { Issue.record("\(theme.name): Increase Contrast lays a flat ground, not a wash") }
        }
    }

    // MARK: Font

    @Test func bentoUsesSatoshiWhenInstalledAndTheSystemFontWhenNot() {
        let missing = Theme.bento.face(installed: { _ in false })
        #expect(missing.family == nil)
        #expect(missing.design == .default)
        #expect(!Theme.bento.hasItsFont(installed: { _ in false }))
        #expect(Theme.bento.font?.howToGet.contains("fontshare.com") == true)

        let variable = Theme.bento.face(installed: { $0 == "Satoshi Variable" })
        #expect(variable.family == "Satoshi Variable")
        let both = Theme.bento.face(installed: { _ in true })
        #expect(both.family == "Satoshi", "the static family is preferred when both are installed")
        #expect(Theme.bento.hasItsFont(installed: { $0 == "Satoshi" }))
        #expect(Theme.classic.hasItsFont(installed: { _ in false }), "Classic names no font of its own")

        // Bold headings are semibold in Bento whatever the face, and its titles track tighter.
        #expect(missing.weight(.bold) == .semibold)
        #expect(missing.weight(.medium) == .medium)
        #expect(Theme.bento.ink(dark: false, increaseContrast: false, installed: { _ in false }).tracking(.title) < -0.2)
    }

    @Test func textIsMeasuredInTheFaceItIsDrawnIn() {
        // The flow counts lines with the theme's face, so a face of another width can't mis-wrap a step.
        let system = TypeFace.system.nsFont(size: 16, weight: .regular)
        #expect(system == NSFont.systemFont(ofSize: 16, weight: .regular))
        let installed = NSFontManager.shared.availableFontFamilies.first { $0 == "Helvetica" || $0 == "Times" }
        guard let installed else { return }
        var face = TypeFace.system
        face.family = installed
        #expect(face.nsFont(size: 16, weight: .regular).familyName == installed)
        let long = String(repeating: "wide words that wrap ", count: 6)
        let a = FlowMeasure.lines(long, style: .body, width: 200, limit: 9, face: .system)
        let b = FlowMeasure.lines(long, style: .body, width: 200, limit: 9, face: face)
        #expect(a > 1 && b > 1)
    }
}
