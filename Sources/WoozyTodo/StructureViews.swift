// Step 5's drawing: the heading styles (hero, masthead, status bar, banner), what a row sits in (card, note, band, rail, cell), and the contained and sidebar group presentations.
import AppKit
import SwiftUI
import WoozyTodoCore

// MARK: - Heading

/// The words every heading style says, worked out once: the title word, how many are done, the next-up line and the date.
@MainActor
struct HeadingWords {
    let model: PanelModel
    let theme: Theme

    var title: String { theme.type.labelCase.apply("Today") }
    /// "1 of 4 done", only once there's progress: "0 of 3 done" would read as blame.
    var done: String? {
        let counts = model.counts
        guard counts.doneToday > 0, counts.todayTotal > 0 else { return nil }
        return "\(counts.doneToday) of \(counts.todayTotal) done"
    }
    var shortDone: String? {
        let counts = model.counts
        guard counts.doneToday > 0, counts.todayTotal > 0 else { return nil }
        return "\(counts.doneToday)/\(counts.todayTotal)"
    }
    var fraction: Double {
        let counts = model.counts
        return counts.todayTotal > 0 ? min(1, Double(counts.doneToday) / Double(counts.todayTotal)) : 0
    }

    /// One line: what's next, or nil when the calendar line is off. The same words the compact heading says.
    var next: String? { model.headerNextLine }

    private func formatted(_ format: String) -> String {
        Formatters.date(format, locale: "en_US_POSIX", timeZone: TodoDatabase.timeZone, gregorian: false).string(from: model.now)
    }

    var dayOfMonth: String { formatted("d") }
    /// The next-up line only says today's date (no plan to speak of), or it's off: either way there's nothing more to show than the date.
    var nextIsTheDate: Bool { next.map { $0.caseInsensitiveCompare(formatted("EEEE d MMMM")) == .orderedSame } ?? true }
    var weekday: String { theme.type.labelCase.apply(formatted("EEE")) }
    /// "Wednesday 11 November", in the label case.
    var dateline: String { theme.type.labelCase.apply(formatted("EEEE d MMMM")) }

    /// The hero's figure and the word beside it.
    func hero(_ figure: HeroHeader.Figure) -> (figure: String, beside: String) {
        let counts = model.counts
        switch figure {
        case .remaining where counts.todayTotal > 0:
            return ("\(counts.openToday)", theme.type.labelCase.apply("left"))
        case .remaining, .dayOfMonth:
            return (dayOfMonth, weekday)
        }
    }

    /// What VoiceOver hears for the heading in every style: the same facts the compact line gives.
    var spoken: String { [title, done, next].compactMap { $0 }.joined(separator: ", ") }
}

/// The panel heading's Settings gear and Close, in a colour of the style's choosing.
struct HeadingButtons: View {
    let model: PanelModel
    var color: Color?
    @Environment(\.ink) private var ink

    var body: some View {
        HStack(spacing: 0) {
            SettingsGearButton(color: color) { model.requestSettings?() }
            WordButton(title: "Close", weight: .medium, color: color ?? ink.secondary, flush: true) { model.requestExplicitClose?() }
                .accessibilityLabel("Close panel")
        }
    }
}

/// Large type in the theme's family for a role, at any size: the hero's figure and the masthead's title.
private struct DisplayType: ViewModifier {
    let size: CGFloat
    let weight: Font.Weight
    let role: TypeRole
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        var type = theme.type
        type.sizes.title = size
        let tracking = theme.type.tracking(role)
        return content.font(type.font(.title, weight, role: role)).tracking(tracking)
    }
}

extension View {
    func display(_ size: CGFloat, _ weight: Font.Weight = .bold, role: TypeRole = .heading) -> some View {
        modifier(DisplayType(size: size, weight: weight, role: role))
    }
}

