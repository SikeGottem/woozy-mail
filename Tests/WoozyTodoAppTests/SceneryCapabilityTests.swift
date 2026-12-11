// Tests step 4's theme capabilities: every one off by default, scenery and effects stopping under Reduce Motion, the preference and an unseen window, effects only from the completion path, tracking measured exactly, contrast over declared scenery extremes, the layout rhythm, and the new ticks, markers and pill marks.
import AppKit
import SQLite3
import SwiftUI
import XCTest
@testable import WoozyTodo
@testable import WoozyTodoCore

@MainActor
final class SceneryCapabilityTests: XCTestCase {
    private var suites: [String] = []
    private let now = Date().addingTimeInterval(isLateNight(Date()) ? -6 * 3600 : 0)

    override func tearDown() {
        for name in suites { UserDefaults().removePersistentDomain(forName: name) }
        suites = []
        Theme.active = .classic
        PreferenceValues.active = .defaults
        super.tearDown()
    }

    private func store() -> UserDefaults {
        let name = "woozy-todo.scenery-tests.\(UUID().uuidString)"
        suites.append(name)
        return UserDefaults(suiteName: name)!
    }

    private func spin(_ seconds: TimeInterval = 0.4) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    // MARK: Defaults

    func testEveryNewCapabilityIsOffByDefault() {
        let fresh = Theme(id: "test-fresh", name: "Fresh", palette: Theme.classic.palette, type: ThemeType(sizes: .init(title: 22, body: 16, note: 14),
                          lineSpacing: .init(title: 2, body: 3, note: 2), bodyLineStep: 22, firstLineHeight: 21),
                          shape: Theme.classic.shape, surface: Theme.classic.surface, dress: Theme.classic.dress, motion: .standard)
        for theme in [fresh, Theme.classic] {
            XCTAssertEqual(theme.layout, .standard, theme.id)
            XCTAssertEqual(theme.scenery, .none)
            XCTAssertTrue(theme.scenery.isEmpty)
            XCTAssertEqual(theme.effects, .none)
            XCTAssertEqual(theme.type.tracking, .init())
            XCTAssertNil(theme.type.headingGradient)
            XCTAssertFalse(theme.type.casesButtons)
            XCTAssertEqual(theme.type.ellipsis, "\u{2026}")
            XCTAssertEqual(theme.shape.doneGlyph, .check)
            XCTAssertEqual(theme.surface.edge, .none)
        }
        XCTAssertEqual(StageGeometry.Rhythm.standard.rowHeight, 34)
        XCTAssertEqual(StageGeometry.Rhythm.standard.cardHeight, 48)
        XCTAssertEqual(StageGeometry.Rhythm.standard.tickSize, 18)
        XCTAssertEqual(StageGeometry.Rhythm.standard.groupHeaderHeight, 30)
        XCTAssertEqual(StageGeometry.Rhythm.standard.gutter, 20)
        XCTAssertTrue(PreferenceValues.defaults.themeAnimations, "theme animations are on unless he turns them off")
    }

    // MARK: Motion gate

    func testAmbientMotionRunsOnlyWhenEverythingAllowsIt() {
        let gate = AmbientGate(window: nil)
        XCTAssertTrue(AmbientState.live(gate: gate, stageVisible: true, themeAnimations: true, reduceMotion: false).running)
        XCTAssertFalse(AmbientState.live(gate: gate, stageVisible: true, themeAnimations: true, reduceMotion: true).running, "Reduce Motion: still frames")
        XCTAssertFalse(AmbientState.live(gate: gate, stageVisible: true, themeAnimations: true, reduceMotion: true).effects, "and no effects")
        XCTAssertFalse(AmbientState.live(gate: gate, stageVisible: true, themeAnimations: false, reduceMotion: false).running, "preference off: still")
        XCTAssertFalse(AmbientState.live(gate: gate, stageVisible: true, themeAnimations: false, reduceMotion: false).effects, "and no effects")
        XCTAssertFalse(AmbientState.live(gate: gate, stageVisible: false, themeAnimations: true, reduceMotion: false).running, "hidden stage")
        XCTAssertFalse(AmbientState.live(gate: nil, stageVisible: true, themeAnimations: true, reduceMotion: false).running, "no gate: still")
        gate.setForTest(windowVisible: false)
        XCTAssertFalse(AmbientState.live(gate: gate, stageVisible: true, themeAnimations: true, reduceMotion: false).running, "covered window")
        gate.setForTest(windowVisible: true, unlocked: false)
        XCTAssertFalse(AmbientState.live(gate: gate, stageVisible: true, themeAnimations: true, reduceMotion: false).running, "locked screen")
        gate.setForTest(screenAwake: false, unlocked: true)
        XCTAssertFalse(AmbientState.live(gate: gate, stageVisible: true, themeAnimations: true, reduceMotion: false).running, "asleep")
        gate.setForTest(screenAwake: true, lowPowerMode: true)
        XCTAssertFalse(AmbientState.live(gate: gate, stageVisible: true, themeAnimations: true, reduceMotion: false).running, "Low Power Mode pauses ambient motion")
        gate.setForTest(lowPowerMode: false)
        XCTAssertTrue(gate.allowsMotion)
    }

