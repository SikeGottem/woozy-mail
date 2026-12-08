// Seven throwaway demonstration themes built only from step 6's motion capabilities (rain, forge, matrix, garden, meteor, arcade, desk), never registered, and the tests that render their frame sequences and time their animated frames (WOOZY_MOTION_DEMO=<folder>).
import AppKit
import SwiftUI
import XCTest
@testable import WoozyTodo
@testable import WoozyTodoCore

extension Theme {
    private static func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r / 255, green: g / 255, blue: b / 255) }

    /// A complete ink from a few colours, for the demos.
    private static func demoInk(dark: Bool, ic: Bool, surface: Color, primary: Color, secondary: Color, accent: Color) -> Ink {
        Ink(isDark: dark, increaseContrast: ic,
            primary: ic ? (dark ? .white : .black) : primary,
            secondary: ic ? (dark ? rgb(226, 230, 240) : rgb(40, 40, 46)) : secondary,
            accent: accent,
            amber: dark ? rgb(255, 204, 110) : rgb(160, 98, 0),
            red: dark ? rgb(255, 140, 150) : rgb(186, 30, 40),
            green: dark ? rgb(120, 236, 160) : rgb(22, 128, 60),
            surface: surface, rim: accent.opacity(ic ? 0.85 : 0.3), wash: primary.opacity(0.06), cursorFill: accent.opacity(0.16),
            rule: primary.opacity(ic ? 0.6 : 0.16), buttonFill: primary.opacity(ic ? 0.2 : 0.09), onAccent: surface, dropFill: accent.opacity(0.18),
            attentionFill: accent.opacity(0.1), ringTrack: secondary.opacity(0.3), shadow: .black,
            projectDots: [rgb(120, 170, 255), rgb(170, 140, 255), rgb(90, 200, 220), rgb(146, 156, 255), rgb(150, 168, 190), rgb(186, 170, 220)])
    }

    /// A demo on another theme's type, shape and dress, with its own palette.
    private static func demo(_ id: String, _ name: String, base: Theme, dark: Bool, surface: Color, primary: Color, secondary: Color, accent: Color) -> Theme {
        let inks = (demoInk(dark: dark, ic: false, surface: surface, primary: primary, secondary: secondary, accent: accent),
                    demoInk(dark: dark, ic: true, surface: surface, primary: primary, secondary: secondary, accent: accent))
        var theme = Theme(id: id, name: name, appearance: dark ? .alwaysDark : .alwaysLight,
                          palette: ThemePalette(light: inks.0, dark: inks.0, lightContrast: inks.1, darkContrast: inks.1),
                          type: base.type, shape: base.shape, surface: base.surface, dress: base.dress, motion: base.motion, glyphs: base.glyphs)
        theme.layout = base.layout
        theme.surface.kind = .opaque
        return theme
    }

    /// Rain on a window at night: slanted rain, fog drifting, ripples along the foot, a breathing vignette; rows float in; a wave runs
    /// down the list when a task is done, then rings; it arrives by a wipe from the top.
    static let demoRain: Theme = {
        let night = rgb(10, 14, 24)
        var t = demo("demo-s6-rain", "Rain (demo)", base: .aurora, dark: true, surface: night, primary: rgb(236, 242, 250), secondary: rgb(168, 186, 208),
                     accent: rgb(150, 200, 255))
        t.scenery = ThemeScenery(
            panel: [
                SceneryLayer(.linearGradient(stops: [SceneryStop(.same(rgb(14, 20, 34)), 0), SceneryStop(.same(night), 1)], angle: 90)),
                SceneryLayer(.fog(.init(colors: [.same(rgb(80, 100, 132))], bands: 3, puffs: 6, speed: 14, centerY: 0.4, spread: 0.7, thickness: 0.14,
                                        intensity: 0.8)), opacity: 0.55),
                SceneryLayer(.particles(.init(style: .rain, count: 70, colors: [.same(rgb(170, 200, 235))], speed: 340, direction: 102, drift: 0,
                                              minSize: 1.1, maxSize: 2.3, intensity: 0.9)), opacity: 0.6),
                SceneryLayer(.caustics(.init(style: .rings, color: .same(rgb(150, 190, 235)), scale: 30, speed: 0.55, lineWidth: 1, intensity: 1.1)),
                             opacity: 0.8, region: .bottomBand(70)),
                SceneryLayer(.pulse(.init(style: .vignette, color: .same(.black), period: 5, low: 0.25, high: 0.6))),
            ],
            pill: [
                SceneryLayer(.particles(.init(style: .rain, count: 16, colors: [.same(rgb(170, 200, 235))], speed: 260, direction: 102, drift: 0,
                                              minSize: 1, maxSize: 2)), opacity: 0.6),
                SceneryLayer(.sheen(.init(color: .same(.white), period: 4, sweep: 1.2, width: 0.35, angle: 18, intensity: 0.9))),
            ],
            scrim: SceneryScrim(.same(night), opacity: 0.12),
            extremes: [.same(rgb(4, 6, 11)), .same(rgb(48, 62, 84))])
        t.effects = ThemeEffects(completion: CompletionEffect(kind: .wave, colors: [.same(rgb(150, 200, 255)), .same(.white)], duration: 0.9, clip: .panel,
                                                              then: .init(kind: .ripple, delay: 0.25, duration: 0.7)),
                                 motion: ThemeMotionStyle(.floaty), arrival: .wipe(degrees: 90), pill: PillLife(beat: 0.7))
        return t
    }()

    /// A forge: embers rising, slow rays from the foot, lava blobs merging below the list, a warm glow breathing; rows spring in; the tick
    /// throws fireworks then a "+1"; it arrives through an iris from the pill's corner; lights chase round the pill.
    static let demoForge: Theme = {
        let coal = rgb(20, 10, 8)
        let flame = rgb(255, 140, 60)
        var t = demo("demo-s6-forge", "Forge (demo)", base: .claude, dark: true, surface: coal, primary: rgb(252, 240, 228), secondary: rgb(214, 182, 160),
                     accent: flame)
        t.scenery = ThemeScenery(
            panel: [
                SceneryLayer(.sunburst(.init(color: .same(rgb(150, 60, 20)), rays: 16, center: UnitPoint(x: 0.5, y: 1.15), spread: 0.45, speed: 5,
                                             reach: 1.1, intensity: 0.9)), opacity: 0.5),
                SceneryLayer(.lavaLamp(.init(count: 6, colors: [.same(rgb(150, 50, 20)), .same(rgb(120, 40, 60))], minRadius: 0.08, maxRadius: 0.15,
                                             speed: 0.08, travel: 0.4, softness: 9, intensity: 0.75)), region: .bottomBand(110)),
                SceneryLayer(.pulse(.init(style: .glow, color: .same(rgb(200, 80, 20)), center: UnitPoint(x: 0.5, y: 1), radius: 0.7, period: 3.5,
                                          low: 0.08, high: 0.32))),
                SceneryLayer(.particles(.init(style: .embers, count: 36, colors: [.same(flame), .same(rgb(255, 200, 90))], speed: 34, direction: -95,
                                              drift: 10, minSize: 1.2, maxSize: 2.6)), opacity: 0.9),
            ],
            pill: [
                SceneryLayer(.particles(.init(style: .embers, count: 10, colors: [.same(flame)], speed: 18, direction: -90, drift: 6, minSize: 1,
                                              maxSize: 2))),
                SceneryLayer(.edgeChase(.init(colors: [.same(flame), .same(rgb(255, 220, 120))], lights: 2, length: 0.14, speed: 0.25, width: 1.6))),
            ],
            scrim: SceneryScrim(.same(coal), opacity: 0.2),
            extremes: [.same(coal), .same(rgb(128, 66, 42))])
        t.effects = ThemeEffects(completion: CompletionEffect(kind: .fireworks, colors: [.same(flame), .same(rgb(255, 220, 120)), .same(.white)], duration: 0.9,
                                                              count: 26, clip: .panel, then: .init(kind: .scorePop, delay: 0.35, duration: 0.9)),
                                 motion: ThemeMotionStyle(.springy), arrival: .iris, pill: PillLife(beat: 0.9, beatColor: .same(flame)))
        return t
    }()

    /// A green terminal: glyph rain, a tube's flicker and glitches, a drifting grid, an LED equaliser along the foot; rows glitch in; a
    /// neon tube flickers out round the title, then the row shatters inside its own bounds; it arrives in pixels.
    static let demoMatrix: Theme = {
        let black = rgb(2, 8, 4)
        let phosphor = rgb(80, 255, 140)
        var t = demo("demo-s6-matrix", "Matrix (demo)", base: .terminal, dark: true, surface: black, primary: rgb(210, 255, 222), secondary: rgb(130, 214, 156),
                     accent: phosphor)
        t.scenery = ThemeScenery(
            panel: [
                SceneryLayer(.pattern(.init(style: .grid, color: .same(phosphor), spacing: 22, lineWidth: 0.5, angle: 0, speed: 8)), opacity: 0.08),
                SceneryLayer(.particles(.init(style: .glyphs, count: 16, colors: [.same(rgb(40, 150, 70)), .same(rgb(170, 255, 190))], speed: 80,
                                              direction: 90, maxSize: 11)), opacity: 0.45),
                SceneryLayer(.equalizer(.init(style: .bars, colors: [.same(rgb(40, 200, 90)), .same(rgb(200, 255, 120))], bars: 28, gap: 2, height: 0.9,
                                              speed: 1.2, segments: 8)), opacity: 0.45, region: .bottomBand(34)),
                SceneryLayer(.crt(.init(flicker: 0.6, glitchEvery: 3, glitchLength: 0.22, veil: .same(phosphor), intensity: 1))),
            ],
            pill: [
                SceneryLayer(.crt(.init(flicker: 0.5, glitchEvery: 4))),
                SceneryLayer(.sheen(.init(color: .same(phosphor), period: 5, sweep: 1, width: 0.25, angle: 0, intensity: 0.7))),
            ],
            scrim: nil,
            extremes: [.same(black), .same(rgb(42, 86, 54))])
        t.effects = ThemeEffects(completion: CompletionEffect(kind: .neonFlicker, colors: [.same(phosphor)], duration: 0.55, clip: .row,
                                                              then: .init(kind: .shatter, delay: 0.5, duration: 0.85)),
                                 motion: ThemeMotionStyle(.glitch), arrival: .pixelate(cell: 14))
        return t
    }()

    /// A garden pond by day: petals and leaves drifting down, bubbles rising, water light on the heading, a gloss sweeping the panel;
    /// rows bounce in; the tick strikes the title in ink.
    static let demoGarden: Theme = {
        let paper = rgb(246, 248, 240)
        var t = demo("demo-s6-garden", "Garden (demo)", base: .paper, dark: false, surface: paper, primary: rgb(28, 40, 30), secondary: rgb(70, 86, 72),
                     accent: rgb(40, 120, 80))
        t.scenery = ThemeScenery(
            panel: [
                SceneryLayer(.caustics(.init(style: .web, color: .same(rgb(120, 190, 200)), scale: 44, speed: 0.2, lineWidth: 1.2, intensity: 1.1)),
                             opacity: 0.6, region: .topBand(90)),
                SceneryLayer(.particles(.init(style: .petals, count: 28, colors: [.same(rgb(240, 160, 180)), .same(rgb(250, 200, 210))], speed: 22,
                                              direction: 80, drift: 14, minSize: 3, maxSize: 5)), opacity: 0.85),
                SceneryLayer(.particles(.init(style: .leaves, count: 12, seed: 4, colors: [.same(rgb(120, 170, 90))], speed: 18, direction: 95, drift: 16,
                                              minSize: 3, maxSize: 4.5)), opacity: 0.75),
                SceneryLayer(.particles(.init(style: .bubbles, count: 14, seed: 8, colors: [.same(rgb(90, 160, 190))], speed: 16, direction: -90, drift: 5,
                                              minSize: 2.5, maxSize: 5)), opacity: 0.85, region: .bottomBand(120)),
                SceneryLayer(.sheen(.init(color: .same(.white), period: 6, sweep: 1.6, width: 0.4, angle: 24, intensity: 1.6))),
            ],
            pill: [SceneryLayer(.sheen(.init(color: .same(.white), period: 4.5, sweep: 1.2, width: 0.4, angle: 20, intensity: 1.6)))],
            scrim: SceneryScrim(.same(paper), opacity: 0.1),
            extremes: [.same(rgb(196, 214, 210)), .same(rgb(255, 255, 255))])
        t.effects = ThemeEffects(completion: CompletionEffect(kind: .inkStrike, colors: [.same(rgb(30, 60, 120))], duration: 1.1, count: 22),
                                 motion: ThemeMotionStyle(.bouncy, hover: .sweep))
        return t
    }()

    /// A winter night: deep twinkling stars that go nearly out, shooting stars, falling snow, a dotted grid drifting, layers shifting
    /// with the pointer; rows rise calmly; a shockwave crosses the panel then sparkles; it flips in.
    static let demoMeteor: Theme = {
        let sky = rgb(8, 12, 30)
        var t = demo("demo-s6-meteor", "Meteor (demo)", base: .nocturne, dark: true, surface: sky, primary: rgb(244, 244, 252), secondary: rgb(186, 196, 228),
                     accent: rgb(190, 210, 255))
        t.scenery = ThemeScenery(
            panel: [
                SceneryLayer(.pattern(.init(style: .dots, color: .same(rgb(120, 140, 220)), spacing: 18, lineWidth: 1.2, angle: 30, speed: 5)), opacity: 0.18,
                             parallax: 4),
                SceneryLayer(.starfield(.init(count: 60, seed: 3, colors: [.same(.white), .same(rgb(200, 215, 255))], minSize: 0.6, maxSize: 1.6,
                                              twinkle: 0.7, twinkleSpeed: 0.5, brightness: 0.4, twinkleDepth: 1, twinkleFlare: 0.6)), parallax: 6),
                SceneryLayer(.starfield(.init(count: 18, seed: 12, colors: [.same(.white)], minSize: 1, maxSize: 2.4, twinkle: 0.8, twinkleSpeed: 0.6,
                                              twinkleDepth: 0.95, twinkleFlare: 0.8)), region: .topBand(80), parallax: 10),
                SceneryLayer(.shootingStars(.init(every: 2.2, color: .same(.white), length: 80, speed: 420, angle: 150, intensity: 1)), region: .topBand(150)),
                SceneryLayer(.particles(.init(style: .snow, count: 40, colors: [.same(.white)], speed: 24, direction: 92, drift: 10, minSize: 0.8,
                                              maxSize: 1.8, intensity: 0.8)), parallax: 12),
            ],
            pill: [
                SceneryLayer(.starfield(.init(count: 18, colors: [.same(.white)], maxSize: 1.6, twinkle: 0.8, twinkleSpeed: 0.6, twinkleDepth: 1,
                                              twinkleFlare: 0.6))),
                SceneryLayer(.shootingStars(.init(every: 3, color: .same(.white), length: 50, speed: 300, angle: 170))),
            ],
            scrim: SceneryScrim(.same(sky), opacity: 0.1),
            // The upper extreme is a shooting star's brightest moment over the heading, averaged as the test averages it.
            extremes: [.same(rgb(6, 9, 24)), .same(rgb(70, 76, 100))])
        t.effects = ThemeEffects(completion: CompletionEffect(kind: .shockwave, colors: [.same(rgb(190, 210, 255)), .same(.white)], duration: 0.8, scale: 1.4, clip: .panel,
                                                              then: .init(kind: .sparkle, delay: 0.3, duration: 0.8)),
                                 motion: ThemeMotionStyle(.calm), arrival: .flip, pill: PillLife(beat: 0.6, beatColor: .same(rgb(190, 210, 255))))
        return t
    }()

    /// An arcade cabinet: chevrons scrolling, pixel sparks, a turning sunburst behind the heading, a waveform along the foot, lights
    /// chasing the panel's edge; rows step in; a "+1" pops then the panel flashes; it wipes in from the leading side.
    static let demoArcade: Theme = {
        let cabinet = rgb(22, 10, 40)
        let pink = rgb(255, 80, 190)
        let cyan = rgb(60, 230, 255)
        var t = demo("demo-s6-arcade", "Arcade (demo)", base: .arcade, dark: true, surface: cabinet, primary: rgb(255, 246, 255), secondary: rgb(214, 190, 236),
                     accent: cyan)
        t.scenery = ThemeScenery(
            panel: [
                SceneryLayer(.sunburst(.init(color: .same(rgb(120, 40, 160)), rays: 12, center: UnitPoint(x: 0.5, y: 0), spread: 0.5, speed: 8, reach: 1,
                                             intensity: 1)), opacity: 0.5, region: .topBand(200)),
                SceneryLayer(.pattern(.init(style: .chevrons, color: .same(pink), spacing: 22, lineWidth: 1.5, angle: 0, speed: 14)), opacity: 0.08),
                SceneryLayer(.particles(.init(style: .sparks, count: 24, colors: [.same(cyan), .same(pink), .same(rgb(255, 230, 90))], speed: 40,
                                              direction: -80, drift: 6, minSize: 2, maxSize: 3)), opacity: 0.7),
                SceneryLayer(.equalizer(.init(style: .wave, colors: [.same(pink), .same(cyan)], height: 0.7, speed: 1.4)), opacity: 0.7,
                             region: .bottomBand(40)),
                SceneryLayer(.edgeChase(.init(colors: [.same(cyan), .same(pink)], lights: 3, length: 0.08, speed: 0.12, width: 2, cornerRadius: Theme.arcade.shape.panelRadius,
                                              inset: 2))),
            ],
            pill: [
                SceneryLayer(.pattern(.init(style: .stripes, color: .same(pink), spacing: 12, lineWidth: 3, angle: 45, speed: 16)), opacity: 0.12),
                SceneryLayer(.edgeChase(.init(colors: [.same(cyan), .same(pink)], lights: 2, length: 0.15, speed: 0.3, width: 2))),
            ],
            scrim: SceneryScrim(.same(cabinet), opacity: 0.15),
            extremes: [.same(cabinet), .same(rgb(70, 32, 96))])
        t.effects = ThemeEffects(completion: CompletionEffect(kind: .scorePop, colors: [.same(rgb(255, 230, 90))], duration: 0.8, scale: 1.4, clip: .panel,
                                                              then: .init(kind: .flash, delay: 0.12, duration: 0.5, colors: [.same(pink)]), text: "+1"),
                                 motion: ThemeMotionStyle(.mechanical), arrival: .wipe(degrees: 0))
        return t
    }()

    /// A writing desk: chalk-like dust drifting in the light, faint ruled stripes sliding; rows are typed in; a tear runs across the row,
    /// then a DONE stamp thumps down.
    static let demoDesk: Theme = {
        let paper = rgb(248, 244, 234)
        var t = demo("demo-s6-desk", "Desk (demo)", base: .notebook, dark: false, surface: paper, primary: rgb(34, 30, 26), secondary: rgb(92, 82, 72),
                     accent: rgb(170, 40, 40))
        t.scenery = ThemeScenery(
            panel: [
                SceneryLayer(.pattern(.init(style: .stripes, color: .same(rgb(120, 140, 170)), spacing: 30, lineWidth: 0.75, angle: 90, speed: 4)), opacity: 0.18),
                SceneryLayer(.particles(.init(style: .dust, count: 50, colors: [.same(rgb(150, 130, 100))], speed: 6, direction: -70, drift: 12, minSize: 1,
                                              maxSize: 2.4, intensity: 1.2))),
            ],
            pill: [SceneryLayer(.particles(.init(style: .dust, count: 12, colors: [.same(rgb(150, 130, 100))], speed: 5, direction: -70, drift: 8)))],
            scrim: nil,
            extremes: [.same(rgb(226, 222, 214)), .same(paper)])
        t.effects = ThemeEffects(completion: CompletionEffect(kind: .paperTear, colors: [.same(rgb(150, 130, 100)), .same(rgb(210, 200, 180))], duration: 0.8,
                                                              clip: .row, then: .init(kind: .stamp, delay: 0.35, duration: 1, colors: [.same(rgb(180, 40, 40))])),
                                 motion: ThemeMotionStyle(.typewriter))
        return t
    }()

    static let motionDemos: [Theme] = [.demoRain, .demoForge, .demoMatrix, .demoGarden, .demoMeteor, .demoArcade, .demoDesk]
}

