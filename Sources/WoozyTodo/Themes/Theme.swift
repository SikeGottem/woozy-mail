// The Theme value: everything visual the panel and pill draw with (colour, type, shape, surface, row dress, motion, glyphs), read from the environment by every view.
import AppKit
import SwiftUI
import WoozyTodoCore

/// One complete look. Views never hard-code a colour, font, radius, shadow or spring: they ask this. Where a theme needs a different
/// structure (a bracket tick, a sticker chip) the view switches on one of the small enums below; themes never ship copies of views.
struct Theme: Identifiable, Equatable {
    /// Stored in the preferences under `ThemeStore.key`. Never change a shipped theme's id: it's what his choice is saved as.
    let id: String
    /// What the settings window calls it.
    let name: String
    var appearance: ThemeAppearance = .matchSystem
    var palette: ThemePalette
    var type: ThemeType
    var shape: ThemeShape
    var surface: SurfaceStyle
    var dress: ThemeDress
    var motion: MotionPersonality
    var glyphs: ThemeGlyphs = ThemeGlyphs()
    /// Row height, card, tick, header height, gutter and the gaps between groups and blocks. Defaults are the panel's own rhythm.
    var layout: ThemeLayout = .standard
    /// Decorative layers behind the panel's and the pill's content (gradients, grids, stars, a horizon, grain...). Off by default.
    var scenery: ThemeScenery = .none
    /// Glow, and the short effect played when a task is ticked. Off by default.
    var effects: ThemeEffects = .none
    /// The panel's skeleton (step 5): heading, row container, group presentation, capture field, row content and pill arrangement.
    /// Defaults to the panel's own layout.
    var structure: ThemeStructure = .standard
    /// The family it is listed under in Settings, which also decides its layout and shape: see `inFamily`.
    var family: ThemeFamily = .everyday

    /// The colours to draw with, for this appearance and contrast setting. A single-appearance theme ignores the system's.
    func ink(dark systemDark: Bool, increaseContrast: Bool) -> Ink {
        let dark = appearance.isDark(system: systemDark)
        var ink = palette.roles(dark: dark, increaseContrast: increaseContrast)
        ink.hairlineWidth = increaseContrast ? shape.hairlineContrast : shape.hairline
        return ink
    }

    /// An SF Symbol's font at a point size, in this theme's glyph scale.
    func symbolFont(_ size: CGFloat, _ weight: Font.Weight) -> Font {
        let scaled = size * glyphs.symbolScale
        return .system(size: scaled, weight: type.weights.resolve(weight))
    }

    /// The theme the measuring code and `Motion` read. `ThemeStore` keeps it equal to the theme it puts in the environment, and the
    /// snapshot renderer sets it per render. Main-thread state, like `Motion.reduce`.
    /// Setting it also sets the layout rhythm and the skeleton's numbers every measure reads (`StageGeometry.rhythm`, `.structure`).
    /// Counts changes to `active`, so measurements cached in one theme's type are never used in another's.
    nonisolated(unsafe) static var activeGeneration = 0
    nonisolated(unsafe) static var active: Theme = .classic {
        didSet {
            // Anything measured in the old type is stale now (`TextMeasure`'s caches).
            activeGeneration &+= 1
            StageGeometry.rhythm = active.layout.clamped
            StageGeometry.structure = active.structure.metrics(active)
        }
    }
}

/// A theme's layout rhythm: row height, card height, tick size, group header height, gutter, gap between groups and between blocks.
/// The same type the measuring code reads (`StageGeometry.rhythm`), named here so a theme file needs nothing but SwiftUI.
typealias ThemeLayout = StageGeometry.Rhythm

// MARK: - Appearance

enum ThemeAppearance: Equatable {
    /// Light or dark with the system.
    case matchSystem
    case alwaysLight
    case alwaysDark

    func isDark(system: Bool) -> Bool {
        switch self {
        case .matchSystem: system
        case .alwaysLight: false
        case .alwaysDark: true
        }
    }

