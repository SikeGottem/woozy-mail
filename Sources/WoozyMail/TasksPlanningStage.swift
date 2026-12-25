// Stages the Today list's planning moves for the live pictures: the catch-up pass open on its first task, "Clear the pile" on its second, a task being dragged over the week, and one dropped as a block.
import Foundation
import WoozyMailCore

/// The calendar with the pass open on the oldest task from earlier.
@MainActor
func stageCatchUpPass(_ model: AppModel) async {
    model.show(.calendar)
    model.tasks.openCatchUp()
}

/// The calendar with "Clear the pile" open on its second task, one with a project.
@MainActor
func stagePilePass(_ model: AppModel) {
    model.show(.calendar)
    model.tasks.openPile()
    model.tasks.skipPile()
}

/// Friday 2 pm in the sample week: free, and still to come at the pictures' "now".
@MainActor
private func stageDropSlot(_ model: AppModel) -> (TodoItem, TaskDropSlot)? {
    guard let item = model.tasks.items.first(where: { $0.title.hasPrefix("Pick a shop icon") }) else { return nil }
    let friday = LocalTime.calendar.date(byAdding: .day, value: 4, to: model.calendar.periodStart)!
    let slot = TasksModel.slot(for: item, day: friday, y: 14 * WeekSheet.hourHeight, hourHeight: WeekSheet.hourHeight)
    return (item, slot)
}

/// A task from the list held over Friday afternoon: the ghost shows where its block would go. Nothing is written.
@MainActor
func stageTaskDrag(_ model: AppModel) {
    model.show(.calendar)
    guard let (item, slot) = stageDropSlot(model) else { return }
    model.tasks.beginDrag(item)
    model.tasks.dropSlot = slot
}

/// The same task dropped: the block is on Friday, and the note at the foot offers Undo.
@MainActor
func stageTaskDropped(_ model: AppModel) async {
    model.show(.calendar)
    guard let (item, slot) = stageDropSlot(model) else { return }
    await model.tasks.block(item, slot: slot).value
}
