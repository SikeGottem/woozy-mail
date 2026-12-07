// Tests the theme plumbing: the registry's order and fallback, ThemeStore's stored id, live change and outside writes, and that measuring and motion follow the current theme.
import AppKit
import Observation
import SwiftUI
import XCTest
@testable import WoozyTodo
@testable import WoozyTodoCore

/// Set from observation's change handler, which isn't main-actor isolated.
private final class Flag: @unchecked Sendable {
    var value = false
}

@MainActor
final class ThemeStoreTests: XCTestCase {
    private var suites: [String] = []

    /// Classic in every way but its id, its type a size up, and a bouncy spring: enough to see measuring and motion follow it.
    private static let alt = Theme(id: "test-alt", name: "Test alt", appearance: .matchSystem, palette: Theme.classic.palette,
                                   type: {
                                       var type = Theme.classic.type
                                       type.sizes = .init(title: 24, body: 20, note: 16)
                                       return type
                                   }(),
                                   shape: Theme.classic.shape, surface: Theme.classic.surface, dress: Theme.classic.dress, motion: .bouncy)

    private let registry = ThemeRegistry(themes: [.classic, ThemeStoreTests.alt], defaultID: Theme.classic.id)

    private func freshDefaults() -> UserDefaults {
        let name = "woozy-todo.theme-tests.\(UUID().uuidString)"
        suites.append(name)
        return UserDefaults(suiteName: name)!
    }

    override func tearDown() {
        for name in suites { UserDefaults().removePersistentDomain(forName: name) }
        suites = []
        // Everything else in the suite measures in Classic.
        Theme.active = .classic
        super.tearDown()
    }

    // MARK: Registry

    /// Glass leads the list and is the default; Classic, today's look, still ships right after it.
    func testTheShippedRegistryDefaultsToGlassAndKeepsClassic() {
        let standard = ThemeRegistry.standard
        XCTAssertEqual(Array(standard.ids.prefix(2)), ["glass", "classic"])
        XCTAssertEqual(standard.defaultID, "glass")
        XCTAssertEqual(standard.defaultTheme, .glass)
        XCTAssertEqual(standard.theme(id: "classic"), .classic)
        XCTAssertEqual(Set(standard.ids).count, standard.ids.count, "ids are unique")
        for theme in standard.themes { XCTAssertEqual(standard.theme(id: theme.id), theme, "every theme is found by its id") }
    }

    func testTheRegistryLooksUpByIdInOrderAndFallsBackToTheDefault() {
        XCTAssertEqual(registry.ids, ["classic", "test-alt"], "display order is the order given")
        XCTAssertEqual(registry.theme(id: "test-alt"), Self.alt)
        XCTAssertEqual(registry.theme(id: "gone"), .classic, "a theme no longer shipped falls back")
        XCTAssertEqual(registry.theme(id: nil), .classic, "nothing stored falls back")
        XCTAssertTrue(registry.contains("test-alt"))
        XCTAssertFalse(registry.contains("gone"))
        XCTAssertFalse(registry.contains(nil))
    }

    // MARK: Store

    func testTheStoredIdRoundTrips() {
        let defaults = freshDefaults()
        let store = ThemeStore(defaults: defaults, registry: registry)
        XCTAssertEqual(store.themeID, "classic", "nothing stored is the default")
        store.themeID = "test-alt"
        XCTAssertEqual(defaults.string(forKey: ThemeStore.key), "test-alt", "kept under \"theme\" in the app's own preferences")
        XCTAssertEqual(store.theme, Self.alt)
        let again = ThemeStore(defaults: defaults, registry: registry)
        XCTAssertEqual(again.themeID, "test-alt", "a relaunch reads the same choice")
    }

    func testAnUnknownIdFallsBackToTheDefault() {
        let defaults = freshDefaults()
        defaults.set("a-theme-that-was-removed", forKey: ThemeStore.key)
        let store = ThemeStore(defaults: defaults, registry: registry)
        XCTAssertEqual(store.theme, .classic)
        store.themeID = "test-alt"
        store.themeID = "nonsense"
        XCTAssertEqual(store.theme, .classic, "choosing an id that isn't shipped chooses the default")
        XCTAssertEqual(defaults.string(forKey: ThemeStore.key), "classic", "and stores the default, never the unknown id")
    }

