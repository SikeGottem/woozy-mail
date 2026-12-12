// Tests live theme switching on the real stage (same model, restyled in place, re-measured for bigger type), date-word contrast on each date style's real ground, and the theme-sized pill day bar.
import AppKit
import SwiftUI
import XCTest
@testable import WoozyTodo
@testable import WoozyTodoCore

@MainActor
final class LiveThemeSwitchTests: XCTestCase {
    private var suites: [String] = []

    /// Classic with every type size well up, so anything that wraps or is sized by its words grows.
    private static let bigType = Theme(id: "test-big-type", name: "Big type", appearance: .matchSystem, palette: Theme.classic.palette,
                                       type: {
                                           var type = Theme.classic.type
                                           type.sizes = .init(title: 30, body: 22, note: 20)
                                           return type
                                       }(),
                                       shape: Theme.classic.shape, surface: Theme.classic.surface, dress: Theme.classic.dress, motion: .instant)

    override func tearDown() {
        for name in suites { UserDefaults().removePersistentDomain(forName: name) }
        suites = []
        Theme.active = .classic
        super.tearDown()
    }

    private func store(_ registry: ThemeRegistry) -> (ThemeStore, UserDefaults) {
        let name = "woozy-todo.live-switch-tests.\(UUID().uuidString)"
        suites.append(name)
        let defaults = UserDefaults(suiteName: name)!
        defaults.set(registry.defaultID, forKey: ThemeStore.key)
        return (ThemeStore(defaults: defaults, registry: registry), defaults)
    }

    private func spin(_ seconds: TimeInterval = 0.6) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    /// The open panel with enough on it to wrap: a long note, groups and dated rows.
    private func panelModel() -> PanelModel {
        let now = Date()
        let tasks = [TodoTask(id: 1, title: "Send Nadia the November post drafts and the captions", section: "today", status: "todo"),
                     TodoTask(id: 2, title: "Book the venue", section: "today", status: "todo"),
                     TodoTask(id: 3, title: "Renew the domain", section: "this_week", status: "todo")]
        let model = PanelModel(snapshot: PanelSnapshot(today: Array(tasks.prefix(2)), later: [tasks[2]], openTaskIDs: Set(tasks.map(\.id))),
                               readout: .absent(.noFile), now: now, form: .panel, isKey: false, moreOpen: true, isSample: false)
        model.maxPanelHeight = StageGeometry.absoluteMaxPanelHeight
        return model
    }

    /// The real stage, `StageRoot`, in a real window that's fully transparent and ignores the mouse.
    private func host(_ model: PanelModel, themes: ThemeStore) -> NSHostingView<some View> {
        let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: 600, height: 1000), styleMask: .borderless, backing: .buffered, defer: false)
        window.ignoresMouseEvents = true
        let view = NSHostingView(rootView: StageRoot(model: model, themes: themes).environment(\.isSnapshot, true))
        window.contentView = view
        window.alphaValue = 0
        window.orderBack(nil)
        addTeardownBlock { @MainActor in window.orderOut(nil) }
        view.layoutSubtreeIfNeeded()
        return view
    }

    /// What the view draws right now, read back as pixels.
    private struct Capture {
        /// Distinct colours on a coarse grid, capped at 11 for the nonblank check.
        var colours: Int
        /// The mean brightness of the drawn (non-clear) pixels, 0 to 1.
        var brightness: Double
    }

    private func capture(_ view: NSView) throws -> Capture {
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        var seen = Set<String>()
        var total = 0.0
        var count = 0
        for x in stride(from: 0, to: rep.pixelsWide, by: 5) {
            for y in stride(from: 0, to: rep.pixelsHigh, by: 5) {
                guard let colour = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                if seen.count <= 10 { seen.insert(colour.description) }
                guard colour.alphaComponent > 0.9 else { continue }
                total += (colour.redComponent + colour.greenComponent + colour.blueComponent) / 3
                count += 1
            }
        }
        return Capture(colours: seen.count, brightness: count > 0 ? total / Double(count) : 0)
    }

    private func waitForCapture(_ view: NSView, timeout: Duration = .seconds(8), until ready: (Capture) -> Bool) throws -> Capture {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        // Let the preference observer and SwiftUI run before reading pixels. On a busy Mac,
        // sampling the previous frame alone can take longer than the crossfade.
        while true {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            view.layoutSubtreeIfNeeded()
            let current = try capture(view)
            if current.colours > 10 && ready(current) { return current }
            if clock.now >= deadline { return current }
        }
    }

    func testChangingTheStoredIdRestylesTheViewTreeAlreadyShowingWithTheSameModel() throws {
        // Classic in light is a near-white sheet; Terminal is always a near-black one. The drawn panel's brightness tells them apart.
        let registry = ThemeRegistry(themes: [.classic, .terminal], defaultID: Theme.classic.id)
        let (themes, defaults) = store(registry)
        Theme.active = themes.theme
        let model = panelModel()
        let view = host(model, themes: themes)
        view.appearance = NSAppearance(named: .aqua)
        let classic = try waitForCapture(view) { $0.brightness > 0.8 }
        XCTAssertGreaterThan(classic.colours, 10, "the capture really holds the drawn panel, not a blank")
        XCTAssertGreaterThan(classic.brightness, 0.8, "Classic's light sheet")
        var told = 0
        let previous = themes.onChange
        themes.onChange = { theme in previous?(theme); told += 1 }

        // As the settings window or `defaults write` would: only the stored value changes. No new model, no new view.
        defaults.set(Theme.terminal.id, forKey: ThemeStore.key)
        let terminal = try waitForCapture(view) { $0.brightness < 0.25 }
        XCTAssertEqual(themes.theme, .terminal)
        XCTAssertEqual(Theme.active, .terminal, "measuring follows")
        XCTAssertEqual(told, 1)
        XCTAssertGreaterThan(terminal.colours, 10, "the Terminal capture really holds the drawn panel, not a blank")
        XCTAssertLessThan(terminal.brightness, 0.25, "the same hosting view, holding the same model, now draws Terminal's dark sheet")

        defaults.set(Theme.classic.id, forKey: ThemeStore.key)
        let restored = try waitForCapture(view) { abs($0.brightness - classic.brightness) <= 0.05 }
        XCTAssertEqual(themes.theme, .classic)
        XCTAssertGreaterThan(restored.colours, 10, "the restored capture really holds the drawn panel, not a blank")
        XCTAssertEqual(restored.brightness, classic.brightness, accuracy: 0.05, "and back again, live")
    }

    func testThePanelReMeasuresWhenTheNewThemesTypeIsBigger() throws {
        let registry = ThemeRegistry(themes: [.classic, Self.bigType], defaultID: Theme.classic.id)
        let (themes, _) = store(registry)
        Theme.active = themes.theme
        let model = panelModel()
        let view = host(model, themes: themes)
        themes.onChange = { _ in model.themeChanged() }
        spin()
        let body = model.bodyHeight
        let capture = model.captureHeight
        XCTAssertGreaterThan(body, 0)

        themes.themeID = Self.bigType.id
        spin()
        view.layoutSubtreeIfNeeded()
        spin(0.3)
        XCTAssertGreaterThan(model.bodyHeight + model.captureHeight, body + capture,
                             "the panel's measured height follows the bigger type, so nothing clips: \(body)+\(capture) to \(model.bodyHeight)+\(model.captureHeight)")
        XCTAssertGreaterThan(model.panelHeight, min(model.maxPanelHeight, body + capture) - 0.5)

        themes.themeID = Theme.classic.id
        spin()
        view.layoutSubtreeIfNeeded()
        spin(0.3)
        XCTAssertEqual(model.bodyHeight + model.captureHeight, body + capture, accuracy: 0.5, "and back to Classic's height")
    }
}

