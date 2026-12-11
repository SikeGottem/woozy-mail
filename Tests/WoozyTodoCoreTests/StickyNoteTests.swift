// Tests the sticky note's pure rules: the outside-change merge, atomic file writes and its home, which lines look like tasks, line edits, Shift-Return and sticky key routing, and a task's sticky in task_logs.
import Foundation
import XCTest
@testable import WoozyTodoCore

final class StickyMergeTests: XCTestCase {
    func testNoOutsideChangeKeepsHisText() {
        XCTAssertEqual(StickyMerge.merge(base: "a\nb", mine: "a\nb\nc", theirs: "a\nb"), "a\nb\nc")
    }

    func testNoEditOfHisTakesTheFileWhole() {
        // Claude's own removal is respected when he hasn't touched the note.
        XCTAssertEqual(StickyMerge.merge(base: "a\nb", mine: "a\nb", theirs: "a\nc"), "a\nc")
    }

    func testAppendWhileHeTypesGoesAtTheEndAndKeepsHisWords() {
        let merged = StickyMerge.merge(base: "a", mine: "a\nhalf a thou", theirs: "a\nCall Sam")
        XCTAssertEqual(merged, "a\nhalf a thou\nCall Sam")
    }

    func testAppendKeepsHisFinalEmptyLine() {
        let merged = StickyMerge.merge(base: "a\n", mine: "a\nb\n", theirs: "a\nx\n")
        XCTAssertEqual(merged, "a\nb\nx\n")
    }

    func testInsertionInTheMiddleFollowsItsLine() {
        let merged = StickyMerge.merge(base: "one\ntwo\nthree", mine: "one\ntwo\nthree\nfour", theirs: "one\nnew\ntwo\nthree")
        XCTAssertEqual(merged, "one\nnew\ntwo\nthree\nfour")
    }

    func testOutsideRemovalWhileHeEditsNeverTakesHisLine() {
        let merged = StickyMerge.merge(base: "keep\ngone", mine: "keep\ngone, edited", theirs: "keep")
        XCTAssertEqual(merged, "keep\ngone, edited")
    }

    func testOutsideRemovalOfALineHeStillHasKeepsIt() {
        // He is mid-edit elsewhere; the line Claude dropped is still in his text, and his text wins.
        let merged = StickyMerge.merge(base: "a\nb", mine: "a\nb\nc", theirs: "a")
        XCTAssertEqual(merged, "a\nb\nc")
    }

    func testALineHeTypedTooIsNotDoubled() {
        XCTAssertEqual(StickyMerge.merge(base: "a", mine: "a\nsame", theirs: "a\nsame"), "a\nsame")
        XCTAssertEqual(StickyMerge.merge(base: "a", mine: "a\nsame\nmore", theirs: "a\nsame"), "a\nsame\nmore")
    }

    func testRepeatedLinesCountByOccurrence() {
        let merged = StickyMerge.merge(base: "x", mine: "x\nmine", theirs: "x\nx")
        XCTAssertEqual(merged.components(separatedBy: "\n").filter { $0 == "x" }.count, 2)
        XCTAssertTrue(merged.contains("mine"))
    }

    func testBlankAddedLinesAreLeftOut() {
        XCTAssertEqual(StickyMerge.merge(base: "a", mine: "a\nb", theirs: "a\n\nc"), "a\nb\nc")
    }

    func testIntoAnEmptyNote() {
        XCTAssertEqual(StickyMerge.merge(base: "", mine: "typing", theirs: "From Claude"), "typing\nFrom Claude")
    }

    func testEveryAddedLineSurvives() {
        let theirs = "a\nl1\nb\nl2\nl3"
        let merged = StickyMerge.merge(base: "a\nb", mine: "a\nb\nhis", theirs: theirs)
        for line in ["a", "b", "his", "l1", "l2", "l3"] { XCTAssertTrue(merged.components(separatedBy: "\n").contains(line), line) }
    }

    func testReplacementIsTheChangedMiddleOnly() {
        let change = StickyMerge.replacement(from: "hello world", to: "hello there world")
        XCTAssertEqual(change?.location, 6)
        XCTAssertEqual(change?.length, 0)
        XCTAssertEqual(change?.text, "there ")
        XCTAssertNil(StickyMerge.replacement(from: "same", to: "same"))
        // UTF-16 offsets, so an emoji before the change counts as two.
        XCTAssertEqual(StickyMerge.replacement(from: "\u{1F600}a", to: "\u{1F600}b")?.location, 2)
    }
}

