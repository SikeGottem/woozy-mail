// Today's tasks from Woozy Todo inside the mail app: the list as the pill has it, a tick and an add that show at once and are written through Woozy Todo's engine.
import Foundation
import Observation
import WoozyMailCore
import WoozyMailTodo

/// The Today lane, kept in step with Woozy Todo. A tick or an add is drawn the moment it is made and written behind it; when
/// the write fails the row comes back and a note says why. Nothing here runs except from a click or Return.
@MainActor
@Observable
final class TasksModel {
    enum Status: Equatable {
        /// Not read yet.
        case idle
        case ready
        /// Woozy Todo is not installed, or its list cannot be read.
        case unavailable(String)
    }

    /// A task typed here that the engine has not answered for yet.
    struct Pending: Identifiable, Equatable {
        var id: Int
        var title: String
    }

    private(set) var items: [TodoItem] = []
    private(set) var status: Status = .idle
    /// When Woozy Todo last wrote the list.
    private(set) var asOf: Date?
    /// Ticked here and on their way out: drawn struck through until the list comes back without them.
    private(set) var ticked: Set<Int> = []
    private(set) var pending: [Pending] = []
    /// What is typed in the add field.
    var draft = ""
    /// The catch-up pass while it is open (TasksModel+Planning.swift).
    var catchUp: CatchUpPass?
    /// Moved in the catch-up pass and on their way out of "from earlier", until the list comes back with their new day.
    var moved: Set<Int> = []
    /// Tasks with no day that have sat untouched, as the list last had them, and the pass through them (ClearPile.swift).
    private(set) var pileItems: [TodoItem] = []
    var pilePass: CatchUpPass?
    /// Dealt with in that pass, until the list comes back without them.
    var cleared: Set<Int> = []
    /// Put back by Undo while that pass is open. The list counts them as touched, so it no longer calls them the pile.
    var putBack: [TodoItem] = []
    /// The task being dragged out of the list: the token a drop on the calendar must match before it makes a block.
    var dragging: TodoItem?
    /// Where the dragged task would land on the calendar, drawn there as a ghost. Nothing is written until the drop.
    var dropSlot: TaskDropSlot?

    /// Set by the app model: a note at the foot of the window, with an optional action.
    @ObservationIgnored var toast: (String, String?, Duration, (() -> Void)?) -> Void = { _, _, _, _ in }
    /// Set by the app model: a block was made or undone, so the calendar reads again.
    @ObservationIgnored var blocksChanged: () async -> Void = {}
    /// How long a list can go unwritten before it is shown as old. The engine's helper rewrites it every few minutes.
    static let staleAfter: TimeInterval = 20 * 60

    @ObservationIgnored let source: TaskListSource?
    @ObservationIgnored let clock: () -> Date
    @ObservationIgnored private var pendingCounter = 0
    @ObservationIgnored private var isAppActive = true
    @ObservationIgnored private var pollWaiter: Task<Void, Never>?
    @ObservationIgnored private var wokeForDeactivation = false

    init(source: TaskListSource? = nil, clock: @escaping () -> Date = { Date() }) {
        self.source = source
        self.clock = clock
    }

    /// False when there is no Woozy Todo to show: the mail app then draws no task list at all.
    var isOn: Bool { source != nil }
    /// True when backed by the shared SQLite task database, which debounces its read-only export file.
    var hasDatabaseExport: Bool { source is DatabaseProjects }

    /// Flushes any pending debounced read-only export when backed by `DatabaseProjects`.
    func flushDatabaseExport() async {
        if let db = source as? DatabaseProjects {
            await db.flushExport()
        }
    }

    /// Tasks still to do, not counting the ones just ticked.
    var openCount: Int { items.filter { !ticked.contains($0.id) }.count + pending.count }

    /// The first task still to do, for the one-line pill.
    var next: TodoItem? { items.first { !ticked.contains($0.id) } }

    /// Set when the list is older than it should be, so it never passes for current: "as of 3:10 pm".
    var staleSince: Date? {
        guard let asOf, clock().timeIntervalSince(asOf) > Self.staleAfter else { return nil }
        return asOf
    }

    func isTicked(_ item: TodoItem) -> Bool { ticked.contains(item.id) }

