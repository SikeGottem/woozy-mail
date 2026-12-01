// The Tasks screen's Tree view: a project's steps drawn as the Trunk (compressed done rows, the red now line, right-angle wires, lane labels, entry stubs), its Ideas, the step card, and the Sort with AI preview.
import SwiftUI
import UniformTypeIdentifiers
import WoozyMailCore

// MARK: - Geometry

/// The prototype's measurements, in one place. Spacing, radius and stroke use the design tokens wherever a value has one; the
/// rest are the tree's own geometry (where rows and lanes sit), which no token covers.
enum TrunkMetrics {
    /// The sheet's margin round the tree.
    static let margin: CGFloat = Space.xxl + Space.s
    /// A step's width, and what lies between two lanes. The lane step is their sum (288 in the prototype).
    static let nodeWidth: CGFloat = 236
    static let laneGap: CGFloat = 52
    /// Short of room the gap between lanes narrows first, down to this (the prototype's second gap), and only then the steps.
    static let minLaneGap: CGFloat = 28
    /// A step never gets narrower than this; past it the sheet scrolls sideways.
    static let minNodeWidth: CGFloat = 176
    /// Distance from one settled (done, compressed) row to the next.
    static let settledPitch: CGFloat = 40
    /// Distance from one open row to the next.
    static let openPitch: CGFloat = 92
    /// The gap the now line sits in, between the settled rows and the first open one.
    static let nowGap: CGFloat = 44
    /// The marker's size, and how far the words start after the step's left edge (marker plus its gap).
    static let marker: CGFloat = 16
    static let titleInset: CGFloat = 26
    /// A wire leaves a step this far below its title's top, and enters this far below it (the marker's middle).
    static let wireOut: CGFloat = 25
    static let wireIn: CGFloat = 10
    /// A wire branching out turns this far above the next row; one joining back turns this far above its target's title,
    /// clear of the row before it (the prototype's y2 - 22, with y2 the marker's middle).
    static let turnInset: CGFloat = 8
    static let joinInset: CGFloat = 13
    /// Room above a row for a lane label, and for each entry stub.
    static let labelHeight: CGFloat = 28
    static let stubHeight: CGFloat = 22
    /// Room under the tree and ideas, so the last step's card has somewhere to open.
    static let bottomRoom: CGFloat = 160
}

/// Where everything sits for one layout at one width: lane columns, row tops, the now line, wires' paths, labels and stubs.
/// Pure arithmetic, so it can be checked without drawing.
struct TrunkFrame {
    struct LabelSpot: Identifiable, Hashable {
        let id: String
        let text: String
        let x: CGFloat
        let y: CGFloat
    }

    struct StubSpot: Identifiable, Hashable {
        let id: String
        let text: String
        let done: Bool
        let x: CGFloat
        let y: CGFloat
    }

    let nodeWidth: CGFloat
    let laneStep: CGFloat
    /// Distance from one open row to the next at this width.
    let openPitch: CGFloat
    /// The whole canvas, margins included. Never narrower than the lanes need.
    let width: CGFloat
    /// What the sheet shows of it: narrower than `width` when the lanes need more room and the tree scrolls sideways.
    let visibleWidth: CGFloat
    let height: CGFloat
    /// Where the red line runs.
    let nowY: CGFloat
    let compressedRows: Int
    let labels: [LabelSpot]
    let stubs: [StubSpot]
    private let titleYs: [CGFloat]
    private let zoneTops: [CGFloat]

