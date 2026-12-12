// Observable state for the panel: data, surface form, per-row sequences (strips, ghosts, flights) and explicit actions.
import AppKit
import Foundation
import Observation
import SwiftUI
import WoozyTodoCore

enum SecondarySection: String, Hashable, CaseIterable { case dueSoon, toConfirm, chats, waiting, later }

enum RowID: Hashable {
    case today(Int64)
    case later(Int64)
    case suggestion(Int64)
    case pick(String)
    case missed(String)
    case section(SecondarySection)
    /// The number on a section's label, which is where a flight into that section lands.
    case sectionCount(SecondarySection)
    case todayTitle(Int64)
    case todayEnd
    /// The pill title's resting place, the start of its trip to the first Today row.
    case pillTitle
    /// The Everything else row.
    case more
    /// A row in Everything else with no other id.
    case listItem(String)
}

struct Strip: Equatable {
    let text: String
    let token: UUID
    /// A finished Today row keeps its checked ring and its words where they were, and only loses its why-line.
    var keepsRow = false
    /// Off once there's no way back: the write has started, or the reversal is already on its way.
    var canUndo = true
}

enum GhostPhase: Equatable {
    /// Ring checked, title gone quiet, holding in place.
    case checked
    /// Compressed to a 40 pt strip with Undo.
    case strip(Strip)
}

enum Lane: Equatable { case today, later, waiting, suggestion, pick }

/// A row kept on screen after it left the snapshot, merged in at display time so a poll can't remove it mid-sequence.
struct Ghost: Equatable {
    let id: RowID
    let title: String
    let lane: Lane
    var index: Int
    var today: TodayRowContent?
    var suggestion: Suggestion?
    var pick: PickContent?
    var later: TodoTask?
    var phase: GhostPhase
    /// The row was the bold lead when it finished. It keeps that weight, so its words never rewrap on the way out.
    var leadWeight = false
    /// Undo is on show from the moment the check lands, ahead of the strip.
    var undoOffered = false
    /// It was the working card when it finished, and keeps that look on the way out, so nothing changes height under the tick.
    var card: WorkingState?
    /// Where it sat under a parent when it finished. It keeps its indent on the way out, though the parent no longer lists it.
    var nest = RowNest()
}

/// A row's place among subtasks (docs/TODO-PANEL.md, Subtasks).
struct RowNest: Equatable {
    /// The open parent it's indented under. Nil for a top-level row.
    var parentID: Int64?
    /// Its parent's title, dimmed on a line above it, when it's in Today by its date and the parent isn't.
    var context: String?
    /// On a parent: its "1/3".
    var count: SubtaskCount?
    /// On a parent: its subtasks are folded away.
    var collapsed = false
    /// On a parent: some of its subtasks sit under it, so there's something to fold. One in Today by its date doesn't.
    var foldable = false

    var isSubtask: Bool { parentID != nil }
}

/// A task row being dragged onto another, to make it a subtask.
struct RowDrag: Equatable {
    let taskID: Int64
    let source: RowID
    let title: String
    let isSubtask: Bool
    /// The pointer, in the surface's coordinates.
    var location: CGPoint
    var target: DropTarget?
}

enum DropTarget: Equatable {
    /// Over a task row. The decision says what a drop there would do.
    case row(RowID, decision: NestDecision)
    /// Over a group's label or the empty part of the list, with a subtask in hand.
    case unnest
}

enum UndoRecord: Equatable {
    case complete(taskID: Int64, previousStatus: String)
    case movedOut(taskID: Int64)
    /// In Today by its date, and kept out for the day. Its section never changed.
    case keptOut(taskID: Int64)
    case movedIn(taskID: Int64, previousSection: String?)
    case delayed(suggestionID: Int64)
    /// Made a subtask of `parentID`. It goes back to `previousParent`, or to none.
    case nested(taskID: Int64, parentID: Int64, previousParent: Int64?)
    case unnested(taskID: Int64, parentID: Int64)
}

struct DelayedCommit: Equatable {
    enum Action: Equatable { case accept(toToday: Bool), dismiss }
    let suggestion: Suggestion
    let action: Action
}

struct Flight: Identifiable, Equatable {
    let id = UUID()
    let text: String
    /// The row it left, which stays hidden from the moment the chip takes its words until the chip is on its way out.
    var source: RowID?
    /// Where it's bound, which keeps it from holding two trips at once.
    let arrival: RowID?
    /// It left the working card, whose title is a weight heavier. The words keep their weight, so lifting off doesn't change them.
    let isLead: Bool
    let from: CGRect
    /// Nil while the destination isn't known yet: it sits on the source's words, where the row was, and they're the only copy.
    var to: CGRect?

    /// The chip starts letting go here, most of the way there, and what it left behind can come up.
    static let landsAfter = 0.08
    /// The destination comes up under it once it's on the words and under about a third, so they don't both read.
    static let arrivalShows = 0.16
    /// It's gone by here, under 30% by the time it reaches anything, and the count ticks.
    static let duration = 0.20
    /// Its words never run wider than a Today row's.
    static let maxWidth: CGFloat = TodayRowView.textWidth
}

/// What happened after a Start in Claude click, on the row that asked. Always shown, so a fallback is never silent.
struct StartNote: Equatable {
    let text: String
    var isProblem = false
    /// Where "Use Terminal" goes, once there's a brief to hand it.
    var terminalScript: URL?
    let token: UUID
}

struct Counts: Equatable {
    var doneToday = 0
    var todayTotal = 0
    var openToday = 0
    var later = 0
    var waiting = 0
    var suggestions = 0
    var toConfirm = 0
}

enum PresentCause { case firstLoad, own, background, tick }

struct TodayDisplay: Identifiable, Equatable {
    let id: RowID
    let title: String
    var row: TodayRowContent?
    var phase: GhostPhase?
    var provisional = false
    var leadWeight = false
    var undoOffered = false
    /// The task being worked on: drawn as the card at the top of Today.
    var card: WorkingState?
    var nest = RowNest()
}

struct LaterDisplay: Identifiable, Equatable {
    let id: RowID
    let title: String
    var task: TodoTask?
    var phase: GhostPhase?
    var provisional = false
    var undoOffered = false
    var nest = RowNest()
}

/// A Waiting on row. It can be ticked like any other task, and then it holds its place with an Undo.
struct WaitingDisplay: Identifiable, Equatable {
    let id: RowID
    let task: TodoTask
    var phase: GhostPhase?
    var undoOffered = false
    var nest = RowNest()
}

struct SuggestionDisplay: Identifiable, Equatable {
    let id: RowID
    let suggestion: Suggestion
    var phase: GhostPhase?
}

struct PickDisplay: Identifiable, Equatable {
    let id: RowID
    let pick: PickContent
    var phase: GhostPhase?
}

/// A past-grace deadline in the To confirm list. The strip holds its place after a word is clicked, with a way back.
struct ToConfirmDisplay: Identifiable, Equatable {
    let row: ConfirmRow
    var strip: Strip?
    /// Where it was when answered, so it holds its place after the plan has dropped it.
    var index = 0
    var id: String { row.id }
}

/// A line above the field. Its remedy, when that's a command, is what a click copies.
struct StatusNote: Hashable {
    let text: String
    var copies: String?
}

/// What a Block time click did, on the row that asked.
struct BlockResult: Equatable {
    let text: String
    var changeID: String?
    var isProblem = false
    let token: UUID
}

@MainActor @Observable
final class PanelModel {
    // MARK: Data

    private(set) var snapshot = PanelSnapshot() { didSet { FrameProbe.count("w.snapshot") } }
    private(set) var readout: PlanReadout = .absent(.noFile)
    private(set) var content = PanelContent() {
        didSet {
            FrameProbe.count("w.content")
            contentVersion &+= 1
            rebuildContentIndexes()
        }
    }
    private(set) var counts = Counts() { didSet { FrameProbe.count("w.counts") } }
    /// Goes up when one of his clicks has changed the header.
    private(set) var headerSwap = 0
    var loadState: PillLoadState = .waiting
    /// Said in the menu bar menu, and in one quiet line in the open panel, so a dead shortcut never just looks broken.
    var hotkeyTaken = false
    /// Every Settings switch. The app gives it the real, stored one; a still or a test has its own, at the defaults.
    var settings = Preferences()
    /// Plays the completion sound. Tests replace it; the app uses the system's own short sound.
    @ObservationIgnored var soundPlayer: (String) -> Void = { name in NSSound(named: NSSound.Name(name))?.play() }
    /// Opens the Settings window. Set by the controller.
    @ObservationIgnored var requestSettings: (() -> Void)?
    /// Off until Start in Claude has worked once. Until then the lead row shows it at rest, in quiet ink.
    var isSample = false
    /// The time everything is worked out for, to the second, as before.
    private(set) var now = Date() {
        didSet {
            FrameProbe.count("w.now")
            if Self.minute(now) != Self.minute(rowNow) { rowNow = now }
        }
    }

    /// `now`, moved only when the minute changes (either way, so a clock set back counts). Rows read this, not `now`, for their dates
    /// and labels, which only ever say minutes: a refresh 30 s into a minute then re-renders no row. The working card and the pill
    /// read `now` itself, so the card's timer and the pill's never disagree.
    private(set) var rowNow = Date()

    private static func minute(_ date: Date) -> Double { (date.timeIntervalSinceReferenceDate / 60).rounded(.down) }

    func advanceNow(_ date: Date) { now = date }
    /// Rows completed elsewhere while the pointer is inside: they grey in place until the pointer leaves.
    private(set) var completedElsewhere: Set<Int64> = []
    private var tasksLastRead: Date?
    private var readFailing = false
    private var busyRetries = 0

    // MARK: Surface

    var form: SurfaceForm = .pill
    var anchor: StageAnchor = .topRight
    var isKey = false
    var pointerInside = false { didSet { if !pointerInside && oldValue { releaseHeld() } } }
    /// The row under the pointer. Rows never read this directly: each reads its own `RowAttention`, so a hover moving down the list
    /// re-renders the row it left and the row it reached, not every row.
    var hoveredRow: RowID? {
        didSet {
            FrameProbe.count("w.hovered")
            guard hoveredRow != oldValue else { return }
            if let oldValue { attentionRows[oldValue]?.hovered = false }
            if let hoveredRow { attention(hoveredRow).hovered = true }
        }
    }
    /// The keyboard's row. Like the hover, rows read it through their own `RowAttention`.
    var cursor: RowID? {
        didSet {
            FrameProbe.count("w.cursor")
            guard cursor != oldValue else { return }
            if let oldValue { attentionRows[oldValue]?.inCursor = false }
            if let cursor { attention(cursor).inCursor = true }
        }
    }
    var pillPressed = false
    var dragging = false
    var stageVisible = true
    var skipStagger = false
    var captureImmediate = false

    var pillMeasuredWidth: CGFloat = StageGeometry.pillMinWidth { didSet { FrameProbe.count("w.pillWidth") } }
    var bodyHeight: CGFloat = 120 { didSet { FrameProbe.count("w.bodyHeight") } }
    /// What an opening block's edge hasn't uncovered yet. It's on its way, so the shape counts it from the start and the rows under the block stay inside.
    private(set) var bodyRemainder: CGFloat = 0 { didSet { FrameProbe.count("w.bodyRemainder") } }
    @ObservationIgnored private var blockHeights: [String: (full: CGFloat, shown: CGFloat)] = [:]
    var captureHeight: CGFloat = 60 { didSet { FrameProbe.count("w.captureHeight") } }
    var maxPanelHeight: CGFloat = 640
    /// Which spring moves the clip when the content height changes, so list and clip stay together.
    var heightDrifts = false

    var targetWidth: CGFloat { form == .panel ? StageGeometry.panelWidth : pillWidth }
    var pillWidth: CGFloat { StageGeometry.clampPillWidth(pillMeasuredWidth) }
    var panelHeight: CGFloat { min(maxPanelHeight, bodyHeight + bodyRemainder + captureHeight) }
    var targetHeight: CGFloat { form == .panel ? panelHeight : StageGeometry.pillHeight }
    var targetSize: CGSize { CGSize(width: targetWidth, height: targetHeight) }
    /// The list's viewport is a constant, and the shape's clip shows as much of it as fits.
    var viewportHeight: CGFloat { max(0, maxPanelHeight - captureHeight) }
    var needsScroll: Bool { bodyHeight > viewportHeight + 0.5 }
    /// Where the capture row's top edge belongs on the stage. It rides the shape's bottom edge, which only moves in top poses. With the
    /// field above the list (step 5) it rides the shape's top edge instead, which only moves in bottom poses, with the heading on it.
    var rideY: CGFloat {
        if captureAtTop { return anchor.isBottom ? maxPanelHeight - targetHeight : 0 }
        return anchor.isBottom ? maxPanelHeight - captureHeight : targetHeight - captureHeight
    }
    /// Where the capture row's top edge sits once the panel is open, whatever the form is right now.
    var panelRideY: CGFloat {
        if captureAtTop { return panelTopY }
        return anchor.isBottom ? maxPanelHeight - captureHeight : panelHeight - captureHeight
    }
    /// The open panel's top edge on the stage. Row frames are in stage coordinates.
    var panelTopY: CGFloat { anchor.isBottom ? maxPanelHeight - panelHeight : 0 }
    /// The open list's visible part on the stage: between the shape's top and the field, or, with the field above the list, between
    /// the field and the shape's bottom. Drops, hover, flights and the pill title's landing all stay inside it.
    var listTopY: CGFloat { captureAtTop ? panelTopY + captureHeight : panelTopY }
    var listBottomY: CGFloat { captureAtTop ? panelTopY + panelHeight : panelRideY }
    /// Whether a point at this height on the stage is over the list's visible part right now (not over the field), in the current form.
    func overList(y: CGFloat) -> Bool { captureAtTop ? y >= rideY + captureHeight : y < rideY }

    /// The theme puts the Add a task field directly under the heading (step 5). Kept equal to `Theme.active` by `syncStructure()`.
    private(set) var captureAtTop = Theme.active.structure.captureAt == .top
    /// Where the field's words sit on the stage, as last drawn, for a capture's flight when the field isn't at the bottom edge.
    @ObservationIgnored var captureFieldFrame: CGRect?

    /// Takes the current theme's skeleton. Called on every theme change, and once the app's theme is known.
    func syncStructure() {
        let top = Theme.active.structure.captureAt == .top
        if captureAtTop != top { captureAtTop = top }
    }

    func noteBlockFull(_ id: String, _ height: CGFloat) {
        blockHeights[id, default: (0, 0)].full = height
        updateBodyRemainder()
    }

    func noteBlockShown(_ id: String, _ height: CGFloat) {
        blockHeights[id, default: (0, 0)].shown = height
        updateBodyRemainder()
    }

    func forgetBlock(_ id: String) {
        blockHeights[id] = nil
        updateBodyRemainder()
    }

    private func updateBodyRemainder() {
        let remainder = blockHeights.values.reduce(0) { $0 + max(0, $1.full - $1.shown) }
        // Under half a point it's only rounding, and each change here would restart the shape's spring.
        if abs(remainder - bodyRemainder) >= 0.5 || (remainder == 0 && bodyRemainder != 0) { bodyRemainder = remainder }
    }

    // MARK: Scroll

    var scrollPosition = ScrollPosition()
    private(set) var fadeTop = false { didSet { FrameProbe.count("w.fadeTop") } }
    private(set) var fadeBottom = false { didSet { FrameProbe.count("w.fadeBottom") } }
    @ObservationIgnored private(set) var scrollOffset: CGFloat = 0

    // MARK: Row state

    /// Everything else is showing: one flat list under Today, in the panel's own scroll.
    private(set) var moreOpen = false
    private(set) var ghosts: [RowID: Ghost] = [:] { didSet { ghostsVersion &+= 1 } }
    /// Completion effects playing, by the row that was ticked. Each lasts under 0.9 s; only `complete` starts one.
    private(set) var completionBursts: [RowID: CompletionBurst] = [:]
    private(set) var delayed: [Int64: DelayedCommit] = [:] { didSet { delayedVersion &+= 1 } }
    private(set) var inlineMessages: [RowID: String] = [:]
    /// The row that last failed, so its words can be brought into view.
    private(set) var failedRow: RowID?
    private(set) var flights: [Flight] = []
    /// Rows waiting for a flight to land. They hold their space, invisibly, so the trip means something.
    private(set) var arrivals: Set<RowID> = []
    private(set) var nudged: RowID?
    private(set) var dismissedLooksDone: Set<Int64> = []
    private(set) var attentionIndex = 0
    private(set) var rescheduling: Set<String> = []
    private(set) var rescheduleResults: [String: String] = [:]
    private(set) var rescheduleChanges: [String: String] = [:]
    /// Cards whose block just moved. The engine drops them from the plan at once, and they stay long enough for Undo to mean something.
    private(set) var heldCards: [AttentionCard] = []
    private(set) var blocking: Set<RowID> = []
    private(set) var blockResults: [RowID: BlockResult] = [:]
    /// To confirm rows that have been answered and are showing their strip.
    private(set) var confirmStrips: [String: ToConfirmDisplay] = [:]
    /// Change ids for those strips' Undo.
    @ObservationIgnored private var confirmChanges: [String: String] = [:]
    /// Approvals whose engine call is running, so a second click can't send it twice.
    private(set) var resolving: Set<String> = []
    private(set) var confirmationErrors: [String: String] = [:]
    private(set) var startNotes: [RowID: StartNote] = [:]
    private(set) var starting: Set<StartTarget> = []
    /// Parents whose subtasks are folded away. A per-viewer preference in the app's settings domain, never the database.
    private(set) var collapsedParents: Set<Int64> = [] { didSet { collapsedVersion &+= 1 } }
    /// A task row being dragged onto another. Only the drag chip reads the pointer in it; rows read whether they are the one in hand or
    /// the one it would drop on through their own `RowAttention`, which changes only when that does.
    private(set) var rowDrag: RowDrag? { didSet { syncDragAttention() } }
    @ObservationIgnored private var dragSourceRow: RowID?
    @ObservationIgnored private var dropRow: RowID?
    /// Tasks whose nest or un-nest is being written. The row stays quiet until it lands, and can't be dragged again meanwhile.
    private(set) var nestPending: Set<Int64> = []
    /// Tasks just nested or un-nested: the row offers Undo, the way a move does.
    private(set) var nestUndoOffered: Set<Int64> = []
    /// Subtasks completed along with their parent, by parent, so its Undo brings every one back.
    @ObservationIgnored private var completedSubtasks: [Int64: [CompletedSubtask]] = [:]
    /// Where the collapsed set is kept. Nil on the snapshot path, where nothing is remembered.
    @ObservationIgnored var preferences: UserDefaults? {
        didSet {
            collapsedParents = Set((preferences?.array(forKey: Self.collapsedKey) as? [NSNumber] ?? []).map(\.int64Value))
            tutorial = TutorialState(stored: preferences?.string(forKey: TutorialState.preferenceKey))
        }
    }
    static let collapsedKey = "collapsedSubtaskParents"

