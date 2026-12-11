// Tests the tasks.json format as the one-time importer reads it and the read-only export writes it: defaults and unknown keys kept, guesses that would change data refused with a plain sentence, the round trip, and the documented example.
import Foundation
import Testing
@testable import WoozyMailCore

@Suite struct TasksFileTests {
    func why(_ json: String) -> String? {
        do { _ = try TasksFile.decode(Data(json.utf8)); return nil } catch { return (error as? MailError)?.message ?? "\(error)" }
    }

    @Test func anEmptyFileIsAnEmptyList() throws {
        #expect(try TasksFile.decode(Data("  \n".utf8)) == TasksWorld())
    }

    @Test func defaultsAndUnknownKeysAreKept() throws {
        let world = try TasksFile.decode(Data("""
        {
          "version": 1,
          "projects": [
            {"id": 3, "name": "Tidepool game", "steps": [
              {"id": 7, "title": "Sketch the tide map", "status": "done"},
              {"id": 10, "title": "Block out the pool level", "after": [7], "notes": "use the grey box kit"}
            ]}
          ],
          "tasks": [{"id": 9, "title": "Water the plants"}],
          "owner_note": "kept"
        }
        """.utf8))
        #expect(world.projects[3]?.status == .active)
        #expect(world.items[10]?.after == [7] && world.items[10]?.projectID == 3)
        #expect(world.items[10]?.extra["notes"] == .string("use the grey box kit"))
        #expect(world.items[9]?.priority == "medium" && world.items[9]?.projectID == nil)
        #expect(world.extra["owner_note"] == .string("kept"))
    }

    @Test func guessesThatWouldChangeDataAreRefused() {
        #expect(why(#"{"projects": [{"id": 1, "name": "Robot arm", "steps": [{"id": 2, "title": "Order parts", "status": "finished"}]}]}"#)?
            .contains("Task 2 has the status \"finished\"; use todo, in_progress, done or skipped.") == true)
        #expect(why(#"{"projects": [], "tasks": [{"id": 2, "title": "A"}, {"id": 2, "title": "B"}]}"#)?.contains("Two tasks share the id 2.") == true)
        #expect(why(#"{"version": 2, "projects": []}"#)?.contains("newer Woozy Mail") == true)
        #expect(why(#"{"version": 1, "projects": [{"id": 1, "name": "Robot arm", "steps": [{"id": 2, "title": "Order parts", "after": "1"}]}]}"#)?
            .contains("\"after\" must be a list") == true)
        #expect(why(#"{"version": 1, "projects": [{"id": 3, "name": "Tidepool game", "steps": [{"title": "Block out the pool level"}]}]}"#)?
            .contains("The task Block out the pool level has no id.") == true)
        #expect(why(#"{"projects": [{"name": "Robot arm"}]}"#)?.contains("The project Robot arm has no id.") == true)
        #expect(why(#"{"projects": [,]}"#)?.hasPrefix("It isn't valid JSON") == true)
    }

    @Test func roundTripIsExact() throws {
        var world = TasksWorld()
        world.projects[1] = .init(id: 1, name: "Robot arm", icon: "cpu", color: "#0070E0", status: .onHold, extra: ["notes": .string("desk")])
        world.items[1] = .init(id: 1, title: "Pick the servos", status: .done, sortOrder: 0, projectID: 1)
        world.items[2] = .init(id: 2, title: "Order parts", status: .inProgress, priority: "high", dueDate: "2026-12-09", dueTime: "17:00",
                               sortOrder: 1, projectID: 1, after: [1])
        world.items[3] = .init(id: 3, title: "Mount a camera", sortOrder: 2, isIdea: true, projectID: 1, after: [1, 2],
                               extra: ["link": .object(["url": .string("https://example.com/a")]), "weight": .double(1.5), "tags": .array([.bool(true), .null])])
        world.items[4] = .init(id: 4, title: "Water the plants", status: .skipped)
        world.extra = ["owner_note": .string("hello")]
        let data = try TasksFile.encode(world)
        #expect(try TasksFile.decode(data) == world)
        #expect(try TasksFile.encode(TasksFile.decode(data)) == data)
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("https://example.com/a"))
        #expect(text.contains("\"priority\" : \"high\""))
        #expect(!text.contains("\"priority\" : \"medium\""))
    }

    @Test func theDocumentedExampleReads() throws {
        let doc = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("docs/TASKS-FILE.md")
        let text = try String(contentsOf: doc, encoding: .utf8).replacingOccurrences(of: "\r\n", with: "\n")
        let start = try #require(text.range(of: "```json\n"))
        let end = try #require(text.range(of: "\n```", range: start.upperBound..<text.endIndex))
        let world = try TasksFile.decode(Data(text[start.upperBound..<end.lowerBound].utf8))
        #expect(world.projects[1]?.name == "Robot arm")
        #expect(world.items.count == 5)
        #expect(world.items[3]?.after == [2] && world.items[4]?.isIdea == true && world.items[5]?.projectID == nil)
        #expect(world.extra["read_only"] == .bool(true), "the example is the export, which says it is read-only")
    }
}
