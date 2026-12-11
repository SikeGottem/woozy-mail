// Themes: the registry of looks the app can wear, and the value types a theme fills in (ground, radii, shadows, type face, toast colours), plus the font probe and the contrast maths the tests hold every theme to.
import AppKit
import SwiftUI

/// Broad visual families for filtering themes in Appearance settings.
enum ThemeCategory: String, CaseIterable, Identifiable, Sendable {
    case glass, editorial, retro, minimal

    var id: String { rawValue }

    var title: String {
        switch self {
        case .glass: "Glass"
        case .editorial: "Editorial"
        case .retro: "Retro & Bold"
        case .minimal: "Clean & Dark"
        }
    }
}

/// One look for the whole app. A theme changes colours, the window's ground, corner radii, shadows and the type face; it never
/// changes layout, words or behaviour. Adding one is one file with one `static let` value, plus a line in `Theme.all`.
struct Theme: Identifiable, Sendable {
    /// Kept in the app's defaults; never shown.
    let id: String
    /// Its name in Settings, the View menu and the command bar.
    let name: String
    /// One short line under the name in Settings.
    let summary: String
    /// The family the theme is drawn in, or nil for the system font.
    let font: ThemeFont?
    /// True for a theme that is dark whatever the system says; otherwise light and dark follow the system.
    var alwaysDark = false
    /// Broad visual family shown as filter pills in Appearance settings.
    var category: ThemeCategory
    /// Builds every colour and token for one appearance. `face` is the type face as it resolved on this Mac.
    let makeInk: @Sendable (_ dark: Bool, _ increaseContrast: Bool, _ face: TypeFace) -> MailInk

    init(id: String, name: String, summary: String, font: ThemeFont?, alwaysDark: Bool = false,
         category: ThemeCategory? = nil,
         makeInk: @escaping @Sendable (_ dark: Bool, _ increaseContrast: Bool, _ face: TypeFace) -> MailInk) {
        self.id = id
        self.name = name
        self.summary = summary
        self.font = font
        self.alwaysDark = alwaysDark
        self.category = category ?? Self.defaultCategory(id: id, alwaysDark: alwaysDark)
        self.makeInk = makeInk
    }

    private static func defaultCategory(id: String, alwaysDark: Bool) -> ThemeCategory {
        if ["bento", "amber-glass", "matcha", "nordic", "sakura", "dusk", "synthwave"].contains(id) { return .glass }
        if ["noir", "editorial", "parchment", "atelier", "swiss"].contains(id) { return .editorial }
        if ["riso", "neubrutal", "blueprint", "amber-crt"].contains(id) { return .retro }
        if alwaysDark { return .minimal }
        return .minimal
    }

    /// Every theme, in the order Settings shows them. Classic first: it is the default.
    static let all: [Theme] = [
        .classic, .bento, .graphite, .amberGlass, .noir, .editorial, .riso, .terminal, .neubrutal,
        .matcha, .nordic, .sakura, .dusk, .parchment, .midnight,
        .blueprint, .atelier, .synthwave, .swiss, .amberCRT,
    ]

    static func named(_ id: String?) -> Theme { all.first { $0.id == id } ?? .classic }

    /// The face this theme draws in on this Mac.
    func face(installed: (String) -> Bool = FontProbe.isInstalled) -> TypeFace {
        guard let font else { return .system }
        return font.resolve(installed: installed)
    }

    /// The ink for one appearance; with a picked `accent`, that colour made readable here in place of the theme's.
    /// With `colours`, the background, panels and text picked for this theme are laid over it first (`recoloured`), and the
    /// accent is then made readable on those: the theme's own picked accent, else `accent`, else the theme's.
    func ink(dark: Bool, increaseContrast: Bool, accent: Contrast.RGBA? = nil, colours: ThemeColours? = nil,
             installed: (String) -> Bool = FontProbe.isInstalled) -> MailInk {
        var ink = makeInk(dark || alwaysDark, increaseContrast, face(installed: installed))
        ink.themeID = id
        ink.askedDark = dark || alwaysDark
        let own = Contrast.RGBA(ink.accent)
        var accent = accent
        if let colours, !colours.isEmpty {
            let before = ink
            ink = ink.recoloured(colours)
            // New surfaces: the accent is fitted to them again, even when it is the theme's own.
            accent = AccentColour.parse(colours.accent) ?? accent ?? (ink == before ? nil : Contrast.RGBA(own.r, own.g, own.b))
        }
        if let accent { ink = ink.withAccent(accent) }
        return ink
    }

