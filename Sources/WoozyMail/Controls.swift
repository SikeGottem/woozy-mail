// The field and chip half of the one control set: a typed value on a hairline (LineField), a word that acts like one, chips for one choice, a toggle, an added detail or a file, a menu drawn as words (MenuWord), a menu in a box (Dropdown), and the paper box things are written or searched in (BoxField).
import SwiftUI

extension View {
    /// Figures of equal width when `on`, so a time does not shift as it is typed.
    @ViewBuilder func monospacedDigit(_ on: Bool) -> some View {
        if on { monospacedDigit() } else { self }
    }
}

/// The line under a typed value: accent while it has the keyboard, red when what is in it cannot be read, grey on hover,
/// else a hairline.
struct InlineUnderline: View {
    var focused: Bool
    var hovering: Bool
    var bad: Bool
    @Environment(\.ink) private var ink

    var body: some View {
        let colour = bad ? ink.red : (focused ? ink.accent : (hovering ? ink.secondary : ink.rule))
        Rectangle()
            .fill(colour)
            .frame(height: bad || focused ? Stroke.focus : ink.hairline)
            .animation(Moves.hover, value: focused)
            .animation(Moves.hover, value: hovering)
            .accessibilityHidden(true)
    }
}

/// A short typed value drawn as words on a hairline: no box, the line turns accent while it has the keyboard. `lines` lets it
/// grow downwards as the words wrap, up to that many lines.
struct LineField<F: Hashable>: View {
    var label: String
    @Binding var text: String
    var placeholder: String
    var focus: FocusState<F?>.Binding
    var field: F
    /// Nil fills the width it is given.
    var width: CGFloat?
    var style: TypeStyle = .body
    var weight: Font.Weight = .regular
    var digits = false
    var bad = false
    /// Nil keeps it to one line.
    var lines: ClosedRange<Int>?
    /// Room kept clear at the end of the line for something drawn over it (the reply's Draft it), so typed words stop short
    /// of it while the line itself still runs the full width.
    var trailingInset: CGFloat = 0
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot
    @State private var hovering = false

    var body: some View {
        let focused = focus.wrappedValue == field
        Group {
            if isSnapshot {
                Text(text.isEmpty ? placeholder : text)
                    .type(style, weight)
                    .monospacedDigit(digits)
                    .foregroundStyle(text.isEmpty ? (bad ? ink.red : ink.secondary) : (bad ? ink.red : ink.primary))
                    .lineLimit(lines.map { $0.upperBound } ?? 1)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: lines != nil)
            } else if let lines {
                TextField(text: $text, prompt: clearPrompt, axis: .vertical) { Text(label) }
                    .textFieldStyle(.plain)
                    .type(style, weight)
                    .lineLimit(lines)
                    .foregroundStyle(bad ? ink.red : ink.primary)
                    .focused(focus, equals: field)
                    .background(alignment: .topLeading) { placeholderText }
            } else {
                TextField(text: $text, prompt: clearPrompt) { Text(label) }
                    .textFieldStyle(.plain)
                    .type(style, weight)
                    .monospacedDigit(digits)
                    .foregroundStyle(bad ? ink.red : ink.primary)
                    .focused(focus, equals: field)
                    .background(alignment: .leading) { placeholderText }
            }
        }
        .padding(.trailing, trailingInset)
        .padding(.vertical, Space.xs)
        .padding(.bottom, Space.hair)
        .frame(minHeight: Height.compact, alignment: .bottomLeading)
        .frame(width: width, alignment: .leading)
        .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
        .overlay(alignment: .bottom) { InlineUnderline(focused: focused, hovering: hovering, bad: bad) }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .accessibilityLabel(bad ? "\(label), not a time yet" : label)
    }

    /// The field's own prompt, clear: it keeps the field's measure, while the words seen are drawn behind it.
    private var clearPrompt: Text { Text(placeholder).foregroundStyle(Color.clear) }

    /// Drawn behind the field rather than as its prompt, which keeps the colour it first had and so could not turn red.
    @ViewBuilder private var placeholderText: some View {
        if text.isEmpty {
            Text(placeholder).type(style, weight).foregroundStyle(bad ? ink.red : ink.secondary).lineLimit(1)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

/// A button drawn exactly like a `LineField` at rest, at its natural width: the day in the event form.
struct InlineWord: View {
    var title: String
    var style: TypeStyle = .body
    /// True while what it opens is open: the line turns accent.
    var on = false
    var action: () -> Void
    @Environment(\.ink) private var ink
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .type(style)
                .monospacedDigit()
                .foregroundStyle(ink.primary)
                .padding(.vertical, Space.xs)
                .padding(.bottom, Space.hair)
                .frame(minHeight: Height.compact, alignment: .bottomLeading)
                .overlay(alignment: .bottom) { InlineUnderline(focused: on, hovering: hovering && enabled, bad: false) }
                .contentShape(Rectangle())
        }
        // A field never scales.
        .buttonStyle(FaceStyle(radius: 0, scales: false))
        .fixedSize()
        .onHover { hovering = $0 }
    }
}

