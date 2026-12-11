// The Tasks screen's Tree view: a project's steps drawn as a flow of cards, left to right or top to bottom (stages, outside cards, wires with ports and buses), its Ideas, the step card, the plus, drag and drop, and the Sort with AI preview.
import AppKit
import Observation
import SwiftUI
import UniformTypeIdentifiers
import WoozyMailCore
import WoozyTodoCore

// MARK: - Sizes

/// The flow's measurements, from the design tokens wherever one fits. Colours never live here: every one comes from `ink`.
enum FlowSizes {
    /// The sheet's margin round the flow, the header and the Ideas.
    static let margin: CGFloat = Space.xxl + Space.s
    /// A step's mark, and the gap between it and the title.
    static let marker: CGFloat = Space.l
    static let markerGap: CGFloat = Space.s
    /// Inside a card: its sides, and the room above its first line and under its last.
    static let inset: CGFloat = Space.m
    /// A port: the dot half over a card's edge where a wire meets it.
    static let port: CGFloat = 7
    /// The plus at a card's trailing edge.
    static let plus: CGFloat = Space.l + Space.xs + Space.hair
    /// A title wraps to two lines at most, then ends in an ellipsis with the whole title as its tooltip.
    static let titleLines = 2
    /// Room under the flow and Ideas, so the last card's step card has somewhere to open.
    static let bottomRoom: CGFloat = 160
    /// The air between two lines of a wrapped title.
    static let bodyLeading: CGFloat = TypeStyle.body.lineSpacing

    /// One line of words as the theme's face sets them: body (a title) and note (the line under it, metas, headers).
    static func line(_ style: TypeStyle, _ face: TypeFace) -> CGFloat {
        let font = face.nsFont(size: style.size, weight: .regular)
        return (font.ascender - font.descender + font.leading).rounded(.up)
    }

    /// The flow's geometry in the design's tokens: ports level with a card's first line, stage rows a control tall plus air.
    static func metrics(_ face: TypeFace) -> FlowMetrics {
        let bodyLine = line(.body, face)
        var m = FlowMetrics()
        m.padding = margin
        m.columnGap = Space.xxl * 2 + Space.s
        m.rowGap = Space.xl - Space.hair
        m.passGap = Space.l + Space.hair
        m.passSpacing = Space.m
        m.channelSpacing = Space.m
        m.channelMargin = Space.xl
        m.portOffset = inset + bodyLine / 2
        m.stageHeader = Space.xl - Space.hair
        m.stageTop = m.portOffset - m.stageHeader / 2
        m.stageRow = Height.regular + Space.hair
        m.stageBottom = Space.s
        return m
    }
}

extension EnvironmentValues {
    /// Which way the flow on show runs, for the pieces placed by a card's ports.
    @Entry var flowAxis: FlowAxis = .horizontal
}

/// Step words as the flow sets them.
enum FlowWords {
    private static let wordHyphenRegex = try! NSRegularExpression(pattern: #"(?<=[\p{L}\p{N}])-(?=[\p{L}\p{N}])"#)

    /// A hyphen between two letters or digits ("USB-C", "3-D") made non-breaking, so a title never wraps as "USB- / C". For
    /// display only: the stored title is unchanged.
    static func display(_ text: String) -> String {
        guard text.contains("-") else { return text }
        let range = NSRange(text.startIndex..., in: text)
        return wordHyphenRegex.stringByReplacingMatches(in: text, range: range, withTemplate: "\u{2011}")
    }

    /// A due day as a card's quiet meta: "9 Dec".
    static func due(_ day: String?) -> String? {
        guard let day, let date = LocalTime.date(fromDay: day) else { return nil }
        return Formatters.date("d MMM", locale: "en_AU", timeZone: LocalTime.timeZone).string(from: date)
    }

    /// What VoiceOver says of a step after its title: its state and, while it waits, what on.
    static func spoken(_ node: FlowLayout.Node) -> String {
        guard let after = node.waitingText else { return node.state.word }
        return "\(node.state.word), \(after.prefix(1).lowercased() + after.dropFirst())"
    }

    /// "3 of 5 done", or "5 steps" when none is done, or "5 steps done" when all are.
    static func stageHeader(done: Int, of total: Int) -> String {
        if done == total { return "\(total) steps done" }
        return done == 0 ? "\(total) steps" : "\(done) of \(total) done"
    }

    /// A long title cut for the drop hint, so it stays short.
    static func hint(_ title: String) -> String {
        title.count <= 32 ? title : String(title.prefix(31)).trimmingCharacters(in: .whitespaces) + "…"
    }
}

/// Measures a card's words the way the flow sets them, for its height.
enum FlowMeasure {
    /// Lines a text takes at a width, at most `limit`. It measures a point narrower than the real column, so a guess errs toward
    /// one line too many.
    static func lines(_ text: String, style: TypeStyle, weight: NSFont.Weight = .regular, width: CGFloat, limit: Int, face: TypeFace) -> Int {
        let font = face.nsFont(size: style.size, weight: weight)
        let rect = (text as NSString).boundingRect(with: NSSize(width: max(width - 1, 10), height: .greatestFiniteMagnitude),
                                                   options: [.usesLineFragmentOrigin], attributes: [.font: font])
        let line = font.ascender - font.descender + font.leading
        return min(limit, max(1, Int((rect.height / line).rounded())))
    }

    static func width(_ text: String, style: TypeStyle, weight: NSFont.Weight = .regular, face: TypeFace) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: face.nsFont(size: style.size, weight: weight)]).width.rounded(.up)
    }

    /// The room a step card's meta takes at its trailing end: the due day, and the goal's flag.
    static func metaWidth(_ node: FlowLayout.Node, face: TypeFace) -> CGFloat {
        var w: CGFloat = 0
        if let due = FlowWords.due(node.step.dueDate) { w += width(due, style: .note, face: face) }
        if node.isGoal { w += IconSize.inline + (w > 0 ? Space.xs : 0) }
        return w > 0 ? w + Space.s : 0
    }

    /// How wide a step card's title may run.
    static func titleWidth(_ node: FlowLayout.Node, cardWidth: CGFloat, face: TypeFace) -> CGFloat {
        cardWidth - FlowSizes.inset * 2 - FlowSizes.marker - FlowSizes.markerGap - metaWidth(node, face: face)
    }

    /// The room a single card's label takes above its title: one note line and the air under it.
    static func labelRoom(face: TypeFace) -> CGFloat { FlowSizes.line(.note, face) + Space.xs }

    /// How wide a stage's label may run in its header, beside the quiet count. `leading` and `trailing` are what else sits in
    /// the header (the done mark, the fold chevron). A longer label ends in an ellipsis with the whole label as its tooltip.
    static func stageLabelRoom(cardWidth: CGFloat, count: String, leading: CGFloat = 0, trailing: CGFloat = 0, face: TypeFace) -> CGFloat {
        max(0, cardWidth - FlowSizes.inset * 2 - leading - trailing - width(count, style: .note, weight: .semibold, face: face) - Space.s)
    }

    /// Whether a stage's label shows whole in its header.
    static func stageLabelFits(_ label: String, room: CGFloat, face: TypeFace) -> Bool {
        width(label, style: .body, weight: .semibold, face: face) <= room
    }

    /// A step or outside card's height at a width. `label` is the name on a single step's card (a line above its title); `editing`
    /// keeps that line's room while one is being typed.
    static func height(_ card: FlowLayout.Card, in layout: FlowLayout, width: CGFloat, face: TypeFace, label: String? = nil,
                       editing: Bool = false) -> CGFloat {
        if let outside = card.outside {
            let words = width - FlowSizes.inset * 2 - FlowSizes.marker - FlowSizes.markerGap
            let titleLines = lines(FlowWords.display(outside.title), style: .note, width: words, limit: 2, face: face)
            let note = CGFloat(titleLines) * FlowSizes.line(.note, face) + CGFloat(titleLines - 1) * TypeStyle.note.lineSpacing
            // The second line names its project, or says it is in none.
            let project = FlowSizes.line(.note, face)
            return FlowSizes.metrics(face).portOffset - FlowSizes.line(.note, face) / 2 + note + project + FlowSizes.inset
        }
        guard let id = card.stepIDs.first, let node = layout.node(id) else { return FlowSizes.inset * 2 + FlowSizes.line(.body, face) }
        let n = lines(FlowWords.display(node.step.title), style: .body, weight: node.isGoal ? .semibold : .regular,
                      width: titleWidth(node, cardWidth: width, face: face), limit: FlowSizes.titleLines, face: face)
        var h = FlowSizes.inset * 2 + CGFloat(n) * FlowSizes.line(.body, face) + CGFloat(n - 1) * FlowSizes.bodyLeading
        if node.state == .doingNow || node.id < 0 { h += Space.xs + FlowSizes.line(.note, face) }
        if label != nil || editing { h += labelRoom(face: face) }
        return h
    }
}

