// The one-line task row every list uses: a tick, the title on one line, a project dot and a date at the right edge, and quiet buttons that come in over the date on hover or the keyboard's row. Also the working card, group headers and the small buttons.
import AppKit
import SwiftUI
import WoozyTodoCore

// MARK: - Quiet buttons

/// One of a row's actions: a short word or a glyph, with the full phrase kept for the tooltip and VoiceOver.
struct RowButton: Identifiable {
    let title: String
    /// The full phrase: "Start in Claude", "Move to Later".
    var label: String
    /// The tooltip. The label when there's nothing more to say.
    var help: String?
    var isGlyph = false
    var disabled = false
    /// A step smaller and quieter, for answers that sit on a row's second line.
    var compact = false
    let action: () -> Void

    var id: String { label }

    static let height: CGFloat = 26
    static let gap: CGFloat = 6
    static let glyphWidth: CGFloat = 32

    /// What it takes on screen, known before layout so a title can be cut to leave it room.
    var width: CGFloat { isGlyph ? Self.glyphWidth : TextMeasure.note(shownTitle, weight: .medium) + (compact ? 14 : 18) }

    /// The words on the button: in the theme's label case when the theme cases buttons, otherwise as written.
    var shownTitle: String { Theme.active.type.buttonTitle(title) }
    var height: CGFloat { compact ? 22 : Self.height }

    static func width(of buttons: [RowButton]) -> CGFloat {
        buttons.isEmpty ? 0 : buttons.reduce(0) { $0 + $1.width } + gap * CGFloat(buttons.count - 1)
    }
}

/// A small button in primary ink on a soft fill. 26 pt to look at, and a target the full height of its row.
struct QuietButton: View {
    let button: RowButton
    @Environment(\.ink) private var ink
    @Environment(\.theme) private var theme

    init(_ button: RowButton) { self.button = button }

    init(_ title: String, label: String? = nil, help: String? = nil, action: @escaping () -> Void) {
        button = RowButton(title: title, label: label ?? title, help: help, action: action)
    }

    var body: some View {
        Button(action: button.action) {
            Text(verbatim: theme.type.buttonTitle(button.title))
                .type(.note, .medium)
                .foregroundStyle(ink.primary)
                .lineLimit(1)
                .fixedSize()
                .frame(width: button.width, height: button.height)
                .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(button.compact ? ink.wash : ink.buttonFill))
                .overlay {
                    if ink.increaseContrast { RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(ink.primary.opacity(0.5), lineWidth: ink.hairlineWidth) }
                }
                .opacity(button.disabled && button.compact ? 0.45 : 1)
                // The target reaches into the gaps beside it and the full height of the row.
                .padding(.horizontal, RowButton.gap / 2)
                .frame(height: button.compact ? 30 : StageGeometry.rowHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .allowsWindowActivationEvents()
        .disabled(button.disabled)
        .help(button.help ?? button.label)
        .accessibilityLabel(button.label)
    }

    private var radius: CGFloat { button.compact ? theme.shape.compactButtonRadius : theme.shape.buttonRadius }
}

/// A row's buttons, side by side, taking exactly `RowButton.width(of:)`.
struct RowButtons: View {
    let buttons: [RowButton]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(buttons) { QuietButton($0) }
        }
        .padding(.horizontal, -RowButton.gap / 2)
        .fixedSize()
    }
}

// MARK: - Pieces of a row

/// The tick in a 44 pt column: the theme's mark, filled green with a check (or `[x]`) once done. ICON SWAP between the two.
/// At rest the mark is thin and quiet, so a long column of them never outweighs the titles. It comes to full strength on the row the pointer or keyboard is on.
struct RingButton: View {
    /// Read so this lays out again when a theme changes the rhythm (`StageGeometry.rhythm`).
    @Environment(\.theme) private var rhythmTheme
    let checked: Bool
    var strong = false
    let label: String
    /// Steadies a hand-drawn tick's wobble: the same row draws the same ring every time.
    var seed: UInt64 = 0
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            TickMark(checked: checked, strong: strong, seed: seed)
                .themeTickDone(checked)
                .frame(width: 44, height: StageGeometry.rowHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(ThemeTickPressStyle())
        .allowsWindowActivationEvents()
        .help(checked ? "Done" : "Mark done")
        .accessibilityLabel(label)
    }
}

/// The mark alone, in the theme's tick style. The row carried while dragging draws it too.
struct TickMark: View {
    let checked: Bool
    var strong = false
    var seed: UInt64 = 0
    @Environment(\.ink) private var ink
    @Environment(\.theme) private var theme

    /// The corner of a rounded-square tick: a third of its side, so it reads as chunky and not as a circle.
    static func corner(_ style: TickStyle, size: CGFloat) -> CGFloat {
        switch style {
        case .roundedSquare: size * 0.3
        case .square: 1.5
        default: size / 2
        }
    }

    var body: some View {
        let size = StageGeometry.tickSize
        let edge = ink.secondary.opacity(ink.increaseContrast ? 1 : (strong ? 0.9 : 0.5))
        let line = ink.increaseContrast || strong ? theme.shape.tickStrokeStrong : theme.shape.tickStroke
        ZStack {
            switch theme.shape.tick {
            case .circle:
                Circle().strokeBorder(edge, lineWidth: line)
                    .frame(width: size, height: size)
                    .animation(Motion.swap, value: strong)
                    .modifier(IconSwap(active: !checked))
                ZStack {
                    Circle().fill(ink.green).frame(width: size, height: size)
                    check
                }
                .modifier(IconSwap(active: checked))
            case .roundedSquare, .square:
                let corner = Self.corner(theme.shape.tick, size: size)
                RoundedRectangle(cornerRadius: corner, style: .continuous).strokeBorder(edge, lineWidth: line)
                    .frame(width: size, height: size)
                    .animation(Motion.swap, value: strong)
                    .modifier(IconSwap(active: !checked))
                ZStack {
                    RoundedRectangle(cornerRadius: corner, style: .continuous).fill(ink.green).frame(width: size, height: size)
                    check
                }
                .modifier(IconSwap(active: checked))
            case .brackets:
                // Text in the chrome font. Open in quiet ink, strong on the row he's on; done in green.
                Text(verbatim: "[ ]")
                    .type(.body, strong ? .semibold : .regular, role: .chrome)
                    .foregroundStyle(ink.increaseContrast || strong ? ink.primary : ink.secondary)
                    .fixedSize()
                    .modifier(IconSwap(active: !checked))
                Text(verbatim: theme.shape.doneGlyph.bracketText)
                    .type(.body, .semibold, role: .chrome)
                    .foregroundStyle(ink.green)
                    .fixedSize()
                    .modifier(IconSwap(active: checked))
            case .diamond, .hexagon, .pixelSquare, .handDrawnCircle:
                let shape = TickShape(style: theme.shape.tick, seed: seed)
                shape.inset(by: line / 2).stroke(edge, style: StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round))
                    .frame(width: size, height: size)
                    .animation(Motion.swap, value: strong)
                    .modifier(IconSwap(active: !checked))
                ZStack {
                    shape.fill(ink.green).frame(width: size, height: size)
                    check
                }
                .modifier(IconSwap(active: checked))
            }
        }
        .themeGlow(checked ? ink.green : ink.accent)
    }

    /// The done glyph on the filled mark: a check unless the theme picks another (or none).
    @ViewBuilder private var check: some View {
        if let symbol = theme.shape.doneGlyph.symbol {
            Image(systemName: symbol)
                .symbol(9.5 * StageGeometry.tickSize / 18 * (theme.shape.tick == .diamond ? 0.85 : 1), .bold)
                .foregroundStyle(ink.onAccent)
        }
    }
}

/// The outlines of the drawn tick styles, in a square.
struct TickShape: InsettableShape {
    let style: TickStyle
    var seed: UInt64 = 0
    var insetAmount: CGFloat = 0

    func inset(by amount: CGFloat) -> TickShape {
        var copy = self
        copy.insetAmount += amount
        return copy
    }

