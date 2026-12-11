// The button half of the one control set and the small shared pieces every screen uses: the shared press, focus and disabled states, MailButton, TextButton, IconButton, the toolbar's glass cells, Segmented, the list's tabs, InfoCard and Banner, FloatingCard, SectionHeader, the sidebar row, the suggested-event slot, EmptyState, KeyCap, dots, the Woozy tick, a wrapping layout, the snooze menu, file chips and the open and save panels.
import AppKit
import SwiftUI
import WoozyMailCore

struct Dot: View {
    var color: Color
    var size: CGFloat = 9

    @Environment(\.ink) private var ink

    var body: some View {
        // A style that draws its marks in ink makes them small squares.
        if ink.style.loud != nil {
            // Loud: an outlined square of the dot's own colour (a picked accent stays the pick), at the dot's full size.
            Rectangle().fill(color).loudMarkEdge(ink, on: color != .clear && size > 4)
                .frame(width: size, height: size).accessibilityHidden(true)
        } else if ink.style.dots == .ink || ink.style.squareShapes {
            Rectangle().fill(color).frame(width: size - 1, height: size - 1).frame(width: size, height: size).accessibilityHidden(true)
        } else {
            Circle().fill(color).frame(width: size, height: size)
                // A style of blocks rings its marks in the outline's colour, so a pale mark still reads on any ground.
                .overlay { if let outline = ink.style.outline, color != .clear, size > 4 { Circle().strokeBorder(outline.colour, lineWidth: min(outline.width, 1.5)) } }
                .accessibilityHidden(true)
        }
    }
}

/// Liquid Glass in the live window. Snapshots get a plain fill instead, because ImageRenderer can't draw glass.
struct GlassSurface<S: Shape>: ViewModifier {
    var shape: S
    var fallback: Color
    var tint: Color?
    var interactive = false
    /// No surface at all: a style that draws lines only keeps the mark bare.
    var bare = false
    @Environment(\.isSnapshot) private var isSnapshot
    @Environment(\.ink) private var ink

    func body(content: Content) -> some View {
        if bare {
            content
        } else if isSnapshot {
            content.background(shape.fill(fallback)).overlay(shape.stroke(ink.rule, lineWidth: tint == nil ? Stroke.edge(ink) : 0))
        } else {
            content.glassEffect(glass, in: shape)
        }
    }

    private var glass: Glass {
        var glass = Glass.regular
        if let tint { glass = glass.tint(tint) }
        return interactive ? glass.interactive() : glass
    }
}

extension View {
    func glass<S: Shape>(_ shape: S, fallback: Color, tint: Color? = nil, interactive: Bool = false, bare: Bool = false) -> some View {
        modifier(GlassSurface(shape: shape, fallback: fallback, tint: tint, interactive: interactive, bare: bare))
    }
}

// MARK: - Shared states

/// The one press, disabled and keyboard-focus treatment every control shares: pressed scales to `Press.scale` (rows, fields and
/// switches pass `scales: false`), disabled fades to `Opacity.disabled`, and keyboard focus draws a `Stroke.ring` accent ring
/// 2 pt outside the control at its radius plus 2. Each control draws its own rest and hover fill.
struct FaceStyle: ButtonStyle {
    var radius: CGFloat
    var scales = true

    func makeBody(configuration: Configuration) -> some View {
        FaceBody(configuration: configuration, radius: radius, scales: scales)
    }
}

private struct FaceBody: View {
    let configuration: ButtonStyleConfiguration
    var radius: CGFloat
    var scales: Bool
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let pressed = configuration.isPressed && enabled
        configuration.label
            .focusRing(radius: radius)
            .scaleEffect(scales && pressed ? Press.scale : 1)
            .opacity(enabled ? 1 : Opacity.disabled)
            .animation(Moves.press, value: pressed)
    }
}

/// The keyboard focus ring: `Stroke.ring` in accent, 2 pt outside the control, at its radius plus 2.
///
/// `isFocused` is true for everything inside a focused focusable ancestor, not only for the control that has focus. A button
/// takes keyboard focus only while the Mac's keyboard navigation is on; with it off, a true `isFocused` can only have come from
/// a container around it, which would light every control inside at once. So the ring needs both.
struct FocusRing: ViewModifier {
    var radius: CGFloat
    @Environment(\.isFocused) private var focused
    @Environment(\.ink) private var ink

    /// Whether a control draws its ring: focused, and able to hold keyboard focus at all.
    static func draws(focused: Bool, keyboardNavigation: Bool) -> Bool { focused && keyboardNavigation }

    func body(content: Content) -> some View {
        content.overlay {
            if Self.draws(focused: focused, keyboardNavigation: NSApplication.shared.isFullKeyboardAccessEnabled) {
                if ink.style.focus == .outline {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(ink.primary, lineWidth: Stroke.outline)
                        .padding(-2)
                        .allowsHitTesting(false)
                } else {
                    RoundedRectangle(cornerRadius: radius + 2, style: .continuous)
                        .strokeBorder(ink.accent, lineWidth: Stroke.ring)
                        .padding(-2 - Stroke.ring / 2)
                        .allowsHitTesting(false)
                }
            }
        }
    }
}

extension View {
    func focusRing(radius: CGFloat) -> some View { modifier(FocusRing(radius: radius)) }
}

// MARK: - Buttons

/// The one filled button of a surface: the accent fill with `onAccent` words ("do the thing", at most one per surface). Every
/// other action is a `TextButton`. Regular is 36 tall at the control radius with body words; compact is 28 at the compact
/// radius with note words.
struct MailButtonStyle: ButtonStyle {
    enum Role { case primary }
    enum Size { case regular, compact }
    var role: Role = .primary
    var size: Size = .regular
    /// The label is a glyph alone: as a dot, the glyph sits inside it and no words follow.
    var iconOnly = false
    /// As a dot, what is drawn inside it: the button's own glyph, an arrow when it has none, or its busy mark.
    var glyph: String?
    var busy = false

    func makeBody(configuration: Configuration) -> some View {
        MailButtonBody(configuration: configuration, role: role, size: size, iconOnly: iconOnly, glyph: glyph, busy: busy)
    }
}

private struct MailButtonBody: View {
    let configuration: ButtonStyleConfiguration
    var role: MailButtonStyle.Role
    var size: MailButtonStyle.Size
    var iconOnly = false
    var glyph: String?
    var busy = false
    @Environment(\.ink) private var ink
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false

    var body: some View {
        if ink.style.primary == .dot && size == .regular { dot } else { filled }
    }

    /// The primary as a solid accent dot the control's height with the button's glyph inside it (an arrow when it has none),
    /// its words beside it in ink.
    private var dot: some View {
        let pressed = configuration.isPressed && enabled
        let hot = hovering && enabled
        return HStack(spacing: Space.s + Space.hair) {
            Circle().fill(ink.accent.opacity(pressed ? 0.84 : (hot ? 0.92 : 1)))
                .frame(width: Height.regular, height: Height.regular)
                .overlay {
                    if busy {
                        ProgressDot(color: ink.onAccent)
                    } else {
                        Image(systemName: glyph ?? "arrow.right").icon(IconSize.control, .regular)
                            .foregroundStyle(ink.onAccent).accessibilityHidden(true)
                    }
                }
            if !iconOnly {
                configuration.label
                    .type(.body, .semibold, role: .label)
                    .lineLimit(1)
                    .fixedSize()
                    .foregroundStyle(ink.primary)
                    .underline(hot)
            }
        }
        .frame(minHeight: Height.regular)
        .contentShape(Rectangle())
        .focusRing(radius: ink.radius.control)
        .scaleEffect(pressed ? Press.scale : 1)
        .opacity(enabled ? 1 : Opacity.disabled)
        .onHover { hovering = $0 }
        .animation(Moves.press, value: pressed)
        .animation(Moves.hover, value: hot)
    }