@MainActor
final class MotionDemoTests: XCTestCase {
    override func tearDown() {
        Theme.active = .classic
        super.tearDown()
    }

    private func write(_ image: CGImage, _ path: String) throws {
        let png = try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        try png.write(to: URL(fileURLWithPath: path))
    }

    private static let frames: [Double] = [0, 0.15, 0.3, 0.5, 0.8, 1.2, 2, 4]

    /// Frame sequences of each demo, written to WOOZY_MOTION_DEMO/<demo>/ for looking at: the panel's scenery, the completion effect,
    /// the pill, the motion character's entrance and the theme's arrival. Skipped otherwise.
    func testRenderTheMotionDemos() throws {
        guard let root = ProcessInfo.processInfo.environment["WOOZY_MOTION_DEMO"] else { throw XCTSkip("set WOOZY_MOTION_DEMO to a folder") }
        for theme in Theme.motionDemos {
            let folder = "\(root)/\(theme.id)"
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            for time in Self.frames {
                let stamp = String(format: "%04d", Int(time * 100))
                try write(try XCTUnwrap(snapshotImage("panel-free-now", theme: theme, dark: true, scale: 2, time: time)), "\(folder)/scenery-t\(stamp).png")
                try write(try XCTUnwrap(snapshotImage("panel-completion-effect", theme: theme, dark: true, scale: 2, time: time)), "\(folder)/effect-t\(stamp).png")
                try write(try XCTUnwrap(snapshotImage("pill-working", theme: theme, dark: true, scale: 2, time: time)), "\(folder)/pill-t\(stamp).png")
            }
            try write(try XCTUnwrap(MotionHarness.entranceSheet(theme)), "\(folder)/motion-sheet.png")
            if theme.effects.arrival != .crossfade {
                try write(try XCTUnwrap(MotionHarness.arrivalSheet(from: .classic, to: theme)), "\(folder)/arrival-sheet.png")
            }
        }
    }