    /// The scheme the theme forces on the views under it, when it forces one.
    var forcedScheme: ColorScheme? {
        switch self {
        case .matchSystem: nil
        case .alwaysLight: .light
        case .alwaysDark: .dark
        }
    }
}

// MARK: - Colour

/// A theme's colours: one complete `Ink` for each of light, dark, and both with Increase Contrast on.
struct ThemePalette: Equatable {
    var light: Ink
    var dark: Ink
    var lightContrast: Ink
    var darkContrast: Ink

    func roles(dark isDark: Bool, increaseContrast: Bool) -> Ink {
        switch (isDark, increaseContrast) {
        case (false, false): light
        case (true, false): dark
        case (false, true): lightContrast
        case (true, true): darkContrast
        }
    }
}

// MARK: - Type

/// Which voice a piece of text speaks in. A theme can set titles in a serif and keep the chrome in sans.
enum TypeRole: Equatable {
    /// The panel's one heading.
    case heading
    /// Task titles, the pill's line, and anything he reads as content.
    case content
    /// Group labels, buttons, dates, counts and the facts under a title.
    case chrome
}

extension TypeStyle {
    /// The role text in this style speaks in unless a call site says otherwise.
    var defaultRole: TypeRole {
        switch self {
        case .title: .heading
        case .body: .content
        case .note: .chrome
        }
    }
}

enum FontFamily: Equatable {
    case system
    case rounded
    case serif
    case monospaced
    /// A font that ships with macOS, by PostScript or family name, and the system design to use if it isn't installed.
    case named(String, fallback: SystemDesign)

    enum SystemDesign: Equatable { case system, rounded, serif, monospaced }

    /// The installed font this resolves to, or its fallback design.
    fileprivate var resolvedDesign: SystemDesign {
        switch self {
        case .system: .system
        case .rounded: .rounded
        case .serif: .serif
        case .monospaced: .monospaced
        case .named(_, let fallback): fallback
        }
    }

    fileprivate var installedName: String? {
        if case .named(let name, _) = self, NSFont(name: name, size: 12) != nil { return name }
        return nil
    }
}

/// How a label's words are cased. Only labels: a task's own title is always as he typed it.
enum LabelCase: Equatable, CaseIterable {
    case asTyped, lowercase, uppercase

    func apply(_ text: String) -> String {
        switch self {
        case .asTyped: text
        case .lowercase: text.lowercased()
        case .uppercase: text.uppercased()
        }
    }
}

/// Where digits are fixed-width.
enum DigitStyle: Equatable, CaseIterable {
    /// Only where numbers stack or tick: dates, timers, counts.
    case alignedOnly
    /// Every number in the theme.
    case tabularEverywhere
}

struct ThemeType: Equatable {
    var heading: FontFamily = .system
    var content: FontFamily = .system
    var chrome: FontFamily = .system

    struct Sizes: Equatable {
        var title: CGFloat
        var body: CGFloat
        var note: CGFloat
    }
    var sizes: Sizes
    /// Extra space between wrapped lines, per style.
    var lineSpacing: Sizes
    /// One body line to the next, and the height of a body line's own words: the pill title's landing and the flights use these.
    var bodyLineStep: CGFloat
    var firstLineHeight: CGFloat

    /// What each asked-for weight is drawn at. A theme can draw everything a step heavier, or flatten emphasis.
    struct Weights: Equatable {
        var regular: Font.Weight = .regular
        var medium: Font.Weight = .medium
        var semibold: Font.Weight = .semibold
        var bold: Font.Weight = .bold

        func resolve(_ weight: Font.Weight) -> Font.Weight {
            switch weight {
            case .regular: regular
            case .medium: medium
            case .semibold: semibold
            case .bold: bold
            default: weight
            }
        }
    }
    var weights = Weights()
    var labelCase: LabelCase = .asTyped
    var digits: DigitStyle = .alignedOnly

