// The Today list's two planning moves: the catch-up pass that walks through tasks from earlier days one at a time and moves each to a new day, and a task dragged onto the calendar to make a block, each written on a click or a drop only and undoable.
import CoreGraphics
import Foundation
import WoozyMailCore

/// A pass while it is open, through tasks from earlier or the pile: the tasks it set out with, in order, and where it has got to.
struct CatchUpPass: Equatable {
    var ids: [Int]
    var index = 0
    /// "Pick a day" is open under the choices.
    var picking = false
}

/// Where a dragged task would be blocked on the calendar.
struct TaskDropSlot: Equatable {
    var taskID: Int
    var title: String
    var start: Date
    var end: Date
}

extension TasksModel {
    private var todayString: String { LocalTime.dayString(clock()) }

    // MARK: Catch up

    /// Today's tasks from an earlier day, oldest first, not counting the ones just moved or ticked here.
    var earlier: [TodoItem] {
        CatchUp.earlier(items, today: todayString).filter { !moved.contains($0.id) && !ticked.contains($0.id) }
    }

    /// The quiet line's click: the pass opens on the oldest. The order is fixed now, so a list read again under it never reshuffles it.
    func openCatchUp() {
        let ids = earlier.map(\.id)
        guard !ids.isEmpty else { return }
        closePile()
        catchUp = CatchUpPass(ids: ids)
    }

    func closeCatchUp() { catchUp = nil }

    /// The task the pass is on: the next in its order still in the list and still from earlier.
    var catchUpTask: TodoItem? {
        guard let pass = catchUp, pass.index < pass.ids.count else { return nil }
        let left = Set(earlier.map(\.id))
        for id in pass.ids[pass.index...] where left.contains(id) { return items.first { $0.id == id } }
        return nil
    }

    /// "2 of 3": where the pass is, counting the ones it set out with.
    var catchUpPosition: (at: Int, of: Int)? {
        guard let pass = catchUp, let task = catchUpTask, let at = pass.ids.firstIndex(of: task.id) else { return nil }
        return (at + 1, pass.ids.count)
    }

    /// Leaves this one as it is for now and goes on to the next.
    func skipCatchUp() {
        guard let task = catchUpTask else { return }
        advance(past: task.id)
    }

    func togglePickDay() { catchUp?.picking.toggle() }

    /// A click on one of the pass's choices: the task's day moves at once, the pass goes on to the next, and the note offers Undo.
    /// Nothing here completes a task.
    func move(_ choice: CatchUp.Choice) {
        guard let source, let item = catchUpTask else { return }
        let now = clock()
        let day = CatchUp.day(for: choice, now: now)
        if case .day = choice, day == nil { return }
        let section = CatchUp.section(for: day, current: item.section, today: todayString)
        let clears = CatchUp.clearsTime(item, day: day, now: now)
        moved.insert(item.id)
        advance(past: item.id)
        Task { [weak self] in
            do {
                let change = try await source.reschedule(id: item.id, day: day, section: section, clearsTime: clears)
                guard let self else { return }
                await self.refresh()
                self.toast(CatchUp.movedWords(choice, day: day, title: item.title, now: now), change == nil ? nil : "Undo", .seconds(6)) { [weak self] in
                    guard let self, let change else { return }
                    Task { await self.unmove(item, change: change) }
                }
            } catch {
                guard let self else { return }
                self.moved.remove(item.id)
                self.rewind(to: item.id)
                self.toast("Couldn't move it. \(Self.reason(error))", nil, .seconds(6), nil)
            }
        }
    }

    private func unmove(_ item: TodoItem, change: String) async {
        guard let source else { return }
        do {
            try await source.undo(changeID: change)
            moved.remove(item.id)
            rewind(to: item.id)
            await refresh()
        } catch {
            toast("Couldn't undo. \(Self.reason(error))", nil, .seconds(6), nil)
        }
    }

    /// On past this task; the pass closes once nothing is left in it.
    private func advance(past id: Int) {
        guard var pass = catchUp else { return }
        if let at = pass.ids.firstIndex(of: id) { pass.index = max(pass.index, at + 1) }
        pass.picking = false
        catchUp = pass
        if catchUpTask == nil { catchUp = nil }
    }