    /// The cost of each demo's moving layers: 200 frames of the panel's animated layers at panel size (400 x 640) and 2x, off screen.
    func testMeasureTheMotionDemosCost() throws {
        guard ProcessInfo.processInfo.environment["WOOZY_MOTION_DEMO"] != nil else { throw XCTSkip("set WOOZY_MOTION_DEMO") }
        for theme in Theme.motionDemos {
            for (form, layers) in [("panel", theme.scenery.panel), ("pill", theme.scenery.pill)] {
                let moving = Array(layers.drop { !$0.isAnimated })
                let ink = theme.ink(dark: true, increaseContrast: false)
                let fps = AmbientClock.fps(moving)
                let size = form == "panel" ? CGSize(width: 400, height: 640) : CGSize(width: 300, height: 44)
                var total = 0.0
                let frames = 200
                for frame in 0..<frames {
                    let time = Double(frame) / max(1, fps)
                    let view = Canvas { context, size in
                        SceneryPainter.draw(moving, in: CGRect(origin: .zero, size: size), context: context, ink: ink, time: time)
                    }.frame(width: size.width, height: size.height)
                    let renderer = ImageRenderer(content: view)
                    renderer.scale = 2
                    let start = Date()
                    _ = renderer.cgImage
                    total += Date().timeIntervalSince(start)
                }
                let perFrame = total / Double(frames) * 1000
                print("motion cost \(theme.id) \(form): \(moving.count) moving layers, \(String(format: "%.2f", perFrame)) ms per frame at \(Int(fps)) fps")
            }
        }
        // Each new kind alone at panel size, so a theme author can budget; and each of the matrix demo's own layers.
        let matrix = Theme.demoMatrix.scenery.panel.enumerated().map { ("matrix layer \($0.offset)", $0.element) }
        for (name, layer) in MotionCapabilityTests.everyNewKind + matrix {
            let ink = Theme.classic.ink(dark: true, increaseContrast: false)
            var total = 0.0
            for frame in 0..<60 {
                let view = Canvas { context, size in
                    SceneryPainter.draw([layer], in: CGRect(origin: .zero, size: size), context: context, ink: ink, time: Double(frame) / 24)
                }.frame(width: 400, height: 640)
                let renderer = ImageRenderer(content: view)
                renderer.scale = 2
                let start = Date()
                _ = renderer.cgImage
                total += Date().timeIntervalSince(start)
            }
            print("kind cost \(name): \(String(format: "%.2f", total / 60 * 1000)) ms per frame")
        }
    }
}

