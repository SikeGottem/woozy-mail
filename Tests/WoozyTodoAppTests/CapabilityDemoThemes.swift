// Two throwaway demonstration themes (a neon CRT and a night sky) built only from step 4's capabilities, and the test that renders their review stills. Never registered in the app.
import AppKit
import SwiftUI
import XCTest
@testable import WoozyTodo
@testable import WoozyTodoCore

extension Theme {
    private static func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r / 255, green: g / 255, blue: b / 255) }

    /// Neon on a dark CRT: scanlines with a tube vignette and a rolling band, a magenta glow at the top, a faint cyan grid, glowing
    /// accents and edge, a pink-to-cyan heading, pixel-cut ticks, filled-tab headers, pips in the pill, a pixel-dissolve tick.
    static let demoNeonCRT: Theme = {
        let cyan = rgb(0, 236, 255)
        let pink = rgb(255, 72, 196)
        func ink(_ ic: Bool) -> Ink {
            Ink(isDark: true, increaseContrast: ic,
                primary: ic ? .white : rgb(236, 240, 255),
                secondary: ic ? rgb(220, 224, 245) : rgb(166, 176, 214),
                accent: cyan, amber: rgb(255, 206, 84), red: rgb(255, 118, 150), green: rgb(80, 255, 160),
                surface: rgb(9, 7, 22), rim: cyan.opacity(ic ? 0.9 : 0.55), wash: cyan.opacity(0.08), cursorFill: pink.opacity(0.2),
                rule: cyan.opacity(ic ? 0.7 : 0.35), buttonFill: rgb(40, 30, 80), onAccent: rgb(9, 7, 22), dropFill: pink.opacity(0.2),
                attentionFill: pink.opacity(0.12), ringTrack: cyan.opacity(0.25), shadow: .black,
                projectDots: [rgb(120, 170, 255), rgb(190, 140, 255), cyan, rgb(150, 150, 255), rgb(160, 175, 200), rgb(205, 140, 235)])
        }
        var theme = Theme.terminal
        theme = Theme(id: "demo-neon-crt", name: "Neon CRT (demo)", appearance: .alwaysDark,
                      palette: ThemePalette(light: ink(false), dark: ink(false), lightContrast: ink(true), darkContrast: ink(true)),
                      type: ThemeType(heading: .named("Menlo", fallback: .monospaced), content: .system, chrome: .named("Menlo", fallback: .monospaced),
                                      sizes: .init(title: 22, body: 15, note: 14), lineSpacing: .init(title: 2, body: 3, note: 2),
                                      bodyLineStep: 21, firstLineHeight: 19,
                                      weights: .init(regular: .regular, medium: .medium, semibold: .bold, bold: .bold),
                                      labelCase: .uppercase, digits: .tabularEverywhere),
                      shape: theme.shape, surface: theme.surface,
                      dress: ThemeDress(dateLabel: .plainText, projectMarker: .leadingBar, workingCard: .outlined,
                                        subtaskConnector: .elbow, pillProgress: .pips),
                      motion: .snappy, glyphs: ThemeGlyphs(symbolScale: 0.95, capturePrompt: ">"))
        theme.type.tracking = .init(heading: 2, content: 0, chrome: 1)
        theme.type.headingGradient = HeadingGradient(from: .same(rgb(255, 120, 214)), to: .same(cyan))
        theme.type.casesButtons = true
        theme.shape.tick = .pixelSquare
        theme.shape.groupHeader = .filledTab
        theme.shape.panelRadius = 14
        theme.shape.pillRadius = 12
        theme.shape.pillBarWidth = 44
        theme.shape.pillBarHeight = 8
        theme.shape.tickStroke = 1.5
        theme.shape.tickStrokeStrong = 2
        theme.surface.edge = .doubleOutline(gap: 4, width: 0.75, color: .same(pink.opacity(0.45)))
        theme.layout = ThemeLayout(rowHeight: 32, cardHeight: 46, tickSize: 16, groupHeaderHeight: 30, gutter: 18, groupGap: 12, blockGap: 14)
        theme.scenery = ThemeScenery(
            panel: [
                SceneryLayer(.radialGradient(stops: [SceneryStop(.same(rgb(110, 20, 140)), 0), SceneryStop(.same(rgb(110, 20, 140).opacity(0)), 1)],
                                             center: UnitPoint(x: 0.85, y: 0), radius: 0.75), opacity: 0.55),
                SceneryLayer(.radialGradient(stops: [SceneryStop(.same(rgb(0, 90, 130)), 0), SceneryStop(.same(rgb(0, 90, 130).opacity(0)), 1)],
                                             center: UnitPoint(x: 0, y: 1), radius: 0.7), opacity: 0.5),
                SceneryLayer(.grid(.init(spacing: 22, lineWidth: 0.5, color: .same(cyan), majorEvery: 4, majorWidth: 0.75)), opacity: 0.07),
                SceneryLayer(.scanlines(.init(spacing: 3, lineWidth: 1, color: .same(.black), vignette: 0.55, roll: 60)), opacity: 0.55),
            ],
            pill: [
                SceneryLayer(.linearGradient(stops: [SceneryStop(.same(rgb(70, 16, 100)), 0), SceneryStop(.same(rgb(9, 7, 22)), 0.55),
                                                     SceneryStop(.same(rgb(0, 60, 90)), 1)], angle: 0), opacity: 0.8),
                SceneryLayer(.scanlines(.init(spacing: 3, lineWidth: 1, color: .same(.black), vignette: 0.4)), opacity: 0.5),
            ],
            scrim: nil,
            extremes: [.same(rgb(9, 7, 22)), .same(rgb(66, 20, 92))])
        theme.effects = ThemeEffects(glow: GlowStyle(radius: 6, opacity: 0.8, accents: true, heading: true, panelEdge: true, pillEdge: true, edgeColor: .same(cyan)),
                                     completion: CompletionEffect(kind: .pixelDissolve, colors: [.same(cyan), .same(pink), .same(rgb(80, 255, 160))], duration: 0.7))
        return theme
    }()

    /// A clear night: a deep blue sky darkening upward, a faint aurora, seeded stars that slowly twinkle, a crescent moon, serif
    /// heading in moonlight, hand-drawn rings, star done-glyphs, roomy rows, a now-playing card and a sparkle when a task is ticked.
    static let demoNightSky: Theme = {
        let moon = rgb(246, 226, 168)
        func ink(_ ic: Bool) -> Ink {
            Ink(isDark: true, increaseContrast: ic,
                primary: ic ? .white : rgb(240, 238, 230),
                secondary: ic ? rgb(224, 228, 240) : rgb(176, 186, 214),
                accent: moon, amber: rgb(255, 196, 120), red: rgb(255, 140, 150), green: rgb(140, 230, 190),
                surface: rgb(11, 16, 38), rim: moon.opacity(ic ? 0.8 : 0.25), wash: .white.opacity(0.06), cursorFill: moon.opacity(0.16),
                rule: moon.opacity(ic ? 0.7 : 0.22), buttonFill: .white.opacity(ic ? 0.2 : 0.1), onAccent: rgb(11, 16, 38), dropFill: moon.opacity(0.18),
                attentionFill: moon.opacity(0.1), ringTrack: rgb(176, 186, 214).opacity(0.28), shadow: .black,
                projectDots: [rgb(130, 170, 255), rgb(176, 150, 255), rgb(100, 205, 215), rgb(150, 160, 255), rgb(160, 175, 195), rgb(204, 140, 228)])
        }
        var theme = Theme.nocturne
        theme = Theme(id: "demo-night-sky", name: "Night Sky (demo)", appearance: .alwaysDark,
                      palette: ThemePalette(light: ink(false), dark: ink(false), lightContrast: ink(true), darkContrast: ink(true)),
                      type: ThemeType(heading: .serif, content: .system, chrome: .system,
                                      sizes: .init(title: 24, body: 16, note: 14), lineSpacing: .init(title: 2, body: 3, note: 2),
                                      bodyLineStep: 22, firstLineHeight: 21, labelCase: .lowercase, digits: .alignedOnly),
                      shape: theme.shape, surface: theme.surface,
                      dress: ThemeDress(dateLabel: .italicText, projectMarker: .shortTag, workingCard: .nowPlaying,
                                        subtaskConnector: .guideLine, pillProgress: .underline),
                      motion: .calm, glyphs: ThemeGlyphs(symbolScale: 1, capturePrompt: nil))
        theme.type.tracking = .init(heading: 0.5, content: 0, chrome: 0.3)
        theme.type.headingGradient = HeadingGradient(from: .same(rgb(250, 244, 226)), to: .same(moon))
        theme.shape.tick = .handDrawnCircle
        theme.shape.doneGlyph = .star
        theme.shape.groupHeader = .doubleRule
        theme.shape.panelRadius = 22
        theme.shape.tickStroke = 1.2
        theme.shape.tickStrokeStrong = 1.6
        theme.surface.edge = .gradientRim(width: 1, colors: [.same(moon.opacity(0.55)), .same(rgb(120, 140, 220).opacity(0.25)), .same(moon.opacity(0.1))])
        theme.layout = ThemeLayout(rowHeight: 38, cardHeight: 54, tickSize: 18, groupHeaderHeight: 34, gutter: 22, groupGap: 14, blockGap: 18)
        theme.scenery = ThemeScenery(
            panel: [
                SceneryLayer(.linearGradient(stops: [SceneryStop(.same(rgb(5, 8, 24)), 0), SceneryStop(.same(rgb(14, 22, 54)), 0.6),
                                                     SceneryStop(.same(rgb(22, 38, 76)), 1)], angle: 90)),
                SceneryLayer(.blobs(.init(count: 3, seed: 11, colors: [.same(rgb(60, 80, 170))], minRadius: 0.35, maxRadius: 0.55, speed: 0)), opacity: 0.25),
                SceneryLayer(.aurora(.init(colors: [.same(rgb(60, 200, 160)), .same(rgb(90, 120, 230))], centerY: 0.12, amplitude: 0.05,
                                           thickness: 0.16, blur: 22, speed: 0.03)), opacity: 0.32, blend: .screen),
                // Faint stars over the list, where words sit; bright ones and the moon only in the band above the first row.
                SceneryLayer(.starfield(.init(count: 70, seed: 42, colors: [.same(.white), .same(rgb(190, 210, 255))],
                                              minSize: 0.5, maxSize: 1.3, twinkle: 0.3, twinkleSpeed: 0.2, brightness: 0.32))),
                SceneryLayer(.starfield(.init(count: 26, seed: 9, colors: [.same(.white), .same(rgb(255, 240, 200)), .same(rgb(190, 210, 255))],
                                              minSize: 0.7, maxSize: 2.1, twinkle: 0.4, twinkleSpeed: 0.2)), region: .topBand(96)),
                // The moon sits right of the heading's count, where no words ever go.
                SceneryLayer(.starfield(.init(count: 0, colors: [.same(.white)],
                                              moon: .init(center: UnitPoint(x: 0.62, y: 0.3), radius: 12, color: .same(moon), phase: 0.3, glow: 0.6))),
                             region: .topBand(76), clearOfWords: true),
            ],
            pill: [
                SceneryLayer(.linearGradient(stops: [SceneryStop(.same(rgb(8, 12, 32)), 0), SceneryStop(.same(rgb(24, 36, 74)), 1)], angle: 0)),
                SceneryLayer(.starfield(.init(count: 22, seed: 5, colors: [.same(.white), .same(rgb(255, 240, 200))], minSize: 0.5, maxSize: 1.5,
                                              twinkle: 0.4, twinkleSpeed: 0.25))),
            ],
            scrim: SceneryScrim(.same(rgb(11, 16, 38)), opacity: 0.18),
            extremes: [.same(rgb(5, 8, 24)), .same(rgb(44, 58, 96))])
        theme.effects = ThemeEffects(glow: GlowStyle(radius: 8, opacity: 0.55, accents: true, heading: true, panelEdge: false, pillEdge: false),
                                     completion: CompletionEffect(kind: .sparkle, colors: [.same(moon), .same(.white), .same(rgb(190, 210, 255))], duration: 0.8, count: 20))
        return theme
    }()

    static let capabilityDemos: [Theme] = [.demoNeonCRT, .demoNightSky]
}

