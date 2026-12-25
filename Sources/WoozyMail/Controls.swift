// The field and chip half of the one control set: a typed value on a hairline (LineField), a value in a filled well (FilledField, FilledWord), chips for one choice, an added detail or a file, a switch (SwitchToggle), a menu drawn as words (MenuWord), a menu in a box (Dropdown), and the paper box things are written or searched in (BoxField).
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
        let colour = bad ? ink.red : (focused ? ink.choiceMark : (hovering ? ink.secondary : ink.rule))
        Rectangle()
            .fill(colour)
            .frame(height: bad || focused ? Stroke.focus : ink.hairline)
            .animation(Moves.hover, value: focused)
            .animation(Moves.hover, value: hovering)
            .accessibilityHidden(true)
    }
}

/// Sets a font when there is one, and otherwise leaves the one around it. Nearest the words, it wins over the style's.
private struct OwnFace: ViewModifier {
    var face: Font?
    func body(content: Content) -> some View { if let face { content.font(face) } else { content } }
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
    /// False draws no line at rest: a hairline under the pointer, the accent line only while it has the keyboard (the event
    /// form's title, which is the card's heading as much as a blank).
    var restLine = true
    /// The placeholder's weight, when it should read lighter than typed words. Nil uses `weight`.
    var placeholderWeight: Font.Weight?
    /// A face of its own for typed words, in place of the style's.
    var face: Font?
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot
    @State private var hovering = false

