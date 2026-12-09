// The one struct every view draws from (`MailInk`, made by the chosen theme), Classic's colours value for value (Woozy Todo's, light, dark, and both with Increase Contrast), its project dots and its 22 / 16 / 14 type scale.
import SwiftUI
import WoozyMailCore

/// Every colour role a view asks for. Views never use `.secondary`, `.tertiary` or the system accent: they read this from the environment.
struct MailInk: Equatable {
    var isDark: Bool
    var increaseContrast: Bool
    var primary: Color
    var secondary: Color
    var accent: Color
    var amber: Color
    var red: Color
    var green: Color
    var surface: Color
    /// A raised card's edge (the command bar, the Woozy Todo row).
    var rim: Color
    /// Row hover, the selected row and field fill.
    var wash: Color
    var rule: Color
    /// A plain button's fill.
    var buttonFill: Color
    /// Words on an accent fill.
    var onAccent: Color
    /// A raised card's fill (command bar, Woozy Todo row).
    var raised: Color
    var shadow: Color
    /// The command bar's veil over the window.
    var veil: Color
    /// Classic's eight cool or neutral dots. Projects pick one by name; accounts by their `colorIndex`.
    var dots: [Color]
    var hairline: CGFloat

    // What a theme owns beyond the colours above. Classic's values are set in `classic(dark:increaseContrast:)`.

    /// The theme this ink came from.
    var themeID = "classic"
    /// The appearance it was asked for, before any picked colours (which may make a light theme dark): what a theme's own
    /// colours are kept under.
    var askedDark = false
    /// Words that are accent-coloured (text buttons, links). The accent itself is for fills, marks and focus.
    var accentText: Color = .clear
    /// The window's ground, which the list sits straight on: a step darker than the sheet, so the open email reads as the one
    /// lit thing in the window. Over a wash, this is the wash's base.
    var sidebar: Color = .clear
    /// The sheet the open email lies on, and the open row that belongs to it: white, as mail is written for.
    var paper: Color = .clear
    /// A picked chip or toggle's fill.
    var selection: Color = .clear
    /// A row or chip under the pointer: lighter than the open row, so the two never read as the same state.
    var hover: Color = .clear
    /// An in-flow card's fill (brief, info card, banner, the waiting reply).
    var card: Color = .clear
    /// What the window is laid on.
    var ground: Ground = .flat(.clear)
    var radius: RadiusScale = .classic
    /// The reading, calendar and Tasks sheets: edge and shadow.
    var sheet = SheetLook(edge: .clear, edgeWidth: 0, shadows: [])
    /// Shadows under an `.object` (the open row, the task row on an email), a `.floating` card and a `.modal` one.
    var objectShadows: [ShadowLayer] = []
    var floatingShadows: [ShadowLayer] = []
    var modalShadows: [ShadowLayer] = []
    var face: TypeFace = .system
    /// Nil: toasts are floating cards in this ink.
    var toast: ToastColours?
    /// How the theme draws beyond colour: type roles, controls, cards, selection, links, icons, dots, pictures. Classic's
    /// defaults leave everything as Classic draws it.
    var style: ThemeStyle = .classic