    init(layout: TrunkLayout, availableWidth: CGFloat) {
        let margin = TrunkMetrics.margin
        let rows = max(layout.rowCount, (layout.nodes.map(\.row).max() ?? -1) + 1)
        let lanes = max(1, layout.laneCount, (layout.nodes.map(\.lane).max() ?? 0) + 1)
        let room = availableWidth - margin * 2
        let gaps = CGFloat(lanes - 1)
        // A step's box starts Space.m left of its lane, so the last box ends Space.m short of a full lane step.
        func needed(_ node: CGFloat, _ gap: CGFloat) -> CGFloat { gaps * (node + gap) + node - Space.m }
        var node = TrunkMetrics.nodeWidth
        var gap = TrunkMetrics.laneGap
        // Short of room the gaps give first, so the words keep their width; then the steps narrow.
        if lanes > 1, needed(node, gap) > room {
            gap = max(TrunkMetrics.minLaneGap, (room + Space.m - CGFloat(lanes) * node) / gaps)
        }
        if needed(node, gap) > room {
            node = max(TrunkMetrics.minNodeWidth, (room + Space.m - gaps * gap) / CGFloat(lanes))
        }
        nodeWidth = node
        laneStep = node + gap
        // Narrowed steps wrap to more lines, so their rows get more room and a joining wire still turns clear of the words.
        openPitch = node < TrunkMetrics.nodeWidth ? TrunkMetrics.openPitch + Space.xl : TrunkMetrics.openPitch
        width = max(availableWidth, needed(node, gap) + margin * 2)
        visibleWidth = availableWidth

        let settled = min(max(layout.compressedRowCount, 0), rows)
        compressedRows = settled

        // What sits above an open row, per lane: a label for a side chain that begins there, then its entry stubs. A chain
        // that begins on the first open row is named in the now gap, just above the red line, as in the prototype; it takes
        // no room under the line unless a settled step in its lane sits right above.
        var labelRows: [(label: TrunkLayout.LaneLabel, row: Int)] = []
        var gapLabels: [(label: TrunkLayout.LaneLabel, row: Int)] = []
        for label in layout.laneLabels {
            // A chain whose first steps are already settled is named above its first open step.
            if let first = label.stepIDs.compactMap({ layout.node($0) }).first(where: { $0.row >= settled }) {
                let crowded = layout.nodes.contains { $0.lane == label.lane && $0.row == settled - 1 }
                if first.row == settled && !crowded {
                    gapLabels.append((label, first.row))
                } else {
                    labelRows.append((label, first.row))
                }
            }
        }
        let openStubs = layout.stubs.filter { $0.row >= settled }
        var need: [Int: [Int: CGFloat]] = [:]
        for (label, row) in labelRows { need[row, default: [:]][label.lane, default: 0] += TrunkMetrics.labelHeight }
        for stub in openStubs { need[stub.row, default: [:]][stub.lane, default: 0] += TrunkMetrics.stubHeight }

        var titles = Array(repeating: CGFloat(0), count: rows)
        var zones = Array(repeating: CGFloat(0), count: rows)
        var cursor = margin
        for row in 0..<settled {
            zones[row] = cursor
            titles[row] = cursor
            cursor += TrunkMetrics.settledPitch
        }
        nowY = cursor + TrunkMetrics.nowGap / 2 + Stroke.focus + Stroke.focus / 3
        cursor += TrunkMetrics.nowGap
        for row in settled..<max(settled, rows) {
            let above = need[row]?.values.max() ?? 0
            zones[row] = cursor
            titles[row] = cursor + above
            cursor = titles[row] + openPitch
        }
        titleYs = titles
        zoneTops = zones
        height = cursor

        func laneX(_ lane: Int) -> CGFloat { margin + CGFloat(lane) * (node + gap) }
        var labelSpots: [LabelSpot] = []
        for (label, row) in labelRows where row < rows {
            let total = need[row]?[label.lane] ?? TrunkMetrics.labelHeight
            labelSpots.append(LabelSpot(id: label.id, text: label.text, x: laneX(label.lane) + TrunkMetrics.titleInset, y: titles[row] - total))
        }
        for (label, row) in gapLabels where row < rows {
            labelSpots.append(LabelSpot(id: label.id, text: label.text, x: laneX(label.lane) + TrunkMetrics.titleInset, y: zones[row] - TrunkMetrics.nowGap))
        }
        var stubSpots: [StubSpot] = []
        for stub in openStubs where stub.row < rows {
            let total = need[stub.row]?[stub.lane] ?? TrunkMetrics.stubHeight
            let hasLabel = labelRows.contains { $0.row == stub.row && $0.label.lane == stub.lane }
            let top = titles[stub.row] - total + (hasLabel ? TrunkMetrics.labelHeight : 0)
            stubSpots.append(StubSpot(id: stub.id, text: stub.text, done: stub.done,
                                      x: laneX(stub.lane) + TrunkMetrics.titleInset, y: top + CGFloat(stub.index) * TrunkMetrics.stubHeight))
        }
        labels = labelSpots
        stubs = stubSpots
    }