    func path(in full: CGRect) -> Path {
        let rect = full.insetBy(dx: insetAmount, dy: insetAmount)
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let r = rect.width / 2
        switch style {
        case .diamond:
            // A touch fuller than a turned square, so it holds its weight beside round ticks.
            let reach = r * 1.08
            return Path { p in
                p.move(to: CGPoint(x: c.x, y: c.y - reach))
                p.addLine(to: CGPoint(x: c.x + reach, y: c.y))
                p.addLine(to: CGPoint(x: c.x, y: c.y + reach))
                p.addLine(to: CGPoint(x: c.x - reach, y: c.y))
                p.closeSubpath()
            }
        case .hexagon:
            return Path { p in
                for index in 0..<6 {
                    let angle = Double(index) * .pi / 3
                    let point = CGPoint(x: c.x + CGFloat(cos(angle)) * r, y: c.y + CGFloat(sin(angle)) * r)
                    if index == 0 { p.move(to: point) } else { p.addLine(to: point) }
                }
                p.closeSubpath()
            }
        case .pixelSquare:
            // A square with each corner stepped in by one "pixel", like an 8-bit button.
            let step = max(1.5, rect.width / 6)
            return Path { p in
                p.move(to: CGPoint(x: rect.minX + step, y: rect.minY))
                p.addLine(to: CGPoint(x: rect.maxX - step, y: rect.minY))
                p.addLine(to: CGPoint(x: rect.maxX - step, y: rect.minY + step))
                p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + step))
                p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - step))
                p.addLine(to: CGPoint(x: rect.maxX - step, y: rect.maxY - step))
                p.addLine(to: CGPoint(x: rect.maxX - step, y: rect.maxY))
                p.addLine(to: CGPoint(x: rect.minX + step, y: rect.maxY))
                p.addLine(to: CGPoint(x: rect.minX + step, y: rect.maxY - step))
                p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - step))
                p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + step))
                p.addLine(to: CGPoint(x: rect.minX + step, y: rect.minY + step))
                p.closeSubpath()
            }
        case .handDrawnCircle:
            // A ring drawn in one pen stroke: the radius wanders a little and the end overshoots the start. Seeded per row.
            var random = SeededRandom(seed)
            let wobble = (0..<5).map { _ in CGFloat(random.unit() - 0.5) * 0.12 }
            let start = random.unit() * 2 * .pi
            return Path { p in
                let steps = 40
                for step in 0...steps + 4 {
                    let u = Double(step) / Double(steps)
                    let angle = start + u * 2 * .pi
                    var radius = r
                    for (k, w) in wobble.enumerated() { radius += r * w * CGFloat(sin(angle * Double(k + 2) + Double(k))) }
                    if step > steps { radius *= 1 - 0.04 * CGFloat(step - steps) }
                    let point = CGPoint(x: c.x + CGFloat(cos(angle)) * radius, y: c.y + CGFloat(sin(angle)) * radius)
                    if step == 0 { p.move(to: point) } else { p.addLine(to: point) }
                }
            }
        default:
            return Path(ellipseIn: rect)
        }
    }
}

/// A project's mark in its own slot at the row's end: a 6 pt dot in its colour, or a short tag of its name. Smaller than any date, so the
/// date is always the louder mark. With Increase Contrast the dot gets a ring, so it never rests on colour alone against the surface.
struct ProjectDot: View {
    let project: String
    @Environment(\.ink) private var ink
    @Environment(\.theme) private var theme

    static let size: CGFloat = 6

    /// The slot's width for a marker style, the 6 pt gap before it included. A tag's slot fits three letters at note size.
    static func slot(_ style: ProjectMarkerStyle) -> CGFloat {
        switch style {
        case .dot, .none: size + 6
        case .tag: tagWidth + 6
        case .shortTag: shortTagWidth + 6
        case .leadingBar: 0
        }
    }

    /// Every short tag's width: room for a short name such as "Tidepool" or "Uni" at note size, and its padding.
    static let shortTagWidth: CGFloat = 66
    static let shortTagPadding: CGFloat = 6

    /// The name as a short tag shows it: whole when it fits, else its first word, else cut with the theme's ellipsis.
    static func shortTagText(_ project: String) -> String {
        let room = shortTagWidth - 2 * shortTagPadding
        let fits = { (text: String) in TextMeasure.note(text, weight: .medium) <= room }
        let name = project.trimmingCharacters(in: .whitespaces)
        if fits(name) { return name }
        if let first = name.split(separator: " ").first.map(String.init), fits(first) { return first }
        let ellipsis = Theme.active.type.ellipsis
        var kept = ""
        for character in name {
            if !fits(kept + String(character) + ellipsis) { break }
            kept.append(character)
        }
        return kept.trimmingCharacters(in: .whitespaces) + ellipsis
    }

    /// The leading bar's width and its gap from the row's edge.
    static let barWidth: CGFloat = 3

    static var tagWidth: CGFloat { ceil(TextMeasure.note("WWW", weight: .semibold)) + 8 }

    /// Up to three letters of the name, so every tag is the same short width: "TID", "KEL", "FER".
    static func tagText(_ project: String) -> String {
        String(project.filter { !$0.isWhitespace }.prefix(3)).uppercased()
    }

    var body: some View {
        switch theme.dress.projectMarker {
        case .none:
            EmptyView()
        case .dot:
            Circle()
                .fill(ink.projectDot(project) ?? ink.secondary)
                .frame(width: Self.size, height: Self.size)
                .overlay { if ink.increaseContrast { Circle().strokeBorder(ink.primary, lineWidth: ink.hairlineWidth) } }
                .help(project)
                .accessibilityHidden(true)
        case .tag:
            let colour = ink.projectDot(project) ?? ink.secondary
            Text(verbatim: Self.tagText(project))
                .type(.note, .semibold)
                // The words in primary ink, so they read at any project colour; the colour is the tag's fill and edge.
                .foregroundStyle(ink.primary)
                .lineLimit(1)
                .fixedSize()
                .frame(width: Self.tagWidth, height: 20)
                .background(RoundedRectangle(cornerRadius: theme.shape.compactButtonRadius, style: .continuous).fill(colour.opacity(0.2)))
                .overlay {
                    RoundedRectangle(cornerRadius: theme.shape.compactButtonRadius, style: .continuous)
                        .strokeBorder(ink.increaseContrast ? ink.primary : colour.opacity(0.5), lineWidth: ink.hairlineWidth)
                }
                .help(project)
                .accessibilityHidden(true)
        case .shortTag:
            let colour = ink.projectDot(project) ?? ink.secondary
            Text(verbatim: Self.shortTagText(project))
                .type(.note, .medium)
                .foregroundStyle(ink.secondary)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, Self.shortTagPadding)
                .frame(height: 20)
                .background(RoundedRectangle(cornerRadius: theme.shape.compactButtonRadius, style: .continuous).fill(colour.opacity(ink.isDark ? 0.16 : 0.1)))
                .overlay {
                    if ink.increaseContrast {
                        RoundedRectangle(cornerRadius: theme.shape.compactButtonRadius, style: .continuous).strokeBorder(ink.primary, lineWidth: ink.hairlineWidth)
                    }
                }
                .frame(width: Self.shortTagWidth, alignment: .trailing)
                .help(project)
                .accessibilityHidden(true)
        case .leadingBar:
            // Drawn at the row's leading edge by the row itself; nothing at the end.
            EmptyView()
        }
    }
}

/// The project's colour as a slim bar at a row's leading edge (`ProjectMarkerStyle.leadingBar`).
struct ProjectBar: View {
    let project: String
    let height: CGFloat
    @Environment(\.ink) private var ink

    var body: some View {
        Capsule()
            .fill(ink.projectDot(project) ?? ink.secondary)
            .overlay { if ink.increaseContrast { Capsule().strokeBorder(ink.primary, lineWidth: ink.hairlineWidth) } }
            .frame(width: ProjectDot.barWidth, height: max(10, height - 14))
            .frame(height: height)
            .help(project)
            .accessibilityHidden(true)
    }
}