    /// Extra space after every character, in points, per role. 0 is the font's own spacing. Measured exactly (`TextMeasure` adds the
    /// same kern), so tracked titles never clip. Sensible: -0.5 to 2; uppercase labels look right at 0.5 to 1.5.
    struct Tracking: Equatable {
        var heading: CGFloat = 0
        var content: CGFloat = 0
        var chrome: CGFloat = 0
    }
    var tracking = Tracking()
    /// The "Today" heading filled with a two-colour gradient, leading to trailing. Nil is plain primary ink. Both colours must reach
    /// 4.5:1 on the theme's grounds (the contrast test checks them). Dropped under Increase Contrast.
    var headingGradient: HeadingGradient?
    /// Button titles (Undo, Later, Start, Approve...) in `labelCase` too. Off keeps them as written, as every theme before step 4 did.
    var casesButtons = false
    /// What a cut title ends with. Some families space "\u{2026}" widely (Avenir Next); "..." or "\u{2009}\u{2026}" can read better.
    var ellipsis = "\u{2026}"

    /// A button's words: in `labelCase` when the theme cases buttons, as written otherwise.
    func buttonTitle(_ title: String) -> String { casesButtons ? labelCase.apply(title) : title }

    func tracking(_ role: TypeRole) -> CGFloat {
        switch role {
        case .heading: tracking.heading
        case .content: tracking.content
        case .chrome: tracking.chrome
        }
    }

    /// The attributes words are measured with: the font, and the role's tracking as kern when there is any.
    func attributes(_ font: NSFont, role: TypeRole) -> [NSAttributedString.Key: Any] {
        let kern = tracking(role)
        return kern == 0 ? [.font: font] : [.font: font, .kern: kern]
    }

    /// tan(12 degrees): the slant of an oblique drawn for a family with no italic face.
    static let obliqueSlant: CGFloat = 0.21
    /// How far an oblique's tops lean past its upright width, at a point size.
    static func obliqueOverhang(_ size: CGFloat) -> CGFloat { ceil(size * 1.2 * obliqueSlant) }

    /// `hasItalic`, remembered per family and size: views ask on every draw.
    func hasItalicCached(_ style: TypeStyle, role: TypeRole) -> Bool {
        let key = "\(family(role))|\(size(style))"
        if let known = ItalicCache.known[key] { return known }
        let value = hasItalic(style, role: role)
        ItalicCache.known[key] = value
        return value
    }

    /// Whether a role's family has a real italic face. Without one, italic words are drawn and measured with an oblique slant.
    func hasItalic(_ style: TypeStyle, role: TypeRole) -> Bool {
        let upright = nsFont(style, .regular, role: role)
        let slanted = nsFont(style, .regular, role: role, italic: true)
        return slanted.fontDescriptor.symbolicTraits.contains(.italic) || slanted.fontName != upright.fontName
    }

    func family(_ role: TypeRole) -> FontFamily {
        switch role {
        case .heading: heading
        case .content: content
        case .chrome: chrome
        }
    }

    func size(_ style: TypeStyle) -> CGFloat {
        switch style {
        case .title: sizes.title
        case .body: sizes.body
        case .note: sizes.note
        }
    }

    func lineSpacing(_ style: TypeStyle) -> CGFloat {
        switch style {
        case .title: lineSpacing.title
        case .body: lineSpacing.body
        case .note: lineSpacing.note
        }
    }

    /// The SwiftUI font for a style. The system family is exactly `.system(size:weight:)`, so Classic draws what it always has.
    func font(_ style: TypeStyle, _ weight: Font.Weight, role: TypeRole, italic: Bool = false) -> Font {
        // A named font is drawn with the very NSFont it's measured with: SwiftUI's own weight matching for a custom font doesn't
        // always pick the face AppKit does (Georgia at medium draws bold), and a title measured in one face and drawn in another clips.
        if family(role).installedName != nil {
            return Font(nsFont(style, weight, role: role, digits: digits == .tabularEverywhere, italic: italic))
        }
        var font = baseFont(style, weight, role: role)
        if italic { font = font.italic() }
        // Only when the theme asks: Classic's fonts stay exactly what they were.
        return digits == .tabularEverywhere ? font.monospacedDigit() : font
    }

