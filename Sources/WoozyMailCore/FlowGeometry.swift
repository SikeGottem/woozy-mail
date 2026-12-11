// Places a FlowLayout on a sheet, across (left to right) or down (top to bottom): card frames and ports, each level lined up with what it joins, and every wire as a right-angled polyline through its own channel in the gaps between levels.
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// Which way a flow runs: across, left to right (columns are depth), or down, top to bottom (rows are depth).
public enum FlowAxis: String, Hashable, Sendable, CaseIterable {
    case horizontal
    case vertical
}

/// The flow's measurements. The view passes its own tokens; the defaults are the design's.
public struct FlowMetrics: Hashable, Sendable {
    /// Room round the whole flow.
    public var padding: CGFloat = 40
    /// A card's width is picked from the sheet's width between these.
    public var minCardWidth: CGFloat = 240
    public var maxCardWidth: CGFloat = 296
    /// The least gap between two columns, where wires turn.
    public var columnGap: CGFloat = 68
    /// Between two cards in a column.
    public var rowGap: CGFloat = 22
    /// Between a card and a wire passing through its column, and between two such wires.
    public var passGap: CGFloat = 18
    public var passSpacing: CGFloat = 12
    /// Two wires' channels in one gap sit this far apart, and no nearer than `channelMargin` to a column.
    public var channelSpacing: CGFloat = 12
    public var channelMargin: CGFloat = 24
    /// From a card's top to the middle of its first line, where its ports sit.
    public var portOffset: CGFloat = 22
    /// A stage: its padding above and below, its header line and each row.
    public var stageTop: CGFloat = 11
    public var stageHeader: CGFloat = 22
    public var stageRow: CGFloat = 38
    public var stageBottom: CGFloat = 8
    /// A stage of more rows than this shows `stageShown` of them and a "more" row, until it is opened.
    public var stageLimit = 4
    public var stageShown = 3

    public init() {}
}

/// A stage as it is drawn: which rows show, and the line under them.
public struct StageShape: Hashable, Sendable {
    public enum Toggle: Hashable, Sendable {
        /// "2 more · Show all"
        case more(Int)
        /// "Show fewer"
        case fewer
    }

    /// Every step is done and the stage is closed: only its header shows, "3 steps done".
    public var folded: Bool
    /// The steps shown as rows, in order.
    public var rows: [Int]
    public var toggle: Toggle?

    /// A stage's shape. `open`: the person opened it (Show all, or a folded done stage clicked open).
    public static func of(_ card: FlowLayout.Card, open: Bool, metrics: FlowMetrics) -> StageShape {
        let all = card.stepIDs
        if card.isDone && !open { return StageShape(folded: true, rows: [], toggle: nil) }
        if all.count > metrics.stageLimit {
            return open ? StageShape(folded: false, rows: all, toggle: .fewer)
                : StageShape(folded: false, rows: Array(all.prefix(metrics.stageShown)), toggle: .more(all.count - metrics.stageShown))
        }
        return StageShape(folded: false, rows: all, toggle: card.isDone ? .fewer : nil)
    }

    public func height(_ m: FlowMetrics) -> CGFloat {
        let lines = rows.count + (toggle == nil ? 0 : 1)
        return m.stageTop + m.stageHeader + CGFloat(lines) * m.stageRow + (lines > 0 ? m.stageBottom : m.stageTop)
    }

    /// The top of row `index` (a step row, or the toggle line after them) inside the card.
    public static func rowTop(_ index: Int, _ m: FlowMetrics) -> CGFloat { m.stageTop + m.stageHeader + CGFloat(index) * m.stageRow }
}

/// Where everything of a flow sits at one sheet width.
public struct FlowGeometry: Hashable, Sendable {
    /// A wire as drawn: a right-angled polyline from the source card's trailing port to the target's leading port.
    public struct Wire: Identifiable, Hashable, Sendable {
        public var link: FlowLayout.Link
        public var points: [CGPoint]
        /// For each gap it turns in: the gap and the bus it is part of there. Wires on one bus share their channel on purpose.
        public var buses: [Int: Int]
        public var id: String { link.id }
    }

