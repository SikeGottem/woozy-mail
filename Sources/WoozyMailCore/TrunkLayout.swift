// Lays out a project's steps as the Trunk: lanes, rows, the goal, the now line, right-angle wires routed through the gaps between rows, lane labels and entry stubs, plus its short words.
import Foundation

/// The Trunk, worked out from a project's steps so a view can draw it directly.
///
/// - Only steps that are not ideas and not skipped are drawn.
/// - The goal is the open sink with the longest chain behind it (ties: highest sort order, then highest id); if every sink is done,
///   the done sink with the longest chain.
/// - The trunk (lane 0) is the longest dependency chain ending at the goal. Every other step sits in a side chain; side chains are packed
///   left to right into lanes 1...(maxLanes - 1), sharing a lane when their rows do not overlap, and any overflow stacks in the last lane.
/// - Done steps whose every ancestor is done are *settled*: they pack at the top by dependency depth and are compressed. Every other step
///   sits below them at its dependency depth, so the now line falls between the last settled row and the first open one.
/// - No two steps share a lane and row: when the last lane overflows, later steps there move down a row (and what waits on them follows).
/// - Links in a loop already in the data are dropped deterministically (depth first in id order, the link back into the current path goes).
/// - A link another path already implies (A before C when A before B before C) is not drawn: it is kept in `impliedLinks`.
/// - A side chain keeps its lane clear for the wires that run along it (down to the trunk step it joins, from the row its first
///   step's wait starts), so a wire never runs past a step it has nothing to do with. A wire that cannot get through is a port:
///   not drawn, and the waiting step's After line names what it waits on.
/// - A step waiting on a task outside the project gets an entry stub above it; stubs never join a lane.
/// - A step can start when it is to do (not in progress) and everything it waits on is done (or skipped, which no longer blocks anything).
public struct TrunkLayout: Hashable, Sendable {
    public enum NodeState: String, Hashable, Sendable {
        case done
        case doingNow
        case canStart
        case waiting

        /// The status word the screen shows.
        public var word: String {
            switch self {
            case .done: "Done"
            case .doingNow: "Doing now"
            case .canStart: "Can start"
            case .waiting: "Waiting"
            }
        }
    }

    public struct Node: Identifiable, Hashable, Sendable {
        /// The step's id.
        public var id: Int
        public var step: ProjectStep
        /// 0 is the trunk.
        public var lane: Int
        public var row: Int
        public var state: NodeState
        /// The step the whole tree leads to. The goal still has its own state (usually waiting).
        public var isGoal: Bool
        /// A settled done step, packed tight above the now line.
        public var isCompressed: Bool
        public var isOnTrunk: Bool { lane == 0 }
        /// "After the calibration and the gripper" for a waiting step; nil otherwise.
        public var waitingText: String?
        /// The steps it waits on as the After line names them, the one to act on first.
        public var waitingNames: [String] = []
        /// The After line at its shortest. Two names are always both named, so this is `meta`: a narrow step wraps it.
        public var shortMeta: String? { meta }
        /// The line under the title: "Doing now", "Can start", the waiting text, or nil for a done step.
        public var meta: String? {
            switch state {
            case .done: nil
            case .doingNow: NodeState.doingNow.word
            case .canStart: NodeState.canStart.word
            case .waiting: waitingText ?? NodeState.waiting.word
            }
        }
    }

    /// How a wire bends. Wires run on right angles: a branch out turns just below its source, a join back just above its target,
    /// so no wire crosses a step's words.
    public enum WireKind: String, Hashable, Sendable {
        /// Same lane: one vertical line.
        case straight
        /// Target lane is right of the source: down a little from the source, across, then down into the target.
        case branchOut
        /// Target lane is left of the source: down the source's lane, across just above the target, then into it.
        case joinBack
    }

    /// Where a wire runs between its two steps.
    public enum Route: Hashable, Sendable {
        /// Down one lane.
        case straight
        /// Down the source's lane, across in the gap under row `gap` (between rows `gap` and `gap + 1`) on `track` (0 nearest
        /// the row above), then down the target's lane.
        case rail(gap: Int, track: Int)
        /// No clear way through without passing another step or running along another wire: left undrawn, and the waiting
        /// step's After line names what it waits on.
        case port
    }

    /// One dependency drawn: `to` waits on `from`.
    public struct Wire: Identifiable, Hashable, Sendable {
        public var from: Int
        public var to: Int
        /// The step it comes from is done: drawn solid, the rest dashed.
        public var done: Bool
        public var fromLane: Int
        public var fromRow: Int
        public var toLane: Int
        public var toRow: Int
        public var kind: WireKind
        public var route: Route = .straight
        /// Wires on one rail share a bus: one target fed from one side, or one source fanning out one way. Their across part is
        /// one line.
        public var bus: Int?
        public var id: String { "\(from)-\(to)" }

        public init(from: Int, to: Int, done: Bool, fromLane: Int, fromRow: Int, toLane: Int, toRow: Int, kind: WireKind,
                    route: Route = .straight, bus: Int? = nil) {
            self.from = from; self.to = to; self.done = done; self.fromLane = fromLane; self.fromRow = fromRow
            self.toLane = toLane; self.toRow = toRow; self.kind = kind; self.route = route; self.bus = bus
        }
    }

    /// A name over a side chain, drawn just above its first row. Packed lanes can hold several chains, so each chain has its own.
    public struct LaneLabel: Identifiable, Hashable, Sendable {
        public var lane: Int
        public var row: Int
        public var text: String
        /// The chain's steps, top to bottom.
        public var stepIDs: [Int]
        public var id: String { "\(lane)-\(row)" }
    }

    /// An entry stub above a step that waits on a task outside the project: "After the signage proof · Fernhill rebrand".
    public struct Stub: Identifiable, Hashable, Sendable {
        /// The outside task.
        public var externalID: Int
        /// The step in this project that waits on it.
        public var stepID: Int
        public var title: String
        public var projectName: String?
        public var done: Bool
        /// Lane and row of the step it sits above.
        public var lane: Int
        public var row: Int
        /// 0 for the first stub above this step, 1 for the next.
        public var index: Int
        public var text: String { TrunkLayout.stubText(title: title, projectName: projectName) }
        public var id: String { "\(externalID)>\(stepID)" }
    }