    private func baseFont(_ style: TypeStyle, _ weight: Font.Weight, role: TypeRole) -> Font {
        let size = size(style)
        let weight = weights.resolve(weight)
        switch family(role).resolvedDesign {
        case .system: return .system(size: size, weight: weight)
        case .rounded: return .system(size: size, weight: weight, design: .rounded)
        case .serif: return .system(size: size, weight: weight, design: .serif)
        case .monospaced: return .system(size: size, weight: weight, design: .monospaced)
        }
    }

    /// The AppKit font the same words are measured with before layout. Must match `font` or titles clip. `italic` is for words the view
    /// sets with `.italic()`.
    func nsFont(_ style: TypeStyle, _ weight: Font.Weight, role: TypeRole, digits fixedDigits: Bool = false, italic: Bool = false) -> NSFont {
        let size = size(style)
        let nsWeight = Self.nsWeight(weights.resolve(weight))
        let family = family(role)
        let fixedDigits = fixedDigits || digits == .tabularEverywhere
        var base: NSFont
        if let name = family.installedName, let named = NSFont(name: name, size: size) {
            base = NSFontManager.shared.convert(named, toHaveTrait: nsWeight.rawValue >= NSFont.Weight.semibold.rawValue ? .boldFontMask : [])
        } else {
            switch family.resolvedDesign {
            case .system:
                // Exactly what the panel has always measured with.
                if !italic { return fixedDigits ? .monospacedDigitSystemFont(ofSize: size, weight: nsWeight) : .systemFont(ofSize: size, weight: nsWeight) }
                base = .systemFont(ofSize: size, weight: nsWeight)
            case .rounded: base = Self.designed(.rounded, size: size, weight: nsWeight)
            case .serif: base = Self.designed(.serif, size: size, weight: nsWeight)
            case .monospaced:
                if !italic { return .monospacedSystemFont(ofSize: size, weight: nsWeight) }
                base = .monospacedSystemFont(ofSize: size, weight: nsWeight)
            }
        }
        if italic, let slanted = Self.italic(base) { base = slanted }
        return fixedDigits ? Self.tabular(base) : base
    }

    /// The same face and weight with the italic trait, as SwiftUI's `.italic()` draws it.
    private static func italic(_ font: NSFont) -> NSFont? {
        NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
    }

    private static func designed(_ design: NSFontDescriptor.SystemDesign, size: CGFloat, weight: NSFont.Weight) -> NSFont {
        let system = NSFont.systemFont(ofSize: size, weight: weight)
        guard let descriptor = system.fontDescriptor.withDesign(design) else { return system }
        return NSFont(descriptor: descriptor, size: size) ?? system
    }

    private static func tabular(_ font: NSFont) -> NSFont {
        let descriptor = font.fontDescriptor.addingAttributes([.featureSettings: [[
            NSFontDescriptor.FeatureKey.typeIdentifier: kNumberSpacingType,
            NSFontDescriptor.FeatureKey.selectorIdentifier: kMonospacedNumbersSelector,
        ]]])
        return NSFont(descriptor: descriptor, size: font.pointSize) ?? font
    }

    /// The panel has only ever measured at these three; anything else measures as regular, as before.
    static func nsWeight(_ weight: Font.Weight) -> NSFont.Weight {
        switch weight {
        case .semibold: .semibold
        case .medium: .medium
        case .bold: .bold
        case .heavy: .heavy
        case .black: .black
        case .light: .light
        case .thin: .thin
        case .ultraLight: .ultraLight
        default: .regular
        }
    }
}

private enum ItalicCache {
    nonisolated(unsafe) static var known: [String: Bool] = [:]
}

// MARK: - Shape

/// The mark a task is ticked with. Every style sits in the same 44 x row-height button.
enum TickStyle: Equatable, CaseIterable {
    case circle
    case roundedSquare
    case square
    /// `[ ]` and `[x]` in the chrome font.
    case brackets
    /// A square turned 45 degrees.
    case diamond
    /// A flat-topped hexagon.
    case hexagon
    /// A square with stepped, pixel-cut corners, like an 8-bit button.
    case pixelSquare
    /// A slightly irregular, pen-drawn ring. Seeded by the row's title, so it never shimmers between redraws.
    case handDrawnCircle