// MARK: - Chips

/// What a chip is for: one choice among a few, a detail turned on or off, an optional detail to add, or a file.
enum ChipKind { case choice, toggle, add, file }

/// A chip's face, 28 tall. Choice, toggle and add are words at rest, with `Edge.word` at the sides that the chip hangs past the
/// text edge like a text button: no outline (a `rule` edge under Increase Contrast only), the hover fill under the pointer and the
/// selection fill when picked. A toggle leads with a box, empty with grey words when off and filled when on. Add leads with a
/// plus in grey words. File: 10 at the sides, a
/// wash fill, the kind's icon, the name cut in the middle and its size.
struct ChipFace<Trailing: View>: View {
    var kind: ChipKind
    var title: String
    var on = false
    var hovering = false
    var busy = false
    /// A file chip's kind icon.
    var icon: String?
    /// A file chip's size, in secondary ink after the name.
    var detail: String?
    @ViewBuilder var trailing: Trailing
    @Environment(\.ink) private var ink
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ink.radius.compact, style: .continuous)
        let hot = hovering && enabled
        HStack(spacing: kind == .file ? Space.s : 6) {
            if busy {
                ProgressDot().frame(width: kind == .file ? 16 : nil)
            } else if kind == .file, let icon {
                Image(systemName: icon).icon(IconSize.control).foregroundStyle(ink.secondary).frame(width: 16).accessibilityHidden(true)
            } else if kind == .add {
                Image(systemName: "plus").icon(IconSize.inline, .semibold).accessibilityHidden(true)
            } else if kind == .toggle {
                // A box that fills when on, so a toggle at rest reads as a switch and not as a fact about the event.
                Image(systemName: on ? "checkmark.square.fill" : "square").icon(IconSize.inline, .medium).accessibilityHidden(true)
            }
            if kind == .file {
                Text(title).type(.note).foregroundStyle(ink.primary).lineLimit(1).truncationMode(.middle)
                if let detail { Text(detail).type(.note).foregroundStyle(ink.secondary).fixedSize() }
            } else if kind == .choice {
                ZStack {
                    // The bold words hold the width, so picking does not push the chips beside it.
                    Text(title).type(.note, .semibold).hidden()
                    Text(title).type(.note, on ? .semibold : .regular)
                }
            } else {
                Text(title).type(.note, on ? .semibold : .regular)
            }
            trailing
        }
        .foregroundStyle((kind == .add || (kind == .toggle && !on)) && !hot ? ink.secondary : ink.primary)
        .padding(.horizontal, kind == .file ? 10 : Edge.word)
        .frame(minHeight: Height.compact)
        .background(shape.fill(fill(hot)))
        .overlay {
            // At rest only a file chip is a shape; the others show an edge only under Increase Contrast.
            if ink.increaseContrast && (kind == .file || !on) { shape.strokeBorder(ink.rule, lineWidth: Stroke.outline) }
        }
        .contentShape(shape)
        .animation(Moves.hover, value: hot)
    }

    private func fill(_ hot: Bool) -> Color {
        switch kind {
        case .file: hot ? ink.buttonFill : ink.wash
        case .add: hot ? ink.hover : .clear
        case .choice, .toggle: on ? ink.selection : (hot ? ink.hover : .clear)
        }
    }
}

extension ChipFace where Trailing == EmptyView {
    init(kind: ChipKind, title: String, on: Bool = false, hovering: Bool = false, busy: Bool = false, icon: String? = nil, detail: String? = nil) {
        self.init(kind: kind, title: title, on: on, hovering: hovering, busy: busy, icon: icon, detail: detail) { EmptyView() }
    }
}

/// A chip as a button: a choice among a few (lengths, reply directions), a detail turned on or off, or a detail to add.
struct Chip: View {
    @Environment(\.ink) private var ink
    var kind: ChipKind = .choice
    var title: String
    var on = false
    /// Something is on its way: a slow dot before the words.
    var busy = false
    /// For VoiceOver, when the words alone don't say it. Nil reads the words ("Add place" for an add chip).
    var label: String?
    var action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) { ChipFace(kind: kind, title: title, on: on, hovering: hovering, busy: busy) }
            .buttonStyle(FaceStyle(radius: ink.radius.compact))
            .fixedSize()
            .onHover { hovering = $0 }
            // Like a text button, the face hangs past the words so the words sit on the text edge.
            .padding(.horizontal, kind == .file ? 0 : -Edge.word)
            .accessibilityLabel(label ?? (kind == .add ? "Add \(title.lowercased())" : title))
            .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
}