    public var nodes: [Node]
    public var wires: [Wire]
    /// Rail tracks in each gap: `gapTracks[g]` for the gap between rows g and g + 1 (0 when nothing crosses there).
    public var gapTracks: [Int]
    /// Links left undrawn because another path already implies them. They still hold: the data is unchanged.
    public var impliedLinks: [StepLink]
    public var laneLabels: [LaneLabel]
    public var stubs: [Stub]
    public var goalID: Int?
    /// The now line sits just below this row. nil: nothing is settled, so it sits above the first row.
    /// When every step is done it sits after the last row.
    public var nowLineAfterRow: Int?
    /// Rows above the now line, all compressed. Equal to `(nowLineAfterRow ?? -1) + 1`.
    public var compressedRowCount: Int
    public var rowCount: Int
    public var laneCount: Int
    /// Links in a loop already in the data that the layout leaves out.
    public var ignoredLinks: [StepLink]

    public var doneCount: Int { nodes.count(where: { $0.state == .done }) }
    public var canStartCount: Int { nodes.count(where: { $0.state == .canStart }) }
    public var goal: Node? { goalID.flatMap { node($0) } }
    public var isEmpty: Bool { nodes.isEmpty }

    public func node(_ id: Int) -> Node? { nodes.first { $0.id == id } }

    public init(detail: ProjectDetail, maxLanes: Int = 4) {
        self.init(steps: detail.steps, external: detail.external, maxLanes: maxLanes)
    }