/// The heading's ink: primary, or the theme's gradient and glow when it has them (never under Increase Contrast). As `TodayHeading`.
private struct HeadingFill: ViewModifier {
    @Environment(\.ink) private var ink
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        if let gradient = theme.type.headingGradient, !ink.increaseContrast {
            content
                .foregroundStyle(LinearGradient(colors: [gradient.from.resolve(ink), gradient.to.resolve(ink)], startPoint: .leading, endPoint: .trailing))
                .themeGlow(gradient.from.resolve(ink), .heading)
        } else {
            content.foregroundStyle(ink.primary).themeGlow(ink.primary, .heading)
        }
    }
}

/// The next-up line, swapping words in one step when a click changed what comes next, as the compact heading's does.
private struct NextLine: View {
    let words: HeadingWords
    var color: Color?
    var centred = false
    var role: TypeRole = .chrome
    @Environment(\.ink) private var ink

    var body: some View {
        if let next = words.next {
            Text(verbatim: next.keepingLastWordsTogether)
            .type(.note, role: role)
            .foregroundStyle(color ?? ink.secondary)
            .multilineTextAlignment(centred ? .center : .leading)
            .fixedSize(horizontal: false, vertical: true)
            .id(words.model.headerSwap)
            .transition(.wordsSwap)
        }
    }
}

/// `HeaderStyle.hero`: a figure 46 to 75 pt, the word beside it, then the small heading line and the next-up line.
struct HeroHeading: View {
    let model: PanelModel
    let hero: HeroHeader
    @Environment(\.ink) private var ink
    @Environment(\.theme) private var theme

    var body: some View {
        let words = HeadingWords(model: model, theme: theme)
        let shown = words.hero(hero.figure)
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: shown.figure)
                    .display(hero.clampedSize, .bold)
                    .monospacedDigit()
                    .modifier(HeadingFill())
                    .lineLimit(1)
                    .fixedSize()
                Text(verbatim: shown.beside).type(.title, .semibold).foregroundStyle(ink.secondary).lineLimit(1).fixedSize()
            }
            .padding(.top, -ceil(hero.clampedSize * 0.12))
            Text(verbatim: [words.title, words.done].compactMap { $0 }.joined(separator: " \u{00B7} "))
                .type(.note, .semibold)
                .foregroundStyle(ink.primary)
            NextLine(words: words)
        }
        .padding(.horizontal, StageGeometry.gutter)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// `HeaderStyle.masthead`: the title centred between two rules with Settings and Close at their ends, a centred dateline, a double rule,
/// and the next-up line centred under it.
struct MastheadHeading: View {
    let model: PanelModel
    let masthead: MastheadHeader
    @Environment(\.ink) private var ink
    @Environment(\.theme) private var theme

    /// Room either side of the title row for the gear and Close.
    static let buttonRoom: CGFloat = 66

