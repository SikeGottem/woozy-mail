// Tests Settings' Look (appearance, font, text size, corners, contrast) in the one preference store: its defaults leave every theme as it is, it is kept and reset with the Appearance page, it is laid over a theme's ink, a theme that decides a part keeps it, and the window is asked for the right appearance.
import AppKit
import Foundation
import SwiftUI
import Testing
@testable import WoozyMail

@MainActor
@Suite struct LookTests {
    /// Defaults of their own, emptied first: never the app's.
    private func scratch() -> UserDefaults {
        let name = "look-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func theLookIsKeptReadBackAndResetWithAppearance() {
        let defaults = scratch()
        let prefs = Preferences(defaults: defaults)
        prefs.appearance = .dark
        prefs.font = .serif
        prefs.textSize = .larger
        prefs.corners = .square
        prefs.increaseContrast = true
        prefs.clock = .twentyFourHour
        let again = Preferences(defaults: defaults)
        #expect(again.look == LookChoices(appearance: .dark, font: .serif, textSize: .larger, corners: .square, increaseContrast: true))
        // Reset this tab on Appearance puts the Look back and touches nothing on another page.
        again.reset(.appearance)
        #expect(again.look == .standard)
        #expect(again.clock == .twentyFourHour)
        #expect(Preferences(defaults: defaults).look == .standard)
    }

    @Test func anUnknownKeptValueReadsAsTheDefault() {
        let defaults = scratch()
        defaults.set("enormous", forKey: Preferences.Key.textSize.rawValue)
        defaults.set("wobbly", forKey: Preferences.Key.corners.rawValue)
        let prefs = Preferences(defaults: defaults)
        #expect(prefs.textSize == .standard)
        #expect(prefs.corners == .theme)
    }

    @Test func theStandardLookLeavesEveryThemeAsItIs() {
        for theme in Theme.all {
            for dark in [false, true] {
                let ink = theme.ink(dark: dark, increaseContrast: false)
                let worn = ink.wearing(.standard)
                #expect(worn.face == ink.face, "\(theme.id)")
                #expect(worn.radius == ink.radius, "\(theme.id)")
                #expect(worn.style == ink.style, "\(theme.id)")
            }
        }
    }

    @Test func fontTextSizeAndCornersAreLaidOverTheTheme() {
        let ink = Theme.named("riso").ink(dark: false, increaseContrast: false)
        let worn = ink.wearing(LookChoices(font: .mono, textSize: .large, corners: .square))
        #expect(worn.face.family == nil)
        #expect(worn.face.design == .monospaced)
        #expect(worn.face.sizeScale == 1.08)
        #expect(worn.radius == RadiusScale(compact: 0, control: 0, card: 0, box: 0, sheet: 0, modal: 0))
        // Measured as it is drawn: the AppKit font grows by the same share, so measured layouts (the project tree) don't clip.
        let plain = TypeFace.system.nsFont(size: 16, weight: .regular).pointSize
        var bigger = TypeFace.system
        bigger.sizeScale = 1.15
        #expect(abs(bigger.nsFont(size: 16, weight: .regular).pointSize - plain * 1.15) < 0.01)
        // A picked face is every role's: Broadsheet's serif labels take it too.
        let broadsheet = Theme.named("editorial").ink(dark: false, increaseContrast: false).wearing(LookChoices(font: .mono))
        #expect(broadsheet.face(for: .label).design == .monospaced)
    }

    @Test func aThemeThatDecidesAPartKeepsIt() {
        // Square shapes: the corners picked are not worn, so the greyed row saying "the theme's own" is true.
        for id in ["terminal", "editorial", "neubrutal"] {
            let ink = Theme.named(id).ink(dark: false, increaseContrast: false)
            #expect(ink.fixes(.corners), "\(id)")
            #expect(ink.wearing(LookChoices(corners: .round)).radius == ink.radius, "\(id)")
        }
        let classic = Theme.classic.ink(dark: false, increaseContrast: false)
        #expect(!classic.fixes(.corners) && !classic.fixes(.appearance))
        #expect(classic.wearing(LookChoices(corners: .round)).radius == LookCorners.round.radius)
        // Always dark: Light kept from another theme still draws dark, and the window is asked for dark.
        let graphite = Theme.named("graphite")
        #expect(graphite.ink(dark: false, increaseContrast: false).fixes(.appearance))
        #expect(graphite.ink(dark: false, increaseContrast: false).isDark)
        #expect(ThemeWindowAppearance.asked(theme: graphite, look: LookChoices(appearance: .light)) == true)
    }