    /// What the first-run tutorial calls it: "Click its circle", "Click its box".
    var noun: String {
        switch self {
        case .circle, .handDrawnCircle: "circle"
        case .roundedSquare, .square, .pixelSquare: "box"
        case .brackets: "brackets"
        case .diamond: "diamond"
        case .hexagon: "hexagon"
        }
    }
}

/// What a done tick shows inside its filled mark (or between brackets).
enum DoneGlyph: Equatable, CaseIterable {
    case check
    case cross
    /// The mark filled, nothing on it.
    case filled
    case star
    case leaf
    case heart

    /// The SF Symbol drawn on the filled mark. Nil for `.filled`.
    var symbol: String? {
        switch self {
        case .check: "checkmark"
        case .cross: "xmark"
        case .filled: nil
        case .star: "star.fill"
        case .leaf: "leaf.fill"
        case .heart: "heart.fill"
        }
    }

    /// Between brackets: `[x]`, `[#]`, `[*]`...
    var bracketText: String {
        switch self {
        case .check, .cross: "[x]"
        case .filled: "[#]"
        case .star: "[*]"
        case .leaf: "[~]"
        case .heart: "[\u{2665}]"
        }
    }
}

/// How a group starts.
enum GroupHeaderStyle: Equatable, CaseIterable {
    /// "Coming up ——— 3".
    case labelRuleCount
    /// The label alone.
    case plainLabel
    /// "-- coming up ------ 3" in text.
    case asciiRule
    /// "01 today".
    case numbered
    /// The label on a small filled tab (accent fill, `onAccent` words), a rule, the count.
    case filledTab
    /// The label, then two thin parallel rules, then the count.
    case doubleRule
}

struct ThemeShape: Equatable {
    /// The open panel's corners. The pill is a capsule until the shape grows past it.
    var panelRadius: CGFloat
    /// The pill's corners: nil is a true capsule.
    var pillRadius: CGFloat?
    /// A row's hover and cursor highlight, and the drop highlight.
    var rowRadius: CGFloat
    /// The working card.
    var cardRadius: CGFloat
    /// A row's quiet buttons, and the compact ones under a title.
    var buttonRadius: CGFloat
    var compactButtonRadius: CGFloat
    /// The capture field's filled and plain buttons.
    var actionButtonRadius: CGFloat
    /// The capture field, and the approvals card.
    var fieldRadius: CGFloat
    /// The row carried while dragging.
    var dragChipRadius: CGFloat
    /// The backing behind a title in flight.
    var flightRadius: CGFloat
    var hairline: CGFloat
    var hairlineContrast: CGFloat
    /// A group header's rule, and the subtask guide.
    var ruleWidth: CGFloat
    /// The tick's ring at rest and on the row the pointer or keyboard is on.
    var tickStroke: CGFloat
    var tickStrokeStrong: CGFloat
    /// The working card's edge, at least the hairline.
    var cardEdge: CGFloat
    /// The edge of the row a drop would land under.
    var dropEdge: CGFloat
    /// The capture field's focus ring.
    var focusRing: CGFloat
    /// The pill's progress ring.
    var ringStroke: CGFloat
    var tick: TickStyle
    var groupHeader: GroupHeaderStyle
    /// The pill's segmented day bar (`PillProgressStyle.segmentedBar` only): its length and thickness. The ring ignores them.
    var pillBarWidth: CGFloat = 30
    var pillBarHeight: CGFloat = 6
    /// What a done tick shows. `.check` is every theme before step 4.
    var doneGlyph: DoneGlyph = .check

    /// The surface's corner at a height: a capsule at pill height, reaching the panel's radius within the first 20 pt of growth.
    func surfaceRadius(forHeight height: CGFloat) -> CGFloat {
        let capsule = pillRadius ?? StageGeometry.pillHeight / 2
        return min(panelRadius, max(capsule, capsule + (height - StageGeometry.pillHeight) * 0.1))
    }

    var pillCorner: CGFloat { pillRadius ?? StageGeometry.pillHeight / 2 }
}

// MARK: - Surface

