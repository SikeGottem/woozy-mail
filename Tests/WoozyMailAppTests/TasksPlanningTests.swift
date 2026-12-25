// Tests the Today list's planning moves with a fake list: which tasks the catch-up pass holds and in what order, the day and section each choice writes, Undo, that nothing is ever completed, and that a calendar drop blocks only the dragged task, only in time to come.
import CoreGraphics
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCore

/// Records every call; never a real list.
private final class PlanningList: TaskListSource, @unchecked Sendable {
    private let lock = NSLock()
    private var tasks: [TodoItem]
    private var calls: [String] = []
    private var pile: [TodoItem]
    var refusal: String?
    var blocks = true
    /// Answers a drop as Woozy Todo's engine does.
    var asksFirst = false

    init(_ tasks: [TodoItem], pile: [TodoItem] = []) { self.tasks = tasks; self.pile = pile }

    var log: [String] { lock.withLock { calls } }

    func today() async throws -> TodoDay { lock.withLock { TodoDay(tasks: tasks, asOf: snapshotNow, pile: pile) } }
    func complete(id: Int) async throws -> String? { lock.withLock { calls.append("complete \(id)") }; return nil }
    func add(title: String) async throws -> CreatedTask { CreatedTask(id: 99, title: title) }
    func undo(changeID: String) async throws { lock.withLock { calls.append("undo \(changeID)") } }

    func reschedule(id: Int, day: String?, section: String?, clearsTime: Bool) async throws -> String? {
        try lock.withLock {
            calls.append("move \(id) \(day ?? "none") \(section ?? "-")\(clearsTime ? " notime" : "")")
            if let refusal { throw MailError(refusal) }
            if let index = tasks.firstIndex(where: { $0.id == id }) { tasks[index].dueDate = day }
            pile.removeAll { $0.id == id }
            return "m-\(id)"
        }
    }

    func moveToIdeas(id: Int) async throws -> String? {
        lock.withLock { calls.append("ideas \(id)"); pile.removeAll { $0.id == id } }
        return "i-\(id)"
    }

    func drop(id: Int) async throws -> TaskDrop {
        try lock.withLock {
            calls.append("drop \(id)")
            if let refusal { throw MailError(refusal) }
            if asksFirst { return .waitsForYes }
            pile.removeAll { $0.id == id }
            return .dropped(changeID: "d-\(id)")
        }
    }

    var canBlockTime: Bool { blocks }