    /// Classic's measured colours. Body text clears 4.5:1 on the surface in both appearances; Increase Contrast firms every edge.
    static func classic(dark: Bool, increaseContrast ic: Bool) -> MailInk {
        let dotValues: [(Double, Double, Double)] = dark
            ? [(100, 170, 255), (180, 140, 255), (80, 205, 210), (140, 150, 255), (150, 165, 185), (180, 168, 200), (205, 130, 220), (130, 200, 240)]
            : [(0, 112, 224), (136, 80, 208), (0, 140, 150), (72, 84, 200), (90, 105, 125), (112, 100, 128), (160, 70, 180), (0, 130, 190)]
        let dots = dotValues.map { Color(red: $0.0 / 255, green: $0.1 / 255, blue: $0.2 / 255) }
        var ink: MailInk
        if dark {
            let accent = Color(red: 120 / 255, green: 180 / 255, blue: 1)
            ink = MailInk(isDark: true, increaseContrast: ic,
                           primary: .white.opacity(ic ? 1 : 0.95),
                           secondary: .white.opacity(ic ? 0.85 : 0.72),
                           accent: accent,
                           amber: Color(red: 1, green: 190 / 255, blue: 90 / 255),
                           red: Color(red: 1, green: 130 / 255, blue: 120 / 255),
                           green: Color(red: 70 / 255, green: 215 / 255, blue: 120 / 255),
                           surface: Color(red: 28 / 255, green: 28 / 255, blue: 30 / 255),
                           rim: .white.opacity(ic ? 0.3 : 0.10),
                           wash: .white.opacity(0.08),
                           rule: .white.opacity(ic ? 0.4 : 0.14),
                           buttonFill: .white.opacity(ic ? 0.24 : 0.14),
                           onAccent: .black,
                           raised: Color(red: 40 / 255, green: 40 / 255, blue: 43 / 255),
                           shadow: .black,
                           veil: .black.opacity(ic ? 0.40 : 0.18),
                           dots: dots,
                           hairline: ic ? 1 : 0.5)
        } else {
        ink = MailInk(isDark: false, increaseContrast: ic,
                       primary: .black.opacity(ic ? 1 : 0.92),
                       secondary: .black.opacity(ic ? 0.85 : 0.72),
                       accent: Color(red: 0, green: 88 / 255, blue: 208 / 255),
                       amber: Color(red: 156 / 255, green: 84 / 255, blue: 0),
                       red: Color(red: 190 / 255, green: 30 / 255, blue: 30 / 255),
                       green: Color(red: 20 / 255, green: 140 / 255, blue: 70 / 255),
                       surface: Color(red: 250 / 255, green: 250 / 255, blue: 252 / 255),
                       rim: .black.opacity(ic ? 0.42 : 0.10),
                       wash: .black.opacity(0.05),
                       rule: .black.opacity(ic ? 0.45 : 0.12),
                       buttonFill: .black.opacity(ic ? 0.14 : 0.08),
                       onAccent: .white,
                       raised: .white,
                       shadow: .black,
                       veil: .black.opacity(ic ? 0.28 : 0.06),
                       dots: dots,
                       hairline: ic ? 1 : 0.5)
        }
        ink.accentText = ink.accent
        ink.sidebar = dark ? Color(red: 21 / 255, green: 21 / 255, blue: 23 / 255) : Color(red: 240 / 255, green: 240 / 255, blue: 244 / 255)
        ink.paper = dark ? Color(red: 34 / 255, green: 34 / 255, blue: 37 / 255) : .white
        ink.selection = dark ? .white.opacity(ic ? 0.22 : 0.13) : .black.opacity(ic ? 0.16 : 0.085)
        ink.hover = ink.wash.opacity(0.6)
        ink.card = ink.wash
        ink.ground = .flat(ink.sidebar)
        ink.radius = .classic
        ink.sheet = SheetLook(edge: ink.rim, edgeWidth: ink.hairline,
                              shadows: [ShadowLayer(color: ink.shadow.opacity(dark ? 0.35 : 0.07), radius: 5, y: 1)])
        ink.floatingShadows = [ShadowLayer(color: ink.shadow.opacity(dark ? 0.5 : 0.16), radius: 18, y: 6),
                               ShadowLayer(color: ink.shadow.opacity(0.08), radius: 2, y: 1)]
        ink.modalShadows = [ShadowLayer(color: ink.shadow.opacity(dark ? 0.55 : 0.26), radius: 32, y: 16),
                            ShadowLayer(color: ink.shadow.opacity(0.08), radius: 3, y: 2)]
        ink.face = .system
        return ink
    }

    /// The toast's own ink: the theme's toast colours over this one, or this one unchanged.
    var forToast: MailInk {
        guard let toast else { return self }
        var ink = self
        ink.primary = toast.text
        ink.secondary = toast.text.opacity(0.8)
        ink.accent = toast.action
        ink.accentText = toast.action
        ink.red = toast.danger
        ink.green = toast.done
        ink.raised = toast.fill
        ink.rim = toast.edge
        ink.rule = toast.edge
        ink.hover = toast.text.opacity(0.1)
        ink.isDark = true
        return ink
    }