    /// False when the theme names a font this Mac doesn't have, so Settings can say how to get it.
    func hasItsFont(installed: (String) -> Bool = FontProbe.isInstalled) -> Bool {
        guard let font else { return true }
        return font.resolve(installed: installed).family != nil
    }
}

extension Color {
    /// A colour from a 0xRRGGBB value, for themes written from hex tokens.
    static func hex(_ value: UInt32, _ alpha: Double = 1) -> Color {
        Color(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
            .opacity(alpha)
    }
}

// MARK: - Type face

/// A theme's own font, and what it falls back to when the Mac doesn't have it.
struct ThemeFont: Sendable {
    /// The family names to look for, in order (a static install and a variable one name themselves differently).
    var families: [String]
    /// What is drawn when none is installed.
    var fallback: Font.Design
    /// Words for Settings when it is missing: where to get it.
    var howToGet: String
    /// Tracking and weights the face is drawn with, installed or not.
    var style: TypeFace

    func resolve(installed: (String) -> Bool) -> TypeFace {
        var face = style
        face.family = families.first(where: installed)
        face.design = face.family == nil ? fallback : .default
        return face
    }
}

/// The type face as it resolved: a family (nil for the system font), its design, tracking per style and weight changes.
struct TypeFace: Equatable, Sendable {
    var family: String?
    var design: Font.Design = .default
    /// Title tracking in points at the title size.
    var titleTracking: CGFloat = -0.2
    /// Bold headings are drawn at this weight instead (a face that reads heavier than the system font asks for less).
    var boldWeight: Font.Weight = .bold
    /// Regular text is drawn (and measured) at medium instead: a face set heavier throughout (Neubrutal).
    var mediumForRegular = false
    /// Every size is multiplied by this, drawn and measured alike: Settings' Text size. 1 draws every size as written.
    var sizeScale: CGFloat = 1

    /// The system font, as Classic draws it.
    static let system = TypeFace()

    func weight(_ weight: Font.Weight) -> Font.Weight {
        if mediumForRegular && weight == .regular { return .medium }
        return weight == .bold ? boldWeight : weight
    }

    func font(size: CGFloat, weight: Font.Weight) -> Font {
        let weight = self.weight(weight)
        let size = size * sizeScale
        if let family { return .custom(family, fixedSize: size).weight(weight) }
        if design == .default { return .system(size: size, weight: weight) }
        return .system(size: size, weight: weight, design: design)
    }

    /// The same face for AppKit, where text is measured for layout.
    func nsFont(size: CGFloat, weight: NSFont.Weight) -> NSFont {
        let size = size * sizeScale
        var mapped: NSFont.Weight = weight == .bold && boldWeight == .semibold ? .semibold : weight
        if mediumForRegular && mapped == .regular { mapped = .medium }
        if let family, let named = NSFontManager.shared.font(withFamily: family, traits: [], weight: Self.managerWeight(mapped), size: size) {
            return named
        }
        let system = NSFont.systemFont(ofSize: size, weight: mapped)
        let systemDesign: NSFontDescriptor.SystemDesign? = switch design {
        case .rounded: .rounded
        case .serif: .serif
        case .monospaced: .monospaced
        default: nil
        }
        if let systemDesign, let described = system.fontDescriptor.withDesign(systemDesign), let font = NSFont(descriptor: described, size: size) {
            return font
        }
        return system
    }

    /// NSFontManager's 0–15 weight scale.
    private static func managerWeight(_ weight: NSFont.Weight) -> Int {
        switch weight {
        case ..<NSFont.Weight.light: 3
        case ..<NSFont.Weight.regular: 4
        case ..<NSFont.Weight.medium: 5
        case ..<NSFont.Weight.semibold: 6
        case ..<NSFont.Weight.bold: 8
        default: 9
        }
    }
}

/// Which font families this Mac has, read once.
enum FontProbe {
    nonisolated(unsafe) private static var families: Set<String>?
    private static let lock = NSLock()