@MainActor
final class CapabilityDemoTests: XCTestCase {
    override func tearDown() {
        Theme.active = .classic
        super.tearDown()
    }

    /// Writes the demo renders to WOOZY_CAP_DEMO (a folder), for looking at. Skipped otherwise.
    func testRenderTheCapabilityDemos() throws {
        guard let folder = ProcessInfo.processInfo.environment["WOOZY_CAP_DEMO"] else { throw XCTSkip("set WOOZY_CAP_DEMO to a folder") }
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let cases: [(String, Double?)] = [("panel-free-now", nil), ("panel-working-card", nil), ("panel-subtasks", nil), ("pill-working", nil),
                                          ("pill-progress", nil), ("panel-completion-effect", 0.22), ("panel-completion-effect", 0.45),
                                          ("panel-project-dots", nil), ("panel-row-cursor", nil), ("panel-contrast", nil)]
        for theme in Theme.capabilityDemos {
            for (name, time) in cases {
                let image = try XCTUnwrap(snapshotImage(name, theme: theme, dark: true, scale: 2, time: time))
                let png = try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
                let suffix = time.map { "-t\(Int($0 * 100))" } ?? ""
                try png.write(to: URL(fileURLWithPath: "\(folder)/\(theme.id)-\(name)\(suffix).png"))
            }
        }
    }

