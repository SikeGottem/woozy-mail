// What a style theme changes beyond colour: type roles (face weight, size, letter case, tracking, leading), how controls, cards, selection, links, icons, dots and pictures are drawn; with Classic's defaults, and the small view helpers that apply them in one place.
import SwiftUI

/// How a theme draws, as opposed to what colours it draws in. Every value's default is Classic's, so a theme that only sets
/// colours draws exactly as Classic does. Layout, spacing, words and behaviour never change, and no hit target shrinks.
struct ThemeStyle: Equatable {
    /// What a piece of text is for. The `.type` modifier takes it from the style (`.title` is display, the rest body) unless the
    /// call site says (labels: section headers, tabs, chips, button words).
    enum Role { case display, label, body }

    /// One role's type. Nil keeps what the call site asks for.
    struct RoleType: Equatable {
        /// Replaces the call site's weight (a display set light whatever the heading asks).
        var weight: Font.Weight?
        /// Multiplies the style's size.
        var scale: CGFloat = 1
        /// Drawn in capitals. Only the drawing changes: the string, VoiceOver, search and copy keep the words as written.
        var uppercase = false
        /// Tracking in ems of the drawn size. Nil keeps the style's own.
        var tracking: CGFloat?
        /// Line spacing in points. Nil keeps the style's own.
        var lineSpacing: CGFloat?
    }

    var display = RoleType()
    var label = RoleType()
    var body = RoleType()

    /// Segmented switches, fields (wells, boxes, dropdowns), detail and file chips and switches: a filled shape (Classic), or
    /// lines only (an outline where a box must read as one, a bottom rule for a field, an underline under the picked word).
    enum Controls { case filled, lined }
    var controls: Controls = .filled

    /// The one primary action of a view: a filled rounded rectangle, or a solid accent dot the control's height with its words
    /// beside it in ink (compact primaries stay a filled rectangle).
    enum Primary { case filled, dot }
    var primary: Primary = .filled

    /// In-flow cards (the brief, banners, notes): a fill, or an area between a hairline above and below. A box that must read
    /// as a box (the waiting draft) is outlined instead.
    enum Cards { case filled, ruled }
    var cards: Cards = .filled

    /// A full-width hairline between list rows.
    var rowRules = false

    /// The open row and a picked chip: Classic's raised fill (or selection wash), an inverted block (ink fill, the words in
    /// the ground's colour), or a bar at the leading edge.
    enum Selection { case wash, inverted, bar }
    var selection: Selection = .wash

    /// Keyboard focus: an accent ring outside the control, or a 1 pt ink outline.
    enum Focus { case ring, outline }
    var focus: Focus = .ring

    /// SF Symbols drawn at this weight whatever the call site asks. Nil keeps the call site's.
    var iconWeight: Font.Weight?

    /// Accent words (text buttons, links in mail): accent-coloured, or underlined in ink.
    enum Links { case accent, underlinedInk }
    var links: Links = .accent

    /// Pictures the app draws itself (Home's picture, project icons): as they are, or in greys. `grain` lays a static film
    /// grain over Home's picture at this strength (0 is none); it is never drawn under Increase Contrast or Reduce Transparency.
    var greyscale = false
    var grain: Double = 0

    /// Account, project and calendar-list dots: their hues, or ink squares told apart by tone.
    enum Dots { case hues, ink }
    var dots: Dots = .hues

    /// Home's panel: one deep colour from the theme (Classic), or the theme's own ground with its ink, ruled like the rest.
    enum HomePanel { case deepColour, ground }
    var homePanel: HomePanel = .deepColour

    /// Roles drawn in the system serif (New York) whatever the theme's face. Empty keeps the face for every role.
    var serifRoles: Set<Role> = []

    /// The label role in small capitals: its lowercase letters drawn as small caps by the font, the string untouched.
    var smallCapsLabels = false

    /// A rule this thick, in ink, above every section heading, as a printed page rules off a section. 0 is none.
    var headRule: CGFloat = 0

    /// Home's deep panel in the theme's own accent, taken only as deep as white words need, and flat (no fade to a deeper end).
    var homeSpot = false

    /// A static halftone dot screen over Home's picture at this strength (0 is none); never drawn under Increase Contrast or
    /// Reduce Transparency.
    var halftone: Double = 0
    /// Pictures the app draws itself (Home's picture) printed as a duotone of the theme's two inks (`accent` over the
    /// midtones, `primary` over the shadows) on its paper. Off: as they are (or in greys).
    var duotone = false