    var body: some View {
        let words = HeadingWords(model: model, theme: theme)
        VStack(spacing: 5) {
            HStack(spacing: 10) {
                rule(masthead.ruleWidth)
                Text(verbatim: words.title)
                    .display(ceil(theme.type.size(.title) * masthead.clampedScale), .bold)
                    .modifier(HeadingFill())
                    .lineLimit(1)
                    .fixedSize()
                rule(masthead.ruleWidth)
            }
            .padding(.horizontal, Self.buttonRoom)
            .frame(minHeight: 40)
            Text(verbatim: [words.dateline, words.done].compactMap { $0 }.joined(separator: "  \u{00B7}  "))
                .type(.note, .medium)
                .foregroundStyle(ink.primary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 2) {
                rule(theme.shape.ruleWidth)
                rule(theme.shape.ruleWidth)
            }
            .padding(.horizontal, StageGeometry.gutter)
            // With no plan the next-up line is the date, which the dateline has just said.
            if !words.nextIsTheDate {
                NextLine(words: words, centred: true)
                    .padding(.horizontal, StageGeometry.gutter)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func rule(_ width: CGFloat) -> some View {
        Rectangle().fill(width > theme.shape.ruleWidth ? ink.secondary : ink.rule).frame(height: width).accessibilityHidden(true)
    }
}

/// `HeaderStyle.statusBar`: one dense line on a filled bar. The next-up words wrap inside the bar rather than be cut.
struct StatusBarHeading: View {
    let model: PanelModel
    let bar: StatusBarHeader
    @Environment(\.ink) private var ink
    @Environment(\.theme) private var theme

    /// Room at the bar's end for the gear and Close.
    static let buttonRoom: CGFloat = 96
    static let minHeight: CGFloat = 32

    var body: some View {
        let words = HeadingWords(model: model, theme: theme)
        // One run of words, so a long next-up line wraps under the title like a terminal line, never cut.
        let font = { (weight: Font.Weight) in theme.type.font(.note, weight, role: .chrome) }
        let lead = Text(verbatim: words.title).font(font(.bold)).foregroundStyle(ink.primary)
            + Text(verbatim: words.shortDone.map { "  " + $0 } ?? "").font(font(.semibold)).monospacedDigit().foregroundStyle(ink.primary)
        HStack(spacing: 0) {
            (lead + Text(verbatim: words.next.map { "   " + $0 } ?? "").font(font(.regular)).foregroundStyle(ink.secondary))
                .tracking(theme.type.tracking(.chrome))
                .lineSpacing(theme.type.lineSpacing(.note))
                .fixedSize(horizontal: false, vertical: true)
                .id(model.headerSwap)
                .transition(.wordsSwap)
            Spacer(minLength: 0)
        }
        .padding(.leading, 12)
        .padding(.trailing, Self.buttonRoom)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, minHeight: Self.minHeight, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: theme.shape.rowRadius, style: .continuous).fill(bar.fill.resolve(ink)))
        .overlay {
            if ink.increaseContrast {
                RoundedRectangle(cornerRadius: theme.shape.rowRadius, style: .continuous).strokeBorder(ink.rule, lineWidth: ink.hairlineWidth)
            }
        }
        .padding(.horizontal, 8)
    }
}

/// `HeaderStyle.banner`: a filled block from edge to edge across the panel's top, the heading on it, and the day's progress as a bar
/// along its whole bottom edge.
struct BannerHeading: View {
    let model: PanelModel
    let banner: BannerHeader
    @Environment(\.ink) private var ink
    @Environment(\.theme) private var theme

    static let barHeight: CGFloat = 4

    var body: some View {
        let words = HeadingWords(model: model, theme: theme)
        let text = banner.text.resolve(ink)
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(verbatim: words.title).type(.title, .bold).foregroundStyle(text).fixedSize()
                if let done = words.done { Text(verbatim: done).type(.note, .semibold).foregroundStyle(text).fixedSize() }
            }
            NextLine(words: words, color: text)
                .padding(.trailing, StatusBarHeading.buttonRoom - StageGeometry.gutter)
        }
        .padding(.horizontal, StageGeometry.gutter)
        .padding(.top, 16)
        .padding(.bottom, 14 + Self.barHeight)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(banner.fill.resolve(ink))
        .overlay(alignment: .bottom) {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Rectangle().fill(text.opacity(0.28))
                    Rectangle().fill(text).frame(width: proxy.size.width * words.fraction)
                }
            }
            .frame(height: Self.barHeight)
            .accessibilityHidden(true)
        }
    }
}

// MARK: - What a row sits in

/// Where a row's tick (or glyph) sits in its slot, for a rail's node.
struct RowNode: Equatable {
    /// From the slot's top to the top of the row's own line: a subtask's context line can sit above it.
    var top: CGFloat = 0
    /// The row's line: the row's height, or the card's.
    var line: CGFloat
    /// A subtask's indent: its tick sits this far in from the rail.
    var indent: CGFloat = 0

    static var row: RowNode { RowNode(line: StageGeometry.rowHeight) }