    static func isInstalled(_ family: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if families == nil { families = Set(NSFontManager.shared.availableFontFamilies) }
        return families?.contains(family) ?? false
    }
}

// MARK: - The window, for a theme that is always dark

/// Makes the window dark while an always-dark theme is worn (or light or dark as Settings' Appearance asks), and gives it back
/// the appearance it had (the system's, or the one a picture set) when nothing is asked any more.
struct ThemeWindowAppearance: NSViewRepresentable {
    /// True asks the window to be dark, false light, nil leaves it to the Mac.
    var dark: Bool?

    /// What a theme and the Appearance choice ask of the window together: a theme that is always dark wins.
    static func asked(theme: Theme, look: LookChoices) -> Bool? {
        if theme.alwaysDark { return true }
        switch look.appearance {
        case .system: return nil
        case .light: return false
        case .dark: return true
        }
    }

    func makeNSView(context: Context) -> Holder { Holder() }
    func updateNSView(_ view: Holder, context: Context) {
        view.dark = dark
        view.apply()
    }

    final class Holder: NSView {
        var dark: Bool?
        /// What the window had before it was asked for an appearance; nil while it isn't.
        private var before: NSAppearance??

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
        }

        func apply() {
            guard let window else { return }
            if let dark {
                if before == nil { before = .some(window.appearance) }
                window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            } else if let saved = before {
                window.appearance = saved
                before = nil
            }
        }
    }
}

// MARK: - The Look, laid over a theme

/// A Look row a theme can decide for itself.
enum LookPart: Sendable {
    case appearance, corners, surface, selection
}

extension MailInk {
    /// True when this ink's theme decides a part itself: a theme that is always dark, or one that draws its own square shapes
    /// (dots, switches and marks square whatever the radii, so other corners would only half apply), or printed/loud blocks
    /// whose surface and selection are structural. Settings shows that row as the theme's, and `wearing` leaves it alone, so
    /// the row and what is drawn always agree.
    func fixes(_ part: LookPart) -> Bool {
        switch part {
        case .appearance: Theme.named(themeID).alwaysDark
        case .corners: style.squareShapes
        case .surface: style.flood != nil || style.loud != nil
        case .selection: style.flood != nil || style.loud != nil
        }
    }

