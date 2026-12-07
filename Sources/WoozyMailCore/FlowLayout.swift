// Lays out a project's steps as a left-to-right flow: columns by dependency depth, cards and stages (steps that share every link), outside-task stubs, pass-throughs for links that skip columns, and a crossing-light order in each column.
import Foundation

/// A project's steps as a flow, worked out from the links alone so a view can draw it directly.
///
/// - Only steps that are not ideas and not skipped are drawn.
/// - Links in a loop already in the data are dropped deterministically (depth first in id order, the link back into the current
///   path goes). A link another path already implies (A before C when A before B before C) is not drawn: it is in `impliedLinks`.
/// - A step's column is its depth: the longest chain of links before it, whatever their status. Column 0 waits on nothing in the
///   project. A step waiting on a task outside the project gets an outside card just before it; when that would be before column 0,
///   every step moves one column right and column 0 holds only outside cards.
/// - Steps in one column that wait on exactly the same steps and are waited on by exactly the same steps are one stage: one card
///   with a row per step, one way in and one way out. The goal is never in a stage, nor a step with no links at all.
/// - A link that skips columns passes through each column between on its own pass-through slot, so it never runs under a card.
/// - The order in each column comes from the links alone (barycentre sweeps, the fewest crossings kept), with sort order as the
///   tie-break, so starting or finishing a step never reorders anything.
/// - The goal is the open sink with the longest chain behind it (ties: highest sort order, then highest id); if every sink is
///   done, the done sink with the longest chain.
public struct FlowLayout: Hashable, Sendable {
    public typealias NodeState = StepState

    /// One step on the flow.
    public struct Node: Identifiable, Hashable, Sendable {
        public var id: Int
        public var step: ProjectStep
        public var column: Int
        /// The card the step is drawn on: its own, or its stage's.
        public var cardID: String
        public var state: NodeState
        public var isGoal: Bool
        /// What it still waits on, short ("the servo control boards"), what can be acted on first. Empty unless waiting.
        public var waitingNames: [String]
        /// "After the servo control boards and buying power supplies" for a waiting step; nil otherwise. For VoiceOver and the
        /// step card: the flow itself says it with wires.
        public var waitingText: String? { state == .waiting && !waitingNames.isEmpty ? StepWords.afterText(waitingNames) : nil }
    }

    public enum CardKind: String, Hashable, Sendable {
        /// One step.
        case step
        /// Two or more steps that share every link.
        case stage
        /// A task outside the project that a step here waits on.
        case outside
    }

    /// A task outside the project, as its card shows it.
    public struct Outside: Hashable, Sendable {
        public var id: Int
        public var title: String
        public var projectName: String?
        public var done: Bool
    }

    /// One card on the flow.
    public struct Card: Identifiable, Hashable, Sendable {
        /// "step-12", "stage-4-7-9" (its steps' ids in order), "outside-52". Stable while the links stay the same.
        public var id: String
        public var kind: CardKind
        public var column: Int
        /// Its steps, top to bottom. Empty for an outside card.
        public var stepIDs: [Int]
        public var outside: Outside?
        /// Something before it links into it: it has a port on its leading edge.
        public var hasInput: Bool
        /// Something after it waits on it: it has a port on its trailing edge.
        public var hasOutput: Bool
        /// Everything that links into it is done.
        public var inputDone: Bool
        /// It is done itself (every step on it, or the outside task).
        public var isDone: Bool
    }

    /// A link between two cards. Several step links can make one card link (a stage's steps share them).
    public struct Link: Identifiable, Hashable, Sendable {
        public var from: String
        public var to: String
        /// The card it comes from is done.
        public var done: Bool
        /// A link a proposal takes away: drawn faded, never counted.
        public var isGhost: Bool
        /// The step links it stands for (`task` waits on `after`). For an outside card, `after` is the outside task's id.
        public var steps: [StepLink]
        public var id: String { "\(from)>\(to)" + (isGhost ? "~" : "") }
    }

    /// One place in a column, top to bottom: a card, or a link passing through.
    public enum Slot: Hashable, Sendable {
        case card(String)
        /// A link (its id) passing through a column (its index).
        case pass(String, Int)
    }