    /// A row's node from what it shows: the card is taller, a subtask is indented, and one in Today by its date has its parent's title
    /// on a line above it.
    static func task(card: Bool, subtask: Bool, contextLine: Bool = false) -> RowNode {
        RowNode(top: contextLine && !card ? SubtaskContextLine.height : 0, line: card ? StageGeometry.cardHeight : StageGeometry.rowHeight,
                indent: subtask && !card ? RowSpec.subtaskIndent : 0)
    }

    @MainActor static func today(_ display: TodayDisplay) -> RowNode {
        task(card: display.card != nil, subtask: display.nest.isSubtask, contextLine: display.nest.context != nil)
    }
}

/// Draws the theme's row container behind one row's slot: a card, a note, a band, a stretch of rail, or a cell. The row's frame (hover,
/// drop target, the pill title's landing) is reported before this, so it's the row itself; card and note gaps sit outside it.
/// `.plain` draws nothing and adds nothing.
struct RowCell: ViewModifier {
    let id: RowID
    let index: Int
    let count: Int
    /// What sits in the tick's column. Nil for a slot with nothing there (a strip, a note).
    var node: RowNode? = .row
    @Environment(\.theme) private var theme
    @Environment(\.ink) private var ink

    func body(content: Content) -> some View {
        switch theme.structure.rows {
        case .plain:
            content
        case .cards(let style):
            content
                .background { CardPaper(style: style) }
                .padding(.vertical, style.gap / 2)
        case .notes(let style):
            content
                .background { NotePaper(style: style, seed: SeededRandom.seed(String(describing: id))) }
                .padding(.vertical, style.gap / 2)
        case .striped(let style):
            content.background {
                if index % 2 == 1 {
                    Rectangle().fill(style.fill.resolve(ink)).padding(.horizontal, theme.structure.isContained ? ThemeStructure.containedInset : 0)
                }
            }
        case .rail(let style):
            content.background { RailSegment(style: style, first: index == 0, last: index == count - 1, node: node) }
        case .boxed(let style):
            content.background { BoxCell(style: style, last: index == count - 1, column: node != nil) }
        }
    }
}

extension ThemeStructure {
    var isContained: Bool { if case .contained = groups { true } else { false } }

    /// The corner of a row's hover and cursor highlight, so it sits on the row's card or note exactly.
    func rowRadius(_ shape: ThemeShape) -> CGFloat {
        switch rows {
        case .cards(let cards): cards.radius ?? shape.rowRadius
        case .notes: NotePaper.radius(shape)
        case .boxed: 0
        default: shape.rowRadius
        }
    }
}

private struct CardPaper: View {
    let style: CardRows
    @Environment(\.theme) private var theme
    @Environment(\.ink) private var ink

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: style.radius ?? theme.shape.rowRadius, style: .continuous)
        shape.fill(style.fill.resolve(ink))
            .shadow(color: ink.shadow.opacity(style.shadow?.alpha ?? 0), radius: style.shadow?.radius ?? 0, x: style.shadow?.x ?? 0, y: style.shadow?.y ?? 0)
            .overlay {
                if style.outline || ink.increaseContrast {
                    shape.strokeBorder(ink.rule, lineWidth: max(ink.hairlineWidth, theme.shape.ruleWidth))
                }
            }
            .padding(.horizontal, 8)
            .accessibilityHidden(true)
    }
}

/// A sticky note: one of the theme's colours, picked and tilted by the row's id, so the same row is always the same note.
struct NotePaper: View {
    let style: NoteRows
    let seed: UInt64
    @Environment(\.theme) private var theme
    @Environment(\.ink) private var ink

    static func radius(_ shape: ThemeShape) -> CGFloat { min(4, shape.rowRadius) }