final class StickyFileTests: XCTestCase {
    private func temp() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-sticky-\(UUID().uuidString)")
        return dir.appendingPathComponent("sticky.md")
    }

    func testMissingFileReadsAsNil() throws {
        XCTAssertNil(StickyFile(url: try temp()).read())
        XCTAssertNil(StickyFile(url: try temp()).stamp())
    }

    func testWriteIsAtomicAndLeavesNoTempFiles() throws {
        let url = try temp()
        let file = StickyFile(url: url)
        try file.write("one\ntwo")
        XCTAssertEqual(file.read(), "one\ntwo")
        let first = file.stamp()
        try file.write("three")
        XCTAssertEqual(file.read(), "three")
        // A rename into place: a new inode, so a watcher sees a new version.
        XCTAssertNotEqual(first?.inode, file.stamp()?.inode)
        let left = try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)
        XCTAssertEqual(left, ["sticky.md"])
    }

    func testHomeFollowsTheSameRuleAsStateJSON() {
        XCTAssertEqual(StickyFile.defaultURL(environment: ["WOOZY_TODO_HOME": "/tmp/h"], homeDirectory: "/tmp/x-home").path, "/tmp/h/sticky.md")
        XCTAssertEqual(StickyFile.defaultURL(environment: ["WOOZY_TODO_DB": "/tmp/c/woozy-copy.db"], homeDirectory: "/tmp/x-home").path,
                       "/tmp/c/woozy-copy.db.home/sticky.md")
        XCTAssertEqual(StickyFile.defaultURL(environment: [:], homeDirectory: "/tmp/x-home").path, "/tmp/x-home/.woozy-todo/sticky.md")
        for environment in [["WOOZY_TODO_HOME": "/tmp/h"], ["WOOZY_TODO_DB": "/tmp/c/w.db"], [:]] {
            XCTAssertEqual(StickyFile.defaultURL(environment: environment, homeDirectory: "/tmp/x-home").deletingLastPathComponent(),
                           FilePlanSource.defaultURL(environment: environment, homeDirectory: "/tmp/x-home").deletingLastPathComponent())
        }
    }
}

final class StickyLinesTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_762_819_200) // Tue 11 Nov 2025, Sydney evening

    func testVerbLinesLookLikeTasks() {
        for line in ["Call the dentist", "email Nadia the drafts", "- Buy milk", "* pay rent", "[ ] Book the venue", "1. Send the invoice", "Fix the nav."] {
            XCTAssertTrue(StickyLines.looksLikeTask(line, now: now), line)
        }
    }

    func testDatePhrasesTheParserKnowsLookLikeTasks() {
        XCTAssertTrue(StickyLines.looksLikeTask("dentist friday", now: now))
        XCTAssertTrue(StickyLines.looksLikeTask("bins every thursday", now: now))
    }

    func testConservativeRefusals() {
        for line in ["", "   ", "# Ideas", "Shoot ideas:", "- [x] Call Sam", "[x] done thing", "slide 4 needs the new chart", "Notes from monday", "a",
                     "Call " + String(repeating: "very long words ", count: 10)] {
            XCTAssertFalse(StickyLines.looksLikeTask(line, now: now), line)
        }
    }

    func testStrippingMarkers() {
        XCTAssertEqual(StickyLines.strippingMarker("- Buy milk"), "Buy milk")
        XCTAssertEqual(StickyLines.strippingMarker("- [ ] Buy milk"), "Buy milk")
        XCTAssertEqual(StickyLines.strippingMarker("12) Buy milk"), "Buy milk")
        XCTAssertEqual(StickyLines.strippingMarker("2026 plans"), "2026 plans")
    }

    func testAppendingAndRemoving() {
        XCTAssertEqual(StickyLines.appending(" x ", to: ""), "x")
        XCTAssertEqual(StickyLines.appending("x", to: "a"), "a\nx")
        XCTAssertEqual(StickyLines.appending("x", to: "a\n"), "a\nx")
        XCTAssertEqual(StickyLines.appending("  ", to: "a"), "a")
        XCTAssertEqual(StickyLines.removing("Call", near: 2, from: "Call\nb\nCall"), "Call\nb")
        XCTAssertEqual(StickyLines.removing("Call", near: 0, from: "Call\nb\nCall"), "b\nCall")
        XCTAssertNil(StickyLines.removing("Gone", near: 0, from: "a\nb"))
    }
}

final class StickyKeyTests: XCTestCase {
    func testShiftReturnWithTextGoesToTheSticky() {
        let text = KeyContext(fieldHasText: true)
        XCTAssertEqual(routeKey(KeyInput(code: KeyCode.returnKey, shift: true), text), .addToSticky)
        XCTAssertEqual(routeKey(KeyInput(code: KeyCode.returnKey), text), .addFromReturn)
        XCTAssertEqual(routeKey(KeyInput(code: KeyCode.returnKey, command: true, shift: true), text), .addToToday)
        // With nothing typed, Shift-Return does what Return does.
        XCTAssertEqual(routeKey(KeyInput(code: KeyCode.returnKey, shift: true), KeyContext()), .leave)
    }

