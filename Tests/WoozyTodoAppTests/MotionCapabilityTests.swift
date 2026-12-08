// Tests step 6's motion capabilities: every new field off by default, every new scenery kind drawing and moving deterministically, the motion gate, completion effects clipped, staged, capped and stopped by Undo, contrast over the moving scenery, motion characters, theme arrivals, parallax and the live surface frame.
import AppKit
import SQLite3
import SwiftUI
import XCTest
@testable import WoozyTodo
@testable import WoozyTodoCore

@MainActor
final class MotionCapabilityTests: XCTestCase {
    private var suites: [String] = []

    override func tearDown() {
        for name in suites { UserDefaults().removePersistentDomain(forName: name) }
        suites = []
        Theme.active = .classic
        PreferenceValues.active = .defaults
        super.tearDown()
    }

    private typealias Px = SceneryCapabilityTests

    // MARK: Defaults

    func testEveryStepSixFieldIsOffByDefaultAndClassicAndGlassUseNone() {
        XCTAssertNil(ThemeEffects.none.motion)
        XCTAssertEqual(ThemeEffects.none.arrival, .crossfade)
        XCTAssertEqual(ThemeEffects.none.pill, .none)
        XCTAssertEqual(PillLife.none.beat, 0)
        XCTAssertEqual(SceneryLayer(.grid(.init(color: .ink(\.rule)))).parallax, 0)
        let stars = SceneryLayer.Starfield(colors: [.same(.white)])
        XCTAssertEqual(stars.twinkleDepth, 0.45)
        XCTAssertEqual(stars.twinkleFlare, 0)
        XCTAssertEqual(SceneryLayer.Blobs(colors: [.same(.white)]).drift, 0.06)
        let effect = CompletionEffect(kind: .sparkle)
        XCTAssertEqual(effect.origin, .tick)
        XCTAssertNil(effect.reach)
        XCTAssertEqual(effect.clip, .none)
        XCTAssertNil(effect.direction)
        XCTAssertNil(effect.gravity)
        XCTAssertNil(effect.then)
        XCTAssertNil(effect.text)
        XCTAssertEqual(effect.effectiveScale, effect.scale)
        XCTAssertFalse(effect.isStaged)
        // Glass and Classic stay on the defaults; the reworked themes opt in to step 6 on purpose.
        for theme in ThemeRegistry.standard.themes where theme.id == "classic" || theme.id == "glass" {
            XCTAssertNil(theme.effects.motion, theme.id)
            XCTAssertEqual(theme.effects.arrival, .crossfade, theme.id)
            XCTAssertEqual(theme.effects.pill, .none, theme.id)
            XCTAssertFalse(theme.scenery.wantsPointer, theme.id)
            for layer in theme.scenery.panel + theme.scenery.pill { XCTAssertNil(layer.ambientIsAnimated, "\(theme.id) uses only step 4 kinds") }
        }
    }

    // MARK: Scenery kinds

    /// One layer of every new kind (and every particle, pattern, caustics, pulse and equaliser style).
    static var everyNewKind: [(String, SceneryLayer)] {
        let white = SceneryColor.same(.white)
        var layers: [(String, SceneryLayer)] = SceneryLayer.Particles.Style.allCases.map {
            ("particles-\($0)", SceneryLayer(.particles(.init(style: $0, count: 30, colors: [white], speed: $0 == .rain ? 300 : 40, maxSize: $0 == .glyphs ? 11 : 3.5))))
        }
        layers += SceneryLayer.Pattern.Style.allCases.map { ("pattern-\($0)", SceneryLayer(.pattern(.init(style: $0, color: white, speed: 20)))) }
        layers += [
            ("shootingStars", SceneryLayer(.shootingStars(.init(every: 0.6, color: white)))),
            ("sheen", SceneryLayer(.sheen(.init(period: 2, sweep: 2)))),
            ("caustics-web", SceneryLayer(.caustics(.init(style: .web, color: white)))),
            ("caustics-rings", SceneryLayer(.caustics(.init(style: .rings, color: white)))),
            ("pulse-glow", SceneryLayer(.pulse(.init(style: .glow, color: white)))),
            ("pulse-vignette", SceneryLayer(.pulse(.init(style: .vignette, color: white)))),
            ("fog", SceneryLayer(.fog(.init(colors: [white], speed: 30)))),
            ("sunburst", SceneryLayer(.sunburst(.init(color: white, speed: 30)))),
            ("crt", SceneryLayer(.crt(.init(flicker: 1, glitchEvery: 0.5, glitchLength: 0.3)))),
            ("lavaLamp", SceneryLayer(.lavaLamp(.init(colors: [white], speed: 0.3)))),
            ("equalizer-bars", SceneryLayer(.equalizer(.init(style: .bars, colors: [white], segments: 8)))),
            ("equalizer-wave", SceneryLayer(.equalizer(.init(style: .wave, colors: [white])))),
            ("edgeChase", SceneryLayer(.edgeChase(.init(colors: [white], speed: 0.5, cornerRadius: 20)))),
        ]
        return layers
    }