    /// An inverted block (the open row) knocks its words out to the paper's colour, so the block reads as one solid ink with
    /// the words showing through, rather than its words inverted into greys.
    var knockout = false
    /// Shapes Classic draws round, drawn square: account, project and list dots (in their own hues), a segmented switch's
    /// track and thumb, and a switch's track and knob. Off: capsules and circles, as Classic draws them.
    var squareShapes = false
    /// Boxes drawn as blocks: every box, card and control that is a shape (a button, a filled chip, a field, a switch's track,
    /// the toolbar group, a floating card, the open row) is edged at `width` in `colour` instead of Classic's hairline or rim.
    /// Nil keeps Classic's edges. Sheets take their edge from the ink's `sheet`.
    struct Outline: Equatable {
        var width: CGFloat
        var colour: Color
    }
    var outline: Outline?

    /// A hard shadow under buttons, filled chips, boxes, in-flow cards and the toolbar group: a solid block of `colour`,
    /// `offset` down and to the right, with no blur. Nil is none, as Classic. Sheets and floating cards take theirs from the
    /// ink's shadow lists.
    struct HardShadow: Equatable {
        var offset: CGFloat
        var colour: Color
    }
    var hardShadow: HardShadow?

    /// The panes on the window's ground (the list, the calendar's and the projects' columns, the mode switch) printed as one
    /// solid flood of ink, their words knocked out of it (`Flood`, `floodPane()`). Nil: they lie on the ground, as Classic.
    var flood: Flood?
    /// The open row printed as a solid block of one ink with its words in another (`InkBlock`), in place of `knockout`'s.
    var openBlock: InkBlock?
    /// Events printed in the theme's inks instead of a tint of their calendar's colour: each calendar's hue is taken to a solid
    /// block or a screen of one ink, with its words knocked out or printed over it (`EventInks`). Nil: Classic's tints.
    var eventInks: EventInks?
    /// The picked segment of a switch drawn as an inverted block (ink fill, the words in the paper's colour) whatever the
    /// shapes, in a filled style whose `selection` inverts.
    var blockSegments = false
    /// The reading toolbar's group and the close disc drawn as a flat fill of the wash, as printed shapes, instead of glass.
    var flatTools = false
    /// Panes laid as columns of one page: a hairline column rule at each sheet's leading edge (the sheet's own edge is the
    /// ink's `sheet`). Off: none, as Classic.
    var columnRules = false
    /// Marks Classic draws round, printed square: task ticks, step markers, today's date and the now-line's end. Done ticks
    /// are printed in ink instead of green, and an event lifted for editing is outlined without its tint. Off: circles and
    /// tints, as Classic.
    var printedMarks = false
    /// Loud blocks (Neubrutal): events, the open row, project tiles and toasts as solid saturated fills from one palette with
    /// black words, marks as outlined squares, running text a step heavier. Nil is none, as Classic. See `Loud`.
    var loud: Loud?

    /// Classic: every default.
    static let classic = ThemeStyle()

    func type(_ role: Role) -> RoleType {
        switch role {
        case .display: display
        case .label: label
        case .body: body
        }
    }

    /// True when anything other than colour differs from Classic, so a theme reads as a style theme in the docs and tests.
    var isStyled: Bool { self != .classic }
}

extension TypeStyle {
    /// The role a style plays unless the call site says: titles are display, the rest body.
    var role: ThemeStyle.Role { self == .title ? .display : .body }
}

extension MailInk {
    /// Text of a style in a role: the face, size, weight, tracking and line spacing this theme draws it with.
    func font(_ style: TypeStyle, _ weight: Font.Weight = .regular, role: ThemeStyle.Role) -> Font {
        let type = self.style.type(role)
        return roleFont(face(for: role).font(size: style.size * type.scale, weight: type.weight ?? weight), role: role)
    }

    func tracking(_ style: TypeStyle, role: ThemeStyle.Role) -> CGFloat {
        let type = self.style.type(role)
        guard let em = type.tracking else { return tracking(style) }
        return em * style.size * type.scale
    }

    func lineSpacing(_ style: TypeStyle, role: ThemeStyle.Role) -> CGFloat { self.style.type(role).lineSpacing ?? style.lineSpacing }

    /// A free-sized figure (Home's date and next time) in the display role.
    func displayFont(size: CGFloat, weight: Font.Weight) -> Font {
        face(for: .display).font(size: size * style.display.scale, weight: style.display.weight ?? weight)
    }

    /// This ink drawn on an inverted block: the words take the ground's colour, the block is the ink. Red stays red only if it
    /// still reads there; otherwise it becomes the ground colour too.
    var inverted: MailInk {
        var ink = self
        ink.primary = paper
        ink.secondary = paper.opacity(0.78)
        ink.accentText = paper
        ink.rule = paper.opacity(0.4)
        ink.hover = paper.opacity(0.1)
        ink.isDark.toggle()
        return ink
    }

    /// A glyph that says "make something new" (New email): accent words' colour, or ink where links are ink.
    var accentGlyph: Color { style.links == .underlinedInk ? primary : accentText }

    /// What done is marked in (a done step's port and its wires): green, or ink in a style that keeps its marks to ink.
    var doneMark: Color { style.dots == .ink ? primary : green }