    private var filled: some View {
        let radius = size == .regular ? ink.radius.control : ink.radius.compact
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let pressed = configuration.isPressed && enabled
        let hot = hovering && enabled
        return configuration.label
            .type(size == .regular ? .body : .note, .semibold, role: .label)
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(ink.onAccent)
            .padding(.horizontal, 14)
            .frame(minHeight: size == .regular ? Height.regular : Height.compact)
            .background(shape.fill(ink.accent.opacity(pressed ? 0.84 : (hot ? 0.92 : 1))))
            .blockOutline(ink, shape: shape)
            .hardShadow(ink, shape: shape)
            .contentShape(shape)
            .focusRing(radius: radius)
            .scaleEffect(pressed ? Press.scale : 1)
            .opacity(enabled ? 1 : Opacity.disabled)
            .onHover { hovering = $0 }
            .animation(Moves.press, value: pressed)
            .animation(Moves.hover, value: hot)
    }
}

/// A filled button with its words, an optional leading icon, and a busy state: a `ProgressDot` before the words, which the
/// caller turns to the -ing form ("Adding…"). Busy takes no clicks but is not faded.
struct MailButton: View {
    var title: String
    var icon: String?
    var role: MailButtonStyle.Role = .primary
    var size: MailButtonStyle.Size = .regular
    var busy = false
    /// The icon alone, in a narrow toolbar. The words stay its accessibility label.
    var iconOnly = false
    /// "Verb, key". Nil shows the title.
    var help: String?
    var action: () -> Void
    @Environment(\.ink) private var ink

    var body: some View {
        Button { if !busy { action() } } label: {
            // As a dot the glyph (or the busy mark) is drawn inside the dot, so the label is the words alone.
            let inDot = ink.style.primary == .dot && size == .regular
            HStack(spacing: 6) {
                if inDot {
                    EmptyView()
                } else if busy {
                    ProgressDot(color: ink.onAccent)
                } else if let icon {
                    Image(systemName: icon).icon(IconSize.control, .semibold).accessibilityHidden(true)
                }
                if !(iconOnly && icon != nil) { Text(title) }
            }
            // An icon leads, so the leading side needs a little less room to look even.
            .padding(.leading, (busy || icon != nil) && !iconOnly && !inDot ? -2 : 0)
        }
        .buttonStyle(MailButtonStyle(role: role, size: size, iconOnly: iconOnly && icon != nil, glyph: icon, busy: busy))
        .allowsHitTesting(!busy)
        .help(help ?? title)
        // The words are the label; only an icon alone needs one, so a caller's own label is never fought. A theme that draws
        // them in capitals still has them spoken as written.
        .modifier(IconOnlyLabel(on: iconOnly && icon != nil, label: title))
        .modifier(SpokenAsWritten(words: title))
    }
}

/// A button that is only words: `.quiet` (secondary, the way out of a card), `.accent` (a doing word beside a status or in a
/// row: Try again, Undo, Archive all), `.destructive` (red: Delete). `leaves` marks a link out of the app with an arrow. Busy
/// shows a `ProgressDot` before the -ing words the caller passes ("Adding…") and takes no clicks, without fading. Its hover
/// fill hangs `Edge.word` past the words, so the words sit on the text edge.
struct TextButton: View {
    enum Tone { case quiet, accent, destructive }
    var title: String
    var tone: Tone = .quiet
    var leaves = false
    var size: MailButtonStyle.Size = .compact
    var icon: String?
    /// Words that come from outside (a search query) may be cut in the middle; a label of the app's own never is.
    var cuts = false
    /// Something is on its way: a slow dot before the words, and no clicks.
    var busy = false
    /// "Verb, key". Nil shows no tooltip.
    var help: String?
    var action: () -> Void
    @Environment(\.ink) private var ink
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false

    var body: some View {
        let radius = size == .compact ? ink.radius.compact : ink.radius.control
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let hot = hovering && enabled && !busy
        Button { if !busy { action() } } label: {
            HStack(spacing: Space.xs) {
                if busy {
                    ProgressDot(color: colour)
                } else if let icon { Image(systemName: icon).icon(IconSize.inline).accessibilityHidden(true) }
                Text(title)
                    .type(size == .compact ? .note : .body, tone == .accent && !leaves ? .semibold : .regular, role: .label)
                    .underline(ink.style.links == .underlinedInk || (leaves && hot))
                if leaves { Image(systemName: "arrow.up.right").icon(IconSize.inline).accessibilityHidden(true) }
            }
            .foregroundStyle(colour)
            .lineLimit(1)
            .truncationMode(.middle)
            .fixedSize(horizontal: !cuts, vertical: false)
            .padding(.horizontal, Edge.word)
            .frame(minHeight: size == .compact ? Height.compact : Height.regular)
            .background(shape.fill(hot ? (tone == .destructive ? ink.red.opacity(0.1) : ink.hover) : .clear))
            .contentShape(shape)
            .animation(Moves.hover, value: hot)
        }
        .buttonStyle(FaceStyle(radius: radius))
        .allowsHitTesting(!busy)
        .onHover { hovering = $0 }
        .modifier(OptionalHelp(help: help))
        // The words as written, whatever case a theme draws them in.
        .modifier(SpokenAsWritten(words: title))
        .padding(.horizontal, -Edge.word)
    }

    private var colour: Color {
        switch tone {
        case .quiet: ink.secondary
        case .accent: ink.style.links == .underlinedInk ? ink.primary : ink.accentText
        case .destructive: ink.red
        }
    }
}

/// An accessibility label for a button that shows only its icon.
private struct IconOnlyLabel: ViewModifier {
    var on: Bool
    var label: String

    func body(content: Content) -> some View {
        if on { content.accessibilityLabel(label) } else { content }
    }
}

/// `.help` only when there is something to say.
struct OptionalHelp: ViewModifier {
    var help: String?

    func body(content: Content) -> some View {
        if let help { content.help(help) } else { content }
    }
}

/// A square icon button: 28 in rows and cards, 36 in toolbars. A secondary glyph at rest, `buttonFill` under the pointer, and
/// an accent (or its own) glyph when it shows a state that is on.
struct IconButton: View {
    enum Size { case compact, regular }
    var icon: String
    var label: String
    var help: String
    var size: Size = .compact
    /// The glyph's colour while what it shows is on (a set star in amber). Nil means accent.
    var on = false
    var onColour: Color?
    /// The glyph's resting colour when it is the way to make something new (New email in accent). Nil is secondary.
    var glyph: Color?
    /// Something it started is on its way: a `ProgressDot` takes the glyph's place and clicks wait.
    var busy = false
    /// A task's tick (circle, dotted circle, filled check): drawn as the style's tick mark in a style with loud blocks.
    var tick = false
    var action: () -> Void
    @Environment(\.ink) private var ink
    @State private var hovering = false

    var body: some View {
        Button { if !busy { action() } } label: {
            IconFace(icon: icon, size: size, colour: on ? (onColour ?? ink.accentText) : glyph, hovering: hovering, busy: busy, tick: tick)
        }
        .buttonStyle(FaceStyle(radius: size == .compact ? ink.radius.compact : ink.radius.control))
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(label)
    }
}