    /// This ink with Settings' Look laid over it: another face for every role, every size scaled (drawn and measured alike),
    /// other corners, surface treatment, row selection, elevation depth and list dividers where the theme doesn't fix them.
    /// The standard Look returns it unchanged. Light or dark and contrast are chosen before the ink is made (`Inked`).
    func wearing(_ look: LookChoices) -> MailInk {
        guard look != .standard else { return self }
        var ink = self
        if let design = look.font.design {
            ink.face.family = nil
            ink.face.design = design
            // The face picked is every role's: a role the theme sets in serif would otherwise keep it.
            ink.style.serifRoles = []
        }
        ink.face.sizeScale = CGFloat(look.textSize.scale)
        if !fixes(.corners), let radius = look.corners.radius { ink.radius = radius }

        // Surface treatment: solid opaque paper, frosted glass over a subtle ambient wash, or crisp architectural rules.
        if !fixes(.surface) {
            switch look.surface {
            case .theme:
                break
            case .solid:
                ink.sheet.glass = nil
                if case .wash(let base, _) = ink.ground { ink.ground = .flat(base) }
                ink.style.cards = .filled
                if Contrast.RGBA(ink.card).a < 0.01 { ink.card = ink.wash }
            case .glass:
                ink.style.cards = .filled
                if Contrast.RGBA(ink.card).a < 0.01 { ink.card = ink.wash }
                if !ink.increaseContrast, ink.sheet.glass == nil {
                    let base = Contrast.RGBA(ink.ground.base).over(.init(1, 1, 1))
                    let accent = Contrast.RGBA(ink.accent).over(base)
                    // Keep the glow luminous in light mode (never darker than `base`) and deep in dark mode so
                    // every word colour that already reads on `base` keeps >= 4.5:1 across the frosted wash.
                    let mix = ink.isDark ? 0.10 : 0.06
                    let lift: Double = ink.isDark ? -0.01 : 0.025
                    let tintA = Contrast.RGBA(
                        min(1, max(0, base.r + (accent.r - base.r) * mix + lift)),
                        min(1, max(0, base.g + (accent.g - base.g) * mix + lift)),
                        min(1, max(0, base.b + (accent.b - base.b) * mix + lift))
                    )
                    let tintB = Contrast.RGBA(
                        min(1, max(0, base.r + (ink.isDark ? 0.015 : 0.02))),
                        min(1, max(0, base.g + (ink.isDark ? 0.010 : 0.02))),
                        min(1, max(0, base.b + (ink.isDark ? 0.025 : 0.03)))
                    )
                    if case .flat = ink.ground {
                        ink.ground = .wash(base: ink.ground.base, stops: [
                            WashStop(color: tintA.color, center: .topLeading, size: CGSize(width: 0.85, height: 0.7)),
                            WashStop(color: tintB.color, center: .bottomTrailing, size: CGSize(width: 0.8, height: 0.7)),
                        ])
                    }
                    ink.sheet.glass = ink.paper.opacity(ink.isDark ? 0.72 : 0.68)
                    ink.sheet.edge = ink.isDark ? .white.opacity(0.14) : .white.opacity(0.84)
                    ink.sheet.edgeWidth = 0.8
                }
            case .ruled:
                ink.sheet.glass = nil
                if case .wash(let base, _) = ink.ground { ink.ground = .flat(base) }
                ink.style.cards = .ruled
                ink.sheet.shadows = []
                ink.objectShadows = []
            }
        }

        // Row and chip selection style.
        if !fixes(.selection) {
            switch look.selection {
            case .theme:
                break
            case .wash:
                ink.style.selection = .wash
                ink.style.knockout = false
            case .bar:
                ink.style.selection = .bar
                ink.style.knockout = false
            case .inverted:
                ink.style.selection = .inverted
                ink.style.knockout = true
            }
        }

        // Shadow depth across sheets, rows, floating cards and modals.
        switch look.depth {
        case .theme:
            break
        case .flat:
            ink.sheet.shadows = []
            ink.objectShadows = []
            ink.style.hardShadow = nil
            ink.floatingShadows = [ShadowLayer(color: ink.shadow.opacity(ink.isDark ? 0.32 : 0.08), radius: 6, y: 2)]
            ink.modalShadows = [ShadowLayer(color: ink.shadow.opacity(ink.isDark ? 0.42 : 0.12), radius: 12, y: 4)]
        case .soft:
            ink.style.hardShadow = nil
            ink.sheet.shadows = [ShadowLayer(color: ink.shadow.opacity(ink.isDark ? 0.30 : 0.07), radius: 14, y: 5)]
            ink.objectShadows = [ShadowLayer(color: ink.shadow.opacity(ink.isDark ? 0.32 : 0.08), radius: 6, y: 2)]
            ink.floatingShadows = [
                ShadowLayer(color: ink.shadow.opacity(ink.isDark ? 0.48 : 0.14), radius: 18, y: 7),
                ShadowLayer(color: ink.shadow.opacity(ink.isDark ? 0.24 : 0.05), radius: 2, y: 1),
            ]
            ink.modalShadows = [
                ShadowLayer(color: ink.shadow.opacity(ink.isDark ? 0.56 : 0.20), radius: 28, y: 14),
                ShadowLayer(color: ink.shadow.opacity(ink.isDark ? 0.26 : 0.05), radius: 3, y: 2),
            ]
        case .elevated:
            ink.style.hardShadow = nil
            ink.sheet.shadows = [ShadowLayer(color: ink.shadow.opacity(ink.isDark ? 0.48 : 0.13), radius: 28, y: 14)]
            ink.objectShadows = [ShadowLayer(color: ink.shadow.opacity(ink.isDark ? 0.52 : 0.16), radius: 12, y: 6)]
            ink.floatingShadows = [
                ShadowLayer(color: ink.shadow.opacity(ink.isDark ? 0.24 : 0.05), radius: 2, y: 2),
                ShadowLayer(color: ink.shadow.opacity(ink.isDark ? 0.58 : 0.18), radius: 20, y: 14, inset: 8),
                ShadowLayer(color: ink.shadow.opacity(ink.isDark ? 0.52 : 0.18), radius: 34, y: 28, inset: 22),
            ]
            ink.modalShadows = [
                ShadowLayer(color: ink.shadow.opacity(ink.isDark ? 0.68 : 0.26), radius: 38, y: 20),
                ShadowLayer(color: ink.shadow.opacity(ink.isDark ? 0.36 : 0.09), radius: 6, y: 3),
            ]
        }

        // Hairlines between mail list rows.
        switch look.dividers {
        case .theme: break
        case .shown: ink.style.rowRules = true
        case .hidden: ink.style.rowRules = false
        }

        return ink
    }
}

