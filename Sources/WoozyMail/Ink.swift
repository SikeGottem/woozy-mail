// The one theme struct every view draws from: Woozy Todo's Classic colours value for value (light, dark, and both with Increase Contrast), its project dots and its 22 / 16 / 14 type scale.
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

    /// Classic's measured colours. Body text clears 4.5:1 on the surface in both appearances; Increase Contrast firms every edge.
    static func classic(dark: Bool, increaseContrast ic: Bool) -> MailInk {
        let dotValues: [(Double, Double, Double)] = dark
            ? [(100, 170, 255), (180, 140, 255), (80, 205, 210), (140, 150, 255), (150, 165, 185), (180, 168, 200), (205, 130, 220), (130, 200, 240)]
            : [(0, 112, 224), (136, 80, 208), (0, 140, 150), (72, 84, 200), (90, 105, 125), (112, 100, 128), (160, 70, 180), (0, 130, 190)]
        let dots = dotValues.map { Color(red: $0.0 / 255, green: $0.1 / 255, blue: $0.2 / 255) }
        if dark {
            let accent = Color(red: 120 / 255, green: 180 / 255, blue: 1)
            return MailInk(isDark: true, increaseContrast: ic,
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
        }
        return MailInk(isDark: false, increaseContrast: ic,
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

    /// The window's ground, which the list sits straight on: a step darker than the sheet, so the open email reads as the one
    /// lit thing in the window.
    var sidebar: Color {
        isDark ? Color(red: 21 / 255, green: 21 / 255, blue: 23 / 255) : Color(red: 240 / 255, green: 240 / 255, blue: 244 / 255)
    }
    /// The sheet the open email lies on, and the open row that belongs to it: white, as mail is written for.
    var paper: Color { isDark ? Color(red: 34 / 255, green: 34 / 255, blue: 37 / 255) : .white }
    /// A picked chip or toggle's fill.
    var selection: Color { isDark ? .white.opacity(increaseContrast ? 0.22 : 0.13) : .black.opacity(increaseContrast ? 0.16 : 0.085) }
    /// A row or chip under the pointer: lighter than the open row, so the two never read as the same state.
    var hover: Color { wash.opacity(0.6) }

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

    /// The system font at this size, for a view that takes a `Font` (a text editor) rather than `.type`.
    func font(_ weight: Font.Weight = .regular) -> Font { .system(size: size, weight: weight) }
}

extension View {
    /// Text in the scale: system font at the style's size, weight and line spacing.
    func type(_ style: TypeStyle, _ weight: Font.Weight = .regular) -> some View {
        font(style.font(weight))
            .lineSpacing(style.lineSpacing)
            .tracking(style.tracking)
    }

    /// A symbol at one of the two icon sizes, medium weight unless a state needs another.
    func icon(_ size: CGFloat, _ weight: Font.Weight = .medium) -> some View {
        font(.system(size: size, weight: weight))
    }
}

// MARK: - Shape, space and depth tokens (Todo's ThemeShape values)

/// Corner radii. Nested shapes: inner = outer minus the padding between them.
enum Radius {
    /// Compact (28) controls, chips, a word's hover fill, key caps, event blocks and all-day chips.
    static let compact: CGFloat = 7
    /// 36-tall controls, list and sidebar rows, the search box, dropdowns, the toolbar group's cells.
    static let control: CGFloat = 10
    /// In-flow cards (brief, info card, banner, task row) and the toolbar group.
    static let card: CGFloat = 12
    /// Writing boxes and floating cards (event card and form, snooze menu, toast).
    static let box: CGFloat = 14
    /// The reading and calendar sheets.
    static let sheet: CGFloat = 16
    /// The command bar and the key sheet.
    static let modal: CGFloat = 24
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
                shape.fill(fill ?? .clear)
                    .overlay { if ink.increaseContrast { shape.strokeBorder(ink.rule, lineWidth: Stroke.outline) } }
            case .object:
                shape.fill(fill ?? ink.raised)
                    // In dark mode the rim barely shows on paper, so the open row and the task row take the rule, as floating cards do.
                    .overlay(shape.strokeBorder(ink.isDark || ink.increaseContrast ? ink.rule : ink.rim, lineWidth: Stroke.edge(ink)))
            case .floating:
                shape.fill(fill ?? ink.raised)
                    // In dark mode raised is close to paper, so the edge is the rule.
                    .overlay(shape.strokeBorder(ink.isDark || ink.increaseContrast ? ink.rule : ink.rim, lineWidth: Stroke.edge(ink)))
                    .shadow(color: ink.shadow.opacity(ink.isDark ? 0.5 : 0.16), radius: 18, y: 6)
                    .shadow(color: ink.shadow.opacity(0.08), radius: 2, y: 1)
            case .modal:
                shape.fill(fill ?? ink.raised)
                    .overlay(shape.strokeBorder(ink.isDark || ink.increaseContrast ? ink.rule : ink.rim, lineWidth: Stroke.edge(ink)))
                    .shadow(color: ink.shadow.opacity(ink.isDark ? 0.55 : 0.26), radius: 32, y: 16)
                    .shadow(color: ink.shadow.opacity(0.08), radius: 3, y: 2)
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

    func body(content: Content) -> some View {
        let ink = MailInk.classic(dark: scheme == .dark, increaseContrast: forceContrast || contrast == .increased)
        content
            .environment(\.ink, ink)
            .tint(ink.accent)
            .foregroundStyle(ink.primary)
    }
}

extension View {
    func inked() -> some View { modifier(Inked()) }
}