    // MARK: Capture

    var draft = "" { didSet { if draft != oldValue { scheduleSmartRead() } } }
    /// The on-device model that tidies a typed task's title and date. Nil in tests and when Apple Intelligence is off.
    @ObservationIgnored var captureReader: CaptureReader?
    @ObservationIgnored private var smartReadTask: Task<Void, Never>?
    /// The model's reading, only for the exact text it read. Return saves whatever the line under the field shows.
    private(set) var smartReading: (text: String, parsed: ParsedDue)?
    /// The sticky note under the list, and the working card's own sticky while it's edited. Nothing about either ever marks a task done.
    let sticky = StickyNote()
    private(set) var captureMessage: String?
    /// The exact text he's asked to keep as typed. Editing it means reading it afresh.
    private(set) var keptDraft: String?
    private(set) var captureRejected = false
    private(set) var captureNudged = false
    private(set) var captureBusy = false
    /// True while added words are leaving the field. The placeholder stays blank so they never overprint it.
    private(set) var captureFlying = false
    private(set) var confirmation: PillConfirmation?

    // MARK: Pill text

    /// What the pill is printing. It lags `pill` by one fade, so words are never re-truncated or printed over each other.
    private(set) var displayedPill: PillLine?
    private(set) var displayedPillTitle = ""
    private(set) var pillTitleShown = true
    private(set) var pillTrailingShown = true
    @ObservationIgnored private var pillSwap: Task<Void, Never>?
    /// What the swap in flight will print. A nil line is still a target, hence the double optional.
    @ObservationIgnored private var pillSwapTarget: PillLine??
    /// The last time the Mac woke or booted. Work started before it is never called live. Nil until read, and then nothing is live.
    var liveFloor: Date?
    /// Completions from elsewhere, and the ids already said.
    private(set) var elsewhere = ElsewhereTracker()
    /// Why the pill is being recomputed, for the log and for whether the ring moves.
    @ObservationIgnored private(set) var pillCause: PillCause = .firstLoad
    /// The ring takes its next value without moving: a first load, a wake, a new day.
    private(set) var ringSnaps = true
    /// A tick or a ring-only change: the shape's width snaps instead of riding its spring.
    private(set) var pillWidthSnaps = false
    @ObservationIgnored var pillLog: PillStateLog?
    @ObservationIgnored private var nextReloadIsWake = false
    /// Set at midnight: the reload that follows reads the new day, so the ring snaps and yesterday's count is no baseline for news.
    @ObservationIgnored private(set) var nextReloadIsDayBoundary = false
    @ObservationIgnored private var elsewhereExpiry: Task<Void, Never>?
    @ObservationIgnored private var lastLoggedKey: String?
    @ObservationIgnored private var lastLoggedKind: PillKind?
    @ObservationIgnored private var lastLoggedAt: Date?

    // MARK: Plumbing