extension LookFont {
    /// The system design worn in place of the theme's face; nil keeps the theme's.
    var design: Font.Design? {
        switch self {
        case .theme: nil
        case .system: .default
        case .rounded: .rounded
        case .serif: .serif
        case .mono: .monospaced
        }
    }
}

extension LookCorners {
    /// The radii worn in place of the theme's; nil keeps the theme's.
    var radius: RadiusScale? {
        switch self {
        case .theme: nil
        case .square: RadiusScale(compact: 0, control: 0, card: 0, box: 0, sheet: 0, modal: 0)
        case .soft: RadiusScale(compact: 5, control: 7, card: 9, box: 10, sheet: 12, modal: 14)
        case .round: RadiusScale(compact: 10, control: 14, card: 18, box: 20, sheet: 24, modal: 26)
        }
    }
}

// MARK: - Ground, radii, depth

/// What the window is laid on: a flat colour, or a soft wash of colours from the corners over a base.
enum Ground: Equatable {
    case flat(Color)
    case wash(base: Color, stops: [WashStop])

    var base: Color {
        switch self {
        case .flat(let colour): colour
        case .wash(let base, _): base
        }
    }
}

/// One corner of a wash: a colour fading out from `center` over an ellipse `size` of the window's width and height.
struct WashStop: Equatable {
    var color: Color
    var center: UnitPoint
    var size: CGSize
}

/// Corner radii. Nested shapes: inner = outer minus the padding between them.
struct RadiusScale: Equatable {
    /// Compact (28) controls, chips, a word's hover fill, key caps, event blocks and all-day chips.
    var compact: CGFloat
    /// 36-tall controls, list and sidebar rows, the search box, dropdowns, the toolbar group's cells.
    var control: CGFloat
    /// In-flow cards (brief, info card, banner, task row) and the toolbar group.
    var card: CGFloat
    /// Writing boxes and floating cards (event card and form, snooze menu, toast).
    var box: CGFloat
    /// The reading and calendar sheets.
    var sheet: CGFloat
    /// The command bar and the key sheet.
    var modal: CGFloat

    /// Woozy Todo's ThemeShape values.
    static let classic = RadiusScale(compact: 7, control: 10, card: 12, box: 14, sheet: 16, modal: 24)
}

/// One shadow. `inset` draws it from a shape that much smaller than the card, which is how a CSS negative spread is drawn.
struct ShadowLayer: Equatable {
    var color: Color
    var radius: CGFloat
    var x: CGFloat = 0
    var y: CGFloat
    var inset: CGFloat = 0
}

/// A sheet's edge and shadows, and its fill when it isn't `paper`: a see-through glass the ground shows through.
struct SheetLook: Equatable {
    var edge: Color
    var edgeWidth: CGFloat
    var shadows: [ShadowLayer]
    /// Nil: the sheet is `paper`. Otherwise drawn over the ground, so a theme can make its sheets glass.
    var glass: Color? = nil
    /// True: the edge is drawn over the sheet's contents as well, so strips that cover the sheet never break the line.
    var edgeOnTop = false
}

/// A theme's own toast: Classic leaves it nil and the toast is a floating card in the usual ink.
struct ToastColours: Equatable {
    var fill: Color
    var text: Color
    var action: Color
    var danger: Color
    var done: Color
    var edge: Color
}

