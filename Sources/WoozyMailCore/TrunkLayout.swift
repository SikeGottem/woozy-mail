// Lays out a project's steps as the Trunk: lanes, rows, the goal, the now line, right-angle wires, lane labels and entry stubs, plus its short words.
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
        public var id: String { "\(from)-\(to)" }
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

        // Side chains: from the highest unplaced step, follow the first unplaced step that waits on it, as far as it goes.
        let byIdeal: (Int, Int) -> Bool = { a, b in ideal[a]! != ideal[b]! ? ideal[a]! < ideal[b]! : order(a, b) }
        var chains: [[Int]] = []
        var inChain = Set<Int>()
        for seed in ids.sorted(by: byIdeal) where lane[seed] == nil && !inChain.contains(seed) {
            var c = [seed]
            inChain.insert(seed)
            while let next = dependents[c.last!]!.filter({ lane[$0] == nil && !inChain.contains($0) }).sorted(by: byIdeal).first {
                c.append(next)
                inChain.insert(next)
            }
            chains.append(c)
        }
        // Chains that start higher, then join the trunk sooner, go nearest the trunk; packed where their rows do not overlap.
        func joinRow(_ c: [Int]) -> Int {
            dependents[c.last!]!.filter { lane[$0] == 0 }.map { ideal[$0]! }.min() ?? Int.max
        }
        chains.sort { a, b in
            if ideal[a[0]]! != ideal[b[0]]! { return ideal[a[0]]! < ideal[b[0]]! }
            if joinRow(a) != joinRow(b) { return joinRow(a) < joinRow(b) }
            return a[0] < b[0]
        }
        var spans: [Int: [ClosedRange<Int>]] = [:]
        var chainLane: [Int] = []
        for c in chains {
            let span = ideal[c.first!]!...ideal[c.last!]!
            let last = laneCap - 1
            var chosen = max(last, 1)
            if last >= 1 {
                for l in 1...last where !(spans[l] ?? []).contains(where: { $0.overlaps(span) }) { chosen = l; break }
            }
            if laneCap == 1 { chosen = 0 }
            spans[chosen, default: []].append(span)
            chainLane.append(chosen)
            for n in c { lane[n] = chosen }
        }

        // Final rows: dependencies first, never two steps in one cell; settled steps first so the now line holds.
        var row: [Int: Int] = [:]
        var taken = Set<[Int]>()
        func place(_ n: Int, floor: Int) {
            var r = max(floor, deps[n]!.compactMap { row[$0].map { $0 + 1 } }.max() ?? 0)
            while taken.contains([lane[n]!, r]) { r += 1 }
            row[n] = r
            taken.insert([lane[n]!, r])
        }
        let topoIdeal = topo.sorted(by: byIdeal)
        for n in topoIdeal where settled[n]! { place(n, floor: 0) }
        let compressed = (topoIdeal.filter { settled[$0]! }.map { row[$0]! }.max() ?? -1) + 1
        for n in topoIdeal where !settled[n]! { place(n, floor: compressed) }

        // States and words.
        func finished(_ id: Int) -> Bool {
            guard let k = known[id] else { return true }
            return k.status == .done || k.status == .skipped
        }
        var nodes: [Node] = []
        for n in topoIdeal.sorted(by: { (row[$0]!, lane[$0]!, $0) < (row[$1]!, lane[$1]!, $1) }) {
            let s = drawn[n]!
            let after = s.after.filter { $0 != n && known[$0] != nil }
            let state: NodeState = switch s.status {
            case .done, .skipped: .done
            case .inProgress: .doingNow
            case .todo: after.allSatisfy(finished) ? .canStart : .waiting
            }
            // A task outside the project already has its entry stub drawn just above the step, so the step's own line names
            // only what it waits on inside the project, and says nothing when the outside task is all that holds it up.
            var seen = Set<Int>()
            let blocking = after.filter { (externalByID[$0] == nil || drawn[$0] != nil) && !finished($0) && seen.insert($0).inserted }.map { Self.shortTitle(known[$0]!.title) }
            nodes.append(Node(id: n, step: s, lane: lane[n]!, row: row[n]!, state: state, isGoal: n == goalID, isCompressed: settled[n]!,
                              waitingText: state == .waiting && !blocking.isEmpty ? Self.afterText(blocking) : nil))
        }

        var wires: [Wire] = []
        for n in topoIdeal.sorted(by: { (row[$0]!, lane[$0]!, $0) < (row[$1]!, lane[$1]!, $1) }) {
            for d in deps[n]! {
                let kind: WireKind = lane[n]! == lane[d]! ? .straight : lane[n]! > lane[d]! ? .branchOut : .joinBack
                wires.append(Wire(from: d, to: n, done: drawn[d]!.status == .done, fromLane: lane[d]!, fromRow: row[d]!,
                                  toLane: lane[n]!, toRow: row[n]!, kind: kind))
            }
        }

        var labels: [LaneLabel] = []
        for (i, c) in chains.enumerated() {
            labels.append(LaneLabel(lane: chainLane[i], row: row[c[0]]!, text: Self.laneLabel(drawn[c.last!]!.title), stepIDs: c))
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
        self.laneLabels = labels
        self.stubs = stubs
        self.goalID = goalID
        self.nowLineAfterRow = compressed > 0 ? compressed - 1 : nil
        self.compressedRowCount = compressed
        self.rowCount = (row.values.max() ?? -1) + 1
        self.laneCount = (lane.values.max() ?? -1) + 1
        self.ignoredLinks = ignored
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
    /// Words a short title is cut before, once it has at least two words: "the servo driver to the Pi" → "the servo driver".
    static let prepositions: Set<String> = [
        "to", "for", "with", "from", "into", "onto", "on", "in", "at", "by", "about", "before", "after", "via", "so", "until", "using",
    ]
    /// Ordinary words that start titles and are never names, so they may be lowercased mid-sentence.
    static let commonStarts: Set<String> = ["first", "second", "third", "final", "last", "next", "new", "another", "one", "some", "all"]
    static let maxShortWords = 5

    /// A step's title shortened to sit after "After": a leading verb is dropped when "the" (or "my", "our"...) follows,
    /// otherwise it becomes its -ing form; the rest is cut at its first preposition and capped at five words.
    /// Names and acronyms keep their case.
    ///
    ///     "Design the gripper" → "the gripper"
    ///     "Wire the servo driver to the Pi" → "the servo driver"
    ///     "Calibrate each servo's range" → "calibrating each servo's range"
    ///     "First reach test" → "first reach test"
    public static func shortTitle(_ title: String) -> String {
        var words = title.split(whereSeparator: \.isWhitespace).map(String.init)
        while let last = words.last, let ch = last.last, ".!?,;:".contains(ch) {
            let trimmed = String(last.dropLast())
            if trimmed.isEmpty { words.removeLast() } else { words[words.count - 1] = trimmed }
        }
        guard let first = words.first else { return "" }
        if words.count >= 3, verbs[first.lowercased()] != nil, determiners.contains(words[1].lowercased()) {
            words.removeFirst()
            words[0] = words[0].lowercased()
        } else if let ing = verbs[first.lowercased()], isPlainWord(first) {
            // A verb that stays reads as what is being done: "After calibrating each servo's range".
            words[0] = ing.lowercased()
        } else if isPlainWord(first), commonStarts.contains(first.lowercased()) {
            words[0] = first.lowercased()
        }
        return cut(words)
    }

    /// "After the calibration", "After the calibration and the gripper", "After a, b and c".
    public static func afterText(_ shorts: [String]) -> String {
        let parts = shorts.filter { !$0.isEmpty }
        switch parts.count {
        case 0: return "After"
        case 1: return "After \(parts[0])"
        default: return "After \(parts.dropLast().joined(separator: ", ")) and \(parts.last!)"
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
            if words.count > 2, let p = words.indices.dropFirst(2).first(where: { prepositions.contains(words[$0].lowercased()) }) {
                words = Array(words[..<p])
            }
            return capped(words)
        }
        return capped(words)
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

    /// A side chain's name from its last step: "Design the gripper" → "Gripper".
    static func laneLabel(_ title: String) -> String {
        var words = shortTitle(title).split(separator: " ").map(String.init)
        if words.count > 1, determiners.contains(words[0].lowercased()) { words.removeFirst() }
        guard let first = words.first else { return "" }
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

    static func capped(_ words: [String]) -> String {
        guard words.count > maxShortWords else { return words.joined(separator: " ") }
        var kept = Array(words.prefix(maxShortWords))
        while kept.count > 1, let last = kept.last, ["and", "or", "&", "the", "a", "an"].contains(last.lowercased()) { kept.removeLast() }
        return kept.joined(separator: " ") + "…"
    }
}
