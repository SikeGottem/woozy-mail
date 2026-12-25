// "Clear the pile": goes through the tasks with no day that nobody has touched for a week, one at a time, and puts each in Today, on a day, in Ideas or off the list, on a click only and undoable.
import Foundation
import WoozyMailCore

/// The pass's choices and words, worked out without a list or a window. Which tasks it holds is `TaskPile`, shared with Windows.
enum ClearPile {
    enum Choice: Equatable {
        case today
        case day(String)
        case ideas
        case drop

        /// The words on its button.
        var label: String {
            switch self {
            case .today: "Today"
            case .day: "Pick a day"
            case .ideas: "Ideas"
            case .drop: "Drop"
            }
        }
    }

    /// The line above the list: "12 in the pile".
    static func lineWords(_ count: Int) -> String { "\(count) in the pile" }

    static let help = "No date and untouched for a week or more. Go through them one at a time."

    /// "Idle 9 days", then whole weeks from a fortnight on.
    static func untouchedWords(_ days: Int?) -> String {
        guard let days, days > 0 else { return "No date" }
        if days < 14 { return "Idle \(days) day\(days == 1 ? "" : "s")" }
        return "Idle \(days / 7) weeks"
    }

    /// The note once Woozy Todo has kept a drop for a yes of its own. It has to say the task is still there.
    static func waitsWords(_ title: String) -> String { "Not dropped yet. Confirm it in Woozy Todo: \(CatchUp.short(title))" }
}

extension TasksModel {
    /// The tasks still to go through, longest untouched first, not counting the ones just dealt with here. One put back by Undo stays in
    /// while the pass is open, though undoing it counts as touching it.
    var pile: [TodoItem] {
        let listed = Set(pileItems.map(\.id))
        return (pileItems + putBack.filter { !listed.contains($0.id) }).filter { !cleared.contains($0.id) }
    }

    /// The quiet line's click. The order is fixed now, so a list read again under it never reshuffles it.
    func openPile() {
        let ids = pile.map(\.id)
        guard !ids.isEmpty else { return }
        catchUp = nil
        pilePass = CatchUpPass(ids: ids)
    }

    func closePile() {
        pilePass = nil
        putBack = []
    }

    /// The task the pass is on: the next in its order that is still in the pile.
    var pileTask: TodoItem? {
        guard let pass = pilePass, pass.index < pass.ids.count else { return nil }
        let left = Dictionary(pile.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return pass.ids[pass.index...].lazy.compactMap { left[$0] }.first
    }

    /// "2 of 12": where the pass is, counting the ones it set out with.
    var pilePosition: (at: Int, of: Int)? {
        guard let pass = pilePass, let task = pileTask, let at = pass.ids.firstIndex(of: task.id) else { return nil }
        return (at + 1, pass.ids.count)
    }

    /// Leaves this one in the pile and goes on to the next.
    func skipPile() {
        guard let task = pileTask else { return }
        advancePile(past: task.id)
    }

    func togglePileDay() { pilePass?.picking.toggle() }

    /// A click on one of the choices. The pass goes on at once and the note offers Undo. Nothing here completes or deletes a task.
    func clear(_ choice: ClearPile.Choice) {
        guard let source, let item = pileTask else { return }
        let now = clock()
        let move: CatchUp.Choice?
        switch choice {
        case .today: move = .today
        case .day(let day): move = .day(day)
        case .ideas, .drop: move = nil
        }
        let day = move.flatMap { CatchUp.day(for: $0, now: now) }
        if move != nil, day == nil { return }
        cleared.insert(item.id)
        advancePile(past: item.id)
        Task { [weak self] in
            do {
                var change: String?
                let words: String
                switch choice {
                case .today, .day:
                    change = try await source.reschedule(id: item.id, day: day, section: nil, clearsTime: false)
                    words = CatchUp.movedWords(move ?? .today, day: day, title: item.title, now: now)
                case .ideas:
                    change = try await source.moveToIdeas(id: item.id)
                    words = "Ideas: \(CatchUp.short(item.title))"
                case .drop:
                    switch try await source.drop(id: item.id) {
                    case .dropped(let id):
                        change = id
                        words = "Dropped: \(CatchUp.short(item.title))"
                    case .waitsForYes:
                        words = ClearPile.waitsWords(item.title)
                    }
                }
                guard let self else { return }
                self.putBack.removeAll { $0.id == item.id }
                await self.refresh()
                self.toast(words, change == nil ? nil : "Undo", .seconds(6)) { [weak self] in
                    guard let self, let change else { return }
                    Task { await self.unclear(item, change: change) }
                }
            } catch {
                guard let self else { return }
                self.cleared.remove(item.id)
                self.rewindPile(to: item.id)
                self.toast(choice == .drop ? "Couldn't drop it. \(Self.reason(error))" : "Couldn't move it. \(Self.reason(error))", nil, .seconds(6), nil)
            }
        }
    }

    private func unclear(_ item: TodoItem, change: String) async {
        guard let source else { return }
        do {
            try await source.undo(changeID: change)
            if pilePass != nil, !putBack.contains(where: { $0.id == item.id }) { putBack.append(item) }
            cleared.remove(item.id)
            rewindPile(to: item.id)
            await refresh()
        } catch {
            toast("Couldn't undo. \(Self.reason(error))", nil, .seconds(6), nil)
        }
    }

    /// On past this task; the pass closes once nothing is left in it.
    private func advancePile(past id: Int) {
        guard var pass = pilePass else { return }
        if let at = pass.ids.firstIndex(of: id) { pass.index = max(pass.index, at + 1) }
        pass.picking = false
        pilePass = pass
        if pileTask == nil { closePile() }
    }

    private func rewindPile(to id: Int) {
        guard var pass = pilePass, let at = pass.ids.firstIndex(of: id) else { return }
        pass.index = min(pass.index, at)
        pilePass = pass
    }
}