/// The date at a row's end: red when late, amber for today, grey otherwise, with a small glyph when it repeats. A theme sets it as plain
/// coloured words, italic words, words on a filled chip in the tone's colour, or an outlined sticker.
struct DateChipView: View {
    let chip: DateChip
    @Environment(\.ink) private var ink
    @Environment(\.theme) private var theme

    static let glyphWidth: CGFloat = 13
    static let glyphGap: CGFloat = 3
    /// The room either side of the words on a chip or sticker.
    static let boxPadding: CGFloat = 6
    static let boxHeight: CGFloat = 22

    /// Its width before layout, in the current theme. Plain words measure at regular, as they always have.
    static func width(_ chip: DateChip) -> CGFloat {
        let style = Theme.active.dress.dateLabel
        let glyph = chip.repeats ? glyphWidth + glyphGap : 0
        switch style {
        case .plainText:
            return TextMeasure.noteDigits(chip.text) + glyph
        case .italicText:
            return TextMeasure.noteDigits(chip.text, weight: weight(chip), italic: true) + glyph
        case .filledChip:
            return TextMeasure.noteDigits(chip.text, weight: weight(chip)) + glyph + 2 * boxPadding
        case .outlinedSticker:
            // The edge is drawn inside the sticker, so the words get its width on top of the usual room.
            return TextMeasure.noteDigits(chip.text, weight: weight(chip)) + glyph + 2 * (boxPadding + stickerEdge(Theme.active))
        case .tintedChip:
            // Only late and today get the wash; a plain date is plain words, measured as plain text is.
            return chip.tone == .plain ? TextMeasure.noteDigits(chip.text) + glyph
                                       : TextMeasure.noteDigits(chip.text, weight: weight(chip)) + glyph + 2 * boxPadding
        }
    }

    private static func weight(_ chip: DateChip) -> Font.Weight { chip.tone == .plain ? .regular : .medium }

    /// The sticker's edge: the theme's strong tick stroke, capped so a chunky theme's edge never crowds the words.
    static func stickerEdge(_ theme: Theme) -> CGFloat { min(theme.shape.tickStrokeStrong, 2) }

    /// How strong `.tintedChip`'s wash of the tone colour is, in light and dark.
    static func tintedWash(dark: Bool) -> Double { dark ? 0.18 : 0.12 }

    var body: some View {
        switch theme.dress.dateLabel {
        case .plainText:
            HStack(spacing: Self.glyphGap) {
                if chip.repeats {
                    Image(systemName: "repeat")
                        .symbol(11, .medium)
                        .foregroundStyle(ink.secondary)
                        .frame(width: Self.glyphWidth)
                }
                Text(verbatim: chip.text)
                    .type(.note, chip.tone == .plain ? .regular : .medium)
                    .monospacedDigit()
                    .foregroundStyle(color)
                    .lineLimit(1)
                    .fixedSize()
            }
        case .italicText:
            words(color, glyph: ink.secondary, italic: true)
        case .filledChip:
            // Late and today are the tone's colour with the surface's colour on it, which keeps their contrast; anything else is quiet.
            let plain = chip.tone == .plain
            words(plain ? ink.primary : ink.surface, glyph: plain ? ink.secondary : ink.surface)
                .padding(.horizontal, Self.boxPadding)
                .frame(height: Self.boxHeight)
                .background(RoundedRectangle(cornerRadius: theme.shape.compactButtonRadius, style: .continuous).fill(plain ? ink.buttonFill : color))
        case .tintedChip:
            if chip.tone == .plain {
                words(color, glyph: ink.secondary)
            } else {
                // A light wash keeps the words' own contrast close to plain text's; Increase Contrast drops the wash for an edge.
                words(color, glyph: color)
                    .padding(.horizontal, Self.boxPadding)
                    .frame(height: Self.boxHeight)
                    .background {
                        RoundedRectangle(cornerRadius: theme.shape.compactButtonRadius, style: .continuous)
                            .fill(color.opacity(ink.increaseContrast ? 0 : Self.tintedWash(dark: ink.isDark)))
                    }
                    .overlay {
                        if ink.increaseContrast {
                            RoundedRectangle(cornerRadius: theme.shape.compactButtonRadius, style: .continuous).strokeBorder(color, lineWidth: ink.hairlineWidth)
                        }
                    }
            }
        case .outlinedSticker:
            let edge = chip.tone == .plain ? ink.secondary : color
            let stroke = Self.stickerEdge(theme)
            words(color, glyph: edge)
                .padding(.horizontal, Self.boxPadding + stroke)
                .frame(height: Self.boxHeight)
                .background {
                    ZStack {
                        // Raised a little: a hard shadow in the tone's colour, down and right.
                        RoundedRectangle(cornerRadius: theme.shape.compactButtonRadius, style: .continuous).fill(edge).offset(x: 1.5, y: 1.5)
                        RoundedRectangle(cornerRadius: theme.shape.compactButtonRadius, style: .continuous).fill(ink.surface)
                        RoundedRectangle(cornerRadius: theme.shape.compactButtonRadius, style: .continuous).strokeBorder(edge, lineWidth: stroke)
                    }
                }
        }
    }

    private func words(_ text: Color, glyph: Color, italic: Bool = false) -> some View {
        HStack(spacing: Self.glyphGap) {
            if chip.repeats {
                Image(systemName: "repeat")
                    .symbol(11, .medium)
                    .foregroundStyle(glyph)
                    .frame(width: Self.glyphWidth)
            }
            Text(verbatim: chip.text)
                .type(.note, Self.weight(chip), italic: italic)
                .monospacedDigit()
                .foregroundStyle(text)
                .lineLimit(1)
                .fixedSize()
        }
    }

    private var color: Color {
        switch chip.tone {
        case .late: ink.red
        case .today: ink.amber
        case .plain: ink.secondary
        }
    }
}

/// The dot beside the card's timer: green and breathing while the work is live, grey and still once nobody can vouch for it.
/// The same loop as the pill's dot: one flag on Core Animation, never a redraw per frame.
struct WorkingDot: View {
    let live: Bool
    /// Only while the panel is open and on show.
    let active: Bool
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot
    @Environment(\.breathProbe) private var probe
    @State private var breathing = false

    static let size: CGFloat = 8

    private var shouldBreathe: Bool { live && active && !Motion.reduce && !isSnapshot }

    var body: some View {
        Circle()
            .fill(live ? ink.green : ink.secondary)
            .frame(width: Self.size, height: Self.size)
            .opacity(live ? 1 : 0.6)
            .modifier(BreathScale(scale: breathing ? 0.6 : 1, probe: probe))
            // Scoped to this value and set here, below the row: the row strips animations from its insides, and this one has to survive that.
            .animation(shouldBreathe ? Motion.breath : Motion.breathRest, value: breathing)
            .task(id: shouldBreathe) {
                if shouldBreathe {
                    try? await Task.sleep(for: .milliseconds(400))
                    guard !Task.isCancelled else { return }
                    breathing = true
                } else if breathing {
                    breathing = false
                }
            }
            .accessibilityHidden(true)
    }
}

/// The dot's scale as something that's seen interpolating, so a test can tell a breathing dot from one that snapped.
private struct BreathScale: ViewModifier, Animatable {
    var scale: CGFloat
    let probe: (@MainActor (CGFloat) -> Void)?

    var animatableData: CGFloat {
        get { scale }
        set { scale = newValue }
    }

    func body(content: Content) -> some View {
        probe?(scale)
        return content.scaleEffect(scale)
    }
}

extension EnvironmentValues {
    /// Tests only: told each scale the working dot draws at.
    @Entry var breathProbe: (@MainActor (CGFloat) -> Void)?
}

/// A row's buttons, in over its date. They can't be pressed until they've been on show for a moment: a click that was already on its way
/// to the date, or a second click meant for the button that was just there, never lands on one he hasn't seen.
struct RevealedButtons: View {
    let buttons: [RowButton]
    let shows: Bool
    @State private var armed = false

    private struct Key: Equatable {
        let shows: Bool
        let ids: [String]
    }