    /// Reads the list again. A failed read keeps the rows on show and says why above them.
    func refresh() async {
        guard let source else { return }
        do {
            let day = try await source.today()
            if items != day.tasks { items = day.tasks }
            if asOf != day.asOf { asOf = day.asOf }
            // A ticked task the list no longer has is done with.
            let still = ticked.filter { id in day.tasks.contains { $0.id == id } }
            if still != ticked { ticked = still }
            // A moved task the list now has on its new day (or no longer has) is done with.
            let today = LocalTime.dayString(clock())
            let stillMoved = moved.filter { id in day.tasks.contains { $0.id == id && CatchUp.isEarlier($0, today: today) } }
            if stillMoved != moved { moved = stillMoved }
            if pileItems != day.pile { pileItems = day.pile }
            let stillCleared = cleared.filter { id in day.pile.contains { $0.id == id } }
            if stillCleared != cleared { cleared = stillCleared }
            if status != .ready { status = .ready }
        } catch {
            let why = Self.reason(error)
            if status != .unavailable(why) { status = .unavailable(why) }
        }
    }

    /// A click on a task's circle. It is struck through at once; Undo is offered once Woozy Todo has it.
    func tick(_ item: TodoItem) {
        guard let source, !ticked.contains(item.id) else { return }
        ticked.insert(item.id)
        Task { [weak self] in
            do {
                let change = try await source.complete(id: item.id)
                guard let self else { return }
                await self.refresh()
                // The engine rewrites the list as it saves; if this read came first, the row stays struck until the next one.
                self.toast("Done: \(item.title)", change == nil ? nil : "Undo", .seconds(6)) { [weak self] in
                    guard let self, let change else { return }
                    Task { await self.untick(item, change: change) }
                }
            } catch {
                guard let self else { return }
                self.ticked.remove(item.id)
                self.toast("Couldn't tick it off. \(Self.reason(error))", nil, .seconds(6), nil)
            }
        }
    }

    private func untick(_ item: TodoItem, change: String) async {
        guard let source else { return }
        do {
            try await source.undo(changeID: change)
            ticked.remove(item.id)
            await refresh()
        } catch {
            toast("Couldn't undo. \(Self.reason(error))", nil, .seconds(6), nil)
        }
    }

    /// Return in the add field: the task shows at the foot of the list at once and goes into Today as typed.
    func add() {
        let title = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let source, !title.isEmpty else { return }
        draft = ""
        pendingCounter += 1
        let stand = Pending(id: -pendingCounter, title: title)
        pending.append(stand)
        Task { [weak self] in
            do {
                _ = try await source.add(title: title)
                guard let self else { return }
                await self.refresh()
                self.pending.removeAll { $0.id == stand.id }
            } catch {
                guard let self else { return }
                self.pending.removeAll { $0.id == stand.id }
                // What was typed comes back, unless something new has been typed since.
                if self.draft.isEmpty { self.draft = title }
                self.toast("Couldn't add it. \(Self.reason(error))", nil, .seconds(6), nil)
            }
        }
    }

    /// Tracks app foreground state so polling slows while backgrounded and wakes immediately on return.
    func setAppActive(_ active: Bool) {
        guard isAppActive != active else { return }
        isAppActive = active
        if active {
            wokeForDeactivation = false
            pollWaiter?.cancel()
        } else if pollWaiter != nil {
            wokeForDeactivation = true
            pollWaiter?.cancel()
        }
    }

    private func waitForNextPoll(interval: Duration) async {
        guard !Task.isCancelled else { return }
        let waiter = Task<Void, Never> {
            _ = try? await Task.sleep(for: interval)
        }
        pollWaiter = waiter
        await withTaskCancellationHandler {
            await waiter.value
        } onCancel: {
            waiter.cancel()
        }
        if pollWaiter == waiter { pollWaiter = nil }
    }

    /// While the app runs: the list is read again every few seconds, so a change made in the pill or a chat shows here. Reading
    /// is one small local file. Only the live app starts this; tests and pictures never do.
    func run(every interval: Duration = .seconds(4), backgroundInterval: Duration = .seconds(60)) async {
        guard source != nil else { return }
        defer { pollWaiter = nil }
        while !Task.isCancelled {
            if wokeForDeactivation {
                wokeForDeactivation = false
            } else {
                await refresh()
            }
            guard !Task.isCancelled else { break }
            let delay = isAppActive ? interval : backgroundInterval
            await waitForNextPoll(interval: delay)
        }
    }

    static func reason(_ error: Error) -> String {
        (error as? MailError)?.message ?? error.localizedDescription
    }
}