    /// The colour words and lines of a choice take (a tab's bar, a picked segment's underline): accent in Classic, ink when
    /// links are ink.
    var choiceMark: Color { style.links == .underlinedInk ? primary : accent }
}

/// Text in a role's letter case, in one place: `.textCase` changes only the drawing.
struct RoleCase: ViewModifier {
    var role: ThemeStyle.Role
    @Environment(\.ink) private var ink

    func body(content: Content) -> some View {
        if ink.style.type(role).uppercase { content.textCase(.uppercase) } else { content }
    }
}

/// For a control whose words a theme draws in capitals: VoiceOver is given the words as written. Nothing at all in a theme
/// that draws them as written, so a caller's own label is never fought there.
struct SpokenAsWritten: ViewModifier {
    var words: String
    @Environment(\.ink) private var ink

    func body(content: Content) -> some View {
        if ink.style.label.uppercase { content.accessibilityLabel(words) } else { content }
    }
}

// MARK: - Cards, rows and selection

/// An in-flow card's surface: Classic's fill; in a ruled style a hairline above and below (or a 1 pt outline for a `box`).
struct InFlowCardSurface: ViewModifier {
    var radius: CGFloat
    var fill: Color
    /// Must read as a box (a draft): outlined, not ruled.
    var box = false
    @Environment(\.ink) private var ink

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        switch ink.style.cards {
        case .filled:
            content.background(shape.fill(fill))
        case .ruled:
            if box {
                content.overlay(shape.strokeBorder(ink.rule, lineWidth: max(ink.hairline, Stroke.outline)))
            } else {
                content
                    .overlay(alignment: .top) { Rectangle().fill(ink.rule).frame(height: ink.hairline) }
                    .overlay(alignment: .bottom) { Rectangle().fill(ink.rule).frame(height: ink.hairline) }
            }
        }
    }
}

extension View {
    func cardSurface(radius: CGFloat, fill: Color, box: Bool = false) -> some View {
        modifier(InFlowCardSurface(radius: radius, fill: fill, box: box))
    }

    /// Words in a role's letter case.
    func roleCase(_ role: ThemeStyle.Role) -> some View { modifier(RoleCase(role: role)) }
}

/// A list row's surface for its state: open, marked by the keyboard, under the pointer. Classic: the raised object for the
/// open row, the wash for the keyboard's, the hover fill. Inverted: an ink block with the words in the ground's colour, a 1 pt
/// outline for the keyboard's. Bar: a 2 pt bar at the leading edge.
struct RowSurface: ViewModifier {
    var open: Bool
    var marked: Bool
    var hovering: Bool
    var radius: CGFloat
    /// The open row's fill in Classic (paper).
    var openFill: Color
    @Environment(\.ink) private var ink

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        switch ink.style.selection {
        case .wash where open && ink.style.loud != nil:
            // The open row's words keep their own colours: the block is one they all read on (the contrast test checks it).
            content.loudBlock(ink, fill: ink.style.loud!.openRow, shape: shape, words: false)
        case .wash:
            content.background {
                if open {
                    Color.clear.elevation(.object, radius: radius, fill: openFill)
                } else {
                    shape.fill(marked ? ink.wash : (hovering ? ink.hover : .clear))
                }
            }
        case .inverted:
            if open, let block = ink.style.openBlock {
                content.modifier(PrintedBlock(block: block, radius: radius))
            } else if open, ink.style.knockout {
                content.modifier(Knockout(block: ink.primary, radius: radius))
            } else if open {
                // The row's own words are drawn in the outer ink, so the block inverts what it draws, in greys: ink words
                // read in the ground's colour on it, and nothing coloured is left in the block.
                content.colorInvert().saturation(0).background(shape.fill(ink.primary))
            } else {
                content.background {
                    shape.fill(hovering ? ink.hover : .clear)
                        .overlay { if marked { shape.strokeBorder(ink.primary, lineWidth: Stroke.outline) } }
                }
            }
        case .bar:
            content.background(alignment: .leading) {
                ZStack(alignment: .leading) {
                    shape.fill(open ? ink.selection : (marked ? ink.wash : (hovering ? ink.hover : .clear)))
                    if open {
                        if ink.radius.compact > 0 {
                            Capsule().fill(ink.choiceMark).frame(width: 2.5).padding(.vertical, 3)
                        } else {
                            Rectangle().fill(ink.choiceMark).frame(width: 2)
                        }
                    }
                }
            }
        }
    }
}

extension View {
    func rowSurface(open: Bool, marked: Bool, hovering: Bool, radius: CGFloat, openFill: Color) -> some View {
        modifier(RowSurface(open: open, marked: marked, hovering: hovering, radius: radius, openFill: openFill))
    }

    /// A full-width hairline under a list row, in a style with row rules.
    func rowRule() -> some View { modifier(RowRule()) }
}

