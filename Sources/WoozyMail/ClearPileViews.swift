// What the Today list draws for "Clear the pile": the quiet "12 in the pile" line and, once clicked, one untouched task at a time with Today, Pick a day, Ideas and Drop.
import SwiftUI
import WoozyMailCore

/// One quiet line above the list while the pile holds anything. A click opens the pass in its place.
struct PileLine: View {
    var tasks: TasksModel
    var margin: CGFloat
    var style: TypeStyle
    var now: Date

    var body: some View {
        if let pass = tasks.pilePass, let task = tasks.pileTask {
            PassCard(name: "Clear the pile", caption: caption(task), title: task.title, detail: task.project, margin: margin, style: style, now: now,
                     picking: pass.picking, pick: { tasks.clear(.day($0)) }, skip: { tasks.skipPile() }, close: { tasks.closePile() }) {
                Chip(title: ClearPile.Choice.today.label) { tasks.clear(.today) }
                Chip(title: "Pick a day", on: pass.picking) { tasks.togglePileDay() }
                Chip(title: ClearPile.Choice.ideas.label) { tasks.clear(.ideas) }
                Chip(title: ClearPile.Choice.drop.label) { tasks.clear(.drop) }
            }
            // Fresh for each task, so a day picked for the last one never sits picked (and unclickable) on the next.
            .id(task.id)
        } else {
            let count = tasks.pile.count
            if count > 0, tasks.status == .ready {
                PassLine(icon: "square.stack", words: ClearPile.lineWords(count), help: ClearPile.help, margin: margin) { tasks.openPile() }
            }
        }
    }

    /// "Idle 3 weeks · 1 of 12"
    private func caption(_ task: TodoItem) -> String {
        let untouched = ClearPile.untouchedWords(task.untouchedDays)
        guard let position = tasks.pilePosition, position.of > 1 else { return untouched }
        return "\(untouched)  ·  \(position.at) of \(position.of)"
    }
}