// MARK: - Geometry memoization and scroll isolation

/// Small LRU cache for `FlowGeometry` so scroll, popover, and drop-target updates never recompute CoreText card heights or wire routing.
@MainActor
final class FlowGeometryCache {
    struct Key: Equatable {
        var availableWidth: CGFloat
        var axis: FlowAxis
        var editingLabelCardID: String?
        var face: TypeFace
        var openStages: Set<String>
        var labels: [Int: String]
        var layout: FlowLayout
    }

    private struct Entry {
        var key: Key
        var geometry: FlowGeometry
    }

    private let capacity: Int
    private var entries: [Entry] = []
    private(set) var computeCount = 0

    init(capacity: Int = 8) {
        self.capacity = max(1, capacity)
    }

    func geometry(for key: Key, build: () -> FlowGeometry) -> FlowGeometry {
        if let index = entries.firstIndex(where: { $0.key == key }) {
            if index != 0 {
                let hit = entries.remove(at: index)
                entries.insert(hit, at: 0)
            }
            return entries[0].geometry
        }
        computeCount += 1
        let geometry = build()
        entries.insert(Entry(key: key, geometry: geometry), at: 0)
        if entries.count > capacity {
            entries.removeLast(entries.count - capacity)
        }
        return geometry
    }
}

/// Holds horizontal scroll offset in an isolated observable so only Ideas offset and open popover placement track it.
@MainActor
@Observable
private final class ScrollOffsetHolder {
    var x: CGFloat = 0
}

// MARK: - The view

/// The Tree view of the open project. It draws its own header line and nothing of the toolbar: the title, the view switch and
/// Add step belong to the screen around it.
struct ProjectTreeView: View {
    var model: ProjectsModel
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var addingIdea = false
    /// Where the flow is scrolled, and the project it was last opened on (it opens scrolled to its focus once).
    @State private var position = ScrollPosition()
    @State private var openedProject: Int?
    /// Isolated horizontal scroll offset so scrolling never invalidates the flow canvas, cards, wires or ports.
    @State private var scrollOffset = ScrollOffsetHolder()
    @State private var geometryCache = FlowGeometryCache()