    /// Which way the flow runs.
    public var axis: FlowAxis
    public var cardWidth: CGFloat
    /// The whole drawing, padding included. Never narrower than the sheet.
    public var size: CGSize
    public var frames: [String: CGRect]
    /// Where each link crosses a level it passes through (y when the flow runs across, x when it runs down), by link id and level.
    public var passes: [String: [Int: CGFloat]]
    public var wires: [Wire]
    /// Where each level (a column across, a row down) starts and ends along the flow: x across, y down.
    public var levelStart: [CGFloat]
    public var levelEnd: [CGFloat]
    public var metrics: FlowMetrics

    /// The left edge of each column; the top of each row when the flow runs down.
    public var columnX: [CGFloat] { levelStart }

    public func frame(_ cardID: String) -> CGRect? { frames[cardID] }
    /// Where wires come into a card: the middle of its first line on its leading edge across, the middle of its top edge down.
    public func inPort(_ cardID: String) -> CGPoint? {
        frames[cardID].map { axis == .horizontal ? CGPoint(x: $0.minX, y: $0.minY + metrics.portOffset) : CGPoint(x: $0.midX, y: $0.minY) }
    }
    /// Where wires leave a card: its trailing edge across, the middle of its bottom edge down.
    public func outPort(_ cardID: String) -> CGPoint? {
        frames[cardID].map { axis == .horizontal ? CGPoint(x: $0.maxX, y: $0.minY + metrics.portOffset) : CGPoint(x: $0.midX, y: $0.maxY) }
    }

