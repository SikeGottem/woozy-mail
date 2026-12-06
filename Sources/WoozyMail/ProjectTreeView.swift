// The Tasks screen's Tree view: a project's steps drawn as the Trunk (compressed done rows, the red now line, right-angle wires, lane labels, entry stubs), its Ideas, the step card, and the Sort with AI preview.
import AppKit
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
    /// With room to spare the gap between lanes is this, and the rest goes to the steps.
    static let growGap: CGFloat = 40
    /// With room to spare a step grows, up to this, so titles stay on one or two lines but a line stays readable.
    static let maxNodeWidth: CGFloat = 300
    /// Short of room the gap between lanes narrows first, down to this (the prototype's second gap), and only then the steps.
    static let minLaneGap: CGFloat = 28
    /// A step never gets narrower than this; past it the sheet scrolls sideways.
    static let minNodeWidth: CGFloat = 176
    /// Distance from one settled (done, compressed) row to the next.
    static let settledPitch: CGFloat = 40
    /// The least distance from one open row to the next (a one-line step); a taller step's row is as tall as its words need.
    static let openPitch: CGFloat = 68
    /// Air between the last line of one open row and the top of the next: enough for a wire to turn in, no more.
    static let rowAir: CGFloat = Space.l + Space.xs
    /// The gap the now line sits in, between the settled rows and the first open one.
    static let nowGap: CGFloat = 44
    /// The marker's size, and how far the words start after the step's left edge (marker plus its gap).
    static let marker: CGFloat = 16
    static let titleInset: CGFloat = 26
    /// A wire leaves a step this far below its title's top, and enters this far below it (the marker's middle).
    static let wireOut: CGFloat = 25
    static let wireIn: CGFloat = 10
    /// Two rails in one gap sit this far apart, so they read as two wires and not as a doubled rule.
    static let trackGap: CGFloat = 12
    /// The height of one line: an open step's title (body), its line under it (note), a settled title (note, in a 20 line).
    static let bodyLine: CGFloat = 22
    static let noteLine: CGFloat = 18
    static let settledLine: CGFloat = 20
    /// Room above a row for a lane label, and for each entry stub.
    static let labelHeight: CGFloat = 28
    static let stubHeight: CGFloat = 22
    /// Room under the tree and ideas, so the last step's card has somewhere to open.
    static let bottomRoom: CGFloat = 160
    /// An open step's title wraps to at most this many lines; the line under it to at most this many.
    static let titleLines = 3
    static let metaLines = 3
}