    private func draw(_ layers: [SceneryLayer], time: Double, size: CGSize = CGSize(width: 240, height: 200), pointer: CGPoint? = nil) -> CGImage? {
        let ink = Theme.classic.ink(dark: true, increaseContrast: false)
        let view = Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black))
            SceneryPainter.draw(layers, in: CGRect(origin: .zero, size: size), context: context, ink: ink, time: time, pointer: pointer)
        }.frame(width: size.width, height: size.height)
        return ImageRenderer(content: view).cgImage
    }

    func testEveryNewKindIsAnimatedDrawsMovesAndIsDeterministic() throws {
        for (name, layer) in Self.everyNewKind {
            XCTAssertTrue(layer.isAnimated, name)
            XCTAssertGreaterThan(layer.framesPerSecond, 0, name)
            XCTAssertLessThanOrEqual(layer.framesPerSecond, AmbientClock.maxFPS, name)
            // Two moments a little apart (the sheen and shooting stars are mid-flight at both).
            let a = try XCTUnwrap(draw([layer], time: 0.7))
            let again = try XCTUnwrap(draw([layer], time: 0.7))
            let b = try XCTUnwrap(draw([layer], time: 1.25))
            let blank = try XCTUnwrap(draw([], time: 0.7))
            XCTAssertGreaterThan(Px.differingPixels(a, blank), 40, "\(name) draws something")
            XCTAssertEqual(Px.differingPixels(a, again), 0, "\(name) is the same at the same moment")
            XCTAssertGreaterThan(Px.differingPixels(a, b, threshold: 8), 30, "\(name) moves visibly between frames")
        }
    }

    func testANewKindAtRestIsStill() {
        XCTAssertFalse(SceneryLayer(.particles(.init(style: .snow, colors: [.same(.white)], speed: 0, drift: 0))).isAnimated)
        XCTAssertFalse(SceneryLayer(.pattern(.init(style: .grid, color: .same(.white), speed: 0))).isAnimated)
        XCTAssertFalse(SceneryLayer(.sheen(.init(period: 0))).isAnimated)
        XCTAssertFalse(SceneryLayer(.pulse(.init(color: .same(.white), low: 0.3, high: 0.3))).isAnimated)
        XCTAssertFalse(SceneryLayer(.crt(.init(flicker: 0, glitchEvery: 0))).isAnimated)
    }

    func testDeeperTwinkleAndBlobDriftMoveMoreThanStepFoursDefaults() throws {
        func stars(depth: Double) -> SceneryLayer {
            SceneryLayer(.starfield(.init(count: 80, colors: [.same(.white)], minSize: 1.5, maxSize: 2.5, twinkle: 1, twinkleSpeed: 0.5, twinkleDepth: depth)))
        }
        let gentle = Px.differingPixels(try XCTUnwrap(draw([stars(depth: 0.45)], time: 0)), try XCTUnwrap(draw([stars(depth: 0.45)], time: 0.6)), threshold: 30)
        let deep = Px.differingPixels(try XCTUnwrap(draw([stars(depth: 1)], time: 0)), try XCTUnwrap(draw([stars(depth: 1)], time: 0.6)), threshold: 30)
        XCTAssertGreaterThan(deep, gentle * 2, "a deep twinkle reads where step 4's barely shows (\(gentle) vs \(deep))")
        func blobs(_ drift: CGFloat) -> SceneryLayer { SceneryLayer(.blobs(.init(colors: [.same(.white)], speed: 0.2, drift: drift))) }
        let small = Px.differingPixels(try XCTUnwrap(draw([blobs(0.06)], time: 0)), try XCTUnwrap(draw([blobs(0.06)], time: 1)), threshold: 10)
        let large = Px.differingPixels(try XCTUnwrap(draw([blobs(0.25)], time: 0)), try XCTUnwrap(draw([blobs(0.25)], time: 1)), threshold: 10)
        XCTAssertGreaterThan(large, small)
    }

    // MARK: Parallax and the live frame

    func testParallaxShiftsOnlyLayersThatAskAndOnlyWithAPointer() throws {
        let bounds = CGRect(x: 0, y: 0, width: 200, height: 100)
        let shift = SceneryPainter.parallaxShift(pointer: CGPoint(x: 200, y: 50), bounds: bounds, amount: 10)
        XCTAssertEqual(shift.width, -10, accuracy: 0.001, "pointer at the trailing edge: the layer moves the other way, by its full amount")
        XCTAssertEqual(shift.height, 0, accuracy: 0.001)
        XCTAssertEqual(SceneryPainter.parallaxShift(pointer: CGPoint(x: 900, y: -900), bounds: bounds, amount: 10).width, -10, accuracy: 0.001, "clamped")
        let dots = SceneryLayer.Kind.dotGrid(spacing: 12, size: 2, color: .same(.white))
        let moving = SceneryLayer(dots, parallax: 8)
        let fixed = SceneryLayer(dots)
        let corner = CGPoint(x: 0, y: 0)
        XCTAssertGreaterThan(Px.differingPixels(try XCTUnwrap(draw([moving], time: 0)), try XCTUnwrap(draw([moving], time: 0, pointer: corner))), 50)
        XCTAssertEqual(Px.differingPixels(try XCTUnwrap(draw([fixed], time: 0)), try XCTUnwrap(draw([fixed], time: 0, pointer: corner))), 0)
        XCTAssertTrue(Theme.demoMeteor.scenery.wantsPointer)
    }

    func testSceneryDrawsInsideTheSurfacesOwnFrameOnTheStage() throws {
        // The live stage is bigger than the surface: the layers land in the surface's rect, as in stills.
        let frame = CGRect(x: 100, y: 300, width: 200, height: 44)
        let layers = [SceneryLayer(.linearGradient(stops: [SceneryStop(.same(.white), 0), SceneryStop(.same(.white), 1)], angle: 0))]
        let view = SceneryView(layers: layers, frame: frame)
            .frame(width: 400, height: 640)
            .environment(\.ink, Theme.classic.ink(dark: true, increaseContrast: false))
        let image = try XCTUnwrap(ImageRenderer(content: view).cgImage)
        let (w, _, data) = Px.pixels(image)
        func alpha(_ x: Int, _ y: Int) -> UInt8 { data[(y * w + x) * 4 + 3] }
        XCTAssertGreaterThan(alpha(200, 320), 200, "inside the surface")
        XCTAssertEqual(alpha(50, 50), 0, "outside it, untouched")
        XCTAssertEqual(alpha(200, 400), 0)
    }

    // MARK: Motion gate

    func testTheGateHoldsEveryNewKindStillAndStopsMotionStyles() throws {
        // A still is drawn at stillTime whatever the clock says, and identically every time.
        var theme = Theme.demoRain
        theme.scenery.pill = []
        let still = AmbientState(running: false, stillTime: 0, effects: true)
        func surface(_ ambient: AmbientState) -> CGImage? {
            Theme.active = theme
            return ImageRenderer(content: SurfaceBackground(form: .panel, isKey: false, radius: theme.shape.panelRadius)
                .frame(width: 400, height: 500).environment(\.isSnapshot, true).environment(\.ambient, ambient)
                .themed(theme, dark: true, increaseContrast: false)).cgImage
        }
        let first = try XCTUnwrap(surface(still))
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(Px.differingPixels(first, try XCTUnwrap(surface(still))), 0, "held still: the same frame")
        // Motion styles: off under Reduce Motion, with the preference off, and for a theme without one.
        let was = Motion.reduce
        defer { Motion.reduce = was }
        Theme.active = .demoForge
        Motion.reduce = false
        XCTAssertNotNil(Motion.style)
        Motion.reduce = true
        XCTAssertNil(Motion.style, "Reduce Motion")
        Motion.reduce = false
        PreferenceValues.active.themeAnimations = false
        XCTAssertNil(Motion.style, "Theme animations off")
        PreferenceValues.active = .defaults
        Theme.active = .classic
        XCTAssertNil(Motion.style, "a theme without one")
    }

    /// Every modifier, attached in a theme without a motion style (and in a still), draws exactly what the bare view draws.
    func testTheModifiersAreInvisibleWithoutAStyle() throws {
        for theme in [Theme.classic, .aurora, .demoForge] {
            let ink = theme.ink(dark: true, increaseContrast: false)
            let bare = MotionHarness.row("Book the venue", theme: theme, ink: ink)
            let dressed = MotionHarness.row("Book the venue", theme: theme, ink: ink)
                .themeRowEntrance(index: 2, presented: true)
                .themeHover(isHovered: false)
                .themeTickDone(false)
                .themeCountChange(value: 3)
                .themeLiveBeat(since: Date(), active: true)
            func render(_ view: some View) -> CGImage? {
                ImageRenderer(content: view.environment(\.isSnapshot, true).environment(\.ambient, AmbientState(running: false, effects: true))
                    .themed(theme, dark: true, increaseContrast: false)).cgImage
            }
            XCTAssertEqual(Px.differingPixels(try XCTUnwrap(render(bare)), try XCTUnwrap(render(dressed))), 0, theme.id)
            let pressed = Button {} label: { bare }.buttonStyle(ThemeTickPressStyle())
            XCTAssertEqual(Px.differingPixels(try XCTUnwrap(render(bare)), try XCTUnwrap(render(pressed))), 0, "\(theme.id) press style at rest")
        }
        XCTAssertEqual(ScriptedPose.local(3), 1, "at rest a one-shot shows its end")
        XCTAssertEqual(ScriptedPose.local(3.25), 0.25, accuracy: 1e-9)
    }

    // MARK: Motion characters

    func testEveryCharacterArrivesFromHiddenToExactlyInPlaceAndTheyAreDistinct() {
        var arrivals: [MotionScript] = []
        for character in MotionCharacter.allCases {
            let arrival = character.arrival
            XCTAssertNotEqual(arrival.pose(at: 0), .identity, "\(character) starts hidden")
            XCTAssertEqual(arrival.pose(at: arrival.duration + 0.01), .identity, "\(character) ends exactly in place")
            XCTAssertEqual(character.departure.pose(at: 0), .identity, "\(character) leaves from in place")
            XCTAssertLessThan(character.departure.end.opacity + character.departure.end.reveal, 1.01, "\(character) is gone at the end of leaving")
            XCTAssertEqual(character.done.end, .identity, "\(character) done pop comes back to rest")
            XCTAssertEqual(character.arrival.pose(at: 0.123), character.arrival.pose(at: 0.123), "deterministic")
            XCTAssertLessThanOrEqual(arrival.duration, 1, "\(character) entrance under a second")
            for response in HoverResponse.allCases {
                XCTAssertEqual(character.hoverOut(response).end, .identity, "\(character) \(response) hover returns to rest")
            }
            XCTAssertFalse(arrivals.contains(arrival), "\(character) has its own entrance")
            arrivals.append(arrival)
        }
        // Their characters, measured.
        let springy = MotionCharacter.springy.arrival
        let peak = stride(from: 0.0, to: springy.duration, by: 0.01).map { springy.pose(at: $0).scale }.max() ?? 1
        XCTAssertGreaterThan(peak, 1.05, "springy overshoots")
        let mechanical = MotionCharacter.mechanical.arrival
        let positions = Set(stride(from: 0.0, to: mechanical.duration, by: 0.005).map { mechanical.pose(at: $0).dx })
        XCTAssertLessThanOrEqual(positions.count, 5, "mechanical moves in a few hard steps, not smoothly")
        let glitch = MotionCharacter.glitch.arrival
        XCTAssertLessThan(glitch.pose(at: 0.04).dx, 0, "glitch jumps to the other side")
        XCTAssertGreaterThan(glitch.pose(at: 0.07).dx, 0, "and back")
        XCTAssertLessThan(glitch.duration, 0.2, "and is true within a few frames")
        let typed = MotionCharacter.typewriter.arrival
        XCTAssertEqual(typed.pose(at: 0).reveal, 0)
        XCTAssertEqual(Set(stride(from: 0.0, to: typed.duration, by: 0.002).map { typed.pose(at: $0).reveal }).count, 10, "typed on in ten steps")
        let floaty = MotionCharacter.floaty.arrival
        XCTAssertGreaterThan(floaty.pose(at: 0.3).blur, 0, "floaty comes out of a blur")
        XCTAssertGreaterThan(floaty.duration, MotionCharacter.snappy.arrival.duration * 2)
        // The stagger staggers.
        let third = MotionCharacter.typewriter.entrance(index: 2, stagger: 0.08)
        XCTAssertEqual(third.pose(at: 0.15).reveal, 0, "the third row waits its turn")
        XCTAssertEqual(MotionCharacter.instant.entrance(index: 5, stagger: MotionCharacter.instant.defaultStagger).duration, MotionCharacter.instant.arrival.duration)
        // Intensity scales distances, never timing.
        let strong = MotionCharacter.bouncy.arrival.scaled(1.5)
        XCTAssertEqual(strong.duration, MotionCharacter.bouncy.arrival.duration)
        XCTAssertEqual(strong.start.dy, MotionCharacter.bouncy.arrival.start.dy * 1.5, accuracy: 0.001)
    }

    func testTheRowTransitionFallsBackToTodaysWithoutAStyle() {
        Theme.active = .classic
        XCTAssertNil(Motion.style)
        // No style: exactly the step 1 transition (same type, built the same way).
        XCTAssertEqual(String(describing: AnyTransition.themeRow(delay: 0.1)), String(describing: AnyTransition.listRow(delay: 0.1)))
        Theme.active = .demoMatrix
        let was = Motion.reduce
        defer { Motion.reduce = was }
        Motion.reduce = false
        XCTAssertNotEqual(String(describing: AnyTransition.themeRow(delay: 0.1)), String(describing: AnyTransition.listRow(delay: 0.1)))
    }

    func testTheLiveBeatPeaksOnEachSecondOfTheTimer() {
        XCTAssertEqual(ThemeLiveBeatProbe.level(0), 1, accuracy: 1e-9)
        XCTAssertEqual(ThemeLiveBeatProbe.level(3), 1, accuracy: 1e-9, "on every whole second")
        XCTAssertLessThan(ThemeLiveBeatProbe.level(3.5), 0.1)
        XCTAssertGreaterThan(ThemeLiveBeatProbe.level(3.05), ThemeLiveBeatProbe.level(3.3))
    }

    // MARK: Completion effects

    private static let tick = CGRect(x: 20, y: 52, width: 18, height: 18)
    private static let title = CGRect(x: 54, y: 51, width: 160, height: 20)
    private static let rowRect = CGRect(x: 0, y: 44, width: 300, height: 34)
    private static let panel = CGRect(x: 0, y: 0, width: 300, height: 260)

    static var everyEffectKind: [CompletionEffect.Kind] {
        CompletionEffect.ConfettiPiece.allCases.map { .confetti($0) } + [.sparkle, .ripple, .glowPulse, .pixelDissolve, .handStrike,
                                                                         .fireworks, .inkStrike, .stamp, .shockwave, .shatter, .scorePop, .neonFlicker,
                                                                         .paperTear, .flash, .wave]
    }

    private func effectImage(_ effect: CompletionEffect, t: Double, size: CGSize = CGSize(width: 340, height: 300)) -> CGImage? {
        let ink = Theme.classic.ink(dark: false, increaseContrast: false)
        let frames = EffectFrames(tick: Self.tick, title: Self.title, row: Self.rowRect, group: nil, panel: Self.panel)
        let view = Canvas { context, _ in
            CompletionPainter.draw(effect, t: t, frames: frames, seed: 7, ink: ink, context: context)
        }.frame(width: size.width, height: size.height)
        return ImageRenderer(content: view).cgImage
    }

    /// Pixels with any ink outside `rect` (the image is at 1x, in points).
    private func inkOutside(_ image: CGImage, _ rect: CGRect) -> Int {
        let (w, h, data) = Px.pixels(image)
        var count = 0
        for y in 0..<h {
            for x in 0..<w where !rect.insetBy(dx: -1, dy: -1).contains(CGPoint(x: CGFloat(x) + 0.5, y: CGFloat(y) + 0.5)) {
                if data[(y * w + x) * 4 + 3] > 0 { count += 1 }
            }
        }
        return count
    }

    func testEveryEffectKindDrawsAndRespectsItsClip() throws {
        for kind in Self.everyEffectKind {
            for clip in [CompletionEffect.Clip.row, .panel] {
                let effect = CompletionEffect(kind: kind, duration: 1, count: 30, scale: 1.6, clip: clip)
                var drew = 0
                for t in [0.15, 0.35, 0.6] {
                    let image = try XCTUnwrap(effectImage(effect, t: t))
                    drew = max(drew, Px.inkedPixels(image))
                    let bounds = kind == .flash ? Self.panel : (clip == .row ? Self.rowRect : Self.panel)
                    XCTAssertEqual(inkOutside(image, bounds), 0, "\(kind) clipped to \(clip) at \(t): nothing outside")
                }
                XCTAssertGreaterThan(drew, 10, "\(kind) draws")
            }
            // Over: nothing at all.
            XCTAssertEqual(Px.inkedPixels(try XCTUnwrap(effectImage(CompletionEffect(kind: kind), t: 1))), 0, "\(kind) ends")
        }
    }

    func testTheRowClipKeepsAPixelDissolveOutOfItsNeighbours() throws {
        // The critics' complaint: Arcade's dissolve flooded the rows above and below. Unclipped it does; clipped to the row it can't.
        let loose = CompletionEffect(kind: .pixelDissolve, scale: 2)
        let kept = CompletionEffect(kind: .pixelDissolve, scale: 2, clip: .row)
        XCTAssertGreaterThan(inkOutside(try XCTUnwrap(effectImage(loose, t: 0.5)), Self.rowRect), 0)
        XCTAssertEqual(inkOutside(try XCTUnwrap(effectImage(kept, t: 0.5)), Self.rowRect), 0)
    }

    func testReachDirectionAndGravityShapeTheEffect() throws {
        let near = CompletionEffect(kind: .confetti(.square), reach: 30)
        let far = CompletionEffect(kind: .confetti(.square), reach: 120)
        XCTAssertEqual(far.effectiveScale, 1.5, accuracy: 0.001)
        XCTAssertGreaterThan(inkOutside(try XCTUnwrap(effectImage(far, t: 0.5)), Self.tick.insetBy(dx: -40, dy: -40)),
                             inkOutside(try XCTUnwrap(effectImage(near, t: 0.5)), Self.tick.insetBy(dx: -40, dy: -40)))
        // Aimed down with no gravity, most of it lands below the tick; thrown up (step 4's), most of it above.
        let above = CGRect(x: 0, y: Self.tick.midY, width: 340, height: 300)
        let down = try XCTUnwrap(effectImage(CompletionEffect(kind: .confetti(.circle), count: 30, direction: 90, gravity: 0), t: 0.6))
        let up = try XCTUnwrap(effectImage(CompletionEffect(kind: .confetti(.circle), count: 30), t: 0.6))
        XCTAssertLessThan(inkOutside(down, above) * 2, inkOutside(up, above), "aimed down: far less ink above the tick")
        // Step 4's numbers are untouched when nothing is set.
        let plain = try XCTUnwrap(effectImage(CompletionEffect(kind: .confetti(.star)), t: 0.4))
        let explicit = try XCTUnwrap(effectImage(CompletionEffect(kind: .confetti(.star), direction: -90, gravity: 70), t: 0.4))
        XCTAssertEqual(Px.differingPixels(plain, explicit), 0, "the defaults are step 4's throw")
    }

    func testStagedEffectsPlayBothStagesAndNeverRunPastTheCap() throws {
        let staged = CompletionEffect(kind: .fireworks, duration: 0.6, then: .init(kind: .scorePop, delay: 0.5, duration: 0.8))
        XCTAssertEqual(staged.clampedDuration, 1.3, accuracy: 0.0001)
        for kind in Self.everyEffectKind {
            let long = CompletionEffect(kind: kind, duration: 9, then: .init(kind: .wave, delay: 2, duration: 9))
            XCTAssertLessThanOrEqual(long.clampedDuration, CompletionEffect.stagedMaxDuration, "\(kind)")
            XCTAssertLessThanOrEqual(CompletionEffect(kind: kind, duration: 9).clampedDuration, kind.isStepSix ? 1.4 : 0.9, "\(kind)")
        }
        // Early: only the first stage; late: only the second.
        let early = try XCTUnwrap(effectImage(staged, t: 0.1 / 1.3))
        let firstAlone = try XCTUnwrap(effectImage(CompletionEffect(kind: .fireworks, duration: 0.6), t: 0.1 / 0.6))
        XCTAssertEqual(Px.differingPixels(early, firstAlone), 0, "before its delay the second stage draws nothing")
        let late = try XCTUnwrap(effectImage(staged, t: 1.0 / 1.3))
        XCTAssertGreaterThan(Px.inkedPixels(late), 10, "the second stage plays after the first has ended")
    }

    // MARK: Live completion path

    private func database() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-motion-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("woozy.db")
        try AppTestDB.copy(to: url)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE, nil), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, """
        DELETE FROM task_dependencies; DELETE FROM task_logs; DELETE FROM tasks; DELETE FROM automation_intake;
        INSERT INTO tasks (id, title, status, priority, section, context) VALUES
          (1, 'Jury', 'todo', 'high', 'today', 't'), (2, 'Essay', 'todo', 'high', 'today', 't');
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

    func testAStagedEffectLivesItsWholeLengthStopsOnUndoAndPlaysNothingWhenMotionIsOff() async throws {
        let was = Motion.reduce
        defer { Motion.reduce = was }
        Motion.reduce = false
        Theme.active = .demoDesk
        let url = try database()
        var model = await liveModel(url)
        model.complete(try XCTUnwrap(model.content.today.first { $0.id == 1 }))
        XCTAssertNotNil(model.completionBursts[.today(1)])
        try await Task.sleep(for: .milliseconds(1000))
        XCTAssertNotNil(model.completionBursts[.today(1)], "a staged effect still plays past 0.9 s")
        try await Task.sleep(for: .milliseconds(Int(CompletionEffect.stagedMaxDuration * 1000) - 1000 + 300))
        XCTAssertNil(model.completionBursts[.today(1)], "and is gone by 1.4 s")
        model.complete(try XCTUnwrap(model.content.today.first { $0.id == 2 }))
        XCTAssertNotNil(model.completionBursts[.today(2)])
        model.undo(.today(2))
        XCTAssertNil(model.completionBursts[.today(2)], "Undo stops it at once")

        Motion.reduce = true
        model = await liveModel(url)
        XCTAssertFalse(model.completionEffectsAllowed, "Reduce Motion: nothing")
        Motion.reduce = false
        model = await liveModel(url)
        model.settings.update { $0.themeAnimations = false }
        XCTAssertFalse(model.completionEffectsAllowed, "theme animations off: nothing")
    }

    // MARK: Contrast over moving scenery

    func testEveryDemoKeepsItsWordsReadableOverItsSceneryAtEveryMoment() throws {
        for theme in Theme.motionDemos {
            XCTAssertFalse(theme.scenery.extremes.isEmpty, theme.id)
            let dark = theme.appearance.isDark(system: true)
            XCTAssertGreaterThanOrEqual(theme.worstContrast(\.primary, dark: dark, increaseContrast: false), 4.5, theme.id)
            XCTAssertGreaterThanOrEqual(theme.worstContrast(\.secondary, dark: dark, increaseContrast: false), 4.5, "\(theme.id) secondary")
            var underWords = theme
            underWords.scenery.panel.removeAll(where: \.clearOfWords)
            let grounds = theme.guaranteedGrounds(dark: dark, increaseContrast: false).map(Contrast.luminance)
            let low = grounds.min() ?? 0, high = grounds.max() ?? 1
            // The extremes rule holds at every moment, not just the still at 0.
            for time in [0.0, 0.4, 1.1, 2.3, 3.7] {
                Theme.active = underWords
                let view = SurfaceBackground(form: .panel, isKey: false, radius: theme.shape.panelRadius)
                    .frame(width: StageGeometry.panelWidth, height: 640).padding(10)
                    .environment(\.isSnapshot, true).environment(\.ambient, AmbientState(running: false, stillTime: time, effects: true))
                    .themed(underWords, dark: dark, increaseContrast: false)
                let image = try XCTUnwrap(ImageRenderer(content: view).cgImage)
                let range = Px.luminanceRange(image, inset: 18, block: 8)
                print("motion scenery range \(theme.id) t \(time): drawn \(range), declared \(low)...\(high)")
                XCTAssertGreaterThanOrEqual(range.min, low - 0.02, "\(theme.id) t \(time): drawn darker (\(range.min)) than declared (\(low))")
                XCTAssertLessThanOrEqual(range.max, high + 0.02, "\(theme.id) t \(time): drawn lighter (\(range.max)) than declared (\(high))")
            }
        }
    }

    // MARK: Theme arrival

    func testArrivalMasksCoverAllThenNothing() throws {
        let frame = CGRect(x: 10, y: 10, width: 200, height: 120)
        func covered(_ style: ThemeArrivalStyle, _ p: Double) throws -> Int {
            let view = Canvas { context, _ in ArrivalMask.draw(style, progress: p, frame: frame, anchor: .topLeading, context: context) }
                .frame(width: 220, height: 140)
            return Px.inkedPixels(try XCTUnwrap(ImageRenderer(content: view).cgImage))
        }
        for style in [ThemeArrivalStyle.wipe(degrees: 0), .wipe(degrees: 90), .iris, .pixelate(cell: 12), .flip] {
            let start = try covered(style, 0), middle = try covered(style, 0.5), end = try covered(style, 1)
            XCTAssertGreaterThan(start, 200 * 120 - 50, "\(style) covers the whole surface at the switch")
            XCTAssertLessThan(middle, start, "\(style) uncovers as it goes")
            XCTAssertGreaterThan(middle, 0, "\(style) is part way at half")
            XCTAssertEqual(end, 0, "\(style) leaves nothing at the end")
            XCTAssertGreaterThan(style.duration, 0.3)
            XCTAssertLessThanOrEqual(style.duration, 0.6)
        }
    }

    func testASwitchPlaysTheArrivalOnlyWhenMotionIsAllowed() async throws {
        let was = Motion.reduce
        defer { Motion.reduce = was }
        Motion.reduce = false
        let registry = ThemeRegistry(themes: [.classic, .demoForge, .aurora], defaultID: Theme.classic.id)
        let defaults = UserDefaults(suiteName: "woozy-todo.motion-tests.\(UUID().uuidString)")!
        let store = ThemeStore(defaults: defaults, registry: registry)
        XCTAssertNil(store.arrival)
        store.themeID = Theme.demoForge.id
        XCTAssertEqual(store.arrival?.style, .iris, "a theme with an arrival plays it")
        XCTAssertEqual(store.arrival?.from.id, Theme.classic.id, "over the theme it replaces")
        try await Task.sleep(for: .milliseconds(Int(ThemeArrivalStyle.iris.duration * 1000) + 200))
        XCTAssertNil(store.arrival, "and is gone when it has played")
        store.themeID = Theme.aurora.id
        XCTAssertNil(store.arrival, "a crossfade theme arrives the old way")
        store.themeID = Theme.classic.id
        Motion.reduce = true
        store.themeID = Theme.demoForge.id
        XCTAssertNil(store.arrival, "Reduce Motion: the crossfade only")
        Motion.reduce = false
        store.themeID = Theme.classic.id
        store.preferences.update { $0.themeAnimations = false }
        store.themeID = Theme.demoForge.id
        XCTAssertNil(store.arrival, "theme animations off: the crossfade only")
        store.textSize = .large
        XCTAssertNil(store.arrival, "a text size change is the same theme")
    }
}

/// The beat's curve, for the test (the modifier itself is private).
enum ThemeLiveBeatProbe {
    static func level(_ elapsed: Double) -> Double { exp(-(elapsed - floor(elapsed)) * 5) }
}
