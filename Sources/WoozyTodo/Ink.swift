// The resolved colours a view draws with, as one theme gives them for one appearance; and the three-step type scale. Never .secondary, .tertiary or the system accent.
import AppKit
import SwiftUI
import WoozyTodoCore

/// Every colour role a view can ask for. A theme's palette holds one complete set per appearance and contrast setting; views read the
/// set for the moment from the environment.
struct Ink: Equatable {
    var isDark: Bool
    var increaseContrast: Bool
    var primary: Color
    var secondary: Color
    var accent: Color
    var amber: Color
    var red: Color
    /// Progress and live work.
    var green: Color
    /// The ground words sit on, so they always sit on the same colour whatever is behind the panel.
    var surface: Color
    /// The surface's edge.
    var rim: Color
    /// Row hover and field fill. Quiet enough to keep the ink ratios.
    var wash: Color
    var cursorFill: Color
    /// A rule between a group's label and its count.
    var rule: Color
    /// A quiet button's fill: a step up from the row wash it sits on.
    var buttonFill: Color
    /// Words and glyphs on an accent or green fill.
    var onAccent: Color
    /// A row a drop would land under.
    var dropFill: Color
    /// The approvals card.
    var attentionFill: Color
    /// The pill ring's unfilled track.
    var ringTrack: Color
    /// What the surface's shadows are cast in.
    var shadow: Color
    /// One colour per project, picked by `projectColourIndex`.
    var projectDots: [Color]
    /// Set from the theme's shape when it resolves: the surface's edge.
    var hairlineWidth: CGFloat = 0.5

    /// Classic's colours. Tests that pin today's look use this; the app reads its colours from the current theme.
    static func make(dark: Bool, increaseContrast: Bool) -> Ink {
        Theme.classic.ink(dark: dark, increaseContrast: increaseContrast)
    }

    var primaryNS: NSColor { NSColor(primary) }
    var secondaryNS: NSColor { NSColor(secondary) }

    func projectDot(_ name: String?) -> Color? {
        WoozyTodoCore.projectColourIndex(name).map { projectDots[$0 % projectDots.count] }
    }
}

extension EnvironmentValues {
    @Entry var ink: Ink = .make(dark: false, increaseContrast: false)
    /// True when rendering through ImageRenderer, which can't draw AppKit-backed views.
    @Entry var isSnapshot: Bool = false
}

/// The three-step type scale. Nothing is smaller than 14. The sizes here are Classic's; a theme's own are in `ThemeType`.
enum TypeStyle {
    /// The panel's one heading.
    case title
    /// Everything he reads: task titles, the pill.
    case body
    /// Group labels, actions and the facts under a title.
    case note

    var size: CGFloat {
        switch self {
        case .title: 22
        case .body: 16
        case .note: 14
        }
    }

    /// Extra space between wrapped lines to reach line heights of 28, 22 and 19.
    var lineSpacing: CGFloat {
        switch self {
        case .title: 2
        case .body: 3
        case .note: 2
        }
    }
}

/// A style in the theme's type: its family for the role, its size, weight and line spacing.
private struct ThemedType: ViewModifier {
    let style: TypeStyle
    let weight: Font.Weight
    let role: TypeRole?
    let italic: Bool
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        let role = role ?? style.defaultRole
        let tracking = theme.type.tracking(role)
        let oblique = italic && !theme.type.hasItalicCached(style, role: role)
        let base = content
            .font(theme.type.font(style, weight, role: role, italic: italic))
            .lineSpacing(theme.type.lineSpacing(style))
        // Only when the theme asks: untracked, upright-capable type is exactly what it always was.
        if tracking != 0 || oblique {
            base
                .tracking(tracking)
                .modifier(Oblique(active: oblique, size: theme.type.size(style)))
        } else {
            base
        }
    }
}

/// Italic for a family with no italic face: the upright words slanted 12 degrees, with the slant's overhang added to their width so
/// what's measured (`ThemeType.obliqueOverhang`) is what's drawn.
private struct Oblique: ViewModifier {
    let active: Bool
    let size: CGFloat

    func body(content: Content) -> some View {
        if active {
            let overhang = ThemeType.obliqueOverhang(size)
            content
                .transformEffect(CGAffineTransform(a: 1, b: 0, c: -ThemeType.obliqueSlant, d: 1, tx: overhang, ty: 0))
                .padding(.trailing, overhang)
        } else {
            content
        }
    }
}

extension View {
    /// Text in the theme's type. Italic goes through here, never `.italic()`, so it's measured in the same face it's drawn in.
    func type(_ style: TypeStyle, _ weight: Font.Weight = .regular, role: TypeRole? = nil, italic: Bool = false) -> some View {
        modifier(ThemedType(style: style, weight: weight, role: role, italic: italic))
    }

    /// An SF Symbol at a point size and weight, scaled by the theme.
    func symbol(_ size: CGFloat, _ weight: Font.Weight = .regular) -> some View {
        modifier(ThemedSymbol(size: size, weight: weight))
    }
}

private struct ThemedSymbol: ViewModifier {
    let size: CGFloat
    let weight: Font.Weight
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        content.font(theme.symbolFont(size, weight))
    }
}