    /// A move that failed or was undone puts its task back where the pass can reach it, while the pass is open.
    private func rewind(to id: Int) {
        guard var pass = catchUp, let at = pass.ids.firstIndex(of: id) else { return }
        pass.index = min(pass.index, at)
        catchUp = pass
    }

    // MARK: Blocks on the calendar

    /// Whether a task can be dropped on the calendar to block time for it.
    var canBlockTime: Bool { source?.canBlockTime ?? false }

    /// How long a block for a task is: its own estimate, else half an hour. Never past the end of the day.
    static func blockMinutes(_ item: TodoItem) -> Int {
        guard let estimate = item.estimatedMinutes, estimate > 0 else { return 30 }
        return min(max(estimate, 15), 8 * 60)
    }

    /// Where a task dropped `y` points down a day's column would go: its top on the quarter hour above the pointer.
    static func slot(for item: TodoItem, day: Date, y: CGFloat, hourHeight: CGFloat) -> TaskDropSlot {
        let length = blockMinutes(item)
        let quarter = Int((Double(y / max(hourHeight, 1)) * 4).rounded(.down)) * 15
        let minutes = min(max(0, quarter), 24 * 60 - length)
        let start = CalendarModel.wallTime(minutes: minutes, on: day)
        return TaskDropSlot(taskID: item.id, title: item.title, start: start, end: start.addingTimeInterval(TimeInterval(length * 60)))
    }

    /// A drag starts on a row.
    func beginDrag(_ item: TodoItem) {
        dragging = item
        dropSlot = nil
    }

    func endDrag() {
        dragging = nil
        dropSlot = nil
    }

    /// The drag is over a day's column: the ghost follows it. Drawing only; nothing is written.
    func hoverDrop(day: Date, y: CGFloat, hourHeight: CGFloat) {
        guard let item = dragging, canBlockTime else { return }
        let slot = Self.slot(for: item, day: day, y: y, hourHeight: hourHeight)
        if dropSlot != slot { dropSlot = slot }
    }

    /// The drag left a day's column.
    func leaveDrop(day: Date) {
        if let slot = dropSlot, LocalTime.calendar.isDate(slot.start, inSameDayAs: day) { dropSlot = nil }
    }

    /// The drop itself. The text a drag carries is the task's title; the drop counts only when that is the dragged task's own, so text
    /// dragged in from another app, or a drag that was cancelled long ago, never makes a block.
    @discardableResult
    func drop(text: String?, day: Date, y: CGFloat, hourHeight: CGFloat) -> Task<Void, Never> {
        guard let item = dragging, canBlockTime, let text, text == item.title else {
            endDrag()
            return Task {}
        }
        let slot = Self.slot(for: item, day: day, y: y, hourHeight: hourHeight)
        endDrag()
        return block(item, slot: slot)
    }

    /// One block for the task from the slot's start to its end, written through the list's engine, then Undo.
    @discardableResult
    func block(_ item: TodoItem, slot: TaskDropSlot) -> Task<Void, Never> {
        guard let source else { return Task {} }
        let now = clock()
        guard slot.start > now else {
            toast("That time has gone by. Drop it on a time still to come.", nil, .seconds(5), nil)
            return Task {}
        }
        let words = "\(Words.weekday(slot.start)) \(shortRange(slot.start, slot.end))"
        return Task { [weak self] in
            do {
                let change = try await source.blockTime(id: item.id, start: slot.start, end: slot.end)
                guard let self else { return }
                await self.blocksChanged()
                let short = item.title.count > 32 ? String(item.title.prefix(31)) + "…" : item.title
                self.toast("Blocked \(words): \(short)", change == nil ? nil : "Undo", .seconds(8)) { [weak self] in
                    guard let self, let change else { return }
                    Task { await self.unblock(change) }
                }
            } catch {
                self?.toast("Couldn't block it. \(Self.reason(error))", nil, .seconds(6), nil)
            }
        }
    }

    private func unblock(_ change: String) async {
        guard let source else { return }
        do {
            try await source.undo(changeID: change)
            await blocksChanged()
        } catch {
            toast("Couldn't undo. \(Self.reason(error))", nil, .seconds(6), nil)
        }
    }
}