    var body: some View {
        let focused = focus.wrappedValue == field
        Group {
            if isSnapshot {
                Text(text.isEmpty ? placeholder : text)
                    .modifier(OwnFace(face: face))
                    .type(style, text.isEmpty ? (placeholderWeight ?? weight) : weight)
                    .monospacedDigit(digits)
                    .foregroundStyle(text.isEmpty ? (bad ? ink.red : ink.secondary) : (bad ? ink.red : ink.primary))
                    .lineLimit(lines.map { $0.upperBound } ?? 1)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: lines != nil)
            } else if let lines {
                // A placeholder of its own weight is the field's own prompt, drawn while the field is empty in that weight:
                // one drawn behind would not sit exactly under the Mac's. Bad, the prompt is a blank and the red words are
                // drawn behind instead.
                TextField(text: $text, prompt: placeholderWeight == nil ? clearPrompt : ownPrompt, axis: .vertical) { Text(label) }
                    .textFieldStyle(.plain)
                    .modifier(OwnFace(face: face))
                    .type(style, text.isEmpty ? (placeholderWeight ?? weight) : weight)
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
        .overlay(alignment: .bottom) {
            if restLine || focused || bad || hovering { InlineUnderline(focused: focused, hovering: hovering && restLine, bad: bad) }
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .accessibilityLabel(bad ? "\(label), not a time yet" : label)
    }

    /// The field's own prompt, as blanks of about the placeholder's width: it keeps the field's measure, while the words seen
    /// are drawn behind it. The Mac draws a prompt's words in its own grey whatever colour they are given, so a clear copy of
    /// the words showed as a grey film over the ones behind.
    private var clearPrompt: Text { Text(String(repeating: "\u{2007}", count: placeholder.count)) }

    /// The prompt of a field whose placeholder has its own weight: the placeholder in `secondary`, or a blank while it is bad.
    private var ownPrompt: Text { bad ? Text(" ") : Text(placeholder).foregroundStyle(ink.secondary) }

    /// Drawn behind the field rather than as its prompt, which keeps the colour it first had and so could not turn red.
    @ViewBuilder private var placeholderText: some View {
        if text.isEmpty && (placeholderWeight == nil || bad || isSnapshot) {
            Text(placeholder).type(style, placeholderWeight ?? weight).foregroundStyle(bad ? ink.red : ink.secondary).lineLimit(1)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

/// The filled well a short value sits in when it should read as a field at a glance (the event form's day and times): a
/// `wash` fill at the compact radius, `buttonFill` under the pointer, an accent edge at `Stroke.focus` while it has the
/// keyboard or what it opens is open, a red edge when what is in it cannot be read, and a `rule` edge under Increase Contrast.
/// Its edge sits on the text edge; the words are `Space.s` in from it.
struct Well: ViewModifier {
    var focused: Bool
    var bad = false
    /// A click in the well's padding, outside the words: the time fields take the keyboard from it.
    var tap: (() -> Void)?
    @Environment(\.ink) private var ink
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false

    func body(content: Content) -> some View {
        if ink.style.controls == .lined { lined(content) } else { filled(content) }
    }

    /// Lines only: no fill, a bottom rule (accent while it has the keyboard, red when bad).
    private func lined(_ content: Content) -> some View {
        content
            .padding(.horizontal, Space.s)
            .frame(minHeight: Height.compact)
            .background {
                let hit = Color.clear.contentShape(Rectangle())
                if let tap { hit.onTapGesture { tap() } } else { hit }
            }
            .overlay(alignment: .bottom) {
                InlineUnderline(focused: focused, hovering: hovering && enabled, bad: bad)
            }
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }

    private func filled(_ content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: ink.radius.compact, style: .continuous)
        return content
            .padding(.horizontal, Space.s)
            .frame(minHeight: Height.compact)
            .background {
                let fill = shape.fill(hovering && enabled && !focused ? ink.buttonFill : ink.wash)
                // Only a field takes a click here; inside a button (the day) a gesture would swallow the button's own click.
                if let tap { fill.onTapGesture { tap() } } else { fill }
            }
            .overlay {
                if bad || focused {
                    shape.strokeBorder(bad ? ink.red : ink.accent, lineWidth: ink.boxEdgeWidth(Stroke.focus))
                } else if let outline = ink.style.outline {
                    shape.strokeBorder(outline.colour, lineWidth: outline.width)
                } else if ink.increaseContrast {
                    shape.strokeBorder(ink.rule, lineWidth: Stroke.outline)
                }
            }
            .contentShape(shape)
            .onHover { hovering = $0 }
            .animation(Moves.hover, value: hovering)
            .animation(Moves.hover, value: focused)
    }
}

extension View {
    func well(focused: Bool, bad: Bool = false, tap: (() -> Void)? = nil) -> some View {
        modifier(Well(focused: focused, bad: bad, tap: tap))
    }
}

/// A short typed value in a filled well, body size, filling the width it is given: the event form's start and end times.
struct FilledField<F: Hashable>: View {
    var label: String
    @Binding var text: String
    var placeholder: String
    var focus: FocusState<F?>.Binding
    var field: F
    var digits = false
    var bad = false
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot

    var body: some View {
        Group {
            if isSnapshot {
                Text(text.isEmpty ? placeholder : text)
                    .type(.body)
                    .monospacedDigit(digits)
                    .foregroundStyle(bad ? ink.red : (text.isEmpty ? ink.secondary : ink.primary))
                    .lineLimit(1)
            } else {
                TextField(text: $text, prompt: Text(placeholder).foregroundStyle(ink.secondary)) { Text(label) }
                    .textFieldStyle(.plain)
                    .type(.body)
                    .monospacedDigit(digits)
                    .foregroundStyle(bad ? ink.red : ink.primary)
                    .lineLimit(1)
                    .focused(focus, equals: field)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .well(focused: focus.wrappedValue == field, bad: bad) { focus.wrappedValue = field }
        .accessibilityLabel(bad ? "\(label), not a time yet" : label)
    }
}

/// A button drawn as a `FilledField`: the event form's day, which opens a month to pick from. Its natural width, or the width
/// it is given when `fills`.
struct FilledWord: View {
    var title: String
    /// True while what it opens is open: the accent edge, as a field with the keyboard.
    var on = false
    var fills = false
    var action: () -> Void
    @Environment(\.ink) private var ink

    var body: some View {
        Button(action: action) {
            Text(title)
                .type(.body)
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()
                .frame(maxWidth: fills ? .infinity : nil, alignment: .leading)
                .well(focused: on)
        }
        // A field never scales.
        .buttonStyle(FaceStyle(radius: ink.radius.compact, scales: false))
        .fixedSize(horizontal: !fills, vertical: false)
    }
}

// MARK: - Chips

/// What a chip is for: one choice among a few, an optional thing to add (words), an optional detail to add to a form (a filled
/// chip with its glyph), or a file.
enum ChipKind { case choice, add, detail, file }

/// A chip's face, 28 tall. Choice and add are words at rest, with `Edge.word` at the sides that the chip hangs past the text
/// edge like a text button: no outline (a `rule` edge under Increase Contrast only), the hover fill under the pointer and the
/// selection fill when picked. Add leads with a plus in grey words. Detail and file are filled (10 at the sides for a file, 8
/// for a detail): a wash fill (`buttonFill` under the pointer) and their icon in grey. A detail's word is `primary`; a file's name is cut in the middle
/// and followed by its size.
struct ChipFace<Trailing: View>: View {
    var kind: ChipKind
    var title: String
    var on = false
    var hovering = false
    var busy = false
    /// A file chip's kind icon, or a detail chip's glyph.
    var icon: String?
    /// A file chip's size, in secondary ink after the name.
    var detail: String?
    @ViewBuilder var trailing: Trailing
    @Environment(\.ink) private var ink
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ink.radius.compact, style: .continuous)
        let hot = hovering && enabled
        let filled = kind == .file || kind == .detail
        HStack(spacing: kind == .file ? Space.s : (kind == .detail ? Space.xs : 6)) {
            if busy {
                ProgressDot().frame(width: kind == .file ? 16 : nil)
            } else if kind == .file, let icon {
                Image(systemName: icon).icon(IconSize.control).foregroundStyle(ink.secondary).frame(width: 16).accessibilityHidden(true)
            } else if kind == .detail, let icon {
                Image(systemName: icon).icon(IconSize.inline).foregroundStyle(ink.secondary).accessibilityHidden(true)
            } else if kind == .add {
                Image(systemName: "plus").icon(IconSize.inline, .semibold).accessibilityHidden(true)
            }
            if kind == .file {
                Text(title).type(.note).foregroundStyle(ink.primary).lineLimit(1).truncationMode(.middle)
                if let detail { Text(detail).type(.note).foregroundStyle(ink.secondary).fixedSize() }
            } else if kind == .choice {
                ZStack {
                    // The bold words hold the width, so picking does not push the chips beside it.
                    Text(title).type(.note, .semibold, role: .label).hidden()
                    Text(title).type(.note, on ? .semibold : .regular, role: .label)
                }
            } else {
                Text(title).type(.note, on ? .semibold : .regular, role: .label)
            }
            trailing
        }
        .foregroundStyle(invertedPick ? ink.paper : (kind == .add && !hot ? ink.secondary : ink.primary))
        // A picked choice in a style that inverts it: the words in the ground's colour on an ink block.
        .environment(\.ink, invertedPick ? ink.inverted : ink)
        // A detail chip is a little tighter than a file chip, so the form's four fit on one line.
        .padding(.horizontal, kind == .file ? 10 : (kind == .detail ? Space.s : Edge.word))
        .frame(minHeight: Height.compact)
        .background(shape.fill(invertedPick ? ink.primary : fill(hot)))
        .overlay {
            // At rest only a file or detail chip is a shape (an outline when the style draws lines only); the others show an
            // edge only under Increase Contrast.
            if filled && ink.style.controls == .lined {
                shape.strokeBorder(hot ? ink.secondary : ink.rule, lineWidth: Stroke.outline)
            } else if let outline = ink.style.outline, filled || (kind == .choice && on) {
                // A style of blocks: a filled chip and a picked choice are outlined boxes.
                shape.strokeBorder(outline.colour, lineWidth: outline.width)
            } else if ink.increaseContrast && (filled || !on) {
                shape.strokeBorder(ink.rule, lineWidth: Stroke.outline)
            }
        }
        // On a hard shadow the chip stands on raised, so its see-through fill never shows the shadow through it.
        .background { if filled && ink.style.hardShadow != nil { shape.fill(ink.raised) } }
        .hardShadow(ink, shape: shape, on: filled && ink.style.controls == .filled)
        .contentShape(shape)
        .animation(Moves.hover, value: hot)
    }

    private var invertedPick: Bool { kind == .choice && on && ink.style.selection == .inverted }

    private func fill(_ hot: Bool) -> Color {
        switch kind {
        case .file, .detail: ink.style.controls == .lined ? (hot ? ink.hover : .clear) : (hot ? ink.buttonFill : ink.wash)
        case .add: hot ? ink.hover : .clear
        case .choice: on ? ink.selection : (hot ? ink.hover : .clear)
        }
    }
}

extension ChipFace where Trailing == EmptyView {
    init(kind: ChipKind, title: String, on: Bool = false, hovering: Bool = false, busy: Bool = false, icon: String? = nil, detail: String? = nil) {
        self.init(kind: kind, title: title, on: on, hovering: hovering, busy: busy, icon: icon, detail: detail) { EmptyView() }
    }
}

/// A chip as a button: a choice among a few (reply directions), a thing to add, or a detail to add to a form.
struct Chip: View {
    @Environment(\.ink) private var ink
    var kind: ChipKind = .choice
    var title: String
    /// A detail chip's glyph.
    var icon: String?
    var on = false
    /// Something is on its way: a slow dot before the words.
    var busy = false
    /// For VoiceOver, when the words alone don't say it. Nil reads the words ("Add place" for an add chip).
    var label: String?
    var action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) { ChipFace(kind: kind, title: title, on: on, hovering: hovering, busy: busy, icon: icon) }
            .buttonStyle(FaceStyle(radius: ink.radius.compact))
            .fixedSize()
            .onHover { hovering = $0 }
            // Like a text button, a face of words hangs past them so they sit on the text edge; a filled one sits on it.
            .padding(.horizontal, kind == .file || kind == .detail ? 0 : -Edge.word)
            .accessibilityLabel(label ?? (kind == .add || kind == .detail ? "Add \(title.lowercased())" : title))
            .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
}

/// An add or detail chip that opens a menu of choices: picking one adds it ("+ Add", a bell and Alert). Drawn as its face in
/// pictures.
struct ChipMenu<Items: View>: View {
    @Environment(\.ink) private var ink
    var title: String
    var kind: ChipKind = .add
    /// A detail chip's glyph.
    var icon: String?
    @ViewBuilder var items: Items
    @Environment(\.isSnapshot) private var isSnapshot
    @State private var hovering = false

    var body: some View {
        let hang = kind == .detail ? 0 : -Edge.word
        if isSnapshot {
            ChipFace(kind: kind, title: title, icon: icon).padding(.horizontal, hang)
        } else {
            Menu { items } label: { ChipFace(kind: kind, title: title, hovering: hovering, icon: icon) }
                .menuStyle(.button)
                .buttonStyle(FaceStyle(radius: ink.radius.compact))
                .menuIndicator(.hidden)
                .fixedSize()
                .onHover { hovering = $0 }
                .padding(.horizontal, hang)
                .accessibilityLabel("Add \(title.lowercased())")
        }
    }
}

// MARK: - Switches

/// A detail that is only on or off (Meet link, Show as free, an opened event's All day): a small switch and its note words.
/// The track is `selection` when off (`buttonFill` under the pointer) and `accent` when on, with a `raised` knob that slides
/// across; under Increase Contrast an off track takes a `rule` edge. The whole of it, switch and words, is one 28-tall button.
/// Drawn the same in pictures.
struct SwitchToggle: View {
    var title: String
    var on: Bool
    var help: String?
    var showsLabel = true
    var action: () -> Void
    @Environment(\.ink) private var ink
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    /// The switch's own measure, written once here: a 26 by 16 track and a 12 knob, 2 in from its ends.
    private static let track = CGSize(width: 26, height: 16)
    private static let knob: CGFloat = 12

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.s) {
                face
                if showsLabel {
                    Text(title).type(.note, role: .label).foregroundStyle(ink.primary)
                }
            }
            .frame(minHeight: Height.compact)
            .contentShape(Rectangle())
        }
        .buttonStyle(FaceStyle(radius: ink.radius.compact, scales: false))
        .fixedSize()
        .onHover { hovering = $0 }
        .modifier(OptionalHelp(help: help))
        .accessibilityLabel(title)
        .accessibilityValue(on ? "On" : "Off")
        .accessibilityAddTraits(.isToggle)
    }