    func laneX(_ lane: Int) -> CGFloat { TrunkMetrics.margin + CGFloat(lane) * laneStep }

    /// The top of a row's title line.
    func titleY(_ row: Int) -> CGFloat { titleYs.isEmpty ? TrunkMetrics.margin : titleYs[min(max(row, 0), titleYs.count - 1)] }

    /// The empty strip just under a row's steps, where a wire leaving a step sideways turns.
    private func gapBelow(_ row: Int) -> CGFloat {
        titleY(row) + (row < compressedRows ? TrunkMetrics.settledPitch : openPitch) - TrunkMetrics.turnInset
    }

    /// The empty strip just above a row's zone (labels and stubs included), where a wire arriving from the right turns.
    private func gapAbove(_ row: Int) -> CGFloat {
        (zoneTops.isEmpty ? TrunkMetrics.margin : zoneTops[min(max(row, 0), zoneTops.count - 1)]) - TrunkMetrics.joinInset
    }

    /// A wire on right angles with soft corners. Branching out turns just under its source; joining back turns just above its
    /// target, so no wire crosses a step's words. It runs down the marker column, which holds no words.
    func wirePath(fromLane: Int, fromRow: Int, toLane: Int, toRow: Int) -> Path {
        let x1 = laneX(fromLane) + TrunkMetrics.marker / 2
        let x2 = laneX(toLane) + TrunkMetrics.marker / 2
        let y1 = titleY(fromRow) + TrunkMetrics.wireOut
        let y2 = titleY(toRow) + TrunkMetrics.wireIn
        var path = Path()
        path.move(to: CGPoint(x: x1, y: y1))
        guard fromLane != toLane else {
            path.addLine(to: CGPoint(x: x1, y: y2))
            return path
        }
        let turn = max(y1, min(y2, toLane > fromLane ? gapBelow(fromRow) : gapAbove(toRow)))
        let direction: CGFloat = x2 > x1 ? 1 : -1
        let across = abs(x2 - x1)
        let r1 = min(Radius.control, turn - y1, across / 2)
        let r2 = min(Radius.control, y2 - turn, across / 2)
        path.addLine(to: CGPoint(x: x1, y: turn - r1))
        path.addQuadCurve(to: CGPoint(x: x1 + direction * r1, y: turn), control: CGPoint(x: x1, y: turn))
        path.addLine(to: CGPoint(x: x2 - direction * r2, y: turn))
        path.addQuadCurve(to: CGPoint(x: x2, y: turn + r2), control: CGPoint(x: x2, y: turn))
        path.addLine(to: CGPoint(x: x2, y: y2))
        return path
    }