    func testAChangeNotifiesTheViewsAndTheMeasuring() {
        let defaults = freshDefaults()
        let store = ThemeStore(defaults: defaults, registry: registry)
        let observed = Flag()
        withObservationTracking { _ = store.theme } onChange: { observed.value = true }
        var told: [String] = []
        store.onChange = { told.append($0.id) }

        store.themeID = "test-alt"
        XCTAssertTrue(observed.value, "anything reading the theme redraws")
        XCTAssertEqual(told, ["test-alt"], "the controller hears it, to re-measure")
        XCTAssertEqual(Theme.active, Self.alt, "measuring reads the new theme")
        XCTAssertEqual(Motion.personality, .bouncy, "motion reads the new theme's personality")

        store.themeID = "test-alt"
        XCTAssertEqual(told, ["test-alt"], "choosing the same theme again changes nothing")
    }

    func testAWriteFromElsewhereRestylesWithoutARestart() {
        let defaults = freshDefaults()
        let store = ThemeStore(defaults: defaults, registry: registry)
        var told: [String] = []
        store.onChange = { told.append($0.id) }
        // The settings window, or `defaults write`, writes the preference directly.
        defaults.set("test-alt", forKey: ThemeStore.key)
        let arrived = expectation(description: "the store follows the stored value")
        Task { @MainActor in
            if store.theme == Self.alt { arrived.fulfill() }
        }
        wait(for: [arrived], timeout: 1)
        XCTAssertEqual(told, ["test-alt"])
        defaults.removeObject(forKey: ThemeStore.key)
        XCTAssertEqual(store.theme, .classic, "clearing it goes back to the default")
    }

    // MARK: Measuring and motion follow the theme

    func testMeasuringUsesTheCurrentThemesType() {
        let title = "Book the venue for the launch"
        let classic = TextMeasure.body(title, weight: .regular)
        XCTAssertEqual(classic, ceil(NSAttributedString(string: title, attributes: [.font: NSFont.systemFont(ofSize: 16)]).size().width),
                       "Classic measures exactly as the panel always has")
        Theme.active = Self.alt
        XCTAssertGreaterThan(TextMeasure.body(title, weight: .regular), classic, "a bigger body type measures wider, so titles cut to fit it")
        XCTAssertGreaterThan(TextMeasure.note("Coming up"), ceil(NSAttributedString(string: "Coming up", attributes: [.font: NSFont.systemFont(ofSize: 14)]).size().width))
    }

    func testThePillReMeasuresWhenTheThemeChanges() {
        let task = TodoTask(id: 1, title: "Book the venue", section: "today", status: "todo")
        let model = PanelModel(snapshot: PanelSnapshot(today: [task]), readout: .absent(.noFile), now: Date(), form: .pill, isKey: false, isSample: false)
        model.syncPill()
        let before = model.pillWidth
        XCTAssertEqual(model.displayedPillTitle, "Book the venue")
        Theme.active = Self.alt
        model.themeChanged()
        XCTAssertGreaterThan(model.pillWidth, before, "the pill's width is worked out again in the new type")
    }

    func testReduceMotionStillWinsOverAThemesSprings() {
        let saved = Motion.reduce
        defer { Motion.reduce = saved }
        Theme.active = Self.alt
        Motion.reduce = true
        XCTAssertNil(Motion.openH, "layout jumps under Reduce Motion, whatever the theme")
        XCTAssertNil(Motion.reflow)
        XCTAssertEqual(Motion.swap, .easeOut(duration: 0.12), "and in-place changes only fade")
        XCTAssertEqual(Motion.ringComplete, .linear(duration: 0.15))
    }

    func testClassicKeepsTodaysSpringsExactly() {
        let saved = Motion.reduce
        defer { Motion.reduce = saved }
        Motion.reduce = false
        Theme.active = .classic
        XCTAssertEqual(Motion.swap, .spring(response: 0.20, dampingFraction: 1.0))
        XCTAssertEqual(Motion.openH, .spring(response: 0.32, dampingFraction: 1.0))
        XCTAssertEqual(Motion.ringComplete, .spring(response: 0.45, dampingFraction: 0.6))
        Theme.active = Self.alt
        XCTAssertNotEqual(Motion.swap, .spring(response: 0.20, dampingFraction: 1.0), "another personality draws different springs")
    }

    func testInkComesFromTheTheme() {
        for dark in [false, true] {
            for contrast in [false, true] {
                XCTAssertEqual(Ink.make(dark: dark, increaseContrast: contrast), Theme.classic.ink(dark: dark, increaseContrast: contrast))
            }
        }
        XCTAssertEqual(Theme.classic.ink(dark: false, increaseContrast: true).hairlineWidth, Theme.classic.shape.hairlineContrast)
        var dark = Self.alt
        dark.appearance = .alwaysDark
        XCTAssertTrue(dark.ink(dark: false, increaseContrast: false).isDark, "a single-appearance theme ignores the system's")
    }
}