    public init(steps allSteps: [ProjectStep], external: [ExternalStep] = [], maxLanes: Int = 4) {
        let laneCap = max(1, maxLanes)
        // Everything the steps may name, for status and titles; the drawn steps, in id order.
        var known: [Int: (title: String, status: StepStatus)] = [:]
        for e in external { known[e.id] = (e.title, e.status) }
        for s in allSteps { known[s.id] = (s.title, s.status) }
        let externalByID = Dictionary(external.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let drawn = allSteps.filter { !$0.isIdea && $0.status != .skipped }
            .reduce(into: [Int: ProjectStep]()) { if $0[$1.id] == nil { $0[$1.id] = $1 } }
        let ids = drawn.keys.sorted()
        let order: (Int, Int) -> Bool = { a, b in
            let x = drawn[a]!, y = drawn[b]!
            return x.sortOrder != y.sortOrder ? x.sortOrder < y.sortOrder : a < b
        }

        // Links between drawn steps, in id order, no self links or repeats; then loops broken depth first in id order.
        var deps: [Int: [Int]] = [:]
        for id in ids {
            var seen = Set<Int>()
            deps[id] = drawn[id]!.after.filter { $0 != id && drawn[$0] != nil && seen.insert($0).inserted }.sorted()
        }
        var ignored: [StepLink] = []
        var mark: [Int: Int] = [:] // 1 on the current path, 2 finished
        func visit(_ n: Int) {
            mark[n] = 1
            var kept: [Int] = []
            for d in deps[n]! {
                if mark[d] == 1 { ignored.append(StepLink(task: n, after: d)); continue }
                kept.append(d)
                if mark[d] == nil { visit(d) }
            }
            deps[n] = kept
            mark[n] = 2
        }
        for id in ids where mark[id] == nil { visit(id) }
        // Links another path already implies are left out of the drawing (and out of every placing decision below).
        var ancestors: [Int: Set<Int>] = [:]
        func ancestorsOf(_ n: Int) -> Set<Int> {
            if let known = ancestors[n] { return known }
            var all = Set<Int>()
            for d in deps[n]! { all.insert(d); all.formUnion(ancestorsOf(d)) }
            ancestors[n] = all
            return all
        }
        var implied: [StepLink] = []
        for id in ids {
            let direct = deps[id]!
            let kept = direct.filter { d in !direct.contains { $0 != d && ancestorsOf($0).contains(d) } }
            for d in direct where !kept.contains(d) { implied.append(StepLink(task: id, after: d)) }
            deps[id] = kept
        }
        let impliedSet = Set(implied)
        var dependents: [Int: [Int]] = [:]
        for id in ids { for d in deps[id]! { dependents[d, default: []].append(id) } }
        for id in ids { dependents[id] = (dependents[id] ?? []).sorted() }

        // A topological order (dependencies first), ties by sort order then id.
        var indegree = Dictionary(uniqueKeysWithValues: ids.map { ($0, deps[$0]!.count) })
        var ready = ids.filter { indegree[$0] == 0 }
        var topo: [Int] = []
        while !ready.isEmpty {
            ready.sort(by: order)
            let n = ready.removeFirst()
            topo.append(n)
            for m in dependents[n]! {
                indegree[m]! -= 1
                if indegree[m] == 0 { ready.append(m) }
            }
        }

        // Settled steps: done, with everything behind them done. Ideal rows: settled by depth, the rest below them by depth.
        var settled: [Int: Bool] = [:]
        var chain: [Int: Int] = [:] // steps in the longest chain ending here, itself included
        for n in topo {
            settled[n] = drawn[n]!.status == .done && deps[n]!.allSatisfy { settled[$0]! }
            chain[n] = 1 + (deps[n]!.map { chain[$0]! }.max() ?? 0)
        }
        var ideal: [Int: Int] = [:]
        for n in topo where settled[n]! { ideal[n] = deps[n]!.map { ideal[$0]! + 1 }.max() ?? 0 }
        let settledRows = (ideal.values.max() ?? -1) + 1
        for n in topo where !settled[n]! { ideal[n] = max(settledRows, deps[n]!.map { ideal[$0]! + 1 }.max() ?? 0) }

        // The goal, then the trunk back from it.
        let sinks = ids.filter { dependents[$0]!.isEmpty }
        let openSinks = sinks.filter { drawn[$0]!.isOpen }
        let goalRank: (Int, Int) -> Bool = { a, b in
            if chain[a]! != chain[b]! { return chain[a]! > chain[b]! }
            if drawn[a]!.sortOrder != drawn[b]!.sortOrder { return drawn[a]!.sortOrder > drawn[b]!.sortOrder }
            return a > b
        }
        let goalID = (openSinks.isEmpty ? sinks : openSinks).sorted(by: goalRank).first
        var lane: [Int: Int] = [:]
        if var at = goalID {
            lane[at] = 0
            while let next = deps[at]!.sorted(by: { a, b in chain[a]! != chain[b]! ? chain[a]! > chain[b]! : order(a, b) }).first {
                lane[next] = 0
                at = next
            }
        }

        // Lanes are worked out from the links alone, never from what is done, so starting or finishing a step never moves the
        // rest of the tree sideways: `depth` is a step's place in its longest chain of links, whatever its status.
        var depth: [Int: Int] = [:]
        for n in topo { depth[n] = deps[n]!.map { depth[$0]! + 1 }.max() ?? 0 }

        // Side chains: from the highest unplaced step, follow the first unplaced step that waits on it, as far as it goes.
        let byDepth: (Int, Int) -> Bool = { a, b in depth[a]! != depth[b]! ? depth[a]! < depth[b]! : order(a, b) }
        let byIdeal: (Int, Int) -> Bool = { a, b in ideal[a]! != ideal[b]! ? ideal[a]! < ideal[b]! : order(a, b) }
        var chains: [[Int]] = []
        var inChain = Set<Int>()
        for seed in ids.sorted(by: byDepth) where lane[seed] == nil && !inChain.contains(seed) {
            var c = [seed]
            inChain.insert(seed)
            while let next = dependents[c.last!]!.filter({ lane[$0] == nil && !inChain.contains($0) }).sorted(by: byDepth).first {
                c.append(next)
                inChain.insert(next)
            }
            chains.append(c)
        }

        // Chains that start higher, then join the trunk sooner, come first.
        func joinRow(_ c: [Int]) -> Int {
            dependents[c.last!]!.filter { lane[$0] == 0 }.map { depth[$0]! }.min() ?? Int.max
        }
        chains.sort { a, b in
            if depth[a[0]]! != depth[b[0]]! { return depth[a[0]]! < depth[b[0]]! }
            if joinRow(a) != joinRow(b) { return joinRow(a) < joinRow(b) }
            return a[0] < b[0]
        }

        // Each side chain takes a lane. With few chains every choice is tried; with many, each chain in turn takes the lane
        // that suits it best beside those before it. A choice is judged by the tree it draws with nothing done, so lanes never
        // depend on status: links left undrawn, lanes crossed, wires crossing, doubled rails, rows, and steps that wait on
        // nothing pushed below the first row.
        let sideLanes = laneCap > 1 ? Array(1..<laneCap) : [0]
        let trunk = ids.filter { lane[$0] == 0 }
        /// Only the chains `choice` names (the first ones) are drawn.
        func trial(_ choice: [Int], keepJoins: Bool) -> Int {
            var at: [Int: Int] = [:]
            for n in trunk { at[n] = 0 }
            for (i, l) in choice.enumerated() { for n in chains[i] { at[n] = l } }
            let groups = [trunk.sorted(by: byDepth)] + chains.prefix(choice.count)
            let r = Self.placeRows(groups: groups, lane: at, deps: deps, dependents: dependents, base: depth, topo: topo, keepJoins: keepJoins)
            let used = Set(r.map { Self.cell(at[$0.key]!, $0.value) })
            var ws: [Wire] = []
            for n in topo where at[n] != nil {
                for d in deps[n]! where at[d] != nil {
                    ws.append(Wire(from: d, to: n, done: false, fromLane: at[d]!, fromRow: r[d]!, toLane: at[n]!, toRow: r[n]!, kind: .straight))
                }
            }
            let rows = (r.values.max() ?? -1) + 1
            let routed = Self.route(ws, cells: used, rows: rows)
            // Weights: a row 40, a link left undrawn 60, each lane an across run spans 8, a crossing 30, a second rail in one
            // gap 25, each row a step that waits on nothing sits below the first 12
            // (60 more when that puts it just above the step that uses it), a step sitting on another chain's line 80, a
            // step right under an unlinked one 15.
            var score = rows * 40
            for w in routed.wires {
                switch w.route {
                case .port: score += 60
                case .rail: score += 8 * abs(w.toLane - w.fromLane)
                case .straight: break
                }
            }
            score += Self.crossings(routed.wires) * 30
            score += routed.gapTracks.map { max(0, $0 - 1) }.reduce(0, +) * 25
            for (n, y) in r where deps[n]!.isEmpty {
                score += y * 12
                // Sunk to just above the step that uses it, it reads as late work, not as something to pick up now.
                if y > 0, let use = dependents[n]!.compactMap({ r[$0] }).min(), y >= use - 1 { score += 60 }
            }
            // A step sitting between two linked steps of one lane reads as part of their line.
            for w in ws where w.fromLane == w.toLane {
                if (w.fromRow + 1..<max(w.fromRow + 1, w.toRow)).contains(where: { used.contains(Self.cell(w.fromLane, $0)) }) { score += 80 }
            }
            // A step right under one it has no link with, in one lane, reads a little as its next step.
            let byCell = Dictionary(uniqueKeysWithValues: r.map { (Self.cell(at[$0.key]!, $0.value), $0.key) })
            for (n, y) in r where y > 0 {
                if let above = byCell[Self.cell(at[n]!, y - 1)], !deps[n]!.contains(above) { score += 15 }
            }
            return score
        }
        // A few chains: every choice. More: each chain in turn takes its best lane beside those before it, then each chain
        // moves to a better lane while one is found.
        var best: (score: Int, choice: [Int], keep: Bool)?
        let combos = chains.isEmpty ? 1 : Int(pow(Double(sideLanes.count), Double(chains.count)))
        for keep in [true, false] {
            if combos <= 32 {
                var pick = Array(repeating: 0, count: chains.count)
                for _ in 0..<combos {
                    let c = pick.map { sideLanes[$0] }
                    let score = trial(c, keepJoins: keep)
                    if best == nil || score < best!.score { best = (score, c, keep) }
                    var i = chains.count - 1
                    while i >= 0 { pick[i] += 1; if pick[i] < sideLanes.count { break }; pick[i] = 0; i -= 1 }
                }
                continue
            }
            var c: [Int] = []
            for _ in chains.indices {
                var pick: (score: Int, lane: Int)?
                for l in sideLanes {
                    let score = trial(c + [l], keepJoins: keep)
                    if pick == nil || score < pick!.score { pick = (score, l) }
                }
                c.append(pick!.lane)
            }
            var score = trial(c, keepJoins: keep)
            for _ in 0..<4 {
                var moved = false
                for i in c.indices {
                    for l in sideLanes where l != c[i] {
                        var next = c
                        next[i] = l
                        let s = trial(next, keepJoins: keep)
                        if s < score { score = s; c = next; moved = true }
                    }
                }
                // Whole lanes swapped: a chain alone cannot leave a lane another fills.
                for perm in Self.orders(sideLanes) where perm != sideLanes {
                    let map = Dictionary(uniqueKeysWithValues: zip(sideLanes, perm))
                    let next = c.map { map[$0]! }
                    let s = trial(next, keepJoins: keep)
                    if s < score { score = s; c = next; moved = true }
                }
                if !moved { break }
            }
            if best == nil || score < best!.score { best = (score, c, keep) }
        }
        let choice = best?.choice ?? []
        let keepJoins = best?.keep ?? true
        var chainLane: [Int] = []
        for (i, c) in chains.enumerated() {
            for n in c { lane[n] = choice[i] }
            chainLane.append(choice[i])
        }

        // Final rows: settled steps first, packed at the top by depth so the now line holds; then the rest below them, the
        // trunk first, then each side chain in turn, as in the choosing above.
        var row: [Int: Int] = [:]
        let topoIdeal = topo.sorted(by: byIdeal)
        var taken = Set<[Int]>()
        for n in topoIdeal where settled[n]! {
            var r = deps[n]!.compactMap { row[$0].map { $0 + 1 } }.max() ?? 0
            while taken.contains([lane[n]!, r]) { r += 1 }
            row[n] = r
            taken.insert([lane[n]!, r])
        }
        let compressed = (row.values.max() ?? -1) + 1
        // Side chains go in the order their first open step comes, then the sooner they join the trunk.
        let openChains = chains.map { $0.filter { !settled[$0]! } }.filter { !$0.isEmpty }.sorted { a, b in
            if ideal[a[0]]! != ideal[b[0]]! { return ideal[a[0]]! < ideal[b[0]]! }
            if joinRow(a) != joinRow(b) { return joinRow(a) < joinRow(b) }
            return a[0] < b[0]
        }
        let openGroups = [ids.filter { lane[$0] == 0 && !settled[$0]! }.sorted(by: byIdeal)] + openChains
        row = Self.placeRows(groups: openGroups, lane: lane, deps: deps, dependents: dependents,
                             base: ideal.mapValues { max($0, compressed) }, topo: topo, placed: row, keepJoins: keepJoins)

        // States and words.
        func finished(_ id: Int) -> Bool {
            guard let k = known[id] else { return true }
            return k.status == .done || k.status == .skipped
        }
        let gridOrder: (Int, Int) -> Bool = { (row[$0]!, lane[$0]!, $0) < (row[$1]!, lane[$1]!, $1) }
        var states: [Int: NodeState] = [:]
        for n in ids {
            let s = drawn[n]!
            states[n] = switch s.status {
            case .done, .skipped: .done
            case .inProgress: .doingNow
            case .todo: s.after.filter { $0 != n && known[$0] != nil }.allSatisfy(finished) ? .canStart : .waiting
            }
        }
        var nodes: [Node] = []
        for n in topoIdeal.sorted(by: gridOrder) {
            let s = drawn[n]!
            let state = states[n]!
            // A task outside the project already has its entry stub drawn just above the step, so the step's own line names
            // only what it waits on inside the project, and says nothing when the outside task is all that holds it up. A link
            // another one implies is not named either. What can be acted on is named first: in progress, then can start.
            var seen = Set<Int>()
            let blocking = s.after.filter {
                $0 != n && known[$0] != nil && (externalByID[$0] == nil || drawn[$0] != nil) && !finished($0)
                    && !impliedSet.contains(StepLink(task: n, after: $0)) && seen.insert($0).inserted
            }
            let rank: (Int) -> Int = { states[$0] == .doingNow ? 0 : states[$0] == .canStart ? 1 : 2 }
            let named = blocking.sorted { a, b in
                if rank(a) != rank(b) { return rank(a) < rank(b) }
                guard let ra = row[a], let rb = row[b] else { return a < b }
                return (ra, lane[a]!, a) < (rb, lane[b]!, b)
            }
            let names = named.map { Self.shortTitle(known[$0]!.title) }.filter { !$0.isEmpty }
            nodes.append(Node(id: n, step: s, lane: lane[n]!, row: row[n]!, state: state, isGoal: n == goalID, isCompressed: settled[n]!,
                              waitingText: state == .waiting && !names.isEmpty ? Self.afterText(names) : nil,
                              waitingNames: state == .waiting ? names : []))
        }

        var wires: [Wire] = []
        for n in topoIdeal.sorted(by: gridOrder) {
            for d in deps[n]! {
                let kind: WireKind = lane[n]! == lane[d]! ? .straight : lane[n]! > lane[d]! ? .branchOut : .joinBack
                wires.append(Wire(from: d, to: n, done: drawn[d]!.status == .done, fromLane: lane[d]!, fromRow: row[d]!,
                                  toLane: lane[n]!, toRow: row[n]!, kind: kind))
            }
        }
        let rowCount = (row.values.max() ?? -1) + 1
        let routed = Self.route(wires, cells: Set(ids.map { Self.cell(lane[$0]!, row[$0]!) }), rows: rowCount)
        // A done step that has no clear way to the step after it needs no port: it holds nothing up.
        wires = routed.wires.filter { !($0.route == .port && $0.done) }

        // A side chain is named only when the name says something its steps do not: two or more steps, a short noun phrase they
        // all share a word with, and not just the tail of the first step you see under it.
        var labels: [LaneLabel] = []
        for (i, c) in chains.enumerated() where c.count >= 2 {
            guard let text = Self.laneLabel(drawn[c.last!]!.title) else { continue }
            let words = Set(Self.contentWords(text))
            guard c.allSatisfy({ !words.isDisjoint(with: Self.contentWords(drawn[$0]!.title)) }) else { continue }
            if let first = c.first(where: { !settled[$0]! }) {
                let tail = Self.contentWords(Self.shortTitle(drawn[first]!.title))
                if Array(tail.suffix(words.count)) == Self.contentWords(text) { continue }
            }
            labels.append(LaneLabel(lane: chainLane[i], row: row[c[0]]!, text: text, stepIDs: c))
        }
        labels.sort { ($0.row, $0.lane) < ($1.row, $1.lane) }

        var stubs: [Stub] = []
        for node in nodes {
            var seen = Set<Int>()
            var index = 0
            for e in node.step.after where drawn[e] == nil && seen.insert(e).inserted {
                guard let x = externalByID[e], !allSteps.contains(where: { $0.id == e }) else { continue }
                stubs.append(Stub(externalID: x.id, stepID: node.id, title: x.title, projectName: x.projectName,
                                  done: x.status == .done || x.status == .skipped, lane: node.lane, row: node.row, index: index))
                index += 1
            }
        }

        self.nodes = nodes
        self.wires = wires
        self.gapTracks = routed.gapTracks
        self.impliedLinks = implied
        self.laneLabels = labels
        self.stubs = stubs
        self.goalID = goalID
        self.nowLineAfterRow = compressed > 0 ? compressed - 1 : nil
        self.compressedRowCount = compressed
        self.rowCount = rowCount
        self.laneCount = (lane.values.max() ?? -1) + 1
        self.ignoredLinks = ignored
    }
}

// MARK: - Routing

extension TrunkLayout {
    /// Picks each wire's way through. A wire between lanes runs down its source's lane, across in one gap between rows, and down
    /// its target's lane; neither run down may pass another step. Into the trunk it crosses as late as it can (just above the
    /// trunk step), anywhere else as early as it can (just under the step it leaves). Across runs in one gap that share a target
    /// from one side, or a source in one direction, are one bus; buses that overlap take separate tracks. A wire with no clear
    /// way is a port.
    /// Rows for steps whose lanes are chosen. Groups are placed in turn (the trunk, then each side chain top to bottom): a step
    /// takes the first free row in its lane from its `base`, below what it waits on that is already placed. A chain keeps the
    /// rows of its lane clear between its steps, and from its last step down to the trunk step it joins, for the wires that run
    /// there, so a step placed later never sits on a chain's line. Then anything above what it waits on moves down, in order.
    static func placeRows(groups: [[Int]], lane: [Int: Int], deps: [Int: [Int]], dependents: [Int: [Int]], base: [Int: Int], topo: [Int],
                          placed: [Int: Int] = [:], keepJoins: Bool = true) -> [Int: Int] {
        var row = placed
        var used = Set(placed.compactMap { p in lane[p.key].map { cell($0, p.value) } })
        var kept = Set<Int>()
        func free(_ l: Int, _ y: Int) -> Bool { !used.contains(cell(l, y)) && !kept.contains(cell(l, y)) }
        func put(_ n: Int, from least: Int) {
            var y = max(least, base[n] ?? 0, deps[n]!.compactMap { row[$0].map { $0 + 1 } }.max() ?? 0)
            while !free(lane[n]!, y) { y += 1 }
            row[n] = y
            used.insert(cell(lane[n]!, y))
        }
        for group in groups {
            var previous: Int?
            for n in group {
                put(n, from: 0)
                if let p = previous, lane[p] == lane[n], row[n]! > row[p]! + 1 {
                    for y in (row[p]! + 1)..<row[n]! { kept.insert(cell(lane[n]!, y)) }
                }
                previous = n
            }
            if keepJoins, let last = group.last, lane[last]! > 0,
               let join = dependents[last]!.compactMap({ t in lane[t] == 0 ? row[t] : nil }).min(), join > row[last]! + 1 {
                for y in (row[last]! + 1)..<join { kept.insert(cell(lane[last]!, y)) }
            }
        }
        // What waits sits below what it waits on.
        for n in topo where row[n] != nil && placed[n] == nil {
            let need = deps[n]!.compactMap { row[$0].map { $0 + 1 } }.max() ?? 0
            guard row[n]! < need else { continue }
            used.remove(cell(lane[n]!, row[n]!))
            put(n, from: need)
        }
        return row
    }