    var body: some View {
        Group {
            if case .unavailable(let why) = model.status {
                notice(why)
            } else if let project = model.selectedProject {
                if let layout = model.layout, model.detail != nil {
                    tree(layout, project: project)
                } else {
                    notice("Getting \(project.name)", busy: true)
                }
            } else if model.status == .ready, model.projects.isEmpty {
                // The first time: nothing to pick yet, so the way in is right here, in a narrow window too where the column is hidden.
                EmptyState(title: "No projects yet.", detail: "A project is a goal with steps, and what each step waits on. Make one and its flow grows here.",
                           action: EmptyState.Action(title: Verb.newProject) { model.openSheet(.new) })
                    .padding(.horizontal, FlowSizes.margin)
                    .padding(.top, Space.xl)
            } else {
                notice(model.status == .idle ? "Getting your projects" : "Pick a project, or make a new one.", busy: model.status == .idle)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Project flow")
    }

    private func notice(_ words: String, busy: Bool = false) -> some View {
        EmptyState(title: words, busy: busy)
            .padding(.horizontal, FlowSizes.margin)
            .padding(.top, Space.xl)
    }

    // MARK: Header and preview

    private func tree(_ real: FlowLayout, project: ProjectSummary) -> some View {
        let shown = model.previewLayout ?? real
        return VStack(alignment: .leading, spacing: 0) {
            if !shown.isEmpty {
                headerLine(shown)
                if let proposal = model.proposal { previewCard(proposal) }
            }
            GeometryReader { geo in
                let width = geo.size.width
                let axis = model.direction
                let face = ink.face
                let openStages = model.openStages
                let labels = model.labels
                let editingLabelCardID = model.editingLabelCardID
                let key = FlowGeometryCache.Key(availableWidth: width, axis: axis, editingLabelCardID: editingLabelCardID,
                                                face: face, openStages: openStages, labels: labels, layout: shown)
                let geometry = geometryCache.geometry(for: key) {
                    FlowGeometry(layout: shown, availableWidth: width, axis: axis, metrics: FlowSizes.metrics(face),
                                 openStages: openStages) { card, cardWidth in
                        FlowMeasure.height(card, in: shown, width: cardWidth, face: face, label: model.label(for: card),
                                           editing: editingLabelCardID == card.id)
                    }
                }
                if isSnapshot {
                    scene(shown, geometry: geometry, project: project, visibleHeight: geo.size.height, viewport: width)
                        .frame(maxHeight: .infinity, alignment: .top).clipped()
                } else {
                    ScrollViewReader { proxy in
                        ScrollView([.horizontal, .vertical]) {
                            // A flow smaller than the sheet sits at its top leading corner, not in its middle.
                            scene(shown, geometry: geometry, project: project, visibleHeight: geo.size.height, viewport: width)
                                .frame(minWidth: width, minHeight: geo.size.height, alignment: .topLeading)
                        }
                        .scrollPosition($position)
                        // It opens scrolled just far enough that the step in progress (or the first that can start) is in view:
                        // once per project, as soon as the scroll view knows how wide the flow is.
                        .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.x }) { _, x in
                            let clamped = max(0, x)
                            if scrollOffset.x != clamped { scrollOffset.x = clamped }
                        }
                        .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentSize.width }) { _, contentWidth in
                            guard openedProject != project.id, contentWidth >= geometry.size.width - 1 else { return }
                            openedProject = project.id
                            let target = Self.focusCard(shown).flatMap { geometry.frame($0) }
                            let to = Self.openOffset(target, geometry: geometry, viewport: geo.size)
                            if to != .zero { position.scrollTo(point: to) }
                        }
                        // Turned the other way, the flow keeps the open step (or the step in progress) in view.
                        .onChange(of: model.direction) { _, _ in
                            let keep = model.openStepID.flatMap { Self.stepRect($0, in: shown, geometry: geometry, openStages: model.openStages) }
                                ?? Self.focusCard(shown).flatMap { geometry.frame($0) }
                            let to = Self.openOffset(keep, geometry: geometry, viewport: geo.size)
                            withAnimation(Moves.spring(reduce: reduceMotion)) { position.scrollTo(point: to) }
                        }
                        .scrollBounceBehavior(.basedOnSize)
                        // A card opened off to the side or low on a big flow is brought into view whole.
                        .onChange(of: model.openStepID) { _, id in
                            guard id != nil else { return }
                            Task { @MainActor in withAnimation(Moves.spring(reduce: reduceMotion)) { proxy.scrollTo(Self.cardID) } }
                        }
                    }
                    .id(project.id)
                    .onChange(of: project.id) { _, _ in scrollOffset.x = 0 }
                }
            }
        }
    }

    /// "Goal: Pick up a cup · 3 of 10 done · 2 more can start", with Sort with AI at the trailing end. With the doing-now card
    /// raised and the can-start marks in accent, this line is where you are: there is no line across the flow.
    private func headerLine(_ layout: FlowLayout) -> some View {
        let total = layout.nodes.count
        let open = layout.nodes.filter { $0.state != .done }.count
        let doing = layout.nodes.contains { $0.state == .doingNow }
        let canStart = layout.canStartCount
        return HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                if let goal = layout.goal {
                    HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                        Text("Goal:").type(.note).foregroundStyle(ink.secondary)
                        Text(goal.step.title).type(.note, .semibold).foregroundStyle(ink.primary).lineLimit(1).truncationMode(.tail)
                    }
                    .layoutPriority(-1)
                    separator
                }
                // Nothing done is not news: then the line says how many steps there are.
                Text(open == 0 ? "All \(total) done" : layout.doneCount == 0 ? "\(total) steps" : "\(layout.doneCount) of \(total) done")
                    .type(.note).foregroundStyle(ink.secondary).lineLimit(1).fixedSize()
                if canStart > 0 {
                    separator
                    Text("\(canStart) \(doing ? "more " : "")can start").type(.note).foregroundStyle(ink.secondary).lineLimit(1).fixedSize()
                }
            }
            Spacer(minLength: Space.m)
            Segmented(selection: model.direction,
                      options: FlowAxis.allCases.map { .init(value: $0, title: $0.commandLabel, help: $0.help, icon: $0.glyph) },
                      label: "Tree direction") { axis in model.setDirection(axis) }
            if model.canPlan, model.proposal == nil, open >= 2 {
                TextButton(title: model.aiBusy ? Verb.sorting : Verb.sortWithAI, tone: .accent, busy: model.aiBusy,
                           help: "Ask for a better order. Nothing changes until you apply it.") {
                    model.sortWithAI()
                }
            }
        }
        .padding(.horizontal, FlowSizes.margin)
        .padding(.top, Space.xs)
        .frame(minHeight: Height.compact)
    }

    private var separator: some View { Dot(color: ink.secondary, size: 3).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 4 } }

    /// The model's reason and what it changes, with Apply and Cancel. The flow below is the proposal laid over the project.
    private func previewCard(_ proposal: PlanProposal) -> some View {
        InfoCard {
            VStack(alignment: .leading, spacing: Space.s) {
                Text(proposal.reason.isEmpty ? "Here is the order I would suggest." : proposal.reason)
                    .type(.note).foregroundStyle(ink.primary).fixedSize(horizontal: false, vertical: true)
                Text(Self.changes(proposal)).type(.note).foregroundStyle(ink.secondary).fixedSize(horizontal: false, vertical: true)
                Flow(spacing: Space.s, lineSpacing: Space.s) {
                    MailButton(title: Verb.apply, size: .compact, help: "Apply this order") { model.applyProposal() }
                    TextButton(title: Verb.cancel, tone: .quiet, help: Verb.help(Verb.cancel, key: "Esc")) { model.cancelProposal() }
                }
            }
        }
        .padding(.horizontal, FlowSizes.margin)
        .padding(.top, Space.s)
        .transition(Moves.view(reduce: reduceMotion))
    }

    /// "2 new links, 1 taken away, 1 new step. Blue lines are new; faded ones go."
    static func changes(_ proposal: PlanProposal) -> String {
        func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many)" }
        var parts: [String] = []
        if !proposal.add.isEmpty { parts.append(count(proposal.add.count, "new link", "new links")) }
        if !proposal.remove.isEmpty { parts.append(count(proposal.remove.count, "link taken away", "links taken away")) }
        if !proposal.newSteps.isEmpty { parts.append(count(proposal.newSteps.count, "new step", "new steps")) }
        guard !parts.isEmpty else { return "Only the order changes." }
        return parts.joined(separator: ", ") + ". Blue lines are new; faded ones go."
    }

    // MARK: The scene

    /// The open card's scroll id.
    static let cardID = "open-step-card"

    /// The card the flow opens on: the step in progress, else the first that can start.
    static func focusCard(_ layout: FlowLayout) -> String? {
        let order = layout.readingOrder
        let pick = order.first { layout.node($0)?.state == .doingNow } ?? order.first { layout.node($0)?.state == .canStart }
        return pick.flatMap { layout.node($0)?.cardID }
    }

    /// How far the flow is scrolled to show `target` whole: nothing when it is on the first screen. Across a flow that runs
    /// across, to the first column that shows it whole, so no card is cut at the leading edge; across a flow that runs down,
    /// with the card in the middle. Down, to the start of its row (or just above the card).
    static func openOffset(_ target: CGRect?, geometry: FlowGeometry, viewport: CGSize) -> CGPoint {
        guard let target else { return .zero }
        let margin = FlowSizes.margin
        var x: CGFloat = 0, y: CGFloat = 0
        let spare = geometry.size.width - viewport.width
        if spare > 0, target.maxX + margin > viewport.width {
            let need = target.maxX + margin - viewport.width
            if geometry.axis == .horizontal {
                x = min(spare, geometry.levelStart.map { $0 - margin }.first { $0 >= need } ?? need)
            } else {
                x = min(spare, max(need, target.midX - viewport.width / 2))
            }
        }
        if target.maxY + margin > viewport.height {
            let row = geometry.axis == .vertical ? geometry.levelStart.last { $0 <= target.minY + 0.5 } ?? target.minY : target.minY
            y = max(0, row - margin)
        }
        return CGPoint(x: x, y: y)
    }

    private func scene(_ shown: FlowLayout, geometry: FlowGeometry, project: ProjectSummary, visibleHeight: CGFloat, viewport: CGFloat) -> some View {
        // A still shows only the sheet's height; a scrolling flow has room under it, and scrolls the card into view.
        let height = max(geometry.size.height, Height.regular * 3)
        let visibleBottom = isSnapshot ? visibleHeight : max(visibleHeight, height + FlowSizes.bottomRoom)
        let previewing = model.proposal != nil
        return VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topLeading) {
                Color.clear.contentShape(Rectangle()).onTapGesture { model.closeStep(); model.cancelAddAfter() }
                if shown.isEmpty {
                    emptyTree(project)
                } else {
                    if !previewing && !isSnapshot || model.dropTarget == .top {
                        StartDrop(model: model, geometry: geometry, height: height)
                    }
                    // Wires can't move with the cards, so they fade from one way to the other.
                    WiresView(layout: shown, geometry: geometry, adds: model.proposedAdds)
                        .id(geometry.axis)
                        .transition(.opacity)
                    ForEach(shown.cards) { card in
                        cardView(card, in: shown, geometry: geometry, previewing: previewing)
                    }
                    PortsView(layout: shown, geometry: geometry)
                        .id(geometry.axis)
                        .transition(.opacity)
                    if !previewing, let id = model.addingAfterID, let rect = Self.stepRect(id, in: shown, geometry: geometry, openStages: model.openStages) {
                        let w = PlusLine.width
                        PlusLine(model: model, after: shown.node(id)?.step.title ?? "", width: w)
                            // Beside the step across, under it down: where its new step will go.
                            .offset(x: geometry.axis == .horizontal ? min(rect.maxX + Space.l, geometry.size.width - w - Space.s)
                                        : min(rect.minX, geometry.size.width - w - Space.s),
                                    y: geometry.axis == .horizontal ? rect.minY : rect.maxY + Space.l)
                            .transition(Moves.view(reduce: reduceMotion))
                            .zIndex(3)
                    }
                    OpenStepPopoverOverlay(model: model, shown: shown, geometry: geometry, viewport: viewport,
                                           visibleBottom: visibleBottom, scrollOffset: scrollOffset, previewing: previewing)
                        .zIndex(4)
                }
            }
            .frame(width: geometry.size.width, height: shown.isEmpty ? Height.regular * 3 : height, alignment: .topLeading)
            .animation(Moves.spring(reduce: reduceMotion), value: model.openStepID)
            .animation(Moves.spring(reduce: reduceMotion), value: model.datePickerStepID)
            // Turned the other way, the cards move to their new places.
            .animation(Moves.spring(reduce: reduceMotion), value: geometry.axis)
            .environment(\.flowAxis, geometry.axis)
            .animation(Moves.animation(reduce: reduceMotion), value: model.addingAfterID)
            // The card opens past the flow's last row; the Ideas below must not draw over it.
            .zIndex(1)
            // The Ideas are not part of the flow: they keep to the sheet's width and do not scroll across with it.
            PinnedOffsetView(scrollOffset: scrollOffset, maxOffset: max(0, geometry.size.width - viewport), isSnapshot: isSnapshot,
                             content: ideas(width: min(geometry.size.width, viewport)))
        }
        .padding(.bottom, FlowSizes.bottomRoom)
    }

    /// Where a step's card may open: the part of the flow on screen across, so it never opens out of sight on a wide flow;
    /// the whole flow when the screen's part is too narrow for it.
    static func cardBounds(geometry: FlowGeometry, viewport: CGFloat, scrollX: CGFloat, height: CGFloat) -> CGRect {
        let all = CGRect(x: Space.s, y: 0, width: geometry.size.width - Space.s * 2, height: height)
        let seen = CGRect(x: scrollX + Space.s, y: 0, width: min(viewport, geometry.size.width - scrollX) - Space.s * 2, height: height)
        return seen.width >= ProjectStepCard.width + Space.l ? seen.intersection(all) : all
    }

    /// The rect a step takes: its own card, or its row in a stage.
    static func stepRect(_ id: Int, in layout: FlowLayout, geometry: FlowGeometry, openStages: Set<String>) -> CGRect? {
        guard let node = layout.node(id), let card = layout.card(node.cardID), let frame = geometry.frame(card.id) else { return nil }
        guard card.kind == .stage else { return frame }
        let m = geometry.metrics
        let shape = StageShape.of(card, open: openStages.contains(card.id), metrics: m)
        guard let index = shape.rows.firstIndex(of: id) else { return frame }
        return CGRect(x: frame.minX, y: frame.minY + StageShape.rowTop(index, m), width: frame.width, height: m.stageRow)
    }

    @ViewBuilder
    private func cardView(_ card: FlowLayout.Card, in layout: FlowLayout, geometry: FlowGeometry, previewing: Bool) -> some View {
        if let frame = geometry.frame(card.id) {
            Group {
                switch card.kind {
                case .step:
                    if let id = card.stepIDs.first, let node = layout.node(id) {
                        StepCardView(model: model, node: node, size: frame.size, selected: !previewing && model.openStepID == id, previewing: previewing)
                    }
                case .stage:
                    StageCardView(model: model, card: card, layout: layout, size: frame.size, metrics: geometry.metrics, previewing: previewing,
                                  open: Binding(get: { model.openStages.contains(card.id) },
                                                set: { on in if on { model.openStages.insert(card.id) } else { model.openStages.remove(card.id) } }))
                case .outside:
                    if let outside = card.outside { OutsideCardView(outside: outside, size: frame.size) }
                }
            }
            .offset(x: frame.minX, y: frame.minY)
            // A card's drop hint and plus reach past its edge: over the wires and cards around it, never under them.
            .zIndex(card.stepIDs.contains { model.dropTarget == .step($0) || model.addingAfterID == $0 } ? 2 : 1)
        }
    }

    private func emptyTree(_ project: ProjectSummary) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            EmptyState(title: "No steps in \(project.name) yet", detail: "Add the first one and the flow starts to grow.")
            AddLine(placeholder: "First step") { model.addStep($0, project: project.id) }
        }
        .padding(.horizontal, FlowSizes.margin)
        .padding(.top, Space.xl)
        .frame(width: 420, alignment: .leading)
    }

    // MARK: Ideas

    private func ideas(width: CGFloat) -> some View {
        let list = model.ideas
        return VStack(alignment: .leading, spacing: 0) {
            // A hairline across the flow's width closes it off from what is not on it yet.
            Rectangle().fill(ink.rule).frame(height: ink.hairline).padding(.top, Space.m)
            SectionHeader(title: "Ideas", count: list.isEmpty ? nil : list.count) {
                if !list.isEmpty {
                    Text("Drag one onto a step to put it on the flow").type(.note).foregroundStyle(ink.secondary).lineLimit(1)
                }
            }
            Flow(spacing: Space.xl, lineSpacing: Space.xs) {
                ForEach(list) { idea in IdeaChip(model: model, idea: idea) }
                if model.selectedProject != nil {
                    Chip(kind: .add, title: "Idea", label: "Add an idea") { addingIdea.toggle() }
                        .help("Something to think about later, off the flow")
                }
            }
            if addingIdea, let project = model.selectedProject {
                AddLine(placeholder: "An idea, not a step yet", keepsOpen: true, onCancel: { addingIdea = false }) {
                    model.addStep($0, project: project.id, idea: true)
                }
                .padding(.top, Space.s)
                .frame(maxWidth: 420, alignment: .leading)
            }
        }
        .padding(.horizontal, FlowSizes.margin)
        .frame(width: width, alignment: .leading)
    }
}