    func testOnlyMovingLayersAskForFramesAndNeverMoreThanTheCap() {
        let still = SceneryLayer(.grid(.init(color: .ink(\.rule))))
        let stars = SceneryLayer(.starfield(.init(colors: [.same(.white)], twinkle: 0)))
        XCTAssertFalse(still.isAnimated)
        XCTAssertFalse(stars.isAnimated, "stars that don't twinkle are still")
        let horizon = SceneryLayer(.horizon(.init(sunTop: .same(.yellow), sunBottom: .same(.red), gridColor: .same(.pink), scroll: 1)))
        XCTAssertTrue(horizon.isAnimated)
        XCTAssertLessThanOrEqual(AmbientClock.fps([horizon, still]), AmbientClock.maxFPS)
        XCTAssertEqual(AmbientClock.fps([still]), 0)
        for theme in Theme.capabilityExtremes + Theme.capabilityDemos {
            for layer in theme.scenery.panel + theme.scenery.pill where layer.isAnimated {
                XCTAssertGreaterThan(layer.framesPerSecond, 0)
                XCTAssertLessThanOrEqual(layer.framesPerSecond, 24, "\(theme.id): ambient motion stays cheap")
            }
        }
    }

    // MARK: Completion effect

    private func database() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-scenery-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("woozy.db")
        try AppTestDB.copy(to: url)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE, nil), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, """
        DELETE FROM task_dependencies; DELETE FROM task_logs; DELETE FROM tasks; DELETE FROM automation_intake;
        INSERT INTO tasks (id, title, status, priority, section, context) VALUES
          (1, 'Jury', 'todo', 'high', 'today', 't'), (2, 'Essay', 'todo', 'high', 'today', 't'), (3, 'Wheel', 'todo', 'high', 'this_week', 't');
        """, nil, nil, nil), SQLITE_OK)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return url
    }

    private func liveModel(_ url: URL) async -> PanelModel {
        let model = PanelModel(service: TodoService(database: TodoDatabase(url: url)),
                               planSource: FilePlanSource(url: url.deletingLastPathComponent().appendingPathComponent("no-state.json")))
        await model.refresh()
        model.form = .panel
        return model
    }

    func testTheCompletionEffectPlaysOnlyFromTheCompletionPathAndEndsInTime() async throws {
        let was = Motion.reduce
        defer { Motion.reduce = was }
        Motion.reduce = false
        Theme.active = .extremeD
        let model = await liveModel(try database())
        XCTAssertTrue(model.completionEffectsAllowed)
        // Everything but a tick: hovering, the cursor, opening the list, a refresh. Nothing plays.
        model.hoveredRow = .today(1)
        model.cursor = .today(2)
        model.setMore(open: true)
        await model.refresh()
        XCTAssertTrue(model.completionBursts.isEmpty, "nothing but a tick ever starts one")

        let row = try XCTUnwrap(model.content.today.first { $0.id == 1 })
        model.complete(row)
        XCTAssertEqual(model.ghosts[.today(1)]?.phase, .checked, "the tick itself lands as it always did")
        XCTAssertNotNil(model.completionBursts[.today(1)], "and the decoration starts with it")
        XCTAssertNil(model.completionBursts[.today(2)])
        try await Task.sleep(for: .milliseconds(Int(CompletionEffect.maxDuration * 1000) + 300))
        XCTAssertNil(model.completionBursts[.today(1)], "gone within 0.9 s")
        XCTAssertNotNil(model.ghosts[.today(1)], "while the row's own Done and Undo carry on untouched")
    }

    func testUndoStopsAnEffectStillPlaying() async throws {
        let was = Motion.reduce
        defer { Motion.reduce = was }
        Motion.reduce = false
        Theme.active = .extremeE
        let model = await liveModel(try database())
        let row = try XCTUnwrap(model.content.today.first { $0.id == 2 })
        model.complete(row)
        XCTAssertNotNil(model.completionBursts[.today(2)])
        model.undo(.today(2))
        XCTAssertNil(model.completionBursts[.today(2)], "a strike must never stay over a row that is no longer done")
    }

    func testReduceMotionThePreferenceAndAThemeWithoutOneMeanNoEffect() async throws {
        let was = Motion.reduce
        defer { Motion.reduce = was }
        let url = try database()
        Theme.active = .extremeD
        Motion.reduce = true
        var model = await liveModel(url)
        XCTAssertFalse(model.completionEffectsAllowed)
        model.complete(try XCTUnwrap(model.content.today.first { $0.id == 1 }))
        XCTAssertTrue(model.completionBursts.isEmpty, "Reduce Motion: nothing")

        Motion.reduce = false
        model = await liveModel(url)
        model.settings.update { $0.themeAnimations = false }
        XCTAssertFalse(model.completionEffectsAllowed)
        model.complete(try XCTUnwrap(model.content.today.first { $0.id == 2 }))
        XCTAssertTrue(model.completionBursts.isEmpty, "theme animations off: nothing")

        Theme.active = .classic
        model = await liveModel(url)
        XCTAssertFalse(model.completionEffectsAllowed, "a theme with no effect has nothing to play")
    }

    func testEveryEffectKindDrawsSomethingMidFlightAndIsCappedAtNineTenths() throws {
        let kinds: [CompletionEffect.Kind] = CompletionEffect.ConfettiPiece.allCases.map { .confetti($0) } + [.sparkle, .ripple, .glowPulse, .pixelDissolve, .handStrike]
        let ink = Theme.classic.ink(dark: false, increaseContrast: false)
        for kind in kinds {
            let effect = CompletionEffect(kind: kind, duration: 5)
            XCTAssertEqual(effect.clampedDuration, 0.9, "never longer than 0.9 s, whatever a theme asks")
            let view = Canvas { context, _ in
                CompletionPainter.draw(effect, t: 0.3, tick: CGRect(x: 30, y: 40, width: 18, height: 18), title: CGRect(x: 60, y: 40, width: 120, height: 20),
                                       seed: 1, ink: ink, context: context)
            }.frame(width: 240, height: 120)
            let image = try XCTUnwrap(ImageRenderer(content: view).cgImage)
            XCTAssertGreaterThan(Self.inkedPixels(image), 10, "\(kind) draws")
        }
    }

    /// A still of the effect case: the effect is drawn over the ticked row in a theme that has one, and nothing differs in a theme without.
    func testTheSnapshotShowsTheEffectMidFlight() throws {
        // Strong differences only: text antialiasing varies a little between renders, confetti does not hide in that.
        var still = Theme.extremeD
        still.scenery = .none
        let early = try XCTUnwrap(snapshotImage("panel-completion-effect", theme: still, dark: true, time: 0.25))
        let after = try XCTUnwrap(snapshotImage("panel-completion-effect", theme: still, dark: true, time: 2))
        XCTAssertGreaterThan(Self.differingPixels(early, after, threshold: 60), 200, "mid-flight differs from after it has ended")
        let plainEarly = try XCTUnwrap(snapshotImage("panel-completion-effect", theme: .classic, dark: false, time: 0.25))
        let plainAfter = try XCTUnwrap(snapshotImage("panel-completion-effect", theme: .classic, dark: false, time: 2))
        XCTAssertLessThan(Self.differingPixels(plainEarly, plainAfter, threshold: 60), 50, "Classic has no effect, so time changes nothing")
    }

    // MARK: Preference

    func testThemeAnimationsPersistsAndAppliesLive() {
        let defaults = store()
        let preferences = Preferences(defaults: defaults)
        XCTAssertTrue(preferences.values.themeAnimations)
        XCTAssertNil(defaults.object(forKey: PreferenceKey.themeAnimations.rawValue), "untouched, unwritten")
        preferences.update { $0.themeAnimations = false }
        XCTAssertEqual(defaults.object(forKey: PreferenceKey.themeAnimations.rawValue) as? Bool, false)
        XCTAssertFalse(Preferences(defaults: defaults).values.themeAnimations, "read back by a new instance")
        // A write from anywhere is heard at once.
        defaults.set(true, forKey: PreferenceKey.themeAnimations.rawValue)
        spin(0.1)
        XCTAssertTrue(preferences.values.themeAnimations)
        let model = PanelModel(snapshot: PanelSnapshot(), readout: .absent(.noFile), now: now, form: .panel, isKey: false, isSample: true)
        model.settings = preferences
        Theme.active = .extremeD
        let was = Motion.reduce
        defer { Motion.reduce = was }
        Motion.reduce = false
        XCTAssertTrue(model.completionEffectsAllowed)
        preferences.update { $0.themeAnimations = false }
        XCTAssertFalse(model.completionEffectsAllowed, "applies the moment it changes")
        preferences.resetToDefaults()
        XCTAssertTrue(preferences.values.themeAnimations)
    }

    // MARK: Tracking and type

    private func drawnWidth(_ view: some View, theme: Theme) -> CGFloat {
        NSHostingView(rootView: view.fixedSize().themed(theme, dark: false, increaseContrast: false)).fittingSize.width
    }

    func testTrackingKeepsMeasuredWidthEqualToDrawnWidth() {
        let title = "Book the venue for the Tidepool playtest 0123"
        for family in [FontFamily.system, .monospaced, .serif, .named("Georgia", fallback: .serif), .named("Menlo", fallback: .monospaced)] {
            for tracking: CGFloat in [-0.5, 0.8, 2] {
                var theme = Theme.classic
                theme.type.content = family
                theme.type.chrome = family
                theme.type.tracking = .init(heading: tracking, content: tracking, chrome: tracking)
                Theme.active = theme
                for weight in [Font.Weight.regular, .medium] {
                    let drawn = drawnWidth(Text(verbatim: title).type(.body, weight), theme: theme)
                    XCTAssertEqual(drawn, TextMeasure.body(title, weight: weight), accuracy: 1.5, "\(family) tracking \(tracking) \(weight)")
                }
                XCTAssertEqual(drawnWidth(Text(verbatim: "Mon 23 Nov").type(.note, .medium).monospacedDigit(), theme: theme),
                               TextMeasure.noteDigits("Mon 23 Nov", weight: .medium), accuracy: 1.5, "\(family) tracking \(tracking) date")
                // A title cut to a width really fits it.
                let fitted = TextMeasure.fitLine(title + title, width: 200, weight: .regular)
                XCTAssertLessThanOrEqual(drawnWidth(Text(verbatim: fitted).type(.body), theme: theme), 201.5)
            }
        }
    }

    func testTheThemesEllipsisCutsTitles() {
        var theme = Theme.classic
        theme.type.ellipsis = "..."
        Theme.active = theme
        XCTAssertTrue(TextMeasure.fitLine("Read chapter 7 of the Design Thinking text and summarise the three frameworks", width: 160, weight: .regular).hasSuffix("..."))
    }

    func testItalicInAFamilyWithoutOneIsSlantedAndMeasuredWithTheSlant() {
        var theme = Theme.classic
        theme.type.chrome = .named("Marker Felt", fallback: .rounded)
        Theme.active = theme
        let date = "Mon 23 Nov"
        let drawn = drawnWidth(Text(verbatim: date).type(.note, .medium, italic: true).monospacedDigit(), theme: theme)
        XCTAssertEqual(drawn, TextMeasure.noteDigits(date, weight: .medium, italic: true), accuracy: 1.5)
        if !theme.type.hasItalic(.note, role: .chrome) {
            XCTAssertGreaterThan(TextMeasure.noteDigits(date, weight: .medium, italic: true), TextMeasure.noteDigits(date, weight: .medium), "the slant is measured")
        }
    }

    func testButtonsTakeTheLabelCaseOnlyWhenTheThemeSaysSo() {
        var theme = Theme.classic
        theme.type.labelCase = .uppercase
        Theme.active = theme
        let button = RowButton(title: "Later", label: "Move to Later") {}
        XCTAssertEqual(button.shownTitle, "Later", "as written, as before step 4")
        let plain = button.width
        theme.type.casesButtons = true
        Theme.active = theme
        XCTAssertEqual(button.shownTitle, "LATER")
        XCTAssertGreaterThan(button.width, plain, "and measured in its case")
        XCTAssertEqual(drawnWidth(QuietButton(button), theme: theme), button.width + RowButton.gap, accuracy: 0.5)
    }

    func testTheTutorialNamesTheTickTheThemeDraws() {
        XCTAssertEqual(TutorialStep.tick.instruction, "Finished one? Click its circle.")
        XCTAssertEqual(TutorialStep.tick.instruction(tickNoun: TickStyle.square.noun), "Finished one? Click its box.")
        XCTAssertEqual(TickStyle.brackets.noun, "brackets")
        for style in TickStyle.allCases { XCTAssertFalse(style.noun.isEmpty) }
    }

    // MARK: Contrast over scenery

    /// Every theme with scenery: the step 4 test themes and every registered theme that has any, so a new theme is checked as it lands.
    private var sceneryThemes: [Theme] {
        Theme.capabilityExtremes + Theme.capabilityDemos + ThemeRegistry.standard.themes.filter { !$0.scenery.isEmpty }
    }

    func testEveryHeadingGradientReadsOnItsGrounds() {
        for theme in ThemeRegistry.standard.themes + Theme.capabilityExtremes + Theme.capabilityDemos {
            guard let gradient = theme.type.headingGradient else { continue }
            for dark in [false, true] {
                let ink = theme.ink(dark: dark, increaseContrast: false)
                let grounds = theme.guaranteedGrounds(dark: dark, increaseContrast: false)
                for colour in [gradient.from, gradient.to] {
                    let worst = grounds.map { Contrast.ratio(text: RGBA(colour.resolve(ink)), on: $0) }.min() ?? 0
                    XCTAssertGreaterThanOrEqual(worst, 4.5, "\(theme.id) heading gradient dark \(dark): \(worst)")
                }
            }
        }
    }

    func testContrastIsCheckedAgainstTheDeclaredSceneryExtremesUnderTheScrim() {
        for theme in sceneryThemes {
            XCTAssertFalse(theme.scenery.extremes.isEmpty, "\(theme.id): a theme with scenery names its lightest and darkest colours")
            for dark in [false, true] {
                let grounds = theme.guaranteedGrounds(dark: dark, increaseContrast: false)
                XCTAssertGreaterThan(grounds.count, 2, "\(theme.id): the extremes count as grounds")
                let ratio = theme.worstContrast(\.primary, dark: dark, increaseContrast: false)
                XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(theme.id) dark \(dark): \(ratio)")
                XCTAssertGreaterThanOrEqual(theme.worstContrast(\.secondary, dark: dark, increaseContrast: false), 4.5, "\(theme.id) secondary dark \(dark)")
                if let gradient = theme.type.headingGradient {
                    let ink = theme.ink(dark: dark, increaseContrast: false)
                    for colour in [gradient.from, gradient.to] {
                        let worst = grounds.map { Contrast.ratio(text: RGBA(colour.resolve(ink)), on: $0) }.min() ?? 0
                        XCTAssertGreaterThanOrEqual(worst, 4.5, "\(theme.id) heading gradient dark \(dark)")
                    }
                }
            }
            // Increase Contrast drops scenery, so only the surface (and any structure fills, which are always drawn) count.
            var bare = theme
            bare.scenery = .none
            XCTAssertEqual(theme.guaranteedGrounds(dark: true, increaseContrast: true).count,
                           bare.guaranteedGrounds(dark: true, increaseContrast: true).count, "\(theme.id): Increase Contrast drops scenery")
            XCTAssertLessThan(theme.guaranteedGrounds(dark: true, increaseContrast: true).count,
                              theme.guaranteedGrounds(dark: true, increaseContrast: false).count, "\(theme.id): the extremes only count with scenery")
        }
        // A scrim really lifts a ground: with it, a mid-grey extreme is pulled toward the surface.
        var theme = Theme.classic
        theme.scenery = ThemeScenery(panel: [SceneryLayer(.grid(.init(color: .same(.gray))))], scrim: nil, extremes: [.same(Color(white: 0.5))])
        let without = theme.worstContrast(\.primary, dark: false, increaseContrast: false)
        theme.scenery.scrim = SceneryScrim(opacity: 0.8)
        XCTAssertGreaterThan(theme.worstContrast(\.primary, dark: false, increaseContrast: false), without)
    }

    /// The scenery as drawn stays inside the declared extremes: every pixel under the words is no lighter than the lightest declared
    /// ground and no darker than the darkest (with a little room for antialiasing).
    func testDrawnSceneryStaysInsideItsDeclaredExtremes() throws {
        for theme in sceneryThemes {
            for dark in theme.appearance == .matchSystem ? [false, true] : [true] {
                var underWords = theme
                underWords.scenery.panel.removeAll(where: \.clearOfWords)
                let image = try XCTUnwrap(surfaceImage(underWords, dark: dark))
                let range = Self.luminanceRange(image, inset: 18, block: 8)
                let grounds = theme.guaranteedGrounds(dark: dark, increaseContrast: false).map(Contrast.luminance)
                let low = grounds.min() ?? 0, high = grounds.max() ?? 1
                print("scenery range \(theme.id) dark \(dark): drawn \(range), declared \(low)...\(high)")
                XCTAssertGreaterThanOrEqual(range.min, low - 0.02, "\(theme.id) dark \(dark): drawn darker (\(range.min)) than declared (\(low))")
                XCTAssertLessThanOrEqual(range.max, high + 0.02, "\(theme.id) dark \(dark): drawn lighter (\(range.max)) than declared (\(high))")
            }
        }
    }

    func testSceneryIsDroppedUnderIncreaseContrastAndReduceTransparency() throws {
        XCTAssertTrue(SurfaceBackground.dropsScenery(increaseContrast: true, reduceTransparency: false))
        XCTAssertTrue(SurfaceBackground.dropsScenery(increaseContrast: false, reduceTransparency: true))
        XCTAssertFalse(SurfaceBackground.dropsScenery(increaseContrast: false, reduceTransparency: false))
        var bare = Theme.extremeD
        bare.scenery = .none
        let withScenery = try XCTUnwrap(surfaceImage(.extremeD, dark: true, increaseContrast: true))
        let without = try XCTUnwrap(surfaceImage(bare, dark: true, increaseContrast: true))
        XCTAssertEqual(Self.differingPixels(withScenery, without), 0, "under Increase Contrast the scenery isn't drawn at all")
        let normal = try XCTUnwrap(surfaceImage(.extremeD, dark: true))
        let normalBare = try XCTUnwrap(surfaceImage(bare, dark: true))
        XCTAssertGreaterThan(Self.differingPixels(normal, normalBare), 1000, "and otherwise it is")
    }

    func testStillsAreDeterministicAndTheTimeOptionMovesAnimatedLayers() throws {
        // The surface alone: text has a little run-to-run antialiasing noise of its own, scenery must have none.
        let first = try XCTUnwrap(surfaceImage(.extremeD, dark: true))
        let second = try XCTUnwrap(surfaceImage(.extremeD, dark: true))
        XCTAssertEqual(Self.differingPixels(first, second), 0, "a still is the same every time")
        let later = try XCTUnwrap(surfaceImage(.extremeD, dark: true, time: 0.5))
        XCTAssertGreaterThan(Self.differingPixels(first, later), 20, "the horizon scrolls and the band rolls")
        // A theme whose layers are all still looks the same at any time.
        var still = Theme.extremeD
        still.scenery.panel.removeAll(where: \.isAnimated)
        let stillFirst = try XCTUnwrap(surfaceImage(still, dark: true))
        let stillLater = try XCTUnwrap(surfaceImage(still, dark: true, time: 3))
        XCTAssertEqual(Self.differingPixels(stillFirst, stillLater), 0)
    }

    func testTheSettingsMiniatureShowsTheScenery() throws {
        var bare = Theme.demoNightSky
        bare.scenery = .none
        let with = try XCTUnwrap(ImageRenderer(content: ThemeMiniature(theme: .demoNightSky, dark: true)).cgImage)
        let without = try XCTUnwrap(ImageRenderer(content: ThemeMiniature(theme: bare, dark: true)).cgImage)
        XCTAssertGreaterThan(Self.differingPixels(with, without), 200, "a theme's backdrop is how it's told apart in the picker")
    }

    /// The panel's surface alone (fill, scenery, scrim, edges), as the still renderer draws it.
    private func surfaceImage(_ theme: Theme, dark: Bool, increaseContrast: Bool = false, time: Double = 0) -> CGImage? {
        Theme.active = theme
        let view = SurfaceBackground(form: .panel, isKey: false, radius: theme.shape.panelRadius)
            .frame(width: StageGeometry.panelWidth, height: 640)
            .padding(10)
            .environment(\.isSnapshot, true)
            .environment(\.ambient, AmbientState(running: false, stillTime: time, effects: true))
            .themed(theme, dark: dark, increaseContrast: increaseContrast)
        return ImageRenderer(content: view).cgImage
    }

    // MARK: Layout rhythm

    private func host(_ model: PanelModel, theme: Theme) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: 456, height: 1400), styleMask: .borderless, backing: .buffered, defer: false)
        window.ignoresMouseEvents = true
        window.contentView = NSHostingView(rootView: VStack(spacing: 0) { PanelBody(model: model) }
            .coordinateSpace(.named("surface"))
            .environment(\.isSnapshot, true)
            .themed(theme, dark: true, increaseContrast: false))
        window.alphaValue = 0
        window.orderBack(nil)
        addTeardownBlock { @MainActor in window.orderOut(nil) }
        window.contentView?.layoutSubtreeIfNeeded()
        return window
    }

    func testRowsTicksAndFramesFollowADenseAndARoomyRhythm() {
        for theme in [Theme.extremeD, Theme.extremeE] {
            Theme.active = theme
            let rhythm = theme.layout.clamped
            XCTAssertEqual(StageGeometry.rowHeight, rhythm.rowHeight, "setting the theme sets the rhythm every measure reads")
            let tasks = [TodoTask(id: 1, title: "Book the venue", section: "today", status: "todo"),
                         TodoTask(id: 2, title: "Plan Kelp posts", section: "today", status: "in_progress", startedAt: now.addingTimeInterval(-600)),
                         TodoTask(id: 3, title: "Renew the domain", section: "today", status: "todo"),
                         TodoTask(id: 5, title: "Later thing", section: "this_week", status: "todo")]
            let model = PanelModel(snapshot: PanelSnapshot(today: Array(tasks.prefix(3)), later: [tasks[3]], openTaskIDs: [1, 2, 3, 5]),
                                   readout: .absent(.noFile), now: now, form: .panel, isKey: false, moreOpen: true, isSample: false)
            model.liveFloor = .distantPast
            _ = host(model, theme: theme)
            spin()
            for id in [RowID.today(1), .today(3), .later(5)] {
                XCTAssertEqual(model.frames[id]?.height ?? 0, rhythm.rowHeight, accuracy: 0.5, "\(theme.id) \(id): rows, drop targets and the cursor use this frame")
            }
            XCTAssertEqual(model.frames[.today(2)]?.height ?? 0, rhythm.cardHeight, accuracy: 0.5, "\(theme.id): the card")
            XCTAssertEqual(model.frames[.todayTitle(1)]?.minX ?? 0, StageGeometry.rowTextLeading, accuracy: 0.5)
            XCTAssertEqual((model.frames[.todayTitle(1)]?.minY ?? 0) - (model.frames[.today(1)]?.minY ?? 0), StageGeometry.rowTitleInset, accuracy: 3,
                           "\(theme.id): where the pill's title lands is where the words are")
            let tick = NSHostingView(rootView: RingButton(checked: false, label: "Mark done", action: {}).themed(theme, dark: true, increaseContrast: false))
            XCTAssertEqual(tick.fittingSize, CGSize(width: 44, height: rhythm.rowHeight), "\(theme.id): the tick's target is the whole row")
            XCTAssertGreaterThanOrEqual(rhythm.rowHeight, 28)
        }
    }

    func testTheRhythmIsClampedToSaneBounds() {
        let wild = StageGeometry.Rhythm(rowHeight: 10, cardHeight: 5, tickSize: 60, groupHeaderHeight: 5, gutter: 90, groupGap: -4, blockGap: 99).clamped
        XCTAssertEqual(wild.rowHeight, 28)
        XCTAssertEqual(wild.cardHeight, 28)
        XCTAssertEqual(wild.tickSize, 26)
        XCTAssertEqual(wild.groupHeaderHeight, 22)
        XCTAssertEqual(wild.gutter, 32)
        XCTAssertEqual(wild.groupGap, 0)
        XCTAssertEqual(wild.blockGap, 32)
    }

    func testTheFitRuleCountsTheThemesRhythm() {
        var shape = OpenListShape()
        shape.todayRows = 10
        shape.groups = 2
        Theme.active = .classic
        let standard = estimatedOpenBodyHeight(shape)
        Theme.active = .extremeE
        XCTAssertGreaterThan(estimatedOpenBodyHeight(shape), standard, "roomy rows need more room, so fewer lists open by default")
        Theme.active = .extremeD
        XCTAssertLessThan(estimatedOpenBodyHeight(shape), standard)
    }

    func testThePanelReMeasuresOnALiveSwitchToARoomyRhythm() throws {
        let registry = ThemeRegistry(themes: [.classic, .extremeE], defaultID: Theme.classic.id)
        let defaults = store()
        defaults.set(registry.defaultID, forKey: ThemeStore.key)
        let themes = ThemeStore(defaults: defaults, registry: registry)
        Theme.active = themes.theme
        let tasks = (1...4).map { TodoTask(id: Int64($0), title: "Task \($0)", section: "today", status: "todo") }
        let model = PanelModel(snapshot: PanelSnapshot(today: tasks, openTaskIDs: Set(tasks.map(\.id))), readout: .absent(.noFile), now: now,
                               form: .panel, isKey: false, moreOpen: true, isSample: false)
        model.maxPanelHeight = StageGeometry.absoluteMaxPanelHeight
        let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: 600, height: 1000), styleMask: .borderless, backing: .buffered, defer: false)
        window.ignoresMouseEvents = true
        let view = NSHostingView(rootView: StageRoot(model: model, themes: themes).environment(\.isSnapshot, true))
        window.contentView = view
        window.alphaValue = 0
        window.orderBack(nil)
        addTeardownBlock { @MainActor in window.orderOut(nil) }
        themes.onChange = { _ in model.themeChanged() }
        spin(0.6)
        let before = model.bodyHeight
        XCTAssertGreaterThan(before, 0)
        themes.themeID = Theme.extremeE.id
        spin(0.6)
        view.layoutSubtreeIfNeeded()
        spin(0.3)
        XCTAssertGreaterThan(model.bodyHeight, before + 4 * 7, "four rows 8 pt taller, and roomier gaps: \(before) to \(model.bodyHeight)")
        XCTAssertEqual(model.frames[.today(1)]?.height ?? 0, 42, accuracy: 0.5, "the rows on show re-lay out in the new rhythm")
        themes.themeID = Theme.classic.id
        spin(0.6)
        view.layoutSubtreeIfNeeded()
        spin(0.3)
        XCTAssertEqual(model.bodyHeight, before, accuracy: 0.5, "and back")
    }

    // MARK: Marks

    func testHandDrawnTicksAreSteadyPerRowAndDifferBetweenRows() {
        let rect = CGRect(x: 0, y: 0, width: 18, height: 18)
        let a = TickShape(style: .handDrawnCircle, seed: SeededRandom.seed("Book the venue")).path(in: rect)
        let again = TickShape(style: .handDrawnCircle, seed: SeededRandom.seed("Book the venue")).path(in: rect)
        let b = TickShape(style: .handDrawnCircle, seed: SeededRandom.seed("Renew the domain")).path(in: rect)
        XCTAssertEqual(a.description, again.description, "the same row draws the same ring every time: no shimmer")
        XCTAssertNotEqual(a.description, b.description)
        XCTAssertEqual(SeededRandom.seed("x"), SeededRandom.seed("x"), "stable across launches, unlike Swift's own hash")
    }

    func testEveryDoneGlyphAndTickStyleKeepsTheTarget() {
        for tick in TickStyle.allCases {
            for glyph in DoneGlyph.allCases {
                var theme = Theme.classic
                theme.shape.tick = tick
                theme.shape.doneGlyph = glyph
                let host = NSHostingView(rootView: RingButton(checked: true, label: "Done", action: {}).themed(theme, dark: false, increaseContrast: false))
                XCTAssertEqual(host.fittingSize, CGSize(width: 44, height: StageGeometry.rowHeight), "\(tick) \(glyph)")
            }
        }
    }

    func testPipsAndTheUnderlineMeasureWhatTheyDraw() {
        for style in [PillProgressStyle.pips, .underline] {
            var theme = Theme.classic
            theme.dress.pillProgress = style
            Theme.active = theme
            let host = NSHostingView(rootView: PillRing(progress: PillProgress(done: 2, total: 5), dot: .live, size: PanelModel.ringSize)
                .themed(theme, dark: false, increaseContrast: false))
            XCTAssertEqual(host.fittingSize.width, PanelModel.progressWidth, accuracy: 0.5, "\(style)")
        }
    }

    func testShortTagsFitTheirSlotAndSayAsMuchOfTheNameAsFits() {
        var theme = Theme.classic
        theme.dress.projectMarker = .shortTag
        Theme.active = theme
        XCTAssertEqual(ProjectDot.shortTagText("Uni"), "Uni")
        XCTAssertEqual(ProjectDot.shortTagText("Fernhill Early Learning"), "Fernhill", "the first word when the whole name won't fit")
        XCTAssertTrue(ProjectDot.shortTagText("Supercalifragilistic").hasSuffix("\u{2026}"))
        XCTAssertEqual(ProjectDot.slot(.leadingBar), 0, "the leading bar takes no room at the row's end")
    }

    func testTheNowPlayingBarFillsOverEachHour() {
        XCTAssertEqual(NowPlayingBar.fraction(0), 0)
        XCTAssertEqual(NowPlayingBar.fraction(1800), 0.5, accuracy: 0.0001)
        XCTAssertEqual(NowPlayingBar.fraction(3600 + 900), 0.25, accuracy: 0.0001, "and starts again each hour")
    }

    // MARK: Pixels

    static func pixels(_ image: CGImage) -> (Int, Int, [UInt8]) {
        let w = image.width, h = image.height
        var data = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = CGContext(data: &data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return (w, h, data)
    }

    static func inkedPixels(_ image: CGImage) -> Int {
        let (_, _, data) = pixels(image)
        return stride(from: 3, to: data.count, by: 4).filter { data[$0] > 20 }.count
    }

    /// Pixels where any channel differs by more than `threshold` (0: any difference at all).
    static func differingPixels(_ a: CGImage, _ b: CGImage, threshold: Int = 0) -> Int {
        let p = pixels(a), q = pixels(b)
        guard p.0 == q.0, p.1 == q.1 else { return Int.max }
        var n = 0
        for i in stride(from: 0, to: p.2.count, by: 4) {
            let d = max(abs(Int(p.2[i]) - Int(q.2[i])), abs(Int(p.2[i + 1]) - Int(q.2[i + 1])), abs(Int(p.2[i + 2]) - Int(q.2[i + 2])))
            if d > threshold { n += 1 }
        }
        return n
    }

    /// The darkest and lightest luminance of `block`-pixel squares (averaged), inside an inset that keeps clear of the edge and its glow.
    static func luminanceRange(_ image: CGImage, inset: Int, block: Int) -> (min: Double, max: Double) {
        let (w, h, data) = pixels(image)
        var low = 1.0, high = 0.0
        for y0 in stride(from: inset, to: h - inset - block, by: block) {
            for x0 in stride(from: inset, to: w - inset - block, by: block) {
                var r = 0.0, g = 0.0, b = 0.0, n = 0.0
                for y in y0..<(y0 + block) {
                    for x in x0..<(x0 + block) {
                        let i = (y * w + x) * 4
                        guard data[i + 3] > 250 else { continue }
                        r += Double(data[i]); g += Double(data[i + 1]); b += Double(data[i + 2]); n += 1
                    }
                }
                guard n == Double(block * block) else { continue }
                let l = Contrast.luminance(RGBA(r: r / n / 255, g: g / n / 255, b: b / n / 255))
                low = min(low, l)
                high = max(high, l)
            }
        }
        return (low, high)
    }
}