    @ObservationIgnored let service: TodoService?
    @ObservationIgnored let planSource: PlanSource?
    @ObservationIgnored let planActions: PlanActions
    /// False where woozyctl isn’t installed (the to-do bar inside Woozy Mail on most Macs): no Start in Claude anywhere, so no control can only fail.
    @ObservationIgnored var startsInClaude = true
    /// False where the engine isn’t installed: Settings leaves out the switches for what only the engine provides (event states, Suggested).
    @ObservationIgnored var hasEngine = true
    @ObservationIgnored var onCountChange: ((Int) -> Void)?
    /// Where a running watcher listens for "poll now". Nil on the snapshot path.
    @ObservationIgnored var refreshFlag: EngineRefreshFlag?
    @ObservationIgnored private var lastRefreshTouch: Date?
    @ObservationIgnored var requestClose: (() -> Void)?
    @ObservationIgnored var requestExplicitClose: (() -> Void)?
    @ObservationIgnored var requestOpen: (() -> Void)?
    @ObservationIgnored var releaseKeyboard: (() -> Void)?
    @ObservationIgnored var focusField: (() -> Void)?
    @ObservationIgnored var clearField: (() -> Void)?
    @ObservationIgnored var clock = PanelClock()
    /// Opens a link or a file. A test instance can swap this, so a run never touches the real Claude app or Terminal.
    @ObservationIgnored var opener: (URL) async -> Bool = PanelModel.openWithWorkspace
    /// Puts a command on the clipboard. A test instance swaps this too.
    @ObservationIgnored var copier: (String) -> Void = { text in
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
    @ObservationIgnored var frames: [RowID: CGRect] = [:]
    @ObservationIgnored private var heldContent: PanelContent?
    @ObservationIgnored private var holdCap: Task<Void, Never>?
    @ObservationIgnored private var pendingCounts: Counts?
    @ObservationIgnored private var launching = 0
    @ObservationIgnored private var sequences: [RowID: Task<Void, Never>] = [:]
    @ObservationIgnored private var undoRecords: [RowID: UndoRecord] = [:]
    /// Whether an Undo still has a write to reverse once the write ahead of it has settled.
    @ObservationIgnored private var undoLedger = UndoLedger<RowID>()
    /// Delayed commits whose write has started, so the terminate flush can't run them twice.
    @ObservationIgnored private var committing: Set<Int64> = []
    @ObservationIgnored private var stripOrder: [RowID] = []
    @ObservationIgnored private var stripRemaining: [RowID: Double] = [:]
    @ObservationIgnored private var confirmationTimer: Task<Void, Never>?
    @ObservationIgnored private var lastFingerprint = ""
    @ObservationIgnored private var retryScheduled = false
    /// A test instance's record of what the pill printed and what the header said, for the launch loop. Nil everywhere else.
    @ObservationIgnored var testLog: ((String) -> Void)?
    @ObservationIgnored var dragHandlers: DragHandlers?

    /// Precomputed indexes and derived display caches so `rowNest`, `groupsAsDated`, `displayToday`, `displayComingUp`, and `displayWhenever`
    /// stay O(1) on repeat reads and O(N) on rebuild instead of O(N^2) per render pass.
    @ObservationIgnored private var contentVersion: UInt64 = 0
    @ObservationIgnored private var ghostsVersion: UInt64 = 0
    @ObservationIgnored private var delayedVersion: UInt64 = 0
    @ObservationIgnored private var collapsedVersion: UInt64 = 0
    @ObservationIgnored private var foldableParents: Set<Int64> = []
    @ObservationIgnored private var laterByID: [Int64: TodoTask] = [:]
    @ObservationIgnored private var cachedToday: (key: TodayCacheKey, value: [TodayDisplay])?
    @ObservationIgnored private var cachedLater: LaterGroupsCache?
    @ObservationIgnored private(set) var displayTodayComputesForTest = 0
    @ObservationIgnored private(set) var displayLaterComputesForTest = 0

    private struct TodayCacheKey: Equatable {
        let content: UInt64
        let ghosts: UInt64
        let delayed: UInt64
        let collapsed: UInt64
        let nestSubtasks: Bool
        let working: WorkingState?
    }

    private struct LaterCacheKey: Equatable {
        let content: UInt64
        let ghosts: UInt64
        let delayed: UInt64
        let collapsed: UInt64
        let nestSubtasks: Bool
    }

    private struct LaterGroupsCache {
        let key: LaterCacheKey
        let all: [LaterDisplay]
        let comingUp: [LaterDisplay]
        let whenever: [LaterDisplay]
    }

    private func rebuildContentIndexes() {
        var foldable: Set<Int64> = []
        foldable.reserveCapacity(content.subtaskCounts.count)
        for (child, parent) in content.subtaskParent where content.subtaskContext[child] == nil {
            foldable.insert(parent)
        }
        foldableParents = foldable
        laterByID = Dictionary(content.later.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    init(service: TodoService, planSource: PlanSource, planActions: PlanActions = NoPlanActions()) {
        self.service = service
        self.planSource = planSource
        self.planActions = planActions
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(800))
            guard let self, self.loadState == .waiting else { return }
            self.loadState = .loading
        }
    }

    /// Static model for the --snapshot renderer.
    init(snapshot: PanelSnapshot, readout: PlanReadout, now: Date, form: SurfaceForm, isKey: Bool,
         moreOpen: Bool? = false, isSample: Bool) {
        self.service = nil
        self.planSource = nil
        // Nothing can be clicked in a still, but the controls should be drawn as they'd be.
        self.planActions = NoPlanActions(canReschedule: true)
        self.snapshot = snapshot
        self.readout = readout
        self.now = now
        self.rowNow = now
        self.form = form
        self.isKey = isKey
        self.moreOpen = moreOpen ?? false
        self.isSample = isSample
        self.loadState = .loaded
        self.content = merge(snapshot, readout, now: now)
        self.rebuildContentIndexes()
        self.cardTaskID = workingState(content: content, now: now, liveFloor: nil)?.taskID
        self.counts = computeCounts(content)
        // Nil asks for what a real open would show: the list open when all of it fits.
        if moreOpen == nil { settleMore() }
        self.displayedPill = pill
        self.displayedPillTitle = pill?.title ?? ""
        self.skipStagger = true
    }

    // MARK: Refresh

    func refresh(cause: PresentCause = .background) async {
        guard let service else { return }
        let date = Date()
        do {
            // Taken before the read, not after: a change landing during the read then looks like a change on the next poll, and gets read.
            let fingerprint = await service.fingerprint()
            let loaded = try await service.perform { try $0.loadSnapshot(now: date) }
            let plan = await readPlan(date)
            // Held back rather than shown: an unconfirmed "no tasks at all" would be a claim nothing has checked.
            if cause != .own, wouldEmptyTheList(loaded, plan: plan) {
                guard await emptyIsConfirmed(fingerprint: fingerprint) else {
                    // The file is still changing, so it won't be long.
                    scheduleRetry(after: .milliseconds(350))
                    return
                }
            }
            install(loaded, plan: plan, fingerprint: fingerprint, at: date, cause: cause)
        } catch let error as TodoError {
            readFailing = true
            if error == .busy {
                busyRetries += 1
                scheduleRetry()
            } else if loadState != .loaded {
                loadState = .unreadable
                scheduleRetry()
            }
        } catch {
            readFailing = true
            if loadState != .loaded { loadState = .unreadable }
        }
    }

    /// The list, the plan and the state change as one step, and "loaded" goes last. Each write below can flush SwiftUI's pending updates on the
    /// spot, running the pill's onChange with whatever has been set so far, so "loaded" over a list that isn't in yet would print "Nothing set for today".
    private func install(_ loaded: PanelSnapshot, plan: PlanReadout?, fingerprint: String, at date: Date, cause: PresentCause) {
        lastFingerprint = fingerprint
        let first = loadState != .loaded
        let previousDone = first ? nil : snapshot.doneToday
        let reason: PillCause = first ? .firstLoad : (nextReloadIsWake ? .wake : (nextReloadIsDayBoundary ? .dayBoundary
            : (cause == .own ? .click : (cause == .firstLoad ? .wake : .dbReload))))
        nextReloadIsWake = false
        nextReloadIsDayBoundary = false
        pillCause = reason
        if elsewhere.noteReload(cause: reason, previousDone: previousDone, newDone: loaded.doneToday, last: loaded.lastCompletion,
                                now: date, confirmationActive: confirmation != nil) != nil {
            scheduleElsewhereExpiry()
        }
        snapshot = loaded
        tasksLastRead = Date()
        readFailing = false
        busyRetries = 0
        if let plan { readout = plan }
        advanceNow(date)
        noteCalendarState(at: date)
        present(merged(loaded, plan ?? readout, at: date), cause: first ? .firstLoad : cause)
        settleTutorial(loaded, launched: first)
        loadState = .loaded
        syncPill()
        onCountChange?(loaded.menuBarCount)
    }

    private func readPlan(_ date: Date) async -> PlanReadout? {
        guard let planSource else { return nil }
        return await planSource.read(now: date)
    }

    /// A read with no open tasks at all, when the last we knew there were some: the list on screen, or on a cold start the plan's.
    /// It may be true. It's also exactly what a database that's still being put back looks like, so it has to be seen twice.
    private func wouldEmptyTheList(_ loaded: PanelSnapshot, plan: PlanReadout?) -> Bool {
        guard loaded.openTaskIDs.isEmpty else { return false }
        return !snapshot.openTaskIDs.isEmpty || Self.planListsTasks(plan ?? readout)
    }

    private static func planListsTasks(_ readout: PlanReadout) -> Bool {
        let plan: Plan
        switch readout {
        case .live(let live): plan = live
        case .aged(let old, _): plan = old
        case .absent: return false
        }
        guard let lanes = plan.lanes else { return false }
        return !(lanes.today.isEmpty && lanes.waiting.isEmpty && lanes.later.isEmpty)
    }

    /// True once a second read, a moment later, finds the same file and still no tasks.
    private func emptyIsConfirmed(fingerprint: String) async -> Bool {
        guard let service else { return false }
        try? await Task.sleep(for: .milliseconds(350))
        let later = await service.fingerprint()
        guard later == fingerprint else { return false }
        guard let again = try? await service.perform({ try $0.loadSnapshot() }) else { return false }
        return again.openTaskIDs.isEmpty
    }

    /// Stats the database and the plan file on the 2 s poll. Does nothing else unless one has changed.
    func pollForChanges() async {
        sticky.poll()
        guard let service else { return }
        let fingerprint = await service.fingerprint()
        if fingerprint != lastFingerprint {
            await refresh()
            return
        }
        guard let planSource, loadState == .loaded else { return }
        let date = Date()
        let latest = await planSource.read(now: date)
        // A failure growing past its first moments changes the pill even if the file hasn't changed.
        if latest != readout || PlanFreshness.calendarBlip(readout, failingSince: calendarFailingSince, now: date) != calendarBlipActive {
            await rebuild(cause: .background)
        }
    }

    /// When this run first saw the calendar failing. The file only says when a read last worked, and that's up to 2 minutes older than the failure.
    @ObservationIgnored private var calendarFailingSince: Date?
    /// A calendar read failed moments after a good one. The header says so at once; only the pill holds still, for a failure that's usually gone by the next retry.
    private(set) var calendarBlipActive = false

    private func noteCalendarState(at date: Date) {
        if case .live(let plan) = readout, plan.calendarIsStale {
            if calendarFailingSince == nil { calendarFailingSince = date }
        } else {
            calendarFailingSince = nil
        }
        calendarBlipActive = PlanFreshness.calendarBlip(readout, failingSince: calendarFailingSince, now: date)
    }

    private func merged(_ snapshot: PanelSnapshot, _ readout: PlanReadout, at date: Date) -> PanelContent {
        FrameProbe.section("t.merge") { merge(snapshot, readout, now: date, clock: clock, calendarBlip: calendarBlipActive) }
    }

    /// Re-reads the plan and recomputes content from the current snapshot.
    private func rebuild(cause: PresentCause) async {
        let date = Date()
        pillCause = cause == .tick ? .clockTick : (cause == .firstLoad ? .dayBoundary : .dbReload)
        if cause == .firstLoad { elsewhere.rollDay(now: date) }
        if let planSource { readout = await planSource.read(now: date) }
        advanceNow(date)
        noteCalendarState(at: date)
        present(merged(snapshot, readout, at: date), cause: cause)
        syncPill()
    }

    /// Minute tick: times change, nothing animates. A day change or wake also skips animation.
    func clockTick(dayChanged: Bool = false) async {
        guard dayChanged else {
            await rebuild(cause: .tick)
            return
        }
        // The cached snapshot's done count, total and Today rows were all worked out with yesterday's date. Only a fresh read is today.
        nextReloadIsDayBoundary = true
        elsewhere.rollDay(now: Date())
        await refresh(cause: .firstLoad)
        // No read went in (no service, or the file is busy and a retry is queued): the times at least move to the new day.
        if nextReloadIsDayBoundary { await rebuild(cause: .firstLoad) }
    }

    func present(_ new: PanelContent, cause: PresentCause) {
        FrameProbe.section("t.present") { presentNow(new, cause: cause) }
    }

    private func presentNow(_ new: PanelContent, cause: PresentCause) {
        defer {
            // Decided while closed, so the next open starts as it means to go on. Never while open: his own toggle lasts until he closes it.
            if form == .pill, closedAt.map({ Date().timeIntervalSince($0) > 0.5 }) ?? true { settleMore() }
        }
        switch cause {
        case .firstLoad:
            applyWithoutAnimation(new)
        case .tick:
            // Times change quietly. If the rows would move, a pointer resting on one mustn't have it slide away before a click lands.
            guard signature(new) != shownSignature else {
                applyWithoutAnimation(new)
                return
            }
            if form == .panel && pointerInside {
                hold(new)
            } else {
                heightDrifts = false
                withAnimation(Motion.reflow) { apply(new) }
                applyCounts(computeCounts(new))
            }
        case .own:
            heightDrifts = false
            pruneElsewhere(new)
            // A click changed what comes next, so the header says so with a crossfade. Anything else replaces its words in one step.
            if new.nextUp != content.nextUp { headerSwap &+= 1 }
            withAnimation(Motion.reflow) { apply(new) }
            stageCounts(computeCounts(new))
        case .background:
            let shifts = signature(new) != shownSignature
            guard new != content || heldContent != nil || shifts else {
                stageCounts(computeCounts(new))
                return
            }
            stageCounts(computeCounts(new))
            if form == .panel && pointerInside && shifts {
                hold(new)
            } else {
                applyBackground(new)
            }
        }
    }

    /// Everything that decides where the rows would sit: the content's own signature, and which task would be the card, which moves it to the top.
    private func signature(_ content: PanelContent) -> [String] {
        content.layoutSignature + (workingState(content: content, now: now, liveFloor: liveFloor).map { ["w\($0.taskID)"] } ?? [])
    }

    /// Where the rows sit now. The card is the one on show, not the one the clock would pick: the clock has usually moved on by the time this is asked.
    private var shownSignature: [String] { content.layoutSignature + (cardTaskID.map { ["w\($0)"] } ?? []) }

    /// Which task is drawn as the card. It changes only where rows are placed, in `apply`, so a start ageing out on a minute tick moves the
    /// card on the same reflow, or the same pointer hold, as any other row. Never from the clock alone, which would jump it.
    private var cardTaskID: Int64?

    private func settleCard(_ content: PanelContent) {
        let id = workingState(content: content, now: now, liveFloor: liveFloor)?.taskID
        if cardTaskID != id { cardTaskID = id }
    }

    private func applyWithoutAnimation(_ new: PanelContent) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            apply(new)
            applyCounts(computeCounts(new), animated: false)
        }
    }

    /// Keeps the rows where they are until the pointer leaves, or for 20 s at most.
    private func hold(_ new: PanelContent) {
        heldContent = new
        completedElsewhere = Set(content.today.map(\.id)).subtracting(new.today.map(\.id))
            .subtracting(ghosts.keys.compactMap { if case .today(let id) = $0 { id } else { nil } })
        holdCap?.cancel()
        holdCap = Task { [weak self] in
            try? await Task.sleep(for: .seconds(20))
            if !Task.isCancelled { self?.releaseHeld() }
        }
    }

    private func applyBackground(_ new: PanelContent) {
        let changed = Self.changedRowCount(content, new)
        heldContent = nil
        holdCap?.cancel()
        completedElsewhere = []
        // The picks block arriving or leaving moves everything under it, by a lot. It always rides the reflow spring, and so does the list that gives it room.
        if content.picks.isEmpty != new.picks.isEmpty || content.attention.isEmpty != new.attention.isEmpty {
            heightDrifts = false
            withAnimation(Motion.reflow) { apply(new) }
            return
        }
        heightDrifts = changed < 3
        withAnimation(changed >= 3 ? Motion.contentOut : Motion.drift) { apply(new) }
    }

    private func releaseHeld() {
        if let held = heldContent { applyBackground(held) }
    }

    private func pruneElsewhere(_ new: PanelContent) {
        heldContent = nil
        holdCap?.cancel()
        completedElsewhere = []
    }

    private func apply(_ new: PanelContent) {
        if new != content { content = new }
        settleCard(new)
        testLog?("HEADER \(new.nextUp?.line1 ?? "<none>")")
        if attentionIndex >= max(1, displayAttention.count) { attentionIndex = 0 }
        // With nothing left in it, there's no row to close it with.
        if moreOpen, !hasMore { moreOpen = false }
    }

    private func computeCounts(_ content: PanelContent) -> Counts {
        var counts = Counts(doneToday: content.doneToday, todayTotal: content.todayTotal, openToday: content.openTodayCount,
                            later: content.later.count, waiting: content.waiting.count, suggestions: content.newSuggestionCount,
                            toConfirm: content.toConfirm.filter { confirmStrips[$0.id] == nil }.count)
        for commit in delayed.values {
            counts.suggestions -= 1
            if case .accept(let toToday) = commit.action {
                if toToday {
                    counts.openToday += 1
                    counts.todayTotal += 1
                } else {
                    counts.later += 1
                }
            }
        }
        return counts
    }

    /// Counts tick when a flight lands, not before.
    private func stageCounts(_ new: Counts) {
        if flights.isEmpty, launching == 0 { applyCounts(new) } else { pendingCounts = new }
    }

    private func applyCounts(_ new: Counts, animated: Bool = true) {
        guard new != counts else { return }
        // Room in Today decides how many picks show, and a block coming or going moves everything under it, on the one spring.
        if animated, new.openToday != counts.openToday {
            heightDrifts = false
            withAnimation(Motion.reflow) { counts = new }
        } else {
            counts = new
        }
    }

    private static func changedRowCount(_ old: PanelContent, _ new: PanelContent) -> Int {
        Set(old.layoutSignature).symmetricDifference(new.layoutSignature).count
    }

    private func scheduleRetry(after delay: Duration = .seconds(3)) {
        guard !retryScheduled else { return }
        retryScheduled = true
        Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self else { return }
            self.retryScheduled = false
            await self.refresh()
        }
    }

    // MARK: Derived display

    /// Before the first read, or with the database unreadable, the date still goes here. A header is never blank.
    var headerLines: NextUpLines { content.nextUp ?? NextUpLines(line1: clock.longDay(now)) }

    /// The heading's calendar line ("Next: DSGN2401 Lecture, Thu 3:00 pm"). He found it no use (11 Nov 2026), so it's off unless this default is set.
    static let calendarHeaderKey = "showsCalendarInHeader"
    /// One line saying what's next, or nil when the calendar line is off. Free-time arithmetic and overlapping events stay out of the panel.
    var headerNextLine: String? {
        guard preferences?.bool(forKey: Self.calendarHeaderKey) == true else { return nil }
        let lines = headerLines
        guard let next = lines.line2, lines.line1.hasPrefix("Free") else { return lines.line1 }
        return next.hasPrefix("Then ") ? "Next: " + next.dropFirst(5) : next
    }

    /// Suggested picks fill Today up to the pick target. With that many open tasks or more, none are suggested.
    var picksWanted: Int { max(0, pickTarget - counts.openToday) }

    var activeConfirmation: PillConfirmation? { confirmation }

    var pill: PillLine? { pillDecision.line }

    /// The line and what the log says about it, from the same inputs.
    var pillDecision: (line: PillLine?, trace: PillTrace) {
        WoozyTodoCore.pillDecision(content: content, load: loadState, confirmation: activeConfirmation, draft: draft, now: now,
                                   liveFloor: liveFloor, recentCompletion: elsewhere.held, clock: clock, options: settings.values.pillOptions)
    }

    /// A Settings switch changed. The pill is recomputed (what it reads is in its options), and while the panel is closed the open list is
    /// laid out again, so the next open already has what he chose.
    func preferencesChanged(from old: PreferenceValues, to new: PreferenceValues) {
        if old.pillOptions != new.pillOptions {
            pillCause = .settings
            syncPill()
        }
        let listChanged = old.openEverythingElse != new.openEverythingElse || old.showSuggested != new.showSuggested
            || old.showProjectDots != new.showProjectDots || old.nestSubtasks != new.nestSubtasks
        if listChanged || old.textSize != new.textSize {
            // The cursor can't rest on a row that's no longer drawn.
            if let cursor, !actionableRows.contains(cursor) { self.cursor = nil }
            if form == .pill { settleMore() }
        }
    }

    // MARK: Hyper-dynamic pill

    /// Called on wake, before the reload it triggers: the live floor moves, and that reload is a wake, not news.
    /// The floor is never more than a minute before now: kern.waketime can still hold a Power Nap's earlier dark wake, which isn't him.
    func noteWake(at date: Date = Date()) {
        liveFloor = Self.floorAfterReturn(kernel: SystemClock.lastWakeOrBoot(), previous: nil, now: date)
        nextReloadIsWake = true
        pillLog?.marker("wake")
    }

    /// When the screen last locked or slept, while it's away.
    private(set) var screenAwaySince: Date?

    /// A lock or display sleep shorter than this is a pause (a drink, a text), not leaving the work: the timer stays live.
    static let shortAway: TimeInterval = 20 * 60

    func noteScreenAway(at date: Date = Date()) {
        if screenAwaySince == nil { screenAwaySince = date }
    }

    /// The screen woke or unlocked without the Mac sleeping. After a long time away, or an absence that wasn't seen starting, a running
    /// timer can't be vouched for past this point: work started before it reads "since 9:40 am" with a still dot. A short lock changes nothing.
    func noteScreenBack(at date: Date = Date()) {
        let away = screenAwaySince
        screenAwaySince = nil
        if let away, date.timeIntervalSince(away) < Self.shortAway { return }
        liveFloor = Self.floorAfterReturn(kernel: nil, previous: liveFloor, now: date)
        pillLog?.marker("screen_back")
        pillCause = .wake
        syncPill()
    }

    /// Errs toward not live: the latest of what's known, and never earlier than a minute ago.
    static func floorAfterReturn(kernel: Date?, previous: Date?, now: Date) -> Date {
        [kernel, previous, now.addingTimeInterval(-60)].compactMap { $0 }.max() ?? now
    }

    func noteSleep() { pillLog?.marker("sleep") }

    /// Snapshot and tests: says a completion from elsewhere as if a reload had just found it.
    func editContentForSnapshot(_ edit: (inout PanelContent) -> Void) {
        var edited = content
        edit(&edited)
        content = edited
        settleCard(edited)
    }

    func holdCompletionForSnapshot(_ completion: RecentCompletion, at date: Date) {
        elsewhere.forceHold(completion, until: date.addingTimeInterval(elsewhereHold))
    }

    private func scheduleElsewhereExpiry() {
        elsewhereExpiry?.cancel()
        elsewhereExpiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(elsewhereHold))
            guard let self, !Task.isCancelled else { return }
            self.elsewhere.expire(now: Date().addingTimeInterval(1))
            self.pillCause = .holdExpired
            self.syncPill()
        }
    }

    /// One line per change of reading: its kind, its task, and an event's title. Ticks, the ring, and identical polls write nothing.
    private func logPillIfChanged(_ decision: (line: PillLine?, trace: PillTrace)) {
        guard let pillLog, let line = decision.line else { return }
        let eventTitle = line.kind == .inEvent || line.kind == .eventSoon ? line.title : ""
        let key = "\(line.kind.rawValue)|\(line.taskID.map(String.init) ?? "-")|\(eventTitle)"
        guard key != lastLoggedKey else { return }
        let date = Date()
        let userMade: Set<PillKind> = [.doneUndo, .added, .note, .draft]
        let entry = PillLogEntry(line: line, previousKind: lastLoggedKind,
                                 previousMilliseconds: lastLoggedAt.map { Int(date.timeIntervalSince($0) * 1000) },
                                 cause: userMade.contains(line.kind) ? .click : pillCause, trace: decision.trace, liveFloor: liveFloor,
                                 draftLength: line.kind == .draft ? draft.trimmingCharacters(in: .whitespacesAndNewlines).count : nil,
                                 plan: Self.planWord(readout), calendarStale: { if case .live(let plan) = readout { plan.calendarIsStale } else { false } }(),
                                 intakeStale: content.intakeStale, form: form == .panel ? "panel" : "pill", reduceMotion: Motion.reduce)
        pillLog.state(entry, at: date)
        lastLoggedKey = key
        lastLoggedKind = line.kind
        lastLoggedAt = date
    }

    private static func planWord(_ readout: PlanReadout) -> String {
        switch readout {
        case .live: "live"
        case .aged: "aged"
        case .absent: "absent"
        }
    }

    /// The theme has changed: the pill's words are cut and measured again in its type, and its width follows on its own spring. The
    /// rows recut themselves as they redraw, and the fit rule is asked again while the panel is closed.
    /// Whether a tick plays the theme's completion effect: the theme has one, theme animations are on, and Reduce Motion is off.
    var completionEffectsAllowed: Bool {
        Theme.active.effects.completion != nil && settings.values.themeAnimations && !Motion.reduce
    }

    /// The decoration for one tick. Called only from the explicit completion path, after the row is already checked: it never decides
    /// or implies anything, and the row's own Done, Undo and collapse run exactly as they would without it.
    private func startCompletionEffect(_ id: RowID, title: String) {
        guard completionEffectsAllowed, let effect = Theme.active.effects.completion else { return }
        let burst = CompletionBurst(token: UUID(), started: Date(), title: title)
        completionBursts[id] = burst
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(Int(effect.clampedDuration * 1000) + 50))
            guard let self, self.completionBursts[id]?.token == burst.token else { return }
            self.completionBursts[id] = nil
        }
    }

    /// Snapshot only: a completion effect caught at a moment, on a row the still already shows as ticked.
    func holdCompletionEffectForSnapshot(_ id: RowID, title: String) {
        completionBursts[id] = CompletionBurst(token: UUID(), started: Date(), title: title)
    }

    func themeChanged() {
        syncStructure()
        if let line = displayedPill {
            pillWidthSnaps = false
            printPill(line)
        }
        if form == .pill { settleMore() }
    }

    /// Brings the printed pill up to date. While hidden it changes at once. At rest the old words go first, then the text and the
    /// target width change together, so the new line is laid out at its final width and the shape's clip reveals it.
    func syncPill() {
        FrameProbe.section("t.syncPill") { syncPillNow() }
    }

    private func syncPillNow() {
        let decision = pillDecision
        let new = decision.line
        logPillIfChanged(decision)
        ringSnaps = pillCause.snapsRing
        // The model and the view can both ask. A swap already on its way to these words carries on.
        if let target = pillSwapTarget, target == new { return }
        pillSwap?.cancel()
        pillSwapTarget = nil
        guard new != displayedPill else {
            pillTitleShown = true
            pillTrailingShown = true
            return
        }
        // Same reading, only the digits or the ring moved: it changes in place, with nothing fading, and the width snaps. If the new
        // trailing width would cut the title differently, a word would visibly come or go in one step, so that takes the swap instead.
        // Late night coming on or off is the exception: it never swaps, so its title is recut in place.
        let inPlace = pillChangeIsInPlace(from: displayedPill, to: new)
            && (pillChangeIsLateNightToggle(from: displayedPill, to: new) || new.map { cutTitle(for: $0) } == displayedPillTitle)
        if form == .panel || displayedPill == nil || Motion.reduce || inPlace {
            pillWidthSnaps = inPlace
            printPill(new)
            pillTitleShown = true
            pillTrailingShown = true
            return
        }
        pillWidthSnaps = false
        pillTrailingShown = false
        if new?.title != displayedPill?.title { pillTitleShown = false }
        pillSwapTarget = new
        pillSwap = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(80))
            guard let self, !Task.isCancelled else { return }
            self.printPill(new)
            try? await Task.sleep(for: .milliseconds(30))
            guard !Task.isCancelled else { return }
            self.pillTitleShown = true
            self.pillTrailingShown = true
            self.pillSwapTarget = nil
        }
    }

    /// The trailing text keeps its room first, and the title is cut between words to fit what's left. The width is worked out here, in
    /// the same step as the words, so the text is never laid out at a width it's about to leave and never re-truncates.
    private func printPill(_ line: PillLine?) {
        displayedPill = line
        testLog?("PILL \(line?.title ?? "<none>")")
        guard let line else {
            displayedPillTitle = ""
            return
        }
        let trailingRoom = Self.trailingRoom(line)
        displayedPillTitle = printedPillTitle(line, trailingRoom: trailingRoom)
        pillMeasuredWidth = Self.pillChrome + trailingRoom + Self.pillTitleWidth(displayedPillTitle, line: line)
    }

    /// The trailing words' room, the gap before them, and the ring's room at the front. A timer-first pill (step 5) leads with the value
    /// at title size instead, and its room is that.
    private static func trailingRoom(_ line: PillLine) -> CGFloat {
        var room: CGFloat = 0
        if let trailing = line.trailing {
            if leadsWithValue(line) { return leadValueWidth(trailing) + 8 + leadingRoom(line) }
            let width = pillTextWidth(trailing, weight: line.tone == .undo ? .medium : .regular)
            room = (line.tone == .undo ? max(40, width) : width) + 8
        }
        return room + leadingRoom(line)
    }

    /// A timer-first theme's pill leads with its value on this line: a timer is running (working, or an event soon) and it isn't an Undo.
    static func leadsWithValue(_ line: PillLine) -> Bool {
        guard Theme.active.structure.pill == .timerFirst, line.trailing != nil, line.tone != .undo else { return false }
        return line.kind == .working || line.kind == .workingSince || line.kind == .eventSoon
    }

    /// The leading value of a timer-first pill: title size, tabular, in the chrome role, as `PillLeadValue` draws it.
    static func leadValueWidth(_ text: String) -> CGFloat {
        let type = Theme.active.type
        return ceil(NSAttributedString(string: text, attributes: type.attributes(type.nsFont(.title, .semibold, role: .chrome, digits: true), role: .chrome)).size().width)
    }

    /// The title's width as the pill draws it on this line: body semibold, or note medium after a timer-first value.
    static func pillTitleWidth(_ text: String, line: PillLine) -> CGFloat {
        guard leadsWithValue(line) else { return pillTextWidth(text, weight: .semibold) }
        let type = Theme.active.type
        return ceil(NSAttributedString(string: text, attributes: type.attributes(type.nsFont(.note, .medium, role: .content), role: .content)).size().width)
    }

    /// The title as `printPill` would cut it for this line.
    func cutTitle(for line: PillLine) -> String { printedPillTitle(line, trailingRoom: Self.trailingRoom(line)) }

    private static let pillChrome = 2 * StageGeometry.pillPadding + 2

    /// The ring's room at the front, and the gap after it.
    static let ringSize: CGFloat = 18
    /// The progress mark's width in the current theme: the ring is square, the segmented bar wider.
    static var progressWidth: CGFloat { PillRing.width(Theme.active.dress.pillProgress, size: ringSize) }
    static func leadingRoom(_ line: PillLine) -> CGFloat { line.progress == nil ? 0 : progressWidth + 10 }

    private func printedPillTitle(_ line: PillLine, trailingRoom: CGFloat) -> String {
        fitPillTitle(line.title, width: StageGeometry.pillMaxWidth - Self.pillChrome - trailingRoom, hasTrailing: line.trailing != nil) { Self.pillTitleWidth($0, line: line) }
    }

    /// The same cut for a still, which has no measuring pass.
    func printedPillTitle(_ line: PillLine?) -> String {
        guard let line else { return "" }
        if Self.leadsWithValue(line) { return printedPillTitle(line, trailingRoom: Self.trailingRoom(line)) }
        let trailing = line.trailing.map { Self.pillTextWidth($0, weight: line.tone == .undo ? .medium : .regular) + 8 } ?? 0
        return printedPillTitle(line, trailingRoom: trailing + Self.leadingRoom(line))
    }

    /// Something behind the panel isn't being kept up to date.
    var pillDegraded: Bool { loadState == .loaded && (timesDegraded || content.intakeStale || moodleProblem != nil) }

    /// The times can't be vouched for, and that has lasted long enough for the pill to say so.
    var timesDegraded: Bool { PlanFreshness.isDegraded(readout) && !calendarBlipActive }

    /// The engine's own sentence about Moodle while it isn't being read, without its closing full stop: "Moodle dates aren't being read: last pull failed on 16 Jul".
    var moodleProblem: String? {
        guard let note = content.moodleNote, !note.isEmpty else { return nil }
        return note.hasSuffix(".") ? String(note.dropLast()) : note
    }

    /// The pill's tooltip right now: the times, the suggestions behind them, or Moodle. The pill's words never claim any of them.
    var pillStatusHelp: String {
        if timesDegraded { return "Times may be out of date. Open the panel to see why." }
        if !content.intakeStale, let moodle = moodleProblem { return "\(moodle). Open the panel to see why." }
        return "Chat and email suggestions have stopped. Open the panel to see why."
    }

    /// Measured in the current theme's body type, as the pill draws it.
    private static func pillTextWidth(_ text: String, weight: Font.Weight) -> CGFloat {
        let type = Theme.active.type
        return ceil(NSAttributedString(string: text, attributes: type.attributes(type.nsFont(.body, weight, role: .content), role: .content)).size().width)
    }

    /// The Today row the pill's title becomes as the panel opens, when it's literally the same words on a row that's on show, and its way
    /// there is clear. A card or a strip above the row would be printed over, and in a bottom pose the trip crosses the field and every
    /// section label, so in those cases the words fade in place instead. Settled once at the moment the panel opens: a row reporting its
    /// frame partway through must not turn a fade into a trip.
    var travelRow: Int64? { form == .panel ? settledTravelRow : liveTravelRow }

    @ObservationIgnored private var settledTravelRow: Int64?
    /// The words on the lead row's first line, as that row draws them. The trip only happens with these in hand.
    @ObservationIgnored private var firstLines: [Int64: String] = [:]
    @ObservationIgnored private var travelSteps: Task<Void, Never>?
    /// What the pill's title says on its trip: the row's own first line, so what lands is exactly what's there.
    private(set) var travellingTitle: String?
    /// The row whose words stay hidden while the title is on its way to them, or on its way back.
    private(set) var titleHold: Int64?
    /// The row's first line is up under the title, which can let go.
    private(set) var titleLetGo = false
    /// The title is about to take its own cut, on the way home.
    private(set) var titleDimmed = false

    func noteFirstLine(_ task: Int64, _ line: String) { firstLines[task] = line }

    /// Each row's title as it's drawn, cut to its own room. A chip lifts off with exactly these words, and the pill's title lands on them.
    @ObservationIgnored private var rowLines: [RowID: String] = [:]
    /// When the panel last began to close. The list isn't re-settled under a shape that's still on its way down.
    @ObservationIgnored private var closedAt: Date?

    /// The line a row last said it drew.
    func rowLine(_ id: RowID) -> String? { rowLines[id] }

    func noteRowLine(_ id: RowID, _ line: String) {
        rowLines[id] = line
        if case .today(let task) = id { firstLines[task] = line }
    }

    /// The weight the pill's title takes on its trip: the landing row's own, which is a step heavier on the working card.
    var travelWeight: Font.Weight {
        guard let row = travelRow, working?.taskID == row else { return .regular }
        return .medium
    }

    // MARK: Row reveal

    /// Each row's own view of the hover, the keyboard's row and a drag, made the first time the row asks and kept for the row's id.
    /// Entries are never dropped: a row still drawn may hold one, and they are a few bytes each.
    @ObservationIgnored private var attentionRows: [RowID: RowAttention] = [:]

    /// Reads the backing storage, not the observed properties, so a row asking for its entry isn't made to depend on the whole list's hover.
    func attention(_ id: RowID) -> RowAttention {
        if let existing = attentionRows[id] { return existing }
        let made = RowAttention(hovered: _hoveredRow == id, inCursor: _cursor == id, dropTarget: dropRow == id, inHand: dragSourceRow == id)
        attentionRows[id] = made
        return made
    }

    func isHovered(_ id: RowID) -> Bool { attention(id).hovered }
    func isCursor(_ id: RowID) -> Bool { attention(id).inCursor }

    /// A row's buttons are on show while the pointer or the keyboard is on it. Showing them writes nothing.
    func reveals(_ id: RowID) -> Bool {
        let row = attention(id)
        return row.hovered || row.inCursor
    }

    private func syncDragAttention() {
        let source = rowDrag?.source
        if source != dragSourceRow {
            if let dragSourceRow { attentionRows[dragSourceRow]?.inHand = false }
            dragSourceRow = source
            if let source { attention(source).inHand = true }
        }
        let drop = dropHighlight
        if drop != dropRow {
            if let dropRow { attentionRows[dropRow]?.dropTarget = false }
            dropRow = drop
            if let drop { attention(drop).dropTarget = true }
        }
    }

    /// The Today task being worked on, by the pill's own rules. The card reads this and never the pill's line, which may be showing
    /// an event while the work goes on.
    var working: WorkingState? {
        guard loadState == .loaded, let id = cardTaskID else { return nil }
        if let state = workingState(content: content, now: now, liveFloor: liveFloor), state.taskID == id { return state }
        // The clock has moved past this start and the rows haven't been placed again yet (a pointer is holding them). The card keeps its
        // place until they are, and says nothing it can't vouch for: a still dot and when it started.
        guard let task = content.today.first(where: { $0.id == id })?.task, let started = task.startedAt else { return nil }
        return WorkingState(taskID: id, title: task.title, started: started, live: false)
    }

    /// Called just before the panel's form changes to open. The title holds solid until it's on the row's words, then lets go, and the row follows it.
    func settleTravel() {
        settledTravelRow = liveTravelRow
        // The whole line would print over the pill's trailing words, so it waits for them to go.
        beginTravel(row: settledTravelRow, holdFor: Motion.titleLands, carryAfter: displayedPill?.trailing == nil ? 0 : Motion.trailingClears)
    }

    /// Called just before the form changes back to the pill. The title leaves as the row's first line, and only takes the pill's own cut once it's home.
    func settleTravelHome() { beginTravel(row: liveTravelRow, holdFor: Motion.titleBackHome, home: true) }

    private func beginTravel(row: Int64?, holdFor seconds: Double, carryAfter: Double = 0, home: Bool = false) {
        travelSteps?.cancel()
        let line = row.flatMap { firstLines[$0] }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            titleHold = row
            titleLetGo = false
            titleDimmed = false
            travellingTitle = carryAfter > 0 ? nil : line
        }
        guard row != nil else { return }
        // Coming home to a shorter cut, the words change while they're under half.
        let dims = home && line != nil && line != displayedPillTitle && !Motion.reduce
        travelSteps = Task { [weak self] in
            if carryAfter > 0 {
                try? await Task.sleep(for: .seconds(carryAfter))
                guard let self, !Task.isCancelled else { return }
                withTransaction(transaction) { self.travellingTitle = line }
            }
            if dims {
                try? await Task.sleep(for: .seconds(seconds - carryAfter - Motion.titleDim))
                guard let self, !Task.isCancelled else { return }
                self.titleDimmed = true
                try? await Task.sleep(for: .seconds(Motion.titleDim))
            } else {
                try? await Task.sleep(for: .seconds(seconds - carryAfter))
            }
            guard let self, !Task.isCancelled else { return }
            self.titleHold = nil
            if self.form == .pill {
                withTransaction(transaction) { self.travellingTitle = nil }
                self.titleDimmed = false
            } else {
                try? await Task.sleep(for: .seconds(Motion.titleLetsGo))
                if !Task.isCancelled { self.titleLetGo = true }
            }
        }
    }

    private var liveTravelRow: Int64? {
        // With the field above the list the trip would cross the field, and a timer-first pill's title is small: both fade in place.
        guard !Motion.reduce, !anchor.isBottom, !captureAtTop, displayAttention.isEmpty, content.confirmations.isEmpty, startNotes.isEmpty,
              case .today(let id)? = firstOpenTodayID, displayToday.first?.id == firstOpenTodayID,
              let row = content.today.first(where: { $0.id == id }), displayedPill?.title == row.task.title, firstLines[id] != nil,
              !(displayedPill.map(Self.leadsWithValue) ?? false),
              let frame = frames[.todayTitle(id)], frame.minY >= listTopY, frame.maxY <= listBottomY else { return nil }
        return id
    }

    var displayToday: [TodayDisplay] {
        access(keyPath: \.content)
        access(keyPath: \.ghosts)
        access(keyPath: \.delayed)
        access(keyPath: \.collapsedParents)
        let nest = settings.values.nestSubtasks
        let working = working
        let key = TodayCacheKey(content: contentVersion, ghosts: ghostsVersion, delayed: delayedVersion,
                                collapsed: collapsedVersion, nestSubtasks: nest, working: working)
        if let cached = cachedToday, cached.key == key { return cached.value }
        displayTodayComputesForTest &+= 1
        let rows = computeDisplayToday(working: working)
        cachedToday = (key, rows)
        return rows
    }

    private func computeDisplayToday(working: WorkingState?) -> [TodayDisplay] {
        var rows = content.today.filter { ghosts[.today($0.id)] == nil && !foldedAway($0.id) }.map {
            TodayDisplay(id: .today($0.id), title: $0.task.title, row: $0, card: $0.id == working?.taskID ? working : nil, nest: rowNest($0.id))
        }
        // The task being worked on leads, as the card. Before the ghosts go in, so a row on its way out keeps the place it had.
        // A parent brings its subtasks with it. The card itself is never drawn indented.
        if let index = rows.firstIndex(where: { $0.card != nil }) {
            var card = rows.remove(at: index)
            let taskID = card.row?.id
            let kids = rows.filter { $0.nest.parentID != nil && $0.nest.parentID == taskID && $0.nest.context == nil }
            rows.removeAll { row in kids.contains { $0.id == row.id } }
            card.nest.parentID = nil
            card.nest.context = nil
            rows.insert(contentsOf: [card] + kids, at: 0)
        }
        for ghost in ghosts.values.filter({ $0.lane == .today }).sorted(by: { $0.index < $1.index }) {
            let row = TodayDisplay(id: ghost.id, title: ghost.title, row: ghost.today, phase: ghost.phase, leadWeight: ghost.leadWeight, undoOffered: ghost.undoOffered,
                                   card: ghost.card, nest: ghost.nest)
            rows.insert(row, at: min(ghost.index, rows.count))
        }
        let provisional = delayed.values.filter { $0.action == .accept(toToday: true) }.sorted { $0.suggestion.id < $1.suggestion.id }
        rows += provisional.map {
            TodayDisplay(id: .today(-$0.suggestion.id), title: $0.suggestion.title, provisional: true)
        }
        return rows
    }

    /// The one primary row: the first that is still open.
    var firstOpenTodayID: RowID? { displayToday.first { $0.phase == nil && !$0.provisional }?.id }

    private func cachedLaterGroups() -> LaterGroupsCache {
        access(keyPath: \.content)
        access(keyPath: \.ghosts)
        access(keyPath: \.delayed)
        access(keyPath: \.collapsedParents)
        let nest = settings.values.nestSubtasks
        let key = LaterCacheKey(content: contentVersion, ghosts: ghostsVersion, delayed: delayedVersion,
                                collapsed: collapsedVersion, nestSubtasks: nest)
        if let cached = cachedLater, cached.key == key { return cached }
        displayLaterComputesForTest &+= 1
        let all = computeDisplayLater()
        var comingUp: [LaterDisplay] = []
        var whenever: [LaterDisplay] = []
        comingUp.reserveCapacity(all.count)
        whenever.reserveCapacity(all.count)
        for row in all {
            if !row.provisional && groupsAsDated(row) {
                comingUp.append(row)
            } else {
                whenever.append(row)
            }
        }
        let built = LaterGroupsCache(key: key, all: all, comingUp: comingUp, whenever: whenever)
        cachedLater = built
        return built
    }

    private func computeDisplayLater() -> [LaterDisplay] {
        var rows = content.later.filter { ghosts[.later($0.id)] == nil && !foldedAway($0.id) }.map {
            LaterDisplay(id: .later($0.id), title: $0.title, task: $0, nest: rowNest($0.id))
        }
        for ghost in ghosts.values.filter({ $0.lane == .later }).sorted(by: { $0.index < $1.index }) {
            let row = LaterDisplay(id: ghost.id, title: ghost.title, task: ghost.later, phase: ghost.phase, undoOffered: Self.offersUndo(ghost), nest: ghost.nest)
            rows.insert(row, at: min(ghost.index, rows.count))
        }
        let provisional = delayed.values.filter { $0.action == .accept(toToday: false) }.sorted { $0.suggestion.id < $1.suggestion.id }
        return provisional.map { LaterDisplay(id: .later(-$0.suggestion.id), title: $0.suggestion.title, provisional: true) } + rows
    }

    var displayLater: [LaterDisplay] { cachedLaterGroups().all }

    /// A ticked row offers Undo from the check until its strip runs out.
    private static func offersUndo(_ ghost: Ghost) -> Bool {
        switch ghost.phase {
        case .checked: ghost.undoOffered
        case .strip(let strip): strip.keepsRow && strip.canUndo
        }
    }

    /// Later rows with a date the panel can read, soonest first. A row on its way out is placed by the task it held. A subtask goes
    /// with its parent's group, whatever its own date, so it's never split from it.
    var displayComingUp: [LaterDisplay] { cachedLaterGroups().comingUp }

    /// Later rows with no date, and anything just added there that hasn't been written yet.
    var displayWhenever: [LaterDisplay] { cachedLaterGroups().whenever }

    private func groupsAsDated(_ row: LaterDisplay) -> Bool {
        let parent = row.nest.parentID.flatMap { laterByID[$0] }
        return (parent ?? row.task).map { hasReadableDue($0, now: _now) } ?? false
    }

    var displayWaiting: [WaitingDisplay] {
        var rows = content.waiting.filter { ghosts[Self.waitingID($0.id)] == nil && !foldedAway($0.id) }.map {
            WaitingDisplay(id: Self.waitingID($0.id), task: $0, nest: rowNest($0.id))
        }
        for ghost in ghosts.values.filter({ $0.lane == .waiting }).sorted(by: { $0.index < $1.index }) {
            guard let task = ghost.later else { continue }
            rows.insert(WaitingDisplay(id: ghost.id, task: task, phase: ghost.phase, undoOffered: Self.offersUndo(ghost), nest: ghost.nest), at: min(ghost.index, rows.count))
        }
        return rows
    }

    // MARK: Subtasks

    /// A task's place among subtasks, as the content has it now.
    func rowNest(_ taskID: Int64) -> RowNest {
        // Switched off in Settings: a subtask is drawn as a row of its own, with no indent, count or fold.
        guard settings.values.nestSubtasks else { return RowNest() }
        return RowNest(parentID: content.subtaskParent[taskID], context: content.subtaskContext[taskID], count: content.subtaskCounts[taskID],
                collapsed: collapsedParents.contains(taskID),
                foldable: foldableParents.contains(taskID))
    }

    /// Under a collapsed parent that's on show. A subtask in Today by its date with its parent elsewhere is never folded away.
    private func foldedAway(_ taskID: Int64) -> Bool {
        guard settings.values.nestSubtasks, let parent = content.subtaskParent[taskID], content.subtaskContext[taskID] == nil else { return false }
        return collapsedParents.contains(parent)
    }

    /// Folds a parent's subtasks away, or brings them back: a height and opacity reflow on the one spring.
    func toggleSubtasks(_ parentID: Int64) {
        heightDrifts = false
        withAnimation(Motion.reflow) {
            if collapsedParents.contains(parentID) { collapsedParents.remove(parentID) } else { collapsedParents.insert(parentID) }
        }
        preferences?.set(collapsedParents.sorted().map { NSNumber(value: $0) }, forKey: Self.collapsedKey)
        // The keyboard's row can't be one that has just been folded away.
        if let cursor, let task = Self.taskID(of: cursor), foldedAway(task) { self.cursor = rowID(forTask: parentID) }
        announce(collapsedParents.contains(parentID) ? "Subtasks hidden" : "Subtasks shown")
    }

    /// The task a task row stands for. Nil for anything that isn't one, and for a suggestion still on its way in.
    static func taskID(of id: RowID) -> Int64? {
        switch id {
        case .today(let task), .later(let task): return task > 0 ? task : nil
        case .listItem(let key):
            if key.hasPrefix("waiting:") { return Int64(key.dropFirst("waiting:".count)) }
            // A dated task listed under Due.
            return key.hasPrefix("task:") ? Int64(key.dropFirst("task:".count)) : nil
        // A task offered under Suggested. It's the same task wherever it's drawn, so it can be picked up and dropped on there too.
        case .pick(let key): return key.hasPrefix("task:") ? Int64(key.dropFirst("task:".count)) : nil
        default: return nil
        }
    }

    /// The row an open task is on now.
    func rowID(forTask taskID: Int64) -> RowID? {
        if content.today.contains(where: { $0.id == taskID }) { return .today(taskID) }
        if content.later.contains(where: { $0.id == taskID }) { return .later(taskID) }
        if content.waiting.contains(where: { $0.id == taskID }) { return Self.waitingID(taskID) }
        return nil
    }

    /// Every row a task is drawn on: its own list's row, and its Suggested or Due row when it has one.
    func drawnRows(forTask taskID: Int64) -> Set<RowID> {
        var rows = Set([rowID(forTask: taskID)].compactMap { $0 })
        if content.picks.contains(where: { $0.kind == "task" && $0.itemID == taskID }) { rows.insert(.pick("task:\(taskID)")) }
        if content.dueSoon.contains(where: { $0.id == "task:\(taskID)" }) { rows.insert(.listItem("task:\(taskID)")) }
        return rows
    }

    func openTask(_ taskID: Int64) -> TodoTask? {
        content.today.first { $0.id == taskID }?.task ?? content.later.first { $0.id == taskID } ?? content.waiting.first { $0.id == taskID }
    }

    static func nestUndoID(_ taskID: Int64) -> RowID { .listItem("nest:\(taskID)") }

    /// The row a drop would highlight: the parent it would really go under, which for a drop on a subtask is that subtask's parent.
    var dropHighlight: RowID? {
        guard case .row(let key, .nest(let parent))? = rowDrag?.target else { return nil }
        // The row under the pointer when it's the task itself, in whichever list he's holding over.
        return Self.taskID(of: key) == parent ? key : rowID(forTask: parent)
    }

    /// Tab, and the VoiceOver action: what nesting a row under the task row drawn above it would do.
    func nestAboveDecision(_ id: RowID) -> NestDecision? {
        guard let task = Self.taskID(of: id) else { return nil }
        return tabNestDecision(rows: drawnTaskRows(containing: id), selected: task, parentOf: content.subtaskParent)
    }

    /// The open task rows of a row's own list, as drawn.
    private func drawnTaskRows(containing id: RowID) -> [Int64] {
        let ids: [RowID] = switch id {
        case .today: displayToday.filter { $0.phase == nil && !$0.provisional }.map(\.id)
        case .later: (displayComingUp + displayWhenever).filter { $0.phase == nil && !$0.provisional }.map(\.id)
        default: displayWaiting.filter { $0.phase == nil }.map(\.id)
        }
        return ids.compactMap(Self.taskID(of:))
    }

    /// Tab on the keyboard's row.
    func nestCursorUnderAbove() {
        guard let cursor, let task = Self.taskID(of: cursor), let decision = nestAboveDecision(cursor) else { return }
        apply(decision, taskID: task, from: cursor)
    }

    /// Shift-Tab on the keyboard's row.
    func unnestCursor() {
        guard let cursor, let task = Self.taskID(of: cursor) else { return }
        unnestTask(task, from: cursor)
    }

    /// A row's own "Nest under the task above" action.
    func nestUnderAbove(_ id: RowID) {
        guard let task = Self.taskID(of: id), let decision = nestAboveDecision(id) else { return }
        apply(decision, taskID: task, from: id)
    }

    private func apply(_ decision: NestDecision, taskID: Int64, from id: RowID) {
        switch decision {
        case .nest(let parent): nestTask(taskID, under: parent, from: id)
        case .refused(let reason): fail(id, message: reason.message)
        }
    }

    /// Makes a task a subtask. Only ever from an explicit drag, key or action. The write checks the rules again.
    func nestTask(_ taskID: Int64, under parentID: Int64, from id: RowID) {
        guard let service, !nestPending.contains(taskID), ghosts[id] == nil else { return }
        let title = openTask(taskID)?.title ?? ""
        let parentTitle = openTask(parentID)?.title
        runNestWrite(taskID, from: id, announcement: "\(title) is now a subtask of \(parentTitle ?? "the task above")") {
            let previous = try await service.perform { try $0.nest(taskID: taskID, under: parentID) }
            return .nested(taskID: taskID, parentID: parentID, previousParent: previous)
        }
    }

    /// Makes a subtask a task of its own again.
    func unnestTask(_ taskID: Int64, from id: RowID) {
        guard let service, !nestPending.contains(taskID), ghosts[id] == nil else { return }
        guard content.subtaskParent[taskID] != nil else {
            fail(id, message: NestRefusal.notSubtask.message)
            return
        }
        let title = openTask(taskID)?.title ?? ""
        runNestWrite(taskID, from: id, announcement: "\(title) is no longer a subtask") {
            let parent = try await service.perform { try $0.unnest(taskID: taskID) }
            return .unnested(taskID: taskID, parentID: parent)
        }
    }

    private func runNestWrite(_ taskID: Int64, from id: RowID, announcement: String, _ write: @escaping @MainActor () async throws -> UndoRecord) {
        let key = Self.nestUndoID(taskID)
        // A new change on this row replaces any Undo it still offered.
        sequences[key]?.cancel()
        undoRecords[key] = nil
        stripOrder.removeAll { $0 == key }
        nestUndoOffered.remove(taskID)
        undoLedger.writeStarted(key)
        nestPending.insert(taskID)
        sequences[key] = Task { [weak self] in
            do {
                let record = try await write()
                guard let self else { return }
                self.undoRecords[key] = record
                self.stripOrder.append(key)
                self.announce(announcement)
                // The row travels to its new place on the reflow, and the keyboard goes with it.
                await self.refresh(cause: .own)
                withAnimation(Motion.contentIn) { self.nestPending.remove(taskID) }
                if self.cursor == id, let moved = self.rowID(forTask: taskID) { self.cursor = moved }
                await self.offerNestUndo(taskID, key: key)
            } catch {
                guard let self else { return }
                self.nestPending.remove(taskID)
                self.undoLedger.writeFailed(key)
                self.sequences[key] = nil
                self.fail(self.rowID(forTask: taskID) ?? id, error: error)
            }
        }
    }

    /// Undo stays on the row for a few seconds, paused while the pointer is on it.
    private func offerNestUndo(_ taskID: Int64, key: RowID) async {
        withAnimation(Motion.contentIn) { _ = nestUndoOffered.insert(taskID) }
        var remaining = 5.0
        while remaining > 0 {
            try? await Task.sleep(for: .milliseconds(100))
            if Task.isCancelled { return }
            if hoveredRow.flatMap(Self.taskID(of:)) != taskID || !pointerInside { remaining -= 0.1 }
        }
        withAnimation(Motion.contentOut) { _ = nestUndoOffered.remove(taskID) }
        undoRecords[key] = nil
        stripOrder.removeAll { $0 == key }
        sequences[key] = nil
    }

    // MARK: Dragging a row onto another

    /// The pointer has moved with a task row in hand. The first call lifts it.
    func dragRow(_ id: RowID, location: CGPoint) {
        guard form == .panel, let taskID = Self.taskID(of: id), ghosts[id] == nil, !nestPending.contains(taskID) else { return }
        if rowDrag == nil {
            let drag = RowDrag(taskID: taskID, source: id, title: openTask(taskID)?.title ?? "",
                               isSubtask: content.subtaskParent[taskID] != nil, location: location)
            hoveredRow = nil
            withAnimation(Motion.press) { rowDrag = drag }
        }
        rowDrag?.location = location
        let target = dropTarget(at: location)
        if target != rowDrag?.target { withAnimation(Motion.swap) { rowDrag?.target = target } }
    }

    /// Let go: nest, un-nest, a refusal said under the row, or nothing at all.
    func endRowDrag(at location: CGPoint) {
        guard let drag = rowDrag else { return }
        let target = dropTarget(at: location)
        withAnimation(Motion.contentOut) { rowDrag = nil }
        switch target {
        case .row(_, .nest(let parent))?: nestTask(drag.taskID, under: parent, from: drag.source)
        case .row(_, .refused(let reason))?: fail(drag.source, message: reason.message)
        case .unnest?: unnestTask(drag.taskID, from: drag.source)
        case nil: break
        }
    }

    /// The gesture went away without ending, for instance because its row did.
    func cancelRowDrag(_ id: RowID) {
        guard rowDrag?.source == id else { return }
        withAnimation(Motion.contentOut) { rowDrag = nil }
    }

    /// What a drop at this point would do. Only inside the list's visible part: past it, nothing.
    func dropTarget(at point: CGPoint) -> DropTarget? {
        guard let drag = rowDrag, point.x >= 0, point.x <= StageGeometry.panelWidth, point.y >= listTopY, point.y <= listBottomY else { return nil }
        let rows = frames.compactMap { key, frame -> (key: RowID, frame: CGRect)? in
            guard let task = Self.taskID(of: key), openTask(task) != nil, ghosts[key] == nil, drawnRows(forTask: task).contains(key) else { return nil }
            return (key, frame)
        }.sorted { $0.frame.minY < $1.frame.minY }
        if let key = rowUnder(point, in: rows), let target = Self.taskID(of: key) {
            return .row(key, decision: nestDecision(task: drag.taskID, onto: target, parentOf: content.subtaskParent))
        }
        return drag.isSubtask ? .unnest : nil
    }

    /// Snapshot only: a row held over another, as a still.
    func holdDragForSnapshot(_ id: RowID, at location: CGPoint, over target: RowID?) {
        guard let taskID = Self.taskID(of: id) else { return }
        var drag = RowDrag(taskID: taskID, source: id, title: openTask(taskID)?.title ?? "", isSubtask: content.subtaskParent[taskID] != nil,
                           location: location)
        if let target, let onto = Self.taskID(of: target) {
            drag.target = .row(target, decision: nestDecision(task: taskID, onto: onto, parentOf: content.subtaskParent))
        }
        rowDrag = drag
    }

    /// A subtask shown under its parent goes wherever the parent goes, so moving it alone would change nothing on show. One in Today
    /// by its date, with its parent elsewhere, can still be kept out for the day.
    func movesWithParent(_ taskID: Int64) -> Bool {
        content.subtaskParent[taskID] != nil && content.subtaskContext[taskID] == nil
    }

    static let movesWithParentMessage = "It moves with its task. Un-nest it to move it alone."

    /// Snapshot only: a parent drawn folded.
    func collapseForSnapshot(_ parentID: Int64) { collapsedParents.insert(parentID) }

    static func waitingID(_ task: Int64) -> RowID { .listItem("waiting:\(task)") }

    var displaySuggestions: [SuggestionDisplay] {
        var rows = content.suggestions.filter { ghosts[.suggestion($0.id)] == nil }.map {
            SuggestionDisplay(id: .suggestion($0.id), suggestion: $0)
        }
        for ghost in ghosts.values.filter({ $0.lane == .suggestion }).sorted(by: { $0.index < $1.index }) {
            if let suggestion = ghost.suggestion {
                rows.insert(SuggestionDisplay(id: ghost.id, suggestion: suggestion, phase: ghost.phase), at: min(ghost.index, rows.count))
            }
        }
        return rows
    }

    var displayPicks: [PickDisplay] {
        // Switched off in Settings: the group isn't drawn, and nothing in it can hold the keyboard.
        guard settings.values.showSuggested else { return [] }
        // A row that has just been ticked gives its room up when it loses its reason line, so the two happen in one reflow.
        let ticked = ghosts.values.filter { ghost in
            guard ghost.lane == .today, ghost.phase == .checked, case .today(let task) = ghost.id else { return false }
            return !content.today.contains { $0.id == task }
        }.count
        var rows = content.picks.prefix(max(0, picksWanted + ghosts.values.filter { $0.lane == .pick }.count - ticked))
            .filter { ghosts[.pick($0.id)] == nil }
            .map { PickDisplay(id: .pick($0.id), pick: $0) }
        for ghost in ghosts.values.filter({ $0.lane == .pick }).sorted(by: { $0.index < $1.index }) {
            if let pick = ghost.pick {
                rows.insert(PickDisplay(id: ghost.id, pick: pick, phase: ghost.phase), at: min(ghost.index, rows.count))
            }
        }
        return rows
    }

    /// Cards from the plan, then any whose block just moved, so the way back doesn't vanish with them.
    var displayAttention: [AttentionCard] {
        content.attention + heldCards.filter { held in !content.attention.contains { $0.id == held.id } }
    }

    var displayToConfirm: [ToConfirmDisplay] {
        var rows = content.toConfirm.map { ToConfirmDisplay(row: $0, strip: confirmStrips[$0.id]?.strip) }
        for answered in confirmStrips.values.sorted(by: { $0.index < $1.index }) where !rows.contains(where: { $0.id == answered.id }) {
            rows.insert(answered, at: min(answered.index, rows.count))
        }
        return rows
    }

    /// The one door to everything that isn't today.
    func toggleMore() {
        heightDrifts = false
        withAnimation(Motion.reflow) { moreOpen.toggle() }
        if !moreOpen {
            if case .later? = cursor { cursor = nil }
            if case .suggestion? = cursor { cursor = nil }
        }
    }

    /// Opens or closes Everything else, whichever way it was. For the buttons that mean one or the other.
    func setMore(open: Bool) {
        if moreOpen != open, open ? hasMore : true { toggleMore() }
    }

    /// Where Everything else starts on the next open: on show when the whole list fits without scrolling, behind its row when it doesn't.
    /// Called while the panel is closed, so nothing jumps, and never while it's open, so his own toggle lasts until he closes it.
    func settleMore() {
        FrameProbe.section("t.settleMore") { settleMoreNow() }
    }

    private func settleMoreNow() {
        let open = settings.values.openEverythingElse && hasMore && listFitsOpen(estimatedHeight: estimatedOpenBodyHeight(openListShape), viewport: viewportHeight)
        var transaction = Transaction()
        transaction.disablesAnimations = true
        // Only when something would change: this runs on every poll while the pill is closed.
        guard moreOpen != open || scrollOffset > 0.5 else { return }
        withTransaction(transaction) {
            if moreOpen != open { moreOpen = open }
            scrollPosition.scrollTo(edge: .top)
        }
    }

    /// The open list by counts, for the fit rule. Never the measured height, which depends on the answer.
    var openListShape: OpenListShape {
        var shape = OpenListShape()
        shape.headerLines = headerNextLine == nil || headerLines.line2 == nil ? 1 : 2
        let today = displayToday
        shape.hasCard = today.first?.card != nil
        shape.todayRows = today.count - (shape.hasCard ? 1 : 0)
        shape.todayIsEmpty = today.isEmpty
        shape.picks = displayPicks.count
        let later = displayLater
        let dated = later.filter { row in row.task.map { hasReadableDue($0, now: now) } ?? false }.count
        let waiting = displayWaiting.count
        let suggestions = displaySuggestions.count
        let confirm = displayToConfirm.count
        let issues = content.repoIssues.count
        let groups: [Bool] = [shape.todayRows > 0, shape.picks > 0, !displayAttention.isEmpty, dated > 0, later.count > dated, suggestions > 0, waiting > 0,
                              sectionIsShown(.dueSoon), confirm > 0, issues > 0 || content.githubStatus != nil, !moreNotes.isEmpty]
        shape.groups = groups.filter { $0 }.count
        shape.rows = later.count + waiting + content.dueSoon.count + issues + confirm
        shape.tallRows = suggestions + confirm
        let looksDone = content.today.filter { showsLooksDone($0) }.count
        let notes = content.dueNotes.count + (content.moodleNote == nil ? 0 : 1) + (content.deadlineStatus == nil ? 0 : 1) + (content.githubStatus == nil ? 0 : 1)
        // Lines under a row that's said something, and the short view's own fine print, take room too.
        let said = startNotes.count + blockResults.count + inlineMessages.count
        shape.blocks = displayAttention.count + content.confirmations.count + moreNotes.count + looksDone + notes
            + (content.suggestionsMore > 0 ? 1 : 0) + listReadNotes.count + said
            + 1 // The sticky note at the foot of the list.
        // Dates under titles (step 5) give every dated row a second line.
        if Theme.active.structure.dateLine == .underTitle {
            shape.datedRows = today.filter { $0.card == nil && $0.row?.chip != nil }.count + displayPicks.filter { $0.pick.chip != nil }.count
                + dated + content.dueSoon.count + displayWaiting.filter { $0.task.dueDate != nil }.count
        }
        return shape
    }

    /// Is there anything to show behind the Everything else row?
    var hasMore: Bool {
        !displayAttention.isEmpty || !moreNotes.isEmpty || SecondarySection.allCases.contains(where: sectionIsShown)
    }

    /// The number on the Everything else row: things in there, not notes.
    var moreCount: Int {
        counts.later + counts.waiting + counts.suggestions + counts.toConfirm + content.dueSoon.count + displayAttention.count
    }

    func sectionIsShown(_ section: SecondarySection) -> Bool {
        switch section {
        case .dueSoon: !content.dueSoon.isEmpty || !content.dueNotes.isEmpty || content.moodleNote != nil
        case .toConfirm: !displayToConfirm.isEmpty
        case .chats: !displaySuggestions.isEmpty
        case .waiting: !displayWaiting.isEmpty
        // "Later 0" says nothing. The row stays only for the GitHub issues that live in its list.
        case .later: !displayLater.isEmpty || !content.repoIssues.isEmpty
        }
    }

    func laterWhy(_ task: TodoTask) -> WhyLine? {
        content.laterWhy[task.id] ?? whyLine(WhyInput(task: task), now: now, clock: clock)
    }

    var showsLooksDone: (TodayRowContent) -> Bool {
        { [dismissedLooksDone] row in row.looksDone != nil && !dismissedLooksDone.contains(row.id) }
    }

    /// Every status line. Hidden when everything is fresh.
    var statusNotes: [StatusNote] {
        var notes: [StatusNote] = []
        if isSample { notes.append(StatusNote(text: "Sample data")) }
        return notes + moreNotes + listReadNotes
    }

    /// Fine print about the machinery, at the foot of Everything else.
    var moreNotes: [StatusNote] {
        var notes: [StatusNote] = []
        if hotkeyTaken { notes.append(StatusNote(text: "Option-Space is taken by another app, so click the pill to open it.")) }
        if let status = content.planStatus { notes.append(StatusNote(text: status)) }
        notes += content.intakeStatus.map { StatusNote(text: $0, copies: content.intakeFixCommand) }
        return notes
    }

    /// The list on screen may be old. That's about what he's reading right now, so it stays on the short view, above the field.
    var listReadNotes: [StatusNote] {
        var notes: [StatusNote] = []
        if readFailing, busyRetries > 1 { notes.append(StatusNote(text: "The task list is busy. Trying again.")) }
        if readFailing, busyRetries == 0, let read = tasksLastRead {
            notes.append(StatusNote(text: "Can’t read tasks right now, so this is from \(agePhrase(from: read, to: now)). Trying again."))
        }
        return notes
    }

    var statusLines: [String] { statusNotes.map(\.text) }

    /// Which note has just been copied, so it can say so.
    private(set) var copiedNote: String?

    func copyCommand(of note: StatusNote) {
        guard let command = note.copies else { return }
        copier(command)
        copiedNote = note.text
        announce("Copied \(command)")
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            if self?.copiedNote == note.text { self?.copiedNote = nil }
        }
    }

    var actionableRows: [RowID] {
        var rows: [RowID] = []
        let cards = displayAttention
        if moreOpen, planActions.canReschedule, cards.indices.contains(attentionIndex),
           case .missed(let eventID) = cards[attentionIndex].kind, cards[attentionIndex].canReschedule,
           rescheduleResults[cards[attentionIndex].id] == nil {
            rows.append(.missed(eventID))
        }
        rows += displayToday.filter { $0.phase == nil && !$0.provisional }.map(\.id)
        rows += displayPicks.filter { $0.phase == nil && !$0.pick.isDeadline }.map(\.id)
        if moreOpen {
            // Down the list as it's drawn: his dated tasks, the rest, then what chats and email have suggested.
            rows += displayComingUp.filter { $0.phase == nil && !$0.provisional }.map(\.id)
            rows += displayWhenever.filter { $0.phase == nil && !$0.provisional }.map(\.id)
            rows += displaySuggestions.filter { $0.phase == nil && !$0.suggestion.isQuestion }.map(\.id)
        }
        return rows
    }

    var hint: String {
        if sticky.focus == .note { return hintText(sticky.isPast ? .stickyPast : .sticky) }
        if case .task? = sticky.focus { return hintText(.taskSticky) }
        if captureRejected { return hintText(.rejected) }
        if !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return hintText(draftHint) }
        switch cursor {
        case .today?: return hintText(.cursor(.today), startsInClaude: startsInClaude)
        case .later?: return hintText(.cursor(.later), startsInClaude: startsInClaude)
        case .suggestion?: return hintText(.cursor(.suggestion), startsInClaude: startsInClaude)
        case .pick?: return hintText(.cursor(.pick), startsInClaude: startsInClaude)
        case .missed?: return hintText(.cursor(.missed))
        default: return hintText(.empty)
        }
    }

    /// True while something on screen is waiting on him, which holds off the idle close.
    var hasLiveStrip: Bool {
        ghosts.values.contains { if case .strip = $0.phase { true } else { false } } || !delayed.isEmpty
    }

    var blocksIdleClose: Bool {
        hasLiveStrip || dragging || !resolving.isEmpty || !startNotes.isEmpty
            || !heldCards.isEmpty || !blockResults.isEmpty || !blocking.isEmpty || !confirmStrips.isEmpty
    }

    // MARK: Everything else

    static let moreBlockID = "more"

    // During a theme crossfade both layouts can still report geometry. A late callback from the
    // outgoing row must neither move the new row's hit target nor erase it when the old row leaves.
    @ObservationIgnored private var frameReports: [RowID: [(owner: UUID, frame: CGRect)]] = [:]

    func noteFrame(_ id: RowID, _ frame: CGRect, owner: UUID) {
        FrameProbe.count("w.frame")
        if let index = frameReports[id]?.firstIndex(where: { $0.owner == owner }) {
            frameReports[id]?[index].frame = frame
        } else {
            frameReports[id, default: []].append((owner, frame))
        }
        frames[id] = frameReports[id]?.last?.frame
    }

    func forgetFrame(_ id: RowID, owner: UUID) {
        guard let index = frameReports[id]?.firstIndex(where: { $0.owner == owner }) else { return }
        frameReports[id]?.remove(at: index)
        frames[id] = frameReports[id]?.last?.frame
        if frameReports[id]?.isEmpty == true { frameReports[id] = nil }
    }

    func scrollChanged(_ metrics: ScrollMetrics) {
        scrollOffset = metrics.offset
        if fadeTop != metrics.continuesAbove { fadeTop = metrics.continuesAbove }
        if fadeBottom != metrics.continuesBelow { fadeBottom = metrics.continuesBelow }
    }

    func nextAttention() {
        let count = displayAttention.count
        guard count > 1 else { return }
        withAnimation(Motion.swap) { attentionIndex = (attentionIndex + 1) % count }
    }

    // MARK: Complete and undo (transitions 5 and 6)

    func complete(_ row: TodayRowContent) {
        let id = RowID.today(row.id)
        let index = displayToday.firstIndex { $0.id == id } ?? 0
        let shown = displayToday.first { $0.id == id }
        let card = shown?.card
        complete(row.task, id: id) {
            Ghost(id: id, title: row.task.title, lane: .today, index: index, today: row, phase: .checked, leadWeight: card != nil, undoOffered: true, card: card,
                  nest: shown?.nest ?? RowNest())
        }
    }

    /// A tick on a row outside Today: Coming up, Whenever or Waiting on. The same write and the same Undo. It's an explicit click on that
    /// task's own circle, which is the only thing that ever completes one.
    func complete(_ task: TodoTask, from id: RowID) {
        switch id {
        case .later:
            let index = displayLater.firstIndex { $0.id == id } ?? 0
            let nest = displayLater.first { $0.id == id }?.nest ?? RowNest()
            complete(task, id: id) { Ghost(id: id, title: task.title, lane: .later, index: index, later: task, phase: .checked, undoOffered: true, nest: nest) }
        case .listItem:
            let index = displayWaiting.firstIndex { $0.id == id } ?? 0
            let nest = displayWaiting.first { $0.id == id }?.nest ?? RowNest()
            complete(task, id: id) { Ghost(id: id, title: task.title, lane: .waiting, index: index, later: task, phase: .checked, undoOffered: true, nest: nest) }
        case .today:
            if let row = content.today.first(where: { $0.id == task.id }) { complete(row) }
        default:
            break
        }
    }

    private func complete(_ task: TodoTask, id: RowID, ghost: () -> Ghost) {
        guard ghosts[id] == nil, !flightHolds(id), let service else { return }
        // His own Done is said by the strip; the database echoing it back is not news.
        elsewhere.noteDone(task.id)
        // A line under the row leaving would pull everything below it up under the pointer, on the very click. With the pointer on the
        // list it stays for what's left of its own few seconds.
        if !pointerOnTaskRows { inlineMessages[id] = nil }
        undoLedger.writeStarted(id)
        ghosts[id] = ghost()
        if settings.values.completionSound { soundPlayer("Tink") }
        startCompletionEffect(id, title: task.title)
        // Undo comes in with the check, even with the write still running. It's waited for, so the reversal always runs after it.
        undoRecords[id] = .complete(taskID: task.id, previousStatus: task.status)
        stripOrder.append(id)
        if cursor == id { cursor = nextCursor(after: id) }
        announce(doneOutcome(task.title, subtasks: content.subtaskCounts[task.id]?.open ?? 0))
        let taskID = task.id
        let title = task.title
        sequences[id] = Task { [weak self] in
            var finished = 0
            do {
                // A parent's open subtasks go with it, in the one transaction, and come back with its Undo.
                let completion = try await service.perform { try $0.completeWithSubtasks(taskID: taskID) }
                guard let self else { return }
                // Record completed subtasks and authoritative previousStatus BEFORE checking cancellation,
                // because an in-flight Undo cancels `prior` and then awaits it before reading `completedSubtasks`.
                self.completedSubtasks[taskID] = completion.subtasks.isEmpty ? nil : completion.subtasks
                finished = completion.subtasks.count
                if !Task.isCancelled {
                    self.undoRecords[id] = .complete(taskID: taskID, previousStatus: completion.previousStatus)
                }
                guard !Task.isCancelled else { return }
                self.noteTutorial(.taskCompleted)
                await self.refresh(cause: .own)
                if self.form == .pill { self.confirm(.done(taskID: taskID, title: doneName(title, subtasks: finished)), for: 6) }
            } catch {
                // Nothing was done, so a later completion of this task from elsewhere is still news.
                self?.elsewhere.noteUndo(taskID)
                self?.failSequence(id, error: error)
                return
            }
            guard let self, !Task.isCancelled else { return }
            // The ticked row keeps its line, so this moves nothing. What moves rows is the strip ending, and that's where the pointer is waited for.
            self.showDoneStrip(id, title: title, subtasks: finished)
            await self.runStrip(id, seconds: 6)
        }
    }

    /// The pointer is on a row that has a tick. Ticks happen in every group now, so any of them holds the collapse.
    private var pointerOnTaskRows: Bool {
        guard pointerInside, form == .panel else { return false }
        switch hoveredRow {
        case .today?, .later?, .pick?: return true
        case .listItem(let key)?: return key.hasPrefix("waiting:")
        default: return false
        }
    }

    /// The row a completion's Undo lives on, wherever in the list that task was ticked.
    private func completionRow(_ taskID: Int64) -> RowID? {
        undoRecords.first { if case .complete(taskID, _) = $0.value { true } else { false } }?.key
    }

    /// A row leaving for good closes up, and the strips below it keep their place. One coming back (rowReturns) takes its slot again.
    private func removeGhost(_ id: RowID, rowReturns: Bool = false) {
        guard let gone = ghosts.removeValue(forKey: id), !rowReturns else { return }
        for (key, ghost) in ghosts where ghost.lane == gone.lane && ghost.index > gone.index {
            ghosts[key]?.index -= 1
        }
    }

    private func failSequence(_ id: RowID, error: Error) {
        withAnimation(Motion.swap) { removeGhost(id, rowReturns: true) }
        undoLedger.writeFailed(id)
        undoRecords[id] = nil
        stripOrder.removeAll { $0 == id }
        sequences[id] = nil
        fail(id, error: error)
    }

    private func fail(_ id: RowID, error: Error) {
        fail(id, message: (error as? TodoError).map(Self.message(for:)) ?? "Couldn’t save that change.")
    }

    private func fail(_ id: RowID, message: String) {
        withAnimation(Motion.reflow) { inlineMessages[id] = message }
        // A failure is never left past the fold of an open list.
        failedRow = id
        announce(message)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard let self else { return }
            withAnimation(Motion.reflow) { self.inlineMessages[id] = nil }
        }
        Task { await refresh(cause: .own) }
    }

    static func message(for error: TodoError) -> String {
        switch error {
        case .busy: "Database is busy. Try again in a moment."
        case .duplicateOpenTask: "That task is already open."
        default: error.localizedDescription
        }
    }

    private func showDoneStrip(_ id: RowID, title: String, subtasks: Int = 0) {
        heightDrifts = false
        // A parent that took its subtasks with it says so on a strip of its own, since its row alone can't. Waiting on has no strips.
        let keepsRow = subtasks == 0 || ghosts[id]?.lane == .waiting
        withAnimation(Motion.reflow) { ghosts[id]?.phase = .strip(Strip(text: doneOutcome(title, subtasks: subtasks), token: UUID(), keepsRow: keepsRow)) }
        stripOrder.removeAll { $0 == id }
        stripOrder.append(id)
    }

    /// Strip lifetime, paused while the pointer is on it. Ends by closing the row on reflow.
    private func runStrip(_ id: RowID, seconds: Double) async {
        var remaining = seconds
        stripRemaining[id] = remaining
        while remaining > 0 {
            try? await Task.sleep(for: .milliseconds(100))
            if Task.isCancelled { return }
            if hoveredRow != id || !pointerInside { remaining -= 0.1 }
            stripRemaining[id] = remaining
        }
        // The pill's "Done: title  Undo" outlives the strip by a little, and its Undo must still work.
        while case .done(let taskID, _)? = confirmation, completionRow(taskID) == id {
            try? await Task.sleep(for: .milliseconds(100))
            if Task.isCancelled { return }
        }
        // The row closing is the one thing here that moves its neighbours. They mustn't slide under a click that's on its way, so it
        // waits while the pointer is on any row with a tick, for 2.5 s at most.
        var waited = 0.0
        while waited < 2.5, pointerOnTaskRows {
            try? await Task.sleep(for: .milliseconds(100))
            if Task.isCancelled { return }
            waited += 0.1
        }
        endStrip(id)
    }

    /// Called as the panel closes: a live Done strip carries on in the pill, for its remaining time and at least 4 s.
    func surfaceCollapsed() {
        closedAt = Date()
        noteTutorial(.collapsed)
        let latest = stripOrder.last { if case .complete? = undoRecords[$0] { true } else { false } }
        guard let latest, case .complete(let taskID, _)? = undoRecords[latest], let title = ghosts[latest]?.title else { return }
        confirm(.done(taskID: taskID, title: doneName(title, subtasks: completedSubtasks[taskID]?.count ?? 0)), for: max(4, stripRemaining[latest] ?? 0))
    }

    private func endStrip(_ id: RowID) {
        heightDrifts = false
        withAnimation(Motion.reflow) { removeGhost(id) }
        undoRecords[id] = nil
        sequences[id] = nil
        stripRemaining[id] = nil
        stripOrder.removeAll { $0 == id }
    }

    func undo(_ id: RowID) {
        guard let record = undoRecords[id] else { return }
        // A strike or confetti still in flight would say "done" over a row that no longer is.
        completionBursts[id] = nil
        // A move's write may still be in flight. Its task is waited for, so the reversal always runs after it.
        let prior = sequences[id]
        prior?.cancel()
        sequences[id] = nil
        undoRecords[id] = nil
        stripOrder.removeAll { $0 == id }
        if case .done(let taskID, _)? = confirmation, case .complete(taskID, _) = record { confirmation = nil }
        undoLedger.undoRequested(id)
        removeUndo(id)
        switch record {
        case .complete(let taskID, let previous):
            // Stop saying it now, but the id only becomes eligible again once the reversal has landed: a poll in between can still read
            // the done itself, and that echo isn't news.
            elsewhere.dropHold(taskID)
            withAnimation(Motion.reflow) {
                ghosts[id]?.phase = .checked
                ghosts[id]?.undoOffered = false
            }
            // Wait for any in-flight `completeWithSubtasks` write to finish BEFORE capturing `completedSubtasks[taskID]`,
            // otherwise an early Undo restores only the parent and leaves subtasks permanently marked done.
            runUndoWrite(id, after: prior, landed: { [weak self] in self?.elsewhere.noteUndo(taskID) }, makeWork: { [weak self] in
                let subtasks = self?.completedSubtasks.removeValue(forKey: taskID) ?? []
                return { _ = try $0.undoComplete(taskID: taskID, restoringStatus: previous, subtasks: subtasks) }
            })
        case .movedOut(let taskID):
            runUndoWrite(id, after: prior) { _ = try $0.moveToToday(taskID: taskID) }
        case .keptOut(let taskID):
            runUndoWrite(id, after: prior) { try $0.returnToToday(taskID: taskID) }
        case .movedIn(let taskID, let previous):
            runUndoWrite(id, after: prior) { try $0.moveOutOfToday(taskID: taskID, toSection: previous) }
        case .delayed(let suggestionID):
            delayed[suggestionID] = nil
            withAnimation(Motion.reflow) { removeGhost(id, rowReturns: true) }
            stageCounts(computeCounts(content))
        case .nested(let taskID, let parentID, let previous):
            withAnimation(Motion.contentOut) { _ = nestUndoOffered.remove(taskID) }
            runUndoWrite(id, after: prior) { try $0.undoNest(taskID: taskID, parentID: parentID, previousParentID: previous) }
        case .unnested(let taskID, let parentID):
            withAnimation(Motion.contentOut) { _ = nestUndoOffered.remove(taskID) }
            runUndoWrite(id, after: prior) { try $0.undoUnnest(taskID: taskID, parentID: parentID) }
        }
        announce("Undone")
    }

    /// Test-only: puts a row in a given state of its sequence, with no write behind it.
    func holdForTest(_ ghost: Ghost) { ghosts[ghost.id] = ghost }

    /// Command-Z, and the demo runner. Only ever a task's strip: a deadline's or a calendar change's Undo stays a click, because no key changes those.
    func undoLatestStrip() {
        if let id = stripOrder.last(where: { undoRecords[$0] != nil }) { undo(id) }
    }

    var hasLiveUndo: Bool { stripOrder.contains { undoRecords[$0] != nil } }

    /// Command-Return on a row: the same click as its Start in Claude. An ended block's card has no thread to start.
    func startFromCursor() {
        guard startsInClaude, let cursor else { return }
        switch cursor {
        case .today(let id), .later(let id):
            startInClaude(StartTarget(kind: .task, id: id), from: cursor)
        case .suggestion(let id):
            startInClaude(StartTarget(kind: .suggestion, id: id), from: cursor)
        case .pick(let key):
            if let target = displayPicks.first(where: { $0.id == cursor })?.pick.startTarget ?? StartTarget(key: key) { startInClaude(target, from: cursor) }
        default:
            break
        }
    }

    /// The strip stays while a reversal runs, but it can't be pressed twice.
    private func removeUndo(_ id: RowID) {
        guard case .strip(var strip)? = ghosts[id]?.phase, strip.canUndo else { return }
        strip.canUndo = false
        ghosts[id]?.phase = .strip(strip)
    }

    private func runUndoWrite(_ id: RowID, after prior: Task<Void, Never>?, landed: (@MainActor () -> Void)? = nil,
                              _ work: @escaping @Sendable (TodoDatabase) throws -> Void) {
        runUndoWrite(id, after: prior, landed: landed, makeWork: { work })
    }

    private func runUndoWrite(_ id: RowID, after prior: Task<Void, Never>?, landed: (@MainActor () -> Void)? = nil,
                              makeWork: @escaping @MainActor () -> @Sendable (TodoDatabase) throws -> Void) {
        guard let service else { return }
        Task { [weak self] in
            await prior?.value
            guard let self else { return }
            // The original write failed, so nothing changed and there's nothing to reverse.
            guard self.undoLedger.takeUndo(id) else {
                withAnimation(Motion.reflow) { self.removeGhost(id, rowReturns: true) }
                return
            }
            let work = makeWork()
            do {
                try await service.perform(work)
                landed?()
                await self.refresh(cause: .own)
                withAnimation(Motion.swap) { self.removeGhost(id, rowReturns: true) }
            } catch {
                withAnimation(Motion.reflow) { self.removeGhost(id, rowReturns: true) }
                self.fail(id, error: error)
            }
        }
    }

    private func nextCursor(after id: RowID) -> RowID? {
        let rows = actionableRows
        guard let index = rows.firstIndex(of: id) else { return nil }
        let rest = rows.suffix(from: rows.index(after: index))
        return rest.first ?? (index > 0 ? rows[index - 1] : nil)
    }

    // MARK: Moves (transition 7)

    func moveOutOfToday(_ row: TodayRowContent) {
        let id = RowID.today(row.id)
        guard ghosts[id] == nil, !flightHolds(id), let service else { return }
        if movesWithParent(row.id) { return fail(id, message: Self.movesWithParentMessage) }
        let index = displayToday.firstIndex { $0.id == id } ?? 0
        let taskID = row.id
        let title = row.task.title
        // Back tomorrow if it's still open, because it'll still be due. Saying so beats it seeming to come back on its own.
        let outcome = outcomeLine(row.task.dueHasArrived(now: now) ? "Moved to Later until tomorrow" : "Moved to Later", title)
        let flying = prepareFlight(arrival: .later(taskID), text: title, from: flightSource(id), source: id, isLead: working?.taskID == taskID)
        if cursor == id { cursor = nextCursor(after: id) }
        undoLedger.writeStarted(id)
        afterChipTakesOver(flying) { [self] in
            withAnimation(Motion.reflow) {
                ghosts[id] = Ghost(id: id, title: title, lane: .today, index: index, today: row,
                                   phase: .strip(Strip(text: outcome, token: UUID())))
            }
        }
        // Undo works from the moment the strip shows it, even with the write still in flight.
        undoRecords[id] = row.task.isInTodayByDate ? .keptOut(taskID: taskID) : .movedOut(taskID: taskID)
        stripOrder.append(id)
        announce(outcome)
        sequences[id] = Task { [weak self] in
            do {
                // The row takes its strip first, so the write's refresh never finds it gone with nothing in its place.
                if flying { try? await Task.sleep(for: .milliseconds(25)) }
                try await service.perform { try $0.moveOutOfToday(taskID: taskID) }
                guard let self, !Task.isCancelled else {
                    if flying { self?.abandonFlight(arrival: .later(taskID)) }
                    return
                }
                await self.refresh(cause: .own)
                if flying { await self.launchFlight(arrival: .later(taskID), fallback: self.laterFallback) }
                await self.runStrip(id, seconds: 4)
            } catch {
                if flying { self?.abandonFlight(arrival: .later(taskID)) }
                self?.failSequence(id, error: error)
            }
        }
    }

    func moveLaterToToday(_ task: TodoTask) {
        let id = RowID.later(task.id)
        guard ghosts[id] == nil else { return }
        if movesWithParent(task.id) { return fail(id, message: Self.movesWithParentMessage) }
        let index = displayLater.firstIndex { $0.id == id } ?? 0
        moveIntoToday(id, taskID: task.id, title: task.title, previousSection: task.section) { phase in
            Ghost(id: id, title: task.title, lane: .later, index: index, later: task, phase: phase)
        }
    }

    func addPick(_ pick: PickContent) {
        let id = RowID.pick(pick.id)
        guard !pick.isDeadline, ghosts[id] == nil else { return }
        let index = displayPicks.firstIndex { $0.id == id } ?? 0
        let previous = content.later.first { $0.id == pick.itemID }?.section
        moveIntoToday(id, taskID: pick.itemID, title: pick.title, previousSection: previous) { phase in
            Ghost(id: id, title: pick.title, lane: .pick, index: index, pick: pick, phase: phase)
        }
    }

    /// The source becomes its strip on this tick. The chip takes off once the row is in Today, so it's aimed at where the row really is.
    private func moveIntoToday(_ id: RowID, taskID: Int64, title: String, previousSection: String?, ghost: @escaping (GhostPhase) -> Ghost) {
        guard !flightHolds(id), let service else { return }
        let flying = prepareFlight(arrival: .today(taskID), text: title, from: flightSource(id), source: id)
        if cursor == id { cursor = nextCursor(after: id) }
        undoLedger.writeStarted(id)
        afterChipTakesOver(flying) { [self] in
            withAnimation(Motion.reflow) { ghosts[id] = ghost(.strip(Strip(text: outcomeLine("Moved to Today", title), token: UUID()))) }
        }
        undoRecords[id] = .movedIn(taskID: taskID, previousSection: previousSection)
        stripOrder.append(id)
        announce(outcomeLine("Moved to Today", title))
        sequences[id] = Task { [weak self] in
            do {
                if flying { try? await Task.sleep(for: .milliseconds(25)) }
                _ = try await service.perform { try $0.moveToToday(taskID: taskID) }
                guard let self, !Task.isCancelled else {
                    if flying { self?.abandonFlight(arrival: .today(taskID)) }
                    return
                }
                await self.refresh(cause: .own)
                if flying { await self.launchFlight(arrival: .today(taskID), fallback: .todayEnd) }
                await self.runStrip(id, seconds: 4)
            } catch {
                if flying { self?.abandonFlight(arrival: .today(taskID)) }
                self?.failSequence(id, error: error)
            }
        }
    }

    // MARK: Suggestions (transition 9): the strip holds the write for 4 s and Undo cancels it

    func accept(_ suggestion: Suggestion, toToday: Bool) {
        let id = RowID.suggestion(suggestion.id)
        // It's a question about a task that's already open. Accepting it would only make a twin.
        guard ghosts[id] == nil, !suggestion.isQuestion else { return }
        let index = displaySuggestions.firstIndex { $0.id == id } ?? 0
        let arrival: RowID = toToday ? .today(-suggestion.id) : .later(-suggestion.id)
        let flying = prepareFlight(arrival: arrival, text: suggestion.title, from: flightSource(id), source: id)
        if cursor == id { cursor = nextCursor(after: id) }
        delayed[suggestion.id] = DelayedCommit(suggestion: suggestion, action: .accept(toToday: toToday))
        let destination = toToday ? "Today" : "Later"
        holdDelayed(id: id, suggestion: suggestion, index: index, text: outcomeLine("Added to \(destination)", suggestion.title))
        announce(outcomeLine("Added to \(destination)", suggestion.title))
        if flying {
            Task { [weak self] in
                await self?.launchFlight(arrival: arrival, fallback: toToday ? .todayEnd : (self?.laterFallback ?? .sectionCount(.later)))
            }
        }
    }

    func dismiss(_ suggestion: Suggestion) {
        let id = RowID.suggestion(suggestion.id)
        guard ghosts[id] == nil else { return }
        let index = displaySuggestions.firstIndex { $0.id == id } ?? 0
        if cursor == id { cursor = nextCursor(after: id) }
        delayed[suggestion.id] = DelayedCommit(suggestion: suggestion, action: .dismiss)
        // A question isn't refused, it's cleared away, and that records no answer, so the strip says nothing changed.
        let outcome = suggestion.isQuestion ? clearedOutcome(openTasks: content.questionTasks[suggestion.id]?.count ?? 0) : outcomeLine("Dismissed", suggestion.title)
        holdDelayed(id: id, suggestion: suggestion, index: index, text: outcome)
        announce(outcome)
    }

    private func holdDelayed(id: RowID, suggestion: Suggestion, index: Int, text: String) {
        heightDrifts = false
        withAnimation(Motion.reflow) {
            ghosts[id] = Ghost(id: id, title: suggestion.title, lane: .suggestion, index: index, suggestion: suggestion,
                               phase: .strip(Strip(text: text, token: UUID())))
        }
        undoRecords[id] = .delayed(suggestionID: suggestion.id)
        stripOrder.append(id)
        stageCounts(computeCounts(content))
        sequences[id] = Task { [weak self] in
            guard let self else { return }
            var remaining = 4.0
            while remaining > 0 {
                try? await Task.sleep(for: .milliseconds(100))
                if Task.isCancelled { return }
                if self.hoveredRow != id || !self.pointerInside { remaining -= 0.1 }
            }
            // The countdown is over and the write can't be recalled, so the way back goes first.
            self.undoRecords[id] = nil
            self.stripOrder.removeAll { $0 == id }
            withAnimation(Motion.swap) { self.removeUndo(id) }
            self.committing.insert(suggestion.id)
            await self.commitDelayed(suggestion.id)
            self.committing.remove(suggestion.id)
            self.endStrip(id)
        }
    }

    private func commitDelayed(_ suggestionID: Int64) async {
        guard let commit = delayed[suggestionID], let service else { return }
        do {
            switch commit.action {
            case .accept(let toToday):
                _ = try await service.perform { try $0.accept(suggestionID: suggestionID, toToday: toToday) }
                noteTutorial(.taskAdded(hasDueDate: commit.suggestion.dueDate != nil))
            case .dismiss:
                try await service.perform { try $0.dismiss(suggestionID: suggestionID) }
            }
            delayed[suggestionID] = nil
            await refresh(cause: .own)
        } catch {
            delayed[suggestionID] = nil
            fail(.suggestion(suggestionID), error: error)
        }
    }

    /// applicationWillTerminate, SIGTERM and SIGINT: anything still held under a strip was already chosen, so it commits now.
    /// SIGKILL can't be caught, so a hold of up to 4 s is lost to it.
    func flushDelayed() {
        guard let service else { return }
        let commits = delayed.values.filter { !committing.contains($0.suggestion.id) }
        delayed.removeAll()
        service.performBlocking { database in
            for commit in commits {
                switch commit.action {
                case .accept(let toToday): _ = try? database.accept(suggestionID: commit.suggestion.id, toToday: toToday)
                case .dismiss: try? database.dismiss(suggestionID: commit.suggestion.id)
                }
            }
        }
    }

    func notYet(_ row: TodayRowContent) {
        withAnimation(Motion.reflow) { _ = dismissedLooksDone.insert(row.id) }
    }

    // MARK: Reschedule

    /// Moves a tagged block to the free slot the card already found. The engine re-reads the calendar first, and refuses if it has filled.
    func findNewTime(_ card: AttentionCard) {
        guard let move = card.move, planActions.canReschedule, !rescheduling.contains(card.id) else { return }
        rescheduling.insert(card.id)
        holdCard(card)
        let actions = planActions
        let cardID = card.id
        Task { [weak self] in
            let result = await actions.reschedule(calendarID: move.calendarID, eventID: move.eventID, slot: move.slot)
            guard let self else { return }
            withAnimation(Motion.reflow) {
                switch result {
                case .moved(let start, let end, let changeID):
                    self.rescheduleResults[cardID] = "Now \(self.slotPhrase(start: start, end: end))"
                    self.rescheduleChanges[cardID] = changeID
                case .refused(let reason):
                    self.rescheduleResults[cardID] = reason
                }
            }
            self.announce(self.rescheduleResults[cardID] ?? "")
            await self.refresh(cause: .own)
            // Long enough to read and to undo, and a refusal then offers the button again, against a newer plan.
            try? await Task.sleep(for: .seconds(10))
            withAnimation(Motion.reflow) { self.clearReschedule(cardID) }
        }
    }

    /// Removes a finished task's block. The click is the explicit request for this one event, and Undo puts it back.
    func removeBlock(_ card: AttentionCard) {
        guard let removal = card.removal, planActions.canReschedule, !rescheduling.contains(card.id) else { return }
        rescheduling.insert(card.id)
        holdCard(card)
        let actions = planActions
        let cardID = card.id
        Task { [weak self] in
            let outcome = await actions.removeBlock(calendarID: removal.calendarID, eventID: removal.eventID)
            guard let self else { return }
            withAnimation(Motion.reflow) {
                switch outcome {
                case .success(let changeID):
                    self.rescheduleResults[cardID] = "Block removed"
                    self.rescheduleChanges[cardID] = changeID
                case .failure(let message):
                    self.rescheduleResults[cardID] = message
                }
            }
            self.announce(self.rescheduleResults[cardID] ?? "")
            await self.refresh(cause: .own)
            try? await Task.sleep(for: .seconds(10))
            withAnimation(Motion.reflow) { self.clearReschedule(cardID) }
        }
    }

    /// From the click, not the answer. The engine's write rewrites the plan, and if a poll reads that before the answer arrives, the card would close and reopen.
    private func holdCard(_ card: AttentionCard) {
        if !heldCards.contains(where: { $0.id == card.id }) { heldCards.append(card) }
    }

    private func clearReschedule(_ cardID: String) {
        // Only now: dropped any sooner, the words on their way out would flip back to "Find a new time" as they lift.
        rescheduling.remove(cardID)
        rescheduleResults[cardID] = nil
        rescheduleChanges[cardID] = nil
        heldCards.removeAll { $0.id == cardID }
        if attentionIndex >= max(1, displayAttention.count) { attentionIndex = 0 }
    }

    func undoReschedule(_ card: AttentionCard) {
        guard let changeID = rescheduleChanges[card.id] else { return }
        let actions = planActions
        let cardID = card.id
        rescheduleChanges[cardID] = nil
        Task { [weak self] in
            let outcome = await actions.undoChange(id: changeID)
            guard let self else { return }
            switch outcome {
            case .success:
                withAnimation(Motion.reflow) { self.clearReschedule(cardID) }
                self.announce("Undone")
            case .failure(let message):
                withAnimation(Motion.reflow) { self.rescheduleResults[cardID] = "Couldn’t undo: \(message)" }
                self.announce(message)
            }
            await self.refresh(cause: .own)
        }
    }

    /// "Thu 5 Nov, 3:00 pm to 4:00 pm", or without the day when it's today.
    private func slotPhrase(start: Date, end: Date) -> String {
        "\(clock.moment(start, now: Date())) to \(clock.full(end))"
    }

    // MARK: Block time

    func slotHelp(_ slot: PlanSlot) -> String { "Block \(slotPhrase(start: slot.start, end: slot.end))" }

    /// A click, from a row that has an estimate and a free slot it fits. Nothing else makes one of these.
    func blockTime(taskID: Int64, slot: PlanSlot, from id: RowID) {
        guard planActions.canReschedule, !blocking.contains(id) else { return }
        blocking.insert(id)
        let actions = planActions
        Task { [weak self] in
            let result = await actions.blockTime(taskID: taskID, slot: slot)
            guard let self else { return }
            self.blocking.remove(id)
            let shown: BlockResult = switch result {
            case .moved(let start, let end, let changeID):
                BlockResult(text: "Blocked \(self.slotPhrase(start: start, end: end))", changeID: changeID, token: UUID())
            case .refused(let reason):
                BlockResult(text: reason, isProblem: true, token: UUID())
            }
            withAnimation(Motion.reflow) { self.blockResults[id] = shown }
            self.announce(shown.text)
            await self.refresh(cause: .own)
            try? await Task.sleep(for: .seconds(10))
            guard self.blockResults[id]?.token == shown.token else { return }
            withAnimation(Motion.reflow) { self.blockResults[id] = nil }
        }
    }

    func undoBlock(_ id: RowID) {
        guard let changeID = blockResults[id]?.changeID else { return }
        blockResults[id]?.changeID = nil
        let actions = planActions
        Task { [weak self] in
            let outcome = await actions.undoChange(id: changeID)
            guard let self else { return }
            switch outcome {
            case .success:
                withAnimation(Motion.reflow) { self.blockResults[id] = nil }
                self.announce("Undone")
            case .failure(let message):
                withAnimation(Motion.reflow) { self.blockResults[id] = BlockResult(text: "Couldn’t undo: \(message)", isProblem: true, token: UUID()) }
                self.announce(message)
            }
            await self.refresh(cause: .own)
        }
    }

    // MARK: To confirm

    /// One word on a click. The row takes its strip at once, and Undo arrives with the engine's answer.
    func confirmDeadline(_ row: ConfirmRow, status: String, word: String) {
        guard confirmStrips[row.id] == nil else { return }
        let actions = planActions
        let rowID = RowID.listItem("confirm:\(row.id)")
        let strip = Strip(text: outcomeLine(word, row.title), token: UUID(), canUndo: false)
        inlineMessages[rowID] = nil
        let index = displayToConfirm.firstIndex { $0.id == row.id } ?? 0
        withAnimation(Motion.reflow) { confirmStrips[row.id] = ToConfirmDisplay(row: row, strip: strip, index: index) }
        stageCounts(computeCounts(content))
        announce(strip.text)
        Task { [weak self] in
            let outcome = await actions.updateDeadline(id: row.deadlineID, status: status)
            guard let self else { return }
            switch outcome {
            case .failure(let message):
                withAnimation(Motion.reflow) { self.confirmStrips[row.id] = nil }
                self.fail(rowID, message: message)
                self.stageCounts(self.computeCounts(self.content))
            case .success(let changeID):
                self.confirmChanges[row.id] = changeID
                withAnimation(Motion.swap) { self.confirmStrips[row.id]?.strip?.canUndo = true }
                await self.refresh(cause: .own)
                try? await Task.sleep(for: .seconds(6))
                guard self.confirmStrips[row.id]?.strip?.token == strip.token else { return }
                self.confirmChanges[row.id] = nil
                self.heightDrifts = false
                withAnimation(Motion.reflow) { self.confirmStrips[row.id] = nil }
                self.stageCounts(self.computeCounts(self.content))
            }
        }
    }

    func undoConfirm(_ row: ConfirmRow) {
        guard let changeID = confirmChanges.removeValue(forKey: row.id) else { return }
        let actions = planActions
        let rowID = RowID.listItem("confirm:\(row.id)")
        withAnimation(Motion.swap) { confirmStrips[row.id]?.strip?.canUndo = false }
        Task { [weak self] in
            let outcome = await actions.undoChange(id: changeID)
            guard let self else { return }
            if case .failure(let message) = outcome { self.fail(rowID, message: "Couldn’t undo: \(message)") } else { self.announce("Undone") }
            await self.refresh(cause: .own)
            self.heightDrifts = false
            withAnimation(Motion.reflow) { self.confirmStrips[row.id] = nil }
            self.stageCounts(self.computeCounts(self.content))
        }
    }

    // MARK: Engine refresh

    /// Panel open and wake are when fresh times matter. A touched file, at most every 20 s, so this costs nothing at rest.
    func requestEngineRefresh() {
        guard let flag = refreshFlag else { return }
        let date = Date()
        guard EngineRefreshFlag.shouldTouch(now: date, last: lastRefreshTouch) else { return }
        lastRefreshTouch = date
        DispatchQueue.global(qos: .utility).async { flag.touch(now: date) }
    }

    // MARK: Approvals

    /// Only a click reaches this. The engine runs the request once, and refuses it if the item changed after it was asked.
    func resolve(_ card: ConfirmationCard, approve: Bool) {
        guard !resolving.contains(card.id) else { return }
        let actions = planActions
        let cardID = card.id
        withAnimation(Motion.swap) {
            _ = resolving.insert(cardID)
            confirmationErrors[cardID] = nil
        }
        Task { [weak self] in
            let outcome = await actions.resolveConfirmation(id: cardID, approve: approve)
            guard let self else { return }
            withAnimation(Motion.swap) {
                _ = self.resolving.remove(cardID)
                if case .failure(let message) = outcome { self.confirmationErrors[cardID] = message }
            }
            switch outcome {
            case .success(let word): self.announce(word)
            case .failure(let message): self.announce(message)
            }
            await self.refresh(cause: .own)
        }
    }

    // MARK: Start in Claude

    func startInClaude(_ target: StartTarget, from id: RowID) {
        guard startsInClaude, !starting.contains(target) else { return }
        starting.insert(target)
        let actions = planActions
        Task { [weak self] in
            let outcome = await actions.startBrief(target)
            guard let self else { return }
            self.starting.remove(target)
            switch outcome {
            case .failure(let message):
                self.showStartNote(id, StartNote(text: "Couldn’t start: \(message)", isProblem: true, token: UUID()))
            case .success(let plan):
                await self.open(plan, from: id)
            }
        }
    }

    /// The link fills a new thread and sends nothing. If it can't open, Terminal takes over, and the row says so.
    private func open(_ plan: StartPlan, from id: RowID) async {
        if await opener(plan.url) {
            let folder = plan.folder == nil ? "" : " Trust the folder if it asks."
            showStartNote(id, StartNote(text: "Opened in Claude, not sent yet. Press Return there.\(folder)", terminalScript: plan.terminalScript, token: UUID()))
            confirm(.note("Opened in Claude. Press Return there."), for: 6)
            return
        }
        await openTerminal(plan.terminalScript, from: id, because: "Claude wouldn’t open the link, so this")
    }

    func openTerminal(_ script: URL, from id: RowID, because: String = "This") async {
        if await opener(script) {
            showStartNote(id, StartNote(text: "\(because) opened in Terminal. Press Return there.", isProblem: because != "This", token: UUID()))
            confirm(.note("Opened in Terminal. Press Return there."), for: 6)
        } else {
            showStartNote(id, StartNote(text: "Claude and Terminal both failed to open. The brief is at \(script.deletingPathExtension().path).md", isProblem: true, token: UUID()))
        }
    }

    private func showStartNote(_ id: RowID, _ note: StartNote) {
        withAnimation(Motion.reflow) { startNotes[id] = note }
        announce(note.text)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(note.isProblem ? 15 : 10))
            guard let self, self.startNotes[id]?.token == note.token else { return }
            withAnimation(Motion.reflow) { self.startNotes[id] = nil }
        }
    }

    /// The panel's own window stays out of the way: the opened app takes focus only because the owner clicked.
    nonisolated static func openWithWorkspace(_ url: URL) async -> Bool {
        guard NSWorkspace.shared.urlForApplication(toOpen: url) != nil else { return false }
        return await withCheckedContinuation { continuation in
            NSWorkspace.shared.open(url, configuration: NSWorkspace.OpenConfiguration()) { _, error in
                continuation.resume(returning: error == nil)
            }
        }
    }

    // MARK: Capture (transition 8)

    func captureEdited() {
        if captureRejected || captureMessage != nil {
            withAnimation(Motion.reflow) {
                captureRejected = false
                captureMessage = nil
            }
        }
    }

    // MARK: Capture's date

    /// What the field's text means, unless he's asked to keep this exact text as typed.
    var parsedDraft: ParsedDue {
        if draft == keptDraft { return ParsedDue(title: draft) }
        if let smart = smartReading, smart.text == draft { return smart.parsed }
        return parseDueText(draft, now: now)
    }

    /// The title the model gave, when it differs from what the plain parser would save.
    var draftSmartTitle: String? {
        guard draft != keptDraft, let smart = smartReading, smart.text == draft else { return nil }
        return smart.parsed.title == parseDueText(draft, now: now).title ? nil : smart.parsed.title
    }

    private func scheduleSmartRead() {
        smartReadTask?.cancel()
        let text = draft
        guard let reader = captureReader, text.trimmingCharacters(in: .whitespacesAndNewlines).count >= 2 else { return }
        smartReadTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let now = self?.now else { return }
            guard let reading = try? await reader.read(text, now: now), !Task.isCancelled else { return }
            guard let self, self.draft == text else { return }
            self.smartReading = (text, resolveSmartCapture(reading, raw: text, now: now))
        }
    }

    /// True when the words hold a date he's chosen not to use, so the line under the field can offer it back.
    var draftDateIsKeptOff: Bool {
        draft == keptDraft && parseDueText(draft, now: now).dueDate != nil
    }

    /// The line under the field: what it understood, before anything is saved.
    var draftDueLine: String? {
        let parsed = parsedDraft
        let due = dueAndRepeatLabel(date: parsed.dueDate, time: parsed.dueTime, recurring: parsed.recurring, now: now, clock: clock, firstOnly: true)
        guard let title = draftSmartTitle else { return due }
        return due.map { "\(title) \u{00B7} \($0)" } ?? title
    }

    func keepDraftAsTyped() { keptDraft = draft }
    func useDraftDate() { keptDraft = nil }

    /// Where Return puts it: Today, unless it's due on a later date.
    var returnGoesToToday: Bool { (dueDays(parsedDraft.dueDate, now: now) ?? 0) <= 0 }

    private var draftHint: HintContext {
        let days = dueDays(parsedDraft.dueDate, now: now)
        if let days, days > 0 { return .textDueLater }
        return .text
    }

    /// Return adds to Today; a task due on a later date goes to Later. Command-Return only ever adds to Today. The keyboard goes back at once, and the field only clears on success.
    func submitFromReturn() {
        // A read still running for these exact words: wait for it (up to 2.5s) so the tidied title is what's saved, and shown first.
        guard let pending = smartReadTask, draft != keptDraft, smartReading?.text != draft, !captureBusy else {
            submitCapture(toToday: returnGoesToToday, fromReturn: true)
            return
        }
        let text = draft
        captureBusy = true
        Task { [weak self] in
            let timeout = Task { try? await Task.sleep(for: .seconds(2.5)); pending.cancel() }
            await pending.value
            timeout.cancel()
            guard let self else { return }
            self.captureBusy = false
            guard self.draft == text else { return }
            self.submitCapture(toToday: self.returnGoesToToday, fromReturn: true)
        }
    }

    /// Add to Later means Later, even for a task already due. Return doesn't ask for that, so a task due now still shows in Today by its date.
    func submitCapture(toToday: Bool, fromReturn: Bool = false) {
        let parsed = parsedDraft
        let title = parsed.title
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !captureBusy, let service else { return }
        let days = dueDays(parsed.dueDate, now: now)
        let isDue = (days ?? 1) <= 0
        let keepOut = !toToday && !fromReturn && isDue
        let landsInToday = toToday || (isDue && !keepOut)
        // The confirmation names the date of anything that isn't going in Today.
        let destination = (landsInToday ? "Today" : "Later" + (dueLabel(date: parsed.dueDate, time: parsed.dueTime, now: now, clock: clock).map { ", \($0.lowercasedFirst)" } ?? ""))
            + (parsed.repeatWords.map { ". \($0)" } ?? "")
        captureBusy = true
        releaseKeyboard?()
        Task { [weak self] in
            do {
                let taskID = try await service.perform {
                    try $0.addTask(title: title, toToday: toToday, dueDate: parsed.dueDate, dueTime: parsed.dueTime, keepOutOfToday: keepOut,
                                   recurring: parsed.recurring)
                }
                guard let self else { return }
                self.noteTutorialAdd(taskID: taskID, hasDueDate: parsed.dueDate != nil)
                self.captureBusy = false
                self.draft = ""
                self.keptDraft = nil
                self.clearField?()
                self.captureMessage = nil
                self.captureRejected = false
                let arrival: RowID = landsInToday ? .today(taskID) : .later(taskID)
                let flying = self.prepareFlight(arrival: arrival, text: title, from: self.captureSourceFrame)
                self.captureFlying = flying
                await self.refresh(cause: .own)
                self.announce("Added to \(destination)")
                if flying {
                    await self.launchFlight(arrival: arrival, fallback: landsInToday ? .todayEnd : self.laterFallback)
                    // The chip lands and the count ticks while there's still a panel to see it in.
                    try? await Task.sleep(for: .seconds(Flight.duration + 0.10))
                }
                self.captureFlying = false
                // The line is set before the close starts, so the next task's title never shows on the way down.
                self.confirm(.added(to: destination), for: 2)
                // The tutorial's next step is in the panel, so it stays open for it.
                if self.tutorial.step == nil { self.requestClose?() }
            } catch {
                guard let self else { return }
                self.captureBusy = false
                self.nudgeField()
                let message = (error as? TodoError).map(Self.message(for:)) ?? "Couldn\u{2019}t save that change."
                withAnimation(Motion.reflow) {
                    self.captureMessage = message
                    self.captureRejected = true
                }
                self.announce(message)
            }
        }
    }

    // MARK: Sticky note

    /// Shift-Return: the field's line goes on the sticky as typed (no date read, nothing written to the database), and the field clears
    /// for the next line. The keyboard stays in the field.
    func submitToSticky() {
        let line = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty, !captureBusy else { return }
        sticky.append(line)
        draft = ""
        keptDraft = nil
        clearField?()
        captureEdited()
        announce("Put on the sticky note")
    }

    /// Make task: an explicit click (or Command-Return on the caret's line). The line goes through the capture field's own parser and
    /// write, exactly as if he had typed it and pressed Return, and only once that add has worked does the line come off the note.
    func makeTask(fromStickyLine index: Int) {
        let lines = sticky.lines
        guard sticky.shownDay == nil, lines.indices.contains(index), !sticky.making, let service else { return }
        let line = lines[index]
        guard StickyLines.looksLikeTask(line, now: now) else { return }
        let parsed = parseDueText(StickyLines.strippingMarker(line), now: now)
        let toToday = (dueDays(parsed.dueDate, now: now) ?? 0) <= 0
        let destination = toToday ? "Today" : "Later" + (dueLabel(date: parsed.dueDate, time: parsed.dueTime, now: now, clock: clock).map { ", \($0.lowercasedFirst)" } ?? "")
        sticky.making = true
        Task { [weak self] in
            do {
                _ = try await service.perform {
                    try $0.addTask(title: parsed.title, toToday: toToday, dueDate: parsed.dueDate, dueTime: parsed.dueTime, recurring: parsed.recurring)
                }
                guard let self else { return }
                self.sticky.making = false
                self.sticky.remove(line, near: index)
                self.sticky.say("Added to \(destination): \(parsed.title)")
                await self.refresh(cause: .own)
                self.announce("Added to \(destination)")
            } catch {
                guard let self else { return }
                self.sticky.making = false
                let message = (error as? TodoError).map(Self.message(for:)) ?? "Couldn\u{2019}t save that change."
                self.sticky.say(message, problem: true)
                self.announce(message)
            }
        }
    }

    /// What Make task will do with a line, for its tooltip.
    func makeTaskHelp(_ line: String) -> String {
        // The minute clock, as rows read: the sticky's views never re-render on the second.
        let parsed = parseDueText(StickyLines.strippingMarker(line), now: rowNow)
        let toToday = (dueDays(parsed.dueDate, now: rowNow) ?? 0) <= 0
        let when = dueAndRepeatLabel(date: parsed.dueDate, time: parsed.dueTime, recurring: parsed.recurring, now: rowNow, clock: clock, firstOnly: true)
        return "Adds \u{201C}\(parsed.title)\u{201D} to \(toToday ? "Today" : "Later")" + (when.map { ", \($0.lowercasedFirst)" } ?? "") + ". The line comes off the sticky."
    }

    /// The working card's own sticky: a commit he has just made, or the newest stored one.
    func taskSticky(_ taskID: Int64) -> String? {
        if let pending = sticky.pendingTask[taskID] { return pending.isEmpty ? nil : pending }
        return snapshot.taskStickies[taskID]
    }

    /// Opens the card's sticky for typing. Nothing is written until he commits.
    func beginTaskSticky(_ taskID: Int64) {
        sticky.editingTask = taskID
    }

    /// Return or focus leaving: one `task_logs` row (action 'sticky'), and nothing at all when the words haven't changed. Empty clears it.
    func commitTaskSticky(_ taskID: Int64, _ words: String) {
        let clean = TaskSticky.clean(words)
        if sticky.editingTask == taskID { sticky.editingTask = nil }
        guard clean != (taskSticky(taskID) ?? ""), let service else { return }
        sticky.pendingTask[taskID] = clean
        Task { [weak self] in
            do {
                try await service.perform { try $0.setTaskSticky(taskID: taskID, note: clean) }
                guard let self else { return }
                await self.refresh(cause: .own)
                if self.sticky.pendingTask[taskID] == clean { self.sticky.pendingTask[taskID] = nil }
            } catch {
                guard let self else { return }
                self.sticky.pendingTask[taskID] = nil
                self.fail(.today(taskID), message: (error as? TodoError).map(Self.message(for:)) ?? "Couldn\u{2019}t save that note.")
            }
        }
    }

    /// The card's quiet way in: "Note" among its hover buttons, only while it has no sticky and isn't already open.
    func taskStickyButton(_ taskID: Int64, title: String) -> RowButton? {
        guard taskSticky(taskID) == nil, sticky.editingTask != taskID else { return nil }
        return RowButton(title: "Note", label: "Add a note: \(title)", help: "A note for where you left off. Only saved when you press Return.") { [weak self] in
            self?.beginTaskSticky(taskID)
        }
    }

    private var captureSourceFrame: CGRect {
        // The field's own frame when the theme moves it (step 5); the bottom field's words sit where they always have.
        if let field = captureFieldFrame, captureAtTop || Theme.active.structure.captureForm == .promptLine {
            return CGRect(x: field.minX, y: field.midY - 9.5, width: 240, height: 19)
        }
        return CGRect(x: 22, y: rideY + 18, width: 240, height: 19)
    }

    private func nudgeField() {
        withAnimation(Motion.press) { captureNudged = true }
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard let self else { return }
            withAnimation(Motion.count) { self.captureNudged = false }
        }
    }

    // MARK: Flights

    /// Where a row's words sit. Rows report their full frame, and every row's title starts in the same column, beside its tick.
    private func flightSource(_ id: RowID) -> CGRect? {
        if case .today(let task) = id, let title = frames[.todayTitle(task)] { return clampedToList(title) }
        return frames[id].map { clampedToList(titleRect(in: $0)) }
    }

    private func titleRect(in row: CGRect) -> CGRect {
        CGRect(x: row.minX + StageGeometry.rowTextLeading, y: row.minY + StageGeometry.rowTitleInset,
               width: row.width - StageGeometry.rowTextLeading - StageGeometry.rowTextTrailing, height: TextMeasure.bodyLineStep)
    }

    /// A row scrolled out of view flies from, or lands on, the panel's visible edge.
    private func clampedToList(_ rect: CGRect) -> CGRect {
        var clamped = rect
        let top = (captureAtTop ? listTopY : panelTopY) + 4
        let bottom = max(top, (captureAtTop ? listBottomY : rideY) - rect.height - 4)
        clamped.origin.y = min(bottom, max(top, rect.minY))
        return clamped
    }

    /// Where a chip's first word lands: on the arriving row's own title. On a label that's the number, not the words beside it.
    private func flightDestination(_ id: RowID) -> CGRect? {
        switch id {
        case .sectionCount: return frames[id]
        case .todayEnd: return frames[id].map { CGRect(x: $0.minX + StageGeometry.rowTextLeading, y: $0.minY + StageGeometry.rowTitleInset, width: 200, height: TextMeasure.bodyLineStep) }
        case .today(let task): return frames[.todayTitle(task)] ?? frames[id].map(titleRect)
        case .later: return frames[id].map(titleRect)
        default: return frames[id]
        }
    }

    /// Where a chip bound for Later lands when its row isn't on show. With the list closed that's the count on the Everything else row.
    /// With it open there's no such number, and the arriving row is the place.
    private var laterFallback: RowID { .sectionCount(.later) }

    /// A chip takes the source's words the moment the row gives them up, so there's one copy throughout, and lands on the arriving row
    /// wherever that is, with the list open or closed. The counts wait for the chip, and the arriving row holds quiet instead of leaving a hole.
    private func prepareFlight(arrival: RowID, text: String, from: CGRect?, source: RowID? = nil, isLead: Bool = false) -> Bool {
        guard !Motion.reduce, form == .panel, let from else { return false }
        arrivals.insert(arrival)
        launching += 1
        if flights.count >= 2 { flights.removeFirst() }
        // The chip carries the row's own line, exactly as the row drew it. Words from the field are cut the same way.
        let shown = source.flatMap { rowLines[$0] } ?? TextMeasure.fitLine(text, width: Flight.maxWidth, weight: isLead ? .medium : .regular)
        flights.append(Flight(text: shown, source: source, arrival: arrival, isLead: isLead, from: from))
        return true
    }

    /// One frame for the row to have hidden under its chip, so a fade-out can't show the same words twice. With no chip it happens at once.
    private func afterChipTakesOver(_ flying: Bool, _ change: @escaping @MainActor () -> Void) {
        guard flying else {
            change()
            return
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(17))
            change()
        }
    }

    private func abandonFlight(arrival: RowID) {
        launching -= 1
        arrivals.remove(arrival)
        flights.removeAll { $0.arrival == arrival }
        applyPendingCounts()
    }

    /// Takes off once the destination's real place is known: the arriving row's own title, from its final layout, or the fallback when
    /// it isn't on show. The row may need a layout pass to report, so this waits a moment for it.
    private func launchFlight(arrival: RowID, fallback: RowID) async {
        var expects = false
        switch arrival {
        case .today: expects = true
        // With the list open the row is there to land on. Closed, only the count is.
        case .later: expects = moreOpen
        default: break
        }
        var waited = 0
        while expects, flightDestination(arrival) == nil, waited < 10, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(8))
            waited += 1
        }
        launching -= 1
        // An Undo got in first, so there's no trip to show.
        guard !Task.isCancelled, let target = flightDestination(arrival) ?? flightDestination(fallback),
              let index = flights.firstIndex(where: { $0.arrival == arrival }), form == .panel else {
            arrivals.remove(arrival)
            flights.removeAll { $0.arrival == arrival }
            applyPendingCounts()
            return
        }
        flights[index].to = clampedToList(target)
        let id = flights[index].id
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(Flight.landsAfter))
            guard let self else { return }
            if let index = self.flights.firstIndex(where: { $0.id == id }) { self.flights[index].source = nil }
            try? await Task.sleep(for: .seconds(Flight.arrivalShows - Flight.landsAfter))
            self.arrivals.remove(arrival)
            try? await Task.sleep(for: .seconds(Flight.duration - Flight.arrivalShows))
            self.flights.removeAll { $0.id == id }
            self.applyPendingCounts()
        }
    }

    private func applyPendingCounts() {
        guard flights.isEmpty, launching == 0, let counts = pendingCounts else { return }
        pendingCounts = nil
        applyCounts(counts)
    }

    /// True while this row's words are in the air. Its strip comes up when they've gone.
    func flightHolds(_ id: RowID) -> Bool { flights.contains { $0.source == id } }

    // MARK: First-run tutorial

    /// Where the four-step tutorial is. Kept in the panel's settings store, never the database.
    private(set) var tutorial: TutorialState = .notStarted
    /// The task added in its first step, whose circle the second step points at.
    @ObservationIgnored private var tutorialAddedTask: Int64?

    var tutorialStep: TutorialStep? { tutorial.step }

    /// One of his own actions, from the code path that did it.
    func noteTutorial(_ event: TutorialEvent) {
        let before = tutorial
        setTutorial(tutorial.handle(event))
        // The last step done: the pill says so once, the way it says "Done: X".
        if before == .running(.hide), tutorial == .over, event == .collapsed { confirm(.note("You\u{2019}re all set"), for: 4) }
    }

    private func noteTutorialAdd(taskID: Int64, hasDueDate: Bool) {
        if tutorial.step == .add { tutorialAddedTask = taskID }
        noteTutorial(.taskAdded(hasDueDate: hasDueDate))
    }

    func skipTutorial() { noteTutorial(.skipped) }

    /// It starts only on the first read after launch, and only on a database that has never had a task.
    private func settleTutorial(_ loaded: PanelSnapshot, launched: Bool) {
        var next = launched ? tutorial.launched(brandNew: loaded.isBrandNew) : tutorial
        next = next.settled(openTasks: loaded.openTaskIDs.count)
        setTutorial(next)
        // "Click its circle" has to point at a circle he can see. A first task with a later date lands in Everything else, so that opens.
        if tutorial.step == .tick, tutorialTickTarget == nil, !moreOpen { setMore(open: true) }
        if launched, tutorial.step == .add {
            let open = onTutorialFirstStepAtLaunch
            onTutorialFirstStepAtLaunch = nil
            open?()
        }
    }

    /// Opens the panel for the tutorial's first step. Called at most once, from the first read after launch.
    @ObservationIgnored var onTutorialFirstStepAtLaunch: (() -> Void)?

    private func setTutorial(_ new: TutorialState) {
        guard new != tutorial else { return }
        withAnimation(Motion.swap) { tutorial = new }
        if let stored = new.stored { preferences?.set(stored, forKey: TutorialState.preferenceKey) }
        if let step = new.step { announce(step.instruction(tickNoun: Theme.active.shape.tick.noun)) }
    }

    /// The circle the second step points at: the task he just added if it's on show, or else the first in Today.
    var tutorialTickTarget: RowID? {
        guard tutorial.step == .tick else { return nil }
        if let added = tutorialAddedTask {
            if displayToday.contains(where: { $0.id == .today(added) && $0.row != nil }) { return .today(added) }
            if moreOpen, displayLater.contains(where: { $0.id == .later(added) }) { return .later(added) }
        }
        return displayToday.first { $0.row != nil }?.id ?? (moreOpen ? displayLater.first?.id : nil)
    }

    func tutorialForSnapshot(_ state: TutorialState) { tutorial = state }

    // MARK: Confirmation

    func confirm(_ value: PillConfirmation, for seconds: Double) {
        confirmationTimer?.cancel()
        confirmation = value
        pillCause = .click
        if case .done(let taskID, _) = value { elsewhere.noteDone(taskID) }
        // A close may start on this same tick, so the line has to be in place before it does.
        if form == .panel { syncPill() }
        announceIfNeeded(value)
        confirmationTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled, self?.confirmation == value { self?.confirmation = nil }
        }
    }

    private func announceIfNeeded(_ value: PillConfirmation) {}

    func undoFromPill() {
        guard case .done(let taskID, _)? = confirmation, let row = completionRow(taskID) else { return }
        undo(row)
    }

    // MARK: Links and announcements

    func open(_ url: URL) {
        guard url.scheme?.lowercased() == "https" else { return }
        NSWorkspace.shared.open(url)
    }

    func announce(_ text: String) {
        AccessibilityNotification.Announcement(text).post()
    }
}