/// An icon button's face: the glyph (or a `ProgressDot` while busy) in a 28 or 36 square, `buttonFill` under the pointer.
struct IconFace: View {
    var icon: String
    var size: IconButton.Size = .compact
    /// Nil is secondary (primary under Increase Contrast).
    var colour: Color?
    var hovering = false
    var busy = false
    var tick = false
    @Environment(\.ink) private var ink
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let radius = size == .compact ? ink.radius.compact : ink.radius.control
        let side = size == .compact ? Height.compact : Height.regular
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack {
            if busy {
                ProgressDot()
            } else if tick && ink.style.loud != nil {
                LoudTick(done: icon.hasPrefix("checkmark"), started: icon == "circle.dotted", size: IconSize.control + 2)
            } else {
                Image(systemName: icon)
                    .icon(IconSize.control)
                    .foregroundStyle(colour ?? (ink.increaseContrast ? ink.primary : ink.secondary))
            }
        }
        .frame(width: side, height: side)
        .background(shape.fill(hovering && enabled && !busy ? ink.buttonFill : .clear))
        .contentShape(shape)
        .animation(Moves.hover, value: hovering)
    }
}

/// An icon button that opens a menu (the reading toolbar's More). Drawn as its face in pictures.
struct IconMenu<Items: View>: View {
    @Environment(\.ink) private var ink
    var icon: String
    var label: String
    var help: String
    var size: IconButton.Size = .regular
    @ViewBuilder var items: Items
    @Environment(\.isSnapshot) private var isSnapshot
    @State private var hovering = false

    var body: some View {
        if isSnapshot {
            IconFace(icon: icon, size: size)
        } else {
            Menu { items } label: { IconFace(icon: icon, size: size, hovering: hovering) }
                .menuStyle(.button)
                .buttonStyle(FaceStyle(radius: size == .compact ? ink.radius.compact : ink.radius.control))
                .menuIndicator(.hidden)
                .fixedSize()
                .onHover { hovering = $0 }
                .help(help)
                .accessibilityLabel(label)
        }
    }
}

/// A round icon button on its own piece of glass, 36 across: the reading toolbar's close button and the narrow window's back.
struct GlassIconButton: View {
    var icon: String
    var label: String
    var help: String
    var action: () -> Void
    @Environment(\.ink) private var ink

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .icon(IconSize.control, .semibold)
                .foregroundStyle(ink.primary)
                .frame(width: Height.regular, height: Height.regular)
                .contentShape(Circle())
                // Lines only: the thin mark alone, no glass disc.
                .glass(Circle(), fallback: ink.style.controls == .lined ? .clear : ink.raised, interactive: true,
                       bare: ink.style.controls == .lined || ink.style.outline != nil || ink.style.flatTools)
                // A style of blocks: a raised disc in its outline on its hard shadow, no glass.
                .background { if ink.style.outline != nil { Circle().fill(ink.raised) } else if ink.style.flatTools { Circle().fill(ink.wash) } }
                .blockOutline(ink, shape: Circle())
                .hardShadow(ink, shape: Circle())
        }
        .buttonStyle(FaceStyle(radius: ink.style.controls == .lined ? 0 : Height.regular / 2))
        .help(help)
        .accessibilityLabel(label)
    }
}

/// A cell of the reading toolbar's glass group: an icon and its word, or the icon alone when `compact`. Quiet words, a hover
/// fill at the control radius inside the group's card radius (10 + 2 padding). Every toolbar control is 36 tall.
struct ToolButton: View {
    var title: String
    var icon: String
    /// The key, for the tooltip "Archive, E".
    var key: String?
    var compact = false
    /// True in a narrow toolbar: an icon-only button sits closer to its neighbours, so Reply can keep its word.
    var dense = false
    /// The icon's own colour, for a mark that means something (a star).
    var tint: Color?
    /// The change is on its way: a ProgressDot takes the icon's place and the button takes no clicks.
    var busy = false
    /// A tooltip of its own, when "title, key" is not all there is to say.
    var help: String?
    var action: () -> Void
    @Environment(\.ink) private var ink
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ink.radius.control, style: .continuous)
        Button(action: { if !busy { action() } }) {
            HStack(spacing: 7) {
                if busy {
                    ProgressDot().frame(width: IconSize.control, height: IconSize.control)
                } else {
                    Image(systemName: icon).icon(IconSize.control).foregroundStyle(tint.map(AnyShapeStyle.init) ?? AnyShapeStyle(.foreground))
                }
                if !compact { Text(title).type(.body, role: .label).lineLimit(1) }
            }
            .foregroundStyle(ink.increaseContrast ? ink.primary : ink.secondary)
            .padding(.horizontal, dense && compact ? 9 : 12)
            .frame(height: Height.regular - 2 * Space.hair)
            .background(shape.fill(hovering && enabled ? ink.hover : .clear))
            .contentShape(shape)
            .animation(Moves.hover, value: hovering)
        }
        .buttonStyle(FaceStyle(radius: ink.radius.control))
        .onHover { hovering = $0 }
        .fixedSize()
        .help(help ?? key.map { "\(title), \($0)" } ?? title)
        .accessibilityLabel(title)
    }
}

/// The reading toolbar's group: its cells on one piece of glass at the card radius, 2 pt in from its edge.
struct ToolGroup<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(\.ink) private var ink

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ink.radius.card, style: .continuous)
        if ink.style.controls == .lined {
            // Lines only: the group is an outline, no glass.
            HStack(spacing: 0) { content }
                .padding(Space.hair)
                .overlay(shape.strokeBorder(ink.rule, lineWidth: Stroke.outline))
        } else if ink.style.outline != nil {
            // A style of blocks: the group is a raised block in its outline on its hard shadow, no glass.
            HStack(spacing: 0) { content }
                .padding(Space.hair)
                .background(shape.fill(ink.raised))
                .blockOutline(ink, shape: shape)
                .hardShadow(ink, shape: shape)
        } else if ink.style.flatTools {
            // A print: the group is a flat screen of the ink, no glass.
            HStack(spacing: 0) { content }
                .padding(Space.hair)
                .background(shape.fill(ink.wash))
        } else {
            HStack(spacing: 0) { content }
                .padding(Space.hair)
                .glass(shape, fallback: ink.raised)
        }
    }
}

/// A whole list row or grid cell as a button: it never fades or shrinks while pressed, it darkens to the wash instead.
struct RowPressStyle: ButtonStyle {
    /// Nil: the theme's control radius.
    var radius: CGFloat?
    @Environment(\.ink) private var ink

    func makeBody(configuration: Configuration) -> some View {
        let radius = radius ?? ink.radius.control
        return configuration.label
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(configuration.isPressed ? ink.wash : .clear))
            .focusRing(radius: radius)
            .animation(Moves.press, value: configuration.isPressed)
    }
}

// MARK: - Switches and tabs

/// One choice of a few views (Mail or Calendar; Day, Week or Month): a wash capsule track with a paper thumb under the picked
/// one. 28 in the title bar, 36 in a toolbar.
struct Segmented<Value: Hashable>: View {
    struct Option {
        var value: Value
        var title: String
        /// "Day, D".
        var help: String
        /// An 8 pt accent dot after the words when something waits on that side (an event left half made); these words are
        /// what VoiceOver adds for it.
        var dot: String? = nil
        /// The dot is red: what waits there failed.
        var dotFailed = false
        /// A glyph shown in place of the words; the words are then what VoiceOver says.
        var icon: String? = nil
    }