    /// Text in a style, in this theme's face.
    func font(_ style: TypeStyle, _ weight: Font.Weight = .regular) -> Font { face.font(size: style.size, weight: weight) }

    /// Tracking for a style in this theme's face.
    func tracking(_ style: TypeStyle) -> CGFloat { style == .title ? face.titleTracking : 0 }

    /// The account's dot, by its colour index.
    func accountDot(_ account: MailAccount) -> Color { dots[((account.colorIndex % dots.count) + dots.count) % dots.count] }

    /// The same dot Woozy Todo gives this project. Nil for no project or a catch-all one.
    func projectDot(_ name: String?) -> Color? { projectDotIndex(name).map { dots[$0 % dots.count] } }

    func tone(_ tone: DeadlineTone) -> Color {
        switch tone {
        case .late: red
        case .soon: amber
        case .plain: secondary
        }
    }
}

/// Woozy Todo's catch-all rule: these names get no dot.
func isCatchAllProject(_ name: String) -> Bool {
    ["general", "misc", "miscellaneous", "other", "inbox", "none", "uncategorized", "uncategorised"]
        .contains(name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
}

/// FNV-1a over the lowercased name, modulo 8: the index Woozy Todo picks, so a project's dot is the same colour in both apps.
func projectDotIndex(_ name: String?) -> Int? {
    guard let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty, !isCatchAllProject(trimmed) else { return nil }
    var hash: UInt64 = 0xcbf29ce484222325
    for byte in trimmed.lowercased().utf8 {
        hash ^= UInt64(byte)
        hash = hash &* 0x100000001b3
    }
    return Int(hash % 8)
}

extension EnvironmentValues {
    @Entry var ink: MailInk = .classic(dark: false, increaseContrast: false)
    /// True when drawing through ImageRenderer, which cannot draw AppKit-backed views (fields, editors, menus, scroll views).
    @Entry var isSnapshot: Bool = false
    /// Draws the Increase Contrast colours whatever the system says. For snapshots, which can't set the system setting.
    @Entry var forceIncreaseContrast: Bool = false
    /// The chosen theme's id. `Inked` turns it into the ink.
    @Entry var theme: String = Theme.classic.id
    /// A picked accent colour as "#RRGGBB", worn on whichever theme is on; nil for the theme's own.
    @Entry var accentHex: String? = nil
}

/// Woozy Todo's Classic scale: 22 titles, 16 body, 14 notes; and two small sizes for the time grid only.
enum TypeStyle {
    case title, body, note
    /// The time grid, month cells and the day strip: event titles, all-day chips, hour labels.
    case small
    /// The time grid only: an event's time and place line, mini month weekday letters.
    case tiny

    var size: CGFloat {
        switch self {
        case .title: 22
        case .body: 16
        case .note: 14
        case .small: 12
        case .tiny: 11
        }
    }

    var lineSpacing: CGFloat {
        switch self {
        case .title: 2
        case .body: 3
        case .note: 2
        case .small, .tiny: 1
        }
    }

    var tracking: CGFloat {
        switch self {
        case .title: -0.2
        default: 0
        }
    }

    /// Classic's face at this size. Views use `ink.font(style, weight)`, which follows the theme.
    func font(_ weight: Font.Weight = .regular) -> Font { .system(size: size, weight: weight) }
}

/// Text in the scale, in the theme's face.
private struct Typed: ViewModifier {
    var style: TypeStyle
    var weight: Font.Weight
    /// Nil: the style's own role (titles display, the rest body).
    var role: ThemeStyle.Role?
    @Environment(\.ink) private var ink

    func body(content: Content) -> some View {
        let role = role ?? style.role
        content
            .font(ink.font(style, weight, role: role))
            .lineSpacing(ink.lineSpacing(style, role: role))
            .tracking(ink.tracking(style, role: role))
            .roleCase(role)
    }
}

/// A symbol at a size, at the theme's icon weight when it has one.
private struct Iconed: ViewModifier {
    var size: CGFloat
    var weight: Font.Weight
    @Environment(\.ink) private var ink

    func body(content: Content) -> some View {
        content.font(.system(size: size, weight: ink.style.iconWeight ?? weight))
    }
}

extension View {
    /// Text in the scale: the theme's face at the style's size, weight and line spacing.
    func type(_ style: TypeStyle, _ weight: Font.Weight = .regular, role: ThemeStyle.Role? = nil) -> some View {
        modifier(Typed(style: style, weight: weight, role: role))
    }

    /// A symbol at one of the two icon sizes, medium weight unless a state needs another (or the theme draws all its symbols
    /// at one weight).
    func icon(_ size: CGFloat, _ weight: Font.Weight = .medium) -> some View {
        modifier(Iconed(size: size, weight: weight))
    }
}

// MARK: - Shape, space and depth tokens (Todo's ThemeShape values)

/// Home's two figure sizes, the only sizes outside the type scale (DESIGN.md, Home): the date and the next event's time.
enum HomeType {
    /// The month and day, heavy, in two tight lines.
    static let date: CGFloat = 64
    /// The date in a narrow window.
    static let dateNarrow: CGFloat = 44
    /// The next event's time, heavy.
    static let figure: CGFloat = 36
}

/// Home's spacing and shapes.
enum HomeSpace {
    /// Inside the panel, all round.
    static let panel: CGFloat = 40
    /// Between cards.
    static let cardGap: CGFloat = 9
    /// A card's least height.
    static let card: CGFloat = 58
    /// The bar at a card's leading inside edge.
    static let bar = CGSize(width: 2, height: 24)
    /// The square bullet in the quiet lists.
    static let bullet: CGFloat = 6
    static let pillHeight: CGFloat = 20
    /// The leading column an event's time sits in, so the calendar list reads as a schedule.
    static let timeColumn: CGFloat = 52
    /// A to-do's hollow circle.
    static let todoCircle: CGFloat = 10
    /// How long the date's two lines sit apart: tight, as one block.
    static let dateLeading: CGFloat = -0.24
}

/// The only gaps and paddings views use.
enum Space {
    static let hair: CGFloat = 2
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 16
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32
}

/// The two control heights.
enum Height {
    /// Compact buttons, chips, icon buttons in rows and cards, the title-bar switch, form rows.
    static let compact: CGFloat = 28
    /// Every control in a toolbar, regular buttons, the search box.
    static let regular: CGFloat = 36
}

/// Line widths. `ink.hairline` is the hairline for rules and resting field lines.
enum Stroke {
    /// Chip outlines and a resting box field.
    static let outline: CGFloat = 1
    /// A focused field's line or edge.
    static let focus: CGFloat = 1.5
    /// A keyboard-focused button's ring, drawn 2 pt outside it.
    static let ring: CGFloat = 2
    /// A floating card's edge: 0.75, or 1 under Increase Contrast.
    static func edge(_ ink: MailInk) -> CGFloat { ink.increaseContrast ? 1 : 0.75 }
}

enum Opacity {
    /// A control that can't be used.
    static let disabled: Double = 0.4
}

enum Press {
    /// How far a button up to 36 tall shrinks while pressed. Rows, cards and fields never scale.
    static let scale: CGFloat = 0.96
}

enum IconSize {
    /// Beside note text: chevrons, a chip's xmark, a paperclip in a row.
    static let inline: CGFloat = 12
    /// Every button.
    static let control: CGFloat = 14
}

/// How far something sits off the page.
enum Elevation {
    /// No shadow: wash or paper.
    case flat
    /// `raised` with a `rim` edge (the `rule` in dark), no shadow: the open row, the task row on an email.
    case object
    /// `raised`, an edge and two shadow layers: event card and form, snooze menu, toast, menus.
    case floating
    /// Todo's key panel: the command bar and the key sheet.
    case modal
}

/// Draws an elevation's fill, edge and two shadow layers behind the content, in a shape of `radius`.
struct Elevated: ViewModifier {
    var level: Elevation
    var radius: CGFloat
    /// Nil uses `raised` (or nothing for `.flat`).
    var fill: Color?
    @Environment(\.ink) private var ink

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content.background {
            switch level {
            case .flat:
                if ink.style.cards == .ruled, fill != nil {
                    // A ruled style: the card is the area between a hairline above and one below.
                    Color.clear
                        .overlay(alignment: .top) { Rectangle().fill(ink.rule).frame(height: ink.hairline) }
                        .overlay(alignment: .bottom) { Rectangle().fill(ink.rule).frame(height: ink.hairline) }
                } else {
                    shape.fill(fill ?? .clear)
                        .overlay { if ink.increaseContrast && ink.style.outline == nil { shape.strokeBorder(ink.rule, lineWidth: Stroke.outline) } }
                        .blockOutline(ink, shape: shape, on: fill != nil)
                        .hardShadow(ink, shape: shape, on: fill != nil)
                }
            case .object:
                shape.fill(fill ?? ink.raised)
                    // In dark mode the rim barely shows on paper, so the open row and the task row take the rule, as floating cards do.
                    .overlay(shape.strokeBorder(ink.boxEdge(ink.isDark || ink.increaseContrast ? ink.rule : ink.rim), lineWidth: ink.boxEdgeWidth(Stroke.edge(ink))))
                    .shadows(ink.objectShadows, shape: shape)
            case .floating:
                shape.fill(fill ?? ink.raised)
                    // In dark mode raised is close to paper, so the edge is the rule.
                    .overlay(shape.strokeBorder(ink.boxEdge(ink.isDark || ink.increaseContrast ? ink.rule : ink.rim), lineWidth: ink.boxEdgeWidth(Stroke.edge(ink))))
                    .shadows(ink.floatingShadows, shape: shape)
            case .modal:
                shape.fill(fill ?? ink.raised)
                    .overlay(shape.strokeBorder(ink.boxEdge(ink.isDark || ink.increaseContrast ? ink.rule : ink.rim), lineWidth: ink.boxEdgeWidth(Stroke.edge(ink))))
                    .shadows(ink.modalShadows, shape: shape)
            }
        }
    }
}

