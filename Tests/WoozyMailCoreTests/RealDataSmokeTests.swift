// Throwaway smoke test: feeds saved real get-project JSON through TrunkLayout when WOOZY_SMOKE_DIR is set, and reports per project.
import Foundation
import Testing
import WoozyMailCore

@Suite struct RealDataSmokeTests {
    static func load(_ url: URL) throws -> ProjectDetail {
        let root = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        let p = root["project"] as! [String: Any]
        let status = ProjectStatus(rawValue: p["status"] as? String ?? "active") ?? .active
        let summary = ProjectSummary(id: p["id"] as! Int, name: p["name"] as! String, icon: p["icon"] as? String, color: p["color"] as? String,
                                     status: status, openCount: p["open_count"] as? Int ?? 0, doneCount: p["done_count"] as? Int ?? 0,
                                     nowTitle: p["now_title"] as? String, canStartCount: p["can_start_count"] as? Int ?? 0)
        let steps = (root["steps"] as? [[String: Any]] ?? []).map { s in
            ProjectStep(id: s["id"] as! Int, title: s["title"] as? String ?? "", status: StepStatus(rawValue: s["status"] as! String) ?? .todo,
                        priority: s["priority"] as? String ?? "medium", dueDate: s["due_date"] as? String, dueTime: s["due_time"] as? String,
                        sortOrder: s["sort_order"] as? Int ?? 0, after: s["after"] as? [Int] ?? [], isIdea: s["is_idea"] as? Bool ?? false,
                        projectID: s["project_id"] as? Int)
        }
        let ext = (root["external"] as? [[String: Any]] ?? []).map { e in
            ExternalStep(id: e["id"] as! Int, title: e["title"] as? String ?? "", status: StepStatus(rawValue: e["status"] as! String) ?? .todo,
                         projectName: e["project_name"] as? String)
        }
        return ProjectDetail(project: summary, steps: steps, external: ext)
    }

    /// Own cycle check on the raw links among drawn steps: ids on some loop.
    static func loopIDs(_ steps: [ProjectStep]) -> Set<Int> {
        let ids = Set(steps.filter { !$0.isIdea && $0.status != .skipped }.map(\.id))
        var adj: [Int: [Int]] = [:]
        for s in steps where ids.contains(s.id) { adj[s.id] = s.after.filter { ids.contains($0) } }
        var onLoop = Set<Int>()
        for start in ids {
            var seen = Set<Int>(), stack = adj[start] ?? []
            while let n = stack.popLast() {
                if n == start { onLoop.insert(start); break }
                if seen.insert(n).inserted { stack += adj[n] ?? [] }
            }
        }
        return onLoop
    }

    static func check(_ name: String, _ detail: ProjectDetail, _ out: inout [String]) {
        let l = TrunkLayout(detail: detail)
        let drawn = detail.steps.filter { !$0.isIdea && $0.status != .skipped }
        var odd: [String] = []
        let cells = l.nodes.map { [$0.lane, $0.row] }
        if Set(cells).count != cells.count { odd.append("SHARED CELL") }
        if l.nodes.count != drawn.count { odd.append("nodes \(l.nodes.count) != drawn \(drawn.count)") }
        if l.wires.contains(where: { $0.toRow <= $0.fromRow }) { odd.append("WIRE NOT DOWNWARD") }
        if l.nodes.contains(where: { $0.lane < 0 || $0.lane >= 4 }) { odd.append("LANE OUT OF RANGE") }
        let loops = Self.loopIDs(detail.steps)
        if !loops.isEmpty && l.ignoredLinks.isEmpty { odd.append("loop in data but no link ignored") }
        if loops.isEmpty && !l.ignoredLinks.isEmpty { odd.append("link ignored without a loop") }
        let titleless = detail.steps.filter { $0.title.trimmingCharacters(in: .whitespaces).isEmpty }.count
        if titleless > 0 { odd.append("\(titleless) empty titles") }
        let long = detail.steps.map(\.title.count).max() ?? 0
        let lanes = Set(l.nodes.map(\.lane)).sorted()
        out.append("\(name): steps=\(detail.steps.count) drawn=\(drawn.count) ideas=\(detail.steps.filter(\.isIdea).count) skipped=\(detail.steps.filter { $0.status == .skipped }.count) ext=\(detail.external.count) stubs=\(l.stubs.count) wires=\(l.wires.count) lanes=\(lanes) laneCount=\(l.laneCount) rows=\(l.rowCount) labels=\(l.laneLabels.count) goal=\(l.goalID.map(String.init) ?? "nil") nowLine=\(l.nowLineAfterRow.map(String.init) ?? "nil") done=\(l.doneCount) canStart=\(l.canStartCount) ignored=\(l.ignoredLinks.count) maxTitle=\(long) odd=\(odd.isEmpty ? "none" : odd.joined(separator: "; "))")
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["WOOZY_SMOKE_DIR"] != nil))
    func realProjectsLayOutSoundly() throws {
        let dir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["WOOZY_SMOKE_DIR"]!)
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("project-") && $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        #expect(!files.isEmpty)
        var out: [String] = []
        for f in files {
            let d = try Self.load(f)
            Self.check("[\(d.project.id)] \(d.project.name)", d, &out)
            // Variant: reopen the last third of non-skipped steps (by sort order) so the open-work paths run on real shapes.
            let ordered = d.steps.filter { $0.status == .done }.sorted { $0.sortOrder < $1.sortOrder }
            if ordered.count >= 6 {
                let reopen = Set(ordered.suffix(ordered.count / 3).map(\.id))
                var v = d
                v.steps = d.steps.map { var s = $0; if reopen.contains(s.id) { s.status = s.id == ordered.last!.id ? .inProgress : .todo }; return s }
                Self.check("   reopened-third", v, &out)
            }
        }
        let report = out.joined(separator: "\n")
        try report.write(to: dir.appendingPathComponent("report.txt"), atomically: true, encoding: .utf8)
        print(report)
        #expect(!out.contains { !$0.contains("odd=none") })
    }
}