struct RowRule: ViewModifier {
    @Environment(\.ink) private var ink

    func body(content: Content) -> some View {
        if ink.style.rowRules {
            content.overlay(alignment: .bottom) { Rectangle().fill(ink.rule).frame(height: ink.hairline).allowsHitTesting(false) }
        } else {
            content
        }
    }
}

// MARK: - Pictures

/// A static film grain: one 128-point tile of light and dark specks, made once and drawn tiled. Never animated.
struct FilmGrain: View {
    var strength: Double
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.forceIncreaseContrast) private var forceContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        if strength > 0, contrast != .increased, !forceContrast, !reduceTransparency, let tile = Self.tile {
            Image(decorative: tile, scale: 1)
                .resizable(resizingMode: .tile)
                .opacity(min(1, strength / Self.tileStrength))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    /// The strength the tile is drawn at; a theme's own strength fades it from there.
    private static let tileStrength = 0.12

    /// The one tile, made the first time it is asked for: a fixed scatter, so every picture of it is the same.
    private static let tile: CGImage? = {
        let side = 128
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        var seed: UInt64 = 0x9E3779B97F4A7C15
        func next() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double(seed >> 11) / Double(1 << 53)
        }
        for index in 0..<(side * side) where next() < 0.5 {
            let light = next() > 0.5
            let alpha = next() * tileStrength
            let value = UInt8(light ? 255 * alpha : 0)
            pixels[index * 4] = value
            pixels[index * 4 + 1] = value
            pixels[index * 4 + 2] = value
            pixels[index * 4 + 3] = UInt8(255 * alpha)
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4,
                       space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }()
}

extension View {
    /// A picture the app draws itself, in the theme's treatment (greys, in a style that asks for them).
    @ViewBuilder func pictureTreatment(_ style: ThemeStyle) -> some View {
        // Greys alone go flat under a veil, so the blacks and whites are pulled apart again.
        if style.duotone { modifier(DuotonePicture()) } else if style.greyscale { grayscale(1).contrast(1.35) } else { self }
    }
}

// MARK: - Events

extension MailInk {
    /// How much of an event's calendar colour fills its block: all of `EventLook`'s tint, or none in a ruled style, where the
    /// colour is kept only as a leading rule (the person's calendar colours are their data, so one hint stays).
    var eventFill: Double { style.cards == .ruled || style.eventInks != nil ? 0 : 1 }
}

/// In a ruled style, an event block is outlined in a hairline with its calendar's colour as a 2 pt rule at the leading edge.
struct EventRules: ViewModifier {
    var colour: Color
    /// An invite not answered yet: a loud style dashes the block's outline.
    var dashed = false
    @Environment(\.ink) private var ink

    func body(content: Content) -> some View {
        if ink.style.cards == .ruled {
            content
                .overlay(Rectangle().strokeBorder(ink.rule, lineWidth: ink.hairline))
                .overlay(alignment: .leading) { Rectangle().fill(colour).frame(width: 2) }
        } else if dashed, ink.style.loud != nil, let outline = ink.style.outline {
            content.overlay(RoundedRectangle(cornerRadius: ink.radius.compact, style: .continuous)
                .strokeBorder(outline.colour, style: StrokeStyle(lineWidth: outline.width, dash: [5, 3])))
        } else if let outline = ink.style.outline {
            // A style of blocks: the block keeps its tint and is outlined like every other box.
            content.overlay(RoundedRectangle(cornerRadius: ink.radius.compact, style: .continuous)
                .strokeBorder(outline.colour, lineWidth: outline.width))
        } else {
            content
        }
    }
}

extension View {
    func eventRules(_ colour: Color, dashed: Bool = false) -> some View { modifier(EventRules(colour: colour, dashed: dashed)) }
}

// MARK: - Serif roles, small caps, head rules and the halftone screen

extension MailInk {
    /// The face a role is drawn in: the theme's own, or the system serif (New York) for a role in `serifRoles`.
    func face(for role: ThemeStyle.Role) -> TypeFace {
        guard style.serifRoles.contains(role) else { return face }
        var serif = face
        serif.family = nil
        serif.design = .serif
        return serif
    }

    /// A role's font with the role's drawing features: small capitals for labels in a style that asks for them.
    func roleFont(_ font: Font, role: ThemeStyle.Role) -> Font {
        role == .label && style.smallCapsLabels ? font.lowercaseSmallCaps() : font
    }
}

/// The rule above a section heading, in a style with a `headRule`; nothing otherwise.
struct HeadRule: View {
    @Environment(\.ink) private var ink