    var body: some View {
        // Only in the view graph while on show or leaving: every row carrying its hidden buttons made each animation frame anywhere
        // in the list cost more. The same fade and 6 pt travel, as a transition.
        ZStack(alignment: .trailing) {
            if shows {
                RowButtons(buttons: buttons)
                    .allowsHitTesting(armed)
                    .transition(.opacity.combined(with: .offset(x: Motion.travel(6))))
            }
        }
            .accessibilityHidden(true)
            // In after the date has gone, and out ahead of it coming back. Under Reduce Motion that's 60 ms out and then 60 ms in, never both at once.
            .animation(shows ? Motion.contentIn : Motion.contentOut, value: shows)
            .task(id: Key(shows: shows, ids: buttons.map(\.id))) {
                armed = false
                guard shows else { return }
                try? await Task.sleep(for: .milliseconds(100))
                if !Task.isCancelled { armed = true }
            }
    }
}

/// Fades out the end of a line where buttons have come in over it, so nothing has to move. A plain crossfade between "all of it" and "all but the end".
struct TrailingCut: View {
    /// How much of the trailing end is given up.
    let width: CGFloat
    let active: Bool
    /// Only the last line gives way, when the words run to more than one.
    var lastLineOnly: CGFloat?

    private static let fade: CGFloat = 14

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                if lastLineOnly != nil { Color.black }
                HStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: Self.fade)
                    Color.clear.frame(width: max(0, width - Self.fade / 2))
                }
                .frame(height: lastLineOnly)
            }
            Color.black.opacity(active && width > 0 ? 0 : 1)
        }
        .animation(Motion.hover, value: active)
    }
}

/// A group's start, in the theme's header style: a label, a hairline and how many are in it; the label and count alone; an ASCII rule
/// ("── today ──── 2"); or numbered ("01 today").
struct GroupHeader: View {
    let text: String
    var count = 0
    /// Off when the panel's own heading has just said the same word: the rule and the count stand alone. VoiceOver still hears it.
    /// Numbered and ASCII-rule headers keep their label anyway (a number or a dash run with no words looks broken), and a plain
    /// label with no label draws a rule instead, so the count never floats on its own.
    var showsLabel = true
    var section: SecondarySection?
    var model: PanelModel?
    /// The group's place down the panel, for numbered headers. VoiceOver never hears it: it's decoration.
    var number: Int?
    @Environment(\.ink) private var ink
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            switch theme.shape.groupHeader {
            case .labelRuleCount:
                if showsLabel { label }
                Rectangle().fill(ink.rule).frame(height: theme.shape.ruleWidth)
                    .accessibilityHidden(true)
                if count > 0 { CountText(value: count, delay: Motion.stripFollows) }
            case .plainLabel:
                if showsLabel {
                    label
                    Spacer(minLength: 0)
                } else {
                    // With no label a bare count floats on its own; the rule gives it a line to sit at the end of.
                    Rectangle().fill(ink.rule).frame(height: theme.shape.ruleWidth)
                        .accessibilityHidden(true)
                }
                if count > 0 { CountText(value: count, delay: Motion.stripFollows) }
            case .asciiRule:
                HStack(spacing: 6) {
                    rule("\u{2500}\u{2500}").fixedSize()
                    // Always labelled: without words the two runs of dashes read as a broken rule.
                    label
                    // As many box-drawing dashes as the line has room for, cut cleanly at the edge. Laid over a flexible clear space,
                    // so the dashes never ask for more width than the header has.
                    Color.clear
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .overlay(alignment: .leading) { rule(String(repeating: "\u{2500}", count: 80)).fixedSize() }
                        .clipped()
                }
                if count > 0 { CountText(value: count, delay: Motion.stripFollows) }
            case .numbered:
                if let number {
                    Text(verbatim: String(format: "%02d", number))
                        .type(.note, .semibold)
                        .monospacedDigit()
                        .foregroundStyle(ink.accent)
                        .fixedSize()
                        .themeGlow(ink.accent)
                        .accessibilityHidden(true)
                }
                // Always labelled: a number with no name ("01" alone) reads as unfinished. It's "01 today" under the heading too.
                label
                Spacer(minLength: 0)
                if count > 0 { CountText(value: count, delay: Motion.stripFollows) }
            case .filledTab:
                // Always labelled: an empty tab reads as a broken one.
                Text(verbatim: theme.type.labelCase.apply(text)).type(.note, .semibold).foregroundStyle(ink.onAccent)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 7)
                    .frame(height: min(22, StageGeometry.groupHeaderHeight - 6))
                    .background(RoundedRectangle(cornerRadius: theme.shape.compactButtonRadius, style: .continuous).fill(ink.accent))
                    .themeGlow(ink.accent)
                Rectangle().fill(ink.rule).frame(height: theme.shape.ruleWidth)
                    .accessibilityHidden(true)
                if count > 0 { CountText(value: count, delay: Motion.stripFollows) }
            case .doubleRule:
                if showsLabel { label }
                VStack(spacing: max(2, theme.shape.ruleWidth * 2)) {
                    Rectangle().fill(ink.rule).frame(height: theme.shape.ruleWidth)
                    Rectangle().fill(ink.rule).frame(height: theme.shape.ruleWidth)
                }
                .accessibilityHidden(true)
                if count > 0 { CountText(value: count, delay: Motion.stripFollows) }
            }
        }
        .padding(.horizontal, StageGeometry.gutter)
        .frame(height: StageGeometry.groupHeaderHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(count > 0 ? "\(text), \(count)" : text)
        .accessibilityAddTraits(.isHeader)
        .modifier(ReportsSection(section: section, model: model))
    }

    private var label: some View {
        Text(verbatim: theme.type.labelCase.apply(text)).type(.note, .semibold).foregroundStyle(ink.secondary)
            .lineLimit(1)
            .fixedSize()
    }

    private func rule(_ dashes: String) -> some View {
        Text(verbatim: dashes).type(.note, role: .chrome).foregroundStyle(ink.rule).lineLimit(1).accessibilityHidden(true)
    }
}

private struct ReportsSection: ViewModifier {
    let section: SecondarySection?
    let model: PanelModel?

    func body(content: Content) -> some View {
        if let section, let model {
            content.reportFrame(.section(section), to: model)
        } else {
            content
        }
    }
}

struct RowBackground: View {
    let hovered: Bool
    let inCursor: Bool
    let namespace: Namespace.ID
    /// Nil is the theme's row radius.
    var radius: CGFloat?
    @Environment(\.ink) private var ink
    @Environment(\.theme) private var theme

    var body: some View {
        let radius = radius ?? theme.structure.rowRadius(theme.shape)
        ZStack {
            if hovered { RoundedRectangle(cornerRadius: radius, style: .continuous).fill(ink.wash) }
            if inCursor {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(ink.cursorFill)
                    .matchedGeometryEffect(id: "cursor", in: namespace)
            }
        }
        .animation(Motion.swap, value: hovered)
    }
}

// MARK: - The row

/// Everything a one-line row shows, worked out before layout: its title is cut here, to the room its date leaves, so what's drawn is
/// exactly what was measured and a pill title can land on the same glyphs.
struct RowSpec {
    enum Leading {
        case tick(checked: Bool, enabled: Bool, label: String, action: () -> Void)
        case plus(label: String, action: () -> Void)
        /// A small quiet symbol where a tick would be, for a row that isn't a task to tick: it says what kind of thing this is.
        case glyph(String)
        case none
    }

    enum Trailing {
        case chip(DateChip?)
        /// The card's timer, with its dot.
        case timer(String, live: Bool)
        /// Plain words, such as an issue's number.
        case words(String)
    }