    public var nodes: [Node]
    public var cards: [Card]
    public var links: [Link]
    /// Each column's slots, top to bottom.
    public var columns: [[Slot]]
    public var goalID: Int?
    /// Links left undrawn because another path already implies them. They still hold: the data is unchanged.
    public var impliedLinks: [StepLink]
    /// Links in a loop already in the data that the layout leaves out.
    public var ignoredLinks: [StepLink]

    public var doneCount: Int { nodes.count(where: { $0.state == .done }) }
    public var canStartCount: Int { nodes.count(where: { $0.state == .canStart }) }
    public var goal: Node? { goalID.flatMap { node($0) } }
    public var isEmpty: Bool { nodes.isEmpty }
    public var columnCount: Int { columns.count }

    public func node(_ id: Int) -> Node? { nodes.first { $0.id == id } }
    public func card(_ id: String) -> Card? { cards.first { $0.id == id } }
    /// The card a step is drawn on.
    public func card(of stepID: Int) -> Card? { node(stepID).flatMap { card($0.cardID) } }
    public func link(_ id: String) -> Link? { links.first { $0.id == id } }

    /// Steps column by column, top to bottom, each stage's rows in order: the order VoiceOver and the keyboard take.
    public var readingOrder: [Int] {
        columns.flatMap { $0 }.flatMap { slot -> [Int] in
            guard case .card(let id) = slot, let card = card(id) else { return [] }
            return card.stepIDs
        }
    }

    /// "Where it's at" from the laid-out flow, which can also name what the project waits on outside itself.
    public var whereItsAt: String {
        if nodes.isEmpty { return "No steps yet" }
        if nodes.allSatisfy({ $0.state == .done }) { return "All done" }
        let now = nodes.first { $0.state == .doingNow }
        let outside = cards.compactMap(\.outside).first { !$0.done }.map { $0.projectName ?? StepWords.shortTitle($0.title) }
        return StepWords.whereItsAt(nowTitle: now?.step.title, canStart: canStartCount, waitingOn: outside)
    }

    public init(detail: ProjectDetail, ghosts: [StepLink] = []) {
        self.init(steps: detail.steps, external: detail.external, ghosts: ghosts)
    }