extension View {
    /// The fill, edge and shadows of `level`, in a rounded shape of `radius`.
    func elevation(_ level: Elevation, radius: CGFloat, fill: Color? = nil) -> some View {
        modifier(Elevated(level: level, radius: radius, fill: fill))
    }
}

/// Puts the right `MailInk` in the environment for the appearance and contrast the system reports.
struct Inked: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.forceIncreaseContrast) private var forceContrast
    @Environment(\.theme) private var theme
    @Environment(\.accentHex) private var accentHex
    @Environment(\.look) private var look
    @Environment(\.themeColours) private var themeColours

    func body(content: Content) -> some View {
        let chosen = Theme.named(theme)
        // Settings' Appearance beats the Mac's light or dark; a theme that is always dark beats both.
        let dark = look.appearance == .system ? scheme == .dark : look.appearance == .dark
        let ink = chosen.ink(dark: dark, increaseContrast: forceContrast || look.increaseContrast || contrast == .increased,
                             accent: AccentColour.parse(accentHex),
                             colours: themeColours[ThemeColours.key(theme: chosen.id, dark: dark || chosen.alwaysDark)]).wearing(look)
        content
            .environment(\.ink, ink)
            .environment(\.colorScheme, ink.isDark ? .dark : (look.appearance == .light ? .light : scheme))
            .tint(ink.accent)
            .foregroundStyle(ink.primary)
    }
}

extension View {
    func inked() -> some View { modifier(Inked()) }
}

extension EnvironmentValues {
    /// Settings' Look choices. The standard ones leave every theme exactly as it is drawn.
    @Entry var look: LookChoices = .standard
}