    /// An estimate of ambient motion's cost: the moving layers of each demo's panel drawn for 60 frames off screen at 2x, timed. Live, a
    /// surface redraws only its moving layers, at the layers' own rate (12 to 24 fps), so frames-per-second x this per-frame time is the
    /// share of one core. Skipped unless WOOZY_CAP_DEMO is set.
    func testMeasureTheCostOfAnAnimatedFrame() throws {
        guard ProcessInfo.processInfo.environment["WOOZY_CAP_DEMO"] != nil else { throw XCTSkip("set WOOZY_CAP_DEMO") }
        for theme in Theme.capabilityDemos + [Theme.extremeD] {
            let moving = Array(theme.scenery.panel.drop { !$0.isAnimated })
            let ink = theme.ink(dark: true, increaseContrast: false)
            let fps = AmbientClock.fps(moving)
            var total = 0.0
            let frames = 60
            for frame in 0..<frames {
                let time = Double(frame) / max(1, fps)
                let view = Canvas { context, size in
                    SceneryPainter.draw(moving, in: CGRect(origin: .zero, size: size), context: context, ink: ink, time: time)
                }.frame(width: 400, height: 640)
                let renderer = ImageRenderer(content: view)
                renderer.scale = 2
                let start = Date()
                _ = renderer.cgImage
                total += Date().timeIntervalSince(start)
            }
            let perFrame = total / Double(frames)
            print("ambient cost \(theme.id): \(moving.count) moving layers, \(String(format: "%.2f", perFrame * 1000)) ms per frame at \(fps) fps = \(String(format: "%.1f", perFrame * fps * 100))% of one core")
        }
    }