/// Where everything sits for one layout at one width: lane columns, row tops, the now line, wires' paths, labels and stubs.
/// Pure arithmetic, so it can be checked without drawing. How many lines a step's words take is asked of `lines` once the
/// width of its words is known.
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

    /// Lines of a step's title and of the line under it (0 when it has none).
    typealias Lines = (title: Int, meta: Int)

    let nodeWidth: CGFloat
    let laneStep: CGFloat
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
    /// The bottom of each row's last line of words.
    private let bottoms: [CGFloat]
    private let gapTracks: [Int]

    /// How many lanes a sheet this wide gives the tree: as many as fit at a full step's width, from 2 to 4. Fewer, wider lanes
    /// read better than four narrow ones.
    static func laneCap(availableWidth: CGFloat) -> Int {
        let room = availableWidth - TrunkMetrics.margin * 2
        // Every lane keeps a full-width step, with at least the narrowest gap between lanes.
        let fits = Int(((room + TrunkMetrics.minLaneGap + Space.m) / (TrunkMetrics.nodeWidth + TrunkMetrics.minLaneGap)).rounded(.down))
        return min(4, max(2, fits))
    }

    /// The width of a step's words: the step less its sides and the marker's column.
    static func textWidth(nodeWidth: CGFloat) -> CGFloat { nodeWidth - Space.m * 2 - TrunkMetrics.titleInset }

    init(layout: TrunkLayout, availableWidth: CGFloat, lines: (TrunkLayout.Node, CGFloat) -> Lines = { node, _ in (1, node.meta == nil ? 0 : 1) }) {
        let margin = TrunkMetrics.margin
        let rows = max(layout.rowCount, (layout.nodes.map(\.row).max() ?? -1) + 1)
        let lanes = max(1, layout.laneCount, (layout.nodes.map(\.lane).max() ?? 0) + 1)
        let room = availableWidth - margin * 2
        let gaps = CGFloat(lanes - 1)
        // A step's box starts Space.m left of its lane, so the last box ends Space.m short of a full lane step.
        func needed(_ node: CGFloat, _ gap: CGFloat) -> CGFloat { gaps * (node + gap) + node - Space.m }
        var node = TrunkMetrics.nodeWidth
        var gap = TrunkMetrics.laneGap
        if needed(node, TrunkMetrics.growGap) < room {
            // Room to spare goes to the words: the gap closes a little and the steps grow.
            gap = lanes > 1 ? TrunkMetrics.growGap : gap
            node = min(TrunkMetrics.maxNodeWidth, (room + Space.m - gaps * gap) / CGFloat(lanes))
            if lanes > 1 { gap = max(gap, (room + Space.m - CGFloat(lanes) * node) / gaps) }
            gap = min(gap, TrunkMetrics.laneGap)
        } else {
            // Short of room the gaps give first, so the words keep their width; then the steps narrow.
            if lanes > 1, needed(node, gap) > room {
                gap = max(TrunkMetrics.minLaneGap, (room + Space.m - CGFloat(lanes) * node) / gaps)
            }
            if needed(node, gap) > room {
                node = max(TrunkMetrics.minNodeWidth, (room + Space.m - gaps * gap) / CGFloat(lanes))
            }
        }
        nodeWidth = node
        laneStep = node + gap
        width = max(availableWidth, needed(node, gap) + margin * 2)
        visibleWidth = availableWidth

        let settled = min(max(layout.compressedRowCount, 0), rows)
        compressedRows = settled
        let tracks = (0..<max(rows - 1, 0)).map { $0 < layout.gapTracks.count ? layout.gapTracks[$0] : 0 }
        gapTracks = tracks

        // How far each open row's words reach below its title's top.
        let textWidth = Self.textWidth(nodeWidth: node)
        var reach = Array(repeating: TrunkMetrics.bodyLine, count: rows)
        for n in layout.nodes where n.row >= settled && n.row < rows {
            let l = lines(n, textWidth)
            let title = CGFloat(max(1, l.title)) * TrunkMetrics.bodyLine
            let meta = l.meta > 0 ? Space.xs + CGFloat(l.meta) * TrunkMetrics.noteLine : 0
            reach[n.row] = max(reach[n.row], title + meta)
        }

        // What sits above an open row, per lane: a label for a side chain that begins there, then its entry stubs. Labels for
        // the first open row are named in the now gap, just above the red line, as in the prototype; if any of them would sit
        // under a settled step in its lane, they all go below the line instead, so they share one line.
        var labelRows: [(label: TrunkLayout.LaneLabel, row: Int)] = []
        var gapLabels: [(label: TrunkLayout.LaneLabel, row: Int)] = []
        var firstRow: [(label: TrunkLayout.LaneLabel, row: Int)] = []
        var crowded = false
        for label in layout.laneLabels {
            // A chain whose first steps are already settled is named above its first open step.
            guard let first = label.stepIDs.compactMap({ layout.node($0) }).first(where: { $0.row >= settled }) else { continue }
            if first.row == settled {
                firstRow.append((label, first.row))
                if layout.nodes.contains(where: { $0.lane == label.lane && $0.row == settled - 1 }) { crowded = true }
            } else {
                labelRows.append((label, first.row))
            }
        }
        if crowded { labelRows += firstRow } else { gapLabels = firstRow }
        let openStubs = layout.stubs.filter { $0.row >= settled }
        var need: [Int: [Int: CGFloat]] = [:]
        for (label, row) in labelRows { need[row, default: [:]][label.lane, default: 0] += TrunkMetrics.labelHeight }
        for stub in openStubs { need[stub.row, default: [:]][stub.lane, default: 0] += TrunkMetrics.stubHeight }

        var titles = Array(repeating: CGFloat(0), count: rows)
        var zones = Array(repeating: CGFloat(0), count: rows)
        var lows = Array(repeating: CGFloat(0), count: rows)
        // With nothing settled the first row sits closer to the header: the red line there is only a rule.
        var cursor = settled == 0 ? Space.xl : margin
        for row in 0..<settled {
            zones[row] = cursor
            titles[row] = cursor
            lows[row] = cursor + TrunkMetrics.settledLine
            cursor += TrunkMetrics.settledPitch
        }
        nowY = cursor + TrunkMetrics.nowGap / 2 + Stroke.focus + Stroke.focus / 3
        cursor += TrunkMetrics.nowGap
        for row in settled..<max(settled, rows) {
            let above = need[row]?.values.max() ?? 0
            zones[row] = cursor
            titles[row] = cursor + above
            lows[row] = titles[row] + reach[row]
            // The next row starts after the air under this one's words, more when two rails cross there; never closer than
            // the prototype's pitch.
            let rails = row < tracks.count ? CGFloat(max(tracks[row] - 1, 0)) * TrunkMetrics.trackGap : 0
            cursor = max(titles[row] + TrunkMetrics.openPitch, lows[row] + TrunkMetrics.rowAir + rails)
        }
        titleYs = titles
        zoneTops = zones
        bottoms = lows
        // The tree ends with the same air under its last words, where the Ideas hairline goes.
        height = rows > settled ? (lows.last ?? cursor) + Space.s + TrunkMetrics.rowAir - Space.m : cursor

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

    /// A step's width on the sheet. A settled step above the now line keeps to one line, so it may run on to the next lane that
    /// has a step in its row, or to the sheet's edge, before its title is cut.
    func width(of node: TrunkLayout.Node, in layout: TrunkLayout) -> CGFloat {
        guard node.state == .done, node.isCompressed else { return nodeWidth }
        let next = layout.nodes.filter { $0.row == node.row && $0.lane > node.lane }.map(\.lane).min()
        let end = next.map { laneX($0) - Space.m - Space.s } ?? (width - TrunkMetrics.margin + Space.m)
        return max(nodeWidth, end - (laneX(node.lane) - Space.m))
    }

    /// Where the red line's dot sits: on the marker column of the lane where a done wire crosses the line into the steps below
    /// it (the step in progress's first), tying the done stack to the work under it; lane 0 when no wire crosses.
    func nowDotX(_ layout: TrunkLayout) -> CGFloat {
        let settled = compressedRows
        guard settled > 0 else { return laneX(0) + TrunkMetrics.marker / 2 }
        let crossing = layout.wires.filter { $0.fromRow < settled && $0.toRow >= settled && $0.route != .port }
        let doing = Set(layout.nodes.filter { $0.state == .doingNow }.map(\.id))
        let pick = crossing.first { doing.contains($0.to) } ?? crossing.first
        guard let wire = pick else { return laneX(0) + TrunkMetrics.marker / 2 }
        // A wire that turns above the line crosses it in its target's lane; one that turns below it, in its source's.
        let lane: Int
        if case .rail(let gap, _) = wire.route, gap < settled { lane = wire.toLane } else { lane = wire.fromLane }
        return laneX(lane) + TrunkMetrics.marker / 2
    }

    /// The top of a row's title line.
    func titleY(_ row: Int) -> CGFloat { titleYs.isEmpty ? TrunkMetrics.margin : titleYs[min(max(row, 0), titleYs.count - 1)] }

    /// The bottom of a row's last line of words.
    func wordsBottom(_ row: Int) -> CGFloat { bottoms.isEmpty ? TrunkMetrics.margin : bottoms[min(max(row, 0), bottoms.count - 1)] }

    /// Where a rail runs in the gap under `gap`: in the middle of the empty strip between that row's words (and box) and the next
    /// row's zone, its tracks `trackGap` apart. In the now gap, it runs above the red line and its labels.
    func railY(gap: Int, track: Int) -> CGFloat {
        let count = gap < gapTracks.count ? max(gapTracks[gap], 1) : 1
        let top = wordsBottom(gap) + (gap < compressedRows ? Space.xs : Space.s)
        let bottom: CGFloat
        if gap == compressedRows - 1 {
            bottom = titleY(gap) + TrunkMetrics.settledPitch - Space.xs
        } else {
            bottom = zoneTops.isEmpty ? top + Space.xl : zoneTops[min(gap + 1, zoneTops.count - 1)]
        }
        let middle = (top + bottom) / 2
        return middle + (CGFloat(track) - CGFloat(count - 1) / 2) * TrunkMetrics.trackGap
    }

    /// One straight piece of a wire, for drawing shared pieces once.
    struct Run: Hashable {
        /// Vertical when true: `at` is x and the run goes from `from` to `to` in y. Otherwise `at` is y.
        var vertical: Bool
        var at: CGFloat
        var from: CGFloat
        var to: CGFloat
    }

    /// A wire as straight runs and the soft corners between them, on right angles. It runs down the marker column, which holds
    /// no words, and across only in a gap between rows. A port is not drawn.
    func pieces(_ wire: TrunkLayout.Wire) -> (runs: [Run], corners: [Path]) {
        let x1 = laneX(wire.fromLane) + TrunkMetrics.marker / 2
        let x2 = laneX(wire.toLane) + TrunkMetrics.marker / 2
        let y1 = titleY(wire.fromRow) + TrunkMetrics.wireOut
        let y2 = titleY(wire.toRow) + TrunkMetrics.wireIn
        switch wire.route {
        case .straight:
            return ([Run(vertical: true, at: x1, from: y1, to: y2)], [])
        case .port:
            // No clear way through: nothing is drawn. A tick at the step would touch the wires around it and read as one of
            // them; the step's After line names what it waits on.
            return ([], [])
        case .rail(let gap, let track):
            let turn = max(y1, min(y2, railY(gap: gap, track: track)))
            let direction: CGFloat = x2 > x1 ? 1 : -1
            let across = abs(x2 - x1)
            // The lower track turns tighter, so stacked corners stay apart.
            let count = gap < gapTracks.count ? gapTracks[gap] : 1
            let radius = count > 1 && track > 0 ? RadiusScale.classic.control - TrunkMetrics.trackGap : RadiusScale.classic.control
            let r1 = max(0, min(radius, turn - y1, across / 2))
            let r2 = max(0, min(radius, y2 - turn, across / 2))
            var first = Path()
            first.move(to: CGPoint(x: x1, y: turn - r1))
            first.addQuadCurve(to: CGPoint(x: x1 + direction * r1, y: turn), control: CGPoint(x: x1, y: turn))
            var second = Path()
            second.move(to: CGPoint(x: x2 - direction * r2, y: turn))
            second.addQuadCurve(to: CGPoint(x: x2, y: turn + r2), control: CGPoint(x: x2, y: turn))
            return ([Run(vertical: true, at: x1, from: y1, to: turn - r1),
                     Run(vertical: false, at: turn, from: min(x1 + direction * r1, x2 - direction * r2), to: max(x1 + direction * r1, x2 - direction * r2)),
                     Run(vertical: true, at: x2, from: turn + r2, to: y2)], [first, second])
        }
    }

    /// The whole wire as one path, for a proposal's new and fading links.
    func wirePath(_ wire: TrunkLayout.Wire) -> Path {
        let (runs, corners) = pieces(wire)
        var path = Path()
        for run in runs {
            path.move(to: run.vertical ? CGPoint(x: run.at, y: run.from) : CGPoint(x: run.from, y: run.at))
            path.addLine(to: run.vertical ? CGPoint(x: run.at, y: run.to) : CGPoint(x: run.to, y: run.at))
        }
        for corner in corners { path.addPath(corner) }
        return path
    }

    /// Runs that overlap on one line merged into the longest runs they make, so each piece of line is drawn once and its dots
    /// stay in step.
    static func merged(_ runs: [Run]) -> [Run] {
        var lines: [String: [Run]] = [:]
        for run in runs where run.to > run.from {
            lines["\(run.vertical)-\((run.at * 2).rounded())", default: []].append(run)
        }
        var out: [Run] = []
        for key in lines.keys.sorted() {
            var current: Run?
            for run in lines[key]!.sorted(by: { $0.from < $1.from }) {
                if var c = current, run.from <= c.to + 0.5 {
                    c.to = max(c.to, run.to)
                    current = c
                } else {
                    if let c = current { out.append(c) }
                    current = run
                }
            }
            if let c = current { out.append(c) }
        }
        return out
    }

    /// The box a step takes on the sheet: its words with the room round them.
    func box(of node: TrunkLayout.Node, in layout: TrunkLayout) -> CGRect {
        let top = titleY(node.row) - Space.s
        return CGRect(x: laneX(node.lane) - Space.m, y: top, width: width(of: node, in: layout),
                      height: wordsBottom(node.row) + Space.s - top)
    }

    /// Where a step's card opens. It never covers the step in progress, and it keeps off the opened step's neighbours when it
    /// can: it tries the right of the step, then the left (level with the step, then raised to end above `bottom`, the visible
    /// sheet's lower edge), then below the step, then above it. The first that covers no step wins; otherwise the one that keeps
    /// the step in progress clear and covers least, a neighbour counting most and a step that can start next.
    func cardOrigin(for node: TrunkLayout.Node, in layout: TrunkLayout, card: CGSize, bottom: CGFloat) -> CGPoint {
        let step = box(of: node, in: layout)
        let level = max(0, titleY(node.row) - Space.m - Space.hair)
        let raised = max(0, min(level, bottom - card.height - Space.s))
        let right = step.maxX + Space.l
        let left = step.minX - Space.l - card.width
        let under = min(max(Space.s, step.minX), width - card.width - Space.s)
        let candidates = [CGPoint(x: right, y: level), CGPoint(x: left, y: level), CGPoint(x: right, y: raised), CGPoint(x: left, y: raised),
                          CGPoint(x: under, y: step.maxY + Space.xs), CGPoint(x: under, y: step.minY - Space.xs - card.height)]
        let doing = layout.nodes.filter { $0.state == .doingNow && $0.id != node.id }.map { box(of: $0, in: layout) }
        // What else it would cover, by how much it matters: a neighbour most, then a step that can start, then any other step.
        let others = layout.nodes.filter { $0.id != node.id && $0.state != .doingNow }.map { other -> (CGRect, CGFloat) in
            let near = abs(other.row - node.row) <= 1 && abs(other.lane - node.lane) <= 1
            return (box(of: other, in: layout), near ? 4 : other.state == .canStart ? 2 : 1)
        }
        func covered(_ r: CGRect, _ boxes: [CGRect]) -> CGFloat {
            boxes.reduce(0) { sum, b in let i = r.intersection(b); return sum + (i.isNull ? 0 : i.width * i.height) }
        }
        var best: (origin: CGPoint, cost: CGFloat)?
        for c in candidates {
            let r = CGRect(origin: c, size: card)
            guard r.minX >= Space.s, r.maxX <= width - Space.s, r.minY >= 0, r.maxY <= max(bottom, card.height + Space.s),
                  !r.intersects(step), covered(r, doing) == 0 else { continue }
            let cost = others.reduce(CGFloat(0)) { sum, o in let i = r.intersection(o.0); return sum + (i.isNull ? 0 : i.width * i.height * o.1) }
            if cost == 0 { return c }
            if best == nil || cost < best!.cost { best = (c, cost) }
        }
        if let best { return best.origin }
        // Nothing fits: beside the step on whichever side has room, raised to end above the edge.
        return CGPoint(x: right + card.width <= width - Space.s ? right : max(Space.s, left), y: raised)
    }
}