    let id: RowID
    let title: String
    var leading: Leading = .none
    var trailing: Trailing = .chip(nil)
    var project: String?
    /// What comes in over the date.
    var buttons: [RowButton] = []
    /// The buttons are on show: the pointer or the keyboard is on this row, or it has an Undo to offer.
    var revealed = false
    /// Title in quiet ink: ticked, or not his to act on yet.
    var quiet = false
    var struck = false
    /// The task being worked on: a raised card, a little taller, its title at medium weight.
    var card = false
    var hovered = false
    var inCursor = false
    /// The pill's title is on its way to these words, so they wait.
    var awaitingTitle = false
    /// Says the date in full, on the chip.
    var chipHelp: String?
    /// More than the title, when the row has it: a reason, where it came from.
    var detailHelp: String?
    /// A subtask: indented under its parent, with a guide line down from the parent's tick, and its title a step quieter.
    var subtask = false
    /// A parent: its "1/3" and the control that folds its subtasks away.
    var badge: SubtaskBadge?
    /// A row being dragged is over this one, and a drop would put it under this task.
    var dropTarget = false
    /// This row is in hand, or its nest is being written: it waits in quiet ink.
    var lifted = false
    /// It can be picked up and dropped on another task row.
    var draggable = false
    /// Seconds worked so far, on the card: the now-playing card's bar reads it. The same clock as the timer's words.
    var elapsed: TimeInterval?

    static let titleGap: CGFloat = 10
    /// How far a subtask sits in from its parent: its tick lines up just inside the parent's title.
    static let subtaskIndent: CGFloat = 24
    var indent: CGFloat { subtask && !card ? Self.subtaskIndent : 0 }
    var badgeSlot: CGFloat { badge?.width ?? 0 }
    /// What a title's words have to work with: the panel, less the tick's column and the margin (and a sidebar's label column).
    static var textWidth: CGFloat {
        StageGeometry.panelWidth - StageGeometry.structure.sidebarWidth - StageGeometry.rowTextLeading - StageGeometry.rowTextTrailing
    }

    /// The theme puts dates under titles (step 5): the chip leaves the row's end, and a dated row takes a small second line.
    static var datesUnderTitle: Bool { Theme.active.structure.dateLine == .underTitle }

    /// The date line's own height: a chip's box, or a line of note-size words.
    static func dateLineHeight(_ theme: Theme) -> CGFloat {
        switch theme.dress.dateLabel {
        case .filledChip, .tintedChip, .outlinedSticker: DateChipView.boxHeight
        case .plainText, .italicText:
            ceil(NSLayoutManager().defaultLineHeight(for: theme.type.nsFont(.note, .regular, role: .chrome, digits: true)))
        }
    }

    /// How far the date line tucks up into the title line's own bottom margin, under the title's words.
    static func dateLineOverlap(_ theme: Theme) -> CGFloat {
        max(0, StageGeometry.rowHeight - StageGeometry.rowTitleInset - theme.type.firstLineHeight - 1)
    }

    /// What a dated row grows by when its date is under its title: the line, less the tuck, and 4 pt under it.
    static func dateLineExtra(_ theme: Theme) -> CGFloat { dateLineHeight(theme) + 4 - dateLineOverlap(theme) }

    /// The date drawn on its own line under the title, when the theme puts it there.
    var dateBelow: DateChip? {
        guard Self.datesUnderTitle, !card, case .chip(let chip?) = trailing else { return nil }
        return chip
    }

    /// The row's whole height before any lines under it: its line, and its date's line when that's under the title.
    var fullHeight: CGFloat { height + (dateBelow == nil ? 0 : Self.dateLineExtra(Theme.active)) }

    var weight: Font.Weight { card ? .medium : .regular }
    var height: CGFloat { card ? StageGeometry.cardHeight : StageGeometry.rowHeight }

    /// The project's dot is left off the card: its own dot says whether the work is live, and two dots side by side would say nothing.
    var shownProject: String? { card || !PreferenceValues.active.showProjectDots ? nil : project }

    /// The project dot's own slot at the very end of every row but the card, so the dots make one column and the dates another.
    /// With project dots switched off in Settings there's no slot: the dates take the end of the row, and titles get the room back.
    static var dotSlot: CGFloat { PreferenceValues.active.showProjectDots ? ProjectDot.slot(Theme.active.dress.projectMarker) : 0 }
    /// A date takes the first of these it fits, so titles end at one of a few places down the list and not at a different one on every line.
    static let chipSteps: [CGFloat] = [44, 68, 92]

    /// The date, timer or words at the row's end, without the dot's slot.
    var restWidth: CGFloat {
        switch trailing {
        case .chip(let chip):
            guard let chip, !(Self.datesUnderTitle && !card) else { return 0 }
            let width = ceil(DateChipView.width(chip))
            return Self.chipSteps.first { $0 >= width } ?? width
        case .timer(let text, _):
            // The hero card's timer is set at title size.
            if card && Theme.active.dress.workingCard == .largeTimer { return ceil(WorkingDot.size + 8 + TextMeasure.titleDigits(text)) }
            return ceil(WorkingDot.size + 6 + TextMeasure.noteDigits(text, weight: .medium))
        case .words(let text): return ceil(TextMeasure.note(text))
        }
    }

    /// The width of what rests at the row's end.
    var trailingWidth: CGFloat { restWidth + (card ? 0 : Self.dotSlot) }

    /// All the room the title could have, before a parent's count takes its share.
    private var titleRoom: CGFloat {
        let rest = restWidth
        return Self.textWidth - indent - (card ? 0 : Self.dotSlot) - (rest > 0 ? rest + Self.titleGap : (card ? 0 : 4))
    }

    /// On a parent the count sits right after the words, so a short title keeps it close and a long one gives it room.
    var titleWidth: CGFloat {
        guard badge != nil else { return titleRoom }
        return min(titleRoom - badgeSlot, ceil(TextMeasure.body(fitted, weight: weight)))
    }

    /// The title as drawn: whole, or cut at a character with an ellipsis.
    var fitted: String { TextMeasure.fitLine(title, width: titleRoom - badgeSlot, weight: weight) }

    var showsButtons: Bool { revealed && !buttons.isEmpty }

    /// How far the buttons reach into the title's own room.
    var titleCut: CGFloat {
        max(0, RowButton.width(of: buttons) + Self.titleGap + badgeSlot - (Self.textWidth - indent - titleWidth))
    }
}

struct TaskRow<Below: View>: View {
    let spec: RowSpec
    let model: PanelModel
    let cursorSpace: Namespace.ID
    /// Lines under the title, only when there's something to say or decide.
    @ViewBuilder let below: Below
    @Environment(\.ink) private var ink
    @Environment(\.theme) private var theme
    @GestureState private var held = false