    /// Where an across run in a gap meets another wire's run down a lane in that same gap.
    static func crossings(_ wires: [Wire]) -> Int {
        var downs: [(lane: Int, gap: Int, wire: Int)] = []
        for (i, w) in wires.enumerated() {
            switch w.route {
            case .straight: for g in w.fromRow..<max(w.fromRow, w.toRow) { downs.append((w.fromLane, g, i)) }
            case .rail(let gap, _):
                for g in w.fromRow..<max(w.fromRow, gap) { downs.append((w.fromLane, g, i)) }
                for g in (gap + 1)..<max(gap + 1, w.toRow) { downs.append((w.toLane, g, i)) }
            case .port: break
            }
        }
        var count = 0
        for (i, w) in wires.enumerated() {
            guard case .rail(let gap, _) = w.route else { continue }
            let lo = min(w.fromLane, w.toLane), hi = max(w.fromLane, w.toLane)
            count += downs.filter { $0.gap == gap && $0.lane > lo && $0.lane < hi && $0.wire != i }.count
        }
        return count
    }

    /// Every order of a few lanes, the given order first.
    static func orders(_ items: [Int]) -> [[Int]] {
        guard items.count > 1 else { return [items] }
        var out: [[Int]] = []
        for (i, first) in items.enumerated() {
            var rest = items
            rest.remove(at: i)
            for tail in orders(rest) { out.append([first] + tail) }
        }
        return out
    }

