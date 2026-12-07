// Four throwaway demonstration themes built from step 5's structure layer (a ticker, a newsroom ledger, a corkboard, a signal banner), one more test-only extreme for the leftover cases, and the test that renders their review stills. Never registered in the app.
import AppKit
import SwiftUI
import XCTest
@testable import WoozyTodo
@testable import WoozyTodoCore

extension Theme {
    private static func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r / 255, green: g / 255, blue: b / 255) }

    /// A full ink from the few colours a structure demo cares about; everything else derived the way Classic does.
    private static func demoInk(dark: Bool, ic: Bool, surface: Color, primary: Color, secondary: Color, accent: Color, buttonFill: Color,
                                amber: Color, red: Color, green: Color, onAccent: Color, rule: Color? = nil) -> Ink {
        let tint: Color = dark ? .white : .black
        return Ink(isDark: dark, increaseContrast: ic, primary: primary, secondary: secondary, accent: accent, amber: amber, red: red, green: green,
                   surface: surface, rim: tint.opacity(ic ? 0.42 : 0.14), wash: tint.opacity(dark ? 0.08 : 0.05), cursorFill: accent.opacity(0.16),
                   rule: rule ?? tint.opacity(ic ? 0.45 : 0.16), buttonFill: buttonFill, onAccent: onAccent, dropFill: accent.opacity(0.18),
                   attentionFill: amber.opacity(0.12), ringTrack: secondary.opacity(0.3), shadow: .black,
                   projectDots: dark ? [rgb(120, 170, 255), rgb(180, 150, 255), rgb(90, 200, 215), rgb(150, 160, 190)]
                                     : [rgb(0, 100, 200), rgb(120, 70, 190), rgb(0, 120, 140), rgb(80, 95, 120)])
    }

    /// Ticker: an always-dark LCD terminal. A status-bar heading, a timeline rail down the tick column, group labels in a sidebar
    /// column, a bare `>` prompt line at the foot, Menlo throughout, and a pill that leads with the running timer.
    static let demoTicker: Theme = {
        func ink(_ ic: Bool) -> Ink {
            demoInk(dark: true, ic: ic, surface: rgb(9, 14, 11), primary: ic ? .white : rgb(214, 255, 224), secondary: ic ? rgb(200, 235, 210) : rgb(132, 192, 150),
                    accent: rgb(80, 255, 140), buttonFill: rgb(22, 40, 29), amber: rgb(255, 205, 90), red: rgb(255, 125, 110), green: rgb(80, 255, 140),
                    onAccent: rgb(9, 14, 11), rule: rgb(80, 255, 140).opacity(ic ? 0.7 : 0.32))
        }
        var t = Theme(id: "demo-ticker", name: "Ticker (demo)", appearance: .alwaysDark,
                      palette: ThemePalette(light: ink(false), dark: ink(false), lightContrast: ink(true), darkContrast: ink(true)),
                      type: ThemeType(heading: .named("Menlo", fallback: .monospaced), content: .named("Menlo", fallback: .monospaced),
                                      chrome: .named("Menlo", fallback: .monospaced),
                                      sizes: .init(title: 20, body: 14.5, note: 14), lineSpacing: .init(title: 2, body: 3, note: 2),
                                      bodyLineStep: 20, firstLineHeight: 18, labelCase: .uppercase, digits: .tabularEverywhere),
                      shape: Theme.classic.shape, surface: Theme.classic.surface,
                      dress: ThemeDress(dateLabel: .plainText, projectMarker: .none, workingCard: .outlined, subtaskConnector: .elbow, pillProgress: .segmentedBar),
                      motion: .instant, glyphs: ThemeGlyphs(symbolScale: 0.95, capturePrompt: ">"))
        t.shape.panelRadius = 6
        t.shape.pillRadius = 6
        t.shape.rowRadius = 3
        t.shape.cardRadius = 3
        t.shape.tick = .square
        t.shape.groupHeader = .plainLabel
        t.surface.kind = .flat
        t.surface.edge = .innerBevel(depth: 2, light: .same(rgb(80, 255, 140).opacity(0.25)), dark: .same(.black.opacity(0.6)))
        t.layout = ThemeLayout(rowHeight: 30, cardHeight: 42, tickSize: 13, groupHeaderHeight: 26, gutter: 16, groupGap: 8, blockGap: 10)
        t.structure = ThemeStructure(header: .statusBar(StatusBarHeader()), rows: .rail(RailRows(color: .same(rgb(80, 255, 140).opacity(0.5)), width: 1.5)), groups: .sidebar(SidebarGroups(width: 96)),
                                     captureAt: .bottom, captureForm: .promptLine, dateLine: .trailing, tickSide: .leading, pill: .timerFirst)
        return t
    }()

    /// Newsroom: a newspaper ledger. A masthead with a dateline, each row a ruled cell with its date under the title in italic, Georgia
    /// headings, and a pill with a tab holding the day's progress.
    static let demoNewsroom: Theme = {
        func ink(_ dark: Bool, _ ic: Bool) -> Ink {
            dark ? demoInk(dark: true, ic: ic, surface: rgb(27, 26, 24), primary: ic ? .white : rgb(240, 236, 226), secondary: ic ? rgb(215, 210, 200) : rgb(172, 166, 154),
                           accent: rgb(240, 110, 96), buttonFill: rgb(44, 42, 38), amber: rgb(240, 180, 90), red: rgb(255, 130, 115), green: rgb(110, 200, 140),
                           onAccent: rgb(27, 26, 24), rule: rgb(240, 236, 226).opacity(ic ? 0.6 : 0.3))
                 : demoInk(dark: false, ic: ic, surface: rgb(250, 247, 240), primary: rgb(22, 20, 18), secondary: ic ? rgb(50, 48, 44) : rgb(86, 82, 76),
                           accent: rgb(165, 22, 30), buttonFill: rgb(234, 229, 218), amber: rgb(150, 82, 0), red: rgb(176, 24, 30), green: rgb(20, 120, 60),
                           onAccent: .white, rule: rgb(22, 20, 18).opacity(ic ? 0.6 : 0.32))
        }
        var t = Theme(id: "demo-newsroom", name: "Newsroom (demo)", appearance: .matchSystem,
                      palette: ThemePalette(light: ink(false, false), dark: ink(true, false), lightContrast: ink(false, true), darkContrast: ink(true, true)),
                      type: ThemeType(heading: .named("Georgia", fallback: .serif), content: .named("Georgia", fallback: .serif), chrome: .system,
                                      sizes: .init(title: 24, body: 16, note: 14), lineSpacing: .init(title: 2, body: 3, note: 2),
                                      bodyLineStep: 22, firstLineHeight: 20, labelCase: .uppercase, digits: .alignedOnly),
                      shape: Theme.classic.shape, surface: Theme.classic.surface,
                      dress: ThemeDress(dateLabel: .italicText, projectMarker: .dot, workingCard: .largeTimer, subtaskConnector: .indentOnly, pillProgress: .ring),
                      motion: .calm)
        t.type.tracking = .init(heading: 0.5, content: 0, chrome: 0.8)
        t.shape.panelRadius = 4
        t.shape.pillRadius = 4
        t.shape.cardRadius = 0
        t.shape.tick = .square
        t.shape.groupHeader = .doubleRule
        t.surface.kind = .flat
        t.layout = ThemeLayout(rowHeight: 32, cardHeight: 50, tickSize: 15, groupHeaderHeight: 30, gutter: 18, groupGap: 14, blockGap: 12)
        t.structure = ThemeStructure(header: .masthead(MastheadHeader(titleScale: 1.5, ruleWidth: 2.5)), rows: .boxed(BoxedRows()), groups: .inline,
                                     captureAt: .bottom, captureForm: .field, dateLine: .underTitle, tickSide: .leading,
                                     pill: .tab(PillTab(fill: .ink(\.buttonFill))))
        return t
    }()

    /// Corkboard: sticky notes pinned to cork. A hero count of what's left, every row its own tilted note in one of four colours, the
    /// tick at the note's trailing end, the Add a task field directly under the heading, Marker Felt headings over rounded type.
    static let demoCorkboard: Theme = {
        func ink(_ dark: Bool, _ ic: Bool) -> Ink {
            dark ? demoInk(dark: true, ic: ic, surface: rgb(58, 44, 34), primary: rgb(252, 246, 234), secondary: ic ? rgb(240, 228, 210) : rgb(222, 206, 186),
                           accent: rgb(255, 200, 110), buttonFill: rgb(82, 64, 50), amber: rgb(255, 210, 120), red: rgb(255, 150, 140), green: rgb(150, 225, 150),
                           onAccent: rgb(40, 30, 22))
                 : demoInk(dark: false, ic: ic, surface: rgb(214, 186, 150), primary: rgb(30, 24, 18), secondary: ic ? rgb(40, 30, 22) : rgb(74, 56, 38),
                           accent: rgb(150, 40, 20), buttonFill: rgb(196, 168, 132), amber: rgb(120, 62, 0), red: rgb(150, 20, 20), green: rgb(20, 100, 40),
                           onAccent: .white, rule: rgb(74, 56, 38).opacity(ic ? 0.7 : 0.35))
        }
        var t = Theme(id: "demo-corkboard", name: "Corkboard (demo)", appearance: .matchSystem,
                      palette: ThemePalette(light: ink(false, false), dark: ink(true, false), lightContrast: ink(false, true), darkContrast: ink(true, true)),
                      type: ThemeType(heading: .named("Marker Felt", fallback: .rounded), content: .rounded, chrome: .rounded,
                                      sizes: .init(title: 24, body: 16, note: 14), lineSpacing: .init(title: 2, body: 3, note: 2),
                                      bodyLineStep: 22, firstLineHeight: 21, labelCase: .lowercase, digits: .alignedOnly),
                      shape: Theme.classic.shape, surface: Theme.classic.surface,
                      dress: ThemeDress(dateLabel: .plainText, projectMarker: .none, workingCard: .solidFill, subtaskConnector: .indentOnly, pillProgress: .pips),
                      motion: .bouncy)
        t.shape.tick = .handDrawnCircle
        t.shape.groupHeader = .plainLabel
        t.shape.rowRadius = 4
        t.shape.panelRadius = 18
        t.surface.kind = .flat
        t.layout = ThemeLayout(rowHeight: 38, cardHeight: 52, tickSize: 20, groupHeaderHeight: 30, gutter: 22, groupGap: 12, blockGap: 12)
        t.scenery = ThemeScenery(panel: [SceneryLayer(.grain(.init(style: .speckle, density: 6, minSize: 0.6, maxSize: 1.6,
                                                                    colors: [.fixed(light: rgb(120, 90, 60), dark: rgb(20, 14, 10))], seed: 4)), opacity: 0.5)],
                                 pill: [], scrim: nil,
                                 extremes: [.fixed(light: rgb(205, 176, 140), dark: rgb(52, 39, 30)), .fixed(light: rgb(214, 186, 150), dark: rgb(58, 44, 34))])
        let notes: [SceneryColor] = [.fixed(light: rgb(255, 240, 150), dark: rgb(88, 80, 34)), .fixed(light: rgb(255, 208, 218), dark: rgb(96, 54, 64)),
                                     .fixed(light: rgb(204, 230, 255), dark: rgb(44, 66, 96)), .fixed(light: rgb(212, 240, 200), dark: rgb(50, 78, 50))]
        t.structure = ThemeStructure(header: .hero(HeroHeader(figure: .remaining, size: 68)), rows: .notes(NoteRows(colors: notes, rotation: 1.4, gap: 10)),
                                     groups: .inline, captureAt: .top, captureForm: .field, dateLine: .trailing, tickSide: .trailing, pill: .standard)
        return t
    }()

    /// Signal: a bold app. A blue banner across the top with the day's progress along its edge, every row a white card, each group in its
    /// own container with a title strip, dates under titles, a bare prompt line directly under the banner, and a tab in the pill.
    static let demoSignal: Theme = {
        func ink(_ dark: Bool, _ ic: Bool) -> Ink {
            dark ? demoInk(dark: true, ic: ic, surface: rgb(16, 18, 28), primary: rgb(240, 242, 250), secondary: ic ? rgb(210, 214, 230) : rgb(160, 168, 192),
                           accent: rgb(120, 150, 255), buttonFill: rgb(36, 40, 60), amber: rgb(255, 200, 100), red: rgb(255, 130, 130), green: rgb(90, 220, 150),
                           onAccent: rgb(16, 18, 28))
                 : demoInk(dark: false, ic: ic, surface: rgb(234, 237, 245), primary: rgb(14, 18, 34), secondary: ic ? rgb(40, 46, 66) : rgb(72, 80, 104),
                           accent: rgb(36, 64, 220), buttonFill: rgb(255, 255, 255), amber: rgb(150, 80, 0), red: rgb(190, 20, 40), green: rgb(10, 130, 70),
                           onAccent: .white)
        }
        var t = Theme(id: "demo-signal", name: "Signal (demo)", appearance: .matchSystem,
                      palette: ThemePalette(light: ink(false, false), dark: ink(true, false), lightContrast: ink(false, true), darkContrast: ink(true, true)),
                      type: ThemeType(heading: .system, content: .system, chrome: .system,
                                      sizes: .init(title: 24, body: 16, note: 14), lineSpacing: .init(title: 2, body: 3, note: 2),
                                      bodyLineStep: 22, firstLineHeight: 21,
                                      weights: .init(regular: .regular, medium: .semibold, semibold: .bold, bold: .heavy), labelCase: .uppercase),
                      shape: Theme.classic.shape, surface: Theme.classic.surface,
                      dress: ThemeDress(dateLabel: .tintedChip, projectMarker: .dot, workingCard: .washWithEdge, subtaskConnector: .guideLine, pillProgress: .ring),
                      motion: .snappy)
        t.type.tracking = .init(heading: 0, content: 0, chrome: 0.6)
        t.shape.panelRadius = 20
        t.shape.rowRadius = 10
        t.shape.cardRadius = 14
        t.shape.tick = .roundedSquare
        t.layout = ThemeLayout(rowHeight: 36, cardHeight: 50, tickSize: 18, groupHeaderHeight: 30, gutter: 20, groupGap: 12, blockGap: 12)
        let contained = ContainedGroups(fill: .fixed(light: rgb(222, 226, 238), dark: rgb(24, 27, 40)),
                                        strip: .fixed(light: rgb(210, 215, 232), dark: rgb(34, 38, 56)), outline: false, radius: 16)
        t.structure = ThemeStructure(header: .banner(BannerHeader(fill: .fixed(light: rgb(36, 64, 220), dark: rgb(48, 78, 220)), text: .same(.white))),
                                     rows: .cards(CardRows(gap: 6, fill: .ink(\.buttonFill), shadow: ShadowLayer(radius: 2, y: 1, alpha: 0.12))),
                                     groups: .contained(contained), captureAt: .top, captureForm: .promptLine, dateLine: .underTitle, tickSide: .leading,
                                     pill: .tab(PillTab(fill: .fixed(light: rgb(210, 215, 232), dark: rgb(36, 40, 60)))))
        return t
    }()

    /// Test-only: the cases the four demos leave out, together: zebra bands, a hero day of the month, trailing ticks with dates under the
    /// titles, a timer-first pill, on Classic's palette.
    static let structureExtremeG: Theme = {
        var t = Theme.classic
        t = Theme(id: "test-extreme-g", name: "Extreme G", appearance: .matchSystem, palette: t.palette, type: t.type, shape: t.shape,
                  surface: t.surface, dress: t.dress, motion: t.motion)
        t.structure = ThemeStructure(header: .hero(HeroHeader(figure: .dayOfMonth, size: 56)), rows: .striped(StripedRows()), groups: .inline,
                                     captureAt: .bottom, captureForm: .field, dateLine: .underTitle, tickSide: .trailing, pill: .timerFirst)
        return t
    }()

    static let structureDemos: [Theme] = [.demoTicker, .demoNewsroom, .demoCorkboard, .demoSignal]
    static let structureThemes: [Theme] = structureDemos + [.structureExtremeG]
}

