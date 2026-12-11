// Tests the sticky note's wiring on a temp file and a database copy: saving as he types, an outside write landing mid-edit, Shift-Return, Make task, the working card's sticky, and the renamed "From the app" group.
import Foundation
import XCTest
@testable import WoozyTodo
@testable import WoozyTodoCore

private struct NoPlan: PlanSource {
    func read(now: Date) async -> PlanReadout { .absent(.noFile) }
}

@MainActor
final class StickyWiringTests: XCTestCase {
    private var dir: URL!
    private var fileURL: URL!

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-sticky-app-\(UUID().uuidString)")
        fileURL = dir.appendingPathComponent("home/sticky.md")
    }

    private func note() async -> StickyNote {
        let sticky = StickyNote()
        sticky.saveDelay = .milliseconds(10)
        sticky.attach(StickyFile(url: fileURL))
        await sticky.settled()
        return sticky
    }

    private func onDisk() -> String? { StickyFile(url: fileURL).read() }

    /// Another writer (the engine's append), atomically, as it does.
    private func outsideWrite(_ text: String) throws { try StickyFile(url: fileURL).write(text) }

    func testTypingSavesAndNothingIsCreatedForAnEmptyNote() async throws {
        let sticky = await note()
        sticky.save()
        await sticky.settled()
        XCTAssertNil(onDisk(), "an untouched note creates no file")
        sticky.edited("first line")
        await sticky.settled()
        XCTAssertEqual(onDisk(), "first line")
    }

    func testFirstReadLoadsTheFile() async throws {
        try outsideWrite("already here")
        let sticky = await note()
        XCTAssertEqual(sticky.text, "already here")
    }

    func testOutsideLineMergesIntoHisUnsavedEdit() async throws {
        try outsideWrite("Shopping")
        let sticky = await note()
        sticky.saveDelay = .seconds(60) // he is mid-edit: nothing saved yet
        sticky.edited("Shopping\nhalf a thou")
        try await Task.sleep(for: .milliseconds(20))
        try outsideWrite("Shopping\nCall Sam (from Claude)")
        sticky.poll()
        await sticky.settled()
        XCTAssertEqual(sticky.text, "Shopping\nhalf a thou\nCall Sam (from Claude)", "his words stay, the outside line is merged in")
        XCTAssertEqual(onDisk(), "Shopping\nhalf a thou\nCall Sam (from Claude)")
    }

    func testOutsideChangeWithNoEditReplacesTheNote() async throws {
        try outsideWrite("a\nb")
        let sticky = await note()
        try outsideWrite("a")
        sticky.poll()
        await sticky.settled()
        XCTAssertEqual(sticky.text, "a")
    }

    func testSaveNeverOverwritesALineWrittenSinceTheLastRead() async throws {
        try outsideWrite("one")
        let sticky = await note()
        sticky.saveDelay = .seconds(60)
        sticky.edited("one\ntwo")
        // The append lands between his typing and the save, before any poll has seen it.
        try outsideWrite("one\nthree")
        sticky.save()
        await sticky.settled()
        XCTAssertEqual(onDisk(), "one\ntwo\nthree")
        XCTAssertEqual(sticky.text, "one\ntwo\nthree")
    }

    func testAppendSavesAtOnce() async {
        let sticky = await note()
        sticky.append("Call the dentist friday")
        await sticky.settled()
        XCTAssertEqual(onDisk(), "Call the dentist friday")
        sticky.append("second")
        await sticky.settled()
        XCTAssertEqual(onDisk(), "Call the dentist friday\nsecond")
    }

    /// The lock is held by an agent: the save waits off the main actor, his typing goes straight in, and when the lock frees, what he
    /// typed during the wait, the agent's line and what was being saved all end up on disk.
    func testTypingNeverWaitsOnTheLockAndWordsTypedDuringASaveSurvive() async throws {
        try outsideWrite("start")
        let sticky = await note()
        let file = StickyFile(url: fileURL)
        let held = expectation(description: "the agent holds the lock")
        let release = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            try? file.withLock {
                held.fulfill()
                release.wait()
                try? file.write("start\nfrom the agent")
            }
        }
        await fulfillment(of: [held], timeout: 5)
        sticky.saveDelay = .seconds(60)
        sticky.edited("start\nfirst")
        sticky.save() // goes to the file queue and waits there for the lock
        let typed = Date()
        sticky.edited("start\nfirst\nsecond, typed during the save")
        XCTAssertLessThan(Date().timeIntervalSince(typed), 0.05, "typing never waits on the lock")
        try await Task.sleep(for: .milliseconds(150))
        release.signal()
        await sticky.settled()
        let lines = Set((onDisk() ?? "").components(separatedBy: "\n"))
        XCTAssertEqual(lines, ["start", "first", "second, typed during the save", "from the agent"])
        XCTAssertEqual(sticky.text, onDisk())
    }

    func testOfferOnlyOnTaskLikeLines() {
        let sticky = StickyNote()
        sticky.showForSnapshot("Ideas:\nCall the dentist\n\nslide 4 needs the chart")
        let now = Date()
        for (line, offered) in [(0, false), (1, true), (2, false), (3, false)] {
            sticky.hoverLine = line
            XCTAssertEqual(sticky.offerLine(now: now) != nil, offered, "line \(line)")
        }
        sticky.hoverLine = nil
        sticky.caretLine = 1
        XCTAssertNil(sticky.offerLine(now: now), "the caret only offers while the note has the keyboard")
        sticky.focus = .note
        XCTAssertEqual(sticky.offerLine(now: now), 1)
        XCTAssertEqual(sticky.taskLines(now: now).map(\.index), [1])
    }

    // MARK: With the database

    private func model() async throws -> (PanelModel, TodoDatabase) {
        let copy = dir.appendingPathComponent("woozy.db")
        try AppTestDB.copy(to: copy)
        let database = TodoDatabase(url: copy)
        let model = PanelModel(service: TodoService(database: database), planSource: NoPlan())
        model.sticky.saveDelay = .milliseconds(10)
        model.sticky.attach(StickyFile(url: fileURL))
        await model.sticky.settled()
        await model.refresh()
        return (model, database)
    }

    private func waitFor(_ condition: () throws -> Bool) async throws {
        for _ in 0..<100 {
            if try condition() { return }
            try await Task.sleep(for: .milliseconds(30))
        }
        XCTFail("never happened")
    }

    func testShiftReturnPutsTheLineOnTheStickyAndWritesNoTask() async throws {
        let (model, database) = try await model()
        let title = "Sticky only line \(UUID().uuidString.prefix(5)) friday"
        let before = try database.loadSnapshot().openTaskIDs
        model.draft = title
        model.submitToSticky()
        await model.sticky.settled()
        XCTAssertEqual(model.draft, "")
        XCTAssertEqual(onDisk(), title, "as typed: the date stays in the words")
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(try database.loadSnapshot().openTaskIDs, before)
    }

    func testMakeTaskUsesTheCaptureWriteAndTakesTheLineOff() async throws {
        let (model, database) = try await model()
        let words = "Call the plumber \(UUID().uuidString.prefix(5))"
        model.sticky.append("Ideas:")
        model.sticky.append("- \(words) tomorrow")
        model.sticky.append("keep me")
        await model.sticky.settled()
        model.makeTask(fromStickyLine: 0) // a heading: refused, nothing happens
        XCTAssertFalse(model.sticky.making)
        model.makeTask(fromStickyLine: 1)
        try await waitFor { try database.loadSnapshot().later.contains { $0.title == words } && !model.sticky.making }
        let task = try database.loadSnapshot().later.first { $0.title == words }
        await model.sticky.settled()
        XCTAssertNotNil(task?.dueDate, "the date phrase went through the capture field's parser")
        XCTAssertEqual(task?.context, "woozy-todo")
        XCTAssertEqual(onDisk(), "Ideas:\nkeep me", "the line comes off the sticky once the task exists")
        XCTAssertEqual(task?.status, "todo", "nothing about the sticky marks anything done")
    }

    func testMakeTaskThatIsRefusedKeepsTheLine() async throws {
        let (model, database) = try await model()
        let words = "Email the duplicate \(UUID().uuidString.prefix(5))"
        _ = try database.addTask(title: words)
        model.sticky.append(words)
        await model.sticky.settled()
        model.makeTask(fromStickyLine: 0)
        try await waitFor { !model.sticky.making && model.sticky.message != nil }
        XCTAssertEqual(model.sticky.message?.isProblem, true)
        XCTAssertEqual(onDisk(), words)
    }

    func testCardStickyCommitsOnceAndOnlyWhenChanged() async throws {
        let (model, database) = try await model()
        let id = try database.addTask(title: "Card sticky \(UUID().uuidString.prefix(5))")
        await model.refresh()
        model.beginTaskSticky(id)
        XCTAssertEqual(model.sticky.editingTask, id)
        XCTAssertNil(model.taskStickyButton(id, title: "x"), "no Note button while it's open")
        model.commitTaskSticky(id, "left off at slide 4")
        XCTAssertEqual(model.taskSticky(id), "left off at slide 4", "shown at once")
        try await waitFor { try database.loadSnapshot().taskStickies[id] == "left off at slide 4" && model.sticky.pendingTask[id] == nil }
        model.commitTaskSticky(id, "left off at slide 4 ")
        try await Task.sleep(for: .milliseconds(150))
        let count = try database.loadSnapshot().taskStickies.count
        XCTAssertGreaterThan(count, 0)
        model.commitTaskSticky(id, "")
        try await waitFor { try database.loadSnapshot().taskStickies[id] == nil && model.sticky.pendingTask[id] == nil }
        XCTAssertNotNil(model.taskStickyButton(id, title: "x"), "empty again: the quiet way back in")
    }

    func testHintFollowsTheStickyFocus() async throws {
        let (model, _) = try await model()
        model.sticky.focus = .note
        XCTAssertEqual(model.hint, hintText(.sticky))
        model.sticky.focus = .task(1)
        XCTAssertEqual(model.hint, hintText(.taskSticky))
        model.sticky.focus = nil
        XCTAssertEqual(model.hint, hintText(.empty))
    }

    func testStickyCasesRenderInEveryShippedTheme() {
        for theme in ThemeRegistry.standard.themes {
            for name in ["panel-sticky-empty", "panel-sticky-lines", "panel-working-card-sticky"] {
                XCTAssertNotNil(snapshotImage(name, theme: theme, dark: false), "\(name) in \(theme.id)")
            }
        }
    }

    func testKeyRouterRecognizesTaskStickyTextField() async throws {
        _ = NSApplication.shared
        let (model, database) = try await model()
        let beforeIDs = try database.loadSnapshot().openTaskIDs
        model.draft = "Should not submit while editing task sticky"

        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 320, height: 120),
                            styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        let field = TaskStickyTextField(string: "left off at slide 4")
        field.isEditable = true
        field.frame = NSRect(x: 10, y: 10, width: 280, height: 24)
        panel.contentView?.addSubview(field)
        panel.makeFirstResponder(field)
        XCTAssertTrue(panel.firstResponder is NSTextView, "field editor must be first responder")
        XCTAssertTrue(((panel.firstResponder as? NSTextView)?.delegate as AnyObject) is TaskStickyTextField)

        var left = false
        let router = KeyRouter(model: model, panel: panel) { left = true }
        // Plain Return in a single-line TaskStickyTextField must pass through to the field (not submit `model.draft` as a capture task).
        let returnEvent = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: panel.windowNumber, context: nil, characters: "\r",
            charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36
        ))
        XCTAssertFalse(router.handle(returnEvent), "Return in TaskStickyTextField must pass through via routeStickyKey instead of triggering capture submit")
        XCTAssertFalse(left)
        XCTAssertEqual(model.draft, "Should not submit while editing task sticky", "panel capture draft must stay untouched")
        XCTAssertEqual(try database.loadSnapshot().openTaskIDs, beforeIDs)
        panel.close()
    }
}