    var selection: Value
    var options: [Option]
    var size: MailButtonStyle.Size = .compact
    /// For VoiceOver: what the switch chooses.
    var label: String
    var pick: (Value) -> Void
    @Environment(\.ink) private var ink
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var thumb

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.value) { option in
                SegmentButton(title: option.title, icon: option.icon, on: option.value == selection, dot: option.dot, dotFailed: option.dotFailed,
                              height: (size == .compact ? Height.compact : Height.regular) - 2 * Space.hair, thumb: thumb) { pick(option.value) }
                    .help(option.help)
            }
        }
        .padding(Space.hair)
        .background(ink.pill.fill(ink.style.controls == .lined ? .clear : ink.wash))
        // A style of blocks: the track is solid, the ground's colour, so nothing behind it shows through.
        .background { if ink.style.outline != nil { ink.pill.fill(ink.ground.base) } }
        .overlay { if ink.increaseContrast && ink.style.controls == .filled && ink.style.outline == nil { ink.pill.strokeBorder(ink.rule, lineWidth: Stroke.outline) } }
        .blockOutline(ink, shape: ink.pill, on: ink.style.controls == .filled)
        .hardShadow(ink, shape: ink.pill, on: ink.style.loud != nil)
        .fixedSize()
        .animation(Moves.spring(reduce: reduceMotion), value: selection)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

private struct SegmentButton: View {
    var title: String
    var icon: String?
    var on: Bool
    var dot: String?
    var dotFailed = false
    var height: CGFloat
    var thumb: Namespace.ID
    var action: () -> Void
    @Environment(\.ink) private var ink
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon {
                    Image(systemName: icon).icon(IconSize.inline, .semibold)
                        .frame(width: IconSize.control + Space.xs)
                } else {
                    ZStack {
                        Text(title).type(.note, .semibold, role: .label).hidden()
                        Text(title).type(.note, on ? .semibold : .regular, role: .label)
                    }
                }
                if dot != nil { Dot(color: dotFailed ? ink.red : ink.accent, size: 8).transition(.opacity).accessibilityHidden(true) }
            }
            .foregroundStyle(on && ink.invertsPickedSegment ? ink.paper : (on || hovering ? ink.primary : ink.secondary))
            // 10, not the rules' 12: at 12 the span switch no longer fits beside Today in a calendar sheet that shares the
            // window with an email, and it is the one control that must not drop out.
            .padding(.horizontal, icon == nil ? Space.s + Space.hair : Space.xs)
            .frame(height: height)
            .background {
                if on {
                    if ink.style.controls == .lined {
                        // Lines only: the picked word is underlined in ink, no thumb.
                        Rectangle().fill(ink.choiceMark).frame(height: 2)
                            .padding(.horizontal, Space.s + Space.hair)
                            .frame(maxHeight: .infinity, alignment: .bottom)
                            .padding(.bottom, Space.xs)
                            .matchedGeometryEffect(id: "thumb", in: thumb)
                    } else {
                        ink.pill.fill(ink.invertsPickedSegment ? ink.primary : (ink.style.outline == nil ? ink.paper : ink.raised))
                            .overlay(ink.pill.strokeBorder(ink.boxEdge(ink.increaseContrast ? ink.rule : ink.rim), lineWidth: ink.boxEdgeWidth(Stroke.edge(ink))))
                            .matchedGeometryEffect(id: "thumb", in: thumb)
                    }
                }
            }
            .contentShape(ink.pill)
            .animation(Moves.hover, value: hovering)
        }
        .buttonStyle(FaceStyle(radius: height / 2, scales: false))
        .onHover { hovering = $0 }
        .accessibilityLabel(dot.map { "\(title), \($0)" } ?? title)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
}

/// A list filter's face: the words, a 2 pt accent bar under them when picked, a hover wash behind them that hangs `Edge.word`
/// past the words. A semibold copy holds the width, so picking never shifts the row.
struct TabFace: View {
    var title: String
    var on: Bool
    var hovering = false
    var chevron = false
    /// Its list is being fetched again: a ProgressDot sits at the tab's corner, in the padding, so no tab moves.
    var busy = false
    @Environment(\.ink) private var ink

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ink.radius.compact, style: .continuous)
        HStack(spacing: Space.xs) {
            ZStack {
                Text(title).type(.note, .semibold, role: .label).hidden()
                Text(title).type(.note, on ? .semibold : .regular, role: .label)
            }
            if chevron { Image(systemName: "chevron.down").icon(IconSize.inline).accessibilityHidden(true) }
        }
        .foregroundStyle(on || hovering ? ink.primary : ink.secondary)
        .overlay(alignment: .bottom) {
            Capsule().fill(on ? ink.choiceMark : .clear).frame(height: 2).offset(y: 5)
        }
        .padding(.horizontal, Edge.word)
        .frame(height: Height.regular)
        .overlay(alignment: .topTrailing) {
            if busy { ProgressDot().padding(.top, Space.m).padding(.trailing, 0.5).transition(.opacity) }
        }
        .background(shape.fill(hovering ? ink.hover : .clear).padding(.vertical, Space.xs))
        .contentShape(shape)
        .animation(Moves.hover, value: hovering)
    }
}

/// One list filter as a button.
struct Tab: View {
    @Environment(\.ink) private var ink
    var title: String
    var on: Bool
    var help: String
    var busy = false
    var action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) { TabFace(title: title, on: on, hovering: hovering, busy: busy) }
            .buttonStyle(FaceStyle(radius: ink.radius.compact, scales: false))
            .onHover { hovering = $0 }
            .help(help)
            .accessibilityLabel(title)
            .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
}

/// A tab that opens a menu (More). Drawn as its face in pictures.
struct TabMenu<Items: View>: View {
    @Environment(\.ink) private var ink
    var title: String
    var on: Bool
    var label: String
    var busy = false
    @ViewBuilder var items: Items
    @Environment(\.isSnapshot) private var isSnapshot
    @State private var hovering = false

    var body: some View {
        if isSnapshot {
            TabFace(title: title, on: on, chevron: true, busy: busy)
        } else {
            Menu { items } label: { TabFace(title: title, on: on, hovering: hovering, chevron: true, busy: busy) }
                .menuStyle(.button)
                .buttonStyle(FaceStyle(radius: ink.radius.compact, scales: false))
                .menuIndicator(.hidden)
                .fixedSize()
                .onHover { hovering = $0 }
                .accessibilityLabel(label)
        }
    }
}

/// A row of list filters. The words of the first sit on the text edge; the hover fills hang outside it.
struct TabRow<Content: View>: View {
    var spacing: CGFloat = Space.s
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: spacing) { content }
            .fixedSize()
            .padding(.horizontal, -Edge.word)
    }
}

// MARK: - Cards, headers and states

/// What an in-flow card's dot says: nothing, a fault, a warning (offline, a clash) or something live.
enum CardTone { case plain, red, amber, green }

/// The one in-flow card: a wash fill at the card radius with 12 padding, hung `Edge.hang` outside the text edge so its words
/// stay on the column's text edge. A `tone` other than plain leads with a dot of that colour. `.object` is the raised card with
/// a rim (the task row on an email).
struct InfoCard<Content: View>: View {
    var tone: CardTone = .plain
    var elevation: Elevation = .flat
    /// In the list column: the card's fill starts at `Edge.box` like a row's, and its dot sits in the margin where a row's
    /// unread dot does, so the words stay on `Edge.text`.
    var inMargin = false
    @ViewBuilder var content: Content
    @Environment(\.ink) private var ink

    var body: some View {
        let margin = Edge.text - Edge.box
        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            if let dot {
                Dot(color: dot, size: inMargin ? 8 : 7)
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 1 }
                    .frame(width: inMargin ? margin : nil)
                    .padding(.leading, inMargin ? -margin : 0)
                    .padding(.trailing, inMargin ? -Space.s : 0)
            }
            content.frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, Space.m)
        .padding(.leading, inMargin ? margin : Space.m)
        .padding(.trailing, Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .elevation(elevation, radius: ink.radius.card, fill: elevation == .flat ? ink.card : nil)
        .padding(.leading, inMargin ? -margin : -Edge.hang)
        .padding(.trailing, inMargin ? 0 : -Edge.hang)
    }

    private var dot: Color? {
        switch tone {
        case .plain: nil
        case .red: ink.red
        case .amber: ink.amber
        case .green: ink.green
        }
    }
}

