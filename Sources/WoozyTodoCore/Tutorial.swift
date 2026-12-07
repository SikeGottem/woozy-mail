// The first-run tutorial as a pure state machine: four do-it-yourself steps, the events that move them, and how its progress is stored.

/// One step of the first-run tutorial. Each advances only when he does the thing it asks.
public enum TutorialStep: String, CaseIterable, Equatable, Sendable {
    /// Type a task and press Return.
    case add
    /// Tick a task's circle.
    case tick
    /// Add a task with a day.
    case date
    /// Put the panel away.
    case hide

    /// The one line on screen. Plain words, sentence case, nothing shouted.
    public var instruction: String { instruction(tickNoun: "circle") }

    /// The same line, naming the tick the way the theme draws it ("circle", "box", "brackets").
    public func instruction(tickNoun: String) -> String {
        switch self {
        case .add: "Type your first task and press Return."
        case .tick: "Finished one? Click its \(tickNoun)."
        case .date: "Now add one with a day. Try \u{201C}essay\u{00A0}fri\u{201D}."
        case .hide: "Press Option-Space to tuck this away. Press it again to bring it back."
        }
    }

    /// 1-based, for "1 of 4".
    public var number: Int { (Self.allCases.firstIndex(of: self) ?? 0) + 1 }
    public static var count: Int { allCases.count }

    var next: TutorialStep? {
        let all = Self.allCases
        guard let index = all.firstIndex(of: self), index + 1 < all.count else { return nil }
        return all[index + 1]
    }
}

/// Something he did that the tutorial may be waiting for. Only his own actions in the panel are reported.
public enum TutorialEvent: Equatable, Sendable {
    case taskAdded(hasDueDate: Bool)
    case taskCompleted
    /// The panel closed to the pill, by any route.
    case collapsed
    case skipped
}

public enum TutorialState: Equatable, Sendable {
    /// Never begun. It begins only on a database that has never had a task.
    case notStarted
    case running(TutorialStep)
    /// Finished or skipped, for good.
    case over

    public static let preferenceKey = "firstRunTutorial"
    static let overValue = "over"

    /// Read from the panel's settings store. Anything unreadable counts as over, so a bad value never brings it back.
    public init(stored: String?) {
        guard let stored else { self = .notStarted; return }
        if let step = TutorialStep(rawValue: stored) { self = .running(step) } else { self = .over }
    }

    /// What goes in the settings store. Nil means nothing to write.
    public var stored: String? {
        switch self {
        case .notStarted: nil
        case .running(let step): step.rawValue
        case .over: Self.overValue
        }
    }

    public var step: TutorialStep? { if case .running(let step) = self { step } else { nil } }

    /// Called with the first read of the database after launch. A brand-new database starts it; anything else means he has been here
    /// before, and it never starts later, even if the list is emptied one day.
    public func launched(brandNew: Bool) -> TutorialState {
        guard self == .notStarted else { return self }
        return brandNew ? .running(.add) : .over
    }

    /// What one of his actions does. Each event can only finish the step that asks for it, so one action never skips two steps.
    public func handle(_ event: TutorialEvent) -> TutorialState {
        guard case .running(let step) = self else { return self }
        if event == .skipped { return .over }
        let done: Bool
        switch (step, event) {
        case (.add, .taskAdded): done = true
        case (.tick, .taskCompleted): done = true
        case (.date, .taskAdded(hasDueDate: true)): done = true
        case (.hide, .collapsed): done = true
        default: done = false
        }
        guard done else { return self }
        return step.next.map { .running($0) } ?? .over
    }

    /// Run after each read of the list: a step whose action no longer makes sense moves on. Ticking needs an open task to tick.
    public func settled(openTasks: Int) -> TutorialState {
        if case .running(.tick) = self, openTasks == 0 { return .running(.date) }
        return self
    }
}