/// How the panel and pill ground is drawn.
enum SurfaceKind: Equatable, CaseIterable {
    /// Real glass over whatever is behind it, with an opaque stand-in where glass can't draw.
    case liquidGlass
    /// One opaque colour, an edge and a soft shadow.
    case opaque
    /// A thick outline and a hard shadow offset down and right.
    case outlinedOffsetShadow
    /// One colour, no shadow.
    case flat
}

struct ShadowLayer: Equatable {
    var radius: CGFloat
    var x: CGFloat = 0
    var y: CGFloat
    var alpha: Double
}

/// The glass surface's own settings. Only `SurfaceKind.liquidGlass` reads them.
struct GlassStyle: Equatable {
    /// The surface colour laid over the glass and behind the words, as an opacity, in light and dark. It's what keeps text readable
    /// over any wallpaper: contrast is checked against this tint over pure black and pure white, never against the glass's own blur.
    var tintLight: Double
    var tintDark: Double
    /// The clearer of the system's two glasses. Regular frosts more, and is the safe choice under text.
    var clear = false

    func tint(dark: Bool) -> Double { dark ? tintDark : tintLight }
}

struct SurfaceStyle: Equatable {
    var kind: SurfaceKind
    /// Two shadows per state, a wide one and a tight one, drawn on the shape so they animate with it.
    struct Shadows: Equatable {
        var wide: ShadowLayer
        var tight: ShadowLayer
    }
    var keyPanel: Shadows
    var panel: Shadows
    var liftedPill: Shadows
    var pill: Shadows
    /// The row carried while dragging.
    var dragChip: ShadowLayer
    var dragChipDark: ShadowLayer

    /// The glass's tint. Unused by every other kind.
    var glass = GlassStyle(tintLight: 0.72, tintDark: 0.72)
    /// The outline of `.outlinedOffsetShadow`, in points. Every other kind draws the hairline.
    var outline: CGFloat = 2
    /// An extra treatment of the surface's edge, over whatever the kind draws. `.none` is every theme before step 4.
    var edge: SurfaceEdge = .none

    func shadows(form: SurfaceForm, isKey: Bool, lifted: Bool) -> Shadows {
        if isKey && form == .panel { return keyPanel }
        if form == .panel { return panel }
        return lifted ? liftedPill : pill
    }
}

/// An extra edge on the panel and pill, drawn over the kind's own rim. Kept under Increase Contrast (it is an edge, not a backdrop).
enum SurfaceEdge: Equatable {
    case none
    /// A second outline inside the first, `gap` points in, `width` wide, in `color`.
    case doubleOutline(gap: CGFloat, width: CGFloat, color: SceneryColor)
    /// An inner bevel: a light edge top-left and a dark one bottom-right, `depth` points wide, like an LCD set into a bezel.
    /// `light`/`dark` are the two edge colours (pass the same pair in both appearances if it never changes).
    case innerBevel(depth: CGFloat, light: SceneryColor, dark: SceneryColor)
    /// A rim stroked with a gradient running around the shape, top-leading to bottom-trailing.
    case gradientRim(width: CGFloat, colors: [SceneryColor])
}

/// The "Today" heading's gradient fill.
struct HeadingGradient: Equatable {
    var from: SceneryColor
    var to: SceneryColor
}

// MARK: - Row dress

/// The date at a row's end.
enum DateLabelStyle: Equatable, CaseIterable {
    /// Coloured words: red late, amber today, grey otherwise.
    case plainText
    /// The same, set in italic.
    case italicText
    /// Words on a filled chip in the tone's colour.
    case filledChip
    /// Late and today in their tone's colour on a soft wash of it; any other date is plain grey words with no chip.
    case tintedChip
    /// An outlined sticker, slightly raised.
    case outlinedSticker
}

enum ProjectMarkerStyle: Equatable, CaseIterable {
    case dot
    /// The project's name, small, in its colour.
    case tag
    case none
    /// The project's short name in a quiet tag: the whole name when it fits `ProjectDot.shortTagWidth`, else its first word, else cut
    /// with the theme's ellipsis. Every row's tag slot is the same width, so the dates still make one column.
    case shortTag
    /// A slim bar in the project's colour at the row's leading edge. Takes no room at the row's end, so titles get the slot back.
    case leadingBar
}