    func testTypingInTheNoteRunsNoPanelShortcut() {
        for code in [KeyCode.returnKey, KeyCode.up, KeyCode.down, KeyCode.tab, KeyCode.delete, KeyCode.space, KeyCode.a] {
            XCTAssertEqual(routeStickyKey(KeyInput(code: code), hasMarkedText: false, singleLine: false), .passThrough, "\(code)")
            XCTAssertEqual(routeStickyKey(KeyInput(code: code, shift: true), hasMarkedText: false, singleLine: false), .passThrough, "\(code)")
        }
        XCTAssertEqual(routeStickyKey(KeyInput(code: KeyCode.escape), hasMarkedText: false, singleLine: false), .stickyDone)
        XCTAssertEqual(routeStickyKey(KeyInput(code: KeyCode.returnKey, command: true), hasMarkedText: false, singleLine: false), .stickyMakeTask)
        XCTAssertEqual(routeStickyKey(KeyInput(code: KeyCode.z, command: true), hasMarkedText: false, singleLine: false), .textUndo)
        XCTAssertEqual(routeStickyKey(KeyInput(code: KeyCode.z, command: true, shift: true), hasMarkedText: false, singleLine: false), .textRedo)
        XCTAssertEqual(routeStickyKey(KeyInput(code: KeyCode.v, command: true), hasMarkedText: false, singleLine: false), .edit(.paste))
        XCTAssertEqual(routeStickyKey(KeyInput(code: KeyCode.space, option: true), hasMarkedText: false, singleLine: false), .leave)
        XCTAssertEqual(routeStickyKey(KeyInput(code: KeyCode.escape), hasMarkedText: true, singleLine: false), .passThrough)
    }

    func testTheCardStickyHandlesReturnAndEscItself() {
        XCTAssertEqual(routeStickyKey(KeyInput(code: KeyCode.returnKey), hasMarkedText: false, singleLine: true), .passThrough)
        XCTAssertEqual(routeStickyKey(KeyInput(code: KeyCode.escape), hasMarkedText: false, singleLine: true), .passThrough)
        XCTAssertEqual(routeStickyKey(KeyInput(code: KeyCode.returnKey, command: true), hasMarkedText: false, singleLine: true), .swallow)
    }

    func testHintsSayWhatReturnAndShiftReturnDo() {
        XCTAssertTrue(hintText(.text).contains("Shift-Return"))
        XCTAssertTrue(hintText(.textDueLater).contains("Shift-Return"))
    }
}

final class TaskStickyTests: XCTestCase {
    func testNewestRowWinsAndEmptyClears() {
        let rows: [(id: Int64, taskID: Int64, note: String?)] = [(1, 7, "old"), (5, 7, "newest"), (3, 7, "middle"), (2, 8, "kept"), (4, 9, "x"), (6, 9, "  ")]
        XCTAssertEqual(TaskSticky.newest(rows), [7: "newest", 8: "kept"])
    }

    func testCommitWritesOneLogRowInTheAgreedShape() throws {
        let url = try TestDB.makeCopy()
        let database = TodoDatabase(url: url)
        let id = try database.addTask(title: "Sticky shape check \(UUID().uuidString.prefix(6))")
        let before = TestDB.query(url, "SELECT status, section, title FROM tasks WHERE id = \(id)")
        XCTAssertTrue(try database.setTaskSticky(taskID: id, note: "left off at\nslide 4 "))
        let rows = TestDB.query(url, "SELECT action, from_status, to_status, note FROM task_logs WHERE task_id = \(id) AND action = 'sticky'")
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?[0], "sticky")
        XCTAssertNil(rows.first?[1] ?? nil)
        XCTAssertNil(rows.first?[2] ?? nil)
        XCTAssertEqual(rows.first?[3], "left off at slide 4")
        XCTAssertEqual(try database.loadSnapshot().taskStickies[id], "left off at slide 4")
        // The same words again write nothing; the task itself never changes.
        XCTAssertFalse(try database.setTaskSticky(taskID: id, note: "left off at slide 4"))
        XCTAssertEqual(TestDB.query(url, "SELECT COUNT(*) FROM task_logs WHERE task_id = \(id) AND action = 'sticky'").first?[0], "1")
        XCTAssertEqual(TestDB.query(url, "SELECT status, section, title FROM tasks WHERE id = \(id)"), before)
        // Empty clears it, as a newer row.
        XCTAssertTrue(try database.setTaskSticky(taskID: id, note: "  "))
        XCTAssertNil(try database.loadSnapshot().taskStickies[id])
        XCTAssertFalse(try database.setTaskSticky(taskID: id, note: ""))
        XCTAssertThrowsError(try database.setTaskSticky(taskID: 999_999_999, note: "x"))
    }
}