    /// Where a step's card opens: to the right of the step, or to its left when the right has no room, level with it.
    func cardOrigin(lane: Int, row: Int, cardWidth: CGFloat) -> CGPoint {
        let left = laneX(lane) - Space.m
        let right = left + nodeWidth + Space.l
        var x = right
        if x + cardWidth > width - Space.s {
            let other = left - Space.l - cardWidth
            x = other >= Space.s ? other : max(Space.s, width - cardWidth - Space.s)
        }
        return CGPoint(x: x, y: max(0, titleY(row) - Space.m - Space.hair))
    }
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
            } else {
                notice(model.status == .idle ? "Getting your projects" : "Pick a project, or make a new one.", busy: model.status == .idle)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Project tree")
    }

    private func notice(_ words: String, busy: Bool = false) -> some View {
        EmptyState(title: words, busy: busy)
            .padding(.horizontal, TrunkMetrics.margin)
            .padding(.top, Space.xl)
    }

    // MARK: Header and preview

    private func tree(_ real: TrunkLayout, project: ProjectSummary) -> some View {
        let shown = model.previewLayout ?? real
        return VStack(alignment: .leading, spacing: 0) {
            if !shown.isEmpty {
                headerLine(shown)
                if let proposal = model.proposal { previewCard(proposal) }
            }
            GeometryReader { geo in
                let width = geo.size.width
                if isSnapshot {
                    scene(shown, real: real, project: project, width: width).frame(maxHeight: .infinity, alignment: .top).clipped()
                } else {
                    ScrollView([.horizontal, .vertical]) {
                        scene(shown, real: real, project: project, width: width)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .id(project.id)
                }
            }
        }
    }

    /// "Goal: Pick up a cup · 3 of 10 done · 2 more can start", with Sort with AI at the trailing end.
    private func headerLine(_ layout: TrunkLayout) -> some View {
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
                Text(open == 0 ? "All \(total) done" : "\(layout.doneCount) of \(total) done")
                    .type(.note).foregroundStyle(ink.secondary).lineLimit(1).fixedSize()
                if canStart > 0 {
                    separator
                    Text("\(canStart) \(doing ? "more " : "")can start").type(.note).foregroundStyle(ink.secondary).lineLimit(1).fixedSize()
                }
            }
            Spacer(minLength: Space.m)
            if model.canPlan, model.proposal == nil, open >= 2 {
                TextButton(title: model.aiBusy ? Verb.sorting : Verb.sortWithAI, tone: .accent, busy: model.aiBusy,
                           help: "Ask for a better order. Nothing changes until you apply it.") {
                    model.sortWithAI()
                }
            }
        }
        .padding(.horizontal, TrunkMetrics.margin)
        .padding(.top, Space.xs)
        .frame(minHeight: Height.compact)
    }

    private var separator: some View { Dot(color: ink.secondary, size: 3).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 4 } }

    /// The model's reason and what it changes, with Apply and Cancel. The tree below is the proposal laid over the project.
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
        .padding(.horizontal, TrunkMetrics.margin)
        .padding(.top, Space.s)
        .transition(Moves.view(reduce: reduceMotion))
    }

    /// "2 new links, 1 taken away, 1 new step. Dashed lines are new; faded ones go."
    static func changes(_ proposal: PlanProposal) -> String {
        func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many)" }
        var parts: [String] = []
        if !proposal.add.isEmpty { parts.append(count(proposal.add.count, "new link", "new links")) }
        if !proposal.remove.isEmpty { parts.append(count(proposal.remove.count, "link taken away", "links taken away")) }
        if !proposal.newSteps.isEmpty { parts.append(count(proposal.newSteps.count, "new step", "new steps")) }
        guard !parts.isEmpty else { return "Only the order changes." }
        return parts.joined(separator: ", ") + ". Dashed lines are new; faded ones go."
    }

    // MARK: The scene

    private func scene(_ shown: TrunkLayout, real: TrunkLayout, project: ProjectSummary, width: CGFloat) -> some View {
        let frame = TrunkFrame(layout: shown, availableWidth: width)
        let previewing = model.proposal != nil
        return VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topLeading) {
                Color.clear.contentShape(Rectangle()).onTapGesture { model.closeStep() }
                if shown.isEmpty {
                    emptyTree(project)
                } else {
                    Wires(frame: frame, layout: shown, adds: model.proposedAdds, removes: model.proposedRemoves)
                    NowLine(width: frame.width, visibleWidth: frame.visibleWidth).offset(y: frame.nowY - TrunkMetrics.marker / 2)
                    ForEach(frame.labels) { spot in
                        Text(spot.text).type(.note, .semibold).foregroundStyle(ink.secondary).lineLimit(1)
                            .frame(width: frame.nodeWidth - TrunkMetrics.titleInset, height: TrunkMetrics.labelHeight, alignment: .topLeading)
                            .offset(x: spot.x, y: spot.y)
                    }
                    ForEach(frame.stubs) { spot in StubLine(spot: spot, width: frame.laneStep - TrunkMetrics.titleInset - Space.m) }
                    ForEach(shown.nodes) { node in
                        TrunkNodeView(model: model, node: node, width: frame.nodeWidth, selected: !previewing && model.openStepID == node.id)
                            .offset(x: frame.laneX(node.lane) - Space.m, y: frame.titleY(node.row) - TrunkNodeView.topPadding(node))
                    }
                    if !previewing, let id = model.openStepID, let node = real.node(id), let step = model.step(id), id > 0 {
                        let origin = frame.cardOrigin(lane: node.lane, row: node.row, cardWidth: ProjectStepCard.width)
                        ProjectStepCard(model: model, step: step)
                            .id(id)
                            .offset(x: origin.x, y: origin.y)
                            .transition(Moves.view(reduce: reduceMotion))
                    }
                }
            }
            .frame(width: frame.width, height: shown.isEmpty ? Height.regular * 3 : frame.height, alignment: .topLeading)
            .focusable()
            .focusEffectDisabled()
            .onExitCommand { if model.proposal != nil { model.cancelProposal() } else { model.closeStep() } }
            .animation(Moves.spring(reduce: reduceMotion), value: model.openStepID)
            // The card opens past the tree's last row; the Ideas below must not draw over it.
            .zIndex(1)
            ideas(width: frame.width)
        }
        .padding(.bottom, TrunkMetrics.bottomRoom)
    }

    private func emptyTree(_ project: ProjectSummary) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            EmptyState(title: "No steps in \(project.name) yet", detail: "Add the first one and the tree starts to grow.")
            AddLine(placeholder: "First step") { model.addStep($0, project: project.id) }
        }
        .padding(.horizontal, TrunkMetrics.margin)
        .padding(.top, Space.xl)
        .frame(width: 420, alignment: .leading)
    }

    // MARK: Ideas

    private func ideas(width: CGFloat) -> some View {
        let list = model.ideas
        return VStack(alignment: .leading, spacing: 0) {
            // A hairline across the tree's width closes the tree off from what is not on it yet.
            Rectangle().fill(ink.rule).frame(height: ink.hairline).padding(.top, Space.m)
            SectionHeader(title: "Ideas", count: list.isEmpty ? nil : list.count) {
                if !list.isEmpty {
                    Text("Drag one onto a step to put it on the tree").type(.note).foregroundStyle(ink.secondary).lineLimit(1)
                }
            }
            Flow(spacing: Space.xl, lineSpacing: Space.xs) {
                ForEach(list) { idea in IdeaChip(model: model, idea: idea) }
                if model.selectedProject != nil {
                    Chip(kind: .add, title: "Idea", label: "Add an idea") { addingIdea.toggle() }
                        .help("Something to think about later, off the tree")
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
        .padding(.horizontal, TrunkMetrics.margin)
        .frame(width: width, alignment: .leading)
    }
}

// MARK: - Pieces

/// Every wire in one drawing: done ones solid green, the rest dotted, a proposal's new ones dashed accent, and the ones it would
/// take away faded. A `Wire` runs from the step that is waited on (`from`) to the step that waits (`to`); a `StepLink` is the
/// other way round (`task` waits on `after`).
private struct Wires: View {
    var frame: TrunkFrame
    var layout: TrunkLayout
    var adds: Set<StepLink>
    var removes: Set<StepLink>
    @Environment(\.ink) private var ink

    var body: some View {
        let ghosts = removes.compactMap { link -> (Path, Bool)? in
            guard let from = layout.node(link.after), let to = layout.node(link.task), to.row > from.row else { return nil }
            return (frame.wirePath(fromLane: from.lane, fromRow: from.row, toLane: to.lane, toRow: to.row), true)
        }
        Canvas { context, _ in
            let line = Stroke.focus
            for wire in layout.wires {
                let path = frame.wirePath(fromLane: wire.fromLane, fromRow: wire.fromRow, toLane: wire.toLane, toRow: wire.toRow)
                if adds.contains(StepLink(task: wire.to, after: wire.from)) {
                    context.stroke(path, with: .color(ink.accent), style: StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round, dash: [5, 4]))
                } else if wire.done {
                    context.stroke(path, with: .color(ink.green), style: StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round))
                } else {
                    context.stroke(path, with: .color(ink.rule), style: StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round, dash: [2, 4]))
                }
            }
            for (path, _) in ghosts {
                context.stroke(path, with: .color(ink.secondary.opacity(Opacity.disabled)),
                               style: StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round, dash: [6, 4]))
            }
        }
        .frame(width: frame.width, height: frame.height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The red line across the sheet, a dot on the trunk's marker column, and "You are here" at the trailing end.
private struct NowLine: View {
    var width: CGFloat
    /// "You are here" ends at the sheet's visible edge, even when the tree is wider and scrolls.
    var visibleWidth: CGFloat
    @Environment(\.ink) private var ink

    var body: some View {
        let dot: CGFloat = 8
        ZStack(alignment: .leading) {
            Rectangle().fill(ink.red).frame(height: Stroke.focus)
            Dot(color: ink.red, size: dot).offset(x: TrunkMetrics.margin + TrunkMetrics.marker / 2 - dot / 2)
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                Text("You are here").type(.small, .semibold).foregroundStyle(ink.red).lineLimit(1).fixedSize()
                    .padding(.leading, Space.s)
                    .background(ink.paper)
                    .padding(.trailing, TrunkMetrics.margin)
            }
            .frame(width: min(width, visibleWidth))
        }
        .frame(width: width, height: TrunkMetrics.marker)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("You are here")
    }
}