enum WorkingCardStyle: Equatable, CaseIterable {
    /// A soft wash with a green edge while live.
    case washWithEdge
    /// A solid fill in the surface's raised colour.
    case solidFill
    /// The timer drawn large, the title under it.
    case largeTimer
    /// No card: a row with a live timer.
    case plain
    /// No fill: an outline in green while live, quiet once not.
    case outlined
    /// The wash card with a slim elapsed bar under the title, like a track playing: it fills over each hour worked and starts again.
    /// Driven by the same timer as the words.
    case nowPlaying
}

enum SubtaskConnector: Equatable, CaseIterable {
    /// Indented, with a guide line down from the parent's tick.
    case guideLine
    /// Indented only.
    case indentOnly
    /// `└` before each subtask.
    case elbow
}

enum PillProgressStyle: Equatable, CaseIterable {
    case ring
    /// A short bar of one segment per task.
    case segmentedBar
    /// A row of pips, one per task (up to 8, then a smooth bar), filled when done. Pips take the tick's shape: round for circle ticks,
    /// diamonds for diamond ticks, squares otherwise. Same room as the segmented bar (`pillBarWidth` x `pillBarHeight`).
    case pips
    /// A thin bar along the pill's bottom edge, filling left to right; only the dot or check sits at the front.
    case underline
}

struct ThemeDress: Equatable {
    var dateLabel: DateLabelStyle
    var projectMarker: ProjectMarkerStyle
    var workingCard: WorkingCardStyle
    var subtaskConnector: SubtaskConnector
    var pillProgress: PillProgressStyle
}

// MARK: - Glyphs

/// Decoration only. Never changes what a state means or says.
struct ThemeGlyphs: Equatable {
    /// SF Symbols are drawn at this multiple of their point size.
    var symbolScale: CGFloat = 1
    /// Text in place of the capture field's plus, such as a prompt caret. Nil draws the plus symbol.
    var capturePrompt: String?
}

// MARK: - Motion personality

/// The spring family `Motion` draws from. Reduce Motion always wins over it. Linear fades that guarantee two sets of words are never
/// both readable keep their timings in every personality.
enum MotionPersonality: Equatable, CaseIterable {
    /// Critically damped at the panel's own responses. Classic's.
    case standard
    /// A little slower, still critically damped.
    case calm
    /// Quicker, a touch under critical.
    case snappy
    /// Overshoots and settles.
    case bouncy
    /// Near-instant: short ease-outs instead of springs.
    case instant

    /// A spring at a token's response and damping, in this personality. `.standard` returns exactly what it's given.
    func spring(response: Double, damping: Double = 1.0) -> Animation {
        switch self {
        case .standard: .spring(response: response, dampingFraction: damping)
        case .calm: .spring(response: response * 1.25, dampingFraction: damping)
        case .snappy: .spring(response: response * 0.8, dampingFraction: min(damping, 0.9))
        case .bouncy: .spring(response: response * 1.1, dampingFraction: min(damping, 0.62))
        case .instant: .easeOut(duration: min(0.08, response * 0.3))
        }
    }

    /// The breathing dot's half-cycle.
    var breath: Double {
        switch self {
        case .standard, .snappy, .bouncy: 1.2
        case .calm: 1.6
        case .instant: 1.2
        }
    }
}

// MARK: - Environment

extension EnvironmentValues {
    @Entry var theme: Theme = .classic
}

extension View {
    /// Puts a theme and its resolved colours in the environment. A single-appearance theme also sets the colour scheme under it, so
    /// symbols and system controls match. One shape of modifier whatever the theme, so a switch never rebuilds the views under it.
    func themed(_ theme: Theme, dark: Bool, increaseContrast: Bool) -> some View {
        environment(\.theme, theme)
            .environment(\.ink, theme.ink(dark: dark, increaseContrast: increaseContrast))
            .environment(\.colorScheme, theme.appearance.forcedScheme ?? (dark ? .dark : .light))
    }
}