    /// `height` gives the height of a step or outside card at `cardWidth` (the view measures its words); a stage's height comes
    /// from its shape (`openStages` holds the stages opened by hand).
    ///
    /// Everything is worked out along the flow (`main`: x across, y down) and across it (`cross`: y across, x down), then turned
    /// into points, so both ways keep the same routing: a level's slots side by side across it, each bus in its own channel in
    /// the gap between two levels. Cards keep their natural size either way; nothing is rotated.
    public init(layout: FlowLayout, availableWidth: CGFloat, axis: FlowAxis = .horizontal, metrics m: FlowMetrics = FlowMetrics(),
                openStages: Set<String> = [], height: (FlowLayout.Card, CGFloat) -> CGFloat) {
        metrics = m
        self.axis = axis
        let across = axis == .horizontal
        let columns = layout.columns
        let count = columns.count
        let cards = Dictionary(uniqueKeysWithValues: layout.cards.map { ($0.id, $0) })
        let linkByID = Dictionary(uniqueKeysWithValues: layout.links.map { ($0.id, $0) })

        // Channels per gap depend only on which links meet there, so the gaps can be set first.
        let gapPieces = FlowLayout.pieces(columns, links: layout.links, columnOf: { cards[$0]!.column })
        var pieceLinks: [[String]] = Array(repeating: [], count: max(count - 1, 0))
        for link in layout.links {
            let a = cards[link.from]!.column, b = cards[link.to]!.column
            guard b > a else { continue }
            for col in a..<b { pieceLinks[col].append(link.id) }
        }
        let busesByGap = gapPieces.indices.map { Self.buses(gapPieces[$0], links: pieceLinks[$0].map { linkByID[$0]! }) }
        let gaps = busesByGap.map { buses in
            let channels = CGFloat(max(buses.count, 1))
            return max(m.columnGap, 2 * m.channelMargin + (channels - 1) * m.channelSpacing)
        }
        // A card's width: across, from the columns and the sheet; down, from the level with the most cards side by side.
        let width: CGFloat
        if count == 0 {
            width = m.maxCardWidth
        } else if across {
            let room = availableWidth - 2 * m.padding - gaps.reduce(0, +)
            width = min(m.maxCardWidth, max(m.minCardWidth, (room / CGFloat(count)).rounded(.down)))
        } else {
            let widest = columns.map { col in col.filter { if case .card = $0 { true } else { false } }.count }.max() ?? 1
            let room = availableWidth - 2 * m.padding - CGFloat(max(widest - 1, 0)) * m.rowGap
            width = min(m.maxCardWidth, max(m.minCardWidth, (room / CGFloat(max(widest, 1))).rounded(.down)))
        }
        cardWidth = width

        // Each card's height, then its size along the flow and across it.
        var heights: [String: CGFloat] = [:]
        for card in layout.cards {
            heights[card.id] = card.kind == .stage
                ? StageShape.of(card, open: openStages.contains(card.id), metrics: m).height(m)
                : height(card, width).rounded(.up)
        }
        func h(_ s: Slot) -> CGFloat {
            guard case .card(let id) = s else { return 0 }
            return across ? heights[id]! : width
        }
        func length(_ id: String) -> CGFloat { across ? width : heights[id]! }
        func anchor(_ s: Slot) -> CGFloat { if case .card = s { across ? m.portOffset : width / 2 } else { 0 } }
        func gap(_ a: Slot, _ b: Slot) -> CGFloat {
            switch (a, b) {
            case (.card, .card): m.rowGap
            case (.pass, .pass): m.passSpacing
            default: m.passGap
            }
        }
        // Levels along the flow: across every column is a card wide; down, a row is as tall as its tallest card.
        var starts: [CGFloat] = [], ends: [CGFloat] = []
        var main = m.padding
        for col in 0..<count {
            let extent = across ? width : (columns[col].compactMap { slot -> CGFloat? in
                if case .card(let id) = slot { heights[id] } else { nil }
            }.max() ?? 0)
            starts.append(main)
            ends.append(main + extent)
            main += extent + (col < gaps.count ? gaps[col] : 0)
        }
        levelStart = starts
        levelEnd = ends

        var before: [Slot: [Slot]] = [:], after: [Slot: [Slot]] = [:]
        for g in gapPieces { for (l, r) in g { after[l, default: []].append(r); before[r, default: []].append(l) } }
        // `top` is where each slot starts across the flow.
        var top: [Slot: CGFloat] = [:]
        for col in columns {
            var y: CGFloat = 0
            for (i, s) in col.enumerated() {
                top[s] = y
                y += h(s) + (i + 1 < col.count ? gap(s, col[i + 1]) : 0)
            }
        }
        func place(_ col: [Slot], toward: (Slot) -> [Slot]) {
            guard !col.isEmpty else { return }
            var offsets: [CGFloat] = []
            var s: CGFloat = 0
            for (i, slot) in col.enumerated() {
                offsets.append(s)
                s += h(slot) + (i + 1 < col.count ? gap(slot, col[i + 1]) : 0)
            }
            var wanted: [CGFloat] = []
            var weights: [CGFloat] = []
            for (i, slot) in col.enumerated() {
                let ns = toward(slot)
                if ns.isEmpty {
                    wanted.append(top[slot]! - offsets[i])
                    weights.append(0.01)
                } else {
                    let mean = ns.map { top[$0]! + anchor($0) }.reduce(0, +) / CGFloat(ns.count)
                    wanted.append(mean - anchor(slot) - offsets[i])
                    weights.append(CGFloat(ns.count))
                }
            }
            let z = Self.isotonic(wanted, weights: weights)
            for (i, slot) in col.enumerated() { top[slot] = z[i] + offsets[i] }
        }
        for _ in 0..<6 {
            for c in 1..<max(count, 1) { place(columns[c], toward: { before[$0] ?? [] }) }
            for c in stride(from: count - 2, through: 0, by: -1) { place(columns[c], toward: { after[$0] ?? [] }) }
        }
        for c in 0..<count { place(columns[c], toward: { (before[$0] ?? []) + (after[$0] ?? []) }) }
        // Small jogs read as mistakes: anything that can sit level with something it joins, without crowding its level, does.
        for _ in 0..<2 {
            for col in columns {
                for (i, slot) in col.enumerated() {
                    let ns = (before[slot] ?? []) + (after[slot] ?? [])
                    let low = i > 0 ? top[col[i - 1]]! + h(col[i - 1]) + gap(col[i - 1], slot) : -CGFloat.infinity
                    let high = i + 1 < col.count ? top[col[i + 1]]! - gap(slot, col[i + 1]) - h(slot) : CGFloat.infinity
                    let here = top[slot]!
                    let options = ns.map { top[$0]! + anchor($0) - anchor(slot) }
                        .filter { $0 >= low - 0.01 && $0 <= high + 0.01 && abs($0 - here) > 0.01 && abs($0 - here) < m.rowGap * 2 }
                    // Only when it makes more of its links level than it unmakes.
                    func level(_ t: CGFloat) -> Int { ns.count { abs(top[$0]! + anchor($0) - (t + anchor(slot))) < 0.5 } }
                    if let best = options.min(by: { abs($0 - here) < abs($1 - here) }), level(best) > level(here) { top[slot] = best }
                }
            }
        }
        // A link that passes through levels runs straight when it can: all its passes level with its source's port, or its target's.
        for link in layout.links {
            let a = cards[link.from]!.column, b = cards[link.to]!.column
            guard b - a > 1 else { continue }
            let ends = [top[.card(link.from)]! + anchor(.card(link.from)), top[.card(link.to)]! + anchor(.card(link.to))]
            for target in ends {
                let fits = ((a + 1)..<b).allSatisfy { c in
                    let col = columns[c]
                    guard let i = col.firstIndex(of: .pass(link.id, c)) else { return false }
                    let low = i > 0 ? top[col[i - 1]]! + h(col[i - 1]) + gap(col[i - 1], col[i]) : -CGFloat.infinity
                    let high = i + 1 < col.count ? top[col[i + 1]]! - gap(col[i], col[i + 1]) : CGFloat.infinity
                    return target >= low - 0.01 && target <= high + 0.01
                }
                if fits {
                    for c in (a + 1)..<b { top[.pass(link.id, c)] = target }
                    break
                }
            }
        }
        // Whole points, and the first slot at the padding.
        let least = top.values.min() ?? 0
        for key in top.keys { top[key] = (top[key]! - least).rounded() + m.padding }

        /// A point from its place along the flow and across it.
        func point(_ along: CGFloat, _ cross: CGFloat) -> CGPoint { across ? CGPoint(x: along, y: cross) : CGPoint(x: cross, y: along) }
        var frames: [String: CGRect] = [:]
        var passes: [String: [Int: CGFloat]] = [:]
        for (c, col) in columns.enumerated() {
            for s in col {
                switch s {
                case .card(let id):
                    frames[id] = across ? CGRect(x: starts[c], y: top[s]!, width: width, height: heights[id]!)
                        : CGRect(x: top[s]!, y: starts[c], width: width, height: heights[id]!)
                case .pass(let id, _): passes[id, default: [:]][c] = top[s]!
                }
            }
        }
        self.frames = frames
        self.passes = passes
        let crossEnd = (columns.flatMap { $0 }.map { top[$0]! + h($0) }.max() ?? m.padding) + m.padding
        let mainEnd = (ends.last ?? m.padding) + m.padding
        size = across ? CGSize(width: max(availableWidth, mainEnd), height: crossEnd)
            : CGSize(width: max(availableWidth, crossEnd), height: mainEnd)

        // Wires, gap by gap: each bus in its own channel, in the order that crosses least.
        func y(_ s: Slot) -> CGFloat { top[s]! + anchor(s) }
        var turns: [String: [Int: (channel: CGFloat?, bus: Int)]] = [:]
        for g in gapPieces.indices {
            let pieces = gapPieces[g]
            let buses = busesByGap[g]
            let left = ends[g], right = starts[g + 1]
            let spans = buses.map { bus -> Span in
                let members = bus.map { pieces[$0] }
                let ys = members.flatMap { [y($0.0), y($0.1)] }
                return Span(lo: ys.min()!, hi: ys.max()!, lefts: Set(members.map { y($0.0) }), rights: Set(members.map { y($0.1) }),
                            straight: bus.count == 1 && abs(y(members[0].0) - y(members[0].1)) < 0.5)
            }
            let ordered = Self.channelOrder(spans)
            let channels = ordered.filter { !spans[$0].straight }
            let middle = (left + right) / 2
            var channelAt: [Int: CGFloat] = [:]
            for (k, b) in channels.enumerated() {
                channelAt[b] = middle + (CGFloat(k) - CGFloat(channels.count - 1) / 2) * m.channelSpacing
            }
            for (b, bus) in buses.enumerated() {
                for p in bus {
                    turns[pieceLinks[g][p], default: [:]][g] = (channelAt[b], b)
                }
            }
        }
        var wires: [Wire] = []
        for link in layout.links {
            let a = cards[link.from]!.column, b = cards[link.to]!.column
            guard b > a else { continue }
            var points: [CGPoint] = []
            var buses: [Int: Int] = [:]
            var at = y(.card(link.from))
            points.append(point(starts[a] + length(link.from), at))
            for col in (a + 1)...b {
                let next = col == b ? y(.card(link.to)) : y(.pass(link.id, col))
                let turn = turns[link.id]![col - 1]!
                buses[col - 1] = turn.bus
                if let cx = turn.channel {
                    points.append(point(cx, at))
                    points.append(point(cx, next))
                }
                points.append(point(starts[col], next))
                if col < b { points.append(point(ends[col], next)) }
                at = next
            }
            wires.append(Wire(link: link, points: Self.simplified(points), buses: buses))
        }
        self.wires = wires
    }