/// A fault or an offline note at the top of the column it belongs to: an `InfoCard` with a tone dot, up to two lines, and an
/// optional doing word.
struct Banner: View {
    var tone: CardTone = .red
    var text: String
    var actionTitle: String?
    var action: (() -> Void)?
    /// In the list column, with the dot in the rows' margin.
    var inMargin = false
    @Environment(\.ink) private var ink

    var body: some View {
        InfoCard(tone: tone, inMargin: inMargin) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                Text(text).type(.note).foregroundStyle(ink.primary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let actionTitle, let action {
                    TextButton(title: actionTitle, tone: .accent, action: action)
                        .padding(.vertical, -Space.s)
                }
            }
        }
        .accessibilityElement(children: .contain)
    }
}

/// A card that floats over a sheet: `raised` at the box radius with 16 padding and the floating shadow.
struct FloatingCard: ViewModifier {
    var width: CGFloat?
    @Environment(\.ink) private var ink

    func body(content: Content) -> some View {
        content
            .padding(Space.l)
            .frame(width: width, alignment: .leading)
            .elevation(.floating, radius: ink.radius.box)
    }
}

extension View {
    func floatingCard(width: CGFloat? = nil) -> some View { modifier(FloatingCard(width: width)) }
}

/// A section's heading: note semibold secondary words, the count after them, and an optional doing word at the trailing end.
/// `Space.xl` above it and `Space.s` below.
struct SectionHeader<Trailing: View>: View {
    /// A heading that folds its rows away: a chevron hangs in the margin left of the words, and the words fold or open them.
    struct Fold {
        var open: Bool
        /// Folds the rows away or opens them.
        var toggle: () -> Void
    }

    var title: String
    var count: Int?
    var fold: Fold? = nil
    @ViewBuilder var trailing: Trailing
    @Environment(\.ink) private var ink
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .center, spacing: 7) {
            if let fold {
                Button(action: fold.toggle) {
                    words(primary: hovering)
                        .overlay(alignment: .leading) {
                            Image(systemName: "chevron.right")
                                .icon(IconSize.inline, .semibold)
                                .foregroundStyle(ink.secondary)
                                .rotationEffect(.degrees(fold.open ? 90 : 0))
                                .frame(width: Edge.text - Edge.box)
                                .offset(x: -(Edge.text - Edge.box))
                                .accessibilityHidden(true)
                        }
                        .frame(minHeight: Height.compact)
                        // The chevron in the margin takes clicks too; nothing past the heading's own height does.
                        .padding(.leading, Edge.text - Edge.box)
                        .contentShape(Rectangle())
                        .padding(.leading, -(Edge.text - Edge.box))
                }
                .buttonStyle(FaceStyle(radius: ink.radius.compact, scales: false))
                .onHover { hovering = $0 }
                .accessibilityValue(fold.open ? "Shown" : "Hidden")
            } else {
                words(primary: false)
            }
            Spacer(minLength: 0)
            trailing
        }
        .overlay(alignment: .top) { HeadRule() }
        .padding(.top, Space.xl)
        .padding(.bottom, Space.s)
    }

    private func words(primary: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Text(title).type(.note, .semibold, role: .label).foregroundStyle(primary ? ink.primary : ink.secondary)
            if let count { Text("\(count)").type(.note).foregroundStyle(ink.secondary).monospacedDigit() }
        }
        .animation(Moves.hover, value: primary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(count.map { "\(title), \($0)" } ?? title)
        .accessibilityAddTraits(.isHeader)
    }
}

extension SectionHeader where Trailing == EmptyView {
    init(title: String, count: Int? = nil, fold: Fold? = nil) {
        self.init(title: title, count: count, fold: fold) { EmptyView() }
    }
}

/// What a list or pane says when it has nothing to show, or nothing yet: note words in secondary at the text edge, a
/// `ProgressDot` while something is on its way, and one doing word for the next move when there is one.
struct EmptyState: View {
    struct Action {
        var title: String
        var run: () -> Void
    }

    var title: String
    var detail: String?
    var busy = false
    var action: Action?
    @Environment(\.ink) private var ink

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(spacing: Space.s) {
                Text(title).type(.note).foregroundStyle(ink.secondary).fixedSize(horizontal: false, vertical: true)
                if busy { ProgressDot() }
            }
            if let detail {
                Text(detail).type(.note).foregroundStyle(ink.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let action {
                TextButton(title: action.title, tone: .accent, action: action.run)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }
}

/// An event an email states that is not in the calendar yet, where it would go: an accent tint with a solid accent edge, its
/// title and time, and a compact primary Add, which is the block's one click target. In a time grid the time gives way, then
/// the title's second line, before Add does; as an all-day chip, the title and Add share one line.
struct SlotButton: View {
    var title: String
    /// "10:30 – 11:30 am". Nil for the all-day chip.
    var time: String?
    /// The add is on its way: Add reads "Adding…" with a dot and takes no clicks.
    var busy = false
    /// One line, title then Add: the all-day chip.
    var inline = false
    var titleLines = 1
    var action: () -> Void
    @Environment(\.ink) private var ink

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ink.radius.compact, style: .continuous)
        Group {
            if inline || time == nil {
                HStack(spacing: Space.s) {
                    name(1)
                    Spacer(minLength: 0)
                    add
                }
            } else {
                // Wide enough for the whole title beside Add: the time under the title. Narrower, the title takes the full
                // width with the time and Add under it; too short for that, the title is cut beside Add.
                ViewThatFits(in: .horizontal) {
                    ViewThatFits(in: .vertical) {
                        row { VStack(alignment: .leading, spacing: 1) { name(1).fixedSize(); when.fixedSize() } }
                        row { name(1).fixedSize() }
                    }
                    ViewThatFits(in: .vertical) {
                        VStack(alignment: .leading, spacing: 0) {
                            name(titleLines).padding(.top, Space.hair)
                            HStack(alignment: .center, spacing: Space.xs) {
                                ViewThatFits(in: .horizontal) { when; Color.clear.frame(width: 0, height: 0) }
                                Spacer(minLength: 0)
                                add
                            }
                        }
                        row { name(1) }
                    }
                }
            }
        }
        .padding(.leading, 6)
        .padding(.trailing, Space.hair)
        .padding(.vertical, 1)
        .frame(maxWidth: .infinity, maxHeight: inline ? nil : .infinity, alignment: .topLeading)
        .background(shape.fill(ink.accent.opacity(EventLook.tint(dark: ink.isDark) * ink.eventFill)).background(shape.fill(ink.paper)))
        .overlay(shape.strokeBorder(ink.accent, lineWidth: Stroke.outline))
        .accessibilityElement(children: .contain)
    }

    private func row<Words: View>(@ViewBuilder _ words: () -> Words) -> some View {
        HStack(alignment: .top, spacing: Space.xs) {
            words().padding(.top, Space.xs)
            Spacer(minLength: 0)
            add
        }
    }