    /// One lane and row as a single key.
    static func cell(_ lane: Int, _ row: Int) -> Int { lane &* 4096 &+ row }

    /// The most lanes one across run may span.
    public static let maxAcross = 2

    static func route(_ wires: [Wire], cells: Set<Int>, rows: Int) -> (wires: [Wire], gapTracks: [Int]) {
        func clear(_ lane: Int, _ from: Int, _ to: Int) -> Bool {
            from > to || !(from...to).contains { cells.contains(cell(lane, $0)) }
        }
        var out = wires
        var byGap: [Int: [Int]] = [:]
        // What runs down each lane, by the stretch between one row and the next (stretch r: from row r down to row r + 1). A
        // wire turning across in gap g uses only the top of stretch g in its source's lane, and only the bottom of it in its
        // target's lane. Two wires may share a piece of a stretch only when they leave the same step or reach the same one
        // there; otherwise one would read as the other. A top and a bottom may share a stretch if the one that ends at the top
        // turns on the higher track: that is noted in `above`.
        enum Part { case full, top, bottom }
        var down: [Int: [(wire: Int, part: Part)]] = [:]
        var above: [(upper: Int, lower: Int)] = []
        func stretches(_ i: Int, gap: Int?) -> [(lane: Int, stretch: Int, part: Part)] {
            let w = wires[i]
            guard let g = gap else { return (w.fromRow..<w.toRow).map { (w.fromLane, $0, .full) } }
            return (w.fromRow...g).map { (w.fromLane, $0, $0 == g ? .top : .full) } + (g..<w.toRow).map { (w.toLane, $0, $0 == g ? .bottom : .full) }
        }
        func clash(_ i: Int, gap: Int?) -> (ok: Bool, above: [(Int, Int)]) {
            let w = wires[i]
            var order: [(Int, Int)] = []
            for cell in stretches(i, gap: gap) {
                for other in down[Self.cell(cell.lane, cell.stretch)] ?? [] {
                    let o = wires[other.wire]
                    if (o.from == w.from && o.fromLane == cell.lane) || (o.to == w.to && o.toLane == cell.lane) { continue }
                    switch (cell.part, other.part) {
                    case (.top, .bottom): order.append((i, other.wire))
                    case (.bottom, .top): order.append((other.wire, i))
                    default: return (false, [])
                    }
                }
            }
            return (true, order)
        }
        func take(_ i: Int, gap: Int?, _ order: [(Int, Int)]) {
            for cell in stretches(i, gap: gap) { down[Self.cell(cell.lane, cell.stretch), default: []].append((i, cell.part)) }
            above += order.map { (upper: $0.0, lower: $0.1) }
        }
        // Straight wires first (they have no choice), then the shortest crossings.
        let order = wires.indices.sorted { a, b in
            let x = wires[a], y = wires[b]
            let kx = (x.fromLane == x.toLane ? 0 : 1, x.toRow - x.fromRow, x.fromRow, x.fromLane)
            let ky = (y.fromLane == y.toLane ? 0 : 1, y.toRow - y.fromRow, y.fromRow, y.fromLane)
            return kx != ky ? kx < ky : a < b
        }
        for i in order {
            let w = wires[i]
            if w.fromLane == w.toLane {
                let c = clash(i, gap: nil)
                if clear(w.fromLane, w.fromRow + 1, w.toRow - 1) && c.ok {
                    out[i].route = .straight
                    take(i, gap: nil, c.above)
                } else {
                    out[i].route = .port
                }
                continue
            }
            // An across run longer than two lanes reads as a rule across the sheet, not a wire: the After line says it instead.
            guard abs(w.toLane - w.fromLane) <= maxAcross else {
                out[i].route = .port
                continue
            }
            let gaps = Array(w.fromRow..<w.toRow)
            let tries = w.toLane == 0 ? Array(gaps.reversed()) : gaps
            var placed = false
            for g in tries where clear(w.fromLane, w.fromRow + 1, g) && clear(w.toLane, g + 1, w.toRow - 1) {
                let c = clash(i, gap: g)
                guard c.ok else { continue }
                byGap[g, default: []].append(i)
                take(i, gap: g, c.above)
                placed = true
                break
            }
            if !placed { out[i].route = .port }
        }
        var gapTracks = Array(repeating: 0, count: max(rows - 1, 0))
        var nextBus = 0
        for g in byGap.keys.sorted() {
            let members = byGap[g]!
            // Buses: one target from one side, or one source one way.
            var parent = Dictionary(uniqueKeysWithValues: members.map { ($0, $0) })
            func root(_ i: Int) -> Int { parent[i] == i ? i : root(parent[i]!) }
            for a in members {
                for b in members where b > a {
                    let x = wires[a], y = wires[b]
                    let sameTarget = x.to == y.to && (x.fromLane < x.toLane) == (y.fromLane < y.toLane)
                    let sameSource = x.from == y.from && (x.toLane > x.fromLane) == (y.toLane > y.fromLane)
                    if sameTarget || sameSource { parent[root(b)] = root(a) }
                }
            }
            var buses: [Int: (lo: Int, hi: Int, members: [Int])] = [:]
            for i in members {
                let w = wires[i]
                let r = root(i)
                let lo = min(w.fromLane, w.toLane), hi = max(w.fromLane, w.toLane)
                if let b = buses[r] { buses[r] = (min(b.lo, lo), max(b.hi, hi), b.members + [i]) } else { buses[r] = (lo, hi, [i]) }
            }
            // Tracks: a bus that must sit lower (its wire runs on down a lane another one ends in) goes after; then the widest
            // first on the track nearest the row above, and each bus on the first track it does not overlap.
            let lower = Set(above.map(\.lower))
            func rank(_ key: Int) -> (Int, Int, Int, Int) {
                let bus = buses[key]!
                return (bus.members.contains(where: lower.contains) ? 1 : 0, bus.lo, -bus.hi, key)
            }
            var tracks: [[ClosedRange<Int>]] = []
            for key in buses.keys.sorted(by: { rank($0) < rank($1) }) {
                let bus = buses[key]!
                let span = bus.lo...bus.hi
                let track = tracks.firstIndex { !$0.contains { $0.overlaps(span) } } ?? tracks.count
                if track == tracks.count { tracks.append([]) }
                tracks[track].append(span)
                for i in bus.members {
                    out[i].route = .rail(gap: g, track: track)
                    out[i].bus = bus.members.count > 1 ? nextBus : nil
                }
                if bus.members.count > 1 { nextBus += 1 }
            }
            if g < gapTracks.count { gapTracks[g] = tracks.count }
        }
        return (out, gapTracks)
    }
}

// MARK: - Words

extension TrunkLayout {
    /// Verbs a step title may start with, and their -ing form for "where it's at".
    static let verbs: [String: String] = [
        "add": "Adding", "approve": "Approving", "assemble": "Assembling", "book": "Booking", "build": "Building", "buy": "Buying", "calibrate": "Calibrating",
        "call": "Calling", "check": "Checking", "choose": "Choosing", "clean": "Cleaning", "code": "Coding", "cook": "Cooking",
        "create": "Creating", "decide": "Deciding", "design": "Designing", "draft": "Drafting", "draw": "Drawing", "edit": "Editing",
        "email": "Emailing", "film": "Filming", "finalise": "Finalising", "finalize": "Finalizing", "finish": "Finishing", "fix": "Fixing",
        "get": "Getting", "implement": "Implementing", "install": "Installing", "make": "Making", "measure": "Measuring", "mount": "Mounting",
        "order": "Ordering", "organise": "Organising", "organize": "Organizing", "paint": "Painting", "pick": "Picking", "plan": "Planning",
        "polish": "Polishing", "prepare": "Preparing", "print": "Printing", "read": "Reading", "record": "Recording", "refine": "Refining",
        "renew": "Renewing", "reply": "Replying", "research": "Researching", "return": "Returning", "review": "Reviewing",
        "send": "Sending", "set": "Setting", "ship": "Shipping", "shoot": "Shooting", "sketch": "Sketching", "sort": "Sorting",
        "study": "Studying", "submit": "Submitting", "test": "Testing", "update": "Updating", "wire": "Wiring", "write": "Writing",
    ]
    /// Words that may follow a dropped verb and still read well after "After": "Design the gripper" → "the gripper".
    static let determiners: Set<String> = ["the", "my", "our", "your", "his", "her", "their"]
    /// Words a short title is cut before, once it has at least two words: "the servo driver to the Pi" → "the servo driver",
    /// "installing LeRobot and calibrating" → "installing LeRobot", "recording demos of one task" → "recording demos".
    static let prepositions: Set<String> = [
        "to", "for", "with", "from", "into", "onto", "on", "in", "at", "by", "about", "before", "after", "via", "so", "until", "using",
        "and", "or", "of", "then",
    ]
    /// The sidebar's "doing" words cut only at a true preposition, so they read as before.
    static let doingCuts: Set<String> = prepositions.subtracting(["and", "or", "of", "then"])
    /// Ordinary words that start titles and are never names, so they may be lowercased mid-sentence.
    static let commonStarts: Set<String> = ["first", "second", "third", "final", "last", "next", "new", "another", "one", "some", "all"]
    static let maxShortWords = 5
    /// Small words that carry no theme: left out when lane labels and step titles are compared.
    static let functionWords: Set<String> = [
        "the", "a", "an", "and", "or", "of", "to", "for", "with", "from", "in", "on", "at", "by", "my", "our", "your", "his", "her",
        "their", "it", "its", "then", "so", "into", "onto", "up", "down", "out", "off", "each", "one", "some", "all",
    ]