/// Keeps the Ideas section pinned to the sheet's leading edge while horizontal scrolling updates only this view's offset.
private struct PinnedOffsetView<Content: View>: View {
    var scrollOffset: ScrollOffsetHolder
    var maxOffset: CGFloat
    var isSnapshot: Bool
    var content: Content

    var body: some View {
        content
            .offset(x: isSnapshot ? 0 : min(scrollOffset.x, maxOffset))
    }
}

/// Renders the open step card and optional date picker in an isolated child view so scroll offset and popover height changes
/// never invalidate the flow canvas, cards, wires or ports.
private struct OpenStepPopoverOverlay: View {
    var model: ProjectsModel
    var shown: FlowLayout
    var geometry: FlowGeometry
    var viewport: CGFloat
    var visibleBottom: CGFloat
    var scrollOffset: ScrollOffsetHolder
    var previewing: Bool
    @Environment(\.isSnapshot) private var isSnapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The open card's height as last drawn, so it can be placed to end above the sheet's edge.
    @State private var cardHeight: CGFloat = 260
    /// The date card's height as last drawn, to place it beside the step card.
    @State private var dateHeight: CGFloat = 420

    var body: some View {
        ZStack(alignment: .topLeading) {
            if !previewing, let id = model.openStepID, let node = shown.node(id), let step = model.step(id), id > 0,
               let rect = ProjectTreeView.stepRect(id, in: shown, geometry: geometry, openStages: model.openStages) {
                let doing = shown.nodes.filter { $0.state == .doingNow && $0.cardID != node.cardID }.compactMap { geometry.frame($0.cardID) }
                let others = shown.cards.filter { $0.id != node.cardID }.compactMap { geometry.frame($0.id) }
                let size = CGSize(width: ProjectStepCard.width, height: cardHeight)
                let bounds = ProjectTreeView.cardBounds(geometry: geometry, viewport: viewport,
                                                        scrollX: isSnapshot ? 0 : scrollOffset.x, height: visibleBottom)
                let origin = FlowGeometry.popoverOrigin(beside: rect, size: size, bounds: bounds,
                                                        bottom: visibleBottom, keepClear: doing, others: others)
                let stepEdge: PopoverPlacement.Edge = origin.x >= rect.maxX ? .trailing : (origin.x + size.width <= rect.minX ? .leading : (origin.y >= rect.maxY ? .below : .above))
                ProjectStepCard(model: model, step: step, waitingOn: node.waitingText)
                    .id(id)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { newHeight in
                        if abs(newHeight - cardHeight) > 0.5 { cardHeight = newHeight }
                    }
                    .offset(x: origin.x, y: origin.y)
                    .animation(Moves.snappy(reduce: reduceMotion), value: origin)
                    .transition(Moves.popover(reduce: reduceMotion, from: stepEdge))
                    .zIndex(4)
                if model.datePickerStepID == id {
                    let target = CGRect(origin: origin, size: size).union(rect)
                    let pick = CGSize(width: StepDateCard.width, height: dateHeight)
                    let at = FlowGeometry.popoverOrigin(beside: target, size: pick, bounds: bounds,
                                                        bottom: visibleBottom, keepClear: doing, others: others)
                    let dateEdge: PopoverPlacement.Edge = at.x >= target.maxX ? .trailing : (at.x + pick.width <= target.minX ? .leading : (at.y >= target.maxY ? .below : .above))
                    StepDateCard(model: model, step: step)
                        .id(id)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { newHeight in
                            if abs(newHeight - dateHeight) > 0.5 { dateHeight = newHeight }
                        }
                        .offset(x: at.x, y: at.y)
                        .animation(Moves.snappy(reduce: reduceMotion), value: at)
                        .transition(Moves.popover(reduce: reduceMotion, from: dateEdge))
                        .zIndex(5)
                }
                // Where the card is, laid out for real (an offset is not), so the scroll view can bring it into view.
                Color.clear.frame(width: ProjectStepCard.width, height: cardHeight)
                    .padding(.leading, origin.x).padding(.top, origin.y)
                    .allowsHitTesting(false).accessibilityHidden(true)
                    .id(ProjectTreeView.cardID)
            }
        }
        .animation(Moves.spring(reduce: reduceMotion), value: model.openStepID)
        .animation(Moves.spring(reduce: reduceMotion), value: model.datePickerStepID)
    }
}

// MARK: - Wires and ports

/// Every wire as a right-angled line with soft elbows: grey, green once the card it leaves is done, a proposal's new links in
/// accent and the links it takes away faded. Wires that share a bus share their line; each colour is stroked as one path so a
/// shared piece never darkens. Done wires go under the rest, so a join that still waits reads mostly grey.
private struct WiresView: View {
    var layout: FlowLayout
    var geometry: FlowGeometry
    var adds: Set<StepLink>
    @Environment(\.ink) private var ink

    static let elbow: CGFloat = Space.s
    static let line: CGFloat = Stroke.focus + Stroke.outline / 4