    private func name(_ lines: Int) -> some View {
        Text(title).type(.small, .medium).foregroundStyle(ink.primary).lineLimit(lines).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var when: some View {
        if let time { Text(time).type(.tiny).monospacedDigit().foregroundStyle(ink.secondary).lineLimit(1) }
    }

    private var add: some View {
        TextButton(title: busy ? Verb.adding : Verb.add, tone: .accent, busy: busy, help: "Add this to your calendar. Option-click to change it first", action: action)
            // The hover fill hangs past the words; this keeps it inside the block's edge.
            .padding(.trailing, Edge.word)
    }
}

/// One row of a sidebar list (the calendar column's people, calendars and suggestions): at least 36 tall at the control radius,
/// a hover fill, paper with the object edge when it is the open one. The title is body (semibold only when unread, as in mail),
/// an optional note line under it in secondary. `leading` sits in the margin before the text edge; `trailing` (a doing word)
/// sits at the end, outside the row's own click.
struct SidebarRow<Leading: View, Trailing: View>: View {
    var title: String
    var subtitle: String?
    var unread = false
    var selected = false
    /// Switched off (a hidden calendar): the title in secondary.
    var muted = false
    var subtitleLines = 1
    var help: String?
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing
    var action: () -> Void
    @Environment(\.ink) private var ink
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Button(action: action) {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    // Always the margin's width, even with nothing in it, so every row's words share the text edge.
                    ZStack { leading }.frame(width: Edge.text - Edge.box)
                    VStack(alignment: .leading, spacing: Space.hair) {
                        Text(title).type(.body, unread ? .semibold : .regular).foregroundStyle(muted ? ink.secondary : ink.primary).lineLimit(1)
                        if let subtitle {
                            Text(subtitle).type(.note).foregroundStyle(ink.secondary).lineLimit(subtitleLines).multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: subtitleLines > 1)
                        }
                    }
                    Spacer(minLength: Space.s)
                }
                .padding(.vertical, Space.s)
                .frame(minHeight: Height.regular)
                .contentShape(Rectangle())
            }
            .buttonStyle(RowPressStyle(radius: ink.radius.control))
            .modifier(OptionalHelp(help: help))
            trailing
        }
        .padding(.trailing, Space.m)
        .rowSurface(open: selected, marked: false, hovering: hovering, radius: ink.radius.control, openFill: ink.paper)
        .onHover { hovering = $0 }
        .animation(Moves.hover, value: hovering)
    }
}

extension SidebarRow where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil, unread: Bool = false, selected: Bool = false, muted: Bool = false, subtitleLines: Int = 1,
         help: String? = nil, @ViewBuilder leading: () -> Leading, action: @escaping () -> Void) {
        self.init(title: title, subtitle: subtitle, unread: unread, selected: selected, muted: muted, subtitleLines: subtitleLines, help: help,
                  leading: leading, trailing: { EmptyView() }, action: action)
    }
}

/// A key hint as plain note words in secondary ink, keys written together: "⌘K", "Esc", "Return". No fill, no edge.
struct KeyCap: View {
    var text: String
    @Environment(\.ink) private var ink

    var body: some View {
        Text(text)
            .type(.note)
            .foregroundStyle(ink.secondary)
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize()
    }
}

/// Woozy Todo's circle tick: an outline while open, filled green when done.
struct Tick: View {
    var done: Bool
    var size: CGFloat = 18
    @Environment(\.ink) private var ink

    var body: some View {
        if ink.style.loud != nil {
            LoudTick(done: done, size: size)
        } else {
            classic
        }
    }