/// "After the signage proof · Fernhill rebrand", above a step that waits on a task outside the project.
private struct StubLine: View {
    var spot: TrunkFrame.StubSpot
    var width: CGFloat
    @Environment(\.ink) private var ink

    var body: some View {
        HStack(spacing: Space.xs) {
            if spot.done { Image(systemName: "checkmark").icon(IconSize.inline, .semibold).foregroundStyle(ink.green).accessibilityHidden(true) }
            Text(spot.text).type(.note).foregroundStyle(ink.secondary).lineLimit(1).truncationMode(.tail)
        }
        .frame(width: width, height: TrunkMetrics.stubHeight, alignment: .leading)
        .offset(x: spot.x, y: spot.y)
        .help(spot.text)
    }
}

/// One step: a marker, its title, and the line under it. Only the step in progress is raised. Click opens the card; it can be
/// dragged to another project, and takes an idea dropped on it.
private struct TrunkNodeView: View {
    var model: ProjectsModel
    var node: TrunkLayout.Node
    var width: CGFloat
    var selected: Bool
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot
    @State private var hovering = false
    @State private var targeted = false

    private var isNew: Bool { node.id < 0 }

    /// The room above a step's title inside its box: 4 for a settled row, 6 for an open one, as in the prototype.
    static func topPadding(_ node: TrunkLayout.Node) -> CGFloat {
        node.state == .done && node.isCompressed ? Space.xs : Space.xs + Space.hair
    }
    private var settled: Bool { node.state == .done && node.isCompressed }
    private var draggingIdea: Bool { if case .idea = model.dragging { true } else { false } }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
        let drop = targeted && draggingIdea && !isNew
        let button = Button {
            if !isNew { selected ? model.closeStep() : model.openStep(node.id) }
        } label: {
            face
                .padding(.horizontal, Space.m)
                .padding(.top, Self.topPadding(node))
                .padding(.bottom, settled ? Space.xs : Space.s)
                .frame(width: width, alignment: .topLeading)
                .background {
                    if node.state == .doingNow {
                        shape.fill(Color.clear).elevation(.floating, radius: Radius.control)
                    }
                }
                .background(shape.fill(selected || drop ? ink.selection : (hovering ? ink.hover : .clear)))
                .overlay {
                    if isNew || drop {
                        shape.strokeBorder(ink.accent, style: StrokeStyle(lineWidth: Stroke.focus, dash: [5, 4]))
                    }
                }
                .contentShape(shape)
        }
        .buttonStyle(FaceStyle(radius: Radius.control, scales: false))
        .onHover { hovering = $0 }
        .help(node.step.title)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(node.step.title)
        .accessibilityValue(isNew ? "New step, \(node.state.word)" : node.state.word)
        .accessibilityHint(isNew ? "" : "Opens its card")
        if isNew || isSnapshot {
            button
        } else {
            button
                .onDrag {
                    model.beginDrag(.step(node.id))
                    return NSItemProvider(object: node.step.title as NSString)
                }
                .onDrop(of: [.plainText], isTargeted: $targeted) { providers in
                    guard draggingIdea else { return false }
                    return model.receive(providers) { _ in model.drop(onStep: node.id) }
                }
        }
    }

    private var face: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(alignment: .top, spacing: Space.s + Space.hair) {
                StepMarker(state: node.state, isGoal: node.isGoal)
                Text(node.step.title)
                    .type(settled ? .note : .body, node.isGoal ? .semibold : .regular)
                    .foregroundStyle(node.state == .done ? ink.secondary : ink.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let meta {
                Text(meta)
                    .type(.note, emphasised ? .semibold : .regular)
                    .foregroundStyle(emphasised ? ink.accent : ink.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .padding(.leading, TrunkMetrics.titleInset)
            }
        }
    }

    private var meta: String? {
        guard let line = node.meta else { return isNew ? "New step" : nil }
        return isNew ? "New step · \(line)" : line
    }

    /// Doing now and Can start read in accent: they are the ones to pick from.
    private var emphasised: Bool { node.state == .doingNow || node.state == .canStart }
}