    typealias Slot = FlowLayout.Slot

    /// A bus's reach in a gap: the ys it joins on each side.
    struct Span {
        var lo: CGFloat
        var hi: CGFloat
        var lefts: Set<CGFloat>
        var rights: Set<CGFloat>
        /// One link with both ends level: it needs no channel.
        var straight: Bool
    }

    /// Pieces in one gap gathered into buses (indexes into `pieces`). Pieces that share an end are one bus when every left end
    /// they reach joins every right end (nothing can be misread); otherwise each right end is its own bus. Ghosts never share.
    static func buses(_ pieces: [(Slot, Slot)], links: [FlowLayout.Link]) -> [[Int]] {
        var parent = Array(pieces.indices)
        func root(_ i: Int) -> Int { parent[i] == i ? i : root(parent[i]) }
        for i in pieces.indices {
            for j in pieces.indices where j > i && links[i].isGhost == links[j].isGhost && !links[i].isGhost {
                if pieces[i].0 == pieces[j].0 || pieces[i].1 == pieces[j].1 { parent[root(j)] = root(i) }
            }
        }
        var groups: [Int: [Int]] = [:]
        for i in pieces.indices { groups[root(i), default: []].append(i) }
        var out: [[Int]] = []
        for key in groups.keys.sorted() {
            let members = groups[key]!
            let lefts = Set(members.map { pieces[$0].0 }), rights = Set(members.map { pieces[$0].1 })
            if members.count == lefts.count * rights.count {
                out.append(members)
            } else {
                var byRight: [Slot: [Int]] = [:]
                var order: [Slot] = []
                for i in members {
                    if byRight[pieces[i].1] == nil { order.append(pieces[i].1) }
                    byRight[pieces[i].1, default: []].append(i)
                }
                out += order.map { byRight[$0]! }
            }
        }
        return out
    }