    var body: some View {
        let isNew: (FlowGeometry.Wire) -> Bool = { $0.link.steps.contains { adds.contains($0) } }
        let ghosts = geometry.wires.filter(\.link.isGhost)
        let added = geometry.wires.filter { !$0.link.isGhost && isNew($0) }
        let plain = geometry.wires.filter { !$0.link.isGhost && !isNew($0) }
        Canvas { context, _ in
            let style = StrokeStyle(lineWidth: ink.style.loud == nil ? Self.line : 3, lineCap: .round, lineJoin: .round)
            func path(_ wires: [FlowGeometry.Wire]) -> Path {
                var p = Path()
                for w in wires { p.addPath(Self.path(w.points)) }
                return p
            }
            context.stroke(path(ghosts), with: .color(ink.secondary.opacity(Opacity.disabled / 2)), style: style)
            context.stroke(path(plain.filter(\.link.done)), with: .color(ink.doneMark), style: style)
            let waiting = path(plain.filter { !$0.link.done })
            context.stroke(waiting, with: .color(ink.style.loud == nil ? ink.secondary.opacity(0.42) : ink.primary), style: style)
            context.stroke(path(added), with: .color(ink.accent), style: style)
        }
        .frame(width: geometry.size.width, height: geometry.size.height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// A polyline with each corner rounded by up to `elbow`, never more than half of either piece it joins.
    static func path(_ points: [CGPoint]) -> Path {
        var p = Path()
        guard let first = points.first else { return p }
        p.move(to: first)
        for i in points.indices.dropFirst().dropLast() {
            let a = points[i - 1], b = points[i], c = points[i + 1]
            let r = min(elbow, hypot(b.x - a.x, b.y - a.y) / 2, hypot(c.x - b.x, c.y - b.y) / 2)
            p.addArc(tangent1End: b, tangent2End: c, radius: r)
        }
        if let last = points.last { p.addLine(to: last) }
        return p
    }
}

/// The ports: a small dot half over a card's leading edge where something links into it, and its trailing edge where something
/// waits on it. Green once that side is satisfied (everything before it done; the card itself done).
private struct PortsView: View {
    var layout: FlowLayout
    var geometry: FlowGeometry
    @Environment(\.ink) private var ink

    var body: some View {
        Canvas { context, _ in
            let d = FlowSizes.port
            func dot(_ at: CGPoint?, _ satisfied: Bool) {
                guard let at else { return }
                let rect = CGRect(x: at.x - d / 2, y: at.y - d / 2, width: d, height: d)
                context.fill(Path(ellipseIn: rect), with: .color(ink.raised))
                context.fill(Path(ellipseIn: rect), with: .color(satisfied ? ink.doneMark : ink.secondary.opacity(0.42)))
            }
            for card in layout.cards {
                if card.hasInput { dot(geometry.inPort(card.id), card.inputDone) }
                if card.hasOutput { dot(geometry.outPort(card.id), card.isDone) }
            }
        }
        .frame(width: geometry.size.width, height: geometry.size.height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The flow's first column, outside any card: a step dropped here waits on nothing in the project. It takes only drops; clicks
/// go through to the sheet. While a step is dragged over it, it tints and says so at its top.
private struct StartDrop: View {
    var model: ProjectsModel
    var geometry: FlowGeometry
    var height: CGFloat
    @Environment(\.ink) private var ink

    var body: some View {
        let on = model.dropTarget == .top && model.dropVerdict(on: .top)?.isAllowed == true
        // The first level and the room before it: a column across, a row band down.
        let reach = (geometry.levelEnd.first ?? FlowSizes.margin) + geometry.metrics.columnGap / 2 - Space.s
        let width = geometry.axis == .horizontal ? reach : geometry.size.width - Space.s
        let tall = geometry.axis == .horizontal ? height - Space.s : reach
        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: ink.radius.card, style: .continuous)
                .fill(on ? ink.accent.opacity(StepFace.selectedTint) : .clear)
            if on {
                Text("Drop to wait on nothing").type(.note, .semibold).foregroundStyle(ink.accentText)
                    .padding(.horizontal, Space.s)
                    .frame(height: Height.compact - Space.s)
                    .elevation(.floating, radius: ink.radius.compact)
                    .padding(.top, Space.s)
            }
        }
        .frame(width: width - Space.s, height: tall - Space.s)
        .contentShape(Rectangle())
        .onDrop(of: [.plainText], isTargeted: Binding(get: { model.dropTarget == .top }, set: { model.target(.top, $0) })) { providers in
            guard model.dropVerdict(on: .top)?.isAllowed == true else { return false }
            return model.receive(providers) { _ in model.dropOnTop() }
        }
        .offset(x: Space.s, y: Space.s)
        .accessibilityHidden(true)
    }
}

// MARK: - Cards

/// The card's look: the raised fill, a hairline rim, the lightest elevation; the step in progress one level up.
private struct CardSurface: ViewModifier {
    var raised: Bool
    var quiet = false
    @Environment(\.ink) private var ink

    func body(content: Content) -> some View {
        content.elevation(quiet ? .flat : raised ? .floating : .object, radius: ink.radius.card)
    }
}

/// One step on its own card: its mark, its title (two lines at most), "Doing now" under it while in progress, and the due day
/// (and the goal's flag) at the trailing end.
private struct StepCardView: View {
    var model: ProjectsModel
    var node: FlowLayout.Node
    var size: CGSize
    var selected: Bool
    var previewing: Bool
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ink.radius.card, style: .continuous)
        StepFace(model: model, node: node, size: size, radius: ink.radius.card, selected: selected, previewing: previewing, compact: false)
            .background {
                // The card is drawn under the face, so the face's tint and the pulse sit on it.
                shape.fill(Color.clear).modifier(CardSurface(raised: node.state == .doingNow))
            }
            .overlay {
                if node.state == .doingNow && !isSnapshot && !reduceMotion { PulseEdge(shape: shape) }
            }
    }
}

/// Two or more steps that share every link, on one card: a header (its label, when it has one, then "2 of 5 done"), a row per
/// step, and past four rows the first three with "2 more · Show all". A stage that is all done folds to its header until it is
/// opened; the label is its own click (it renames), so folding and naming never fight.
private struct StageCardView: View {
    var model: ProjectsModel
    var card: FlowLayout.Card
    var layout: FlowLayout
    var size: CGSize
    var metrics: FlowMetrics
    var previewing: Bool
    @Binding var open: Bool
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var headerHover = false
    @FocusState private var nameFocused: Bool