/// The circle in front of a step: ticked green when done, a ringed dot while in progress, an accent ring when it can start, a dashed
/// ring while it waits. The goal is a rounded square. Filled with the sheet so a wire ends behind it.
private struct StepMarker: View {
    var state: TrunkLayout.NodeState
    var isGoal: Bool

    var body: some View {
        Group {
            if isGoal {
                MarkerFace(shape: RoundedRectangle(cornerRadius: Radius.compact - 2, style: .continuous), state: state)
            } else {
                MarkerFace(shape: Circle(), state: state)
            }
        }
        .frame(width: TrunkMetrics.marker, height: TrunkMetrics.marker)
        .padding(.top, Space.hair)
        .accessibilityHidden(true)
    }
}

private struct MarkerFace<S: InsettableShape>: View {
    var shape: S
    var state: TrunkLayout.NodeState
    @Environment(\.ink) private var ink

    var body: some View {
        ZStack {
            shape.fill(state == .done ? ink.green : ink.paper)
            switch state {
            case .done:
                Image(systemName: "checkmark").icon(IconSize.inline - 3, .bold).foregroundStyle(ink.paper)
            case .doingNow:
                shape.strokeBorder(ink.accent, lineWidth: Stroke.ring)
                shape.fill(ink.accent).padding(Space.xs - 1)
            case .canStart:
                shape.strokeBorder(ink.accent, lineWidth: Stroke.focus)
            case .waiting:
                shape.strokeBorder(ink.secondary, style: StrokeStyle(lineWidth: Stroke.focus, dash: [3, 2.5]))
            }
        }
    }
}

/// An idea: in the project, not on the tree. Drag it onto a step to put it on the tree after that step.
private struct IdeaChip: View {
    var model: ProjectsModel
    var idea: ProjectStep
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.compact, style: .continuous)
        let face = HStack(spacing: Space.s) {
            Circle().strokeBorder(ink.secondary, style: StrokeStyle(lineWidth: Stroke.focus, dash: [2, 2])).frame(width: 10, height: 10)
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
                Button("Put on the tree") { model.setIdea(idea.id, idea: false) }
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

/// A line to type a new step or idea on. Return adds it; Esc closes it when it can be closed.
private struct AddLine: View {
    enum Field: Hashable { case line }
    var placeholder: String
    /// Stays open and empty after Return, for the next one.
    var keepsOpen = false
    var onCancel: (() -> Void)?
    var onAdd: (String) -> Void
    @State private var text = ""
    @FocusState private var focus: Field?

    var body: some View {
        LineField(label: placeholder, text: $text, placeholder: placeholder, focus: $focus, field: .line, style: .note)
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