    func blockTime(id: Int, start: Date, end: Date) async throws -> String? {
        lock.withLock {
            calls.append("block \(id) \(Int(end.timeIntervalSince(start) / 60))m")
            return "b-\(id)"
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

/// Thursday 26 Nov 2026, 2:10 pm in Sydney.
private let today = "2026-11-26"

@Suite struct CatchUpRules {
    @Test func earlierIsOldestDayThenTimeThenListOrderAndLeavesTodayAlone() {
        let items = [
            TodoItem(id: 1, title: "Today", dueDate: today),
            TodoItem(id: 2, title: "Tue late", dueDate: "2026-11-24", dueTime: "17:00"),
            TodoItem(id: 3, title: "No date"),
            TodoItem(id: 4, title: "Old", dueDate: "2026-11-02"),
            TodoItem(id: 5, title: "Tue early", dueDate: "2026-11-24", dueTime: "09:00"),
            TodoItem(id: 6, title: "Tue no time", dueDate: "2026-11-24"),
            TodoItem(id: 7, title: "Late today", dueDate: today, dueTime: "13:00", minutesLate: 70),
            TodoItem(id: 8, title: "Tue no time either", dueDate: "2026-11-24"),
            TodoItem(id: 9, title: "Rubbish", dueDate: "soon"),
        ]
        #expect(CatchUp.earlier(items, today: today).map(\.id) == [4, 5, 2, 6, 8])
    }

    @Test func eachChoiceIsADayFromTheClock() {
        #expect(CatchUp.day(for: .today, now: snapshotNow) == today)
        #expect(CatchUp.day(for: .tomorrow, now: snapshotNow) == "2026-11-27")
        #expect(CatchUp.day(for: .nextWeek, now: snapshotNow) == "2026-12-03", "a week on, as the Tasks screen's due menu has it")
        #expect(CatchUp.day(for: .day("2026-12-25"), now: snapshotNow) == "2026-12-25")
        #expect(CatchUp.day(for: .day("christmas"), now: snapshotNow) == nil)
        #expect(CatchUp.day(for: .noDate, now: snapshotNow) == nil)
    }

    @Test func onlyALaterDayTakesAPinnedTaskOffToday() {
        #expect(CatchUp.section(for: "2026-11-27", current: "today", today: today) == "this_week")
        #expect(CatchUp.section(for: "2026-11-27", current: "later", today: today) == nil)
        #expect(CatchUp.section(for: today, current: "today", today: today) == nil)
        #expect(CatchUp.section(for: nil, current: "today", today: today) == nil)
    }

    @Test func movingToTodayDropsATimeAlreadyGone() {
        let morning = TodoItem(id: 1, title: "x", dueDate: "2026-11-25", dueTime: "09:00")
        let evening = TodoItem(id: 2, title: "y", dueDate: "2026-11-25", dueTime: "17:00")
        #expect(CatchUp.clearsTime(morning, day: today, now: snapshotNow))
        #expect(!CatchUp.clearsTime(evening, day: today, now: snapshotNow))
        #expect(!CatchUp.clearsTime(morning, day: "2026-11-27", now: snapshotNow), "another day keeps its time")
    }

    @Test func wordsAreCalm() {
        #expect(CatchUp.fromWords("2026-11-24", now: snapshotNow) == "From Tue")
        #expect(CatchUp.fromWords("2026-11-17", now: snapshotNow) == "From 17 Nov")
        #expect(CatchUp.fromWords(today, now: snapshotNow) == nil)
        #expect(CatchUp.lineWords(3) == "3 from earlier")
        #expect(CatchUp.movedWords(.tomorrow, day: "2026-11-27", title: "Book the dentist", now: snapshotNow) == "Tomorrow: Book the dentist")
        #expect(CatchUp.movedWords(.nextWeek, day: "2026-12-03", title: "Book", now: snapshotNow) == "Thu 3 Dec: Book")
    }
}

@MainActor
@Suite struct CatchUpPassTests {
    private func make(_ list: PlanningList) async -> (TasksModel, () -> [(String, String?)], () -> (() -> Void)?) {
        let model = TasksModel(source: list, clock: { snapshotNow })
        var notes: [(String, String?)] = []
        var action: (() -> Void)?
        model.toast = { text, verb, _, run in notes.append((text, verb)); action = run }
        await model.refresh()
        return (model, { notes }, { action })
    }

    private var list: PlanningList {
        PlanningList([
            TodoItem(id: 1, title: "Today's", dueDate: today),
            TodoItem(id: 2, title: "Pinned from Tue", dueDate: "2026-11-24", section: "today"),
            TodoItem(id: 3, title: "From long ago", dueDate: "2026-11-10"),
            TodoItem(id: 4, title: "From Wed", dueDate: "2026-11-25", dueTime: "09:00"),
        ])
    }

    @Test func thePassWalksOldestFirstAndMovesWithUndoNeverCompleting() async {
        let list = self.list
        let (model, notes, action) = await make(list)
        #expect(model.earlier.map(\.id) == [3, 2, 4])
        model.openCatchUp()
        #expect(model.catchUpTask?.id == 3)
        #expect(model.catchUpPosition?.at == 1)

        model.move(.nextWeek)
        #expect(model.catchUpTask?.id == 2, "on to the next at once")
        #expect(model.earlier.map(\.id) == [2, 4], "the moved one leaves the count at once")
        #expect(await waitFor { list.log.contains("move 3 2026-12-03 -") })
        #expect(await waitFor { notes().last?.1 == "Undo" })

        model.move(.tomorrow)
        #expect(await waitFor { list.log.contains("move 2 2026-11-27 this_week") }, "a pinned task leaves Today for a later day")

        model.move(.today)
        #expect(await waitFor { list.log.contains("move 4 2026-11-26 - notime") }, "a morning gone by is not brought back late")
        #expect(model.catchUp == nil, "the pass closes when nothing is left")
        #expect(await waitFor { notes().count == 3 })
        #expect(notes().last?.0 == "Today: From Wed")

        // Undo of the last move puts it back.
        let undo = action()
        #expect(undo != nil)
        undo?()
        #expect(await waitFor { list.log.contains("undo m-4") })
        #expect(!list.log.contains { $0.hasPrefix("complete") }, "the pass never completes a task")
    }

    @Test func skipAndPickADayAndNoDate() async {
        let list = self.list
        let (model, _, _) = await make(list)
        model.openCatchUp()
        model.skipCatchUp()
        #expect(model.catchUpTask?.id == 2)
        model.togglePickDay()
        #expect(model.catchUp?.picking == true)
        model.move(.day("2026-12-24"))
        #expect(model.catchUp?.picking == false)
        model.move(.noDate)
        #expect(await waitFor { list.log.contains("move 2 2026-12-24 this_week") && list.log.contains("move 4 none -") })
        #expect(model.catchUp == nil)
        #expect(model.earlier.map(\.id) == [3], "skipped is still there for next time")
    }

    private var piled: PlanningList {
        PlanningList([TodoItem(id: 1, title: "Today's", dueDate: today)], pile: [
            TodoItem(id: 11, title: "Library card", untouchedDays: 23),
            TodoItem(id: 12, title: "Brand guide", project: "Fernhill", untouchedDays: 18),
            TodoItem(id: 13, title: "Print shop", untouchedDays: 12),
            TodoItem(id: 14, title: "Old laptop", untouchedDays: 9),
        ])
    }

    @Test func thePileGoesOneAtATimeToTodayADayIdeasOrOffTheList() async {
        let list = piled
        let (model, notes, action) = await make(list)
        #expect(model.pile.map(\.id) == [11, 12, 13, 14])
        #expect(!list.log.contains { !$0.isEmpty }, "nothing moves by itself")
        model.openPile()
        #expect(model.pilePosition?.of == 4)

        model.clear(.today)
        #expect(model.pileTask?.id == 12, "on to the next at once")
        #expect(await waitFor { list.log.contains("move 11 2026-11-26 -") && notes().count == 1 })
        model.togglePileDay()
        model.clear(.day("2026-12-24"))
        #expect(model.pilePass?.picking == false)
        #expect(await waitFor { list.log.contains("move 12 2026-12-24 -") && notes().count == 2 })
        model.clear(.ideas)
        #expect(await waitFor { list.log.contains("ideas 13") && notes().last?.0 == "Ideas: Print shop" })

        // Undone while the pass is open: it comes back to be decided again, though the list now counts it as touched.
        action()?()
        #expect(await waitFor { list.log.contains("undo i-13") && model.pileTask?.id == 13 })
        #expect(model.pile.map(\.id).sorted() == [13, 14])
        model.skipPile()
        model.clear(.drop)
        #expect(await waitFor { notes().last?.0 == "Dropped: Old laptop" })
        #expect(notes().last?.1 == "Undo")
        #expect(model.pilePass == nil, "the pass closes at the end")
        #expect(!list.log.contains { $0.hasPrefix("complete") })
    }

    @Test func aDropWoozyTodoHoldsForAYesSaysSoAndIsNotAskedTwice() async {
        let list = piled
        list.asksFirst = true
        let (model, notes, _) = await make(list)
        model.openPile()
        model.clear(.drop)
        #expect(await waitFor { notes().count == 1 })
        #expect(notes().last?.0 == "Not dropped yet. Confirm it in Woozy Todo: Library card")
        #expect(notes().last?.1 == nil, "nothing changed, so nothing to undo")
        #expect(model.pile.map(\.id) == [12, 13, 14])
    }

    @Test func aDropThatFailsComesBack() async {
        let list = piled
        list.refusal = "Task 11 is not open."
        let (model, notes, _) = await make(list)
        model.openPile()
        model.clear(.drop)
        #expect(await waitFor { notes().last?.0 == "Couldn't drop it. Task 11 is not open." })
        #expect(model.pileTask?.id == 11)
        #expect(model.pile.count == 4)
    }

    @Test func onlyOnePassIsOpenAndThePileSaysHowLong() async {
        let list = PlanningList([TodoItem(id: 3, title: "From long ago", dueDate: "2026-11-10")], pile: [TodoItem(id: 11, title: "Card", untouchedDays: 23)])
        let (model, _, _) = await make(list)
        model.openCatchUp()
        model.openPile()
        #expect(model.catchUp == nil && model.pilePass != nil)
        model.openCatchUp()
        #expect(model.catchUp != nil && model.pilePass == nil)
        #expect(ClearPile.untouchedWords(9) == "Idle 9 days")
        #expect(ClearPile.untouchedWords(23) == "Idle 3 weeks")
    }

    @Test func aRefusedMoveComesBackWithTheListsWords() async {
        let list = self.list
        list.refusal = "A repeating task needs a due date."
        let (model, notes, _) = await make(list)
        model.openCatchUp()
        model.move(.noDate)
        #expect(await waitFor { notes().last?.0 == "Couldn't move it. A repeating task needs a due date." })
        #expect(model.earlier.map(\.id) == [3, 2, 4])
        #expect(model.catchUpTask?.id == 3, "the pass goes back to it")
    }
}

@MainActor
@Suite struct TaskDropTests {
    private let shop = TodoItem(id: 904, title: "Pick a shop icon", estimatedMinutes: 45)
    private let friday = LocalTime.date(fromDay: "2026-11-27")!

    @Test func theBlockIsSizedByTheEstimateAndSnapsToTheQuarter() {
        #expect(TasksModel.blockMinutes(shop) == 45)
        #expect(TasksModel.blockMinutes(TodoItem(id: 1, title: "x")) == 30)
        let slot = TasksModel.slot(for: shop, day: friday, y: 14.4 * 50, hourHeight: 50)
        #expect(slot.start == CalendarModel.wallTime(minutes: 14 * 60 + 15, on: friday))
        #expect(slot.end.timeIntervalSince(slot.start) == 45 * 60)
        let late = TasksModel.slot(for: shop, day: friday, y: 23.9 * 50, hourHeight: 50)
        #expect(late.end <= CalendarModel.wallTime(minutes: 24 * 60, on: friday), "never past the day's end")
    }

    @Test func onlyTheDraggedTasksOwnTextMakesABlockAndOnlyOnTheDrop() async {
        let list = PlanningList([shop])
        let model = TasksModel(source: list, clock: { snapshotNow })
        var notes: [(String, String?)] = []
        var undo: (() -> Void)?
        model.toast = { text, verb, _, run in notes.append((text, verb)); undo = run }
        var refreshed = 0
        model.blocksChanged = { refreshed += 1 }
        await model.refresh()

        model.hoverDrop(day: friday, y: 700, hourHeight: 50)
        #expect(model.dropSlot == nil, "no drag, no ghost")
        await model.drop(text: "Pick a shop icon", day: friday, y: 700, hourHeight: 50).value
        #expect(list.log.isEmpty, "text from elsewhere blocks nothing")

        model.beginDrag(shop)
        model.hoverDrop(day: friday, y: 700, hourHeight: 50)
        #expect(model.dropSlot?.taskID == 904)
        #expect(list.log.isEmpty, "hovering writes nothing")
        await model.drop(text: "Something else", day: friday, y: 700, hourHeight: 50).value
        #expect(list.log.isEmpty)
        #expect(model.dragging == nil && model.dropSlot == nil)

        model.beginDrag(shop)
        await model.drop(text: "Pick a shop icon", day: friday, y: 700, hourHeight: 50).value
        #expect(list.log == ["block 904 45m"])
        #expect(refreshed == 1)
        #expect(notes.last?.1 == "Undo")
        undo?()
        #expect(await waitFor { list.log.last == "undo b-904" && refreshed == 2 }, "Undo takes the block away and the calendar reads again")
    }

    @Test func aTimeGoneByOrAListWithNoCalendarBlocksNothing() async {
        let list = PlanningList([shop])
        let model = TasksModel(source: list, clock: { snapshotNow })
        var notes: [String] = []
        model.toast = { text, _, _, _ in notes.append(text) }
        model.beginDrag(shop)
        await model.drop(text: shop.title, day: LocalTime.date(fromDay: today)!, y: 9 * 50, hourHeight: 50).value
        #expect(list.log.isEmpty)
        #expect(notes.last?.hasPrefix("That time has gone by") == true)

        list.blocks = false
        model.beginDrag(shop)
        model.hoverDrop(day: friday, y: 700, hourHeight: 50)
        #expect(model.dropSlot == nil)
        await model.drop(text: shop.title, day: friday, y: 700, hourHeight: 50).value
        #expect(list.log.isEmpty)
    }
}