    var body: some View {
        if ink.style.headRule > 0 {
            Rectangle().fill(ink.primary).frame(height: ink.style.headRule).allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

/// A static halftone screen: one tile of dots on a 45-degree grid, made once and drawn tiled, multiplied into the picture.
/// Never animated, never under Increase Contrast or Reduce Transparency.
struct HalftoneScreen: View {
    var strength: Double
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.forceIncreaseContrast) private var forceContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        if strength > 0, contrast != .increased, !forceContrast, !reduceTransparency, let tile = Self.tile {
            Image(decorative: tile, scale: 1)
                .resizable(resizingMode: .tile)
                .opacity(min(1, strength))
                .blendMode(.multiply)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    /// One 8-point cell holding a dot at its centre and a quarter at each corner: a screen turned 45 degrees when tiled.
    private static let tile: CGImage? = {
        let side = 8
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        let r = 1.7
        for (x, y) in [(4.0, 4.0), (0, 0), (8, 0), (0, 8), (8, 8)] {
            context.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
        }
        return context.makeImage()
    }()
}

// MARK: - Two inks

/// A picture printed in two inks: the paper, a plate of the accent over the midtones and shadows, and a plate of the primary
/// over the shadows only, laid as overprints (multiplied on a light paper, laid over a dark one). Drawn in the shape of the
/// picture, so a glyph keeps its outline. Static; never animated.
struct DuotonePicture: ViewModifier {
    @Environment(\.ink) private var ink

    func body(content: Content) -> some View {
        ZStack {
            ink.paper
            ink.accent
                .mask(plate(content, contrast: ink.isDark ? 1.3 : 1.1, brightness: 0.15))
                .blendMode(ink.isDark ? .normal : .multiply)
            ink.primary
                .mask(plate(content, contrast: 1.8, brightness: ink.isDark ? -0.1 : -0.2))
                .blendMode(ink.isDark ? .normal : .multiply)
        }
        .compositingGroup()
        .mask(content)
    }

    /// Where one plate's ink goes: the picture's darkness on a light paper, its lightness on a dark one.
    @ViewBuilder private func plate(_ content: Content, contrast: Double, brightness: Double) -> some View {
        if ink.isDark {
            content.grayscale(1).contrast(contrast).brightness(brightness).luminanceToAlpha()
        } else {
            content.grayscale(1).colorInvert().brightness(brightness).contrast(contrast).luminanceToAlpha()
        }
    }
}

/// The open row as one block of ink with its words knocked out to paper: the words are drawn inverted in greys, pushed to
/// their lightest (or darkest on a dark paper), then printed in the paper's colour on the block.
struct Knockout: ViewModifier {
    var block: Color
    var radius: CGFloat
    @Environment(\.ink) private var ink

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .colorInvert()
            .saturation(0)
            .contrast(ink.isDark ? 3 : 2.4)
            .colorMultiply(ink.isDark ? .white : ink.paper)
            .background(shape.fill(block))
    }
}

// MARK: - Square shapes

/// A capsule, or a plain rectangle in a style that draws its round shapes square.
struct PillShape: InsettableShape {
    var square: Bool
    var inset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let rect = rect.insetBy(dx: inset, dy: inset)
        return square ? Rectangle().path(in: rect) : Capsule().path(in: rect)
    }

    func inset(by amount: CGFloat) -> PillShape { PillShape(square: square, inset: inset + amount) }
}

extension MailInk {
    /// The shape of a segmented switch and its thumb: a capsule, or square in a style that asks for it.
    var pill: PillShape { PillShape(square: style.squareShapes) }

    /// A picked segment drawn as an inverted block (ink fill, the words in the paper's colour): a square, filled style whose selection
    /// inverts.
    var invertsPickedSegment: Bool { (style.squareShapes || style.blockSegments) && style.selection == .inverted && style.controls == .filled }
}

// MARK: - Blocks

extension MailInk {
    /// A box's edge colour: the style's outline, or `classic` where Classic draws its own.
    func boxEdge(_ classic: Color) -> Color { style.outline?.colour ?? classic }

    /// A box's edge weight: the style's outline, or `classic` where Classic draws its own.
    func boxEdgeWidth(_ classic: CGFloat) -> CGFloat { style.outline?.width ?? classic }
}

extension View {
    /// The style's outline round `shape`, over the content. Nothing in a style without one.
    @ViewBuilder func blockOutline(_ ink: MailInk, shape: some InsettableShape, on: Bool = true) -> some View {
        if on, let outline = ink.style.outline {
            overlay(shape.strokeBorder(outline.colour, lineWidth: outline.width).allowsHitTesting(false))
        } else {
            self
        }
    }

    /// The style's hard shadow: a solid block of `shape`, offset down and right, behind everything already drawn. Nothing in
    /// a style without one.
    @ViewBuilder func hardShadow(_ ink: MailInk, shape: some Shape, on: Bool = true) -> some View {
        if on, let hard = ink.style.hardShadow {
            background(shape.fill(hard.colour).offset(x: hard.offset, y: hard.offset).allowsHitTesting(false))
        } else {
            self
        }
    }
}

// MARK: - Riso

/// One block of ink and the words printed on it: knocked out to the paper, or the other ink laid over it (their overprint).
/// `edge` is a line round a block that is only drawn, not filled (a screen on a dark paper); clear where it is filled.
struct InkBlock: Equatable {
    var colour: Color
    var words: Color
    /// The share of `words` the notes (times, second lines) are printed at.
    var notes: Double = 1
    var edge: Color = .clear