    private var classic: some View {
        ZStack {
            if done {
                ink.mark.fill(ink.tickDone)
                Image(systemName: "checkmark")
                    .font(.system(size: size * 0.5, weight: .bold))
                    .foregroundStyle(ink.onAccent)
            } else {
                ink.mark.strokeBorder(ink.secondary, lineWidth: ink.increaseContrast ? Stroke.ring : Stroke.focus)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// A label column and its value, as the brief and the task strip lay them out. When the value would get narrower than 220 pt
/// the label stacks above it instead, so no word is broken.
struct FactRow<Value: View>: View {
    var label: String
    var alignment: VerticalAlignment = .firstTextBaseline
    @ViewBuilder var value: Value
    @Environment(\.ink) private var ink

    var body: some View {
        let name = Text(label).type(.note).foregroundStyle(ink.secondary)
        ViewThatFits(in: .horizontal) {
            HStack(alignment: alignment, spacing: 14) {
                name.frame(width: 72, alignment: .leading)
                value.frame(minWidth: 220, idealWidth: 220, maxWidth: .infinity, alignment: .leading)
            }
            VStack(alignment: .leading, spacing: 2) {
                name
                value.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// Lays its children left to right and wraps to a new line when the width runs out.
struct Flow: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, lineHeight: CGFloat = 0, widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                y += lineHeight + lineSpacing
                x = 0
                lineHeight = 0
            }
            x += size.width + spacing
            widest = max(widest, x - spacing)
            lineHeight = max(lineHeight, size.height)
        }
        return CGSize(width: min(widest, width), height: y + lineHeight)
    }

    /// Each line's items are centred on the line, so a dot sits level with the words beside it.
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var lines: [[(LayoutSubview, CGSize)]] = [[]]
        var x: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, bounds.minX + x + size.width > bounds.maxX {
                lines.append([])
                x = 0
            }
            lines[lines.count - 1].append((subview, size))
            x += size.width + spacing
        }
        var y = bounds.minY
        for line in lines where !line.isEmpty {
            let height = line.map(\.1.height).max() ?? 0
            var x = bounds.minX
            for (subview, size) in line {
                subview.place(at: CGPoint(x: x, y: y + (height - size.height) / 2), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += height + lineSpacing
        }
    }
}

/// Small, motion-aware transitions: critically damped springs, directional popovers, and clean Reduce Motion fallbacks.
enum Moves {
    static func view(reduce: Bool) -> AnyTransition {
        reduce ? .opacity : .opacity.combined(with: .offset(y: 4))
    }

    /// Directional floating menu/card entrance originating from the anchor edge it sits beside.
    static func popover(reduce: Bool, from edge: PopoverPlacement.Edge) -> AnyTransition {
        guard !reduce else { return .opacity }
        let dx: CGFloat
        let dy: CGFloat
        let anchor: UnitPoint
        switch edge {
        case .below: dx = 0; dy = -5; anchor = .top
        case .above: dx = 0; dy = 5; anchor = .bottom
        case .trailing: dx = -5; dy = 0; anchor = .leading
        case .leading: dx = 5; dy = 0; anchor = .trailing
        }
        return .asymmetric(
            insertion: .opacity.combined(with: .scale(scale: 0.96, anchor: anchor)).combined(with: .offset(x: dx, y: dy)),
            removal: .opacity.combined(with: .scale(scale: 0.98, anchor: anchor))
        )
    }

    /// Modal card entrance (Command bar, Settings, Key sheet).
    static func modal(reduce: Bool, anchor: UnitPoint = .center) -> AnyTransition {
        guard !reduce else { return .opacity }
        return .asymmetric(
            insertion: .opacity.combined(with: .scale(scale: 0.97, anchor: anchor)).combined(with: .offset(y: 6)),
            removal: .opacity.combined(with: .scale(scale: 0.985, anchor: anchor))
        )
    }

    /// Woozy Todo's Classic spring: critically damped, no bounce.
    static func spring(reduce: Bool, _ response: Double = 0.26) -> Animation {
        reduce ? .easeOut(duration: 0.12) : .spring(response: response, dampingFraction: 1)
    }

    /// Snappy micro-interaction spring for form row reveals, menu expansions, and popover repositions.
    static func snappy(reduce: Bool) -> Animation {
        reduce ? .easeOut(duration: 0.10) : .spring(response: 0.21, dampingFraction: 0.94)
    }

    static let press: Animation = .spring(response: 0.14, dampingFraction: 0.86)

    /// Hover fills, focus rings and colour.
    static let hover: Animation = .easeOut(duration: 0.12)

    static func animation(reduce: Bool) -> Animation {
        reduce ? .easeOut(duration: 0.12) : .easeOut(duration: 0.16)
    }
}

extension MailAccount {
    /// "Freelance account".
    var accountWords: String { "\(label) account" }
}

extension InboxRow {
    var senderName: String { thread.lastIncoming?.from.displayName ?? thread.messages.first?.from.displayName ?? account.label }
}

// MARK: - Snooze menu

/// Where the snooze menu hangs: the bounds of what opened it, by thread key ("toolbar" for the open email's button).
struct SnoozeAnchorKey: PreferenceKey {
    static let defaultValue: [String: Anchor<CGRect>] = [:]
    static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) {
        value.merge(nextValue()) { _, new in new }
    }
}

/// The snooze menu, a card under what opened it: four times, a date and time of your own, and a line saying it stays on this
/// Mac. Up and Down move, Return picks, Esc closes.
struct SnoozeMenu: View {
    @Bindable var model: AppModel
    var key: String
    static let width: CGFloat = 290
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var picked: Date?
    @State private var hoveredIndex: Int?
    @State private var hoveringPick = false

    var body: some View {
        let options = model.snoozeOptions
        VStack(alignment: .leading, spacing: Space.hair) {
            // A menu has no footer, so it keeps a 28 close at the end of its title line; Esc closes it too.
            SectionHeader(title: "Snooze until") {
                IconButton(icon: "xmark", label: "Close", help: "Close, Esc") { model.snoozeMenuKey = nil }
                    .padding(.trailing, -Space.xs)
            }
            .padding(.top, -Space.xl)
            .padding(.leading, 10)
            ForEach(Array(options.enumerated()), id: \.offset) { index, option in
                let highlighted = (index == model.snoozeSelection && !model.snoozePicking) || hoveredIndex == index
                Button { Task { await model.snooze(until: option.date, key) } } label: {
                    HStack(alignment: .firstTextBaseline) {
                        Text(option.label).type(.body).foregroundStyle(ink.primary)
                        Spacer(minLength: Space.m)
                        Text(Self.short(option.date, now: model.now)).type(.note).foregroundStyle(ink.secondary).monospacedDigit()
                    }
                    .padding(.horizontal, 10)
                    .frame(minHeight: Height.regular)
                    .background(RoundedRectangle(cornerRadius: ink.radius.control - 2, style: .continuous)
                        .fill(highlighted ? ink.wash : .clear))
                    .animation(Moves.hover, value: highlighted)
                    .contentShape(Rectangle())
                }
                .buttonStyle(RowPressStyle(radius: ink.radius.control - 2))
                .onHover { inside in
                    if inside {
                        hoveredIndex = index
                        model.snoozeSelection = index
                    } else if hoveredIndex == index {
                        hoveredIndex = nil
                    }
                }
                .accessibilityLabel("\(option.label), \(SnoozeTimes.words(option.date, now: model.now))")
            }
            Rectangle().fill(ink.rule).frame(height: ink.hairline).padding(.vertical, 6).padding(.horizontal, 10)
            if model.snoozePicking {
                picker
                    .transition(Moves.view(reduce: reduceMotion))
            } else {
                Button { model.snoozePicking = true } label: {
                    Text("Pick a time…").type(.body).foregroundStyle(ink.primary)
                        .padding(.horizontal, 10).frame(minHeight: Height.regular)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: ink.radius.control - 2, style: .continuous)
                            .fill(hoveringPick ? ink.wash : .clear))
                        .animation(Moves.hover, value: hoveringPick)
                        .contentShape(Rectangle())
                }
                .buttonStyle(RowPressStyle(radius: ink.radius.control - 2))
                .onHover { hoveringPick = $0 }
                .transition(.opacity)
            }
            Text("Hidden here until then. Gmail still shows it.")
                .type(.note).foregroundStyle(ink.secondary).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 10).padding(.top, 6)
        }
        // A menu's rows run nearly to its edge: the card's padding is the rows' 10 plus these 6.
        .padding(.vertical, 10)
        .padding(.horizontal, 6)
        .frame(width: Self.width, alignment: .leading)
        .elevation(.floating, radius: ink.radius.box)
        .animation(Moves.snappy(reduce: reduceMotion), value: model.snoozePicking)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Snooze until")
    }

    /// A date and time of your own, starting tomorrow morning.
    @ViewBuilder private var picker: some View {
        let start = model.snoozePickerStart
        let value = Binding(get: { picked ?? start }, set: { picked = $0 })
        VStack(alignment: .leading, spacing: Space.s) {
            if isSnapshot {
                Text("\(Words.weekday(value.wrappedValue)) \(Words.dayMonth(value.wrappedValue, now: model.now)), \(Words.clock(value.wrappedValue))")
                    .type(.body).foregroundStyle(ink.primary).boxField()
            } else {
                DatePicker("When", selection: value, in: model.now.addingTimeInterval(60)..., displayedComponents: [.date, .hourAndMinute])
                    .labelsHidden()
                    .datePickerStyle(.field)
                    .environment(\.timeZone, LocalTime.timeZone)
            }
            HStack(spacing: Space.s) {
                MailButton(title: "Snooze", role: .primary, size: .compact) { Task { await model.snooze(until: value.wrappedValue, key) } }
                TextButton(title: "Back", tone: .quiet) { model.snoozePicking = false }
            }
        }
        .padding(.horizontal, 10)
    }

    /// "5 pm", "Fri 8 am".
    static func short(_ date: Date, now: Date) -> String {
        Words.dayOffset(date, from: now) == 0 ? Words.clock(date) : "\(Words.weekday(date)) \(Words.clock(date))"
    }
}

// MARK: - Files

enum FileKinds {
    /// An SF Symbol for the kind of file.
    static func symbol(mimeType: String, name: String) -> String {
        let type = mimeType.lowercased()
        let ext = (name as NSString).pathExtension.lowercased()
        if type == "application/pdf" || ext == "pdf" { return "doc.richtext" }
        if type.hasPrefix("image/") { return "photo" }
        if type.hasPrefix("video/") { return "film" }
        if type.hasPrefix("audio/") { return "waveform" }
        if type.contains("zip") || ["zip", "rar", "7z", "gz"].contains(ext) { return "doc.zipper" }
        if type.contains("sheet") || type.contains("excel") || ["xlsx", "xls", "csv", "numbers"].contains(ext) { return "tablecells" }
        if type.contains("presentation") || ["pptx", "key"].contains(ext) { return "rectangle.on.rectangle" }
        if type.hasPrefix("text/") || type.contains("word") || ["doc", "docx", "txt", "pages", "rtf"].contains(ext) { return "doc.text" }
        return "doc"
    }

    static func mimeType(for url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "pdf": "application/pdf"
        case "png", "jpg", "jpeg", "gif", "heic", "webp": "image/\(url.pathExtension.lowercased())"
        case "mov", "mp4": "video/mp4"
        default: "application/octet-stream"
        }
    }
}

/// A file sent with an email, as a quiet chip: its kind, name and size. A click fetches it (a small spinner while it comes) and
/// opens it in Quick Look; right click opens it with its app or saves it; once fetched it can be dragged out to Finder.
struct AttachmentChip: View {
    @Bindable var model: AppModel
    var attachment: MailAttachment
    var threadKey: String
    @Environment(\.ink) private var ink
    @State private var hovering = false