    /// The left-to-right order of the buses' channels in one gap that crosses least, and never lets one wire end on another's
    /// line (a T that would read as a join) or run along it. Every order is tried for up to six channels; past that, swaps.
    static func channelOrder(_ spans: [Span]) -> [Int] {
        let start = spans.indices.sorted { (spans[$0].rights.min()!, spans[$0].lo, $0) < (spans[$1].rights.min()!, spans[$1].lo, $1) }
        func cost(_ order: [Int]) -> Int {
            var place: [Int: Int] = [:]
            for (k, b) in order.enumerated() { place[b] = k }
            var total = 0
            for (i, s) in spans.enumerated() {
                for (j, o) in spans.enumerated() where j != i && !o.straight {
                    // s's runs from the left column to its channel (or all the way, when straight), and from its channel on.
                    let oLeft = s.straight || place[j]! < place[i]!
                    let oRight = s.straight || place[j]! > place[i]!
                    for yy in s.lefts where oLeft { total += hit(yy, o, ownSide: o.lefts) }
                    for yy in s.rights where oRight { total += hit(yy, o, ownSide: o.rights) }
                    // A run along the same line as one of the other's runs on the other side.
                    if !s.straight {
                        if place[j]! < place[i]! { total += s.lefts.intersection(o.rights).isEmpty ? 0 : 1000 }
                        if place[j]! > place[i]! { total += s.rights.intersection(o.lefts).isEmpty ? 0 : 1000 }
                    }
                }
            }
            return total
        }
        /// A horizontal run at `y` meeting the vertical of bus `o`: 1 when it crosses, 1000 when it ends on o's line from outside.
        func hit(_ y: CGFloat, _ o: Span, ownSide: Set<CGFloat>) -> Int {
            if y > o.lo + 0.5 && y < o.hi - 0.5 { return 1 }
            if abs(y - o.lo) <= 0.5 || abs(y - o.hi) <= 0.5 { return ownSide.contains(y) ? 0 : 1000 }
            return 0
        }
        let channels = start.filter { !spans[$0].straight }
        let straight = start.filter { spans[$0].straight }
        var best = (cost: cost(start), order: channels)
        if channels.count <= 6 {
            func permute(_ done: [Int], _ left: [Int]) {
                if left.isEmpty {
                    let c = cost(done + straight)
                    if c < best.cost { best = (c, done) }
                    return
                }
                for (i, b) in left.enumerated() {
                    var rest = left
                    rest.remove(at: i)
                    permute(done + [b], rest)
                }
            }
            permute([], channels)
        } else {
            var order = channels
            var improved = true
            while improved {
                improved = false
                for i in order.indices {
                    for j in order.indices where j > i {
                        var next = order
                        next.swapAt(i, j)
                        let c = cost(next + straight)
                        if c < best.cost { best = (c, next); order = next; improved = true }
                    }
                }
            }
        }
        return best.order + straight
    }