    @ViewBuilder private var face: some View {
        if ink.style.controls == .lined { linedFace } else if ink.style.squareShapes { squareFace } else { filledFace }
    }

    /// Lines only: a thin outlined track and a square knob, both in the accent when on.
    private var linedFace: some View {
        let hot = hovering && enabled
        let travel = (Self.track.width - Self.knob) / 2 - Space.hair
        return Rectangle()
            .strokeBorder(on ? ink.accent : (hot ? ink.primary : ink.secondary), lineWidth: Stroke.outline)
            .overlay {
                Rectangle()
                    .fill(on ? ink.accent : ink.secondary)
                    .frame(width: Self.knob - 2, height: Self.knob - 2)
                    .offset(x: on ? travel : -travel)
            }
            .frame(width: Self.track.width, height: Self.track.height)
            .contentShape(Rectangle())
            .animation(Moves.spring(reduce: reduceMotion), value: on)
            .animation(Moves.hover, value: hot)
            .accessibilityHidden(true)
    }

    private var filledFace: some View {
        let hot = hovering && enabled
        let travel = (Self.track.width - Self.knob) / 2 - Space.hair
        return Capsule()
            .fill(on ? ink.accent : (hot ? ink.buttonFill : ink.selection))
            .overlay { if ink.increaseContrast && !on && ink.style.outline == nil { Capsule().strokeBorder(ink.rule, lineWidth: Stroke.outline) } }
            .overlay { if let outline = ink.style.outline { Capsule().strokeBorder(outline.colour, lineWidth: outline.width) } }
            .overlay {
                Circle()
                    // On, the knob is the ink drawn on the accent (black or white, whichever reads on it in this theme and with any
                    // picked accent). Off, in dark mode `raised` would sink into the track, so it is the light secondary ink.
                    .fill(on ? ink.onAccent : (ink.isDark ? ink.secondary : ink.raised))
                    .overlay(Circle().strokeBorder(ink.boxEdge(ink.isDark || ink.increaseContrast ? ink.rule : ink.rim),
                                                   lineWidth: min(ink.boxEdgeWidth(Stroke.edge(ink)), 1.5)))
                    .frame(width: Self.knob, height: Self.knob)
                    .offset(x: on ? travel : -travel)
            }
            .frame(width: Self.track.width, height: Self.track.height)
            .animation(Moves.spring(reduce: reduceMotion), value: on)
            .animation(Moves.hover, value: hot)
            .accessibilityHidden(true)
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
    /// Quiet words after the value (", just you"), in `secondary`, cut with it if the box runs out.
    var tail: String?
    /// For VoiceOver: what is being picked.
    var label: String
    @ViewBuilder var items: Items
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot

    var body: some View {
        let face = HStack(spacing: Space.s) {
            if let dot { Dot(color: dot) }
            Text("\(Text(title).foregroundStyle(ink.primary))\(Text(tail ?? "").foregroundStyle(ink.secondary))")
                .type(.body).lineLimit(1).truncationMode(.middle)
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
                .accessibilityValue(title + (tail ?? ""))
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
        if ink.style.controls == .lined && !multiline { lined(content) } else { boxed(content) }
    }

    /// Lines only, one line: a ruled row (the words on a bottom rule), no box.
    private func lined(_ content: Content) -> some View {
        content
            .padding(.horizontal, Space.xs)
            .padding(.vertical, Space.s)
            .frame(maxWidth: .infinity, minHeight: max(Height.regular, minHeight ?? 0), alignment: .leading)
            .overlay(alignment: .bottom) { InlineUnderline(focused: focused, hovering: hovering, bad: false) }
            .onHover { hovering = $0 }
    }

    private func boxed(_ content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: multiline ? ink.radius.box : ink.radius.control, style: .continuous)
        return content
            .padding(.horizontal, Space.m)
            .padding(.vertical, Space.s)
            .frame(maxWidth: .infinity, minHeight: max(Height.regular, minHeight ?? 0), alignment: multiline ? .topLeading : .leading)
            .background(shape.fill(ink.paper))
            .overlay(shape
                .strokeBorder(focused ? (multiline ? ink.boxEdge(ink.secondary) : ink.choiceMark) : ink.boxEdge(hovering ? ink.secondary : ink.rule),
                              lineWidth: ink.boxEdgeWidth(focused && !multiline ? Stroke.focus : Stroke.outline))
                .animation(Moves.hover, value: focused)
                .animation(Moves.hover, value: hovering))
            .hardShadow(ink, shape: shape)
            .onHover { hovering = $0 }
    }
}

extension View {
    /// The paper box: one line by default, `multiline` for a box of many lines.
    func boxField(focused: Bool = false, multiline: Bool = false, minHeight: CGFloat? = nil) -> some View {
        modifier(BoxField(focused: focused, multiline: multiline, minHeight: minHeight))
    }
}

extension SwitchToggle {
    /// Square shapes: the filled switch with a square track and a square knob, in the same colours.
    var squareFace: some View {
        let hot = hovering && enabled
        let travel = (Self.track.width - Self.knob) / 2 - Space.hair
        return Rectangle()
            .fill(on ? ink.accent : (hot ? ink.buttonFill : ink.selection))
            .overlay { if ink.increaseContrast && !on { Rectangle().strokeBorder(ink.rule, lineWidth: Stroke.outline) } }
            .overlay {
                Rectangle()
                    .fill(on ? ink.onAccent : (ink.isDark ? ink.secondary : ink.raised))
                    .overlay(Rectangle().strokeBorder(ink.isDark || ink.increaseContrast ? ink.rule : ink.rim, lineWidth: Stroke.edge(ink)))
                    .frame(width: Self.knob, height: Self.knob)
                    .offset(x: on ? travel : -travel)
            }
            .frame(width: Self.track.width, height: Self.track.height)
            .animation(Moves.spring(reduce: reduceMotion), value: on)
            .animation(Moves.hover, value: hot)
            .accessibilityHidden(true)
    }
}