/// Renders the motion characters without the list's call sites: a stand-in row at moments through each script.
@MainActor
enum MotionHarness {
    /// One stand-in row: tick, title and a count, in the theme.
    static func row(_ title: String, theme: Theme, ink: Ink) -> some View {
        HStack(spacing: 10) {
            Circle().strokeBorder(ink.accent, lineWidth: 1.5).frame(width: 18, height: 18)
            Text(title).font(.system(size: 16)).foregroundStyle(ink.primary)
            Spacer()
            Text("3").font(.system(size: 14).monospacedDigit()).foregroundStyle(ink.secondary)
        }
        .padding(.horizontal, 18)
        .frame(width: 400, height: 34)
    }

    /// Rows: the entrance (three rows, staggered) at moments through it, then press, done, hover and count, all in one sheet.
    static func entranceSheet(_ theme: Theme) -> CGImage? {
        guard let style = theme.effects.motion else { return nil }
        let ink = theme.ink(dark: true, increaseContrast: false)
        let times: [Double] = [0, 0.04, 0.08, 0.15, 0.25, 0.4, 0.7, 1.2]
        let character = style.character
        let view = VStack(alignment: .leading, spacing: 6) {
            Text("\(theme.name): \(String(describing: character))").font(.system(size: 13, weight: .semibold)).foregroundStyle(ink.primary)
            ForEach(times, id: \.self) { time in
                VStack(alignment: .leading, spacing: 0) {
                    Text(String(format: "entrance t = %.2f s", time)).font(.system(size: 10)).foregroundStyle(ink.secondary)
                    ForEach(0..<3, id: \.self) { index in
                        row(["Book the venue", "Plan November posts", "Send the invoice"][index], theme: theme, ink: ink)
                            .motionPose(character.entrance(index: index, stagger: style.resolvedStagger).scaled(style.k).pose(at: time))
                    }
                }
            }
            Text("press, done, hover at 25/50/100%").font(.system(size: 10)).foregroundStyle(ink.secondary)
            HStack(spacing: 18) {
                ForEach([0.25, 0.5, 1.0], id: \.self) { p in
                    Circle().strokeBorder(ink.accent, lineWidth: 2).frame(width: 22, height: 22)
                        .motionPose(character.press.pose(at: p * character.press.duration))
                    Circle().fill(ink.accent).frame(width: 22, height: 22)
                        .motionPose(character.done.pose(at: p * character.done.duration * 0.5))
                }
            }
            ForEach([0.3, 0.6, 1.0], id: \.self) { p in
                let script = character.hoverIn(style.resolvedHover)
                let pose = script.pose(at: p * script.duration)
                row("Hovered row", theme: theme, ink: ink)
                    .motionPose(pose)
                    .background { HoverMarks(pose: pose, color: ink.accent) }
            }
        }
        .padding(16)
        .background(ink.surface)
        .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        return renderer.cgImage
    }