    var body: some View {
        let fitted = spec.fitted
        // Step 5: the tick's column can sit at the row's trailing end, and the date can take a line of its own under the title.
        let trailingTick = theme.structure.tickSide == .trailing
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 0) {
                if !trailingTick { leading }
                title(fitted)
                if let badge = spec.badge {
                    // Its own column, just before the date. When the buttons come in it steps left of them, so it can always be pressed.
                    SubtaskBadgeView(badge: badge)
                        .offset(x: spec.showsButtons ? -spec.titleCut : 0)
                        .animation(spec.showsButtons ? Motion.contentIn : Motion.contentOut, value: spec.showsButtons)
                }
                Spacer(minLength: 0)
                trailing
                if trailingTick { leading }
            }
            .frame(height: spec.height)
            if let chip = spec.dateBelow {
                // Under the title's words, tucked into the line's own bottom margin, and measured as `RowSpec.dateLineExtra`.
                DateChipView(chip: chip)
                    .help(spec.chipHelp ?? "")
                    .frame(height: RowSpec.dateLineHeight(theme), alignment: .leading)
                    .padding(.leading, trailingTick ? 0 : 44)
                    .padding(.top, -RowSpec.dateLineOverlap(theme))
                    .padding(.bottom, 4)
            }
            below
                .padding(.leading, trailingTick ? 0 : 44)
        }
        // Step 6: the theme's hover response moves the row's content, never its background.
        .themeHover(isHovered: spec.hovered)
        .padding(.leading, trailingTick ? StageGeometry.gutter : 10)
        .padding(.trailing, trailingTick ? 10 : StageGeometry.gutter)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { background.padding(.horizontal, 8) }
        // A row's insides change in one step, never as a crossfade of doubled text. Only its position animates, from outside.
        .transaction { $0.animation = nil }
        .onChange(of: fitted, initial: true) { _, line in model.noteRowLine(spec.id, line) }
        // Outside the row's own transaction, so going under a parent or coming out rides the same reflow as the row's new place.
        .padding(.leading, spec.indent)
        .background(alignment: .topLeading) {
            if spec.indent > 0 {
                switch theme.dress.subtaskConnector {
                case .guideLine:
                    // Down from the parent's tick, through every subtask under it, so the family reads as one at a glance.
                    Rectangle().fill(ink.rule).frame(width: theme.shape.ruleWidth).frame(maxHeight: .infinity)
                        .padding(.leading, connectorX - theme.shape.ruleWidth / 2)
                        .accessibilityHidden(true)
                case .indentOnly:
                    EmptyView()
                case .elbow:
                    // "└" with its upright under the parent's tick, pointing at this one, on the title's line.
                    let width = TextMeasure.bodyChrome("\u{2514}")
                    Text(verbatim: "\u{2514}")
                        .type(.body, role: .chrome)
                        .foregroundStyle(ink.secondary.opacity(ink.increaseContrast ? 1 : 0.7))
                        .fixedSize()
                        .frame(width: width, height: spec.height)
                        .padding(.leading, connectorX - width / 2)
                        .accessibilityHidden(true)
                }
            }
        }
        .opacity(spec.lifted ? 0.35 : 1)
        .animation(spec.lifted ? Motion.contentOut : Motion.contentIn, value: spec.lifted)
        .contentShape(Rectangle())
        .gesture(rowDrag, including: spec.draggable ? .all : .subviews)
        .onChange(of: held) { _, now in if !now { model.cancelRowDrag(spec.id) } }
        // Step 6: the row's own bounds (inside any card, note or band the structure draws around it) for a `.row` clip.
        .completionRowAnchor(spec.id, model: model)
    }

    /// Where a subtask's connector stands: under the parent's tick, or, with the tick at the trailing end, in the indent before the title.
    private var connectorX: CGFloat { theme.structure.tickSide == .trailing ? StageGeometry.gutter + 10 : 10 + 22 }

    /// Picking the row up to drop it on another. SwiftUI's own gesture in the surface's coordinates: it never reaches the window's drag
    /// region, so the panel stays where it is.
    private var rowDrag: some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .named("surface"))
            .updating($held) { _, state, _ in state = true }
            .onChanged { value in model.dragRow(spec.id, location: value.location) }
            .onEnded { value in model.endRowDrag(at: value.location) }
    }

    private var background: some View {
        ZStack {
            backgroundFill
            if spec.dropTarget {
                RoundedRectangle(cornerRadius: theme.structure.rowRadius(theme.shape), style: .continuous)
                    .fill(ink.dropFill)
                    .overlay { RoundedRectangle(cornerRadius: theme.structure.rowRadius(theme.shape), style: .continuous).strokeBorder(ink.accent, lineWidth: theme.shape.dropEdge) }
                    .transition(.opacity)
            }
        }
        // Scoped to the highlight, below the row's own no-animation rule: it fades in and out as the drag passes over.
        .animation(Motion.swap, value: spec.dropTarget)
    }

    @ViewBuilder private var backgroundFill: some View {
        if spec.card {
            let live: Bool = if case .timer(_, let live) = spec.trailing { live } else { false }
            let radius = theme.shape.cardRadius
            switch theme.dress.workingCard {
            case .washWithEdge, .largeTimer:
                ZStack {
                    RoundedRectangle(cornerRadius: radius, style: .continuous).fill(ink.wash)
                    RowBackground(hovered: spec.hovered, inCursor: spec.inCursor, namespace: cursorSpace, radius: radius)
                    // Green only while it's live. Once nobody can vouch for it the edge goes quiet, like the dot.
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(live ? ink.green.opacity(ink.increaseContrast ? 1 : 0.8) : ink.secondary.opacity(ink.increaseContrast ? 1 : 0.35),
                                      lineWidth: ink.increaseContrast ? ink.hairlineWidth : max(ink.hairlineWidth, theme.shape.cardEdge))
                }
            case .solidFill:
                // A raised block in the button colour, with a green bar at its leading edge while it's live.
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: radius, style: .continuous).fill(ink.buttonFill)
                    RowBackground(hovered: spec.hovered, inCursor: spec.inCursor, namespace: cursorSpace, radius: radius)
                    Capsule().fill(live ? ink.green : ink.secondary.opacity(ink.increaseContrast ? 1 : 0.4))
                        .frame(width: 3)
                        .padding(.vertical, 10)
                        .padding(.leading, 4)
                }
            case .plain:
                // No card: a row like the rest, only taller, with its live timer at the end.
                RowBackground(hovered: spec.hovered, inCursor: spec.inCursor, namespace: cursorSpace)
            case .outlined:
                ZStack {
                    RowBackground(hovered: spec.hovered, inCursor: spec.inCursor, namespace: cursorSpace, radius: radius)
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(live ? ink.green : ink.secondary.opacity(ink.increaseContrast ? 1 : 0.5),
                                      lineWidth: max(1, ink.hairlineWidth, theme.shape.cardEdge))
                        .themeGlow(live ? ink.green : .clear)
                }
            case .nowPlaying:
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: radius, style: .continuous).fill(ink.wash)
                    RowBackground(hovered: spec.hovered, inCursor: spec.inCursor, namespace: cursorSpace, radius: radius)
                    NowPlayingBar(elapsed: spec.elapsed ?? 0, live: live)
                        .padding(.leading, StageGeometry.rowTextLeading - 8)
                        .padding(.trailing, theme.structure.tickSide == .trailing ? StageGeometry.rowTextTrailing - 6 : 14)
                        .offset(y: spec.height - 10)
                }
            }
        } else {
            ZStack(alignment: .leading) {
                RowBackground(hovered: spec.hovered, inCursor: spec.inCursor, namespace: cursorSpace)
                if theme.dress.projectMarker == .leadingBar, let project = spec.shownProject {
                    ProjectBar(project: project, height: spec.height)
                        .padding(.leading, 2)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
        }
    }

    @ViewBuilder private var leading: some View {
        switch spec.leading {
        case .tick(let checked, let enabled, let label, let action):
            RingButton(checked: checked, strong: (spec.hovered || spec.inCursor) && enabled, label: label, seed: SeededRandom.seed(spec.title), action: action)
                .modifier(CompletionAnchor(id: spec.id, model: model, part: .tick))
                .modifier(CoachHighlight(active: !checked && model.tutorialTickTarget == spec.id, shape: Circle(), diameter: StageGeometry.tickSize + 12))
                .disabled(!enabled)
                // The row is one element for VoiceOver, and marking done is its own action there.
                .accessibilityHidden(true)
        case .plus(let label, let action):
            Button(action: action) {
                Image(systemName: "plus.circle")
                    .symbol(17, .regular)
                    .foregroundStyle(ink.secondary)
                    .frame(width: 44, height: StageGeometry.rowHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .allowsWindowActivationEvents()
            .help(label)
            .accessibilityHidden(true)
        case .glyph(let name):
            Image(systemName: name)
                .symbol(12, .medium)
                .foregroundStyle(ink.secondary.opacity(ink.increaseContrast ? 1 : 0.7))
                .frame(width: 44, height: StageGeometry.rowHeight)
                .accessibilityHidden(true)
        case .none:
            Color.clear.frame(width: 44, height: StageGeometry.rowHeight)
        }
    }

    private func title(_ fitted: String) -> some View {
        Text(verbatim: fitted)
            .type(.body, spec.weight)
            .lineLimit(1)
            .fixedSize()
            .animation(Motion.swap) { $0.foregroundStyle(spec.quiet ? ink.secondary : (spec.subtask && !ink.increaseContrast ? ink.primary.opacity(0.78) : ink.primary)) }
            .overlay(alignment: .leading) {
                // The strike draws itself from the first letter. Under Reduce Motion it only fades in.
                Rectangle().fill(ink.secondary)
                    .frame(height: theme.shape.ruleWidth)
                    .offset(y: 1)
                    .scaleEffect(x: spec.struck || Motion.reduce ? 1 : 0, anchor: .leading)
                    .opacity(spec.struck ? 1 : 0)
                    .animation(Motion.swap, value: spec.struck)
            }
            .modifier(TitleFrame(id: spec.id, model: model))
            .modifier(CompletionAnchor(id: spec.id, model: model, part: .title))
            .frame(width: spec.titleWidth, alignment: .leading)
            .mask { TrailingCut(width: spec.titleCut, active: spec.showsButtons) }
            .mask {
                // The line the pill's title is carrying waits for it, and comes up under it as it lands.
                Color.black.animation(spec.awaitingTitle ? nil : .linear(duration: Motion.titleFade)) { $0.opacity(spec.awaitingTitle ? 0 : 1) }
            }
            .help(spec.detailHelp ?? (fitted == spec.title ? "" : spec.title))
    }

    private var trailing: some View {
        HStack(spacing: 0) {
            HStack(spacing: 6) {
                switch spec.trailing {
                case .chip(let chip):
                    // Under the title instead, when the theme puts it there.
                    if let chip, spec.dateBelow == nil { DateChipView(chip: chip).help(spec.chipHelp ?? "") }
                case .timer(let text, let live):
                    WorkingDot(live: live, active: model.form == .panel)
                    if spec.card && theme.dress.workingCard == .largeTimer {
                        // The hero timer: the time is the loudest thing on the card.
                        Text(verbatim: text)
                            .type(.title, .medium, role: .chrome)
                            .monospacedDigit()
                            .foregroundStyle(live ? ink.green : ink.secondary)
                            .lineLimit(1)
                            .fixedSize()
                            .themeGlow(live ? ink.green : .clear)
                            .help(spec.chipHelp ?? "")
                    } else {
                        Text(verbatim: text)
                            .type(.note, .medium)
                            .monospacedDigit()
                            .foregroundStyle(live ? ink.green : ink.secondary)
                            .lineLimit(1)
                            .fixedSize()
                            .help(spec.chipHelp ?? "")
                    }
                case .words(let text):
                    Text(verbatim: text).type(.note).foregroundStyle(ink.secondary).lineLimit(1).fixedSize()
                }
            }
            .frame(width: spec.restWidth, alignment: .trailing)
            if !spec.card {
                // Always the same slot, with or without a dot in it.
                ZStack { if let project = spec.shownProject { ProjectDot(project: project) } }
                    .frame(width: RowSpec.dotSlot, alignment: .trailing)
            }
        }
        .frame(width: spec.trailingWidth, alignment: .trailing)
        .opacity(spec.showsButtons ? 0 : 1)
        // The date goes first and comes back last, so it and the buttons are never both half there.
        .animation(spec.showsButtons ? Motion.contentOut : Motion.contentIn, value: spec.showsButtons)
        .overlay(alignment: .trailing) { RevealedButtons(buttons: spec.buttons, shows: spec.showsButtons) }
    }
}

extension TaskRow where Below == EmptyView {
    init(spec: RowSpec, model: PanelModel, cursorSpace: Namespace.ID) {
        self.init(spec: spec, model: model, cursorSpace: cursorSpace) { EmptyView() }
    }
}

/// While a completion effect plays on this row, its tick's and title's bounds go up to the list, where the effect is drawn over
/// everything (the row itself clips). Rows with nothing playing report nothing, so the list's preference stays empty and still.
private struct CompletionAnchor: ViewModifier {
    enum Part { case tick, title }
    let id: RowID
    let model: PanelModel
    let part: Part

    func body(content: Content) -> some View {
        if model.completionBursts[id] != nil {
            content.anchorPreference(key: CompletionAnchorKey.self, value: .bounds) { anchor in
                [id: part == .tick ? CompletionAnchors(tick: anchor) : CompletionAnchors(title: anchor)]
            }
        } else {
            content
        }
    }
}

/// The now-playing card's slim bar: how far into the current hour of work, with quarter-hour notches. Fills over each hour and starts again.
struct NowPlayingBar: View {
    let elapsed: TimeInterval
    let live: Bool
    @Environment(\.ink) private var ink

    static func fraction(_ elapsed: TimeInterval) -> Double {
        max(0, elapsed).truncatingRemainder(dividingBy: 3600) / 3600
    }

    var body: some View {
        let fill = live ? ink.green : ink.secondary
        Canvas { context, size in
            let track = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: size.height / 2)
            context.fill(track, with: .color(ink.ringTrack))
            let done = CGRect(x: 0, y: 0, width: size.width * Self.fraction(elapsed), height: size.height)
            context.fill(Path(roundedRect: done, cornerRadius: size.height / 2), with: .color(fill))
            for quarter in 1..<4 {
                let x = size.width * CGFloat(quarter) / 4
                context.fill(Path(CGRect(x: x - 0.5, y: 0, width: 1, height: size.height)), with: .color(ink.surface.opacity(0.6)))
            }
        }
        .frame(height: 3)
        .themeGlow(live ? fill : .clear)
        .accessibilityHidden(true)
    }
}

private struct TitleFrame: ViewModifier {
    let id: RowID
    let model: PanelModel

    func body(content: Content) -> some View {
        if case .today(let task) = id {
            content.reportFrame(.todayTitle(task), to: model)
        } else {
            content
        }
    }
}

/// A parent's "1/3" and its fold control, in one target.
struct SubtaskBadge {
    let count: SubtaskCount
    let collapsed: Bool
    /// With nothing under it to fold, it's only the count.
    var foldable = true
    let toggle: () -> Void

    /// The chevron, a gap, the digits, and room either side.
    var width: CGFloat { ceil(TextMeasure.noteDigits(count.text, weight: .medium)) + (foldable ? 9 + 4 : 0) + 10 }
}

struct SubtaskBadgeView: View {
    let badge: SubtaskBadge
    @Environment(\.ink) private var ink
    @Environment(\.theme) private var theme

    var body: some View {
        if badge.foldable {
            Button(action: badge.toggle) { label }
                .buttonStyle(PressStyle())
                .allowsWindowActivationEvents()
                .help(badge.collapsed ? "Show subtasks (\(badge.count.spoken))" : "Hide subtasks (\(badge.count.spoken))")
                // The row is one element for VoiceOver, and folding is one of its actions there.
                .accessibilityHidden(true)
        } else {
            label.help(badge.count.spoken).accessibilityHidden(true)
        }
    }

    private var label: some View {
        HStack(spacing: 4) {
            if badge.foldable {
                Image(systemName: "chevron.down")
                    .symbol(8.5, .bold)
                    .frame(width: 9)
                    .rotationEffect(.degrees(badge.collapsed ? -90 : 0))
                    .animation(Motion.swap, value: badge.collapsed)
            }
            Text(verbatim: badge.count.text)
                .type(.note, .medium)
                .monospacedDigit()
                .fixedSize()
        }
        .foregroundStyle(ink.secondary)
        .frame(width: badge.width, height: StageGeometry.rowHeight)
        .contentShape(Rectangle())
    }
}

/// A subtask in Today by its date, with its parent elsewhere: the parent's title, dimmed, on one line above it.
struct SubtaskContextLine: View {
    let title: String
    @Environment(\.ink) private var ink

    static let height: CGFloat = 20

    var body: some View {
        Text(verbatim: TextMeasure.fitLine(title, width: RowSpec.textWidth, weight: .regular))
            .type(.note)
            .foregroundStyle(ink.secondary.opacity(ink.increaseContrast ? 1 : 0.8))
            .lineLimit(1)
            .padding(.leading, StageGeometry.rowTextLeading)
            .frame(maxWidth: .infinity, minHeight: Self.height, maxHeight: Self.height, alignment: .bottomLeading)
            .help("A subtask of \(title)")
            .accessibilityHidden(true)
    }
}

/// The lifted row, following the pointer while it's carried to another. It says what a drop there would do.
struct RowDragLayer: View {
    let model: PanelModel

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let drag = model.rowDrag { RowDragChip(drag: drag, model: model).transition(Motion.reduce ? .opacity : .opacity.combined(with: .scale(scale: 0.98))) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
    }
}

private struct RowDragChip: View {
    let drag: RowDrag
    let model: PanelModel
    @Environment(\.ink) private var ink
    @Environment(\.theme) private var theme

    private var caption: (text: String, problem: Bool)? {
        switch drag.target {
        case .row(_, .nest(let parent))?: ("Subtask of \(model.openTask(parent)?.title ?? "this task")", false)
        case .row(_, .refused(let reason))?: (reason.message, true)
        case .unnest?: ("Un-nest", false)
        case nil: nil
        }
    }

    var body: some View {
        let width = StageGeometry.panelWidth - 40
        HStack(spacing: 0) {
            TickMark(checked: false, strong: true)
                .frame(width: 44)
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: TextMeasure.fitLine(drag.title, width: width - 44 - 18, weight: .regular))
                    .type(.body)
                    .foregroundStyle(ink.primary)
                    .lineLimit(1)
                if let caption {
                    Text(verbatim: TextMeasure.fitLine(caption.text, width: width - 44 - 18, weight: .regular))
                        .type(.note)
                        .foregroundStyle(caption.problem ? ink.amber : ink.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 2)
        .padding(.vertical, 6)
        .frame(width: width, alignment: .leading)
        .frame(minHeight: StageGeometry.rowHeight)
        .background {
            let lift = ink.isDark ? theme.surface.dragChipDark : theme.surface.dragChip
            RoundedRectangle(cornerRadius: theme.shape.dragChipRadius, style: .continuous)
                .fill(ink.surface)
                .shadow(color: ink.shadow.opacity(lift.alpha), radius: lift.radius, x: lift.x, y: lift.y)
        }
        .overlay { RoundedRectangle(cornerRadius: theme.shape.dragChipRadius, style: .continuous).strokeBorder(ink.rule, lineWidth: theme.shape.ruleWidth) }
        // Lifted a little: just bigger than the rows it passes over, never more. It rides just under the pointer and in by a subtask's
        // indent, so the row it's over stays readable with its highlight.
        .scaleEffect(Motion.reduce ? 1 : 1.02)
        .offset(x: 8 + RowSpec.subtaskIndent, y: drag.location.y + 10)
        .transaction { $0.animation = nil }
    }
}

/// A sentence under a title that asks for a decision, with its two answers always on show.
struct DecisionLines: View {
    let text: String
    let buttons: [RowButton]
    /// Answered: the lines keep their room until the row goes, so nothing below jumps up under the pointer, and they can't be pressed again.
    var answered = false
    @Environment(\.ink) private var ink

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: text.keepingLastWordsTogether).type(.note).foregroundStyle(ink.secondary).fixedSize(horizontal: false, vertical: true)
            RowButtons(buttons: buttons)
                .disabled(answered)
        }
        .opacity(answered ? 0.4 : 1)
        .padding(.bottom, 6)
    }
}