extension View {
    /// Up to four shadow layers, in order. Layers with an inset are drawn from a smaller shape of `shape` behind the content,
    /// so the content must be opaque.
    @ViewBuilder func shadows(_ layers: [ShadowLayer], shape: some InsettableShape) -> some View {
        let plain = layers.filter { $0.inset == 0 }
        let inset = layers.filter { $0.inset != 0 }
        if inset.isEmpty {
            plainShadows(plain)
        } else {
            background {
                ZStack {
                    ForEach(Array(inset.enumerated()), id: \.offset) { _, layer in
                        shape.inset(by: layer.inset).fill(.black)
                            .shadow(color: layer.color, radius: layer.radius, x: layer.x, y: layer.y)
                    }
                }
            }
            .plainShadows(plain)
        }
    }

    @ViewBuilder private func plainShadows(_ layers: [ShadowLayer]) -> some View {
        switch layers.count {
        case 0: self
        case 1: shadow(layers[0])
        case 2: shadow(layers[0]).shadow(layers[1])
        case 3: shadow(layers[0]).shadow(layers[1]).shadow(layers[2])
        default: shadow(layers[0]).shadow(layers[1]).shadow(layers[2]).shadow(layers[3])
        }
    }

    private func shadow(_ layer: ShadowLayer) -> some View {
        shadow(color: layer.color, radius: layer.radius, x: layer.x, y: layer.y)
    }
}

// MARK: - The ground, drawn

/// The window's ground: the theme's flat colour or its wash. Over a wash, a patch (a header that rows scroll under) draws the
/// same wash lined up with the window, so it reads as the ground and not as a band.
struct GroundFill: View {
    /// A patch inside the window rather than the whole window.
    var patch = false
    @Environment(\.ink) private var ink
    @Environment(\.groundFrame) private var groundFrame

    var body: some View {
        switch ink.ground {
        case .flat(let colour):
            colour
        case .wash(let base, let stops):
            if patch {
                GeometryReader { proxy in
                    let frame = proxy.frame(in: .global)
                    Wash(base: base, stops: stops)
                        .frame(width: groundFrame.width, height: groundFrame.height)
                        .offset(x: groundFrame.minX - frame.minX, y: groundFrame.minY - frame.minY)
                }
                .clipped()
                // Clipping hides the wash past the patch but not its hit area: a window-sized wash in a header would
                // take every click meant for the rows under it.
                .allowsHitTesting(false)
            } else {
                Wash(base: base, stops: stops)
            }
        }
    }
}

/// What a sheet is drawn in, for a strip on it that covers what scrolls under (a toolbar, the Today strip's list): `paper`,
/// or over a glass sheet the same ground and glass lined up with the window, so the strip doesn't show as a solid band.
struct SheetFill: View {
    @Environment(\.ink) private var ink

    var body: some View {
        if let glass = ink.sheet.glass {
            ZStack {
                GroundFill(patch: true)
                glass
            }
        } else {
            ink.paper
        }
    }
}

/// A base colour with each stop fading to nothing across its ellipse.
/// Rendered once into a modest cached 256×256 `CGImage` and scaled smoothly by the GPU, avoiding duplicated
/// full-window Retina `.drawingGroup()` Metal textures and resize rasterization stalls.
struct Wash: View {
    var base: Color
    var stops: [WashStop]

    var body: some View {
        if let image = WashCache.image(base: base, stops: stops) {
            Image(decorative: image, scale: 1)
                .resizable()
                .interpolation(.high)
        } else {
            base
        }
    }
}

private enum WashCache {
    private struct Key: Equatable {
        var base: Contrast.RGBA
        var stops: [StopKey]
    }

    private struct StopKey: Equatable {
        var color: Contrast.RGBA
        var centerX: CGFloat
        var centerY: CGFloat
        var width: CGFloat
        var height: CGFloat
    }

    private nonisolated(unsafe) static var cache: [(key: Key, image: CGImage)] = []
    private static let lock = NSLock()
    private static let dimension = 256

    static func image(base: Color, stops: [WashStop]) -> CGImage? {
        let baseRGBA = Contrast.RGBA(base)
        let stopKeys = stops.map {
            StopKey(color: Contrast.RGBA($0.color), centerX: $0.center.x, centerY: $0.center.y, width: $0.size.width, height: $0.size.height)
        }
        let key = Key(base: baseRGBA, stops: stopKeys)
        lock.lock()
        if let hit = cache.first(where: { $0.key == key }) {
            lock.unlock()
            return hit.image
        }
        lock.unlock()

        guard let rendered = render(base: baseRGBA, stops: stopKeys) else { return nil }
        lock.lock()
        if cache.count >= 24 { cache.removeFirst() }
        cache.append((key, rendered))
        lock.unlock()
        return rendered
    }