    /// The block's mark (an open event's ring, an unanswered invite's dash): its edge where it has one, else its words.
    var mark: Color { edge == .clear ? words : edge }
}

/// A pane printed as a flood of ink: the flood, a deeper second pass of it for boxes on it, the words knocked out of it and
/// the marks laid on it. Every colour is fixed, so a picked accent never makes the flood's words unreadable.
struct Flood: Equatable {
    var block: Color
    /// Boxes on the flood (the switch's track, fields, floating cards): the same ink printed twice, deeper.
    var deep: Color
    var words: Color
    var notes: Double
    /// Marks (the unread dot, the picked tab's bar, today): the second ink.
    var mark: Color
    /// Words on `mark`.
    var onMark: Color
    var accentWords: Color
    var red: Color
    var amber: Color
    var green: Color
    var rule: Color
    var dots: [Color]
    /// The open row on the flood.
    var open: InkBlock
    /// Calendars' marks and events on the flood.
    var events: EventInks
    /// Paper grain over the flood, never under Increase Contrast or Reduce Transparency.
    var grain: Double = 0
}

/// Events in two inks: a calendar's hue is taken to the nearest of four prints. Blues are a solid block of the first ink,
/// purples and pinks a solid block of the second; greens and teals (and greys) a screen of the first, reds, oranges and
/// yellows a screen of the second. An event that is past, not answered, maybe, free or declined is printed as its ink's screen.
struct EventInks: Equatable {
    var first: InkBlock
    var second: InkBlock
    var firstScreen: InkBlock
    var secondScreen: InkBlock
    /// A screen calendar's dot: the screen taken deep enough to read as a mark.
    var firstTint: Color
    var secondTint: Color

    /// The print an event of this calendar colour takes; `share` is its fill over the full tint.
    func print(_ colour: Color, share: Double) -> InkBlock {
        let (solid, screen) = prints(colour)
        return share >= 0.95 ? solid : screen
    }

    /// A calendar's own mark: its solid ink, or its screen's tint.
    func mark(for colour: Color) -> Color {
        let (solid, screen) = prints(colour)
        if solid != screen { return solid.colour }
        return screen == firstScreen ? firstTint : secondTint
    }

    /// The solid and screen prints for a hue; a calendar printed only as a screen has its screen for both.
    private func prints(_ colour: Color) -> (InkBlock, InkBlock) {
        guard let hue = Self.hue(colour) else { return (firstScreen, firstScreen) }
        switch hue {
        case 190..<250: return (first, firstScreen)
        case 250..<345: return (second, secondScreen)
        case 70..<190: return (firstScreen, firstScreen)
        default: return (secondScreen, secondScreen)
        }
    }

    /// The hue in degrees, or nil for a grey.
    static func hue(_ colour: Color) -> Double? {
        let c = Contrast.RGBA(colour)
        let high = max(c.r, c.g, c.b), low = min(c.r, c.g, c.b), span = high - low
        guard high > 0, span / high >= 0.15 else { return nil }
        var hue: Double
        if high == c.r { hue = (c.g - c.b) / span } else if high == c.g { hue = 2 + (c.b - c.r) / span } else { hue = 4 + (c.r - c.g) / span }
        hue *= 60
        return hue < 0 ? hue + 360 : hue
    }
}

extension MailInk {
    /// The ink a pane printed as a flood draws in: its words knocked out of the flood, its boxes a deeper pass of the same ink,
    /// its marks the second ink. This ink unchanged where there is no flood.
    var onFlood: MailInk {
        guard let flood = style.flood else { return self }
        var ink = self
        ink.isDark = true
        ink.primary = flood.words
        ink.secondary = flood.words.opacity(flood.notes)
        ink.accent = flood.mark
        ink.onAccent = flood.onMark
        ink.accentText = flood.accentWords
        ink.red = flood.red
        ink.amber = flood.amber
        ink.green = flood.green
        ink.surface = flood.block
        ink.sidebar = flood.block
        ink.ground = .flat(flood.block)
        ink.paper = flood.deep
        ink.raised = flood.deep
        ink.card = flood.deep
        ink.wash = flood.deep
        ink.rim = flood.rule
        ink.rule = flood.rule
        ink.hover = flood.words.opacity(0.12)
        ink.selection = flood.words.opacity(0.2)
        ink.buttonFill = flood.words.opacity(0.16)
        ink.veil = flood.block.opacity(0.7)
        ink.dots = flood.dots
        ink.style.flood = nil
        ink.style.openBlock = flood.open
        ink.style.eventInks = flood.events
        ink.style.grain = 0
        return ink
    }

