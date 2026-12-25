// Tests which tasks count as the pile and in what order.
import Testing
import WoozyMailCore

@Suite struct TaskPileTests {
    @Test func onlyUndatedUnstartedTasksLeftAWeekAreInItLongestFirst() {
        let tasks = [
            TodoItem(id: 1, title: "A week", section: "this_week", untouchedDays: 7),
            TodoItem(id: 2, title: "Six days", untouchedDays: 6),
            TodoItem(id: 3, title: "Longest", untouchedDays: 40),
            TodoItem(id: 4, title: "Has a day", dueDate: "2026-12-01", untouchedDays: 40),
            TodoItem(id: 5, title: "Started", inProgress: true, untouchedDays: 40),
            TodoItem(id: 6, title: "Pinned", section: "today", untouchedDays: 40),
            TodoItem(id: 7, title: "An idea already", section: "someday", untouchedDays: 40),
            TodoItem(id: 8, title: "Nobody knows"),
            TodoItem(id: 9, title: "Also a week", untouchedDays: 7),
        ]
        #expect(TaskPile.pile(tasks).map(\.id) == [3, 1, 9])
    }
}