    private static func render(base: Contrast.RGBA, stops: [StopKey]) -> CGImage? {
        let size = dimension
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let w = CGFloat(size), h = CGFloat(size)
        // Flip Y so (0, 0) is top-left, matching SwiftUI's UnitPoint.
        ctx.translateBy(x: 0, y: h)
        ctx.scaleBy(x: 1, y: -1)
        ctx.setFillColor(CGColor(colorSpace: space, components: [base.r, base.g, base.b, base.a])!)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        for stop in stops {
            let rx = w * stop.width
            let ry = h * stop.height
            guard rx > 0, ry > 0 else { continue }
            let startColor = CGColor(colorSpace: space, components: [stop.color.r, stop.color.g, stop.color.b, stop.color.a])!
            let endColor = CGColor(colorSpace: space, components: [stop.color.r, stop.color.g, stop.color.b, 0])!
            guard let gradient = CGGradient(colorsSpace: space, colors: [startColor, endColor] as CFArray, locations: [0, 0.7]) else { continue }
            ctx.saveGState()
            ctx.translateBy(x: w * stop.centerX, y: h * stop.centerY)
            ctx.scaleBy(x: 1, y: ry / max(rx, 1))
            ctx.drawRadialGradient(gradient, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: rx, options: [])
            ctx.restoreGState()
        }
        return ctx.makeImage()
    }
}

extension EnvironmentValues {
    /// Where the window's ground is drawn, for a ground patch to line its wash up with it.
    @Entry var groundFrame: CGRect = .zero
}

// MARK: - Contrast

/// WCAG 2 contrast, for the tests that hold every theme's text to 4.5:1 on its grounds.
enum Contrast {
    /// sRGB components 0–1 and alpha.
    struct RGBA: Equatable {
        var r: Double, g: Double, b: Double, a: Double

        init(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) {
            self.r = r; self.g = g; self.b = b; self.a = a
        }

        init(_ color: Color) {
            let ns = NSColor(color).usingColorSpace(.sRGB) ?? .black
            self.init(Double(ns.redComponent), Double(ns.greenComponent), Double(ns.blueComponent), Double(ns.alphaComponent))
        }

        /// This colour laid over an opaque one.
        func over(_ ground: RGBA) -> RGBA {
            RGBA(r * a + ground.r * (1 - a), g * a + ground.g * (1 - a), b * a + ground.b * (1 - a), 1)
        }

        var luminance: Double {
            func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
        }
    }

    /// The ratio of text over a ground; both may be see-through and are laid over `under` (opaque) first.
    static func ratio(_ text: RGBA, on ground: RGBA, under: RGBA = RGBA(1, 1, 1)) -> Double {
        let back = ground.over(under)
        let front = text.over(back)
        let (l1, l2) = (front.luminance, back.luminance)
        return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
    }

    /// One pair to check: words of `text` on `ground`, laid over `under`.
    struct Pair {
        var name: String
        var text: Color
        var ground: Color
        var under: Color
        var minimum: Double = 4.5

        var ratio: Double { Contrast.ratio(RGBA(text), on: RGBA(ground), under: RGBA(under)) }
    }

