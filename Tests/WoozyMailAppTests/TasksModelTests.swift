// Tests today's tasks inside the mail app: a tick and an add show at once, are written through the list's own engine, and come back with a reason when that fails.
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCore

/// A list that waits to be told before it answers a write, and can be told to refuse.
private final class GatedList: TaskListSource, @unchecked Sendable {
    private let lock = NSLock()
    private var tasks: [TodoItem] = [
        TodoItem(id: 1, title: "Send Nadia the drafts", dueDate: "2026-11-26", dueTime: "17:00"),
        TodoItem(id: 2, title: "Fernhill signage proof", inProgress: true),
    ]
    private var calls: [String] = []
    private var gates: [CheckedContinuation<Void, Never>] = []
    var held = false
    var refusal: String?
    var readFailure: String?
    var asOf = snapshotNow.addingTimeInterval(-60)

    var log: [String] { lock.withLock { calls } }
    /// Writes held at the gate right now.
    var waiting: Int { lock.withLock { gates.count } }
    func release() { lock.withLock { let waiting = gates; gates = []; return waiting }.forEach { $0.resume() } }

    private func gate() async {
        guard lock.withLock({ held }) else { return }
        await withCheckedContinuation { continuation in lock.withLock { gates.append(continuation) } }
    }

    func today() async throws -> TodoDay {
        try lock.withLock {
            if let readFailure { throw MailError(readFailure) }
            return TodoDay(tasks: tasks, asOf: asOf)
        }
    }

    func complete(id: Int) async throws -> String? {
        await gate()
        return try lock.withLock {
            calls.append("complete \(id)")
            if let refusal { throw MailError(refusal) }
            tasks.removeAll { $0.id == id }
            return "change-\(id)"
        }
    }

    func add(title: String) async throws -> CreatedTask {
        await gate()
        return try lock.withLock {
            calls.append("add \(title)")
            if let refusal { throw MailError(refusal) }
            tasks.append(TodoItem(id: 50 + tasks.count, title: title))
            return CreatedTask(id: 50 + tasks.count, title: title)
        }
    }

    func undo(changeID: String) async throws {
        lock.withLock {
            calls.append("undo \(changeID)")
            tasks.insert(TodoItem(id: 1, title: "Send Nadia the drafts", dueDate: "2026-11-26", dueTime: "17:00"), at: 0)
        }
    }
}

@MainActor
private func waitFor(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<400 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return condition()
}

@MainActor
@Suite struct TasksInMail {
    private func make(_ list: GatedList) async -> (TasksModel, () -> [(String, String?)], () -> (() -> Void)?) {
        let model = TasksModel(source: list, clock: { snapshotNow })
        var notes: [(String, String?)] = []
        var action: (() -> Void)?
        model.toast = { text, label, _, run in
            notes.append((text, label))
            action = run
        }
        await model.refresh()
        return (model, { notes }, { action })
    }

    @Test func theListIsTodaysTasksInTheirOrder() async {
        let (model, _, _) = await make(GatedList())
        #expect(model.status == .ready)
        #expect(model.items.map(\.title) == ["Send Nadia the drafts", "Fernhill signage proof"])
        #expect(model.openCount == 2)
        #expect(model.next?.id == 1)
        #expect(model.staleSince == nil)
    }

    @Test func aTickIsStruckAtOnceAndWrittenBehindIt() async {
        let list = GatedList()
        list.held = true
        let (model, notes, _) = await make(list)
        model.tick(model.items[0])
        #expect(model.isTicked(model.items[0]), "struck on the click, before the engine answers")
        #expect(model.openCount == 1)
        #expect(model.next?.id == 2)
        #expect(await waitFor { list.waiting == 1 })
        #expect(list.log.isEmpty, "held at the gate: not written yet")
        list.release()
        #expect(await waitFor { model.items.count == 1 })
        #expect(list.log == ["complete 1"])
        #expect(model.ticked.isEmpty)
        #expect(await waitFor { notes().count == 1 })
        #expect(notes().first?.0 == "Done: Send Nadia the drafts")
        #expect(notes().first?.1 == "Undo")
    }