/// Step words as the tree sets them.
enum TrunkWords {
    /// A hyphen between two letters or digits ("USB-C", "3-D") made non-breaking, so a title never wraps as "USB- / C". For
    /// display only: the stored title is unchanged.
    static func display(_ text: String) -> String {
        text.replacingOccurrences(of: #"(?<=[\p{L}\p{N}])-(?=[\p{L}\p{N}])"#, with: "\u{2011}", options: .regularExpression)
    }
}

/// Counts the lines a step's words take at a width, the way the tree sets them: the title in body (semibold for the goal), the
/// line under it in note. It measures a little narrower than the real column, so a guess errs toward one line too many.
enum TrunkLines {
    static func count(_ node: TrunkLayout.Node, width: CGFloat, face: TypeFace = .system) -> TrunkFrame.Lines {
        let title = min(TrunkMetrics.titleLines, lines(TrunkWords.display(node.step.title), size: TypeStyle.body.size,
                                                       weight: node.isGoal ? .semibold : .regular, width: width, face: face))
        guard let meta = meta(node, width: width) else { return (title, 0) }
        let strong = node.state == .doingNow || node.state == .canStart
        return (title, min(TrunkMetrics.metaLines, lines(meta, size: TypeStyle.note.size, weight: strong ? .semibold : .regular, width: width, face: face)))
    }