    /// A step's title shortened to sit after "After": only its first clause (up to a bracket, comma, colon, semicolon or dash);
    /// a leading verb is dropped when "the" (or "my", "our"...) follows, or a number ("Order 6 servos" → "the servos"); otherwise
    /// it becomes its -ing form. The rest is cut at its first preposition or "and" and kept to five words. Never an ellipsis.
    /// Names and acronyms keep their case.
    ///
    ///     "Design the gripper" → "the gripper"
    ///     "Wire the servo driver to the Pi" → "the servo driver"
    ///     "Order 6 follower servos (12V 30 kg)" → "the follower servos"
    ///     "Buy power supplies, cables and clamps" → "buying power supplies"
    ///     "Install LeRobot and calibrate the follower" → "installing LeRobot"
    ///     "Teleoperate: follower copies the leader" → "teleoperating"
    ///     "Calibrate each servo's range" → "calibrating each servo's range"
    ///     "First reach test" → "first reach test"
    public static func shortTitle(_ title: String) -> String {
        // The first clause only.
        var clause = title
        var endsAtColon = false
        let marks = ["(", ",", ":", ";", " - ", " – ", " — "]
        if let first = marks.compactMap({ mark in title.range(of: mark).map { (mark, $0) } }).min(by: { $0.1.lowerBound < $1.1.lowerBound }),
           first.1.lowerBound > title.startIndex {
            clause = String(title[..<first.1.lowerBound])
            endsAtColon = first.0 == ":"
        }
        var words = clause.split(whereSeparator: \.isWhitespace).map(String.init)
        while let last = words.last, let ch = last.last, ".!?,;:".contains(ch) {
            let trimmed = String(last.dropLast())
            if trimmed.isEmpty { words.removeLast() } else { words[words.count - 1] = trimmed }
        }
        guard let first = words.first else { return "" }
        let verb = verbs[first.lowercased()]
        if words.count >= 3, verb != nil, words[1].allSatisfy(\.isNumber) {
            // "Order 6 follower servos" → "the follower servos".
            words.removeFirst(2)
            words.insert("the", at: 0)
        } else if words.count >= 3, verb != nil, determiners.contains(words[1].lowercased()) {
            words.removeFirst()
            words[0] = words[0].lowercased()
        } else if let ing = verb, isPlainWord(first) {
            // A verb that stays reads as what is being done: "After calibrating each servo's range".
            words[0] = ing.lowercased()
        } else if words.count == 1, endsAtColon, isPlainWord(first) {
            // "Teleoperate: ..." names what is done: "teleoperating".
            words[0] = ingForm(first.lowercased())
        } else if isPlainWord(first), commonStarts.contains(first.lowercased()) {
            words[0] = first.lowercased()
        }
        return cut(words)
    }