@MainActor
final class StructureDemoTests: XCTestCase {
    override func tearDown() {
        Theme.active = .classic
        super.tearDown()
    }

    /// Writes the demos' review stills to WOOZY_STRUCTURE_DEMO/<id>/ (a folder), light and dark, and a contact sheet of all four at
    /// thumbnail size, for looking at. Skipped otherwise.
    func testRenderTheStructureDemos() throws {
        guard let folder = ProcessInfo.processInfo.environment["WOOZY_STRUCTURE_DEMO"] else { throw XCTSkip("set WOOZY_STRUCTURE_DEMO to a folder") }
        let cases = (ProcessInfo.processInfo.environment["WOOZY_STRUCTURE_CASES"]
            ?? "panel-free-now,panel-in-event,panel-to-decide,pill-working,pill-progress,tutorial-tick,panel-working-card,panel-subtasks,panel-row-hover-today,panel-key-text")
            .split(separator: ",").map(String.init)
        for theme in Theme.structureThemes {
            let dir = "\(folder)/\(theme.id)"
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            for name in cases {
                for dark in [false, true] {
                    let image = try XCTUnwrap(snapshotImage(name, theme: theme, dark: dark, scale: 2), "\(theme.id) \(name)")
                    let png = try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
                    try png.write(to: URL(fileURLWithPath: "\(dir)/\(name)-\(dark ? "dark" : "light").png"))
                }
            }
        }
    }
}