    /// The line under a step, as drawn: the After line in full (it wraps; two names are always both named), "Can start", or
    /// "Doing now". Hyphens inside a word do not break.
    static func meta(_ node: TrunkLayout.Node, width: CGFloat) -> String? {
        node.meta.map { TrunkWords.display($0) }
    }

    static func lines(_ text: String, size: CGFloat, weight: NSFont.Weight, width: CGFloat, face: TypeFace = .system) -> Int {
        let font = face.nsFont(size: size, weight: weight)
        let rect = (text as NSString).boundingRect(with: NSSize(width: max(width - 4, 10), height: .greatestFiniteMagnitude),
                                                   options: [.usesLineFragmentOrigin], attributes: [.font: font])
        let line = font.ascender - font.descender + font.leading
        return max(1, Int((rect.height / line).rounded()))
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
    /// The open card's height as last drawn, so it can be placed to end above the sheet's edge.
    @State private var cardHeight: CGFloat = 260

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
                EmptyState(title: "No projects yet.", detail: "A project is a goal with steps, and what each step waits on. Make one and its tree grows here.",
                           action: EmptyState.Action(title: Verb.newProject) { model.openSheet(.new) })
                    .padding(.horizontal, TrunkMetrics.margin)
                    .padding(.top, Space.xl)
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
                // A narrower sheet packs the same steps into fewer, wider lanes.
                let lanes = TrunkFrame.laneCap(availableWidth: width)
                let fitted = model.layout(lanes: lanes) ?? real
                let drawn = model.previewLayout(lanes: lanes) ?? fitted
                if isSnapshot {
                    scene(drawn, real: fitted, project: project, width: width, visibleHeight: geo.size.height)
                        .frame(maxHeight: .infinity, alignment: .top).clipped()
                } else {
                    ScrollViewReader { proxy in
                        ScrollView([.horizontal, .vertical]) {
                            scene(drawn, real: fitted, project: project, width: width, visibleHeight: geo.size.height)
                        }
                        .scrollBounceBehavior(.basedOnSize)
                        // A card opened low on a long tree is brought into view whole.
                        .onChange(of: model.openStepID) { _, id in
                            guard id != nil else { return }
                            Task { @MainActor in withAnimation(Moves.spring(reduce: reduceMotion)) { proxy.scrollTo(Self.cardID) } }
                        }
                    }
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
                // Nothing done is not news: then the line says how many steps there are.
                Text(open == 0 ? "All \(total) done" : layout.doneCount == 0 ? "\(total) steps" : "\(layout.doneCount) of \(total) done")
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

    /// The open card's scroll id.
    static let cardID = "open-step-card"

    private func scene(_ shown: TrunkLayout, real: TrunkLayout, project: ProjectSummary, width: CGFloat, visibleHeight: CGFloat) -> some View {
        let frame = TrunkFrame(layout: shown, availableWidth: width) { node, textWidth in TrunkLines.count(node, width: textWidth, face: ink.face) }
        // A still shows only the sheet's height; a scrolling tree has room to its end, and scrolls the card into view.
        let visibleBottom = isSnapshot ? visibleHeight : max(visibleHeight, frame.height + TrunkMetrics.bottomRoom)
        let previewing = model.proposal != nil
        return VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topLeading) {
                Color.clear.contentShape(Rectangle()).onTapGesture { model.closeStep(); model.cancelAddAfter() }
                if shown.isEmpty {
                    emptyTree(project)
                } else {
                    Wires(frame: frame, layout: shown, adds: model.proposedAdds, removes: model.proposedRemoves)
                    if !previewing && !isSnapshot {
                        TopDrop(model: model, width: frame.width).offset(y: frame.nowY - TrunkMetrics.nowGap / 2)
                    }
                    NowLine(width: frame.width, visibleWidth: frame.visibleWidth, dotX: frame.nowDotX(shown),
                            dropping: !previewing && model.dropTarget == .top && model.dropVerdict(on: .top)?.isAllowed == true)
                        .offset(y: frame.nowY - TrunkMetrics.marker / 2)
                    ForEach(frame.labels) { spot in
                        // A label is never cut: one that does not fit is left off.
                        ViewThatFits(in: .horizontal) {
                            Text(spot.text).type(.note, .semibold).foregroundStyle(ink.secondary).lineLimit(1).fixedSize()
                            Color.clear.frame(width: 1, height: 1)
                        }
                        .frame(width: frame.nodeWidth - TrunkMetrics.titleInset, height: TrunkMetrics.labelHeight, alignment: .topLeading)
                        .offset(x: spot.x, y: spot.y)
                        .allowsHitTesting(false)
                    }
                    ForEach(frame.stubs) { spot in StubLine(spot: spot, width: frame.laneStep - TrunkMetrics.titleInset - Space.m) }
                    ForEach(shown.nodes) { node in
                        TrunkNodeView(model: model, node: node, width: frame.width(of: node, in: shown), selected: !previewing && model.openStepID == node.id,
                                  previewing: previewing)
                            .offset(x: frame.laneX(node.lane) - Space.m, y: frame.titleY(node.row) - TrunkNodeView.topPadding(node))
                            // Its drop hint and plus reach past its box: over the steps around it, never under them.
                            .zIndex(model.dropTarget == .step(node.id) || model.addingAfterID == node.id ? 1 : 0)
                    }
                    if !previewing, let id = model.addingAfterID, let node = shown.node(id) {
                        let box = frame.box(of: node, in: shown)
                        PlusLine(model: model, after: node.step.title, width: max(frame.nodeWidth, PlusLine.minWidth))
                            .offset(x: min(box.minX, frame.width - max(frame.nodeWidth, PlusLine.minWidth) - Space.s), y: box.maxY + Space.xs)
                            .transition(Moves.view(reduce: reduceMotion))
                            .zIndex(2)
                    }
                    if !previewing, let id = model.openStepID, let node = shown.node(id), let step = model.step(id), id > 0 {
                        let origin = frame.cardOrigin(for: node, in: shown, card: CGSize(width: ProjectStepCard.width, height: cardHeight),
                                                      bottom: visibleBottom)
                        ProjectStepCard(model: model, step: step, waitingOn: node.state == .waiting ? node.meta : nil)
                            .id(id)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { cardHeight = $0 }
                            .offset(x: origin.x, y: origin.y)
                            .transition(Moves.view(reduce: reduceMotion))
                        // Where the card is, laid out for real (an offset is not), so the scroll view can bring it into view.
                        Color.clear.frame(width: ProjectStepCard.width, height: cardHeight)
                            .padding(.leading, origin.x).padding(.top, origin.y)
                            .allowsHitTesting(false).accessibilityHidden(true)
                            .id(Self.cardID)
                    }
                }
            }
            // Not focusable: a focusable scene would count as focused for every control inside it, the card's included, and
            // light all their rings at once. Esc reaches the card and the preview through the app's own keys.
            .frame(width: frame.width, height: shown.isEmpty ? Height.regular * 3 : frame.height, alignment: .topLeading)
            .animation(Moves.spring(reduce: reduceMotion), value: model.openStepID)
            .animation(Moves.animation(reduce: reduceMotion), value: model.addingAfterID)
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
/// other way round (`task` waits on `after`). Wires that share a piece of line draw it once, its dots set from the sheet's own
/// grid, so lines that meet keep their dots in step; done pieces go on top.
private struct Wires: View {
    var frame: TrunkFrame
    var layout: TrunkLayout
    var adds: Set<StepLink>
    var removes: Set<StepLink>
    @Environment(\.ink) private var ink

    var body: some View {
        let ghosts = removes.compactMap { link -> Path? in
            guard let from = layout.node(link.after), let to = layout.node(link.task), to.row > from.row else { return nil }
            let wire = TrunkLayout.Wire(from: from.id, to: to.id, done: false, fromLane: from.lane, fromRow: from.row, toLane: to.lane,
                                        toRow: to.row, kind: .straight, route: from.lane == to.lane ? .straight : .rail(gap: to.row - 1, track: 0))
            return frame.wirePath(wire)
        }
        let added = layout.wires.filter { adds.contains(StepLink(task: $0.to, after: $0.from)) }
        let plain = layout.wires.filter { !adds.contains(StepLink(task: $0.to, after: $0.from)) }
        let ahead = plain.filter { !$0.done }.map(frame.pieces)
        let done = plain.filter(\.done).map(frame.pieces)
        Canvas { context, _ in
            let line = Stroke.focus
            func draw(_ pieces: [(runs: [TrunkFrame.Run], corners: [Path])], colour: Color, dotted: Bool) {
                let gridStep: CGFloat = 6
                for run in TrunkFrame.merged(pieces.flatMap(\.runs)) {
                    var path = Path()
                    path.move(to: run.vertical ? CGPoint(x: run.at, y: run.from) : CGPoint(x: run.from, y: run.at))
                    path.addLine(to: run.vertical ? CGPoint(x: run.at, y: run.to) : CGPoint(x: run.to, y: run.at))
                    let phase = run.from.truncatingRemainder(dividingBy: gridStep)
                    context.stroke(path, with: .color(colour), style: dotted
                        ? StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round, dash: [2, 4], dashPhase: phase)
                        : StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round))
                }
                var corners = Path()
                for corner in pieces.flatMap(\.corners) { corners.addPath(corner) }
                context.stroke(corners, with: .color(colour), style: dotted
                    ? StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round, dash: [2, 4])
                    : StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round))
            }
            draw(ahead, colour: ink.rule, dotted: true)
            draw(done, colour: ink.green, dotted: false)
            for wire in added {
                context.stroke(frame.wirePath(wire), with: .color(ink.accent),
                               style: StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round, dash: [5, 4]))
            }
            for path in ghosts {
                context.stroke(path, with: .color(ink.secondary.opacity(Opacity.disabled)),
                               style: StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round, dash: [6, 4]))
            }
        }
        .frame(width: frame.width, height: frame.height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The red line across the sheet, a dot where the done wire crosses it, and "You are here" at the trailing end.
private struct NowLine: View {
    var width: CGFloat
    /// "You are here" ends at the sheet's visible edge, even when the tree is wider and scrolls.
    var visibleWidth: CGFloat
    /// The dot's middle.
    var dotX: CGFloat
    /// A step dragged over the top of the tree would land here: the words say what a drop does.
    var dropping = false
    @Environment(\.ink) private var ink

    var body: some View {
        let dot: CGFloat = 8
        ZStack(alignment: .leading) {
            Rectangle().fill(ink.red).frame(height: Stroke.focus)
            Dot(color: ink.red, size: dot).offset(x: dotX - dot / 2)
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                Text(dropping ? "Drop to wait on nothing" : "You are here").type(.small, .semibold)
                    .foregroundStyle(dropping ? ink.accentText : ink.red).lineLimit(1).fixedSize()
                    .padding(.leading, Space.s)
                    .background(SheetFill())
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

/// One step: a marker, its title, and the line under it. Only the step in progress is raised, and it breathes. Click opens the
/// card; a can-start step's circle starts it in one click; right-click offers Start, Done and Not started. It can be dragged to
/// another project, and takes an idea dropped on it.
private struct TrunkNodeView: View {
    var model: ProjectsModel
    var node: TrunkLayout.Node
    var width: CGFloat
    var selected: Bool
    /// The tree is showing a proposal: nothing on it changes a step.
    var previewing = false
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false
    @State private var markerHover = false
    @State private var plusHover = false
    @FocusState private var plusFocused: Bool

    private var isNew: Bool { node.id < 0 }
    /// The opened step's accent tint: the prototype's selection, accent at 0.12.
    static let selectedTint = 0.12

    /// The room above a step's title inside its box: 4 for a settled row, 6 for an open one, as in the prototype.
    static func topPadding(_ node: TrunkLayout.Node) -> CGFloat {
        node.state == .done && node.isCompressed ? Space.xs : Space.xs + Space.hair
    }
    /// The room under a step's last line inside its box.
    static func bottomPadding(_ node: TrunkLayout.Node) -> CGFloat {
        node.state == .done && node.isCompressed ? Space.xs : Space.s
    }
    private var settled: Bool { node.state == .done && node.isCompressed }
    private var acts: Bool { !isNew && !previewing }
    /// Something dragged is over this step: what dropping it here would do, or why it would not.
    private var verdict: StepMove.Verdict? {
        guard acts, model.dropTarget == .step(node.id) else { return nil }
        return model.dropVerdict(on: .step(node.id))
    }
    private var targetedBinding: Binding<Bool> {
        Binding(get: { model.dropTarget == .step(node.id) }, set: { model.target(.step(node.id), $0) })
    }
    /// The plus shows under the pointer, on the opened step, while its line is open, and while it has the keyboard.
    private var showsPlus: Bool {
        acts && (hovering || plusHover || selected || plusFocused || model.addingAfterID == node.id)
    }

    var body: some View {
        nodeButton
            .overlay(alignment: .topLeading) { plus }
            .overlay(alignment: .bottomLeading) { dropHint }
            .modifier(NamedAction(name: "Add a step after \(node.step.title)", on: acts) { model.beginAddAfter(node.id) })
    }

    @ViewBuilder private var nodeButton: some View {
        let shape = RoundedRectangle(cornerRadius: ink.radius.control, style: .continuous)
        let drop = verdict?.isAllowed == true
        let button = Button {
            if !isNew { selected ? model.closeStep() : model.openStep(node.id) }
        } label: {
            face
                .padding(.horizontal, Space.m)
                .padding(.top, Self.topPadding(node))
                .padding(.bottom, Self.bottomPadding(node))
                .frame(width: width, alignment: .topLeading)
                // The opened step takes the accent tint, as the prototype's selected step does; hover stays the plain wash. It
                // sits over the raised card of the step in progress, so that one shows it too.
                .background(shape.fill(selected || drop ? ink.accent.opacity(Self.selectedTint) : (hovering ? ink.hover : .clear)))
                .background {
                    if node.state == .doingNow {
                        shape.fill(Color.clear).elevation(.floating, radius: ink.radius.control)
                    }
                }
                .overlay {
                    if isNew || drop {
                        shape.strokeBorder(ink.accent, style: StrokeStyle(lineWidth: Stroke.focus, dash: [5, 4]))
                    } else if node.state == .doingNow && !isSnapshot && !reduceMotion {
                        PulseEdge(shape: shape)
                    }
                }
                .contentShape(shape)
        }
        .buttonStyle(FaceStyle(radius: ink.radius.control, scales: false))
        .onHover { hovering = $0 }
        .overlay(alignment: .topLeading) { startHit }
        .help(node.step.title)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(node.step.title)
        .accessibilityValue(isNew ? "New step, \(node.state.word)" : node.state.word)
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

    /// The plus by a step: a new step after it, a new branch out of it. It sits on the box's trailing edge, level with the first
    /// line, in the room the box keeps past its words and the gap to the next lane, so it never moves or covers anything.
    @ViewBuilder private var plus: some View {
        if acts {
            let line = settled ? TrunkMetrics.settledLine : TrunkMetrics.bodyLine
            IconButton(icon: "plus", label: "Add a step after \(node.step.title)", help: "Add a step after this one") {
                model.beginAddAfter(node.id)
            }
            .focused($plusFocused)
            .onHover { plusHover = $0 }
            .opacity(showsPlus ? 1 : 0)
            .allowsHitTesting(showsPlus)
            .accessibilityHidden(!showsPlus)
            .animation(Moves.hover, value: showsPlus)
            .offset(x: width - Height.compact / 2, y: Self.topPadding(node) + line / 2 - Height.compact / 2)
        }
    }

    /// Under a step something is dragged over: "After <this step>" where it would land, or why it can't.
    @ViewBuilder private var dropHint: some View {
        if let verdict {
            Text(verdict.refusal?.words ?? "After \(Self.hintTitle(node.step.title))")
                .type(.note, .semibold)
                .foregroundStyle(verdict.isAllowed ? ink.accentText : ink.secondary)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, Space.s)
                .frame(height: Self.hintHeight)
                .elevation(.floating, radius: ink.radius.compact)
                .padding(.leading, Space.m + TrunkMetrics.titleInset - Space.s)
                // On the box's lower edge: in its own bottom padding and the air before the next row, so it covers neither this
                // step's words nor the next row's.
                .offset(y: Self.hintHeight - Space.s)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    static let hintHeight: CGFloat = TrunkMetrics.settledLine

    /// A long title cut for the drop hint, so it stays short.
    static func hintTitle(_ title: String) -> String {
        title.count <= 32 ? title : String(title.prefix(31)).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// A can-start step's circle is its Start: one click and it is Doing now. 28 square round the 16 circle, the smallest hit.
    @ViewBuilder private var startHit: some View {
        if acts && node.state == .canStart && !isSnapshot {
            let hit = Height.compact
            Button { model.start(node.id) } label: {
                Circle().fill(markerHover ? ink.accent.opacity(0.18) : .clear)
                    .frame(width: TrunkMetrics.marker, height: TrunkMetrics.marker)
                    .frame(width: hit, height: hit)
                    .contentShape(Rectangle())
            }
            .buttonStyle(FaceStyle(radius: hit / 2, scales: false))
            .onHover { markerHover = $0 }
            .help("\(Verb.start), doing it now")
            .accessibilityLabel("\(Verb.start) \(node.step.title)")
            .offset(x: Space.m + TrunkMetrics.marker / 2 - hit / 2,
                    y: Self.topPadding(node) + Space.hair + TrunkMetrics.marker / 2 - hit / 2)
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
    }

    private var face: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(alignment: .top, spacing: Space.s + Space.hair) {
                StepMarker(state: node.state, isGoal: node.isGoal)
                // Titles wrap and are never cut, except a settled one, which keeps to its one line (the title is the tooltip).
                Text(TrunkWords.display(node.step.title))
                    .type(settled ? .note : .body, node.isGoal ? .semibold : .regular)
                    .foregroundStyle(node.state == .done ? ink.secondary : ink.primary)
                    .lineLimit(settled ? 1 : TrunkMetrics.titleLines)
                    .truncationMode(.tail)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let meta {
                Text(meta)
                    .type(.note, emphasised ? .semibold : .regular)
                    .foregroundStyle(emphasised ? ink.accentText : ink.secondary)
                    .lineLimit(TrunkMetrics.metaLines)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, TrunkMetrics.titleInset)
            }
        }
    }

    private var meta: String? {
        guard let line = TrunkLines.meta(node, width: TrunkFrame.textWidth(nodeWidth: width)) else { return isNew ? "New step" : nil }
        return Self.keepTogether(isNew ? "New step · \(line)" : line)
    }

    /// "and 2 more" never breaks across lines.
    static func keepTogether(_ line: String) -> String {
        line.replacingOccurrences(of: #" and (\d+) more$"#, with: " and\u{00A0}$1\u{00A0}more", options: .regularExpression)
    }

    /// Doing now and Can start read in accent, semibold, as in the prototype: where you are, and what you can pick up next.
    private var emphasised: Bool { node.state == .doingNow || node.state == .canStart }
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

/// A soft accent ring that leaves the marker of the step in progress and fades as it grows. The ring's frame grows, not its
/// scale, so its line stays `Stroke.ring` thin all the way out. It draws behind the marker and takes no room. Never drawn in
/// pictures or under Reduce Motion (the caller leaves it out), and it stops while the window is in the background.
private struct PulseRing<S: InsettableShape>: View {
    var shape: S
    @Environment(\.ink) private var ink
    @Environment(\.controlActiveState) private var activeState

    /// How far the ring travels past the marker's edge, on each side.
    static var reach: CGFloat { TrunkMetrics.marker * 0.6 }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: activeState == .inactive)) { context in
            let p = Pulse.eased(context.date)
            let size = TrunkMetrics.marker + 2 * Self.reach * p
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

/// The circle in front of a step: ticked green when done, a ringed dot while in progress (with its pulse), an accent ring when
/// it can start, a dashed ring while it waits. The goal is a rounded square. Filled with the sheet so a wire ends behind it.
private struct StepMarker: View {
    @Environment(\.ink) private var ink
    var state: TrunkLayout.NodeState
    var isGoal: Bool

    var body: some View {
        Group {
            if isGoal {
                MarkerFace(shape: RoundedRectangle(cornerRadius: ink.radius.compact - 2, style: .continuous), state: state)
            } else {
                MarkerFace(shape: Circle(), state: state)
            }
        }
        .frame(width: TrunkMetrics.marker, height: TrunkMetrics.marker)
        .padding(.top, Space.hair)
        .accessibilityHidden(true)
    }
}

/// A step's mark, shared by the tree and the card's After and Unlocks rows so both say the same thing.
struct MarkerFace<S: InsettableShape>: View {
    var shape: S
    var state: TrunkLayout.NodeState
    /// Only the tree's own marker pulses.
    var pulses = true
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
        .background {
            if pulses && state == .doingNow && !isSnapshot && !reduceMotion { PulseRing(shape: shape) }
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
        let shape = RoundedRectangle(cornerRadius: ink.radius.compact, style: .continuous)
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

/// The top of the tree, round the now line: a step dropped here waits on nothing in the project. It takes only drops; clicks
/// go through to the sheet under it.
private struct TopDrop: View {
    var model: ProjectsModel
    var width: CGFloat
    @Environment(\.ink) private var ink

    var body: some View {
        let on = model.dropTarget == .top && model.dropVerdict(on: .top)?.isAllowed == true
        RoundedRectangle(cornerRadius: ink.radius.control, style: .continuous)
            .fill(on ? ink.accent.opacity(TrunkNodeView.selectedTint) : .clear)
            .padding(.horizontal, TrunkMetrics.margin - Space.m)
            .frame(width: width, height: TrunkMetrics.nowGap)
            .contentShape(Rectangle())
            .onDrop(of: [.plainText], isTargeted: Binding(get: { model.dropTarget == .top }, set: { model.target(.top, $0) })) { providers in
                guard model.dropVerdict(on: .top)?.isAllowed == true else { return false }
                return model.receive(providers) { _ in model.dropOnTop() }
            }
            .accessibilityHidden(true)
    }
}

/// The plus's line under a step: type a new step's title; Return adds it after that step, Esc closes the line.
private struct PlusLine: View {
    static let minWidth: CGFloat = 260
    var model: ProjectsModel
    var after: String
    var width: CGFloat
    @Environment(\.ink) private var ink

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s + Space.hair) {
            Circle().strokeBorder(ink.secondary, style: StrokeStyle(lineWidth: Stroke.focus, dash: [3, 2.5]))
                .frame(width: TrunkMetrics.marker, height: TrunkMetrics.marker)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 }
                .accessibilityHidden(true)
            AddLine(placeholder: "A step after this one", label: "Add a step after \(after)",
                    onCancel: { model.cancelAddAfter() }) { model.addAfterFromPlus($0) }
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, Space.s)
        .frame(width: width, alignment: .leading)
        .elevation(.floating, radius: ink.radius.control)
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
