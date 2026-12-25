// Unfold's measures and drawing: the three columns at each window width, the wide headline face, the open band's tint, the full-width rules, and the small word-and-key rows its actions are drawn as.
import SwiftUI

/// The three columns every line keeps to: who, what, and the one fact or the actions. They tighten in a small window and stack in
/// a narrow one.
struct UnfoldColumns: Equatable {
    var left: CGFloat = 156
    var right: CGFloat = 118
    var gap: CGFloat = 32
    var leading: CGFloat = 28
    var trailing: CGFloat = 32
    /// The open email's headline, and a line's that needs you.
    var open: CGFloat = 35
    var line: CGFloat = 21
    /// Under 640: one column, the actions in a row along the bottom.
    var stacked = false

    static func at(_ width: CGFloat) -> UnfoldColumns {
        if width >= 940 { return UnfoldColumns() }
        if width >= 640 { return UnfoldColumns(left: 104, right: 100, gap: 20, leading: 26, trailing: 20, open: 26, line: 19) }
        return UnfoldColumns(left: 0, right: 0, gap: 0, leading: 26, trailing: 20, open: 24, line: 18, stacked: true)
    }

    /// Where the middle column starts, from the window's edge.
    var middle: CGFloat { stacked ? leading : leading + left + gap }
}

/// Unfold's fixed heights and widths.
enum Unfold {
    static let bar: CGFloat = 46
    /// A line that needs you, and one that is just for reading.
    static let need: CGFloat = 64
    static let read: CGFloat = 42
    static let header: CGFloat = 88
    static let action: CGFloat = 30
    static let answer: CGFloat = 37
    /// The widest an email's plain words, and the answers under them, are set.
    static let words: CGFloat = 660
    static let answers: CGFloat = 700
    /// The unread dot's centre from the window's edge.
    static let dot: CGFloat = 15

    /// Opening and closing: about 0.3 s with no bounce, or a short fade under Reduce Motion.
    static func motion(reduce: Bool) -> Animation { Moves.spring(reduce: reduce, 0.3) }
}

extension EnvironmentValues {
    @Entry var unfold: UnfoldColumns = UnfoldColumns()
}

extension MailInk {
    /// A headline's face: the system font set wide, or the theme's own display face as it is.
    func headline(_ size: CGFloat, _ weight: Font.Weight) -> Font {
        let face = face(for: .display)
        let font = displayFont(size: size, weight: weight)
        return face.family == nil && face.design == .default ? font.width(.expanded) : font
    }

    /// What marks the open thing, laid over the page: a tint of the accent, or the wash where a theme keeps colour out of its page.
    var openTint: Color { style.links == .underlinedInk ? wash : accent.opacity(isDark ? 0.17 : 0.11) }

    /// Text at a size between the scale's, in the theme's body face.
    func words(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        face(for: .body).font(size: size * style.body.scale, weight: style.body.weight ?? weight)
    }
}

/// The open band's ground: the window's own surface with a tint of the accent. Themes that keep colour out of their page take
/// the wash; loud ones take their open row's block. Always solid, since the email scrolls under its header.
struct OpenBand: View {
    @Environment(\.ink) private var ink

    var body: some View {
        if let loud = ink.style.loud {
            loud.openRow
        } else {
            ZStack {
                SheetFill()
                ink.openTint
            }
        }
    }
}

/// The full-width line between bands.
struct BandRule: View {
    @Environment(\.ink) private var ink
    var body: some View {
        Rectangle().fill(ink.rule).frame(height: max(ink.hairline, 1)).accessibilityHidden(true)
    }
}

/// Words that do something, with the key that does the same: "Archive      E". Fills its column, so a click anywhere on the row
/// counts.
struct ActionRow: View {
    var title: String
    var key: String?
    var busy = false
    var help: String?
    var action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button { if !busy { action() } } label: { ActionRowFace(title: title, key: key, busy: busy, hovering: hovering) }
            .buttonStyle(FaceStyle(radius: 5, scales: false))
            .onHover { hovering = $0 }
            .modifier(OptionalHelp(help: help))
            .accessibilityLabel(title)
    }
}

struct ActionRowFace: View {
    var title: String
    var key: String?
    var busy = false
    var hovering = false
    @Environment(\.ink) private var ink
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        HStack(spacing: Space.s) {
            Text(title).font(ink.words(15)).foregroundStyle(ink.primary).lineLimit(1).fixedSize()
                .underline(hovering && enabled, color: ink.rule)
            Spacer(minLength: 0)
            if busy { ProgressDot() } else if let key { Text(key).type(.note).foregroundStyle(ink.secondary) }
        }
        .frame(height: Unfold.action)
        .contentShape(Rectangle())
    }
}

/// A word in the top bar or a header: semibold ink for the one in use, quiet otherwise, ink under the pointer.
struct BarWord: View {
    var title: String
    var key: String?
    var on = false
    var help: String?
    var action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) { BarWordFace(title: title, key: key, on: on, hovering: hovering) }
            .buttonStyle(FaceStyle(radius: 5, scales: false))
            .onHover { hovering = $0 }
            .modifier(OptionalHelp(help: help))
            .accessibilityLabel(title)
            .accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct BarWordFace: View {
    var title: String
    var key: String?
    var chevron = false
    var on = false
    var hovering = false
    @Environment(\.ink) private var ink

    var body: some View {
        HStack(spacing: 6) {
            // The heavier word's width is kept whichever is on, so the words beside it never shift.
            Text(title).font(ink.words(15, .semibold)).hidden()
                .overlay { Text(title).font(ink.words(15, on ? .semibold : .regular)).fixedSize() }
                .foregroundStyle(on || hovering ? ink.primary : ink.secondary)
            if chevron { Image(systemName: "chevron.down").icon(10, .semibold).foregroundStyle(ink.secondary).accessibilityHidden(true) }
            if let key { Text(key).type(.small).foregroundStyle(ink.secondary) }
        }
        .lineLimit(1)
        .fixedSize()
        .frame(height: Height.regular)
        .contentShape(Rectangle())
    }
}