    /// The note's colour index and tilt for a seed: steady per row.
    static func pick(_ seed: UInt64, colors: Int, rotation: Double) -> (index: Int, angle: Double) {
        var random = SeededRandom(seed)
        let index = colors > 0 ? Int(random.next() % UInt64(colors)) : 0
        let angle = (random.unit() * 2 - 1) * rotation
        return (index, angle)
    }

    var body: some View {
        let picked = Self.pick(seed, colors: style.colors.count, rotation: style.clampedRotation)
        let fill = style.colors.isEmpty ? ink.wash : style.colors[picked.index].resolve(ink)
        let shape = RoundedRectangle(cornerRadius: Self.radius(theme.shape), style: .continuous)
        shape.fill(fill)
            .shadow(color: ink.shadow.opacity(ink.isDark ? 0.4 : 0.14), radius: 1.5, x: 0, y: 1)
            .overlay { if ink.increaseContrast { shape.strokeBorder(ink.rule, lineWidth: ink.hairlineWidth) } }
            .rotationEffect(.degrees(picked.angle))
            .padding(.horizontal, 10)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// One row's stretch of the timeline rail: down the tick column, from the first row's node to the last's, with a disc of the surface
/// under the tick so the mark reads as a node on the line. A subtask's tick sits off the rail, joined to it by a short branch.
private struct RailSegment: View {
    let style: RailRows
    let first: Bool
    let last: Bool
    let node: RowNode?
    @Environment(\.theme) private var theme
    @Environment(\.ink) private var ink

    var body: some View {
        let color = style.color.resolve(ink)
        let width = min(3, max(1, style.width))
        let trailing = theme.structure.tickSide == .trailing
        let surface = ink.surface
        let tick = StageGeometry.tickSize
        Canvas { context, size in
            let railX = trailing ? size.width - 10 - 22 : 10 + 22
            let nodeY = node.map { $0.top + $0.line / 2 } ?? size.height / 2
            let top = first ? nodeY : 0
            let bottom = last ? nodeY : size.height
            if bottom > top {
                context.fill(Path(CGRect(x: railX - width / 2, y: top, width: width, height: bottom - top)), with: .color(color))
            }
            guard let node else { return }
            let nodeX = railX + (trailing ? -node.indent : node.indent)
            if node.indent > 0 {
                let from = min(railX, nodeX), to = max(railX, nodeX)
                context.fill(Path(CGRect(x: from, y: nodeY - width / 2, width: to - from, height: width)), with: .color(color))
            }
            let disc = tick + 6
            context.fill(Path(ellipseIn: CGRect(x: nodeX - disc / 2, y: nodeY - disc / 2, width: disc, height: disc)), with: .color(surface))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// One row's cell in a ruled table: its top, sides and (on the last row) bottom, and a rule after the tick's column. Neighbours share the
/// line between them, so the cells read as one ledger.
private struct BoxCell: View {
    let style: BoxedRows
    let last: Bool
    let column: Bool
    @Environment(\.theme) private var theme
    @Environment(\.ink) private var ink

    static let inset: CGFloat = 8
    /// The column rule's distance from the cell's tick-side edge: just past the tick's mark, clear of the title.
    static let columnRule: CGFloat = 40

    var body: some View {
        let color = style.color.resolve(ink)
        let line = max(ink.increaseContrast ? ink.hairlineWidth : 0, style.lineWidth ?? theme.shape.ruleWidth)
        let trailing = theme.structure.tickSide == .trailing
        let columnRule = style.columnRule && column
        Canvas { context, size in
            let rect = CGRect(x: Self.inset, y: 0, width: size.width - 2 * Self.inset, height: size.height)
            var path = Path()
            path.addRect(CGRect(x: rect.minX, y: 0, width: rect.width, height: line))
            path.addRect(CGRect(x: rect.minX, y: 0, width: line, height: size.height))
            path.addRect(CGRect(x: rect.maxX - line, y: 0, width: line, height: size.height))
            if last { path.addRect(CGRect(x: rect.minX, y: size.height - line, width: rect.width, height: line)) }
            if columnRule {
                let x = trailing ? rect.maxX - Self.columnRule : rect.minX + Self.columnRule
                path.addRect(CGRect(x: x - line / 2, y: 0, width: line, height: size.height))
            }
            context.fill(path, with: .color(color))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Groups

/// `GroupPresentation.contained`: the group (its header first) in a container inset from the panel's edges, the header on a strip
/// along the container's top.
struct ContainedGroup: ViewModifier {
    let style: ContainedGroups
    /// The container arrives with its rows as the panel opens, never as an empty box first.
    var reveal = Reveal(shown: true, delay: 0, towardAnchor: 0)
    @Environment(\.theme) private var theme
    @Environment(\.ink) private var ink

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: style.radius ?? theme.shape.cardRadius, style: .continuous)
        content
            .padding(.bottom, ThemeStructure.containedBottom)
            .background {
                ZStack(alignment: .top) {
                    shape.fill(style.fill.resolve(ink))
                    if let strip = style.strip {
                        Rectangle().fill(strip.resolve(ink)).frame(height: StageGeometry.groupHeaderHeight)
                            .frame(maxHeight: .infinity, alignment: .top)
                    }
                    if style.outline || ink.increaseContrast {
                        shape.strokeBorder(ink.rule, lineWidth: max(ink.hairlineWidth, theme.shape.ruleWidth))
                    }
                }
                .clipShape(shape)
                .padding(.horizontal, ThemeStructure.containedInset)
                .modifier(reveal)
                .accessibilityHidden(true)
            }
    }
}

/// `GroupPresentation.sidebar`: the group's label in a column beside its rows, which sit to its right.
struct SidebarGroup<Rows: View>: View {
    let style: SidebarGroups
    let text: String
    var count = 0
    var number: Int?
    var section: SecondarySection?
    var model: PanelModel?
    /// The label arrives with its rows as the panel opens.
    var labelReveal = Reveal(shown: true, delay: 0, towardAnchor: 0)
    @ViewBuilder let rows: Rows
    @Environment(\.ink) private var ink

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            SidebarLabel(text: text, count: count, number: number, section: section, model: model)
                .frame(width: style.clampedWidth, alignment: .topLeading)
                .modifier(labelReveal)
            VStack(alignment: .leading, spacing: 0) { rows }
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .leading) {
                    if style.divider {
                        Rectangle().fill(ink.rule).frame(width: max(ink.hairlineWidth, 0.5)).padding(.vertical, 6).accessibilityHidden(true)
                    }
                }
        }
    }
}

/// A group's label in the sidebar column: its number in numbered themes, the label (wrapping to three lines), and the count.
struct SidebarLabel: View {
    let text: String
    var count = 0
    var number: Int?
    var section: SecondarySection?
    var model: PanelModel?
    @Environment(\.ink) private var ink
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if theme.shape.groupHeader == .numbered, let number {
                Text(verbatim: String(format: "%02d", number)).type(.note, .semibold).monospacedDigit().foregroundStyle(ink.accent)
                    .themeGlow(ink.accent)
                    .accessibilityHidden(true)
            }
            Text(verbatim: theme.type.labelCase.apply(text))
                .type(.note, .semibold)
                .foregroundStyle(ink.secondary)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            if count > 0 { CountText(value: count, color: ink.primary, delay: Motion.stripFollows) }
        }
        .padding(.leading, StageGeometry.gutter)
        .padding(.trailing, 8)
        .padding(.top, StageGeometry.rowTitleInset + 2)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(count > 0 ? "\(text), \(count)" : text)
        .accessibilityAddTraits(.isHeader)
        .modifier(SidebarReportsSection(section: section, model: model))
    }
}

private struct SidebarReportsSection: ViewModifier {
    let section: SecondarySection?
    let model: PanelModel?

    func body(content: Content) -> some View {
        if let section, let model { content.reportFrame(.section(section), to: model) } else { content }
    }
}