    /// Weighted isotonic regression (pool adjacent violators): the non-decreasing values closest to `values`.
    static func isotonic(_ values: [CGFloat], weights: [CGFloat]) -> [CGFloat] {
        var blocks: [(value: CGFloat, weight: CGFloat, count: Int)] = []
        for (v, w) in zip(values, weights) {
            blocks.append((v, w, 1))
            while blocks.count > 1, blocks[blocks.count - 2].value > blocks[blocks.count - 1].value {
                let b = blocks.removeLast(), a = blocks.removeLast()
                let weight = a.weight + b.weight
                blocks.append(((a.value * a.weight + b.value * b.weight) / weight, weight, a.count + b.count))
            }
        }
        return blocks.flatMap { Array(repeating: $0.value, count: $0.count) }
    }

    /// Points with repeats and points in the middle of a straight run left out.
    static func simplified(_ points: [CGPoint]) -> [CGPoint] {
        var out: [CGPoint] = []
        for p in points {
            if let last = out.last, abs(last.x - p.x) < 0.01, abs(last.y - p.y) < 0.01 { continue }
            if out.count >= 2 {
                let a = out[out.count - 2], b = out[out.count - 1]
                if (abs(a.x - b.x) < 0.01 && abs(b.x - p.x) < 0.01) || (abs(a.y - b.y) < 0.01 && abs(b.y - p.y) < 0.01) {
                    out[out.count - 1] = p
                    continue
                }
            }
            out.append(p)
        }
        return out
    }

    // MARK: Placing a step's card

    /// Where a floating card of `size` opens beside `target`: right of it, then left (level, then raised to end above `bottom`),
    /// then under, then over. It never covers `keepClear` (the step in progress) or the target, stays inside `bounds`, and
    /// otherwise covers as little of `others` as it can.
    public static func popoverOrigin(beside target: CGRect, size: CGSize, bounds: CGRect, bottom: CGFloat, keepClear: [CGRect],
                                     others: [CGRect], gap: CGFloat = 16) -> CGPoint {
        let level = max(bounds.minY, target.minY)
        let raised = max(bounds.minY, min(level, bottom - size.height - gap / 2))
        let right = target.maxX + gap
        let left = target.minX - gap - size.width
        let under = min(max(bounds.minX + gap / 2, target.minX), bounds.maxX - size.width - gap / 2)
        let candidates = [CGPoint(x: right, y: level), CGPoint(x: left, y: level), CGPoint(x: right, y: raised), CGPoint(x: left, y: raised),
                          CGPoint(x: under, y: target.maxY + gap / 2), CGPoint(x: under, y: target.minY - gap / 2 - size.height)]
        func area(_ r: CGRect, _ boxes: [CGRect]) -> CGFloat {
            boxes.reduce(0) { sum, b in let i = r.intersection(b); return sum + (i.isNull ? 0 : i.width * i.height) }
        }
        var best: (origin: CGPoint, cost: CGFloat)?
        for c in candidates {
            let r = CGRect(origin: c, size: size)
            guard r.minX >= bounds.minX, r.maxX <= bounds.maxX, r.minY >= bounds.minY, r.maxY <= max(bottom, bounds.minY + size.height),
                  !r.intersects(target), area(r, keepClear) == 0 else { continue }
            let cost = area(r, others)
            if cost == 0 { return c }
            if best == nil || cost < best!.cost { best = (c, cost) }
        }
        if let best { return best.origin }
        return CGPoint(x: right + size.width <= bounds.maxX ? right : max(bounds.minX, left), y: raised)
    }
}