    var body: some View {
        let fetching = model.fetchingFiles.contains(AppModel.fileKey(attachment))
        let chip = Button { Task { await model.openAttachment(attachment, in: threadKey) } } label: {
            ChipFace(kind: .file, title: attachment.name, hovering: hovering, busy: fetching,
                     icon: FileKinds.symbol(mimeType: attachment.mimeType, name: attachment.name), detail: AttachmentNames.size(attachment.size))
                .frame(maxWidth: 300, alignment: .leading)
        }
        .buttonStyle(FaceStyle(radius: ink.radius.compact))
        .disabled(fetching)
        .onHover { hovering = $0 }
        .help("Preview \(attachment.name)")
        .accessibilityLabel("\(attachment.name), \(AttachmentNames.size(attachment.size))")
        .accessibilityHint("Opens a preview")
        .contextMenu {
            Button("Preview") { Task { await model.openAttachment(attachment, in: threadKey) } }
            Button("Open with default app") { Task { await model.openAttachment(attachment, in: threadKey) { NSWorkspace.shared.open($0) } } }
            Divider()
            Button("Save to Downloads") { Task { await model.openAttachment(attachment, in: threadKey) { model.saveToDownloads($0) } } }
            Button("Save as…") { Task { await model.openAttachment(attachment, in: threadKey) { FilePanels.saveCopy(of: $0, model: model) } } }
        }
        if let url = model.fileURL(attachment) {
            chip.onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
        } else {
            chip
        }
    }
}

/// A file going out with an email or reply: kind, name, size and a way to take it off.
struct FileChip: View {
    var file: ComposeFile
    var remove: () -> Void
    @Environment(\.ink) private var ink

    var body: some View {
        let type: String = {
            switch file.source {
            case .local(let url): FileKinds.mimeType(for: url)
            case .forwarded(_, let attachment): attachment.mimeType
            }
        }()
        ChipFace(kind: .file, title: file.name, icon: FileKinds.symbol(mimeType: type, name: file.name), detail: AttachmentNames.size(file.size)) {
            Button(action: remove) {
                Image(systemName: "xmark").icon(IconSize.inline, .semibold).foregroundStyle(ink.secondary)
                    .frame(width: 20, height: 20).contentShape(Rectangle())
            }
            .buttonStyle(FaceStyle(radius: ink.radius.compact))
            .padding(.trailing, -Space.xs)
            .help("Take this file off")
            .accessibilityLabel("Remove \(file.name)")
        }
        .frame(maxWidth: 300, alignment: .leading)
        .accessibilityElement(children: .contain)
    }
}

/// The files row under an email being written: a chip per file and the total, amber over 20 MB with what Gmail allows.
struct FileList: View {
    var files: [ComposeFile]
    var remove: (String) -> Void
    @Environment(\.ink) private var ink

    var body: some View {
        if !files.isEmpty {
            let total = ComposeFile.total(files)
            VStack(alignment: .leading, spacing: Space.s) {
                Flow(spacing: Space.s, lineSpacing: Space.s) {
                    ForEach(files) { file in FileChip(file: file) { remove(file.id) } }
                }
                let words = files.count == 1 ? "1 file, \(AttachmentNames.size(total))" : "\(files.count) files, \(AttachmentNames.size(total))"
                if total > ComposeFile.warnBytes {
                    // Over what Gmail takes: an amber card, so it is read before Send, not a coloured line under the chips.
                    InfoCard(tone: .amber) {
                        Text("\(words). \(ComposeFile.limitWords).").type(.note).foregroundStyle(ink.primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    Text(words).type(.note).foregroundStyle(ink.secondary)
                }
            }
        }
    }
}

/// The one line Send shows instead of sending when the words mention a file and none is attached.
struct MissingAttachmentLine: View {
    var attach: () -> Void
    var sendAnyway: () -> Void
    @Environment(\.ink) private var ink

    var body: some View {
        InfoCard {
            Flow(spacing: Space.s, lineSpacing: Space.s) {
                Text("You mention an attachment but none is attached.").type(.body).foregroundStyle(ink.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.trailing, Space.xs)
                TextButton(title: "Attach", tone: .accent, action: attach)
                TextButton(title: "Send anyway", tone: .quiet, action: sendAnyway)
                    .padding(.leading, Space.l - Space.s)
            }
        }
    }
}

/// Shown in the reply pane after a send that ended with no clear answer. Send is off while it shows; Send anyway is the quiet
/// choice, because the safe one is to look in Sent first.
struct MaySentLine: View {
    var sendAnyway: () -> Void
    @Environment(\.ink) private var ink

    var body: some View {
        InfoCard {
            Flow(spacing: Space.s, lineSpacing: Space.s) {
                Text(AppModel.maySentWords).type(.body).foregroundStyle(ink.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.trailing, Space.xs)
                TextButton(title: "Send anyway", tone: .quiet, action: sendAnyway)
            }
        }
    }
}

/// Open and save panels, each as a sheet on the window rather than a window of its own.
@MainActor
enum FilePanels {
    /// Lets the user pick files to attach. Several at once; no folders.
    static func pickFiles(_ done: @escaping ([URL]) -> Void) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.prompt = "Attach"
        if let window = NSApp.keyWindow ?? NSApp.mainWindow {
            panel.beginSheetModal(for: window) { answer in if answer == .OK { done(panel.urls) } }
        } else if panel.runModal() == .OK {
            done(panel.urls)
        }
    }

    /// Saves a copy of a fetched file where the user says, copying off the main actor.
    static func saveCopy(of url: URL, model: AppModel) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = url.lastPathComponent
        func save(_ target: URL) {
            Task { [weak model] in
                let outcome: Result<String, Error> = await Task.detached {
                    do {
                        if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
                        try FileManager.default.copyItem(at: url, to: target)
                        return .success(target.lastPathComponent)
                    } catch {
                        return .failure(error)
                    }
                }.value
                guard let model else { return }
                switch outcome {
                case .success(let name): model.showToast("Saved \(name)")
                case .failure(let error): model.showToast("Couldn't save it: \(error.localizedDescription)", duration: .seconds(4))
                }
            }
        }
        if let window = NSApp.keyWindow ?? NSApp.mainWindow {
            panel.beginSheetModal(for: window) { answer in if answer == .OK, let target = panel.url { save(target) } }
        } else if panel.runModal() == .OK, let target = panel.url {
            save(target)
        }
    }
}

/// A small ring that empties over `duration`: how long until a held send goes. Still in pictures, which can't wait for it.
struct CountdownRing: View {
    var duration: Duration
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot
    @State private var left: CGFloat = 1

    var body: some View {
        ZStack {
            Circle().stroke(ink.rule, lineWidth: Stroke.ring)
            Circle().trim(from: 0, to: left)
                .stroke(ink.accent, style: StrokeStyle(lineWidth: Stroke.ring, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 14, height: 14)
        .accessibilityHidden(true)
        .onAppear {
            guard !isSnapshot else { left = 0.7; return }
            let seconds = Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
            // A slow, even run: calm enough under Reduce Motion too, and it is the only way to read how long is left.
            withAnimation(.linear(duration: seconds)) { left = 0 }
        }
    }
}

/// A small accent dot that slowly brightens and dims while something is on its way. Still under Reduce Motion and in pictures.
struct ProgressDot: View {
    /// Nil is accent; on an accent fill it is the words' colour.
    var color: Color?
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dim = false

    var body: some View {
        Circle().fill(color ?? ink.accent).frame(width: 7, height: 7)
            .opacity(dim ? 0.3 : 0.9)
            .onAppear {
                guard !isSnapshot, !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { dim = true }
            }
            .accessibilityLabel("Fetching")
    }
}