    /// The arrival's cover at five moments over a stand-in panel of the new theme.
    static func arrivalSheet(from old: Theme, to new: Theme) -> CGImage? {
        let state = ThemeArrivalState(from: old, style: new.effects.arrival, started: Date(), token: UUID(), dark: true)
        let size = CGSize(width: 220, height: 300)
        let view = HStack(spacing: 10) {
            ForEach([0.0, 0.25, 0.5, 0.75, 0.95], id: \.self) { p in
                ZStack {
                    SurfaceBackground(form: .panel, isKey: false, radius: new.shape.panelRadius)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Today").font(.system(size: 22, weight: .semibold))
                        Text("Book the venue")
                        Text("Plan November posts")
                        Text(String(format: "%.0f%%", p * 100)).font(.caption)
                    }
                    .foregroundStyle(new.ink(dark: true, increaseContrast: false).primary)
                    ThemeArrivalCover(form: .panel, isKey: false, shape: MorphRect(frame: nil, radius: new.shape.panelRadius), anchor: .topLeading, progress: p)
                }
                .frame(width: size.width, height: size.height)
                .environment(\.themeArrival, state)
                .environment(\.isSnapshot, true)
                .themed(new, dark: true, increaseContrast: false)
            }
        }
        .padding(12)
        .background(Color(white: 0.5))
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        return renderer.cgImage
    }
}