/// An add chip that opens a menu of choices: picking one adds it ("+ Alert"). Drawn as its face in pictures.
struct ChipMenu<Items: View>: View {
    @Environment(\.ink) private var ink
    var title: String
    @ViewBuilder var items: Items
    @Environment(\.isSnapshot) private var isSnapshot
    @State private var hovering = false

    var body: some View {
        if isSnapshot {
            ChipFace(kind: .add, title: title).padding(.horizontal, -Edge.word)
        } else {
            Menu { items } label: { ChipFace(kind: .add, title: title, hovering: hovering) }
                .menuStyle(.button)
                .buttonStyle(FaceStyle(radius: ink.radius.compact))
                .menuIndicator(.hidden)
                .fixedSize()
                .onHover { hovering = $0 }
                .padding(.horizontal, -Edge.word)
                .accessibilityLabel("Add \(title.lowercased())")
        }
    }
}

// MARK: - Menus

/// What a menu drawn as words looks like: an optional dot, the words on the field's hairline, and a small up-down chevron. Its
/// hover fill hangs past the words, so the words stay on the text edge.
private struct MenuWordFace: View {
    var title: String
    var tail: String?
    var style: TypeStyle
    var colour: Color
    var dot: Color?
    var hovering: Bool
    @Environment(\.ink) private var ink

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ink.radius.compact, style: .continuous)
        HStack(spacing: 6) {
            if let dot { Dot(color: dot, size: 8) }
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(title).type(style).foregroundStyle(colour)
                if let tail { Text(tail).type(style).foregroundStyle(ink.secondary) }
            }
            Image(systemName: "chevron.up.chevron.down")
                .icon(IconSize.inline)
                .foregroundStyle(ink.secondary)
                .accessibilityHidden(true)
        }
        .padding(.vertical, Space.xs)
        .overlay(alignment: .bottom) { InlineUnderline(focused: false, hovering: hovering, bad: false) }
        .padding(.horizontal, Edge.word)
        .frame(minHeight: Height.compact)
        .background(shape.fill(hovering ? ink.hover : .clear))
        .contentShape(shape)
        .animation(Moves.hover, value: hovering)
    }
}

/// A menu in a line form or a sentence that reads as words: "Repeats every week ⌃". Never a system pop-up button, which draws
/// tinted blue on a Mac with tinted controls. Put a checkmark Label on the current item.
struct MenuWord<Items: View>: View {
    var title: String
    /// Quiet words that end the phrase the menu sits in (", just you"), drawn before the chevron so it never splits the phrase.
    var tail: String?
    var style: TypeStyle = .note
    var colour: Color?
    var dot: Color?
    /// For VoiceOver: what is being picked.
    var label: String
    @ViewBuilder var items: Items
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false

    var body: some View {
        let face = MenuWordFace(title: title, tail: tail, style: style, colour: colour ?? ink.primary, dot: dot, hovering: hovering && enabled)
        Group {
            if isSnapshot {
                face
            } else {
                Menu { items } label: { face }
                    .menuStyle(.button)
                    .buttonStyle(FaceStyle(radius: ink.radius.compact, scales: false))
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .onHover { hovering = $0 }
                    .accessibilityLabel(label)
                    .accessibilityValue(title)
            }
        }
        .padding(.horizontal, -Edge.word)
    }
}

/// The Tasks screen's menus (a task's status and project, the table's filters): the Mac's own pull-down, at note size, with the
/// system's chevron and the system's menu. In a row it is borderless (words and chevron); in the filter bar it has the pop-up
/// button's bezel, so it reads as a control. Drawn as its face in pictures, where AppKit controls do not draw.
struct SystemMenu<Items: View>: View {
    var title: String
    var dot: Color?
    var colour: Color?
    /// For VoiceOver: what is being picked.
    var label: String
    /// The pop-up button's rounded bezel, for a menu that stands on its own (the filter bar).
    var bezel = false
    @ViewBuilder var items: Items
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot

    var body: some View {
        if isSnapshot {
            HStack(spacing: Space.xs) {
                if let dot { Dot(color: dot, size: 8) }
                Text(title).type(.note).foregroundStyle(colour ?? ink.primary).lineLimit(1)
                Image(systemName: bezel ? "chevron.up.chevron.down" : "chevron.down").icon(IconSize.inline - 3, .semibold)
                    .foregroundStyle(ink.secondary)
            }
            .padding(.horizontal, bezel ? Space.s : 0)
            .frame(minHeight: bezel ? 22 : Height.compact)
            .background {
                if bezel {
                    RoundedRectangle(cornerRadius: 6, style: .continuous).fill(ink.paper)
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(ink.rule, lineWidth: Stroke.outline))
                }
            }
            .frame(minHeight: Height.compact)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityValue(title)
        } else {
            // A system menu draws only words and symbols in its label, so the dot sits just before it.
            HStack(spacing: 6) {
                if let dot { Dot(color: dot, size: 8) }
                menu
                    .controlSize(.small)
                    .fixedSize()
                    .accessibilityLabel(label)
                    .accessibilityValue(title)
            }
            .frame(minHeight: Height.compact)
        }
    }

    @ViewBuilder private var menu: some View {
        let words = Text(title).type(.note).foregroundStyle(colour ?? ink.primary).lineLimit(1)
        if bezel {
            Menu { items } label: { words }
                .menuStyle(.button)
                .buttonStyle(.bordered)
                .menuIndicator(.visible)
        } else {
            Menu { items } label: { words }
                .menuStyle(.button)
                .buttonStyle(.borderless)
                .menuIndicator(.visible)
                .tint(ink.primary)
        }
    }
}

/// A plain checkbox with note words, the Mac's own: the table's Hide done. Drawn as its face in pictures.
struct CheckWord: View {
    var title: String
    @Binding var on: Bool
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot

    var body: some View {
        if isSnapshot {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                    .fill(on ? ink.accent : ink.paper)
                    .overlay {
                        if on {
                            Image(systemName: "checkmark").icon(9, .bold).foregroundStyle(ink.onAccent)
                        } else {
                            RoundedRectangle(cornerRadius: 3.5, style: .continuous).strokeBorder(ink.rule, lineWidth: Stroke.outline)
                        }
                    }
                    .frame(width: 14, height: 14)
                Text(title).type(.note).foregroundStyle(ink.primary)
            }
            .frame(minHeight: Height.compact)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityValue(on ? "On" : "Off")
        } else {
            Toggle(isOn: $on) { Text(title).type(.note).foregroundStyle(ink.primary) }
                .toggleStyle(.checkbox)
                .controlSize(.small)
                .type(.note)
                .frame(minHeight: Height.compact)
        }
    }
}

/// A menu in a box form (the task strip's project and priority, the From address): the `BoxField` look, the chosen value and
/// an up-down chevron. Never a system pop-up. Drawn as its face in pictures.
struct Dropdown<Items: View>: View {
    var title: String
    var dot: Color?
    /// For VoiceOver: what is being picked.
    var label: String
    @ViewBuilder var items: Items
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot

    var body: some View {
        let face = HStack(spacing: Space.s) {
            if let dot { Dot(color: dot) }
            Text(title).type(.body).foregroundStyle(ink.primary).lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.up.chevron.down").icon(IconSize.inline).foregroundStyle(ink.secondary).accessibilityHidden(true)
        }
        .boxField()
        .contentShape(Rectangle())
        if isSnapshot {
            face
        } else {
            Menu { items } label: { face }
                .menuStyle(.button)
                .buttonStyle(FaceStyle(radius: ink.radius.control, scales: false))
                .menuIndicator(.hidden)
                .accessibilityLabel(label)
                .accessibilityValue(title)
        }
    }
}

// MARK: - The box

/// The one paper box things are written or searched in: a `rule` edge at rest, `secondary` under the pointer, `accent` while it
/// has the keyboard. One line is 36 tall at the control radius; a box of many lines uses the box radius.
struct BoxField: ViewModifier {
    var focused: Bool
    var multiline: Bool
    var minHeight: CGFloat?
    @Environment(\.ink) private var ink
    @State private var hovering = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: multiline ? ink.radius.box : ink.radius.control, style: .continuous)
        content
            .padding(.horizontal, Space.m)
            .padding(.vertical, Space.s)
            .frame(maxWidth: .infinity, minHeight: max(Height.regular, minHeight ?? 0), alignment: multiline ? .topLeading : .leading)
            .background(shape.fill(ink.paper))
            .overlay(shape
                .strokeBorder(focused ? ink.accent : (hovering ? ink.secondary : ink.rule), lineWidth: focused ? Stroke.focus : Stroke.outline)
                .animation(Moves.hover, value: focused)
                .animation(Moves.hover, value: hovering))
            .onHover { hovering = $0 }
    }
}

extension View {
    /// The paper box: one line by default, `multiline` for a box of many lines.
    func boxField(focused: Bool = false, multiline: Bool = false, minHeight: CGFloat? = nil) -> some View {
        modifier(BoxField(focused: focused, multiline: multiline, minHeight: minHeight))
    }
}