/// The date words on the ground each date style really draws them on, in every shipped opaque theme: late and today must read too.
@MainActor
final class DateLabelContrastTests: XCTestCase {
    private func ratios(_ theme: Theme, dark: Bool, increaseContrast: Bool) -> [(String, Double)] {
        let ink = theme.ink(dark: dark, increaseContrast: increaseContrast)
        let surface = Contrast.over(RGBA(ink.surface), dark ? .black : .white)
        var found: [(String, Double)] = []
        for (name, tone) in [("late", ink.red), ("today", ink.amber), ("plain", ink.secondary)] {
            let toneColour = RGBA(tone)
            switch theme.dress.dateLabel {
            case .plainText, .italicText, .outlinedSticker:
                found.append((name, Contrast.ratio(text: toneColour, on: surface)))
            case .tintedChip:
                let wash = name == "plain" || increaseContrast ? surface
                    : Contrast.over(toneColour.opacity(DateChipView.tintedWash(dark: ink.isDark)), surface)
                found.append((name, Contrast.ratio(text: toneColour, on: wash)))
            case .filledChip:
                // Late and today are the surface's colour on the tone; a plain date is primary on the button fill.
                if name == "plain" {
                    found.append((name, Contrast.ratio(text: RGBA(ink.primary), on: Contrast.over(RGBA(ink.buttonFill), surface))))
                } else {
                    found.append((name, Contrast.ratio(text: surface, on: Contrast.over(toneColour, surface))))
                }
            }
        }
        return found
    }

    func testDateWordsReadOnTheirOwnGroundInEveryOpaqueTheme() {
        // Glass is left out: its worst case is the tint over pure black, which the real frosting lifts; that's checked by eye, not here.
        for theme in ThemeRegistry.standard.themes where theme.surface.kind != .liquidGlass {
            for dark in [false, true] {
                for increaseContrast in [false, true] {
                    for (name, ratio) in ratios(theme, dark: dark, increaseContrast: increaseContrast) {
                        XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(theme.id) \(theme.dress.dateLabel) \(name) dark \(dark) IC \(increaseContrast): \(ratio)")
                    }
                }
            }
        }
    }
}

/// The segmented day bar's size is the theme's, and the pill's measuring gives it exactly that room.
@MainActor
final class PillBarSizeTests: XCTestCase {
    override func tearDown() {
        Theme.active = .classic
        super.tearDown()
    }

    func testTheBarsLengthComesFromTheThemeAndThePillMeasuresIt() {
        XCTAssertEqual(Theme.classic.shape.pillBarWidth, PillRing.barWidth, "the default is the bar as it was first drawn")
        Theme.active = .instrument
        XCTAssertEqual(Theme.instrument.dress.pillProgress, .segmentedBar)
        XCTAssertEqual(PanelModel.progressWidth, Theme.instrument.shape.pillBarWidth + PillRing.barGap + PanelModel.ringSize * 0.5)
        XCTAssertGreaterThan(Theme.instrument.shape.pillBarWidth, PillRing.barWidth, "Instrument's day bar is the bigger, hardware one")
        let host = NSHostingView(rootView: PillRing(progress: PillProgress(done: 2, total: 5), dot: .none, size: PanelModel.ringSize)
            .themed(.instrument, dark: true, increaseContrast: false))
        XCTAssertEqual(host.fittingSize.width, PanelModel.progressWidth, accuracy: 0.5, "drawn as wide as it was measured")
    }
}