    /// The print of an event of this calendar colour, `share` its fill over the full tint; nil where events keep Classic's tint.
    func eventBlock(_ colour: Color, share: Double) -> InkBlock? { style.eventInks?.print(colour, share: share) }

    /// An event's ink for its words on its print: the words, the notes, and the block as its paper. Unchanged with no print.
    func printing(_ block: InkBlock?) -> MailInk {
        guard let block else { return self }
        var ink = self
        ink.primary = block.words
        ink.secondary = block.words.opacity(block.notes)
        ink.paper = block.colour
        return ink
    }

    /// A calendar's own mark (its dot in a list, the legend): its colour, or the ink it is printed in.
    func calendarMark(_ colour: Color) -> Color { style.eventInks?.mark(for: colour) ?? colour }
}

/// Lays the flood of ink under a pane on the window's ground and gives the pane the flood's ink. Nothing in a style without one.
struct FloodPane: ViewModifier {
    /// False: only the ink (the mode switch, which draws its own track).
    var fill = true
    @Environment(\.ink) private var ink

    func body(content: Content) -> some View {
        if let flood = ink.style.flood {
            let flooded = ink.onFlood
            content
                .environment(\.ink, flooded)
                .foregroundStyle(flooded.primary)
                .tint(flooded.accent)
                .background { if fill { flood.block.ignoresSafeArea().allowsHitTesting(false) } }
                // The grain lies over everything printed on the flood, as it does on a print, so no strip of it is smooth.
                .overlay { if fill { FilmGrain(strength: flood.grain).ignoresSafeArea() } }
        } else {
            content
        }
    }
}

extension View {
    /// A pane on the window's ground, printed as a flood in a style that has one.
    func floodPane(fill: Bool = true) -> some View { modifier(FloodPane(fill: fill)) }
}

/// The open row as a solid block of one ink with every word and mark in it printed in the block's word colour: the words keep
/// their shapes and their notes' share, and lose their own colours.
struct PrintedBlock: ViewModifier {
    var block: InkBlock
    var radius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .hidden()
            .overlay { block.words.mask(content) }
            .background(shape.fill(block.colour))
    }
}

extension Contrast {
    /// The flood's words and marks, the open row on it and every event print, for a style that has them; none otherwise.
    static func printPairs(_ ink: MailInk) -> [Pair] {
        var pairs: [Pair] = []
        if ink.style.flood != nil {
            pairs += Contrast.pairs(ink.onFlood).map { pair in
                var pair = pair
                pair.name = "flood: \(pair.name)"
                return pair
            }
        }
        if let open = ink.style.openBlock {
            pairs.append(Pair(name: "words on the open block", text: open.words, ground: open.colour, under: open.colour))
            pairs.append(Pair(name: "notes on the open block", text: open.words.opacity(RGBA(ink.secondary).a),
                              ground: open.colour, under: open.colour))
        }
        if let events = ink.style.eventInks {
            for (name, block) in [("first", events.first), ("second", events.second), ("first screen", events.firstScreen),
                                  ("second screen", events.secondScreen)] {
                pairs.append(Pair(name: "event words on the \(name) print", text: block.words, ground: block.colour, under: block.colour))
                pairs.append(Pair(name: "event notes on the \(name) print", text: block.words.opacity(block.notes),
                                  ground: block.colour, under: block.colour))
            }
        }
        return pairs
    }
}
// MARK: - Editorial

/// A circle, or a square in a style that prints its marks (`printedMarks`). The circle is drawn exactly as `Circle`.
struct MarkShape: InsettableShape {
    var square: Bool
    var inset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let rect = rect.insetBy(dx: inset, dy: inset)
        return square ? Rectangle().path(in: rect) : Circle().path(in: rect)
    }

    func inset(by amount: CGFloat) -> MarkShape { MarkShape(square: square, inset: inset + amount) }
}

extension MailInk {
    /// A mark's shape: a circle, or square where marks are printed.
    var mark: MarkShape { MarkShape(square: style.printedMarks || style.loud?.squareMarks == true) }

    /// What a done tick is filled with: green, or ink where marks are printed.
    var tickDone: Color { style.printedMarks ? primary : green }

    /// How much of its calendar's tint an event lifted for editing keeps: all of it, or none where marks are printed (the
    /// block is drawn by its outline alone).
    var liftedFill: Double { style.printedMarks ? 0 : 1 }
}

/// A column rule at the leading edge, in a style with `columnRules`; nothing otherwise.
struct ColumnRule: View {
    @Environment(\.ink) private var ink