    /// The Settings picker with eighteen themes, the number planned, written for looking at. Skipped unless WOOZY_CAP_DEMO is set.
    func testRenderTheSettingsPickerWithEighteenThemes() throws {
        guard let folder = ProcessInfo.processInfo.environment["WOOZY_CAP_DEMO"] else { throw XCTSkip("set WOOZY_CAP_DEMO") }
        var themes = ThemeRegistry.standard.themes + Theme.capabilityDemos + Theme.extremes
        for (index, extra) in [Theme.demoNightSky, .demoNeonCRT].enumerated() {
            var copy = Theme(id: "test-copy-\(index)", name: "Copy \(index)", palette: extra.palette, type: extra.type, shape: extra.shape,
                             surface: extra.surface, dress: extra.dress, motion: extra.motion)
            copy.scenery = extra.scenery
            copy.appearance = extra.appearance
            themes.append(copy)
        }
        XCTAssertEqual(themes.count, 18)
        let preferences = Preferences(defaults: nil)
        let store = ThemeStore(preferences: preferences, registry: ThemeRegistry(themes: themes, defaultID: Theme.glass.id))
        let model = PanelModel(snapshot: PanelSnapshot(), readout: .absent(.noFile), now: Date(), form: .pill, isKey: false, moreOpen: false, isSample: true)
        model.settings = preferences
        let png = try XCTUnwrap(settingsPNG(SettingsView(preferences: preferences, themes: store, model: model), dark: true, size: NSSize(width: 560, height: 1900)))
        try png.write(to: URL(fileURLWithPath: "\(folder)/settings-18-themes.png"))
    }
}