    /// `ghosts` are links a proposal takes away: drawn faded where their ends still run left to right, never counted for columns,
    /// stages or states.
    public init(steps allSteps: [ProjectStep], external: [ExternalStep] = [], ghosts: [StepLink] = []) {
        var known: [Int: (title: String, status: StepStatus)] = [:]
        for e in external { known[e.id] = (e.title, e.status) }
        for s in allSteps { known[s.id] = (s.title, s.status) }
        let externalByID = Dictionary(external.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let drawn = allSteps.filter { !$0.isIdea && $0.status != .skipped }
            .reduce(into: [Int: ProjectStep]()) { if $0[$1.id] == nil { $0[$1.id] = $1 } }
        let ids = drawn.keys.sorted()
        let byOrder: (Int, Int) -> Bool = { a, b in
            let x = drawn[a]!, y = drawn[b]!
            return x.sortOrder != y.sortOrder ? x.sortOrder < y.sortOrder : a < b
        }

        // Links between drawn steps, no self links or repeats; loops broken depth first in id order.
        var deps: [Int: [Int]] = [:]
        for id in ids {
            var seen = Set<Int>()
            deps[id] = drawn[id]!.after.filter { $0 != id && drawn[$0] != nil && seen.insert($0).inserted }.sorted()
        }
        var ignored: [StepLink] = []
        var mark: [Int: Int] = [:]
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
        var ancestors: [Int: Set<Int>] = [:]
        func ancestorsOf(_ n: Int) -> Set<Int> {
            if let found = ancestors[n] { return found }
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
        // Tasks outside the project each step waits on (shown, so known and not drawn here).
        var outsideOf: [Int: [Int]] = [:]
        for id in ids {
            var seen = Set<Int>()
            outsideOf[id] = drawn[id]!.after.filter { e in
                drawn[e] == nil && externalByID[e] != nil && !allSteps.contains(where: { $0.id == e }) && seen.insert(e).inserted
            }.sorted()
        }

        // Depth, in a topological order (dependencies first; ties by sort order).
        var indegree = Dictionary(uniqueKeysWithValues: ids.map { ($0, deps[$0]!.count) })
        var ready = ids.filter { indegree[$0] == 0 }
        var topo: [Int] = []
        while !ready.isEmpty {
            ready.sort(by: byOrder)
            let n = ready.removeFirst()
            topo.append(n)
            for m in dependents[n]! {
                indegree[m]! -= 1
                if indegree[m] == 0 { ready.append(m) }
            }
        }
        var depth: [Int: Int] = [:]
        var chain: [Int: Int] = [:]
        for n in topo {
            depth[n] = deps[n]!.map { depth[$0]! + 1 }.max() ?? 0
            chain[n] = 1 + (deps[n]!.map { chain[$0]! }.max() ?? 0)
        }
        let shift = ids.contains { depth[$0] == 0 && !outsideOf[$0]!.isEmpty } ? 1 : 0
        let column = depth.mapValues { $0 + shift }

        // The goal.
        let sinks = ids.filter { dependents[$0]!.isEmpty }
        let openSinks = sinks.filter { drawn[$0]!.isOpen }
        let goalRank: (Int, Int) -> Bool = { a, b in
            if chain[a]! != chain[b]! { return chain[a]! > chain[b]! }
            if drawn[a]!.sortOrder != drawn[b]!.sortOrder { return drawn[a]!.sortOrder > drawn[b]!.sortOrder }
            return a > b
        }
        let goalID = (openSinks.isEmpty ? sinks : openSinks).sorted(by: goalRank).first

        // States.
        func finished(_ id: Int) -> Bool {
            guard let k = known[id] else { return true }
            return k.status == .done || k.status == .skipped
        }
        var states: [Int: NodeState] = [:]
        for n in ids {
            let s = drawn[n]!
            states[n] = switch s.status {
            case .done, .skipped: .done
            case .inProgress: .doingNow
            case .todo: s.after.filter { $0 != n && known[$0] != nil }.allSatisfy(finished) ? .canStart : .waiting
            }
        }

        // Cards: stages first (same column, same links both ways, two or more, never the goal), then single steps, then outside.
        struct Key: Hashable { var column: Int; var deps: [Int]; var outside: [Int]; var dependents: [Int] }
        var byKey: [Key: [Int]] = [:]
        // Steps with no links at all have nothing in common but that, so they stay apart.
        for n in ids where n != goalID && !(deps[n]!.isEmpty && outsideOf[n]!.isEmpty && dependents[n]!.isEmpty) {
            byKey[Key(column: column[n]!, deps: deps[n]!, outside: outsideOf[n]!, dependents: dependents[n]!), default: []].append(n)
        }
        var cardOf: [Int: String] = [:]
        var cards: [String: Card] = [:]
        for members in byKey.values where members.count >= 2 {
            let rows = members.sorted(by: byOrder)
            let id = "stage-" + members.sorted().map(String.init).joined(separator: "-")
            for m in rows { cardOf[m] = id }
            cards[id] = Card(id: id, kind: .stage, column: column[rows[0]]!, stepIDs: rows, outside: nil, hasInput: false, hasOutput: false,
                             inputDone: true, isDone: rows.allSatisfy { states[$0] == .done })
        }
        for n in ids where cardOf[n] == nil {
            let id = "step-\(n)"
            cardOf[n] = id
            cards[id] = Card(id: id, kind: .step, column: column[n]!, stepIDs: [n], outside: nil, hasInput: false, hasOutput: false,
                             inputDone: true, isDone: states[n] == .done)
        }
        for e in Set(outsideOf.values.flatMap { $0 }).sorted() {
            let x = externalByID[e]!
            let users = ids.filter { outsideOf[$0]!.contains(e) }
            let id = "outside-\(e)"
            let done = x.status == .done || x.status == .skipped
            cards[id] = Card(id: id, kind: .outside, column: users.map { column[$0]! }.min()! - 1, stepIDs: [],
                             outside: Outside(id: e, title: x.title, projectName: x.projectName, done: done), hasInput: false, hasOutput: false,
                             inputDone: true, isDone: done)
        }

        // Card links, in a fixed order.
        var linkSteps: [String: [StepLink]] = [:]
        var linkOrder: [String] = []
        func addLink(_ from: String, _ to: String, _ step: StepLink) {
            let key = "\(from)>\(to)"
            if linkSteps[key] == nil { linkOrder.append(key) }
            linkSteps[key, default: []].append(step)
        }
        for n in topo {
            for e in outsideOf[n]! { addLink("outside-\(e)", cardOf[n]!, StepLink(task: n, after: e)) }
            for d in deps[n]! { addLink(cardOf[d]!, cardOf[n]!, StepLink(task: n, after: d)) }
        }
        var links: [Link] = linkOrder.map { key in
            let parts = key.components(separatedBy: ">")
            return Link(from: parts[0], to: parts[1], done: cards[parts[0]]!.isDone, isGhost: false, steps: linkSteps[key]!)
        }
        for key in linkOrder {
            let parts = key.components(separatedBy: ">")
            cards[parts[1]]!.hasInput = true
            cards[parts[0]]!.hasOutput = true
            if !cards[parts[0]]!.isDone { cards[parts[1]]!.inputDone = false }
        }
        // Ghosts: links a proposal takes away, only where they still run left to right and no drawn link already joins the cards.
        var ghostKeys = Set<String>()
        for g in ghosts {
            guard let to = cardOf[g.task] else { continue }
            let from = cardOf[g.after] ?? (cards["outside-\(g.after)"] != nil ? "outside-\(g.after)" : nil)
            guard let from, cards[from]!.column < cards[to]!.column else { continue }
            let key = "\(from)>\(to)"
            guard linkSteps[key] == nil, ghostKeys.insert(key).inserted else { continue }
            links.append(Link(from: from, to: to, done: false, isGhost: true, steps: [g]))
        }

        // Slots: cards in each column, and a pass-through for each column a link skips.
        let columnCount = (cards.values.map(\.column).max() ?? -1) + 1
        var slots: [[Slot]] = Array(repeating: [], count: columnCount)
        func cardKey(_ c: Card) -> (Int, Int) {
            if c.kind == .outside {
                // Beside the first step that waits on it.
                let users = ids.filter { outsideOf[$0]!.contains(c.outside!.id) }
                return (users.map { drawn[$0]!.sortOrder }.min() ?? 0, c.outside!.id)
            }
            return (c.stepIDs.map { drawn[$0]!.sortOrder }.min()!, c.stepIDs.min()!)
        }
        for c in cards.values.sorted(by: { cardKey($0) < cardKey($1) }) { slots[c.column].append(.card(c.id)) }
        for link in links {
            let a = cards[link.from]!.column, b = cards[link.to]!.column
            if b - a > 1 { for col in (a + 1)..<b { slots[col].append(.pass(link.id, col)) } }
        }
        slots = Self.order(slots, links: links, columnOf: { cards[$0]!.column })

        // Nodes, in reading order.
        var nodes: [Node] = []
        let rank: (Int) -> Int = { states[$0] == .doingNow ? 0 : states[$0] == .canStart ? 1 : 2 }
        for slot in slots.flatMap({ $0 }) {
            guard case .card(let cid) = slot else { continue }
            for n in cards[cid]!.stepIDs {
                let s = drawn[n]!
                var seen = Set<Int>()
                let blocking = s.after.filter {
                    $0 != n && known[$0] != nil && !finished($0) && !impliedSet.contains(StepLink(task: n, after: $0)) && seen.insert($0).inserted
                }
                // What can be acted on first, then the rest in their order on the flow; outside tasks last.
                let named = blocking.sorted { a, b in
                    let ra = drawn[a] == nil ? 3 : rank(a), rb = drawn[b] == nil ? 3 : rank(b)
                    if ra != rb { return ra < rb }
                    return (column[a] ?? -1, a) < (column[b] ?? -1, b)
                }
                let state = states[n]!
                nodes.append(Node(id: n, step: s, column: column[n]!, cardID: cid, state: state, isGoal: n == goalID,
                                  waitingNames: state == .waiting ? named.map { StepWords.shortTitle(known[$0]!.title) }.filter { !$0.isEmpty } : []))
            }
        }

        self.nodes = nodes
        self.cards = slots.flatMap { $0 }.compactMap { slot in if case .card(let id) = slot { cards[id] } else { nil } }
        self.links = links
        self.columns = slots
        self.goalID = goalID
        self.impliedLinks = implied
        self.ignoredLinks = ignored
    }
}

// MARK: - Order within columns

extension FlowLayout {
    /// The ends of each piece of a link between two neighbouring columns: the slot it leaves in column c and the slot it reaches
    /// in column c + 1.
    static func pieces(_ slots: [[Slot]], links: [Link], columnOf: (String) -> Int) -> [[(Slot, Slot)]] {
        var out: [[(Slot, Slot)]] = Array(repeating: [], count: max(slots.count - 1, 0))
        for link in links {
            let a = columnOf(link.from), b = columnOf(link.to)
            guard b > a else { continue }
            var previous = Slot.card(link.from)
            for col in (a + 1)...b {
                let next: Slot = col == b ? .card(link.to) : .pass(link.id, col)
                out[col - 1].append((previous, next))
                previous = next
            }
        }
        return out
    }

    /// Crossings between pieces in one gap, given each slot's place in its column.
    static func crossings(_ pieces: [(Slot, Slot)], _ left: [Slot: Int], _ right: [Slot: Int]) -> Int {
        var count = 0
        for i in pieces.indices {
            for j in pieces.indices where j > i {
                let a = (left[pieces[i].0]!, right[pieces[i].1]!), b = (left[pieces[j].0]!, right[pieces[j].1]!)
                if (a.0 < b.0 && a.1 > b.1) || (a.0 > b.0 && a.1 < b.1) { count += 1 }
            }
        }
        return count
    }

    /// Barycentre sweeps, right then left, a few times; the order with the fewest crossings is kept (the first one on a tie).
    static func order(_ start: [[Slot]], links: [Link], columnOf: (String) -> Int) -> [[Slot]] {
        guard start.count > 1 else { return start }
        let gaps = pieces(start, links: links, columnOf: columnOf)
        func places(_ s: [[Slot]]) -> [[Slot: Int]] { s.map { Dictionary(uniqueKeysWithValues: $0.enumerated().map { ($1, $0) }) } }
        func total(_ s: [[Slot]]) -> Int {
            let p = places(s)
            return gaps.indices.reduce(0) { $0 + crossings(gaps[$1], p[$1], p[$1 + 1]) }
        }
        // Neighbours of each slot in the column before and after.
        var before: [Slot: [Slot]] = [:], after: [Slot: [Slot]] = [:]
        for gap in gaps { for (l, r) in gap { after[l, default: []].append(r); before[r, default: []].append(l) } }
        var current = start
        // A first pass from the left so a column starts near what it joins.
        func sweep(_ col: Int, by neighbours: [Slot: [Slot]], in reference: Int) {
            let ref = places(current)[reference]
            let here = current[col]
            let keyed = here.enumerated().map { (i, slot) -> (Double, Int, Slot) in
                let ns = (neighbours[slot] ?? []).compactMap { ref[$0] }
                let bary = ns.isEmpty ? Double(i) : Double(ns.reduce(0, +)) / Double(ns.count)
                return (bary, i, slot)
            }
            current[col] = keyed.sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map(\.2)
        }
        for col in 1..<current.count { sweep(col, by: before, in: col - 1) }
        var best = (score: total(current), slots: current)
        for _ in 0..<6 {
            for col in stride(from: current.count - 2, through: 0, by: -1) { sweep(col, by: after, in: col + 1) }
            for col in 1..<current.count { sweep(col, by: before, in: col - 1) }
            let score = total(current)
            if score < best.score { best = (score, current) }
            if score == 0 { break }
        }
        return best.slots
    }
}
