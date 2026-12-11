// Cross-platform Core checks (FlowLayout, FlowGeometry, Quarantine, AttachmentNames, BodyHTML, Tool) isolated from WoozyTodoCore to prevent Windows CGFloat ambiguity.
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import WoozyMailCore

struct CheckOutcome: Sendable {
    let suite: String
    let name: String
    let passed: Bool
    let detail: String
}

func runCoreChecks(tempDir: URL) -> [CheckOutcome] {
    var results: [CheckOutcome] = []

    func check(_ name: String, _ work: () throws -> String) {
        do {
            let detail = try work()
            results.append(CheckOutcome(suite: "Core", name: name, passed: true, detail: detail))
        } catch {
            results.append(CheckOutcome(suite: "Core", name: name, passed: false, detail: error.localizedDescription))
        }
    }

    // 1. FlowLayout + FlowGeometry
    check("FlowLayout + FlowGeometry") {
        let steps = [
            ProjectStep(id: 1, title: "Design PCB", status: .done, priority: "medium", sortOrder: 1, after: [], isIdea: false, projectID: 10),
            ProjectStep(id: 2, title: "Order parts", status: .inProgress, priority: "high", sortOrder: 2, after: [1], isIdea: false, projectID: 10),
            ProjectStep(id: 3, title: "Write firmware", status: .todo, priority: "high", sortOrder: 3, after: [1], isIdea: false, projectID: 10),
            ProjectStep(id: 4, title: "Bench integration", status: .todo, priority: "high", sortOrder: 4, after: [2, 3], isIdea: false, projectID: 10),
        ]
        let layout = FlowLayout(steps: steps)
        guard layout.columns.count >= 3 else {
            throw MailError("Expected >= 3 columns, got \(layout.columns.count)")
        }
        guard layout.goalID == 4 else {
            throw MailError("Expected goalID 4, got \(String(describing: layout.goalID))")
        }
        guard layout.readingOrder.count == 4 else {
            throw MailError("Expected 4 nodes in readingOrder, got \(layout.readingOrder.count)")
        }
        let metrics = FlowMetrics()
        let geometry = FlowGeometry(layout: layout, availableWidth: 960, axis: .horizontal, metrics: metrics) { card, _ in
            if card.kind == .stage {
                return StageShape.of(card, open: false, metrics: metrics).height(metrics)
            }
            return 76
        }
        guard geometry.size.width > 0, geometry.size.height > 0 else {
            throw MailError("Non-positive canvas size: \(geometry.size)")
        }
        guard !geometry.frames.isEmpty, !geometry.wires.isEmpty else {
            throw MailError("Missing frames (\(geometry.frames.count)) or wires (\(geometry.wires.count))")
        }
        guard geometry.wires.allSatisfy({ $0.points.count >= 2 }) else {
            throw MailError("Wire missing polyline points")
        }
        return "\(layout.columns.count) cols, \(geometry.frames.count) cards, \(geometry.wires.count) wires (\(Int(geometry.size.width))x\(Int(geometry.size.height)))"
    }

    // 2. Quarantine (com.apple.quarantine on macOS, NTFS :Zone.Identifier on Windows)
    check("Quarantine.mark + isMarked") {
        let sampleFile = tempDir.appendingPathComponent("attachment-check.txt")
        try Data("untrusted mail attachment bytes".utf8).write(to: sampleFile)
        try Quarantine.mark(sampleFile)
        #if canImport(CoreServices) || os(Windows)
        guard Quarantine.isMarked(sampleFile) else {
            throw MailError("Quarantine.isMarked returned false after Quarantine.mark")
        }
        return "quarantine mark verified"
        #else
        return "fallback ok (non-macOS/non-Windows)"
        #endif
    }

    // 3. AttachmentNames.safe (Windows reserved device names & invalid characters)
    check("AttachmentNames.safe") {
        let reserved = AttachmentNames.safe("CON.pdf")
        let nul = AttachmentNames.safe("NUL")
        let traversal = AttachmentNames.safe("../../evil<name>|?.txt")
        guard reserved.lowercased() != "con.pdf", !reserved.isEmpty else {
            throw MailError("Windows reserved name CON.pdf was not neutralized: \(reserved)")
        }
        guard nul.lowercased() != "nul", !nul.isEmpty else {
            throw MailError("Windows reserved name NUL was not neutralized: \(nul)")
        }
        guard !traversal.contains("/"), !traversal.contains("\\"), !traversal.contains("<"), !traversal.contains("|") else {
            throw MailError("Unsafe characters survived sanitization: \(traversal)")
        }
        return "CON.pdf->\(reserved), NUL->\(nul)"
    }

    // 4. BodyHTML sanitization + tracking-pixel stripping + remote image blocking
    check("BodyHTML sanitization") {
        let hostile = """
        <div><p>Hello Ethan</p><script>alert(1)</script><img src="https://tracker.example/pixel.gif" width="1" height="1"><img src="https://cdn.example/banner.png" width="400" height="200"></div>
        """
        let doc = BodyHTML.document(for: hostile)
        let lowerDoc = doc.lowercased()
        guard !lowerDoc.contains("<script") else {
            throw MailError("Sanitized BodyHTML still contains <script>")
        }
        guard !doc.contains("https://tracker.example/pixel.gif") else {
            throw MailError("Sanitized BodyHTML failed to drop 1x1 tracking pixel")
        }
        guard BodyHTML.hasWebPictures(hostile) else {
            throw MailError("BodyHTML.hasWebPictures failed to detect remote image")
        }
        let blocked = BodyHTML.withoutWebPictures(doc)
        guard blocked.contains("img-src data:"), !blocked.contains("img-src https: data:") else {
            throw MailError("BodyHTML.withoutWebPictures failed to tighten CSP to img-src data:")
        }
        return "script & 1x1 pixel stripped, CSP blocks remote images"
    }

    // 5. Tool.find (cross-platform PATH lookup without shell)
    check("Tool.find") {
        #if os(Windows)
        let found = Tool.find("cmd") ?? Tool.find("powershell")
        #else
        let found = Tool.find("env")
        #endif
        guard let path = found, !path.isEmpty else {
            throw MailError("Tool.find failed to locate standard system tool")
        }
        let missing = Tool.find("definitely-not-a-real-woozy-binary-\(UUID().uuidString)")
        guard missing == nil else {
            throw MailError("Tool.find unexpectedly matched nonexistent binary")
        }
        return "located \(URL(fileURLWithPath: path).lastPathComponent)"
    }

    return results
}