    /// "teleoperate" → "teleoperating", "test" → "testing".
    static func ingForm(_ word: String) -> String {
        if word.hasSuffix("ing") { return word }
        if word.hasSuffix("e"), !word.hasSuffix("ee"), word.count > 2 { return String(word.dropLast()) + "ing" }
        return word + "ing"
    }

    /// A title's words that carry its theme, lowercased: "Assemble the leader arm" → ["assemble", "leader", "arm"].
    static func contentWords(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "'" }.map(String.init).filter { !functionWords.contains($0) }
    }

    /// What a waiting step waits on: "After the calibration", "After calibration and the kinematics" (two are always both
    /// named, never "and 1 more"), "After the calibration and 2 more" for three or more.
    public static func afterText(_ shorts: [String]) -> String {
        let parts = shorts.filter { !$0.isEmpty }
        switch parts.count {
        case 0: return "After"
        case 1: return "After \(parts[0])"
        case 2: return "After \(parts[0]) and \(parts[1])"
        default: return "After \(parts[0]) and \(parts.count - 1) more"
        }
    }

    /// The words of an entry stub: "After the signage proof · Fernhill rebrand", or without the project when it is in none.
    public static func stubText(title: String, projectName: String?) -> String {
        let after = afterText([shortTitle(title)])
        guard let name = projectName?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { return after }
        return "\(after) · \(name)"
    }