    /// Every place body text sits in a theme: the ground (its base and each wash stop), the sheet, raised cards, in-flow
    /// cards, chips, and the toast.
    static func pairs(_ ink: MailInk) -> [Pair] {
        var grounds: [(String, Color, Color)] = [("ground", ink.ground.base, ink.ground.base), ("paper", ink.paper, ink.paper),
                                                 ("raised", ink.raised, ink.raised), ("card", ink.card, ink.paper),
                                                 ("card on ground", ink.card, ink.ground.base),
                                                 ("selection", ink.selection, ink.paper), ("open row", ink.paper, ink.paper)]
        if case .wash(let base, let stops) = ink.ground {
            for (index, stop) in stops.enumerated() {
                let solid = Color(nsColor: blend(stop.color, over: base))
                grounds.append(("wash \(index + 1)", solid, solid))
            }
        }
        var pairs: [Pair] = []
        // A picked chip carries only plain words, and a banner on the ground plain words and an accent doing-word (its tone
        // is a dot), so those two are held to what they show; everywhere else red and amber words appear too.
        for (name, ground, under) in grounds {
            pairs.append(Pair(name: "primary on \(name)", text: ink.primary, ground: ground, under: under))
            pairs.append(Pair(name: "secondary on \(name)", text: ink.secondary, ground: ground, under: under))
            if name == "selection" { continue }
            pairs.append(Pair(name: "accent words on \(name)", text: ink.accentText, ground: ground, under: under))
            if name == "card on ground" { continue }
            pairs.append(Pair(name: "red on \(name)", text: ink.red, ground: ground, under: under))
            pairs.append(Pair(name: "amber on \(name)", text: ink.amber, ground: ground, under: under))
        }
        pairs.append(Pair(name: "words on accent", text: ink.onAccent, ground: ink.accent, under: ink.paper))
        // An inverted block (the open row in a style that inverts it) draws its words inverted on the ink.
        if ink.style.selection == .inverted, ink.style.knockout {
            pairs += knockoutPairs(ink)
        } else if ink.style.selection == .inverted {
            let block = Color(nsColor: blend(ink.primary, over: ink.paper))
            for (name, words) in [("words", ink.primary), ("notes", ink.secondary)] {
                let c = Contrast.RGBA(words)
                let flipped = Color(red: 1 - c.r, green: 1 - c.g, blue: 1 - c.b).opacity(c.a)
                pairs.append(Pair(name: "\(name) on an inverted block", text: flipped, ground: block, under: block))
            }
        }
        // A glass sheet is checked over the ground's base and every wash stop under it: its lightest and darkest.
        if let glass = ink.sheet.glass {
            var unders: [(String, Color)] = [("base", ink.ground.base)]
            if case .wash(let base, let stops) = ink.ground {
                unders += stops.enumerated().map { ("wash \($0.offset + 1)", Color(nsColor: blend($0.element.color, over: base))) }
            }
            for (name, under) in unders {
                let solid = Color(nsColor: blend(glass, over: under))
                for (word, colour) in [("primary", ink.primary), ("secondary", ink.secondary), ("accent words", ink.accentText),
                                       ("red", ink.red), ("amber", ink.amber)] {
                    pairs.append(Pair(name: "\(word) on glass over \(name)", text: colour, ground: solid, under: solid))
                }
                let card = Color(nsColor: blend(ink.card, over: Color(nsColor: blend(glass, over: under))))
                pairs.append(Pair(name: "primary on a card on glass over \(name)", text: ink.primary, ground: card, under: card))
                pairs.append(Pair(name: "secondary on a card on glass over \(name)", text: ink.secondary, ground: card, under: card))
            }
        }
        if let toast = ink.toast {
            pairs.append(Pair(name: "toast words", text: toast.text, ground: toast.fill, under: toast.fill))
            pairs.append(Pair(name: "toast action", text: toast.action, ground: toast.fill, under: toast.fill))
            pairs.append(Pair(name: "toast danger", text: toast.danger, ground: toast.fill, under: toast.fill))
        }
        pairs += printPairs(ink)
        pairs += loudPairs(ink)
        return pairs
    }

    private static func blend(_ top: Color, over base: Color) -> NSColor {
        let mixed = RGBA(top).over(RGBA(base))
        return NSColor(srgbRed: mixed.r, green: mixed.g, blue: mixed.b, alpha: 1)
    }
}

extension Contrast {
    /// An inverted block that knocks its words out to paper (`ThemeStyle.knockout`): the paper's colour, and the notes' share
    /// of it, on the ink.
    static func knockoutPairs(_ ink: MailInk) -> [Pair] {
        let block = Color(nsColor: blend(ink.primary, over: ink.paper))
        let notes = RGBA(ink.secondary).a
        return [Pair(name: "words knocked out of a block", text: ink.paper, ground: block, under: block),
                Pair(name: "notes knocked out of a block", text: ink.paper.opacity(notes), ground: block, under: block)]
    }
}