/// A short question and its two answers on one line, at note size, under a title. Quiet enough that three of them in a row don't outweigh the titles.
struct AnswerLine: View {
    let question: String
    let buttons: [RowButton]
    @Environment(\.ink) private var ink

    static let height: CGFloat = 26

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Text(verbatim: question).type(.note).foregroundStyle(ink.secondary).lineLimit(1).truncationMode(.tail)
            RowButtons(buttons: buttons).layoutPriority(1)
        }
        .frame(maxWidth: RowSpec.textWidth, alignment: .leading)
        .frame(height: Self.height, alignment: .center)
        .padding(.top, -4)
        .padding(.bottom, 6)
    }
}

// MARK: - Shared button makers

extension PanelModel {
    /// "Start", when the row can still offer it. Its note says it has opened and offers the way on, so a second button there would only
    /// be the same thing again. A problem keeps it, to try again.
    func startButton(_ target: StartTarget?, row: RowID, title: String) -> RowButton? {
        guard startsInClaude, let target, startNotes[row] == nil || startNotes[row]?.isProblem == true else { return nil }
        let busy = starting.contains(target)
        return RowButton(title: busy ? "Starting" : "Start", label: "Start in Claude: \(title)", help: StartButton.hint, disabled: busy) { [weak self] in
            self?.startInClaude(target, from: row)
        }
    }