    var body: some View {
        if ink.style.columnRules {
            Rectangle().fill(ink.rule).frame(width: ink.hairline).frame(maxHeight: .infinity)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

// MARK: - Neubrutal

extension ThemeStyle {
    /// Loud blocks: one palette of flat saturated fills that black words read on, and what is drawn with it.
    struct Loud: Equatable {
        /// The palette, each with the hue (degrees) it stands for: a calendar's or project's colour takes the nearest.
        var fills: [Fill]
        /// A colour with next to no hue (a grey calendar) takes this.
        var plain: Color
        /// The open row's block.
        var openRow: Color
        /// Words, glyphs and lines on any loud block.
        var words: Color
        /// Marks (task ticks, step marks, the today disc, dots) drawn as outlined squares instead of circles.
        var squareMarks = true

        struct Fill: Equatable {
            var colour: Color
            var hue: Double
        }
    }
}

extension MailInk {
    /// The loud fill nearest `colour`'s hue (the plain fill for a grey). `colour` itself where there is no loud palette.
    func loudFill(_ colour: Color) -> Color {
        guard let loud = style.loud, !loud.fills.isEmpty else { return colour }
        let ns = NSColor(colour).usingColorSpace(.sRGB) ?? .gray
        guard ns.saturationComponent > 0.15 else { return loud.plain }
        let hue = Double(ns.hueComponent) * 360
        func distance(_ fill: ThemeStyle.Loud.Fill) -> Double {
            let d = abs(fill.hue - hue).truncatingRemainder(dividingBy: 360)
            return min(d, 360 - d)
        }
        return loud.fills.min { distance($0) < distance($1) }!.colour
    }

    /// An event's fill: its calendar colour at `share` of the tint (Classic, and every theme without loud blocks), or in a
    /// loud style the nearest loud fill, solid whatever its share.
    func eventTint(_ colour: Color, _ share: Double) -> Color {
        guard style.loud != nil else { return colour.opacity(share * eventFill) }
        return loudFill(colour)
    }

    /// A loud style's event block stands on its hard shadow at a full share; a quiet one (past, unanswered, free, declined)
    /// lies flat. False without loud blocks.
    func eventStands(_ share: Double) -> Bool { style.loud != nil && share >= EventLook.tint(dark: isDark) * 0.75 }

    /// An event's own edges (its open ring, its unanswered dash): its colour, or the block words' colour in a loud style.
    func eventEdge(_ colour: Color) -> Color { style.loud?.words ?? colour }

    /// The open event's ring: Classic's, or a heavier one in a loud style, where a ring of its own hue would not show.
    var eventRingWidth: CGFloat { style.loud == nil ? Stroke.ring : 4 }

}

extension Contrast {
    /// A loud style's blocks: the block words on every fill, and every word colour on the open row (whose words keep their
    /// own colours). None without loud blocks.
    static func loudPairs(_ ink: MailInk) -> [Pair] {
        guard let loud = ink.style.loud else { return [] }
        var pairs: [Pair] = []
        for (index, fill) in loud.fills.enumerated() {
            pairs.append(Pair(name: "block words on loud fill \(index + 1)", text: loud.words, ground: fill.colour, under: fill.colour))
        }
        pairs.append(Pair(name: "block words on the plain fill", text: loud.words, ground: loud.plain, under: loud.plain))
        for (word, colour) in [("primary", ink.primary), ("secondary", ink.secondary), ("accent words", ink.accentText),
                               ("red", ink.red), ("amber", ink.amber)] {
            pairs.append(Pair(name: "\(word) on the open row's block", text: colour, ground: loud.openRow, under: loud.openRow))
        }
        return pairs
    }
}

extension View {
    /// Words on a loud block: everything already drawn is printed in the block's word colour, so cream words in dark and
    /// amber or accent words all read as black on the fill. Nothing in a style without loud blocks.
    @ViewBuilder func loudWords(_ ink: MailInk, on: Bool = true) -> some View {
        if on, let loud = ink.style.loud { colorMultiply(loud.words) } else { self }
    }

    /// A loud block behind the content: `fill`, outlined and standing on the style's hard shadow. Nothing without loud blocks.
    @ViewBuilder func loudBlock(_ ink: MailInk, fill: Color, shape: some InsettableShape, on: Bool = true, words: Bool = true) -> some View {
        if on, ink.style.loud != nil {
            loudWords(ink, on: words)
                .background(shape.fill(fill))
                .blockOutline(ink, shape: shape)
                .hardShadow(ink, shape: shape)
        } else {
            self
        }
    }

    /// A mark (tick, step mark, dot) in a loud style: the style's outline round its square. Nothing without loud blocks.
    @ViewBuilder func loudMarkEdge(_ ink: MailInk, on: Bool = true) -> some View {
        if on, ink.style.loud != nil, let outline = ink.style.outline {
            overlay(Rectangle().strokeBorder(outline.colour, lineWidth: min(outline.width, 1.5)).allowsHitTesting(false))
        } else {
            self
        }
    }
}