    @Test func undoBringsTheTaskBack() async {
        let list = GatedList()
        let (model, notes, action) = await make(list)
        model.tick(model.items[0])
        #expect(await waitFor { notes().count == 1 })
        action()?()
        #expect(await waitFor { model.items.count == 2 })
        #expect(list.log == ["complete 1", "undo change-1"])
        #expect(!model.isTicked(model.items[0]))
    }

    @Test func aRefusedTickComesBackWithTheReason() async {
        let list = GatedList()
        list.refusal = "Woozy Todo said: Task #1 has 2 open subtasks."
        let (model, notes, _) = await make(list)
        model.tick(model.items[0])
        #expect(await waitFor { notes().count == 1 })
        #expect(model.ticked.isEmpty && model.items.count == 2)
        #expect(notes().first?.0 == "Couldn't tick it off. Woozy Todo said: Task #1 has 2 open subtasks.")
        #expect(notes().first?.1 == nil)
    }

    @Test func aSecondClickOnATickedTaskDoesNothing() async {
        let list = GatedList()
        list.held = true
        let (model, _, _) = await make(list)
        let first = model.items[0]
        model.tick(first)
        model.tick(first)
        #expect(await waitFor { list.waiting == 1 })
        list.release()
        #expect(await waitFor { model.items.count == 1 })
        #expect(list.log == ["complete 1"])
    }

    @Test func aTypedTaskShowsAtOnceAndGoesToTheList() async {
        let list = GatedList()
        list.held = true
        let (model, _, _) = await make(list)
        model.draft = "  Book the studio  "
        model.add()
        #expect(model.draft.isEmpty)
        #expect(model.pending.map(\.title) == ["Book the studio"])
        #expect(model.openCount == 3)
        #expect(await waitFor { list.waiting == 1 })
        list.release()
        #expect(await waitFor { model.pending.isEmpty })
        #expect(list.log == ["add Book the studio"])
        #expect(model.items.last?.title == "Book the studio")
        model.draft = "   "
        model.add()
        #expect(list.log.count == 1, "nothing typed, nothing added")
    }

    @Test func aFailedAddGivesTheWordsBack() async {
        let list = GatedList()
        list.refusal = "Woozy Todo wasn't found."
        let (model, notes, _) = await make(list)
        model.draft = "Book the studio"
        model.add()
        #expect(await waitFor { notes().count == 1 })
        #expect(model.pending.isEmpty)
        #expect(model.draft == "Book the studio")
        #expect(notes().first?.0 == "Couldn't add it. Woozy Todo wasn't found.")
    }

    @Test func anOldListSaysHowOldAndAFailedReadKeepsTheRows() async {
        let list = GatedList()
        list.asOf = snapshotNow.addingTimeInterval(-45 * 60)
        let (model, _, _) = await make(list)
        #expect(model.staleSince == list.asOf)
        list.readFailure = "Woozy Todo's list couldn't be read."
        await model.refresh()
        #expect(model.status == .unavailable("Woozy Todo's list couldn't be read."))
        #expect(model.items.count == 2, "what was on show stays")
    }

    @Test func withNoWoozyTodoThereIsNoListAndNothingRuns() async {
        let model = TasksModel(source: nil, clock: { snapshotNow })
        await model.refresh()
        model.draft = "x"
        model.add()
        #expect(!model.isOn && model.status == .idle && model.pending.isEmpty)
    }

    @Test func theSampleListTicksAddsAndUndoes() async throws {
        let sample = SampleTaskList(now: snapshotNow)
        #expect(try await sample.today().tasks.count == 4)
        let change = try await sample.complete(id: 902)
        #expect(try await sample.today().tasks.map(\.id) == [901, 903, 904])
        try await sample.undo(changeID: change ?? "")
        #expect(try await sample.today().tasks.map(\.id) == [901, 902, 903, 904])
        _ = try await sample.add(title: "New one")
        #expect(try await sample.today().tasks.last?.title == "New one")
    }
}