/// A panel save and an agent append at the same instant: both take the engine's `sticky` lock, so they queue and nothing is lost.
final class StickyLockRaceTests: XCTestCase {
    private func home() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("woozy-sticky-race-\(UUID().uuidString)")
    }

    /// The engine's append, step for step (engine/core.py `add_to_sticky`): under the lock, read, add one line and a newline, write atomically.
    private func agentAppend(_ file: StickyFile, _ line: String) throws {
        try file.withLock(timeout: 10) {
            let before = file.read() ?? ""
            let glue = !before.isEmpty && !before.hasSuffix("\n") ? "\n" : ""
            try file.write(before + glue + line + "\n")
        }
    }

    func testPanelSavesAndAgentAppendsQueueAndNothingIsLost() throws {
        let file = StickyFile(url: home().appendingPathComponent("sticky.md"))
        try file.write("start\n")
        let rounds = 40
        DispatchQueue.concurrentPerform(iterations: 2) { worker in
            if worker == 0 {
                for index in 0..<rounds {
                    do { try agentAppend(file, "agent \(index)") } catch { XCTFail("append \(index)") }
                }
            } else {
                // The panel, typing a line at a time and saving each: its base is what it last saw on disk.
                var base = "start\n"
                var mine = base
                for index in 0..<rounds {
                    mine = StickyLines.appending("panel \(index)", to: mine)
                    guard let saved = try? file.commit(base: base, mine: mine, timeout: 10) else { return XCTFail("commit \(index)") }
                    base = saved
                    mine = saved
                }
            }
        }
        let lines = Set((file.read() ?? "").components(separatedBy: "\n"))
        for index in 0..<rounds {
            XCTAssertTrue(lines.contains("agent \(index)"), "agent \(index) was overwritten")
            XCTAssertTrue(lines.contains("panel \(index)"), "panel \(index) was overwritten")
        }
        XCTAssertTrue(lines.contains("start"))
    }

    func testTheLockIsTheEnginesFileAndAHeldLockIsNeverWrittenPast() throws {
        let file = StickyFile(url: home().appendingPathComponent("sticky.md"))
        XCTAssertEqual(file.lockURL.lastPathComponent, "sticky.lock")
        XCTAssertEqual(file.lockURL.deletingLastPathComponent(), file.url.deletingLastPathComponent())
        let held = expectation(description: "held")
        let release = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            try? file.withLock { held.fulfill(); release.wait() }
        }
        wait(for: [held], timeout: 5)
        XCTAssertThrowsError(try file.commit(base: "", mine: "typed", timeout: 0.2))
        XCTAssertNil(file.read())
        release.signal()
        XCTAssertEqual(try file.commit(base: "", mine: "typed", timeout: 5), "typed")
    }

    #if !os(Windows)
    /// The real engine's kind of lock, from another process: Python's fcntl.flock on the same sticky.lock, as engine/core.py takes it.
    func testAPythonFlockHolderMakesThePanelSaveWaitAndMerge() throws {
        guard FileManager.default.isExecutableFile(atPath: "/usr/bin/python3") else { throw XCTSkip("no python3") }
        let file = StickyFile(url: home().appendingPathComponent("sticky.md"))
        try FileManager.default.createDirectory(at: file.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let ready = file.url.deletingLastPathComponent().appendingPathComponent("ready")
        let script = """
        import fcntl, os, sys, time
        lock, sticky, ready = sys.argv[1], sys.argv[2], sys.argv[3]
        with open(lock, "a") as handle:
            fcntl.flock(handle, fcntl.LOCK_EX)
            open(ready, "w").close()
            time.sleep(0.6)
            before = open(sticky).read() if os.path.exists(sticky) else ""
            tmp = sticky + ".py.tmp"
            open(tmp, "w").write(before + "from the agent\\n")
            os.replace(tmp, sticky)
            fcntl.flock(handle, fcntl.LOCK_UN)
        """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = ["-I", "-c", script, file.lockURL.path, file.url.path, ready.path]
        try process.run()
        let deadline = Date().addingTimeInterval(10)
        while !FileManager.default.fileExists(atPath: ready.path), Date() < deadline { usleep(10_000) }
        // The panel saves while the agent holds the lock: it waits, then merges onto the agent's line.
        let saved = try file.commit(base: "", mine: "his line", timeout: 5)
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        XCTAssertEqual(Set(saved.components(separatedBy: "\n")).intersection(["his line", "from the agent"]).count, 2)
        XCTAssertEqual(file.read(), saved)
    }
    #endif
}