    func sourceButton(_ url: URL?) -> RowButton? {
        guard let url else { return nil }
        return RowButton(title: "\u{2197}", label: "Open the source", isGlyph: true) { [weak self] in self?.open(url) }
    }

    func undoButton(_ id: RowID) -> RowButton {
        RowButton(title: "Undo", label: "Undo") { [weak self] in self?.undo(id) }
    }

    /// The Undo a row offers just after it went under a parent or came out.
    func nestUndoButton(_ taskID: Int64, title: String) -> RowButton? {
        guard nestUndoOffered.contains(taskID) else { return nil }
        return RowButton(title: "Undo", label: "Undo: \(title)") { [weak self] in self?.undo(PanelModel.nestUndoID(taskID)) }
    }

    /// A subtask's quiet way out, beside its other buttons.
    func unnestButton(_ taskID: Int64, row: RowID, title: String, nest: RowNest) -> RowButton? {
        guard nest.isSubtask else { return nil }
        return RowButton(title: "\u{21E4}", label: "Un-nest: \(title)", help: "Un-nest: make it a task of its own", isGlyph: true) { [weak self] in
            self?.unnestTask(taskID, from: row)
        }
    }

    /// Fills in the parts of a task row's spec that subtasks add: indent, count, drop highlight, and being in hand.
    func applyNest(_ nest: RowNest, to spec: inout RowSpec, taskID: Int64?, canAct: Bool) {
        spec.subtask = nest.isSubtask
        if let taskID, let count = nest.count {
            spec.badge = SubtaskBadge(count: count, collapsed: nest.collapsed, foldable: nest.foldable) { [weak self] in self?.toggleSubtasks(taskID) }
        }
        let row = attention(spec.id)
        spec.dropTarget = row.dropTarget
        spec.lifted = row.inHand || taskID.map { nestPending.contains($0) } ?? false
        spec.draggable = canAct && taskID != nil
    }
}

extension PanelModel {
    /// A task drawn under Suggested or Due is still that task: it can be picked up, and dropped on, like its row in the list.
    func applyDrag(to spec: inout RowSpec) {
        guard let taskID = Self.taskID(of: spec.id), openTask(taskID) != nil else { return }
        let row = attention(spec.id)
        spec.dropTarget = row.dropTarget
        spec.lifted = row.inHand
        spec.draggable = ghosts[spec.id] == nil
    }
}

/// What a task row can do about subtasks, by name: its context menu and its VoiceOver actions say the same things.
struct NestActions: View {
    let taskID: Int64
    let id: RowID
    let title: String
    let nest: RowNest
    let model: PanelModel

    var body: some View {
        if nest.isSubtask { Button("Un-nest") { model.unnestTask(taskID, from: id) } }
        if case .nest(let parent)? = model.nestAboveDecision(id), let name = model.openTask(parent)?.title {
            Button("Make a subtask of \(name)") { model.nestUnderAbove(id) }
        }
        if nest.count != nil, nest.foldable { Button(nest.collapsed ? "Show subtasks" : "Hide subtasks") { model.toggleSubtasks(taskID) } }
        if model.nestUndoOffered.contains(taskID) { Button("Undo") { model.undo(PanelModel.nestUndoID(taskID)) } }
    }
}

/// The words VoiceOver adds for a row's place among subtasks.
func nestSpoken(_ nest: RowNest) -> String? {
    if let context = nest.context { return "Subtask of \(context)" }
    if nest.isSubtask { return "Subtask" }
    if let count = nest.count { return count.spoken + (nest.collapsed ? ", hidden" : "") }
    return nil
}

/// Where the words every Start button shares live.
enum StartButton {
    /// What the action does, for the tooltip and VoiceOver alike.
    static let hint = "Opens a new Claude thread, already briefed. Nothing is sent until you press Return there."
}