    @Test func theWindowIsAskedForTheChosenAppearance() {
        let classic = Theme.classic
        #expect(ThemeWindowAppearance.asked(theme: classic, look: .standard) == nil)
        #expect(ThemeWindowAppearance.asked(theme: classic, look: LookChoices(appearance: .light)) == false)
        #expect(ThemeWindowAppearance.asked(theme: classic, look: LookChoices(appearance: .dark)) == true)
        #expect(ThemeWindowAppearance.asked(theme: Theme.named("terminal"), look: LookChoices(appearance: .light)) == true)
    }

    @Test func picturesCanWearTheLookByItsKeptNames() {
        let prefs = Preferences()
        prefs.wearLook("serif, larger,square,dark,contrast,glass,bar,elevated,shown")
        #expect(prefs.look == LookChoices(
            appearance: .dark, font: .serif, textSize: .larger, corners: .square,
            surface: .glass, selection: .bar, depth: .elevated, dividers: .shown,
            increaseContrast: true
        ))
        let plain = Preferences()
        plain.wearLook(nil)
        #expect(plain.look == .standard)
    }

    @Test nonisolated func surfaceSelectionDepthAndDividersAreLaidOverThemes() {
        let classic = Theme.classic.ink(dark: false, increaseContrast: false)
        // Frosted glass adds glass and an ambient wash to a flat theme.
        let frosted = classic.wearing(LookChoices(surface: .glass, selection: .bar, depth: .elevated, dividers: .shown))
        #expect(frosted.sheet.glass != nil)
        if case .wash = frosted.ground { } else { Issue.record("Expected frosted glass to add a subtle wash") }
        #expect(frosted.style.selection == .bar)
        #expect(frosted.style.rowRules)
        #expect(!frosted.sheet.shadows.isEmpty && !frosted.objectShadows.isEmpty)

        // Solid flattens a glass theme and removes its wash.
        let matcha = Theme.named("matcha").ink(dark: false, increaseContrast: false)
        #expect(matcha.sheet.glass != nil)
        let solid = matcha.wearing(LookChoices(surface: .solid, depth: .flat, dividers: .hidden))
        #expect(solid.sheet.glass == nil)
        if case .flat = solid.ground { } else { Issue.record("Expected solid surface to flatten wash") }
        #expect(solid.sheet.shadows.isEmpty && solid.objectShadows.isEmpty)
        #expect(!solid.style.rowRules)

        // Ruled sets ruled cards and removes glass/shadows.
        let ruled = matcha.wearing(LookChoices(surface: .ruled, selection: .inverted))
        #expect(ruled.style.cards == .ruled)
        #expect(ruled.style.selection == .inverted && ruled.style.knockout)
        #expect(ruled.sheet.glass == nil)

        // Riso & Neubrutal fix their own surfaces and selections.
        for id in ["riso", "neubrutal"] {
            let ink = Theme.named(id).ink(dark: false, increaseContrast: false)
            #expect(ink.fixes(.surface) && ink.fixes(.selection), "\(id)")
            let worn = ink.wearing(LookChoices(surface: .glass, selection: .bar))
            #expect(worn.style.selection == ink.style.selection, "\(id)")
            #expect(worn.sheet.glass == ink.sheet.glass, "\(id)")
        }
    }

    @Test(arguments: Theme.all.map(\.id))
    nonisolated func lookSurfaceAndSelectionHoldContrast(_ id: String) {
        let theme = Theme.named(id)
        let combos: [LookChoices] = [
            LookChoices(surface: .solid),
            LookChoices(surface: .glass),
            LookChoices(surface: .ruled),
            LookChoices(selection: .bar),
            LookChoices(selection: .inverted),
        ]
        for dark in [false, true] {
            let base = theme.ink(dark: dark, increaseContrast: false)
            for combo in combos {
                let worn = base.wearing(combo)
                for pair in Contrast.pairs(worn) {
                    #expect(pair.ratio >= pair.minimum, "\(theme.name) \(dark ? "dark" : "light") \(combo): \(pair.name) is \(String(format: "%.2f", pair.ratio)):1")
                }
            }
        }
    }

    @Test func moodPresetsApplyCleanlyAndMatch() {
        let model = AppModel(service: SampleMailService(now: snapshotNow, draftDelay: .zero), clock: { snapshotNow })
        #expect(Theme.all.count == 20)
        for category in ThemeCategory.allCases {
            #expect(Theme.all.contains { $0.category == category }, "Each category has themes: \(category)")
        }
        for mood in AppearanceMood.all {
            mood.apply(to: model)
            #expect(mood.matches(model), "\(mood.name) should match immediately after applying")
            #expect(model.themeID == mood.themeID)
        }
    }

}