    /// What a step in progress is, as a sidebar would say it: "Wire the servo driver to the Pi" → "Wiring the servo driver".
    public static func doingText(_ title: String) -> String {
        var words = title.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let first = words.first else { return "" }
        if let ing = verbs[first.lowercased()], isPlainWord(first) || first == first.lowercased() {
            words[0] = ing
            // Cut at a preposition only after the object, never straight after the verb ("Reply to Juno" stays whole).
            if words.count > 2, let p = words.indices.dropFirst(2).first(where: { doingCuts.contains(words[$0].lowercased()) }) {
                words = Array(words[..<p])
            }
            return capped(words, ellipsis: true)
        }
        return capped(words, ellipsis: true)
    }

    /// "Where it's at" for a project row, from the sidebar summary alone.
    ///
    ///     now + 2 can start → "Wiring the servo driver, 2 more can start"
    ///     nothing in progress → "2 steps can start"
    public static func whereItsAt(_ p: ProjectSummary) -> String {
        switch p.status {
        case .onHold: return "On hold"
        case .archived: return "Archived"
        case .done: return "Done"
        case .active: break
        }
        if p.openCount == 0 { return p.doneCount > 0 ? "All done" : "No steps yet" }
        return whereItsAt(nowTitle: p.nowTitle, canStart: p.canStartCount, waitingOn: nil)
    }

    /// "Where it's at" for a narrow row: only what is in progress ("Printing the follower arm parts"), or the full words when
    /// nothing is.
    public static func whereItsAtShort(_ p: ProjectSummary) -> String {
        guard p.status == .active, p.openCount > 0, let now = p.nowTitle, !now.trimmingCharacters(in: .whitespaces).isEmpty else {
            return whereItsAt(p)
        }
        return doingText(now)
    }

    /// "Where it's at" from the laid-out tree, which can also name what the project waits on outside itself.
    public var whereItsAt: String {
        if nodes.isEmpty { return "No steps yet" }
        if nodes.allSatisfy({ $0.state == .done }) { return "All done" }
        let now = nodes.first { $0.state == .doingNow }
        let outside = stubs.first { !$0.done }.map { $0.projectName ?? Self.shortTitle($0.title) }
        return Self.whereItsAt(nowTitle: now?.step.title, canStart: canStartCount, waitingOn: outside)
    }

    static func whereItsAt(nowTitle: String?, canStart: Int, waitingOn: String?) -> String {
        if let now = nowTitle, !now.trimmingCharacters(in: .whitespaces).isEmpty {
            return canStart > 0 ? "\(doingText(now)), \(canStart) more can start" : doingText(now)
        }
        if canStart > 0 { return canStart == 1 ? "1 step can start" : "\(canStart) steps can start" }
        if let w = waitingOn { return "Waiting on \(w)" }
        return "Everything is waiting"
    }

    /// A side chain's name from its last step, when it makes a short noun phrase: "Design the gripper" → "Gripper",
    /// "Assemble the leader arm" → "Leader arm". Nil for anything else: a verb's -ing form, a number, a bracket, or more than
    /// three words.
    static func laneLabel(_ title: String) -> String? {
        var words = shortTitle(title).split(separator: " ").map(String.init)
        guard words.count > 1, determiners.contains(words[0].lowercased()) else { return nil }
        words.removeFirst()
        guard words.count <= 3, !words.contains(where: { $0.contains { $0.isNumber || "(:…".contains($0) } }) else { return nil }
        let first = words[0]
        if isPlainWord(first) || first == first.lowercased() { words[0] = first.prefix(1).uppercased() + first.dropFirst() }
        return words.joined(separator: " ")
    }

    /// Capitalised or lowercase letters only, so not a name like "iPhone" or an acronym like "TPX2041".
    static func isPlainWord(_ w: String) -> Bool {
        guard let f = w.first, f.isLetter else { return false }
        return w.dropFirst().allSatisfy { $0.isLowercase || $0 == "'" || $0 == "-" }
    }

    static func cut(_ words: [String]) -> String {
        var w = words
        if w.count > 2, let p = w.indices.dropFirst(2).first(where: { prepositions.contains(w[$0].lowercased()) }) { w = Array(w[..<p]) }
        return capped(w)
    }

    /// At most five words, never ending on a small word. Only the sidebar's "doing" words mark the cut with an ellipsis.
    static func capped(_ words: [String], ellipsis: Bool = false) -> String {
        guard words.count > maxShortWords else { return words.joined(separator: " ") }
        var kept = Array(words.prefix(maxShortWords))
        while kept.count > 1, let last = kept.last, ["and", "or", "&", "the", "a", "an", "of", "to", "for", "with"].contains(last.lowercased()) {
            kept.removeLast()
        }
        return kept.joined(separator: " ") + (ellipsis ? "…" : "")
    }
}