    var body: some View {
        let shape = StageShape.of(card, open: open, metrics: metrics)
        let nodes = card.stepIDs.compactMap { layout.node($0) }
        let done = nodes.count(where: { $0.state == .done })
        let raised = nodes.contains { $0.state == .doingNow }
        VStack(alignment: .leading, spacing: 0) {
            header(shape: shape, done: done, total: nodes.count)
                .padding(.top, metrics.stageTop)
            ForEach(shape.rows, id: \.self) { id in
                if let node = layout.node(id) {
                    StepFace(model: model, node: node, size: CGSize(width: size.width, height: metrics.stageRow), radius: ink.radius.control,
                             selected: !previewing && model.openStepID == id, previewing: previewing, compact: true)
                        .padding(.horizontal, Space.xs)
                        .frame(width: size.width)
                }
            }
            if let toggle = shape.toggle {
                HStack(spacing: Space.xs) {
                    if case .more(let n) = toggle {
                        Text("\(n) more").type(.note).foregroundStyle(ink.secondary)
                        Dot(color: ink.secondary, size: 3)
                    }
                    TextButton(title: toggle == .fewer ? "Show fewer" : "Show all", tone: .accent,
                               help: toggle == .fewer ? "Show only the first steps" : "Show every step in this stage") {
                        withAnimation(Moves.animation(reduce: reduceMotion)) { open.toggle() }
                    }
                }
                .padding(.leading, FlowSizes.inset + FlowSizes.marker + FlowSizes.markerGap)
                .frame(height: metrics.stageRow, alignment: .leading)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .modifier(CardSurface(raised: raised))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(model.label(for: card).map { "\($0), stage of \(nodes.count) steps" } ?? "Stage of \(nodes.count) steps")
    }

    private var editing: Bool { model.editingLabelCardID == card.id }

    /// The header line, one line tall whatever it holds: [done mark] label (or "Name this stage" on hover) · count · [chevron].
    @ViewBuilder
    private func header(shape: StageShape, done: Int, total: Int) -> some View {
        let folds = shape.folded || card.isDone
        let label = model.label(for: card)
        let count = FlowWords.stageHeader(done: done, of: total)
        let lead = card.isDone ? FlowSizes.marker + Space.s : 0
        let trail = shape.folded ? IconSize.inline + Space.s : 0
        let room = FlowMeasure.stageLabelRoom(cardWidth: size.width, count: count, leading: lead, trailing: trail, face: ink.face)
        ZStack(alignment: .leading) {
            if folds {
                // A done stage folds and opens from its header, anywhere but on the label.
                Button { withAnimation(Moves.animation(reduce: reduceMotion)) { open.toggle() } } label: {
                    Color.clear.frame(height: metrics.stageHeader).contentShape(Rectangle())
                }
                .buttonStyle(FaceStyle(radius: ink.radius.compact, scales: false))
                .help(shape.folded ? "Show the steps" : "Fold the steps")
                .accessibilityLabel("Stage, \(count)")
                .accessibilityHint(shape.folded ? "Shows its steps" : "Folds its steps")
            }
            HStack(spacing: Space.s) {
                if card.isDone {
                    MarkerFace(shape: ink.mark, state: .done, pulses: false).frame(width: FlowSizes.marker, height: FlowSizes.marker)
                        .allowsHitTesting(false)
                }
                if editing {
                    LabelEditor(initial: label ?? "", placeholder: "Name this stage", style: .body, weight: .semibold,
                                commit: { model.setLabel($0, for: card); model.editingLabelCardID = nil },
                                cancel: { model.editingLabelCardID = nil })
                        .frame(maxWidth: max(room, 80), alignment: .leading)
                } else if let label {
                    Button { model.editingLabelCardID = card.id } label: {
                        Text(label).type(.body, .semibold).foregroundStyle(ink.primary).lineLimit(1).truncationMode(.tail)
                            .padding(.horizontal, Edge.word)
                            .frame(height: metrics.stageHeader)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(FaceStyle(radius: ink.radius.compact, scales: false))
                    .padding(.horizontal, -Edge.word)
                    .frame(maxWidth: room, alignment: .leading)
                    .fixedSize(horizontal: true, vertical: false)
                    .help(FlowMeasure.stageLabelFits(label, room: room, face: ink.face) ? "Rename the label" : label)
                    .accessibilityLabel("Label: \(label). Rename")
                    .disabled(previewing)
                }
                Text(count).type(.note, label == nil && !editing ? .semibold : .regular).foregroundStyle(ink.secondary).lineLimit(1).fixedSize()
                    .allowsHitTesting(false)
                if label == nil && !editing && !previewing {
                    nameButton
                }
                Spacer(minLength: 0)
                if shape.folded {
                    Image(systemName: "chevron.down").icon(IconSize.inline, .semibold).foregroundStyle(ink.secondary).allowsHitTesting(false)
                }
            }
            .padding(.horizontal, FlowSizes.inset)
        }
        .frame(height: metrics.stageHeader)
        .onHover { headerHover = $0 }
        .contextMenu {
            if !previewing && !isSnapshot {
                Button(label == nil ? "Name this stage…" : "Rename label…") { model.editingLabelCardID = card.id }
                if label != nil { Button("Remove label") { model.setLabel(nil, for: card) } }
            }
        }
    }

    /// "Name this stage", quiet beside the count: seen on hover or with the keyboard, always there for VoiceOver and the menu.
    private var nameButton: some View {
        let shown = headerHover || nameFocused
        return Button { model.editingLabelCardID = card.id } label: {
            Text("Name this stage").type(.note).foregroundStyle(ink.secondary).lineLimit(1).fixedSize()
                .padding(.horizontal, Edge.word).frame(height: metrics.stageHeader).contentShape(Rectangle())
        }
        .buttonStyle(FaceStyle(radius: ink.radius.compact, scales: false))
        .focused($nameFocused)
        .opacity(shown ? 1 : 0)
        .allowsHitTesting(shown)
        .animation(Moves.hover, value: shown)
        .help("Give this stage a name, like Visuals or Frontend")
        .accessibilityLabel("Name this stage")
    }
}

/// A task outside the project that a step here waits on: its title and its project, quieter than a step.
private struct OutsideCardView: View {
    var outside: FlowLayout.Outside
    var size: CGSize
    @Environment(\.ink) private var ink

    var body: some View {
        HStack(alignment: .top, spacing: FlowSizes.markerGap) {
            MarkerFace(shape: ink.mark, state: outside.done ? .done : .waiting, pulses: false)
                .frame(width: FlowSizes.marker, height: FlowSizes.marker)
                .padding(.top, (FlowSizes.line(.note, ink.face) - FlowSizes.marker) / 2)
            VStack(alignment: .leading, spacing: 0) {
                Text(FlowWords.display(outside.title)).type(.note).foregroundStyle(ink.primary).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text(outside.projectName ?? "Not in a project").type(.note).foregroundStyle(ink.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, FlowSizes.inset)
        .padding(.top, FlowSizes.metrics(ink.face).portOffset - FlowSizes.line(.note, ink.face) / 2)
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .elevation(.flat, radius: ink.radius.card, fill: ink.wash)
        .help(outside.projectName.map { "\(outside.title) · \($0)" } ?? outside.title)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Outside this project: \(outside.title)\(outside.projectName.map { ", in \($0)" } ?? "")")
        .accessibilityValue(outside.done ? StepState.done.word : StepState.waiting.word)
    }
}

/// One step's face, on its own card or as a stage's row. Click opens its card; a can-start step's mark starts it in one click;
/// right-click offers Start, Done and Not started. It can be dragged onto another step or project and takes a step or idea
/// dropped on it. On hover a plus at its trailing edge adds a step after it.
private struct StepFace: View {
    var model: ProjectsModel
    var node: FlowLayout.Node
    var size: CGSize
    var radius: CGFloat
    var selected: Bool
    var previewing: Bool
    /// A stage's row: one line, the meta beside it.
    var compact: Bool
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot
    @State private var hovering = false
    @State private var markerHover = false
    @State private var plusHover = false
    @FocusState private var plusFocused: Bool
    @Environment(\.flowAxis) private var flowAxis

    /// The opened step's accent tint: the prototype's selection, accent at 0.12.
    static let selectedTint = 0.12

    private var isNew: Bool { node.id < 0 }
    private var acts: Bool { !isNew && !previewing }
    private var verdict: StepMove.Verdict? {
        guard acts, model.dropTarget == .step(node.id) else { return nil }
        return model.dropVerdict(on: .step(node.id))
    }
    private var targetedBinding: Binding<Bool> {
        Binding(get: { model.dropTarget == .step(node.id) }, set: { model.target(.step(node.id), $0) })
    }
    /// A single card's name, a quiet note line above its title. A stage's rows show none: the stage carries it.
    private var label: String? { compact || isNew ? nil : model.labels[node.id] }
    private var editingLabel: Bool { !compact && !isNew && model.editingLabelCardID == node.cardID }
    private var hasLabelLine: Bool { label != nil || editingLabel }
    /// How far the mark and title sit below the card's top when a label line is above them.
    private var labelShift: CGFloat { hasLabelLine ? FlowMeasure.labelRoom(face: ink.face) : 0 }
    private var showsPlus: Bool { acts && (hovering || plusHover || selected || plusFocused || model.addingAfterID == node.id) }
    /// Where the first line's middle sits from the face's top, so the mark, the plus and the port line up.
    private var lineMiddle: CGFloat { compact ? size.height / 2 : FlowSizes.metrics(ink.face).portOffset }

    var body: some View {
        faceButton
            .overlay(alignment: .topLeading) { plus }
            .overlay(alignment: .topLeading) { labelHit }
            .overlay(alignment: .bottomLeading) { dropHint }
            .modifier(NamedAction(name: "Add a step after \(node.step.title)", on: acts) { model.beginAddAfter(node.id) })
            .modifier(NamedAction(name: model.label(ofStep: node.id) != nil ? "Rename label" : (compact ? "Name this stage" : "Add a label"), on: acts) {
                model.editingLabelCardID = node.cardID
            })
    }

    @ViewBuilder private var faceButton: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let drop = verdict?.isAllowed == true
        let button = Button {
            if !isNew { selected ? model.closeStep() : model.openStep(node.id) }
        } label: {
            face
                .frame(width: compact ? size.width - Space.xs * 2 : size.width, height: size.height, alignment: .topLeading)
                // A ruled style has no tints: the open card is a firm ink outline.
                .background(shape.fill(ink.style.cards == .ruled ? (hovering ? ink.hover : .clear)
                                       : (selected || drop ? ink.accent.opacity(Self.selectedTint) : (hovering ? ink.hover : .clear))))
                .overlay { if ink.style.cards == .ruled && selected && !drop { shape.strokeBorder(ink.primary, lineWidth: Stroke.outline) } }
                .overlay {
                    if isNew || drop { shape.strokeBorder(ink.accent, lineWidth: Stroke.focus) }
                }
                .contentShape(shape)
        }
        .buttonStyle(FaceStyle(radius: radius, scales: false))
        .onHover { hovering = $0 }
        .overlay(alignment: .topLeading) { startHit }
        .help(node.step.title)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(node.step.title)
        .accessibilityValue(isNew ? "New step, \(node.state.word)" : (label.map { "\($0). " } ?? "") + FlowWords.spoken(node))
        .accessibilityHint(isNew ? "" : "Opens its card")
        .modifier(StartAction(on: acts && node.state == .canStart) { model.start(node.id) })
        if isNew || isSnapshot {
            button
        } else {
            button
                .contextMenu { if acts { statusItems } }
                .onDrag {
                    model.beginDrag(.step(node.id))
                    return NSItemProvider(object: node.step.title as NSString)
                }
                .onDrop(of: [.plainText], isTargeted: targetedBinding) { providers in
                    // A refused drop writes nothing: the drag goes back where it came from.
                    guard model.dropVerdict(on: .step(node.id))?.isAllowed == true else {
                        if model.dragging != nil { model.endDrag() }
                        return false
                    }
                    return model.receive(providers) { _ in model.drop(onStep: node.id) }
                }
        }
    }

    private var face: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            if hasLabelLine {
                // The words only: a click on them is the button over them (a button can't sit inside the card's button).
                Text(editingLabel ? "" : (label ?? "")).type(.note).foregroundStyle(ink.secondary).lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: .infinity, minHeight: FlowSizes.line(.note, ink.face), alignment: .leading)
            }
            titleRow
        }
        .padding(.horizontal, compact ? FlowSizes.inset - Space.xs : FlowSizes.inset)
        .padding(.top, lineMiddle - FlowSizes.line(.body, ink.face) / 2)
    }

    private var titleRow: some View {
        HStack(alignment: .top, spacing: FlowSizes.markerGap) {
            StepMarker(state: node.state)
                .padding(.top, (FlowSizes.line(.body, ink.face) - FlowSizes.marker) / 2)
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(FlowWords.display(node.step.title))
                    .type(.body, node.isGoal ? .semibold : .regular)
                    .foregroundStyle(node.state == .done ? ink.secondary : ink.primary)
                    .lineLimit(compact ? 1 : FlowSizes.titleLines)
                    .truncationMode(.tail)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                if !compact, node.state == .doingNow || isNew {
                    Text(isNew ? "New step" : StepState.doingNow.word).type(.note, .semibold).foregroundStyle(ink.accentText).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            meta
        }
    }

    /// Over the label's words: a click edits it, and while it is typed the field is here.
    @ViewBuilder private var labelHit: some View {
        if hasLabelLine {
            let width = size.width - FlowSizes.inset * 2
            Group {
                if editingLabel {
                    LabelEditor(initial: label ?? "", placeholder: "Add a label", commit: { model.setLabel($0, forStep: node.id); model.editingLabelCardID = nil },
                                cancel: { model.editingLabelCardID = nil })
                } else if !isSnapshot {
                    Button { model.editingLabelCardID = node.cardID } label: { Color.clear.contentShape(Rectangle()) }
                        .buttonStyle(FaceStyle(radius: ink.radius.compact, scales: false))
                        .help("Rename the label")
                        .accessibilityLabel("Label: \(label ?? ""). Rename")
                }
            }
            .frame(width: width, height: FlowSizes.line(.note, ink.face), alignment: .leading)
            .offset(x: FlowSizes.inset, y: lineMiddle - FlowSizes.line(.body, ink.face) / 2)
        }
    }

    /// The quiet end of the line: "Doing now" in a stage's row, the due day, the goal's flag.
    @ViewBuilder private var meta: some View {
        let due = FlowWords.due(node.step.dueDate)
        if compact && node.state == .doingNow {
            Text(StepState.doingNow.word).type(.note, .semibold).foregroundStyle(ink.accentText).lineLimit(1).fixedSize()
                .frame(height: FlowSizes.line(.body, ink.face))
        } else if due != nil || node.isGoal {
            HStack(spacing: Space.xs) {
                if node.isGoal {
                    Image(systemName: "flag.fill").icon(IconSize.inline - 1, .semibold).foregroundStyle(ink.secondary)
                        .help("The goal").accessibilityHidden(true)
                }
                if let due { Text(due).type(.note).foregroundStyle(ink.secondary).lineLimit(1).fixedSize() }
            }
            .frame(height: FlowSizes.line(.body, ink.face))
        }
    }

    /// The plus by the output port: a new step after this one.
    @ViewBuilder private var plus: some View {
        if acts {
            let width = compact ? size.width - Space.xs * 2 : size.width
            Button { model.beginAddAfter(node.id) } label: {
                Image(systemName: "plus").icon(IconSize.inline, .bold).foregroundStyle(plusHover ? ink.accent : ink.secondary)
                    .frame(width: FlowSizes.plus, height: FlowSizes.plus)
                    .background(Circle().fill(ink.raised))
                    .overlay(Circle().strokeBorder(ink.rule, lineWidth: Stroke.edge(ink)))
                    .contentShape(Circle())
            }
            .buttonStyle(FaceStyle(radius: FlowSizes.plus / 2))
            .focused($plusFocused)
            .onHover { plusHover = $0 }
            .help("Add a step after this one")
            .accessibilityLabel("Add a step after \(node.step.title)")
            .opacity(showsPlus ? 1 : 0)
            .allowsHitTesting(showsPlus)
            .accessibilityHidden(!showsPlus)
            .animation(Moves.hover, value: showsPlus)
            // By the output port: the trailing edge across (a stage's rows keep it there), the bottom edge down.
            .offset(x: flowAxis == .vertical && !compact ? width / 2 - FlowSizes.plus / 2 : width + (compact ? Space.xs : 0) - FlowSizes.plus / 2,
                    y: flowAxis == .vertical && !compact ? size.height - FlowSizes.plus / 2 : lineMiddle - FlowSizes.plus / 2)
        }
    }

    /// Under a step something is dragged over: "After <this step>" where it would land, or why it can't.
    @ViewBuilder private var dropHint: some View {
        if let verdict {
            Text(verdict.refusal?.words ?? "After \(FlowWords.hint(node.step.title))")
                .type(.note, .semibold)
                .foregroundStyle(verdict.isAllowed ? ink.accentText : ink.secondary)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, Space.s)
                .frame(height: Height.compact - Space.s)
                .elevation(.floating, radius: ink.radius.compact)
                .padding(.leading, FlowSizes.inset)
                // Just under the card, in the gap before the next one, so it covers neither.
                .offset(y: Height.compact - Space.xs)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    /// A can-start step's mark is its Start: one click and it is Doing now. 28 square round the 16 mark, the smallest hit.
    @ViewBuilder private var startHit: some View {
        if acts && node.state == .canStart && !isSnapshot {
            let hit = Height.compact
            Button { model.start(node.id) } label: {
                Circle().fill(markerHover ? ink.accent.opacity(0.18) : .clear)
                    .frame(width: FlowSizes.marker, height: FlowSizes.marker)
                    .frame(width: hit, height: hit)
                    .contentShape(Rectangle())
            }
            .buttonStyle(FaceStyle(radius: hit / 2, scales: false))
            .onHover { markerHover = $0 }
            .help("\(Verb.start), doing it now")
            .accessibilityLabel("\(Verb.start) \(node.step.title)")
            .offset(x: (compact ? FlowSizes.inset - Space.xs : FlowSizes.inset) + FlowSizes.marker / 2 - hit / 2,
                    y: lineMiddle - hit / 2 + labelShift)
        }
    }

    /// The right-click menu: only the moves that change something. Done gives the usual note with Undo.
    @ViewBuilder private var statusItems: some View {
        let status = node.step.status
        if status == .todo { Button(Verb.start) { model.start(node.id) } }
        if status != .done && status != .skipped { Button(Verb.done) { model.setStatus(task: node.id, .done) } }
        if status == .inProgress || (status == .done && model.canReopen(node.id)) {
            Button(Verb.notStarted) { model.setStatus(task: node.id, .todo) }
        }
        Button(Verb.addAfter) { model.beginAddAfter(node.id) }
        Divider()
        let named = model.label(ofStep: node.id) != nil
        Button(named ? "Rename label…" : (compact ? "Name this stage…" : "Add a label…")) { model.editingLabelCardID = node.cardID }
        if named { Button("Remove label") { model.setLabel(nil, forStep: node.id) } }
        let picks = model.duePicks
        Menu("Due") {
            Button("Today") { model.setDue(task: node.id, day: picks.today) }
            Button("Tomorrow") { model.setDue(task: node.id, day: picks.tomorrow) }
            Button("Next week") { model.setDue(task: node.id, day: picks.nextWeek) }
            Button("Pick a date…") { model.pickDate(for: node.id) }
            if node.step.dueDate != nil {
                Divider()
                Button("No date") { model.setDue(task: node.id, day: nil) }
            }
        }
    }
}

/// A named VoiceOver action on a step, beside the click that opens its card.
private struct NamedAction: ViewModifier {
    var name: String
    var on: Bool
    var run: () -> Void

    func body(content: Content) -> some View {
        if on {
            content.accessibilityAction(named: name, run)
        } else {
            content
        }
    }
}

/// VoiceOver's Start on a can-start step, beside the click that opens its card.
private struct StartAction: ViewModifier {
    var on: Bool
    var run: () -> Void

    func body(content: Content) -> some View {
        if on {
            content.accessibilityAction(named: Verb.start, run)
        } else {
            content
        }
    }
}

// MARK: - Marks and the pulse

/// The beat of the step in progress: one every two seconds, the same for every piece that keeps it, so they move together.
enum Pulse {
    static let period: TimeInterval = 2
    /// 0 when a beat starts, 1 as it ends.
    static func beat(_ date: Date) -> Double {
        if let fixed = fixedBeat { return fixed }
        return date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period
    }
    /// For review pictures only: WOOZY_MAIL_PULSE_BEAT=0.3 holds the beat at that point, so a capture shows a known frame.
    static let fixedBeat: Double? = ProcessInfo.processInfo.environment["WOOZY_MAIL_PULSE_BEAT"].flatMap(Double.init).map { min(max($0, 0), 0.999) }
    /// The beat eased out: quick to leave, slow to settle.
    static func eased(_ date: Date) -> Double {
        let t = beat(date)
        return 1 - (1 - t) * (1 - t)
    }
    /// The ring starts at 0.6 and is gone by the time it has grown all the way.
    static func ringOpacity(_ grown: Double) -> Double { 0.6 * (1 - grown) }
    /// The card's edge: 0.45 as the ring leaves, gone by mid-beat.
    static func edgeOpacity(_ beat: Double) -> Double { 0.45 * max(0, 1 - beat * 2) }
}

/// A soft accent ring that leaves the mark of the step in progress and fades as it grows. The ring's frame grows, not its
/// scale, so its line stays `Stroke.ring` thin all the way out. Never drawn in pictures or under Reduce Motion, and it stops
/// while the window is in the background.
private struct PulseRing<S: InsettableShape>: View {
    var shape: S
    @Environment(\.ink) private var ink
    @Environment(\.controlActiveState) private var activeState

    /// How far the ring travels past the mark's edge, on each side.
    static var reach: CGFloat { FlowSizes.marker * 0.6 }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: activeState == .inactive)) { context in
            let p = Pulse.eased(context.date)
            let size = FlowSizes.marker + 2 * Self.reach * p
            shape.strokeBorder(ink.accent, lineWidth: Stroke.ring)
                .frame(width: size, height: size)
                .opacity(Pulse.ringOpacity(p))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The raised card of the step in progress takes the same beat: an accent edge that shows as each ring leaves and fades with it.
private struct PulseEdge<S: InsettableShape>: View {
    var shape: S
    @Environment(\.ink) private var ink
    @Environment(\.controlActiveState) private var activeState

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: activeState == .inactive)) { context in
            shape.strokeBorder(ink.accent.opacity(Pulse.edgeOpacity(Pulse.beat(context.date))), lineWidth: Stroke.focus)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The mark in front of a step.
private struct StepMarker: View {
    var state: StepState
    @Environment(\.ink) private var ink

    var body: some View {
        MarkerFace(shape: ink.mark, state: state)
            .frame(width: FlowSizes.marker, height: FlowSizes.marker)
            .accessibilityHidden(true)
    }
}

/// A step's mark, shared by the flow and the step card's After and Unlocks rows so both say the same thing: a filled green
/// check when done, an accent ring with a filled middle in progress (with its pulse), a hollow accent circle when it can start,
/// a dashed circle while it waits. Never colour alone: each has its own shape.
struct MarkerFace<S: InsettableShape>: View {
    var shape: S
    var state: StepState
    /// Only the flow's own mark pulses.
    var pulses = true
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if ink.style.loud != nil { LoudMarker(state: state) } else { classic }
    }

    private var classic: some View {
        ZStack {
            shape.fill(state == .done ? ink.doneMark : ink.raised)
            switch state {
            case .done:
                Image(systemName: "checkmark").icon(IconSize.inline - 3, .bold).foregroundStyle(ink.paper)
            case .doingNow:
                shape.strokeBorder(ink.accent, lineWidth: Stroke.ring)
                shape.fill(ink.accent).padding(Space.xs - 1)
            case .canStart:
                shape.strokeBorder(ink.choiceMark, lineWidth: Stroke.focus)
            case .waiting:
                shape.strokeBorder(ink.secondary, style: StrokeStyle(lineWidth: Stroke.focus, dash: [3, 2.5]))
            }
        }
        .background {
            if pulses && state == .doingNow && !isSnapshot && !reduceMotion { PulseRing(shape: shape) }
        }
    }
}

// MARK: - Ideas and adding

/// An idea: in the project, not on the flow. Drag it onto a step to put it on the flow after that step.
private struct IdeaChip: View {
    var model: ProjectsModel
    var idea: ProjectStep
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ink.radius.compact, style: .continuous)
        let face = HStack(spacing: Space.s) {
            ink.mark.strokeBorder(ink.secondary, style: StrokeStyle(lineWidth: Stroke.focus, dash: [2, 2])).frame(width: 10, height: 10)
            Text(idea.title).type(.note).foregroundStyle(ink.primary).lineLimit(1).truncationMode(.tail)
        }
        .padding(.horizontal, Edge.word)
        .frame(minHeight: Height.compact)
        .background(shape.fill(hovering ? ink.hover : .clear))
        .contentShape(shape)
        .padding(.horizontal, -Edge.word)
        .onHover { hovering = $0 }
        .help(idea.title)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Idea: \(idea.title)")
        .contextMenu {
            if idea.id > 0 {
                Button("Put on the flow") { model.setIdea(idea.id, idea: false) }
                Button(Verb.removeFromProject) { model.removeFromProject(idea.id) }
            }
        }
        if idea.id > 0 && !isSnapshot {
            face.onDrag {
                model.beginDrag(.idea(idea.id))
                return NSItemProvider(object: idea.title as NSString)
            }
        } else {
            face
        }
    }
}

/// The plus's line beside a step, in the gap where its new step will go: type its title; Return adds it after that step, Esc
/// closes the line.
private struct PlusLine: View {
    static let width: CGFloat = 264
    var model: ProjectsModel
    var after: String
    var width: CGFloat
    @Environment(\.ink) private var ink

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: FlowSizes.markerGap) {
            MarkerFace(shape: ink.mark, state: .waiting, pulses: false)
                .frame(width: FlowSizes.marker, height: FlowSizes.marker)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 }
                .accessibilityHidden(true)
            AddLine(placeholder: "A step after this one", label: "Add a step after \(after)",
                    onCancel: { model.cancelAddAfter() }) { model.addAfterFromPlus($0) }
        }
        .padding(.horizontal, FlowSizes.inset)
        .padding(.vertical, Space.s)
        .frame(width: width, alignment: .leading)
        .elevation(.floating, radius: ink.radius.card)
    }
}

/// A line to type a new step or idea on. Return adds it; Esc closes it when it can be closed.
private struct AddLine: View {
    enum Field: Hashable { case line }
    var placeholder: String
    /// What VoiceOver calls the line; the placeholder when nil.
    var label: String?
    /// Stays open and empty after Return, for the next one.
    var keepsOpen = false
    var onCancel: (() -> Void)?
    var onAdd: (String) -> Void
    @State private var text = ""
    @FocusState private var focus: Field?

    var body: some View {
        LineField(label: label ?? placeholder, text: $text, placeholder: placeholder, focus: $focus, field: .line, style: .note)
            .onSubmit {
                let title = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !title.isEmpty else { return }
                onAdd(title)
                text = ""
                if keepsOpen { focus = .line } else { onCancel?() }
            }
            .onKeyPress(.escape) {
                guard let onCancel else { return .ignored }
                onCancel()
                return .handled
            }
            .onAppear { focus = .line }
    }
}
