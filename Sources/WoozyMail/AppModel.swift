// The app's state on the main actor: consumes the service's snapshots, holds navigation, selection, the open pane and the command bar, and exposes every intent the views and keys call. Only sendReply sends and only markTaskDone completes a task.
import AppKit
import Foundation
import Network
import Observation
import WoozyMailCalendar
import WoozyMailCore
import WoozyMailGmail
import WoozyMailLocal

@MainActor
@Observable
final class AppModel {
    enum Screen: Equatable {
        case inbox
        case email(String)
    }

    enum Pane: Equatable {
        case none
        case task
        case draft
    }

    /// The Make task strip, prefilled from the brief.
    struct TaskForm: Equatable {
        var title: String
        /// Nil is "None".
        var project: String?
        var priority: TaskPriority
        /// Only ever the brief's own deadline. Shown as a fact, never edited into a date the email didn't give.
        var deadline: BriefDeadline?
        /// The service's projects plus the brief's suggestion. "None" is drawn by the view.
        var projectOptions: [String]
        /// Opened by Change on the quick-task toast: Add takes the task already made out of Woozy Todo as it adds this one.
        var replaces = false
    }

    /// The Draft reply pane.
    struct DraftState: Equatable {
        var text = ""
        var line = ""
        /// The direction chip last picked, or nil for a typed line.
        var direction: String?
        var writing = false
        var sending = false
        var error: String?
        /// Reply all (the default, as Gmail does), or just the sender.
        var replyAll = true
        /// Files from this Mac to send with the reply.
        var files: [ComposeFile] = []
        /// Send was clicked on words that mention a file while none is attached: the pane asks before sending.
        var missingAttachment = false
        /// Set by Send anyway for the one send it starts.
        var sendAnyway = false
        /// The words of a reply left earlier and brought back, so the pane can say so until they are changed.
        var kept: String?
        /// The words in the blank the reply in the box was written from, once it is written. While the blank still says them,
        /// Return there writes nothing again, so a reply edited since is never thrown away by a second Return.
        var writtenFrom: String?
        /// The reply as Claude last wrote it, to tell it from words the user typed or changed.
        var written: String?
        /// The change being made to the reply in the box ("shorter"), while the model works on it. The words stay on show.
        var adjusting: String?
        /// What is typed in "Change it" under the box.
        var adjustLine = ""
        /// The newest incoming message when this reply was started. Send holds back once if someone has written since.
        var answering: String?
        /// A reply left earlier is back in the box, and someone wrote on the thread after it was left.
        var newerSince = false
        /// The last send gave no clear answer, so the email may have gone. Send is off until Send anyway.
        var maySent = false
    }

    /// A reply written ahead for an email that needs him, so it is there to read when the email is opened. Never sent.
    struct Predraft: Equatable {
        var text: String
        /// The words in the pane's blank that it was written from, and the chip when it came from one.
        var line: String
        var chip: String?
        /// The newest incoming message it answers. A newer one makes it stale.
        var messageID: String
        /// What the calendar said about the time the email names, in words for the user. Nil when the email names none.
        var calendar: String?
    }

    /// A reply typed and then left: its words, who it was going to, and its files.
    struct ParkedDraft: Equatable {
        var text: String
        var replyAll: Bool
        var files: [ComposeFile]
        /// The newest incoming message when it was written. A newer one since means it answers something older.
        var answering: String? = nil
        /// A send of it gave no clear answer, so it may already have gone.
        var maySent = false
    }

    /// The reply in the pane, as it is kept when the pane closes or the app quits.
    var draftAsParked: ParkedDraft {
        ParkedDraft(text: draft.text, replyAll: draft.replyAll, files: draft.files, answering: draft.answering, maySent: draft.maySent)
    }

    /// One note at the bottom of the sheet. One with an action (Undo) stays until its own time is up, whatever comes after it.
    struct Toast: Equatable, Identifiable {
        var id: Int
        var text: String
        /// A button's word beside the text, e.g. "Undo". A toast with one can be clicked.
        var action: String?
        /// How long it shows, for the countdown ring of a held send.
        var duration: Duration
        /// True for a held send: a small ring counts down to when it goes.
        var countdown = false
        /// A second button's word before the first, e.g. "Change" beside "Undo".
        var extra: String?
        /// True when its button offers something new ("Remind me") rather than taking something back: Cmd-Z leaves it alone.
        var offer = false
    }
    /// Every toast still showing, oldest first. At most one quiet toast at a time: a new one takes the old one's place, while
    /// toasts with an action keep theirs. The newest two are drawn.
    private(set) var toasts: [Toast] = []
    /// What each toast's button does, by toast. Dropped with its toast, so a late click or Cmd-Z can never undo something older.
    @ObservationIgnored private var toastRuns: [Int: () -> Void] = [:]
    @ObservationIgnored private var toastExtraRuns: [Int: () -> Void] = [:]

    /// A toast's second button (Change): runs it once and takes the toast down.
    func runToastExtra(_ id: Int) {
        guard let run = toastExtraRuns[id] else { return }
        dropToast(id)
        run()
    }
    /// The newest toast.
    var toast: Toast? { toasts.last }
    /// The two drawn at the bottom of the sheet, newest first.
    var shownToasts: [Toast] { Array(toasts.suffix(2).reversed()) }
    /// True while a toast offers something Cmd-Z can run.
    var canRunToast: Bool { toasts.contains { $0.action != nil && !$0.offer && toastRuns[$0.id] != nil } }

    /// Cmd-Z, or a toast's own button with `id`: runs that toast's action, else the newest one's, once.
    func runToastAction(_ id: Int? = nil) {
        guard let target = id.flatMap({ id in toasts.first { $0.id == id } }) ?? toasts.last(where: { $0.action != nil && !$0.offer && toastRuns[$0.id] != nil }),
              let run = toastRuns[target.id] else { return }
        dropToast(target.id)
        run()
    }

    /// Takes a toast down early, as when what it offers to undo has already gone through.
    func dropToast(_ id: Int?) {
        guard let id else { return }
        toasts.removeAll { $0.id == id }
        toastRuns[id] = nil
        toastExtraRuns[id] = nil
    }

    enum CommandAction: Equatable {
        case makeTask, draftReply, archive, back, refresh
        case filterUnread, filterAll, toggleBulk, archiveBulk, newEmail
        case open(String)
        case star, unread, forward, handled
        case openLabelPicker, filterLabel(String)
        case snooze(Date, String)
        case searchAll(String)
        case filter(ListFilter)
        case newEvent, today, stepPeriod(Int), span(CalendarSpan), toggleCalendar(String), refreshCalendar
        /// A new event's form filled in from the typed words (AppModel+QuickAdd.swift).
        case quickAdd(String)
        case showMail, showCalendar, goTo(Date), openEvent(String), keys, resumeReply(String)
        case showHome
        case showTasks, openProject(Int)
        /// The open project's flow runs this way.
        case treeDirection(FlowAxis)
        case theme(String)
        case accentColour
        case restartFTUE
        case shareFreeTimes(FreeTimes.RangeChoice)
        case useSnippet(String)
        case applyCalendarSet(String)
        case showAllCalendars
        case setSecondTimeZone(SecondTimeZone)

        /// True for what acts on the calendar, so running it from the mail side brings the calendar forward first.
        var isCalendar: Bool {
            switch self {
            case .newEvent, .quickAdd, .today, .stepPeriod, .span, .toggleCalendar, .refreshCalendar, .showCalendar, .goTo, .openEvent,
                 .applyCalendarSet, .showAllCalendars, .setSecondTimeZone: true
            default: false
            }
        }

        /// True for what acts on the Tasks screen, which comes forward first.
        var isTasks: Bool {
            switch self {
            case .showTasks, .openProject, .treeDirection: true
            default: false
            }
        }
    }

    struct CommandItem: Identifiable, Equatable {
        var id: String
        var label: String
        var hint: String
        var action: CommandAction
        /// Extra words the query can match (sender, subject).
        var search: String

        /// The heading the bar shows it under.
        enum Group: String { case mail = "Mail", actions = "Actions", days = "Days", events = "Events", allMail = "All mail" }

        var group: Group {
            switch action {
            case .open: .mail
            case .searchAll: .allMail
            case .goTo: .days
            case .openEvent: .events
            default: .actions
            }
        }

        /// Gathers items of one group together, the groups in the order each first appears, so each heading shows once while
        /// what led (the open email's actions, or the emails) still leads.
        static func grouped(_ items: [CommandItem]) -> [CommandItem] {
            var order: [Group] = []
            var buckets: [Group: [CommandItem]] = [:]
            for item in items {
                let g = item.group
                if buckets[g] == nil { order.append(g) }
                buckets[g, default: []].append(item)
            }
            var out: [CommandItem] = []
            out.reserveCapacity(items.count)
            for g in order {
                if let groupItems = buckets[g] { out.append(contentsOf: groupItems) }
            }
            return out
        }
    }

    /// Keys the app answers to. `typing` says a text field or editor has focus, so single letters and arrows belong to it.
    enum Key: Equatable, CaseIterable {
        case up, down, j, k, returnKey, escape, t, r, e, slash
        case commandK, commandReturn, commandR, commandZ, commandShiftReturn
        case left, right, n, d, w, m, delete, h
        case commandD
        case commandLeftBracket, commandRightBracket
        case s, u, f, b, l
        case question, commandF
        /// An open email's numbered answers.
        case one, two, three, four
    }

    /// The key sheet, from ? or the Help menu: every key for what is on show.
    private(set) var keysOpen = false

    func toggleKeys() {
        keysOpen.toggle()
        if keysOpen { commandOpen = false }
    }

    /// Which part of the app the keys act on now, for the key sheet.
    var keyContext: KeyContext {
        if mode == .home { return .home }
        if mode == .tasks { return .tasks }
        if mode == .calendar { return .calendar }
        if compose.isOpen { return .compose }
        if pane == .draft { return .replyPane }
        return openKey == nil ? .mailList : .openEmail
    }

    /// Command-F: the list's search on the mail side, the command bar (which finds events) on the calendar side.
    func find() {
        guard setup == nil else { return }
        if mode != .mail {
            if !commandOpen { openCommandBar() }
            return
        }
        compose.close()
        // One pane at a time: the list has to be on show for its search to take the caret.
        if !advanceAfterArchive, screen != .inbox { closePane(); back() }
        focusSearch()
    }

    let service: MailService
    private let clock: () -> Date
    /// Opens "Open in Gmail/Outlook". Swapped in tests.
    var openURL: (URL) -> Void = { NSWorkspace.shared.open($0) }

    // MARK: Whose mail this is

    /// The setup card, while it is open: on first launch, and from the app menu afterwards.
    var setup: SetupState?
    /// Where the name, sign-offs and writing style are kept. Nil in the demo, tests and pictures, which use the sample person.
    @ObservationIgnored var profileURL: URL?
    /// An account's signature by its address, read when a pane opens or From changes. None in the demo, tests and pictures unless
    /// one is handed in; the live app reads accounts.json (see Signatures.swift).
    @ObservationIgnored var signature: (String) -> String? = { _ in nil } {
        didSet { compose.signature = signature }
    }
    /// Puts a profile to use. The app sets the one every draft is written with; a test takes it instead.
    @ObservationIgnored var useProfile: (VoiceProfile) -> Void = { VoiceProfile.current = $0 }
    @ObservationIgnored var currentProfile: () -> VoiceProfile = { VoiceProfile.current }
    /// Gives the keys back to the window after Send, Archive and Make task, so J and K work at once. Only the live app sets it;
    /// it never brings anything forward.
    var releaseFocus: () -> Void = {}

    private(set) var snapshot = InboxSnapshot() {
        didSet { rebuildSnapshotIndex() }
    }
    private(set) var hasSnapshot = false
    var screen: Screen = .inbox {
        didSet {
            guard screen != oldValue else { return }
            commandVersion += 1
            // The open email keeps its place in the list, and Unread keeps it though opening has marked it read.
            groupsVersion += 1
        }
    }
    var selectedKey: String?
    var bulkOpen = false { didSet { if bulkOpen != oldValue { groupsVersion += 1; commandVersion += 1 } } }
    var pane: Pane = .none { didSet { if pane != oldValue { commandVersion += 1 } } }
    var taskForm: TaskForm?
    private(set) var addingTask = false
    var taskError: String?
    var draft = DraftState()
    /// The thread whose reply is out right now. Kept outside `DraftState` so nothing that resets the pane can clear it: while it is
    /// set the pane stays open showing "Sending…", and no second send can start.
    private(set) var sendingKey: String?
    /// The thread whose "You replied. Is it done?" prompt is showing.
    private(set) var donePromptKey: String?
    /// The thread just replied to or archived, after which "Next: Kofi" offers the next one that needs you.
    var nextPromptKey: String?
    private(set) var completing = false
    private(set) var archiving = false
    var actionError: String?
    var commandOpen = false {
        didSet {
            if commandOpen != oldValue { cachedCommand = nil }
        }
    }
    var commandQuery = "" {
        didSet {
            if commandQuery != oldValue {
                commandSelection = 0
                commandVersion += 1
            }
        }
    }
    var commandSelection = 0
    /// The Gmail lists a filter can show: each has its own query, rows, state and time of arrival.
    enum LabelList: CaseIterable, Hashable {
        case important, starred, sent, archived
        var name: String {
            switch self {
            case .important: "Important"
            case .starred: "Starred"
            case .sent: "Sent"
            case .archived: "Archived"
            }
        }
        /// "starred mail", for "Getting starred mail" and "From all starred mail".
        var mailWords: String {
            switch self {
            case .important: "important mail"
            case .starred: "starred mail"
            case .sent: "sent mail"
            case .archived: "archived mail"
            }
        }
    }
    /// What the list is narrowed to. Search and filters only hide rows; they never change mail.
    enum ListFilter: String, CaseIterable {
        case all = "All", left = "Anything left?", unread = "Unread", important = "Important", starred = "Starred", snoozed = "Snoozed", scheduled = "Scheduled", sent = "Sent", archived = "Archived"
        /// The filters that fold into More when the line is short of room.
        static let more: [ListFilter] = [.snoozed, .scheduled, .sent, .archived]
        /// The list's one heading for a flat filter, which shows its rows newest first without the inbox's groups.
        var heading: String? {
            switch self {
            case .all, .unread: nil
            default: rawValue
            }
        }
        /// The Gmail label list this filter shows, if it has one.
        var list: LabelList? {
            switch self {
            case .important: .important
            case .starred: .starred
            case .sent: .sent
            case .archived: .archived
            case .all, .left, .unread, .snoozed, .scheduled: nil
            }
        }
    }
    /// Every account mail is read from, as the service has them now: for the list's account filter and Mail Accounts. Found again
    /// after each change in Mail Accounts.
    var accounts: [MailAccount] = [] {
        didSet { groupsVersion += 1; commandVersion += 1 }
    }
    /// The one account the list shows, or nil for all of them. Remembered between launches; ignored while fewer than two accounts
    /// are connected or when its account has gone.
    var accountFilter: String? {
        didSet {
            guard accountFilter != oldValue else { return }
            groupsVersion += 1
            cursorShown = false
            rememberState()
        }
    }
    var filter: ListFilter = .all {
        didSet {
            guard filter != oldValue else { return }
            groupsVersion += 1
            commandVersion += 1
            cursorShown = false
            rememberState()
            // Archived rows are loaded for Starred and Important too: such a thread may have left the inbox.
            if filter == .archived || filter == .starred || filter == .important { Task { await loadArchived() } }
            // Gmail is asked for everything it has starred, marked important, sent or archived, not just what this Mac has seen.
            if let list = filter.list { Task { await loadLabel(list) } }
            if filter == .left { Task { await lookForLeft() } }
            if searching { scheduleAutoSearch() }
        }
    }
    /// Archived mail kept on this Mac, newest first: what the Archived list shows. Loaded when that list is opened.
    var archivedRows: [InboxRow] = [] {
        didSet { archivedRowsByID = Self.indexRows(archivedRows); groupsVersion += 1 }
    }
    @ObservationIgnored private var archivedGeneration = 0
    @ObservationIgnored private var archivedAppliedGeneration = 0

    func loadArchived() async {
        archivedGeneration += 1
        let gen = archivedGeneration
        let loaded = await service.archived()
        guard gen >= archivedAppliedGeneration else { return }
        archivedAppliedGeneration = gen
        archivedRows = loaded
    }

    /// Rows put back in the inbox here (Move to inbox) or woken from Snoozed (Wake now), shown there before the next snapshot says
    /// so, the way `readKeys` shows a read. A failure takes the row out again.
    var inboxOverride: [String: InboxRow] = [:] {
        didSet { allGroupsVersion += 1; groupsVersion += 1; commandVersion += 1 }
    }

    // MARK: O(1) row lookup & projection caches

    @ObservationIgnored private(set) var snapshotRowsByID: [String: InboxRow] = [:]
    @ObservationIgnored private(set) var snapshotRowIDs: Set<String> = []
    @ObservationIgnored private(set) var snoozedByID: [String: InboxRow] = [:]
    @ObservationIgnored private var archivedRowsByID: [String: InboxRow] = [:]
    @ObservationIgnored private var searchResultsByID: [String: InboxRow] = [:]
    @ObservationIgnored private var sentRowsByID: [String: InboxRow] = [:]
    @ObservationIgnored private var leftRowsByID: [String: InboxRow] = [:]
    @ObservationIgnored private var starredRowsByID: [String: InboxRow] = [:]
    @ObservationIgnored private var importantRowsByID: [String: InboxRow] = [:]
    @ObservationIgnored private var archivedMailRowsByID: [String: InboxRow] = [:]

    @ObservationIgnored private var snapshotVersion = 0
    @ObservationIgnored private var allGroupsVersion = 0
    @ObservationIgnored private(set) var groupsVersion = 0
    @ObservationIgnored private var commandVersion = 0

    @ObservationIgnored private var cachedAllGroups: (version: Int, value: InboxGroups)?
    @ObservationIgnored private var cachedGroups: (version: Int, nowSec: Int, value: InboxGroups, list: String)?
    @ObservationIgnored private var cachedAllMailResults: (version: Int, nowSec: Int, value: [InboxRow])?
    @ObservationIgnored private var cachedNavigable: (version: Int, nowSec: Int, bulkShown: Bool, value: [InboxRow])?
    @ObservationIgnored private var cachedStatus: (snapshotVersion: Int, isOffline: Bool, reader: Reader, nowSec: Int, clockStyle: ClockStyle, tz: String, value: [StatusItem])?
    @ObservationIgnored private var searchBlobCache: [String: (lastMessageID: String?, text: String)] = [:]
    @ObservationIgnored private var cachedCommand: (key: CommandCacheKey, items: [CommandItem])?

    private struct CommandCacheKey: Equatable {
        var mode: Mode
        var query: String
        var mailVersion: Int
        var composeEmpty: Bool
        var showsCalendar: Bool
        var showsTasks: Bool
        var calendarFormKept: Bool
        var calendarPeriod: Date
        var calendarSpan: CalendarSpan
        var calendarCounts: Int
        var projectsCount: Int
        var projectsScreen: ProjectsModel.Screen
        var projectsDirection: FlowAxis
        var nowMinute: Int
        var writingToolsKey: String
    }

    private static func indexRows(_ rows: [InboxRow]) -> [String: InboxRow] {
        var out: [String: InboxRow] = Dictionary(minimumCapacity: rows.count)
        for row in rows where out[row.id] == nil { out[row.id] = row }
        return out
    }

    private func rebuildUserLabelRowsIndex() {
        var out: [String: InboxRow] = [:]
        for rows in userLabelRows.values {
            for row in rows where out[row.id] == nil { out[row.id] = row }
        }
        userLabelRowsByID = out
    }

    /// Raw un-overlaid row lookup used by `AppModel+Labels` to compute exact optimistic count deltas.
    func rawRowForLabels(_ key: String) -> InboxRow? {
        if let row = snapshotRowsByID[key] { return row }
        if let row = snoozedByID[key] { return row }
        if let row = archivedRowsByID[key] { return row }
        if let row = searchResultsByID[key] { return row }
        if let row = sentRowsByID[key] { return row }
        if let row = leftRowsByID[key] { return row }
        if let row = starredRowsByID[key] { return row }
        if let row = importantRowsByID[key] { return row }
        if let row = archivedMailRowsByID[key] { return row }
        if let row = userLabelRowsByID[key] { return row }
        if let openedRow, openedRow.id == key { return openedRow }
        return nil
    }

    private func rebuildSnapshotIndex() {
        var rowsByID: [String: InboxRow] = Dictionary(minimumCapacity: snapshot.rows.count)
        var ids = Set<String>(minimumCapacity: snapshot.rows.count)
        for row in snapshot.rows {
            if rowsByID[row.id] == nil { rowsByID[row.id] = row }
            ids.insert(row.id)
        }
        snapshotRowsByID = rowsByID
        snapshotRowIDs = ids
        snoozedByID = Self.indexRows(snapshot.snoozed)
        snapshotVersion += 1
        allGroupsVersion += 1
        groupsVersion += 1
        commandVersion += 1
        if searchBlobCache.count > 400 {
            searchBlobCache = searchBlobCache.filter { ids.contains($0.key) }
        }
    }

    private func plainBodySearchText(for row: InboxRow) -> String {
        let lastID = row.thread.lastMessage?.id
        if let cached = searchBlobCache[row.id], cached.lastMessageID == lastID {
            return cached.text
        }
        let plain = row.thread.lastMessage.map { BodyText.plain(String($0.bodyText.prefix(4000))).lowercased() } ?? ""
        if searchBlobCache.count >= 800 {
            searchBlobCache = searchBlobCache.filter { snapshotRowIDs.contains($0.key) }
        }
        searchBlobCache[row.id] = (lastID, plain)
        return plain
    }

    /// True for mail that is not in the inbox: archived, or found by a search of all mail or in Sent. It can be opened and
    /// answered, but not archived again.
    func isArchived(_ key: String) -> Bool {
        guard inboxOverride[key] == nil else { return false }
        _ = snapshot
        if snapshotRowsByID[key] != nil || snoozedByID[key] != nil { return false }
        _ = archivedRows; _ = searchResults; _ = sentRows; _ = starredRows; _ = importantRows; _ = archivedMailRows; _ = userLabelRows; _ = leftCheck
        return archivedRowsByID[key] != nil || searchResultsByID[key] != nil || sentRowsByID[key] != nil
            || starredRowsByID[key] != nil || importantRowsByID[key] != nil || archivedMailRowsByID[key] != nil
            || userLabelRowsByID[key] != nil || leftRowsByID[key] != nil
    }

    /// Mail that is in Sent and nowhere else: a thread the user wrote that never left, or came to, the inbox. It is not archived
    /// mail, so it is offered no Move to inbox.
    func isSentOnly(_ key: String) -> Bool {
        _ = sentRows; _ = archivedRows; _ = archivedMailRows; _ = leftCheck
        // Found by "Anything left?", in Sent or already in an inbox past the newest the list holds: neither is archived mail.
        if leftRowsByID[key] != nil, archivedRowsByID[key] == nil, archivedMailRowsByID[key] == nil { return true }
        return sentRowsByID[key] != nil && archivedRowsByID[key] == nil && archivedMailRowsByID[key] == nil
    }

    /// Move to inbox is offered on archived mail and on what a search found, never on Sent-only threads.
    func movesToInbox(_ key: String) -> Bool { isArchived(key) && !isSentOnly(key) }

    /// Move to inbox, on an archived email (the open one, else `target`): it is in the inbox at once, and the Archived list lets go
    /// of it. Undo puts it back.
    func unarchive(_ target: String? = nil) async {
        guard let key = target ?? openKey, movesToInbox(key), sendingKey == nil, target != nil || pane == .none, let moved = row(key) else { return }
        actionError = nil
        inboxOverride[key] = moved
        archivedRows.removeAll { $0.id == key }
        do {
            try await service.unarchive(threadKey: key)
            showToast("Back in your inbox", action: Verb.undo, duration: undoTime) { [weak self] in
                Task { await self?.undoUnarchive(key, moved) }
            }
            await loadArchived()
        } catch {
            inboxOverride[key] = nil
            await loadArchived()
            actionError = "Not moved: \(error.localizedDescription)"
        }
    }

    /// Undo straight after Move to inbox: the email goes back out of the inbox.
    func undoUnarchive(_ key: String, _ moved: InboxRow) async {
        inboxOverride[key] = nil
        do {
            try await service.archive(threadKey: key)
            await loadArchived()
            showToast("Moved out of your inbox")
        } catch {
            inboxOverride[key] = moved
            showToast("Couldn't undo: \(error.localizedDescription)", duration: .seconds(4))
        }
    }
    var listQuery = "" {
        didSet {
            if listQuery != oldValue {
                cursorShown = false
                groupsVersion += 1
                scheduleAutoSearch()
            }
        }
    }
    /// The live app searches all mail by itself once typing pauses; tests and pictures leave it off.
    var searchesAsYouType = false
    /// How long typing pauses before that search, and how many characters it takes.
    var searchPause: Duration = .milliseconds(500)
    static let autoSearchLength = 3
    @ObservationIgnored var autoSearchTask: Task<Void, Never>?
    /// The filter the last search of all mail was run inside.
    var searchedFilter: ListFilter = .all { didSet { if searchedFilter != oldValue { groupsVersion += 1 } } }
    /// Bumped by the / key; the search field takes focus when it changes.
    private(set) var searchFocusTick = 0
    /// Bumped by Esc while the search field may hold the caret with nothing typed: the field lets go of it and folds away.
    private(set) var searchLeaveTick = 0
    private(set) var refreshing = false
    /// Rows being archived or snoozed: gone from the list at once, back if that fails.
    var hiddenKeys: Set<String> = [] { didSet { allGroupsVersion += 1; groupsVersion += 1; commandVersion += 1 } }
    /// Rows snoozed here, kept hidden until a snapshot no longer has them in the inbox.
    var snoozingKeys: Set<String> = []
    /// Rows opened here, shown as read before the next snapshot says so.
    var readKeys: Set<String> = [] { didSet { allGroupsVersion += 1; groupsVersion += 1; commandVersion += 1 } }
    /// Rows marked unread here, shown as unread before the next snapshot says so.
    var unreadKeys: Set<String> = [] { didSet { allGroupsVersion += 1; groupsVersion += 1; commandVersion += 1 } }
    /// Stars set or taken off here, shown before the next snapshot says so.
    var starOverrides: [String: Bool] = [:] { didSet { allGroupsVersion += 1; groupsVersion += 1; commandVersion += 1 } }
    /// Selected user label key ("<accountID>/<labelID>") filtering the mail list, or nil.
    var selectedLabelKey: String? {
        didSet {
            guard selectedLabelKey != oldValue else { return }
            groupsVersion += 1
            commandVersion += 1
            cursorShown = false
            if let key = selectedLabelKey {
                Task { await loadUserLabel(key) }
            }
        }
    }
    /// UI navigation & inline-create state for the floating Label Picker so keyboard handling stays unified in `AppModel`.
    struct LabelPickerState: Equatable {
        var query: String = ""
        var selection: Int = 0
        var creating: Bool = false
        var newName: String = ""
        var newColorHex: String = MailLabelPalette.swatches[7].hex
        var createError: String? = nil
        var saving: Bool = false
    }

    /// Thread key for which the floating Label Picker popover is open; mutually exclusive with snooze and follow-up menus.
    var labelPickerKey: String?
    /// Active search/selection/inline-create state for `MailLabelPicker`.
    var labelPicker = LabelPickerState()
    /// Preferred anchor key inside ReadingPane ("toolbar" or "bar") for positioning the Label Picker popover.
    var labelPickerAnchor: String = "toolbar"
    /// Non-nil when renaming or recoloring a user label from the Labels section context menu.
    var labelEditorTarget: MailLabel?
    /// Optimistic per-thread `labelIDs` overlay applied in `withLink(_:)` alongside `starOverrides` and `unreadKeys`.
    var labelOverrides: [String: [String]] = [:] {
        didSet { allGroupsVersion += 1; groupsVersion += 1; commandVersion += 1 }
    }
    /// Labels just created or edited, shown immediately before the next snapshot arrives.
    var optimisticLabels: [String: MailLabel] = [:] {
        didSet { groupsVersion += 1; commandVersion += 1 }
    }
    /// Base `labelIDs` captured before optimistic `update(_:_:)` edits so `labelCount` / `labelUnreadCount` deltas stay exact.
    @ObservationIgnored var labelOverrideBases: [String: [String]] = [:]
    /// Per-thread in-flight `modifyLabels` reference counts so overlapping label toggles never clear in-flight protection early.
    @ObservationIgnored var inFlightLabelCounts: [String: Int] = [:]
    /// Monotonic per-thread label mutation sequence numbers so an older response never overwrites a newer optimistic toggle.
    @ObservationIgnored var labelMutationSeq: [String: Int] = [:]
    /// Thread keys currently carrying one or more in-flight `modifyLabels` requests.
    var inFlightLabelKeys: Set<String> { Set(inFlightLabelCounts.keys) }
    /// Cached + remotely fetched rows per `MailLabel.key`.
    var userLabelRows: [String: [InboxRow]] = [:] {
        didSet {
            rebuildUserLabelRowsIndex()
            groupsVersion += 1
        }
    }
    @ObservationIgnored var userLabelRowsByID: [String: InboxRow] = [:]
    /// Label keys currently fetching remote threads from the provider.
    var userLabelLoading: Set<String> = []
    /// Per-label fetch generation counters so stale fetches never overwrite newer ones.
    @ObservationIgnored var userLabelGenerations: [String: Int] = [:]
    /// Whether the sidebar Labels section is expanded (persisted via `AppState`).
    var labelsSectionExpanded: Bool = true {
        didSet {
            guard labelsSectionExpanded != oldValue else { return }
            rememberState()
        }
    }
    /// Single active label toast id (mirrors `starToast`).
    var labelToast: Int?
    /// Emails he marked handled, by thread: the newest incoming message each mark covers. Kept in `handledStore` across launches.
    var handledMarks: [String: HandledMark] = [:] { didSet { allGroupsVersion += 1; groupsVersion += 1; commandVersion += 1 } }
    /// Where the marks are kept. Nil in the demo, tests and pictures unless a test hands one in.
    let handledStore: HandledStore?

    // MARK: Anything left? (AnythingLeft.swift)

    /// What the last look at every mailbox brought back. Nil until one has.
    var leftCheck: LooseEndsCheck? { didSet { leftRowsByID = Self.indexRows(leftCheck?.rows ?? []); groupsVersion += 1 } }
    /// A look is under way.
    var leftLooking = false
    /// Threads archived, snoozed or answered here since that look, and when: they stay out until a later look has seen them.
    var leftDone: [String: Date] = [:] { didSet { groupsVersion += 1 } }
    @ObservationIgnored var leftGeneration = 0
    @ObservationIgnored private var leftGoing: Set<String> = []
    @ObservationIgnored var cachedLeft: (version: Int, value: LooseEnds)?

    // MARK: Search of all mail and the Sent list

    enum SearchState: Equatable { case idle, looking, done, failed(String) }
    /// What a search of all of Gmail found for `searchedQuery`, newest first.
    var searchResults: [InboxRow] = [] { didSet { searchResultsByID = Self.indexRows(searchResults); groupsVersion += 1 } }
    var searchState: SearchState = .idle
    /// The words the results are for. Typing something else hides them until the next search.
    var searchedQuery = "" { didSet { if searchedQuery != oldValue { groupsVersion += 1 } } }
    /// The search running now. A new one cancels it.
    @ObservationIgnored var searchTask: Task<Void, Never>?
    /// Mail the user wrote lately, for the Sent filter.
    var sentRows: [InboxRow] = [] { didSet { sentRowsByID = Self.indexRows(sentRows); groupsVersion += 1 } }
    var sentState: SearchState = .idle
    /// Everything Gmail has starred, and everything it marks important, newest first: for those two filters.
    var starredRows: [InboxRow] = [] { didSet { starredRowsByID = Self.indexRows(starredRows); groupsVersion += 1 } }
    var starredState: SearchState = .idle
    var importantRows: [InboxRow] = [] { didSet { importantRowsByID = Self.indexRows(importantRows); groupsVersion += 1 } }
    var importantState: SearchState = .idle { didSet { if importantState != oldValue { groupsVersion += 1 } } }
    /// What Gmail holds outside the inbox, Sent and Drafts, for the Archived filter. It sits under the archived mail kept here.
    var archivedMailRows: [InboxRow] = [] { didSet { archivedMailRowsByID = Self.indexRows(archivedMailRows); groupsVersion += 1 } }
    var archivedMailState: SearchState = .idle
    /// When each label list last arrived. A click on the filter inside `labelFreshFor` shows it as it is.
    var labelLoadedAt: [LabelList: Date] = [:]
    var importantLoadedAt: Date? { labelLoadedAt[.important] }
    /// The lists whose first batches are being added to an empty list: they end in a "Loading more" row until the last lands.
    var labelAppending: Set<LabelList> = []
    /// Active per-label fetch tasks and generations so forced refreshes cancel stale preloads cleanly.
    @ObservationIgnored var labelTasks: [LabelList: Task<Void, Never>] = [:]
    @ObservationIgnored var labelGenerations: [LabelList: Int] = [:]
    /// Set once the lists have been asked for in the background after the first sync, so the first click finds them there.
    var importantPreloaded = false
    /// Ready files by attachment, fetched on a click this launch.
    var fetchedFiles: [String: URL] = [:]
    @ObservationIgnored var fetchedFilesOrder: [String] = []
    /// Attachments being fetched right now.
    var fetchingFiles: Set<String> = []
    /// The file Quick Look shows. Set only by a click on an attachment.
    var previewURL: URL?
    /// The thread whose snooze menu is open, and which of its lines the arrow keys are on.
    var snoozeMenuKey: String?
    var snoozeSelection = 0
    /// True while the snooze menu shows its date and time picker.
    var snoozePicking = false
    /// The snooze waiting for Undo.
    var lastSnoozeKey: String?
    /// Threads whose Save all is fetching and copying files now (SaveAllFiles.swift).
    var savingAllKeys: Set<String> = []
    /// The Remind me if no reply menu: which thread it is open on and the line the keys are on (FollowUps.swift).
    var followUpMenu = FollowUpMenuState()

    /// The open email as last seen, so it stays drawable if a snapshot drops it (archived elsewhere).
    var openedRow: InboxRow?
    /// Links made or completed here, shown before the next snapshot carries them.
    private var recentLinks: [String: TaskLink] = [:] { didSet { allGroupsVersion += 1; groupsVersion += 1; commandVersion += 1 } }
    /// Calendar events added here, shown before the next snapshot carries them.
    private var recentEvents: [String: EventLink] = [:] { didSet { allGroupsVersion += 1; groupsVersion += 1; commandVersion += 1 } }
    /// Events read from a link's page, by thread, kept until the app quits (bounded LRU).
    private(set) var pageEvents: [String: BriefEvent] = [:]
    @ObservationIgnored private var pageEventsOrder: [String] = []
    /// Invitations read from emails' calendar files, and answers on their way (AppModel+Invites.swift).
    let invites = InviteBook()
    /// Emails and replies set to go later, and the Send later menu (AppModel+Scheduled.swift).
    let scheduled = ScheduledBook()
    /// Local reply snippets (Snippets.swift).
    var snippets = SnippetBook()
    /// Saved calendar focus sets (CalendarSets.swift).
    var calendarSets = CalendarSetBook()
    /// Threads whose event page is being fetched and read right now.
    private(set) var readingPage: Set<String> = []
    /// Threads whose event is on its way into the calendar right now.
    private(set) var addingEvent: Set<String> = []
    var draftGeneration = 0
    /// Cancels the active AI reply draft / adjust task when switching emails, closing the pane, or starting a new draft.
    @ObservationIgnored var cancelDraftWork: (() -> Void)?
    /// Direct HTTP / local AI connections & Keychain keys shared live with Settings and RoutingEngine.
    @ObservationIgnored let aiConfig: AIConfigStore
    @ObservationIgnored let aiKeys: AIKeyStore
    @ObservationIgnored let googleGeminiAuth: GoogleAuth
    @ObservationIgnored let geminiOAuth: GeminiOAuthSession
    /// Bumped whenever Settings edits AI routing or Smart Auto-Sort so inbox grouping refreshes immediately.
    var aiConfigRevision = 0 { didSet { allGroupsVersion += 1; groupsVersion += 1 } }
    /// Live warning surfaced when a chosen AI provider fails or falls back to the tiny on-device model.
    var aiHealthAlert: AIHealthAlert? = AIConnectionHealth.shared.activeAlert
    @ObservationIgnored private var aiHealthObserver: NSObjectProtocol?

    func syncAIHealth() {
        let latest = AIConnectionHealth.shared.activeAlert
        if aiHealthAlert != latest { aiHealthAlert = latest }
    }

    func dismissAIHealthAlert() {
        if let id = aiHealthAlert?.connectionID {
            AIConnectionHealth.shared.clear(id: id)
        }
        AIConnectionHealth.shared.dismissAlert()
        aiHealthAlert = nil
    }

    func refreshAIStatusNow() async {
        await service.refreshEngineStatus()
        syncAIHealth()
    }

    func rebriefInboxNow() async {
        showToast("Re-sorting inbox with your active AI scanner…")
        await service.rebriefInbox()
    }
    /// Cached account ID for the open reply pane so `replySignature` does not observe all row arrays during `watchDrafts()`.
    @ObservationIgnored var openDraftAccountID: String?
    /// The toast offering to take back the last star, so the next star replaces it.
    var starToast: Int?
    private var toastCounter = 0
    @ObservationIgnored private var streamTask: Task<Void, Never>?
    /// Archives whose answer hasn't come back yet, including one waiting out its Undo time.
    private var archivingKeys: Set<String> = []
    /// Threads currently inside `archive(_:)` (including awaiting `sendHeld`), guarding async re-entrancy.
    @ObservationIgnored private var archivingInFlight: Set<String> = []
    /// Background task for `open(_:)`'s `loadPages` + `readNow` so rapid J/K stepping cancels superseded work.
    @ObservationIgnored private var openThreadTask: Task<Void, Never>?
    /// Background wallpaper loader task.
    @ObservationIgnored var wallpaperTask: Task<Void, Never>?
    /// Generation counter for `refresh()` so a late finish from an older timed-out refresh cannot clear `refreshTimedOut` for a newer one.
    @ObservationIgnored private var refreshGeneration = 0
    /// True once J, K or an arrow has moved the selection: only then is the selected row drawn, and only then does E archive it
    /// from the inbox. Opening, going back or folding hides it again.
    var cursorShown = false
    /// How long Undo stays on offer when Settings' "Undo stays for" is untouched.
    static let undoGrace: Duration = .seconds(7)
    /// How long Undo stays on offer, for every action of the mail side that can be taken back: Settings' "Undo stays for".
    var undoTime: Duration { .seconds(preferences.undoSeconds) }
    /// How long an archive waits before it reaches the provider, so Undo can take it back: `undoTime`, unless set. Zero
    /// archives at once (tests).
    var archiveGrace: Duration {
        get { archiveGraceSet ?? undoTime }
        set { archiveGraceSet = newValue }
    }
    @ObservationIgnored private var archiveGraceSet: Duration?
    /// The archives waiting out their grace time, as one Undo: a second archive in the wait joins the first ("2 archived"). Quit
    /// sends them first (`flushPending`).
    private var pendingArchive: (keys: [String], opened: String?, task: Task<Void, Never>, toast: Int)?
    /// Replies typed and then left, by thread, so closing the pane or opening another email never throws one away.
    private var parkedDrafts: [String: ParkedDraft] = [:] { didSet { commandVersion += 1 } }

    /// A reply sent and held for `sendHold`, so Undo can take it back. It goes when the time is up, or at once on quit.
    struct HeldSend {
        var id: Int
        var key: String
        var reply: OutgoingReply
        var kept: ParkedDraft
        /// Who it goes to, for "Sent to Maren".
        var name: String
        var task: Task<Void, Never>
        var toast: Int
    }
    private(set) var heldSends: [HeldSend] = []
    /// Held replies on their way to the provider, kept for the drafts file until it has them, so a quit mid-send loses nothing.
    private var deliveringSends: [String: ParkedDraft] = [:]
    /// Active send delivery tasks so quit waits cleanly for in-flight sends up to `flushCap`.
    @ObservationIgnored private var inFlightDeliveryTasks: [UUID: Task<Void, Never>] = [:]
    /// Active archive commit tasks so quit waits cleanly for in-flight archives up to `flushCap`.
    @ObservationIgnored private var inFlightArchiveTasks: [UUID: Task<Void, Never>] = [:]
    /// The threads whose reply is past its Undo time and on its way to the provider.
    var deliveringKeys: [String] { Array(deliveringSends.keys) }
    private var holdCounter = 0
    /// How long Send holds a reply or new email so Undo can take it back. Zero sends at once, as tests and pictures have it; the
    /// app follows Settings' "Undo send" (`followUndoSend`).
    var sendHold: Duration = .zero { didSet { compose.sendHold = sendHold } }
    /// True in the app: `sendHold` is Settings' "Undo send", set again whenever it changes. A send already held keeps its time.
    @ObservationIgnored var followsUndoSend = false
    /// Set from the network monitor in the live app. Offline, Send keeps the reply instead of failing.
    var isOffline = false
    /// True while the app is the active one: the calendar's ten-minute fetch runs then, on either side.
    var appActive = true
    @ObservationIgnored private var pathMonitor: NWPathMonitor?
    /// True in the live app only: the Dock icon shows how many unread emails need you (or what Settings' Dock badge says).
    var setsDockBadge = false
    /// New-mail banners (AppModel+Notifications.swift). Shows nothing unless the packaged app gives it a live notifier.
    @ObservationIgnored let newMail = NewMailWatch()
    /// Event alerts and task reminders (UpcomingAlerts.swift), through the same notifier as the banners.
    @ObservationIgnored let alerts = UpcomingAlerts()
    /// True in the app (live and demo): Settings' clock choice is worn by every time word. Tests and pictures leave the words at
    /// 12-hour, so none of them changes another's.
    @ObservationIgnored var appliesClockEverywhere = false
    /// Turns the updater's daily check on or off. Set by the app when it has an updater (the packaged app only).
    @ObservationIgnored var setsUpdateChecks: ((Bool) -> Void)?
    /// Hands the live mail service Settings' "Check for new mail every", in seconds. Set by the app when it has a live service.
    @ObservationIgnored var setsRefreshInterval: ((Int) -> Void)?
    /// Hands the live mail service Settings' "Written by". Set by the app when it has a live service.
    @ObservationIgnored var setsDraftWriter: ((DraftWriter) -> Void)?
    /// The side saved at the last quit, read by `restoreState` for Settings' "Opens on: Where you left off".
    @ObservationIgnored var savedMode: Mode?
    /// Mail Accounts' model, one for the window and Settings' Accounts page, so each sees what the other changed. Made by the app
    /// on first use; stills set an offline one; tests and the bare model have none, and the page says so.
    /// Not observed: it is made while a view is being drawn (the window's), and Settings is drawn again as it opens anyway.
    @ObservationIgnored var accountsSettings: MailAccountsModel?
    @ObservationIgnored var makeAccountsSettings: (() -> MailAccountsModel)?
    /// The Settings page last on show, for this session: Settings opens on it again.
    var settingsPage: SettingsPage = .general
    /// Where Make task puts a task, as the words say it: "Woozy Todo", or "your tasks" when it is the task list shared with the to-do bar.
    var todoName = "Woozy Todo"
    /// A newer version the updater found by itself and the person has not looked at yet: the title bar offers it.
    var updateOffer: String?
    /// Brings the updater's own window for that version to the front.
    var showUpdate: () -> Void = {}
    /// Only the running app asks Gmail for the label lists ahead of the first click; tests and pictures never do.
    var preloadsLabels = false
    var preloadsImportant: Bool { get { preloadsLabels } set { preloadsLabels = newValue } }
    /// Who reads mail and writes briefs. The live app reads on this Mac.
    var reader: Reader = .onDevice

    /// Watches the network, so the list can say it is offline and Send keeps a reply instead of failing. Live app only.
    func watchNetwork() {
        guard pathMonitor == nil else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let offline = path.status != .satisfied
            Task { @MainActor in
                guard let self else { return }
                let wasOffline = self.isOffline
                self.isOffline = offline
                if wasOffline && !offline { self.networkCameBack() }
            }
        }
        monitor.start(queue: DispatchQueue(label: "woozy-mail.network"))
        pathMonitor = monitor
    }

    /// Where the side, filter and calendar period are remembered. Nil in tests and pictures.
    let stateDefaults: UserDefaults?
    /// Settings' choices, kept in `stateDefaults` (so in memory only in the demo, tests and pictures). The one store: the calendar,
    /// projects and compose models are handed this same instance. See Preferences.swift for how the rest of the app reads it.
    let preferences: Preferences
    /// The theme the app wears. Read from `stateDefaults` at once, so a launch never shows Classic first.
    var themeID: String = Theme.classic.id { didSet { if themeID != oldValue { commandVersion += 1 } } }
    /// A picked accent colour ("#RRGGBB") worn on every theme, or nil for the theme's own. Read from `stateDefaults` at once.
    var accentHex: String? { didSet { if accentHex != oldValue { commandVersion += 1 } } }
    /// Colours picked for a theme in one appearance, by `ThemeColours.key`. Read from `stateDefaults` at once.
    var themeColours: [String: ThemeColours] = [:]
    /// True while `restoreState` puts things back, so it doesn't save half-restored state over what it is reading.
    var restoring = false
    /// Where unsent writing is kept across a quit. Nil in demo, tests and pictures.
    let draftStore: DraftStore?
    @ObservationIgnored var draftSaveTask: Task<Void, Never>?
    @ObservationIgnored var lastSavedDrafts: SavedDrafts?
    /// How long typing has to pause before drafts are written to disk.
    var draftSaveDelay: Duration = .seconds(1)

    /// Replies to keep: those left on their emails, the one open in the pane, and any held for Undo send.
    var parkedDraftsForSaving: [String: ParkedDraft] {
        var all = parkedDrafts
        if draftIsDirty, let key = openKey, !isUntouchedMachineDraft { all[key] = draftAsParked }
        for held in heldSends { all[held.key] = held.kept }
        // One on its way to the provider when the app quits may still go: it comes back saying so, never as a plain draft.
        for (key, kept) in deliveringSends {
            var unsure = kept
            unsure.maySent = true
            all[key] = unsure
        }
        return all
    }

    /// Keeps a reply for its thread, as if it had been typed and left there.
    func keepDraft(_ kept: ParkedDraft, for key: String) { parkedDrafts[key] = kept }

    /// True when a reply was typed on this thread and not sent: its row says "Draft kept".
    func hasKeptDraft(_ key: String) -> Bool { parkedDrafts[key] != nil }
    /// The threads with a reply typed and left.
    var keptDraftKeys: [String] { parkedDrafts.keys.sorted() }
    /// The words of the reply left on this email, when there is one.
    func keptDraftText(_ key: String) -> String? { parkedDrafts[key]?.text }
    /// The reply left on this email, with what is known about it.
    func keptDraft(_ key: String) -> ParkedDraft? { parkedDrafts[key] }
    /// Takes the reply left on this email out, and hands it back so it can be restored.
    func takeKeptDraft(_ key: String) -> ParkedDraft? {
        defer { parkedDrafts[key] = nil }
        return parkedDrafts[key]
    }

    /// Mail, calendar and tasks share the one window; this says which is on show.
    /// Home is first in the switch and where the app opens; the model itself starts on mail, as tests and pictures expect.
    enum Mode: Equatable { case home, mail, calendar, tasks }
    private(set) var mode: Mode = .mail
    /// Home's keyboard pick among its Needs you cards.
    var homeCursor: String?
    /// The picture Home is laid on, when he set one.
    var homePicture: HomePicture?
    /// The Mac's desktop picture, which Home lies on when there is no picture of his own and `usesWallpaper` is on.
    var homeWallpaper: HomePicture?
    /// Home mirrors the desktop wallpaper. Kept in `stateDefaults` under "home.wallpaper"; on unless switched off.
    var usesWallpaper = true
    /// Home is one of the screens. Kept in `stateDefaults` under "home.shown". The app starts with it off until it is switched on in Settings (the model itself starts with it on, as tests and pictures expect); while off,
    /// the app opens on Mail, the switcher has no Home, and ⌘0 does nothing.
    var showsHome = true { didSet { if showsHome != oldValue { commandVersion += 1 } } }
    /// Which half of an Aerial's two-look still is on show.
    @ObservationIgnored var wallpaperHalf: HomePicture.Half?
    /// Where the Home picture is kept: the app's own folder. Nil in the demo and tests unless one is given.
    @ObservationIgnored var homePictures: HomePictureStore?
    /// True when the window is wide enough to keep mail and calendar on one screen. The window says so.
    var oneScreen = false
    /// The open email is kept beside the week while the calendar is in use.
    var emailBeside = false
    /// The calendar side. With no calendar given it is an empty one that never loads.
    let calendar: CalendarModel
    /// Today's tasks from Woozy Todo. With no Woozy Todo it is off and nothing of it is drawn.
    let tasks: TasksModel
    /// Writing a new email.
    let compose: ComposeModel
    /// Where each open email's Unsubscribe stands. See Unsubscribe.swift.
    let unsubscribe = UnsubscribeState()
    /// The Tasks screen: Woozy Todo's projects. With no Woozy Todo it is off and the Tasks switch is not offered.
    let projects: ProjectsModel
    /// Only the live app reads the projects again every few seconds while the Tasks screen is on show; tests and stills read once.
    @ObservationIgnored var watchesProjects = false
    @ObservationIgnored var projectsWatch: Task<Void, Never>?

    init(service: MailService, calendar: CalendarModel? = nil, tasks: TasksModel? = nil, projects: ProjectsModel? = nil,
         clock: @escaping () -> Date = { Date() }, defaults: UserDefaults? = nil, drafts: DraftStore? = nil, handled: HandledStore? = nil) {
        self.service = service
        let launching = service as? LaunchingMailService
        self.aiConfig = launching?.aiConfig ?? AIConfigStore()
        self.aiKeys = launching?.aiKeys ?? InMemoryAIKeyStore()
        let fallbackGeminiAuth = GoogleAuth(resolveClient: { nil }, scopes: GoogleAuth.geminiScopes, http: RefusingGoogleHTTP(), store: InMemoryGoogleTokenStore())
        self.googleGeminiAuth = launching?.googleGeminiAuth ?? fallbackGeminiAuth
        self.geminiOAuth = launching?.geminiOAuth ?? MailAccounts.geminiOAuthSession(auth: fallbackGeminiAuth, tokenStore: InMemoryGoogleTokenStore())
        self.aiHealthAlert = AIConnectionHealth.shared.activeAlert
        self.handledStore = handled
        self.handledMarks = handled?.load() ?? [:]
        self.tasks = tasks ?? TasksModel(clock: clock)
        self.projects = projects ?? ProjectsModel()
        self.projects.useDefaults(defaults)
        self.clock = clock
        self.stateDefaults = defaults
        self.preferences = Preferences(defaults: defaults)
        self.themeID = Self.savedTheme(defaults)
        self.accentHex = Self.savedAccent(defaults)
        self.themeColours = Self.savedThemeColours(defaults)
        self.draftStore = drafts
        self.calendar = calendar ?? CalendarModel(clock: clock)
        self.compose = ComposeModel(service: service)
        self.compose.toast = { [weak self] text in self?.showToast(text) }
        self.compose.profile = { [weak self] in self?.currentProfile() ?? VoiceProfile.current }
        self.tasks.toast = { [weak self] text, action, duration, run in
            self?.showToast(text, action: action, duration: duration, run: run)
        }
        self.tasks.blocksChanged = { [weak self] in await self?.calendar.refresh() }
        self.projects.toast = { [weak self] text, action, duration, run in
            self?.showToast(text, action: action, duration: duration, run: run)
        }
        self.compose.actionToast = { [weak self] text, action, duration, countdown, run in
            self?.showToast(text, action: action, duration: duration, countdown: countdown, offer: !countdown, run: run) ?? 0
        }
        self.compose.dropToast = { [weak self] id in self?.dropToast(id) }
        self.compose.isOffline = { [weak self] in self?.isOffline ?? false }
        self.compose.sent = { [weak self] email in self?.noteSent(email) }
        self.calendar.toast = { [weak self] text, action, duration, run in
            self?.showToast(text, action: action, duration: duration, run: run)
        }
        self.aiHealthObserver = NotificationCenter.default.addObserver(
            forName: AIConnectionHealth.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.syncAIHealth() }
        }
        self.calendar.isShowing = { [weak self] in self?.mode == .calendar }
        self.calendar.showCalendar = { [weak self] in self?.show(.calendar) }
        self.calendar.preferences = preferences
        self.projects.preferences = preferences
        self.compose.preferences = preferences
        preferences.onChange { [weak self] key in self?.preferenceChanged(key) }
        pushNotificationPreferences()
        if drafts != nil {
            loadDrafts()
            watchDrafts()
        }
    }

    deinit {
        if let aiHealthObserver {
            NotificationCenter.default.removeObserver(aiHealthObserver)
        }
        pathMonitor?.cancel()
        streamTask?.cancel()
        openThreadTask?.cancel()
        loadPagesTask?.cancel()
        preparing?.cancel()
        predraftTask?.cancel()
        searchTask?.cancel()
        autoSearchTask?.cancel()
        wallpaperTask?.cancel()
        draftSaveTask?.cancel()
        projectsWatch?.cancel()
        for task in labelTasks.values { task.cancel() }
    }

    /// Mail, Calendar or Tasks. Whatever is open on the other side (a new event's form, a reply) stays as it was.
    func show(_ asked: Mode) {
        // A place switched off (Home, Calendar or Tasks) is never landed on: it goes to Mail.
        let mode = redirected(asked)
        guard self.mode != mode else { return }
        commandOpen = false
        // On one screen an open email that names a time comes along beside the week, which opens on that day.
        let along = mode == .calendar && oneScreen ? openSuggestion : nil
        self.mode = mode
        emailBeside = along != nil
        // Home shows the projects' next steps too, so they are read while it is on show.
        if mode == .tasks { projects.tasksShown() }
        if mode == .tasks || mode == .home { startProjects() } else { stopProjects() }
        if mode != .home { homeCursor = nil }
        if mode == .calendar {
            // What is loaded stays drawn; anything older than two minutes is fetched again meanwhile.
            if !calendar.start() { calendar.refreshIfStale() }
            if let along, let day = LocalTime.date(fromDay: along.date) {
                calendar.show(along.time.flatMap { CalendarModel.time($0, on: day) } ?? day)
            }
        }
        rememberState()
    }

    /// New email: opens the compose pane on the sheet, over whatever was open. Closing it shows that again.
    func startCompose() {
        guard setup == nil, sendingKey == nil else { return }
        show(.mail)
        commandOpen = false
        compose.open()
    }

    /// Opens an email from the calendar side.
    func showEmail(_ key: String) {
        // On one screen the email opens beside the week, and the calendar stays in use.
        if oneScreen, mode == .calendar {
            open(key)
            emailBeside = openKey == key
            return
        }
        show(.mail)
        open(key)
    }

    /// Shows an event made from an email in its week.
    func showInCalendar(_ link: EventLink) {
        guard calendarIsOn else { return }
        show(.calendar)
        calendar.reveal(link)
    }

    /// The email an event was made from, if it is still known here.
    func emailKey(for event: CalendarEvent) -> String? {
        snapshot.rows.first { $0.event?.created.id == event.eventID }?.id ?? recentEvents.first { $0.value.created.id == event.eventID }?.key
    }

    /// Events your mail states that are not in the calendar yet, soonest first: the calendar's left column lists them.
    var calendarSuggestions: [(row: InboxRow, event: BriefEvent)] {
        let today = LocalTime.dayString(now)
        return snapshot.rows.compactMap { raw -> (row: InboxRow, event: BriefEvent)? in
            let row = withLink(raw)
            guard !hiddenKeys.contains(row.id), row.event == nil, let event = event(for: row), event.date >= today else { return nil }
            return (row, event)
        }
        .sorted { ($0.event.date, $0.event.time ?? "") < ($1.event.date, $1.event.time ?? "") }
    }

    var now: Date { clock() }

    // MARK: Snapshots

    func start() {
        guard streamTask == nil else { return }
        Task { await loadAccounts() }
        let stream = service.snapshots()
        streamTask = Task { [weak self] in
            for await next in stream {
                guard let self else { return }
                self.apply(next)
            }
        }
    }

    func stop() {
        streamTask?.cancel()
        streamTask = nil
        pathMonitor?.cancel()
        pathMonitor = nil
        openThreadTask?.cancel()
        openThreadTask = nil
        loadPagesTask?.cancel()
        loadPagesTask = nil
        preparing?.cancel()
        preparing = nil
        predraftGeneration += 1
        predraftTask?.cancel()
        predraftTask = nil
        predraftingKey = nil
        searchTask?.cancel()
        searchTask = nil
        autoSearchTask?.cancel()
        autoSearchTask = nil
        wallpaperTask?.cancel()
        wallpaperTask = nil
        draftSaveTask?.cancel()
        draftSaveTask = nil
        stopProjects()
        scheduled.clock?.cancel()
        scheduled.clock = nil
        for task in labelTasks.values { task.cancel() }
        labelTasks.removeAll()
    }

    /// Prunes stale open-email, draft, cache, and label state after accounts are added, removed, or reloaded.
    /// Keeps durable user-written drafts for accounts merely absent from discovery (e.g. unreadable accounts.json),
    /// discarding them only for accounts explicitly passed in `forgetting`.
    func pruneAccountState(activeIDs: Set<String>, forgetting: Set<String>, accountsChanged: Bool) {
        func accountID(forKey key: String) -> String {
            key.split(separator: "/", maxSplits: 1).first.map(String.init) ?? ""
        }
        func keepsAccount(_ id: String) -> Bool {
            activeIDs.contains(id) && !forgetting.contains(id)
        }
        func keepsKey(_ key: String) -> Bool {
            keepsAccount(accountID(forKey: key))
        }
        func isForgottenKey(_ key: String) -> Bool {
            forgetting.contains(accountID(forKey: key))
        }

        if let key = openKey {
            let openAccount = openRow?.account.id ?? openedRow?.account.id ?? accountID(forKey: key)
            if !keepsAccount(openAccount) {
                if !forgetting.contains(openAccount) {
                    // Temporarily absent from discovery: preserve any in-progress reply before closing its pane.
                    parkDraft()
                }
                pane = .none
                openDraftAccountID = nil
                taskForm = nil
                taskError = nil
                draft = DraftState()
                cancelDraftWork?()
                cancelDraftWork = nil
                draftGeneration += 1
                openedRow = nil
                snoozeMenuKey = nil
                closeFollowUpMenu()
                nextPromptKey = nil
                back()
            }
        } else if let opened = openedRow, !keepsAccount(opened.account.id) {
            openedRow = nil
        }

        if !inboxOverride.isEmpty {
            let filtered = inboxOverride.filter { keepsAccount($0.value.account.id) }
            if filtered.count != inboxOverride.count { inboxOverride = filtered }
        }
        if !parkedDrafts.isEmpty, !forgetting.isEmpty {
            let filtered = parkedDrafts.filter { !isForgottenKey($0.key) }
            if filtered.count != parkedDrafts.count { parkedDrafts = filtered }
        }
        if !predrafts.isEmpty {
            let filtered = predrafts.filter { keepsKey($0.key) }
            if filtered.count != predrafts.count { predrafts = filtered }
        }
        if !recentLinks.isEmpty {
            let filtered = recentLinks.filter { keepsKey($0.key) }
            if filtered.count != recentLinks.count { recentLinks = filtered }
        }
        if !recentEvents.isEmpty {
            let filtered = recentEvents.filter { keepsKey($0.key) }
            if filtered.count != recentEvents.count { recentEvents = filtered }
        }
        if !pageEvents.isEmpty {
            let filtered = pageEvents.filter { keepsKey($0.key) }
            if filtered.count != pageEvents.count {
                pageEvents = filtered
                pageEventsOrder.removeAll { !keepsKey($0) }
            }
        }
        if !archivedRows.isEmpty {
            let filtered = archivedRows.filter { keepsAccount($0.account.id) }
            if filtered.count != archivedRows.count { archivedRows = filtered }
        }
        if !searchResults.isEmpty {
            let filtered = searchResults.filter { keepsAccount($0.account.id) }
            if filtered.count != searchResults.count { searchResults = filtered }
        }
        if !sentRows.isEmpty {
            let filtered = sentRows.filter { keepsAccount($0.account.id) }
            if filtered.count != sentRows.count { sentRows = filtered }
        }
        if !starredRows.isEmpty {
            let filtered = starredRows.filter { keepsAccount($0.account.id) }
            if filtered.count != starredRows.count { starredRows = filtered }
        }
        if !importantRows.isEmpty {
            let filtered = importantRows.filter { keepsAccount($0.account.id) }
            if filtered.count != importantRows.count { importantRows = filtered }
        }
        if !archivedMailRows.isEmpty {
            let filtered = archivedMailRows.filter { keepsAccount($0.account.id) }
            if filtered.count != archivedMailRows.count { archivedMailRows = filtered }
        }

        if accountsChanged {
            invalidateLabelCachesForAccountChange()
            if filter == .archived || filter == .starred || filter == .important {
                Task { await loadArchived() }
            }
            if let list = filter.list {
                Task { await loadLabel(list, force: true) }
            }
            leftCheck = nil
            if filter == .left { Task { await lookForLeft(force: true) } }
        }
    }

    /// Takes a new snapshot. Never triggers an action: it only redraws.
    func apply(_ next: InboxSnapshot) {
        snapshot = next
        if !hasSnapshot { hasSnapshot = true }
        // Once the inbox has synced, Gmail's label lists are fetched quietly one after another, so a click on a filter does not
        // wait for them. The one on show goes first.
        if preloadsLabels, !importantPreloaded, next.lastSync != nil {
            importantPreloaded = true
            Task { await preloadLabels() }
        }
        // A newer message from someone else ends a handled mark, so the email can need him again.
        pruneHandled(next)
        // The first sync of a launch lets scheduled emails go.
        noteScheduledSync(next)
        updateDockBadge()
        noticeNewMail(next)
        if !recentLinks.isEmpty {
            let prunedLinks = recentLinks.filter { key, link in
                guard let row = snapshotRowsByID[key], let current = row.link, current.done || !link.done else { return true }
                return false
            }
            if prunedLinks != recentLinks { recentLinks = prunedLinks }
        }
        if !recentEvents.isEmpty {
            let prunedEvents = recentEvents.filter { key, _ in
                snapshotRowsByID[key]?.event == nil
            }
            if prunedEvents != recentEvents { recentEvents = prunedEvents }
        }
        // The Archived list follows what was just archived or moved back.
        if filter == .archived || filter == .starred { Task { await loadArchived() } }
        let present = snapshotRowIDs
        // A snoozed row stays hidden until the snapshot drops it, or brings it back already woken (a time that had passed).
        if !snoozingKeys.isEmpty {
            let filtered = snoozingKeys.filter { key in
                guard let row = snapshotRowsByID[key] else { return false }
                return row.snooze == nil
            }
            if filtered != snoozingKeys { snoozingKeys = filtered }
        }
        if !hiddenKeys.isEmpty {
            let filtered = hiddenKeys.filter { present.contains($0) && (archivingKeys.contains($0) || snoozingKeys.contains($0)) }
            if leftCheck != nil {
                for key in hiddenKeys where !present.contains(key) { leftDone[key] = now }
            }
            if filtered != hiddenKeys { hiddenKeys = filtered }
        }
        if !inboxOverride.isEmpty {
            let filtered = inboxOverride.filter { key, _ in !present.contains(key) }
            if filtered.count != inboxOverride.count { inboxOverride = filtered }
        }
        if !readKeys.isEmpty {
            let filtered = readKeys.filter { key in snapshotRowsByID[key]?.thread.isUnread == true }
            if filtered != readKeys { readKeys = filtered }
        }
        if !unreadKeys.isEmpty {
            let filtered = unreadKeys.filter { key in snapshotRowsByID[key]?.thread.isUnread == false }
            if filtered != unreadKeys { unreadKeys = filtered }
        }
        if !starOverrides.isEmpty {
            let filtered = starOverrides.filter { key, on in
                if let row = snapshotRowsByID[key] { return row.thread.isStarred != on }
                return true
            }
            if filtered != starOverrides { starOverrides = filtered }
        }
        reconcileLabels(with: next)
        if case .email(let key) = screen, let row = snapshotRowsByID[key] {
            openedRow = row
            loadPages(for: row)
        }
        preparePages(for: next.rows)
        prunePredrafts(next.rows)
        schedulePredrafts()
        if screen == .inbox {
            if openedRow != nil { openedRow = nil }
            let keys = navigable.map(\.id)
            if selectedKey == nil || !keys.contains(selectedKey!) {
                let first = keys.first
                if selectedKey != first { selectedKey = first }
            }
        }
    }

    // MARK: Reading state

    /// Every row still in the inbox, grouped. The command bar searches this.
    var allGroups: InboxGroups {
        _ = snapshot; _ = inboxOverride; _ = hiddenKeys; _ = readKeys; _ = unreadKeys
        _ = starOverrides; _ = labelOverrides; _ = handledMarks; _ = recentLinks; _ = recentEvents; _ = aiConfigRevision
        if let cached = cachedAllGroups, cached.version == allGroupsVersion { return cached.value }
        // Rows moved back or woken here count as in the inbox before the snapshot says so.
        let present = snapshotRowIDs
        let added = inboxOverride.values.filter { !present.contains($0.id) }.sorted { $0.thread.lastDate > $1.thread.lastDate }
        let computed = groupRows((snapshot.rows + added).filter { !hiddenKeys.contains($0.id) }.map(withLink),
                                 smartAutoSort: aiConfig.current.smartAutoSort)
        cachedAllGroups = (allGroupsVersion, computed)
        return computed
    }
    var searching: Bool { !listQuery.trimmingCharacters(in: .whitespaces).isEmpty }
    /// The groups the list draws: `allGroups` narrowed by the filter and the search words.
    var groups: InboxGroups {
        _ = filter; _ = accountFilter; _ = accounts; _ = listQuery
        _ = snapshot; _ = inboxOverride; _ = hiddenKeys; _ = readKeys; _ = unreadKeys
        _ = starOverrides; _ = labelOverrides; _ = selectedLabelKey; _ = userLabelRows; _ = optimisticLabels
        _ = handledMarks; _ = recentLinks; _ = recentEvents
        switch filter {
        case .archived: _ = archivedRows; _ = archivedMailRows
        case .starred: _ = archivedRows; _ = starredRows
        case .important: _ = archivedRows; _ = importantRows; _ = importantState
        case .sent: _ = sentRows
        case .left: _ = leftCheck; _ = leftDone; noteOutgoing()
        case .all, .unread, .snoozed, .scheduled: break
        }
        let operators = Self.listOperators(listQuery)
        let nowSec = operators == nil ? 0 : Int(now.timeIntervalSince1970)
        if let cached = cachedGroups, cached.version == groupsVersion, cached.nowSec == nowSec { return cached.value }
        var computed = computeGroups(operators: operators)
        // The open email stays where it was opened, whatever it has become since; it finds its new place once it closes.
        let list = "\(filter)|\(selectedLabelKey ?? "")|\(shownAccountFilter ?? "")|\(listQuery)"
        if let openKey, let last = cachedGroups, last.list == list, filter != .left { computed = computed.holding(openKey, asIn: last.value) }
        cachedGroups = (groupsVersion, nowSec, computed, list)
        return computed
    }

    /// Replies scheduled or held for Undo send change what "Anything left?" lists, and nothing else the groups show.
    func noteOutgoing() {
        let going = Set(heldSends.map(\.key) + scheduled.items.map { "\($0.id)" })
        if going != leftGoing { leftGoing = going; groupsVersion += 1 }
    }

    private func computeGroups(operators: MailQuery?) -> InboxGroups {
        let words = listQuery.lowercased().split(separator: " ").map(String.init)
        let unreadOnly = filter == .unread
        let onlyAccount = shownAccountFilter
        let currentNow = operators != nil ? now : Date.distantPast
        func keep(_ row: InboxRow) -> Bool {
            if let onlyAccount, row.account.id != onlyAccount { return false }
            if unreadOnly && !row.thread.isUnread && row.id != openKey { return false }
            guard !words.isEmpty else { return true }
            if let operators {
                return Self.listKeeps(row, operators, ask: freshBrief(row)?.ask, now: currentNow, labelNamesByID: labelNamesByID(forAccount: row.account.id))
            }
            let from = row.thread.lastIncoming?.from ?? row.thread.messages.first?.from
            let header = "\(from?.name ?? "") \(from?.email ?? "") \(row.thread.subject) \(freshBrief(row)?.ask ?? "") \(row.account.label)".lowercased()
            if words.allSatisfy({ header.contains($0) }) { return true }
            let body = plainBodySearchText(for: row)
            return words.allSatisfy { header.contains($0) || body.contains($0) }
        }
        let inbox = snapshotRowIDs
        if let labelKey = selectedLabelKey, filter != .scheduled {
            return InboxGroups(fyi: rowsForSelectedUserLabel(labelKey).filter(keep))
        }
        switch filter {
        case .archived:
            // One flat list, newest first: archived mail is looked through, not acted on by group. The search narrows it.
            // The mail kept on this Mac leads; what Gmail holds outside the inbox follows under it.
            let local = archivedRows.filter { !inbox.contains($0.id) && inboxOverride[$0.id] == nil }
            var seen = Set(local.map(\.id))
            let fromGmail = archivedMailRows.filter { !inbox.contains($0.id) && inboxOverride[$0.id] == nil && seen.insert($0.id).inserted }
            return InboxGroups(fyi: (local + fromGmail).map(withLink).filter(keep))
        case .starred:
            // What this Mac already knows is starred shows at once; Gmail's own list adds the rest when it arrives.
            let inInbox = snapshot.rows.filter { !hiddenKeys.contains($0.id) }.map(withLink)
            let away = archivedRows.filter { !inbox.contains($0.id) }.map(withLink)
            var seen = Set((inInbox + away).map(\.id))
            let fromGmail = starredRows.filter { seen.insert($0.id).inserted }.map(withLink)
            let rows = (inInbox + away + fromGmail).filter { $0.thread.isStarred }.sorted { $0.thread.lastDate > $1.thread.lastDate }
            return InboxGroups(fyi: rows.filter(keep))
        case .important:
            // Until Gmail's own list has arrived, what this Mac already knows is marked important shows at once, so the list is
            // never empty for the seconds the fetch takes. Gmail's list replaces it, with the inbox's own copy of a row where
            // it has one, so its state and brief are current.
            let listed: [InboxRow]
            if importantRows.isEmpty, importantState != .done {
                listed = (snapshot.rows + archivedRows.filter { !inbox.contains($0.id) }).filter { $0.thread.isImportant }
                    .sorted { $0.thread.lastDate != $1.thread.lastDate ? $0.thread.lastDate > $1.thread.lastDate : $0.id < $1.id }
            } else {
                listed = importantRows
            }
            let rows = listed.compactMap { row -> InboxRow? in
                if hiddenKeys.contains(row.id) { return nil }
                return withLink(snapshotRowsByID[row.id] ?? row)
            }
            return InboxGroups(fyi: rows.filter(keep))
        case .snoozed:
            return InboxGroups(fyi: snapshot.snoozed.filter { inboxOverride[$0.id] == nil }.map(withLink).filter(keep))
        case .sent:
            return InboxGroups(fyi: sentRows.map(withLink).filter(keep))
        case .left:
            let ends = leftEnds
            return InboxGroups(owed: ends.owed.filter(keep), silent: ends.silent.filter(keep))
        case .scheduled:
            // Scheduled emails are not threads: the list draws them itself (ScheduledList).
            return InboxGroups()
        case .all, .unread:
            break
        }
        var groups = allGroups
        guard unreadOnly || !words.isEmpty || onlyAccount != nil else { return groups }
        groups.need = groups.need.filter(keep); groups.unread = groups.unread.filter(keep)
        groups.fyi = groups.fyi.filter(keep); groups.bulk = groups.bulk.filter(keep)
        return groups
    }
    /// Unread threads across the inbox, not counting receipts and newsletters, for the Unread toggle.
    var unreadCount: Int {
        let all = allGroups
        return (all.main + all.fyi).filter(\.thread.isUnread).count
    }

    /// Always show, always fold, or (nil) go back to the automatic check for whoever sent this thread.
    func setSenderRule(_ rule: SenderRule?, for key: String) async {
        guard let row = row(key), let address = row.ruleAddress else { return }
        await service.setSenderRule(rule, for: address)
        switch rule {
        case .show: showToast("Mail from \(row.senderName) will always show")
        case .fold: showToast("Mail from \(row.senderName) will always be folded")
        case nil: showToast("Rule removed for \(row.senderName)")
        }
    }

    /// Receipts show without the fold while searching, so a match is never hidden. Unread keeps them folded.
    var bulkShown: Bool { bulkOpen || searching }
    /// The list's rows top to bottom: what a search of all mail found leads, directly under the search field, then the list's own.
    var navigable: [InboxRow] {
        let g = groups
        let am = allMailResults
        let openBulk = bulkShown
        let nowSec = cachedGroups?.nowSec ?? 0
        if let cached = cachedNavigable, cached.version == groupsVersion, cached.nowSec == nowSec, cached.bulkShown == openBulk {
            return cached.value
        }
        let out = am + g.navigable(bulkOpen: openBulk)
        cachedNavigable = (groupsVersion, nowSec, openBulk, out)
        return out
    }

    /// Results of the last search of all mail, while the field still holds its words, leaving out any row the list already shows.
    var allMailResults: [InboxRow] {
        _ = searchResults; _ = searchedQuery; _ = searchedFilter; _ = listQuery; _ = filter; _ = accountFilter; _ = accounts
        guard searching, searchedQuery == listQuery.trimmingCharacters(in: .whitespaces), searchedFilter == filter else { return [] }
        let g = groups
        let nowSec = cachedGroups?.nowSec ?? 0
        if let cached = cachedAllMailResults, cached.version == groupsVersion, cached.nowSec == nowSec { return cached.value }
        let shown = Set(g.navigable(bulkOpen: true).map(\.id))
        let onlyAccount = shownAccountFilter
        let label = selectedLabel
        let out = searchResults.filter { !shown.contains($0.id) && (onlyAccount == nil || $0.account.id == onlyAccount) }
            .map(withLink)
            .filter { row in
                guard let label else { return true }
                return row.account.id == label.accountID && row.thread.labelIDs.contains(label.id)
            }
        cachedAllMailResults = (groupsVersion, nowSec, out)
        return out
    }
    /// The snapshot without rows archived here, so the headline agrees with the list while an archive waits out its Undo time.
    private var shownSnapshot: InboxSnapshot {
        guard !hiddenKeys.isEmpty || !handledMarks.isEmpty else { return snapshot }
        var shown = snapshot
        shown.rows.removeAll { hiddenKeys.contains($0.id) }
        shown.rows = shown.rows.map(withHandled)
        return shown
    }
    /// The empty reading pane's words: the inbox headline in All, otherwise what the filter on show holds.
    var paneHeadline: String {
        if let label = selectedLabel { return label.name }
        switch filter {
        case .all: return headlineText
        case .unread: return "Unread"
        default: return filter.rawValue
        }
    }
    var paneSubline: String {
        if filter == .all { return sublineText }
        if filter == .scheduled { return scheduledSubline }
        if filter == .left { return leftHead.title }
        if let list = filter.list, labelRows(list).isEmpty, labelState(list) == .looking || labelState(list) == .idle { return "Getting \(list.mailWords)" }
        let rows = groups.navigable(bulkOpen: true)
        guard !rows.isEmpty else { return filter == .unread ? "Nothing unread." : "Nothing here." }
        let unread = rows.filter(\.thread.isUnread).count
        let count = rows.count == 1 ? "1 email" : "\(rows.count) emails"
        return unread > 0 && filter != .unread ? "\(count), \(unread) unread." : "\(count)."
    }
    var headlineText: String { inboxHeadline(shownSnapshot).headline }
    var sublineText: String { inboxHeadline(shownSnapshot).subline }
    /// The status lines: offline first, then what `statusItems` says.
    var status: [StatusItem] {
        _ = snapshot; _ = isOffline; _ = reader
        let currentNow = now
        let nowSec = Int(currentNow.timeIntervalSince1970)
        let style = ClockWords.style
        let tz = LocalTime.timeZone.identifier
        if let cached = cachedStatus,
           cached.snapshotVersion == snapshotVersion,
           cached.isOffline == isOffline,
           cached.reader == reader,
           cached.nowSec == nowSec,
           cached.clockStyle == style,
           cached.tz == tz {
            return cached.value
        }
        let items = statusItems(snapshot, now: currentNow, reader: reader)
        let result = isOffline ? [StatusItem(text: Words.offline(since: snapshot.lastSync, now: currentNow), tone: .warn)] + items : items
        cachedStatus = (snapshotVersion, isOffline, reader, nowSec, style, tz, result)
        return result
    }

    /// Nothing fetched yet and nothing gone wrong: the list and the sheet say "Getting your mail".
    var isFirstSync: Bool { snapshot.rows.isEmpty && snapshot.lastSync == nil && snapshot.accountErrors.isEmpty }

    /// The first account that couldn't be reached, for the line at the top of the sheet.
    var syncProblem: StatusItem? { status.first { $0.action == .retry } }

    func row(_ key: String) -> InboxRow? {
        _ = snapshot
        if let row = snapshotRowsByID[key] { return withLink(row) }
        if let row = snoozedByID[key] { return withLink(row) }
        _ = archivedRows
        if let row = archivedRowsByID[key] { return withLink(row) }
        _ = searchResults
        if let row = searchResultsByID[key] { return withLink(row) }
        _ = sentRows
        if let row = sentRowsByID[key] { return withLink(row) }
        _ = leftCheck
        if let row = leftRowsByID[key] { return withLink(row) }
        _ = starredRows
        if let row = starredRowsByID[key] { return withLink(row) }
        _ = importantRows
        if let row = importantRowsByID[key] { return withLink(row) }
        _ = archivedMailRows
        if let row = archivedMailRowsByID[key] { return withLink(row) }
        _ = userLabelRows
        if let row = userLabelRowsByID[key] { return withLink(row) }
        if let openedRow, openedRow.id == key { return withLink(openedRow) }
        return nil
    }

    var openKey: String? {
        if case .email(let key) = screen { return key }
        return nil
    }

    var openRow: InboxRow? { openKey.flatMap(row) }

    func link(_ key: String) -> TaskLink? { row(key)?.link ?? recentLinks[key] }

    func withLink(_ row: InboxRow) -> InboxRow {
        var row = row
        if readKeys.contains(row.id) { row.thread.isUnread = false }
        if unreadKeys.contains(row.id) { row.thread.isUnread = true }
        if let star = starOverrides[row.id] { row.thread.isStarred = star }
        if let overrideIDs = labelOverrides[row.id] { row.thread.labelIDs = overrideIDs }
        row = withHandled(row)
        if row.event == nil, let event = recentEvents[row.id] { row.event = event }
        guard let recent = recentLinks[row.id] else { return row }
        if row.link == nil || (recent.done && row.link?.done == false) { row.link = recent }
        return row
    }

    // MARK: Navigation

    @ObservationIgnored private var lastOpenAt: ContinuousClock.Instant?

    func open(_ key: String) {
        guard let row = row(key) else { return }
        // Opening an email puts the unsent new email aside; it is kept.
        compose.close()
        PageTiming.begin("open")
        guard sendingKey == nil else { showToast("Still sending. One moment."); return }
        parkDraft()
        cursorShown = false
        if row.thread.isBulk { bulkOpen = true }
        openedRow = row
        screen = .email(key)
        selectedKey = key
        pane = .none
        openDraftAccountID = nil
        taskForm = nil
        taskError = nil
        draft = DraftState()
        cancelDraftWork?()
        cancelDraftWork = nil
        draftGeneration += 1
        donePromptKey = nil
        nextPromptKey = nil
        actionError = nil
        snoozeMenuKey = nil
        closeFollowUpMenu()
        closeLabelPicker()
        // Settings' "Opening an email: Mark it as read". Off, only U and the menu mark it.
        if row.thread.isUnread, preferences.marksReadOnOpen {
            unreadKeys.remove(key)
            readKeys.insert(key)
            update(key) { $0.thread.isUnread = false }
            let service = self.service
            Task { await service.markRead(threadKey: key) }
        }
        prepareAround(row)
        // Cancel superseded HTML/readNow tasks when stepping rapidly with J/K.
        openThreadTask?.cancel()
        let nowInstant = ContinuousClock.now
        let rapidStep = lastOpenAt.map { nowInstant - $0 < .milliseconds(180) } ?? false
        lastOpenAt = nowInstant
        let needsRead = freshBrief(row) == nil
        let service = self.service
        if !rapidStep {
            loadPages(for: row)
            if needsRead {
                openThreadTask = Task {
                    guard !Task.isCancelled else { return }
                    await service.readNow(threadKey: key)
                }
            } else {
                openThreadTask = nil
            }
        } else {
            openThreadTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled, let self, self.openKey == key else { return }
                self.loadPages(for: row)
                if needsRead { await service.readNow(threadKey: key) }
            }
        }
    }

    /// The open email and the ones J and K reach next get their pages ready before anything else, so stepping shows each one whole.
    private func prepareAround(_ row: InboxRow) {
        let list = navigable
        guard let index = list.firstIndex(where: { $0.id == row.id }) else { return }
        let next = list[(index + 1)...].prefix(8)
        let previous = list[..<index].suffix(2).reversed()
        preparePages(for: [row] + next + previous, soon: true)
    }

    // MARK: Moving on

    /// A filtered list is its own workspace. Neither the reader nor N should jump out of it.
    var hasMailScope: Bool {
        searching || filter != .all || selectedLabelKey != nil || shownAccountFilter != nil
    }

    /// A glance at already-loaded mail. Moving the keyboard cursor never opens a thread or marks it read.
    var mailPreview: InboxRow? {
        if cursorShown, let key = selectedKey, let row = navigable.first(where: { $0.id == key }) { return row }
        if hasMailScope { return navigable.first }
        return nextNeeding(after: nil).flatMap(row)
    }

    /// Wrap through unread mail in the current scope, or through Needs you in the unfiltered inbox.
    func nextNeeding(after key: String?) -> String? {
        // Inside a filter, N goes through the unread rows the list is showing, not the inbox's Needs you.
        let rows = hasMailScope ? navigable : allGroups.need
        // Everything in "Anything left?" is waiting on something, read or not.
        let anyRow = filter == .left && !searching && selectedLabelKey == nil
        let start = key.flatMap { key in rows.firstIndex { $0.id == key } }.map { $0 + 1 } ?? 0
        let ordered = rows[min(start, rows.count)...] + rows[..<min(start, rows.count)]
        return ordered.first { $0.id != key && (anyRow || $0.thread.isUnread) }?.id
    }

    /// N: opens the next unread email that needs you, after the open one (from the list, the first). False when there is none,
    /// so N does nothing.
    @discardableResult
    func openNextNeeding() -> Bool {
        guard let next = nextNeeding(after: openKey) else { return false }
        open(next)
        return true
    }

    /// Whose email N would open next, for "Next: Kofi".
    var nextNeedingName: String? { nextNeeding(after: openKey).flatMap(row)?.senderName }

    /// Which messages of an open thread are shown folded to one line (bounded for long-running sessions).
    var unfoldedMessages: Set<String> = [] {
        didSet {
            if unfoldedMessages.count > 500 {
                let keep = Set(openRow?.thread.messages.map(\.id) ?? [])
                unfoldedMessages = unfoldedMessages.intersection(keep)
            }
        }
    }

    /// Opens every folded message of a thread.
    func unfoldAll(_ row: InboxRow) { unfoldedMessages.formUnion(row.thread.messages.map(\.id)) }

    // MARK: Designed emails

    private struct PreparedPage {
        var page: String
        var pageWithoutWebPictures: String
        var hidesQuotes: Bool
        var hasWebPictures: Bool
        var clean: (page: String, pageWithoutWebPictures: String, hidesQuotes: Bool, count: Int, hasWebPictures: Bool)?
        var byteCount: Int
    }

    /// Bumped only when a prepared HTML page belongs to the currently open email, so background `preparePages`
    /// never invalidates `EmailView` for unrelated messages.
    private(set) var openPageRevision = 0
    /// Ready-to-show pages for designed messages (newsletters, receipts), by message id, as built with pictures from the web
    /// allowed. Kept in `@ObservationIgnored` LRU storage; read them through `page(for:in:)` (which observes `openPageRevision`).
    @ObservationIgnored private(set) var htmlPages: [String: String] = [:]
    /// The designed messages that have pictures from the web, which Settings' "Pictures from the web" can keep off.
    @ObservationIgnored private(set) var webPictureIDs: Set<String> = []
    /// Designed messages that had tracking pixels.
    @ObservationIgnored private(set) var trackerPages: [String: (page: String, count: Int, pictures: Bool)] = [:]
    @ObservationIgnored private var preparedPages: [String: PreparedPage] = [:]
    @ObservationIgnored private var preparedOrder: [String] = []
    @ObservationIgnored private var preparedBytes = 0
    /// Threads whose pictures were let in with "Show pictures", for this session only.
    private(set) var picturesShownKeys: Set<String> = []
    @ObservationIgnored private var picturesShownOrder: [String] = []
    /// Messages already looked up, designed or not, so a sync doesn't ask again.
    @ObservationIgnored private var pagesChecked: Set<String> = []
    /// Threads switched to plain text (true) or to the sender's layout (false) with the email's own button. Any other thread
    /// follows Settings' "Designed emails: Open them as plain text".
    private(set) var plainTextChoices: [String: Bool] = [:]
    @ObservationIgnored private var plainTextOrder: [String] = []
    @ObservationIgnored private var loadPagesTask: Task<Void, Never>?

    /// Pictures from the web load in this thread: Settings says load them, or "Show pictures" was clicked on it.
    func loadsPictures(_ key: String) -> Bool { preferences.remoteImages == .load || picturesShownKeys.contains(key) }

    /// "Show pictures": this thread's pictures load, until the app quits. Nothing else changes.
    func showPictures(_ key: String) {
        if picturesShownKeys.insert(key).inserted {
            picturesShownOrder.append(key)
            if picturesShownOrder.count > 200 {
                let oldest = picturesShownOrder.removeFirst()
                if oldest != openKey { picturesShownKeys.remove(oldest) }
            }
        }
    }

    /// True when a designed message of this thread has pictures from the web that are being kept off: the email says so.
    func picturesOff(_ messageID: String, in key: String) -> Bool {
        _ = openPageRevision
        return hasWebPictures(messageID) && !loadsPictures(key)
    }

    /// How many tracking pixels were taken out of this message's page, for the quiet note; 0 when blocking is off.
    func trackersBlocked(_ messageID: String) -> Int {
        _ = openPageRevision
        return blockedTracker(messageID)?.count ?? 0
    }

    /// Precomputed check for whether the prepared HTML page hides quoted earlier mail.
    func hidesQuotes(for messageID: String) -> Bool {
        _ = openPageRevision
        guard let prepared = preparedPages[messageID] else { return false }
        if preferences.blockTrackers, let clean = prepared.clean { return clean.hidesQuotes }
        return prepared.hidesQuotes
    }

    private func blockedTracker(_ messageID: String) -> (page: String, count: Int, pictures: Bool)? {
        preferences.blockTrackers ? trackerPages[messageID] : nil
    }

    private func hasWebPictures(_ messageID: String) -> Bool {
        if let blocked = blockedTracker(messageID) { return blocked.pictures }
        return webPictureIDs.contains(messageID)
    }

    /// The page to show for a designed message, built for whether its pictures may load now.
    func page(for messageID: String, in key: String) -> String? {
        _ = openPageRevision
        guard let prepared = preparedPages[messageID] else { return nil }
        let showPictures = loadsPictures(key)
        if preferences.blockTrackers, let clean = prepared.clean {
            return showPictures ? clean.page : clean.pageWithoutWebPictures
        }
        return showPictures ? prepared.page : prepared.pageWithoutWebPictures
    }

    /// Whether it is settled how this message shows, in its sender's layout or as words. Until it is, the email holds the words
    /// back for a moment, so a designed one never shows its text first and its layout on top a beat later.
    func bodyIsSettled(_ message: MailMessage) -> Bool {
        _ = openPageRevision
        return message.isFromMe || pagesChecked.contains(message.id)
    }

    /// Marks a message looked up. One without a layout stores no page, so the open email is told here that its words can show.
    private func noteChecked(_ messageID: String, in key: String) {
        pagesChecked.insert(messageID)
        if key == openKey, preparedPages[messageID] == nil { openPageRevision += 1 }
    }

    func showsPlainText(_ key: String) -> Bool { plainTextChoices[key] ?? preferences.plainTextFirst }

    func setPlainText(_ plain: Bool, for key: String) {
        plainTextChoices[key] = plain
        plainTextOrder.removeAll { $0 == key }
        plainTextOrder.append(key)
        if plainTextOrder.count > 200 {
            let oldest = plainTextOrder.removeFirst()
            if oldest != openKey { plainTextChoices[oldest] = nil }
        }
    }

    /// Fetches the original HTML of the thread's incoming messages and prepares a page for each designed one. Used for the
    /// email being opened, which must not wait its turn behind the rest of the inbox.
    func loadPages(for row: InboxRow) {
        let wanted = row.thread.messages.filter { !$0.isFromMe && !pagesChecked.contains($0.id) }.map(\.id)
        guard !wanted.isEmpty else { return }
        let service = self.service
        let key = row.id
        loadPagesTask?.cancel()
        loadPagesTask = Task { [weak self] in
            for id in wanted {
                guard !Task.isCancelled, let self else { return }
                guard !self.pagesChecked.contains(id) else { continue }
                await self.preparePage(threadKey: key, messageID: id, service: service)
                guard !Task.isCancelled else { return }
                self.noteChecked(id, in: key)
            }
        }
    }

    /// Messages among the newest already prepared ahead, whether or not their page is still kept. Without this, a page let go to
    /// make room was built again at the next sync, which let another go, and so on for as long as the app was open.
    @ObservationIgnored private var preparedAhead: Set<String> = []
    /// The one task preparing pages ahead of time, so two syncs in a row don't both walk the inbox.
    @ObservationIgnored private var preparing: Task<Void, Never>?
    /// What that task has still to do, soonest needed first.
    @ObservationIgnored private var toPrepare: [(key: String, id: String)] = []

    /// Prepares the pages of the newest designed emails in the inbox before any is opened, so opening one shows it at once
    /// instead of text first and its layout a moment later. Each is built ahead once; older ones when they are opened. Only the
    /// stored HTML is read: nothing is fetched from a sender until the email is really opened. `soon` is for the emails about to
    /// be opened: they go ahead of what is still waiting, and are built again if their page was let go.
    func preparePages(for rows: [InboxRow], soon: Bool = false) {
        guard soon || toPrepare.isEmpty else { return }
        let newest = Array(rows.lazy.flatMap { row in
            row.thread.messages.lazy.filter { !$0.isFromMe }.map { (key: row.id, id: $0.id) }
        }.prefix(Self.pagesAhead))
        if !soon { preparedAhead.formIntersection(newest.map(\.id)) }
        let wanted = newest.filter { !pagesChecked.contains($0.id) && (soon || !preparedAhead.contains($0.id)) }
        guard !wanted.isEmpty else { return }
        let ids = Set(wanted.map(\.id))
        toPrepare = Array((wanted + toPrepare.filter { !ids.contains($0.id) }).prefix(Self.pagesAhead))
        guard preparing == nil else { return }
        let service = self.service
        preparing = Task { [weak self] in
            while !Task.isCancelled, let self, !self.toPrepare.isEmpty {
                let item = self.toPrepare.removeFirst()
                // Opened meanwhile: `loadPages` already has it.
                guard !self.pagesChecked.contains(item.id) else { continue }
                self.preparedAhead.insert(item.id)
                await self.preparePage(threadKey: item.key, messageID: item.id, service: service)
                guard !Task.isCancelled else { return }
                self.noteChecked(item.id, in: item.key)
            }
            self?.preparing = nil
        }
    }

    /// Byte- and count-bounded LRU cache limits for prepared HTML pages. Never evicts messages in `openRow`.
    private static let pagesKept = 50
    /// How many of the newest messages are prepared ahead: fewer than are kept, so opened emails have room too.
    static let pagesAhead = 40
    private static let pagesMaxBytes = 32 * 1024 * 1024

    private func storePreparedPage(_ built: PreparedPage, for messageID: String) {
        if let existing = preparedPages[messageID] {
            preparedBytes -= existing.byteCount
            preparedOrder.removeAll { $0 == messageID }
        }
        preparedPages[messageID] = built
        preparedBytes += built.byteCount
        preparedOrder.append(messageID)
        htmlPages[messageID] = built.page
        if let clean = built.clean {
            trackerPages[messageID] = (clean.page, clean.count, clean.hasWebPictures)
        } else {
            trackerPages[messageID] = nil
        }
        if built.hasWebPictures { webPictureIDs.insert(messageID) } else { webPictureIDs.remove(messageID) }

        // Evict LRU entries beyond count or byte budget, never evicting the currently open email's messages.
        let protected = Set(openRow?.thread.messages.map(\.id) ?? [])
        var index = 0
        while (preparedPages.count > Self.pagesKept || preparedBytes > Self.pagesMaxBytes) && index < preparedOrder.count {
            let candidate = preparedOrder[index]
            if candidate == messageID || protected.contains(candidate) {
                index += 1
                continue
            }
            preparedOrder.remove(at: index)
            if let removed = preparedPages.removeValue(forKey: candidate) {
                preparedBytes -= removed.byteCount
            }
            htmlPages[candidate] = nil
            trackerPages[candidate] = nil
            webPictureIDs.remove(candidate)
            pagesChecked.remove(candidate)
        }
        if pagesChecked.count > 2000 {
            let keep = Set(preparedPages.keys).union(protected)
            pagesChecked = keep
        }
        // Only invalidate EmailView when this message belongs to the currently open thread.
        if protected.contains(messageID) {
            openPageRevision += 1
        }
    }

    private func preparePage(threadKey: String, messageID: String, service: any MailService) async {
        guard let html = await service.bodyHTML(threadKey: threadKey, messageID: messageID) else { return }
        // Stripping and building variants of a large email takes a moment; keep all of it off the main thread.
        let built = await Task.detached(operation: { () -> PreparedPage? in
            guard BodyHTML.isDesigned(html) else { return nil }
            let page = BodyHTML.document(for: html)
            let pageNoPics = BodyHTML.withoutWebPictures(page)
            let hidesQuotes = BodyHTML.hidesQuotes(in: page)
            let pictures = BodyHTML.hasWebPictures(page)
            // Tracking pixels out first, so what is left can be told apart: both pages are kept, since Settings can change.
            let stripped = Trackers.strip(html)
            var clean: (page: String, pageWithoutWebPictures: String, hidesQuotes: Bool, count: Int, hasWebPictures: Bool)?
            var bytes = page.utf8.count + pageNoPics.utf8.count
            if stripped.count > 0 {
                let cleanPage = BodyHTML.document(for: stripped.html)
                let cleanNoPics = BodyHTML.withoutWebPictures(cleanPage)
                let cleanHidesQuotes = BodyHTML.hidesQuotes(in: cleanPage)
                let cleanPics = BodyHTML.hasWebPictures(cleanPage)
                clean = (cleanPage, cleanNoPics, cleanHidesQuotes, stripped.count, cleanPics)
                bytes += cleanPage.utf8.count + cleanNoPics.utf8.count
            }
            return PreparedPage(page: page, pageWithoutWebPictures: pageNoPics, hidesQuotes: hidesQuotes, hasWebPictures: pictures, clean: clean, byteCount: bytes)
        }).value
        guard let built else { return }
        PageTiming.mark("page built")
        storePreparedPage(built, for: messageID)
    }

    /// Esc: closes the command bar, else the open pane, else goes back to the inbox.
    func escape() {
        if commandOpen { closeCommandBar(); return }
        if labelPickerKey != nil { closeLabelPicker(); return }
        if snoozeMenuKey != nil { snoozeMenuKey = nil; return }
        if followUpMenu.key != nil { closeFollowUpMenu(); return }
        if pane == .draft, draft.missingAttachment { draft.missingAttachment = false; return }
        if pane == .none, searching, screen == .inbox { clearSearch(); return }
        back()
    }

    func back() {
        if pane != .none { closePane(); return }
        cursorShown = false
        screen = .inbox
        emailBeside = false
        donePromptKey = nil
        actionError = nil
        let keys = navigable.map(\.id)
        if selectedKey == nil || !keys.contains(selectedKey!) { selectedKey = keys.first }
    }

    /// Does nothing while a reply is sending: the pane stays up until the send has an answer, so it is never sent twice.
    func closePane() {
        guard sendingKey == nil else { return }
        parkDraft()
        pane = .none
        openDraftAccountID = nil
        taskForm = nil
        taskError = nil
        draft = DraftState()
        cancelDraftWork?()
        cancelDraftWork = nil
        draftGeneration += 1
    }

    /// True when the reply pane holds words the user hasn't sent.
    var draftIsDirty: Bool { pane == .draft && draftHasWords }

    /// Keeps an unsent reply for its thread before the pane is reset, and says how to get it back.
    private func parkDraft() {
        guard pane == .draft, let key = openKey else { return }
        // A reply cleared by hand stays cleared.
        guard draftIsDirty else { parkedDrafts[key] = nil; return }
        // Words the model wrote and he never touched stay a draft written for him: it keeps saying what it assumed, and it goes
        // when a newer message makes it stale. Only words he typed or changed become his own kept reply.
        if isUntouchedMachineDraft, let written = draft.written, let answering = draft.answering {
            parkedDrafts[key] = nil
            predrafts[key] = Predraft(text: written, line: draft.writtenFrom ?? draft.line, chip: draft.direction, messageID: answering,
                                      calendar: predrafts[key]?.calendar)
            return
        }
        parkedDrafts[key] = draftAsParked
        showToast("Reply kept. Press R to go back to it.")
    }

    /// The reply in the box is exactly what the model wrote, with nothing of his added: no changed word, no file, no failed send.
    var isUntouchedMachineDraft: Bool {
        pane == .draft && draft.written != nil && draft.written == draft.text && draft.files.isEmpty && !draft.maySent && draft.answering != nil
    }

    func moveSelection(by step: Int) {
        cursorShown = true
        let keys = navigable.map(\.id)
        guard !keys.isEmpty else { return }
        let index = selectedKey.flatMap { keys.firstIndex(of: $0) } ?? (step > 0 ? -1 : keys.count)
        selectedKey = keys[min(keys.count - 1, max(0, index + step))]
    }

    /// Down from the search field highlights the first match without opening it.
    func focusFirstSearchResult() -> Bool {
        guard searching, let first = navigable.first else { return false }
        selectedKey = first.id
        cursorShown = true
        return true
    }

    func openSelected() {
        guard let key = mailPreview?.id ?? navigable.first?.id else { return }
        open(key)
    }

    func toggleBulk() {
        cursorShown = false
        bulkOpen.toggle()
        rememberState()
        if !bulkShown, let key = selectedKey, groups.bulk.contains(where: { $0.id == key }) { selectedKey = groups.fyi.last?.id ?? groups.main.last?.id }
    }

    // MARK: Make task

    var canMakeTask: Bool { openKey != nil && link(openKey!) == nil }

    /// Make task. With a brief the task is made at once from what the brief says, and the toast offers Undo. `edit` (Option-click,
    /// or no brief to go on) opens the form first instead.
    func startTask(edit: Bool = false, changing made: TaskLink? = nil) async {
        guard let key = openKey, let row = row(key), made != nil || link(key) == nil, pane == .none else { return }
        let brief = freshBrief(row)
        if !edit, made == nil, let brief {
            await quickTask(key: key, row: row, brief: brief)
            return
        }
        let suggested = made?.project ?? brief?.task.project
        taskForm = TaskForm(title: made?.title ?? brief?.task.title ?? row.thread.subject, project: suggested, priority: brief?.task.priority ?? .medium,
                            deadline: brief?.deadline, projectOptions: Self.options([], suggested), replaces: made != nil)
        taskError = nil
        if emailBesideShown { show(.mail) }
        pane = .task
        let projects = await service.projects()
        guard pane == .task, openKey == key, taskForm != nil else { return }
        taskForm?.projectOptions = Self.options(projects, suggested)
    }

    private static func options(_ projects: [String], _ suggested: String?) -> [String] {
        var seen = Set<String>()
        return (projects + [suggested].compactMap { $0 }).filter { name in
            let trimmed = name.trimmingCharacters(in: .whitespaces)
            return !trimmed.isEmpty && !isCatchAllProject(trimmed) && seen.insert(trimmed.lowercased()).inserted
        }
    }

    /// "Add to Woozy Todo": the only place a task is made, from the user's click or Return.
    private func quickTask(key: String, row: InboxRow, brief: Brief) async {
        guard !addingTask else { return }
        addingTask = true
        defer { addingTask = false }
        let task = NewTask(title: brief.task.title, project: brief.task.project, priority: brief.task.priority, deadline: brief.deadline,
                           threadURL: row.thread.webURL, senderLine: Self.senderLine(row))
        do {
            let made = try await service.makeTask(threadKey: key, task: task)
            recentLinks[key] = made
            releaseFocus()
            let due = brief.deadline.flatMap { deadlineLabel($0, now: now)?.short }.map { ", due \($0)" } ?? ""
            // The bridge cannot update a task, so Change opens the form filled in from this task, and Add there takes this one back
            // out as it makes the changed one. Neither is offered when the task cannot be taken back.
            showToast("Task added\(due): \(made.title)", action: made.changeID == nil ? nil : "Undo", duration: undoTime,
                      extra: made.changeID == nil ? nil : ("Change", { [weak self] in Task { await self?.changeTask(key) } })) { [weak self] in
                Task { await self?.undoTask(key) }
            }
        } catch {
            showToast("Not added: \(error.localizedDescription)", duration: .seconds(4))
        }
    }

    /// Change, on the toast after a quick Add task: the strip opens at once, filled in from the task as made. The task stays in
    /// Woozy Todo until the changed one is added; closing the strip leaves it alone.
    func changeTask(_ key: String) async {
        guard let made = link(key), made.changeID != nil else { return }
        if openKey != key { open(key) }
        guard openKey == key, pane == .none else { return }
        await startTask(edit: true, changing: made)
    }

    /// Takes back a task Make task just made.
    func undoTask(_ key: String) async {
        do {
            try await service.undoTask(threadKey: key)
            recentLinks[key] = nil
            showToast("Task removed")
        } catch {
            showToast("Couldn't undo: \(error.localizedDescription)", duration: .seconds(4))
        }
    }

    static func senderLine(_ row: InboxRow) -> String {
        let sender = row.thread.lastIncoming?.from
        return [sender.map { "\($0.displayName) <\($0.email)>" }, row.thread.subject].compactMap { $0 }.joined(separator: " · ")
    }

    // MARK: Calendar

    /// The event this email is about: one its brief found in the email, else one read from the page it links to.
    func event(for row: InboxRow) -> BriefEvent? {
        // An invitation card speaks for the event: the file's own times, and none to add once it is on the calendar.
        let invite = inviteEvent(for: row)
        return invite.decides ? invite.event : freshBrief(row)?.event ?? pageEvents[row.id]
    }

    @ObservationIgnored private var eventPageCache: [String: (lastMessageID: String?, candidate: EventLinks.Candidate?)] = [:]

    /// A link in the email that may lead to an event page, offered only while no event is known.
    func eventPage(for row: InboxRow) -> EventLinks.Candidate? {
        guard event(for: row) == nil, row.event == nil else { return nil }
        let lastID = row.thread.lastMessage?.id
        if let cached = eventPageCache[row.id], cached.lastMessageID == lastID {
            return cached.candidate
        }
        let found = EventLinks.candidate(in: row.thread)
        if eventPageCache.count >= 200 { eventPageCache.removeAll(keepingCapacity: true) }
        eventPageCache[row.id] = (lastID, found)
        return found
    }

    private func setPageEvent(_ event: BriefEvent, for key: String) {
        pageEvents[key] = event
        pageEventsOrder.removeAll { $0 == key }
        pageEventsOrder.append(key)
        if pageEventsOrder.count > 200 {
            let oldest = pageEventsOrder.removeFirst()
            if oldest != openKey { pageEvents[oldest] = nil }
        }
    }

    /// Add to calendar: one click writes the event, and the toast offers Undo. With no event known yet, the email is looked
    /// through for one first (its words, then the event page it links to, then its due day).
    func addToCalendar(_ target: String? = nil) async {
        guard let key = target ?? openKey, let row = row(key), row.event == nil, !addingEvent.contains(key),
              !emailFormOpen(key) else { return }
        addingEvent.insert(key)
        defer { addingEvent.remove(key) }
        actionError = nil
        do {
            var known = event(for: row)
            if known == nil {
                known = try await service.findEvent(threadKey: key)
                // Shown on the email whatever happens next, so a failed add can be tried again without looking twice.
                if let known { setPageEvent(known, for: key) }
            }
            guard let event = known else {
                let words = "No day or date found in this email, so nothing was added to your calendar."
                if openKey == key { actionError = words } else { showToast(words, duration: .seconds(4)) }
                return
            }
            let made = try await service.addEvent(threadKey: key, event: calendar.withStatedEnd(event))
            recentEvents[key] = made
            calendar.adopt(made)
            let when = deadlineLabel(day: event.date, time: event.time, now: now)?.full ?? event.date
            // Change opens the event's form on the calendar, so it is offered only while Calendar is one of the places.
            var change: (title: String, run: () -> Void)?
            if calendarIsOn { change = (title: "Change", run: { [weak self] in self?.changeAddedEvent(key) }) }
            showToast("In your calendar: \(event.title), \(when)", action: "Undo", duration: undoTime, extra: change) { [weak self] in
                Task { await self?.undoEvent(key) }
            }
        } catch {
            if openKey == key { actionError = "Not added to your calendar: \(error.localizedDescription)" } else { showToast("Not added: \(error.localizedDescription)", duration: .seconds(4)) }
        }
    }

    /// Change in the toast after Add: shows the new event's week with its form open, ready to change.
    func changeAddedEvent(_ key: String) {
        guard calendarIsOn, let made = recentEvents[key] ?? row(key)?.event,
              let event = calendar.events.first(where: { $0.eventID == made.created.id }) else { return }
        show(.calendar)
        if oneScreen, openKey == key { emailBeside = true }
        calendar.show(event.start)
        calendar.open(event, toggle: false)
    }

    /// What an email's stated event gives the form: its title, day, times (or all day), place, the email's subject for the notes,
    /// and the account the email came to.
    func prefill(for stated: BriefEvent, row: InboxRow) -> CalendarModel.Prefill? {
        guard let day = LocalTime.date(fromDay: stated.date) else { return nil }
        if let time = stated.time, let start = CalendarModel.time(time, on: day) {
            let end = stated.endTime.flatMap { CalendarModel.time($0, on: day) }.flatMap { $0 > start ? $0 : nil } ?? start.addingTimeInterval(calendar.statedEventLength)
            return .init(title: stated.title, start: start, end: end, location: stated.place ?? "", notes: row.thread.subject,
                         accountEmail: row.account.email)
        }
        return .init(title: stated.title, start: day, end: day, isAllDay: true, location: stated.place ?? "", notes: row.thread.subject,
                     accountEmail: row.account.email)
    }

    /// Any Add to calendar button: a plain click adds at once; holding Option opens the real form, filled in, with the email
    /// staying beside the week.
    func addToCalendarClick(_ target: String? = nil) async {
        if NSEvent.modifierFlags.contains(.option), calendarIsOn { await changeBeforeAdding(target) } else { await addToCalendar(target) }
    }

    /// The email whose stated event the open calendar form was filled in from. Only meaningful while that form is open.
    private(set) var formFromEmail: String?

    /// True while the event form filled in from this email (the open one, else `key`) is open: the form is then the one place to
    /// add that event, so its suggested blocks and Add buttons step aside and a second add is refused.
    func emailFormOpen(_ key: String? = nil) -> Bool {
        guard calendar.formOpen, let from = formFromEmail else { return false }
        return from == (key ?? openKey)
    }
    var emailFormOpen: Bool { emailFormOpen(nil) }

    /// Opens the event form for the event this email states, to change before it is added.
    func changeBeforeAdding(_ target: String? = nil) async {
        // The form is on the calendar's sheet: with Calendar switched off there is nowhere to show it.
        guard calendarIsOn, let key = target ?? openKey, let row = row(key), row.event == nil else { return }
        var known = event(for: row)
        if known == nil, let found = try? await service.findEvent(threadKey: key) {
            known = found
            setPageEvent(found, for: key)
        }
        guard let stated = known, let fill = prefill(for: stated, row: row) else {
            showToast("No day or date found in this email, so nothing was added to your calendar.", duration: .seconds(4))
            return
        }
        if openKey != key {
            if mode == .calendar, oneScreen { showEmail(key) } else { open(key) }
        }
        show(.calendar)
        // The email stays beside the week.
        if oneScreen, openKey == key { emailBeside = true }
        formFromEmail = key
        calendar.openNew(prefilling: fill)
    }

    /// Takes back an event Add to calendar just made.
    func undoEvent(_ key: String) async {
        do {
            let made = recentEvents[key] ?? row(key)?.event
            try await service.removeEvent(threadKey: key)
            recentEvents[key] = nil
            if let made { calendar.forget(eventID: made.created.id) }
            showToast("Taken out of your calendar")
        } catch {
            showToast("Couldn't undo: \(error.localizedDescription)", duration: .seconds(4))
        }
    }

    /// Read the page: fetches the one link offered and shows the event its page states. Nothing is added to the calendar here.
    func readEventPage() async {
        guard let key = openKey, let row = row(key), let candidate = eventPage(for: row), !readingPage.contains(key) else { return }
        readingPage.insert(key)
        defer { readingPage.remove(key) }
        actionError = nil
        do {
            if let event = try await service.readEventPage(threadKey: key, url: candidate.url) {
                setPageEvent(event, for: key)
            } else if openKey == key {
                actionError = "That page on \(candidate.site) doesn't state an event with a date."
            }
        } catch {
            if openKey == key { actionError = "Couldn't read the page: \(error.localizedDescription)" }
        }
    }

    func addTask() async {
        guard let key = openKey, let form = taskForm, let row = row(key), pane == .task, !addingTask, form.replaces || link(key) == nil else { return }
        let title = form.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { taskError = "Give the task a title first."; return }
        addingTask = true
        taskError = nil
        let task = NewTask(title: title, project: form.project, priority: form.priority, deadline: form.deadline,
                           threadURL: row.thread.webURL, senderLine: Self.senderLine(row))
        // A changed task: the first one comes out only now, and comes back if the changed one cannot be made.
        let first = form.replaces ? link(key) : nil
        if form.replaces {
            do {
                try await service.undoTask(threadKey: key)
                recentLinks[key] = nil
            } catch {
                if openKey == key && pane == .task { taskError = "Not changed: \(error.localizedDescription)" } else { showToast("Not changed: \(error.localizedDescription)") }
                addingTask = false
                return
            }
        }
        do {
            let made = try await service.makeTask(threadKey: key, task: task)
            recentLinks[key] = made
            // Only the task strip closes: by now Esc may have closed it and another pane (a draft being sent) may be open.
            if openKey == key && pane == .task { pane = .none; taskForm = nil; releaseFocus() }
            showToast("Added to \(todoName)")
        } catch {
            // Esc may have closed the strip, or another email may be open: never show this failure on the wrong one.
            if let first {
                let again = NewTask(title: first.title, project: first.project, priority: form.priority, deadline: form.deadline,
                                    threadURL: row.thread.webURL, senderLine: Self.senderLine(row))
                if let restored = try? await service.makeTask(threadKey: key, task: again) { recentLinks[key] = restored }
            }
            if openKey == key && pane == .task { taskError = "Not added: \(error.localizedDescription)" } else { showToast("Not added: \(error.localizedDescription)") }
        }
        addingTask = false
    }

    // MARK: Draft reply

    /// Reply writes a first draft at once, with no direction to pick first. Off in tests and stills that look at the empty pane.
    var autoDraft = true

    /// Replies written ahead, by thread key.
    var predrafts: [String: Predraft] = [:]
    /// Replies are written ahead for mail that needs him, a few at a time and one after another. Turned on by the app at launch;
    /// off in tests and stills that do not look at it.
    var predrafting = false
    /// The thread a reply is being written ahead for right now.
    var predraftingKey: String?
    /// Messages a reply could not be written ahead for, or whose reply he threw away: not tried again.
    var predraftSkipped: Set<String> = []
    /// Messages whose reply could not be written ahead: how many tries so far and when the next one may start.
    @ObservationIgnored var predraftFailures: [String: (tries: Int, retryAt: Date)] = [:]
    @ObservationIgnored var predraftGeneration = 0
    @ObservationIgnored var predraftTask: Task<Void, Never>?

    /// Bumped by Reply while the reply is already open, so its box takes the caret back.
    private(set) var replyFocusTick = 0

    /// Reply in the reading toolbar, which is never greyed: it opens the reply, puts the caret back in one already open, and
    /// from the task strip swaps to the reply (the strip's fields are filled from the email again next time).
    func replyFromToolbar() {
        switch pane {
        case .none: startDraft()
        case .draft: replyFocusTick += 1
        case .task:
            closePane()
            startDraft()
        }
    }

    func startDraft() {
        guard let key = openKey, pane == .none, sendingKey == nil else { return }
        draft = DraftState()
        // A new reply goes to whom Settings' "Reply goes to" says; one left earlier keeps its own, below.
        draft.replyAll = preferences.replyDefault == .replyAll
        let targetRow = row(key)
        openDraftAccountID = targetRow?.thread.accountID
        // A reply left earlier comes back as it was, so the empty "Nothing is written" state is skipped.
        let newest = targetRow?.thread.lastIncoming?.id
        draft.answering = newest
        if let kept = parkedDrafts[key] {
            // A reply he left already says what it says, signature or none: nothing is added to it.
            draft.text = kept.text; draft.kept = kept.text; draft.replyAll = kept.replyAll; draft.files = kept.files
            // Opening it is being told: the pane says someone wrote since, and Send then answers the newest message.
            draft.newerSince = kept.answering != nil && newest != nil && kept.answering != newest
            draft.maySent = kept.maySent
        }
        // A reply written ahead is in the box at once, with the blank saying what it was written from.
        else if let targetRow, let ahead = predraft(for: targetRow) {
            let signed = signedDraft(ahead.text, accountID: targetRow.thread.accountID)
            draft.text = signed
            draft.written = signed
            draft.line = ahead.line
            draft.writtenFrom = ahead.line
            draft.direction = ahead.chip
        }
        // A reply with nothing in it yet opens with the account's signature under the blank, there to see and edit.
        if draft.text.isEmpty, let account = openDraftAccountID { draft.text = SignatureText.attach("", signature: signature(account)) }
        draftGeneration += 1
        donePromptKey = nil
        // From beside the week the reply opens in the beside column: the calendar stays in use.
        pane = .draft
        if autoDraft, !draftHasWords, let targetRow, let first = Self.autoDirection(targetRow) {
            // Cancel an overlapping background predraft for the same thread so it doesn't hold the local model gate.
            if predraftingKey == targetRow.id {
                predraftGeneration += 1
                predraftTask?.cancel()
                predraftTask = nil
                predraftingKey = nil
            }
            // A draft nobody chose still says what it assumed: "Reply to Tobias, saying a short answer".
            if first.chip == nil { draft.line = "a short answer" }
            cancelDraftWork?()
            cancelDraftWork = nil
            let startGen = draftGeneration
            Task { [weak self] in
                guard let self, self.draftGeneration == startGen else { return }
                await self.write(direction: first.direction, chip: first.chip)
            }
        }
    }

    /// A reply is drafted at once only for mail that needs him and has not been answered. Reply again, mail for reading and
    /// threads already replied to open empty, with the chips ready and the cursor in the box.
    static func autoDirection(_ row: InboxRow) -> (direction: String, chip: String?)? {
        // Nothing is drafted for an email he marked handled, or for mail nobody reads a reply to (a no-reply sender, a receipt).
        guard !row.thread.isReplied, freshBrief(row)?.kind == .needsYou, !row.isHandled, AutomatedMail.takesReply(row.thread) else { return nil }
        return firstDirection(row)
    }

    /// Stop beside "Drafting…", or the first key typed in the box while a draft is on its way: the draft is called off, and the
    /// words already in the box stay.
    func stopDrafting() {
        guard draft.writing else { return }
        cancelDraftWork?()
        cancelDraftWork = nil
        draftGeneration += 1
        draft.writing = false
    }

    /// What the first draft is written from: the brief's first reply direction, shown picked so it is plain what was assumed and
    /// one click changes it. With no direction but someone waiting, a plain answer. Otherwise nothing is drafted: the brief says
    /// nobody is waiting for a reply, so there is nothing to go on until the user says what to write.
    static func firstDirection(_ row: InboxRow) -> (direction: String, chip: String?)? {
        guard let brief = freshBrief(row), let direction = AppModelDirections.first(for: brief) else { return nil }
        return (direction, brief.directions.first)
    }

    /// A direction chip was clicked: Claude writes from it.
    func pickDirection(_ label: String) async {
        await write(direction: label, chip: label)
    }

    /// Return in "or type a line": Claude writes from the line.
    /// Nothing happens while the blank still says what the reply in the box was written from: that reply is already written,
    /// and may have been changed by hand since.
    func writeFromLine() async {
        let line = draft.line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty, !lineIsWritten else { return }
        await write(direction: line, chip: nil)
    }

    /// True while the blank says what the reply in the box was written from, so writing from it again would add nothing.
    var lineIsWritten: Bool {
        guard let from = draft.writtenFrom, !draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        return draft.line.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(from) == .orderedSame
    }

    /// A chip's words as they read after "saying": "Yes, Friday works" becomes "yes, Friday works". A word in capitals ("OK",
    /// "I'll") keeps its capital.
    static func inSentence(_ words: String) -> String {
        let trimmed = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first, first.isUppercase else { return trimmed }
        let firstWord = trimmed.prefix { $0.isLetter }
        if firstWord == "I" || (firstWord.count > 1 && firstWord.allSatisfy(\.isUppercase)) { return trimmed }
        return first.lowercased() + trimmed.dropFirst()
    }

    private func write(direction: String, chip: String?) async {
        guard let key = openKey, pane == .draft, !draft.sending else { return }
        cancelDraftWork?()
        cancelDraftWork = nil
        draftGeneration += 1
        let generation = draftGeneration
        draft.direction = chip
        // The sentence's blank always shows what a chip-written reply came from, in the sentence's own case.
        if let chip { draft.line = Self.inSentence(chip) }
        let from = draft.line.trimmingCharacters(in: .whitespacesAndNewlines)
        // Words the user typed or changed would be lost: keep them, and offer them back.
        let typed = draft.text
        if draftHasWords, typed != draft.written {
            showToast("Writing a new reply", action: "Undo", duration: undoTime) { [weak self] in
                guard let self, self.openKey == key, self.pane == .draft, !self.draft.sending else { return }
                self.cancelDraftWork?()
                self.cancelDraftWork = nil
                self.draftGeneration += 1
                self.draft.writing = false
                self.draft.error = nil
                self.draft.text = typed
                self.draft.written = nil
            }
        }
        draft.writing = true
        draft.adjusting = nil
        draft.error = nil
        draft.text = ""
        let facts = row(key).map { calendarFacts(for: $0).facts } ?? []
        let service = self.service
        let work = Task { try await service.draft(threadKey: key, direction: direction, facts: facts) }
        cancelDraftWork = { work.cancel() }
        defer { if generation == draftGeneration { cancelDraftWork = nil } }
        do {
            let text = try await work.value
            guard generation == draftGeneration, pane == .draft, openKey == key else { return }
            // With a signature set, it is the one sign-off: the model's name under its closing phrase gives way to it.
            let signed = signedDraft(text, accountID: row(key)?.thread.accountID)
            draft.text = signed
            draft.written = signed
            draft.writtenFrom = from
            draft.writing = false
        } catch {
            guard generation == draftGeneration, pane == .draft, openKey == key else { return }
            draft.writing = false
            if error is CancellationError { return }
            // The box was emptied for the draft: the signature goes back, so a failed draft leaves the reply as it was opened.
            if draft.text.isEmpty, let account = row(key)?.thread.accountID { draft.text = SignatureText.attach("", signature: signature(account)) }
            Log.failure("draft", "a reply was not written", error)
            draft.error = "Couldn't write this: \(error.localizedDescription) You can still type the reply yourself."
        }
    }

    var canSend: Bool {
        pane == .draft && openKey != nil && sendingKey == nil && !draft.sending && !draft.writing && draftHasWords
            && ComposeFile.total(draft.files) <= ComposeFile.refuseBytes && !draft.maySent
    }

    /// Send anyway, from the line that says no file is attached or the line that says the reply may already have gone.
    func sendReplyAnyway() async {
        draft.maySent = false
        draft.sendAnyway = true
        await sendReply()
    }

    /// Send, from the button or Command-Return: the only thing that sends a reply. Words that mention a file with none attached
    /// stop it once, with a line asking. With `sendHold` set the pane closes and the reply waits that long, with Undo, before it
    /// goes; offline it is kept and nothing is sent.
    func sendReply() async {
        guard canSend, let key = openKey else { return }
        // Someone wrote on the thread while this reply was open. It stops once, so the newer message is read first; the reply
        // then answers that message, and the people it goes to are the ones the pane now shows.
        if let answering = draft.answering, let newest = row(key)?.thread.lastIncoming, newest.id != answering {
            draft.answering = newest.id
            draft.newerSince = false
            draft.error = Self.newerWords(from: newest.from.name ?? newest.from.email)
            return
        }
        if !draft.sendAnyway, draft.files.isEmpty, AttachmentCheck.mentions(draft.text) {
            draft.missingAttachment = true
            return
        }
        draft.missingAttachment = false
        draft.sendAnyway = false
        let body = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let reply = OutgoingReply(threadKey: key, body: body, replyAll: draft.replyAll, attachments: draft.files.compactMap(\.localURL),
                                  answering: draft.answering)
        if isOffline {
            keepDraft(draftAsParked, for: key)
            draft.error = "You are offline. Your reply is kept."
            return
        }
        guard sendHold == .zero else {
            holdReply(reply)
            return
        }
        sendingKey = key
        draft.sending = true
        draft.error = nil
        draftGeneration += 1
        await runTrackedDelivery(reply, held: nil)
    }

    @discardableResult
    private func runTrackedDelivery(_ reply: OutgoingReply, held: HeldSend?) async -> Bool {
        let id = UUID()
        let task = Task<Bool, Never> { @MainActor in
            defer { self.inFlightDeliveryTasks[id] = nil }
            return await self.deliverReply(reply, held: held)
        }
        inFlightDeliveryTasks[id] = Task { _ = await task.value }
        return await task.value
    }

    /// Hands the reply to the provider: the one place a reply is sent, reached only from Send (at once, when its hold ends, or
    /// on quit during the hold). A held reply that fails comes back in its pane, or is kept and said so. Returns true when sent.
    @discardableResult
    private func deliverReply(_ reply: OutgoingReply, held: HeldSend?) async -> Bool {
        let key = reply.threadKey
        let name = held?.name ?? row(key).map { replyWords($0).sendTo }
        let answered = row(key)
        do {
            try await service.send(reply)
            if let answered { noteSentReply(reply, to: answered) }
            if held == nil {
                sendingKey = nil
                parkedDrafts[key] = nil
            } else if parkedDrafts[key] == held?.kept {
                parkedDrafts[key] = nil
            }
            if openKey == key, held == nil || pane == .none {
                if held == nil {
                    pane = .none
                    openDraftAccountID = nil
                    draft = DraftState()
                }
                if let link = link(key), !link.done { donePromptKey = key } else { nextPromptKey = key }
            }
            showSentToast(name.map { "Sent to \($0)" } ?? "Sent", key: key)
            if held == nil { releaseFocus() }
            labelLoadedAt[.sent] = nil
            leftDone[key] = now
            if filter == .sent { Task { await loadSent(force: true) } }
            return true
        } catch {
            // Three different endings. Refused: safe to send again. Held back for a newer message: read it, then send. No clear
            // answer: it may have gone, so nothing here says "Not sent" and Send is off until he says to send anyway.
            let failure = SendFailure.from(error)
            var kept = held?.kept
            let message: String
            switch failure {
            case .notSent(let why):
                message = "Not sent: \(why)"
            case .newerMessage(let id, let from):
                message = "Not sent. " + Self.newerWords(from: from)
                kept?.answering = id
                Task { await refresh() }
            case .unknown(let why):
                message = Self.maySentWords + " (\(why))"
                kept?.maySent = true
            }
            if let kept {
                keepDraft(kept, for: key)
                if mailInUse, !compose.isOpen, openKey == key, pane == .none {
                    startDraft()
                    draft.answering = kept.answering ?? draft.answering
                    draft.newerSince = false
                    if case .unknown(let why) = failure { draft.error = why } else { draft.error = message }
                } else {
                    showToast("\(message) Your reply is kept.", action: "Open", duration: .seconds(8), offer: true) { [weak self] in self?.resumeReply(key) }
                }
                return false
            }
            sendingKey = nil
            if openKey == key && pane == .draft {
                draft.sending = false
                draft.error = message
                if case .newerMessage(let id, _) = failure { draft.answering = id }
                // The line under the box says it may have sent; the red line keeps only why.
                if case .unknown(let why) = failure { draft.maySent = true; draft.error = why }
            } else {
                showToast(message)
            }
            return false
        }
    }

    /// Said when a send ends with no clear answer. It never says "Not sent", because that may not be true.
    static let maySentWords = "This may have sent. Check Sent before sending it again."

    /// Said when a reply is held back because someone wrote on the thread after it was written.
    static func newerWords(from name: String?) -> String {
        "\(name ?? "Someone") wrote again on this thread. Read it, then send."
    }

    /// Closes the pane and holds the reply for `sendHold` with an Undo that counts down.
    private func holdReply(_ reply: OutgoingReply) {
        let key = reply.threadKey
        let kept = draftAsParked
        let name = row(key).map { replyWords($0).sendTo } ?? "them"
        parkedDrafts[key] = nil
        pane = .none
        draft = DraftState()
        draftGeneration += 1
        holdCounter += 1
        let id = holdCounter
        let wait = sendHold
        let task = Task { [weak self] in
            try? await Task.sleep(for: wait)
            guard !Task.isCancelled, let self else { return }
            await self.sendHeld(id)
        }
        let toast = showToast("Sending to \(name)", action: "Undo", duration: wait, countdown: true) { [weak self] in self?.undoSend(id) }
        heldSends.append(HeldSend(id: id, key: key, reply: reply, kept: kept, name: name, task: task, toast: toast))
        releaseFocus()
    }

    /// Sends a held reply now: its time is up, or the app is quitting. Returns true when sent.
    @discardableResult
    func sendHeld(_ id: Int) async -> Bool {
        guard let index = heldSends.firstIndex(where: { $0.id == id }) else { return false }
        let held = heldSends.remove(at: index)
        held.task.cancel()
        dropToast(held.toast)
        deliveringSends[held.key] = held.kept
        // In a task of its own. When the hold's timer brings the reply here, the cancel above lands on the very task that is
        // running, and a send made inside a cancelled task is called off by anything that honours cancellation (a network call).
        let sent = await runTrackedDelivery(held.reply, held: held)
        deliveringSends[held.key] = nil
        return sent
    }

    /// Undo on "Sending to Maren": nothing is sent, and the reply pane opens again with the same words, people and files.
    func undoSend(_ id: Int) {
        guard let index = heldSends.firstIndex(where: { $0.id == id }) else { return }
        let held = heldSends.remove(at: index)
        held.task.cancel()
        dropToast(held.toast)
        // The pane may be open on this thread again, with a reply he started since. Closing it first keeps those words; putting
        // the undone reply in after that would drop them, so the two are joined, the undone one first.
        if openKey == held.key, pane != .none { closePane() }
        var kept = held.kept
        if let since = parkedDrafts[held.key], since.text != kept.text {
            kept.text += "\n\n" + since.text
            kept.files += since.files.filter { file in !kept.files.contains(file) }
        }
        keepDraft(kept, for: held.key)
        resumeReply(held.key)
    }

    // MARK: Quit and sleep

    /// True while something is waiting to reach the provider: a held or in-flight send, an archive or batch in its Undo time
    /// or committing, a calendar delete or write, or a scheduled send currently delivering.
    var hasPending: Bool {
        !heldSends.isEmpty || sendingKey != nil || !deliveringKeys.isEmpty || !inFlightDeliveryTasks.isEmpty
            || compose.isHolding || compose.sending || compose.delivering != nil
            || scheduled.items.contains { $0.state == .sending }
            || pendingArchive != nil || pendingBatch != nil || !archivingKeys.isEmpty || !inFlightArchiveTasks.isEmpty
            || calendar.hasPending
    }

    /// Runs `work`, returning when it is done or when `cap` has passed, whichever is first. Cancels the sleep timer as soon
    /// as `work` finishes so timers never leak; optionally cancels `work` on timeout. Quit uses it so a send that hangs
    /// can't hold the app open; what hasn't gone by then is still in the drafts file.
    static func run(within cap: Duration, cancelOnTimeout: Bool = false, _ work: @escaping @MainActor () async -> Void) async {
        final class State: @unchecked Sendable {
            var done = false
            var workTask: Task<Void, Never>?
            var timerTask: Task<Void, Never>?
        }
        let state = State()
        await withCheckedContinuation { (finished: CheckedContinuation<Void, Never>) in
            @MainActor func finish(timedOut: Bool) {
                guard !state.done else { return }
                state.done = true
                state.timerTask?.cancel()
                if timedOut && cancelOnTimeout { state.workTask?.cancel() }
                finished.resume()
            }
            state.workTask = Task { @MainActor in
                await work()
                finish(timedOut: false)
            }
            state.timerTask = Task { @MainActor in
                try? await Task.sleep(for: cap)
                finish(timedOut: true)
            }
        }
    }

    /// Sends every held reply and new email now.
    func flushSends() async {
        for held in heldSends { await sendHeld(held.id) }
        await compose.flushHeld()
    }

    /// On quit: sends first, then the archive and the Archive all batch waiting out their Undo (and any already committing),
    /// then the calendar's deletes and writes. A send that fails is kept in the drafts file.
    func flushPending() async {
        await flushSends()
        while !inFlightDeliveryTasks.isEmpty {
            let active = Array(inFlightDeliveryTasks.values)
            for task in active { await task.value }
        }
        if let pending = pendingArchive {
            pending.task.cancel()
            dropToast(pending.toast)
            pendingArchive = nil
            for key in pending.keys { await commitArchive(key) }
        }
        if let pending = pendingBatch {
            pending.task.cancel()
            dropToast(pending.toast)
            pendingBatch = nil
            await commitBatch(pending.keys)
        }
        while !inFlightArchiveTasks.isEmpty {
            let active = Array(inFlightArchiveTasks.values)
            for task in active { await task.value }
        }
        await calendar.flushPending()
        saveDraftsNow()
    }

    // MARK: Done prompt

    /// "Mark done": the only place a task is completed.
    func markTaskDone() async {
        guard let key = donePromptKey, !completing else { return }
        completing = true
        do {
            try await service.completeTask(threadKey: key)
            if var done = link(key) {
                done.done = true
                recentLinks[key] = done
            }
            donePromptKey = nil
            showToast("Marked done in \(todoName)")
        } catch {
            if openKey == key { actionError = "Not marked done: \(error.localizedDescription)" } else { showToast("Not marked done: \(error.localizedDescription)") }
        }
        completing = false
    }

    /// "Not yet": the task stays open.
    func notYet() {
        donePromptKey = nil
    }

    // MARK: Archive, refresh, web

    /// Archive (E): the open email, or the selected row in the inbox. Never deletes.
    /// Archives `target`, or the open email, or the selected row. The row leaves the list at once and the next email takes its
    /// place; if the provider refuses, the row comes back and the failure is stated.
    func archive(_ target: String? = nil) async {
        guard let key = target ?? openKey ?? selectedKey,
              !hiddenKeys.contains(key), !archivingInFlight.contains(key),
              sendingKey == nil, row(key) != nil, !isArchived(key) else { return }
        let wasOpen = openKey == key
        if wasOpen && pane != .none { return }
        archivingInFlight.insert(key)
        defer { archivingInFlight.remove(key) }
        // A reply held for Undo send on this thread goes first, so the archive never strands it.
        if let held = heldSends.first(where: { $0.key == key }) {
            let sent = await sendHeld(held.id)
            guard sent else { return }
            // Re-check state after suspending: a failed send or concurrent action may have opened a pane or already archived it.
            guard !hiddenKeys.contains(key), sendingKey == nil, row(key) != nil, !isArchived(key) else { return }
            if openKey == key && pane != .none { return }
        }
        let stillOpen = openKey == key
        actionError = nil
        let keys = navigable.map(\.id)
        var next: String?
        if let index = keys.firstIndex(of: key) {
            next = index + 1 < keys.count ? keys[index + 1] : (index > 0 ? keys[index - 1] : nil)
        }
        hiddenKeys.insert(key)
        archivingKeys.insert(key)
        archiving = true
        if stillOpen {
            if pane != .none { closePane() }
            openedRow = nil
            donePromptKey = nil
            screen = .inbox
            if let next, opensNextAfterArchive { open(next) } else { selectedKey = next }
        } else if selectedKey == key {
            selectedKey = next
        }
        let name = row(key)?.senderName
        guard archiveGrace != .zero else {
            showToast("Archived")
            releaseFocus()
            await commitArchive(key)
            return
        }
        // An archive still waiting joins this one under one Undo, so its Undo is never lost.
        var keysWaiting = [key]
        var opened: String? = wasOpen ? key : nil
        if let earlier = pendingArchive {
            earlier.task.cancel()
            dropToast(earlier.toast)
            keysWaiting = earlier.keys + [key]
            opened = opened ?? earlier.opened
            pendingArchive = nil
        }
        let grace = archiveGrace
        let waiting = keysWaiting
        let task = Task { [weak self] in
            try? await Task.sleep(for: grace)
            guard !Task.isCancelled, let self, self.pendingArchive?.keys == waiting else { return }
            self.pendingArchive = nil
            for key in waiting { await self.commitArchive(key) }
        }
        // Stays in archivingKeys for the whole wait, so a sync in between doesn't bring the row back.
        let words = waiting.count == 1 ? (name.map { "Archived \($0)" } ?? "Archived") : "\(waiting.count) archived"
        let toast = showToast(words, action: "Undo", duration: grace + .milliseconds(400)) { [weak self] in self?.undoArchive() }
        pendingArchive = (waiting, opened, task, toast)
        releaseFocus()
    }

    /// Sends the archive to the provider. If it refuses, the row comes back and the failure is stated.
    private func commitArchive(_ key: String) async {
        let id = UUID()
        let task = Task { @MainActor in
            defer { self.inFlightArchiveTasks[id] = nil }
            do {
                try await self.service.archive(threadKey: key)
            } catch {
                self.hiddenKeys.remove(key)
                self.actionError = "Not archived: \(error.localizedDescription)"
                self.showToast("Couldn't archive. It's back in your inbox.")
            }
            self.archivingKeys.remove(key)
            self.archiving = !self.archivingKeys.isEmpty
        }
        inFlightArchiveTasks[id] = task
        await task.value
    }

    /// Takes back every archive still waiting out its grace time: the rows return, the last one selected, and the email that was
    /// open is open again.
    func undoArchive() {
        guard let pending = pendingArchive else { return }
        pending.task.cancel()
        dropToast(pending.toast)
        pendingArchive = nil
        hiddenKeys.subtract(pending.keys)
        archivingKeys.subtract(pending.keys)
        archiving = !archivingKeys.isEmpty
        selectedKey = pending.opened ?? pending.keys.last
        if let opened = pending.opened { open(opened) }
        showToast("Back in your inbox")
    }

    var canUndoArchive: Bool { pendingArchive != nil }

    // MARK: Archive all receipts and newsletters

    /// The batch waiting out its Undo time. Quitting during the wait leaves every one of them in the inbox.
    private var pendingBatch: (keys: [String], task: Task<Void, Never>, toast: Int)?
    /// A batch's Undo when Settings' "Undo stays for" is untouched. It follows `undoTime`, as one archive does.
    static let batchGrace: Duration = AppModel.undoGrace

    /// Archive all: every receipt and newsletter the list is showing leaves in one go (with a search or the Unread filter on,
    /// only the ones that match). Nothing reaches the mailbox until the Undo time has passed. Never deletes.
    func archiveAllBulk() async {
        var keys = groups.bulk.map(\.id).filter { !hiddenKeys.contains($0) }
        // The open email stays if something is being written on it.
        if let open = openKey, pane != .none { keys.removeAll { $0 == open } }
        guard !keys.isEmpty, sendingKey == nil else { return }
        actionError = nil
        // An earlier batch goes through now, and its Undo with it. A single archive waiting keeps its own Undo.
        if let earlier = pendingBatch {
            earlier.task.cancel()
            dropToast(earlier.toast)
            pendingBatch = nil
            Task { await commitBatch(earlier.keys) }
        }
        hiddenKeys.formUnion(keys)
        archivingKeys.formUnion(keys)
        archiving = true
        if let open = openKey, keys.contains(open) {
            openedRow = nil
            donePromptKey = nil
            screen = .inbox
        }
        if let selected = selectedKey, keys.contains(selected) { selectedKey = navigable.first?.id }
        let words = keys.count == 1 ? "Archived 1 receipt or newsletter" : "Archived \(keys.count) receipts and newsletters"
        guard archiveGrace != .zero else {
            let failed = await commitBatch(keys)
            if failed == 0 { showToast(words) }
            return
        }
        let grace = undoTime
        let task = Task { [weak self] in
            try? await Task.sleep(for: grace)
            guard !Task.isCancelled, let self, self.pendingBatch?.keys == keys else { return }
            self.pendingBatch = nil
            await self.commitBatch(keys)
        }
        let toast = showToast(words, action: "Undo", duration: grace + .milliseconds(400)) { [weak self] in self?.undoBatch() }
        pendingBatch = (keys, task, toast)
    }

    /// Sends each archive to the provider, one after another. Any it refuses come back, and the count is stated.
    @discardableResult
    private func commitBatch(_ keys: [String]) async -> Int {
        let id = UUID()
        let task = Task<Int, Never> { @MainActor in
            defer { self.inFlightArchiveTasks[id] = nil }
            var failed = 0
            for key in keys {
                do {
                    try await self.service.archive(threadKey: key)
                } catch {
                    failed += 1
                    self.hiddenKeys.remove(key)
                }
                self.archivingKeys.remove(key)
            }
            self.archiving = !self.archivingKeys.isEmpty
            if failed > 0 {
                self.showToast(failed == 1 ? "1 couldn't be archived and is back in your inbox." : "\(failed) couldn't be archived and are back in your inbox.", duration: .seconds(4))
            }
            return failed
        }
        inFlightArchiveTasks[id] = Task { _ = await task.value }
        return await task.value
    }

    /// Takes back a batch still waiting out its Undo time: every row returns.
    func undoBatch() {
        guard let pending = pendingBatch else { return }
        pending.task.cancel()
        dropToast(pending.toast)
        pendingBatch = nil
        hiddenKeys.subtract(pending.keys)
        archivingKeys.subtract(pending.keys)
        archiving = !archivingKeys.isEmpty
        showToast("Back in your inbox")
    }

    /// True in the two-pane window, false when the window shows one pane at a time. The window says so.
    var advanceAfterArchive = true

    /// Archiving or snoozing the open email opens the next one, by Settings' "After archiving": automatic is the next email in
    /// the two-pane window and the list in a narrow one.
    var opensNextAfterArchive: Bool {
        switch preferences.afterArchive {
        case .automatic: advanceAfterArchive
        case .nextEmail: true
        case .backToList: false
        }
    }

    /// Opens the email and its reply pane. From a row's menu.
    func reply(to key: String) {
        open(key)
        if openKey == key { startDraft() }
    }

    /// Opens the email and its Make task strip. From a row's menu.
    func makeTask(for key: String) async {
        open(key)
        if openKey == key, link(key) == nil { await startTask() }
    }

    func focusSearch() { searchFocusTick += 1 }

    /// How long a refresh may take before the list says it could not check for mail.
    var refreshTimeout: Duration = .seconds(30)
    /// The last refresh ran past `refreshTimeout`: a banner says so, with Try again.
    var refreshTimedOut = false

    func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        refreshGeneration += 1
        let generation = refreshGeneration
        var finished = false
        let service = self.service
        await Self.run(within: refreshTimeout) { [weak self] in
            await service.refreshNow()
            finished = true
            // A refresh that lands late clears the banner only if no newer refresh has started since.
            if let self, self.refreshGeneration == generation { self.refreshTimedOut = false }
        }
        if !finished { refreshTimedOut = true }
        // Cmd-R asks Gmail again for the list on show; in Archived that is the Archived list too.
        if filter == .archived { await loadArchived() }
        if let list = filter.list {
            await Self.run(within: refreshTimeout, cancelOnTimeout: true) { [weak self] in
                await self?.loadLabel(list, force: true)
            }
        }
        if filter == .left { await lookForLeft(force: true) }
        if let labelKey = selectedLabelKey {
            await loadUserLabel(labelKey, force: true)
        }
    }

    var webLabel: String? {
        guard let row = openRow, row.thread.webURL != nil else { return nil }
        return row.account.kind == .gmail ? "Open in Gmail" : "Open in Outlook"
    }

    func openInWeb() {
        guard let url = openRow?.thread.webURL else { return }
        openURL(url)
    }

    // MARK: What applies now, for the menus

    /// The mail row a menu item acts on: the open email, or the row picked with the keys.
    private var menuRow: InboxRow? { mailInUse && !compose.isOpen ? actionKey.flatMap(row) : nil }
    private var menuRowIsFree: Bool { menuRow.map { openKey != $0.id || pane == .none } ?? false }

    var canReply: Bool { mailInUse && !compose.isOpen && openKey != nil && pane == .none && sendingKey == nil }
    var canForward: Bool { menuRowIsFree && sendingKey == nil }
    var canMakeTaskNow: Bool { canReply && canMakeTask }
    var canAddToCalendar: Bool { canReply && openRow?.event == nil && !(openKey.map(addingEvent.contains) ?? false) }
    var canArchive: Bool { menuRowIsFree && sendingKey == nil && !(menuRow.map { isArchived($0.id) || hiddenKeys.contains($0.id) } ?? true) }
    var canSnooze: Bool { canArchive }
    var canStar: Bool { menuRow != nil }
    var canMarkUnread: Bool { menuRowIsFree && menuRow?.thread.isUnread == false && sendingKey == nil }
    /// Mark as handled on an email in Needs you, or Mark as not handled on one he marked.
    var canToggleHandled: Bool { menuRowIsFree && (menuRow.map { canToggleHandled($0.id) } ?? false) }
    /// The Message menu's word for what H does to the picked email now.
    var handledMenuWord: String { menuRow?.isHandled == true ? Verb.markNotHandled : Verb.markHandled }
    var canMoveToInbox: Bool { canReply && (openKey.map(movesToInbox) ?? false) }
    var canOpenInWeb: Bool { mailInUse && !compose.isOpen && webLabel != nil }
    var canStepEmail: Bool { mode == .mail && !compose.isOpen && pane == .none && !navigable.isEmpty }

    /// Next or previous email, from the View menu: moves the pick, and opens it when an email is already open.
    func stepEmail(_ step: Int) {
        guard canStepEmail else { return }
        let reading = screen != .inbox
        moveSelection(by: step)
        if reading { openSelected() }
    }

    /// Snooze from the Message menu: opens the snooze menu on what it acts on.
    func snoozeFromMenu() {
        guard canSnooze, let key = menuRow?.id else { return }
        openSnoozeMenu(key)
    }

    // MARK: Command bar

    func openCommandBar() {
        guard setup == nil else { return }
        commandQuery = ""
        commandSelection = 0
        commandOpen = true
    }

    func closeCommandBar() {
        commandOpen = false
        commandQuery = ""
    }

    func toggleCommandBar() {
        guard setup == nil else { return }
        commandOpen ? closeCommandBar() : openCommandBar()
    }

    /// What the command bar offers: on the calendar side its own actions, dates and events; on the mail side the open email's
    /// actions, the emails, the filters and the rest. Typed words narrow the list.
    /// Cached while `commandOpen` so hover and Up/Down selection changes never rebuild the list.
    var commandItems: [CommandItem] {
        if commandOpen {
            let key = CommandCacheKey(
                mode: mode,
                query: commandQuery,
                mailVersion: commandVersion,
                composeEmpty: compose.isEmpty,
                showsCalendar: calendarIsOn,
                showsTasks: tasksIsOn,
                calendarFormKept: calendar.formKept,
                calendarPeriod: calendar.periodStart,
                calendarSpan: calendar.span,
                calendarCounts: calendar.events.count &* 1009 &+ calendar.calendars.count &* 31 &+ calendar.hidden.count,
                projectsCount: projects.projects.count,
                projectsScreen: projects.screen,
                projectsDirection: projects.direction,
                nowMinute: Int(now.timeIntervalSince1970 / 60),
                writingToolsKey: "\(isWritingMessage)|\(snippets.items.count)|\(calendarSets.sets.count)|\(preferences.secondTimeZone.preference)"
            )
            if let cached = cachedCommand, cached.key == key { return cached.items }
            let computed = buildCommandItems()
            cachedCommand = (key, computed)
            return computed
        }
        return buildCommandItems()
    }

    private func buildCommandItems() -> [CommandItem] {
        var items: [CommandItem] = switch mode {
        case .calendar: calendarCommandItems
        case .tasks: tasksCommandItems
        case .mail: mailCommandItems
        case .home: homeCommandItems
        }
        // Typed words that say when make a new event from any side; the calendar's own list places it itself.
        if mode != .calendar, let quick = quickAddCommandItem {
            if case .searchAll = items.last?.action { items.insert(quick, at: items.count - 1) } else { items.append(quick) }
        }
        // Theme & setup entries go before the last "Search all mail for…", which always comes last.
        let extras = themeCommandItems(query: commandQuery) + ftueCommandItems(query: commandQuery)
        if case .searchAll = items.last?.action { items.insert(contentsOf: extras, at: items.count - 1) } else { items += extras }
        return items
    }

    private var mailCommandItems: [CommandItem] {
        var items: [CommandItem] = []
        if let key = openKey, mode == .mail, let open = row(key) {
            if link(key) == nil { items.append(CommandItem(id: "make-task", label: "Add task from this email", hint: "T", action: .makeTask, search: "")) }
            items.append(CommandItem(id: "draft", label: "Draft reply", hint: "R", action: .draftReply, search: ""))
            if !isArchived(key) { items.append(CommandItem(id: "archive", label: "Archive", hint: "E", action: .archive, search: "")) }
            items.append(CommandItem(id: "back", label: "Back to inbox", hint: "Esc", action: .back, search: ""))
            items.append(CommandItem(id: "forward", label: "Forward", hint: "F", action: .forward, search: "send on fwd"))
            items.append(CommandItem(id: "star", label: open.thread.isStarred ? "Remove star" : "Star", hint: "S", action: .star, search: "star flag"))
            items.append(CommandItem(id: "labels", label: "Labels…", hint: "L", action: .openLabelPicker, search: "label tag categorize organize"))
            items.append(CommandItem(id: "unread", label: "Mark as unread", hint: "U", action: .unread, search: "unread new"))
            if canToggleHandled(key) {
                items.append(CommandItem(id: "handled", label: open.isHandled ? Verb.markNotHandled : Verb.markHandled, hint: "H", action: .handled,
                                         search: "done handled dismiss no reply needed"))
            }
            if !isArchived(key) {
                for option in snoozeOptions {
                    items.append(CommandItem(id: "snooze-\(option.label)", label: "Snooze until \(option.label.lowercased())", hint: SnoozeTimes.words(option.date, now: now),
                                             action: .snooze(option.date, option.label), search: "snooze later hide"))
                }
            }
        }
        // Replies typed and left, so one is never forgotten.
        for key in parkedDrafts.keys.sorted() where key != openKey || pane != .draft {
            guard let row = row(key) else { continue }
            items.append(CommandItem(id: "resume-\(key)", label: "Go on with your reply to \(row.senderName)", hint: "", action: .resumeReply(key),
                                     search: "draft reply kept \(row.thread.subject)"))
        }
        let refresh = CommandItem(id: "refresh", label: "Refresh", hint: "⌘R", action: .refresh, search: "sync fetch")
        // With an email open its actions lead; with none, the emails do, so ⌘K then Return opens the top one.
        if openKey != nil && mode == .mail { items.append(refresh) }
        let groups = self.allGroups
        for row in groups.main + groups.fyi + groups.bulk {
            let sender = row.thread.lastIncoming?.from.displayName ?? row.account.label
            let label = freshBrief(row)?.ask ?? "\(sender): \(row.thread.subject)"
            items.append(CommandItem(id: "open-\(row.id)", label: label, hint: sender, action: .open(row.id),
                                     search: "\(sender) \(row.thread.subject) \(row.account.label)"))
        }
        if openKey == nil || mode != .mail { items.append(refresh) }
        let query = commandQuery.trimmingCharacters(in: .whitespaces)
        items.append(filter == .unread
            ? CommandItem(id: "filter", label: "Show all mail", hint: "", action: .filterAll, search: "filter unread")
            : CommandItem(id: "filter", label: "Show only unread", hint: "", action: .filterUnread, search: "filter unread"))
        if filter != .left {
            items.append(CommandItem(id: "filter-left", label: "Anything left?", hint: "", action: .filter(.left),
                                     search: "waiting on you reply owe unanswered no reply unsent drafts loose ends inbox zero filter list"))
        }
        for other in [ListFilter.important, .starred, .snoozed, .scheduled, .sent, .archived] where other != filter {
            items.append(CommandItem(id: "filter-\(other.rawValue)", label: "Show \(other.rawValue.lowercased())", hint: "", action: .filter(other),
                                     search: "filter list \(other.rawValue)"))
        }
        for label in visibleLabels {
            items.append(CommandItem(id: "label-filter-\(label.key)", label: "Label: \(label.name)", hint: selectedLabelKey == label.key ? "Active" : "",
                                     action: .filterLabel(label.key), search: "label filter tag \(label.name)"))
        }
        items.append(CommandItem(id: "bulk", label: bulkOpen ? "Hide receipts and newsletters" : "Show receipts and newsletters", hint: "",
                                 action: .toggleBulk, search: "receipts newsletters fold"))
        items.append(CommandItem(id: "new-email", label: compose.isEmpty ? "New email" : "Go on with your new email", hint: "⌘N", action: .newEmail, search: "new email compose write unsent"))
        if calendarIsOn {
            let verb = isWritingMessage ? "Insert" : "Copy"
            for choice in [FreeTimes.RangeChoice.nextThreeWorkdays, .todayAndTomorrow, .thisWeek, .nextWeek] {
                items.append(CommandItem(id: "free-\(choice.rawValue)", label: "\(verb) free times: \(choice.shortTitle)", hint: "",
                                         action: .shareFreeTimes(choice), search: "availability free times slots schedule share calendar"))
            }
        }
        for snippet in snippets.items {
            let verb = isWritingMessage ? "Insert" : "Copy"
            items.append(CommandItem(id: "snippet-\(snippet.id)", label: "\(verb) snippet: \(snippet.name)", hint: snippet.shortcut,
                                     action: .useSnippet(snippet.id), search: "snippet template blurb \(snippet.name) \(snippet.shortcut)"))
        }
        if !groups.bulk.isEmpty {
            items.append(CommandItem(id: "archive-bulk", label: "Archive all receipts and newsletters", hint: "", action: .archiveBulk, search: "archive all receipts newsletters clear"))
        }
        if showsHome { items.append(showHomeItem) }
        if calendarIsOn { items.append(showCalendarItem) }
        if tasksIsOn { items.append(showTasksItem) }
        if calendar.formKept, calendarIsOn {
            items.append(CommandItem(id: "resume-event", label: "Go on with your event", hint: "", action: .showCalendar, search: "event form kept"))
        }
        items.append(CommandItem(id: "keys", label: "Keys", hint: "?", action: .keys, search: "keyboard shortcuts help"))
        items = CommandItem.grouped(items)
        let words = query.lowercased()
        guard !words.isEmpty else { return items }
        // Whatever was typed can always be looked for in all of Gmail, last, after what the bar itself has.
        return items.filter { "\($0.label) \($0.hint) \($0.search)".lowercased().contains(words) }
            + [CommandItem(id: "search-all", label: "Search all mail for “\(query)”", hint: "Return", action: .searchAll(query), search: query)]
    }

    func moveCommand(by step: Int) {
        let count = commandItems.count
        guard count > 0 else { return }
        commandSelection = min(count - 1, max(0, commandSelection + step))
    }

    func runSelectedCommand() async {
        let items = commandItems
        guard items.indices.contains(commandSelection) else { return }
        await run(items[commandSelection])
    }

    func run(_ item: CommandItem) async {
        closeCommandBar()
        // Each item acts on its own side, which comes forward first so the change is in sight. Refresh and Keys stay put.
        switch item.action {
        case .refresh, .keys, .showMail, .showCalendar, .showTasks, .showHome, .theme, .accentColour, .restartFTUE, .shareFreeTimes, .useSnippet: break
        default:
            if item.action.isCalendar { show(.calendar) } else if item.action.isTasks { show(.tasks) } else if mode != .mail { show(.mail) }
        }
        switch item.action {
        case .makeTask: await startTask()
        case .draftReply: startDraft()
        case .archive: await archive()
        case .back: closePane(); back()
        case .refresh:
            switch mode {
            case .calendar: await calendar.refresh()
            case .tasks: await projects.refresh()
            case .mail: await refresh()
            case .home: await refreshHome()
            }
        case .filterUnread: filter = .unread
        case .filterAll: filter = .all
        case .toggleBulk: toggleBulk()
        case .archiveBulk: Task { await archiveAllBulk() }
        case .newEmail: startCompose()
        case .open(let key): showEmail(key)
        case .star: await toggleStar()
        case .openLabelPicker: openLabelPicker()
        case .filterLabel(let key): selectUserLabel(key)
        case .unread: await toggleUnread()
        case .handled: if let key = openKey { toggleHandled(key) }
        case .forward: forward()
        case .snooze(let until, _): await snooze(until: until)
        case .searchAll(let query):
            listQuery = query
            searchAllMail()
        case .filter(let picked): filter = picked
        case .newEvent: newEvent()
        case .quickAdd(let text): quickAdd(text)
        case .today: calendar.showToday()
        case .stepPeriod(let n): calendar.step(n)
        case .span(let span): calendar.setSpan(span)
        case .toggleCalendar(let id): if let info = calendar.calendars.first(where: { $0.id == id }) { calendar.toggle(info) }
        case .refreshCalendar: await calendar.refresh()
        case .showMail: show(.mail)
        case .showCalendar: show(.calendar)
        case .showTasks: show(.tasks)
        case .showHome: show(.home)
        case .theme(let id): setTheme(id)
        case .accentColour: openSetup(atAccent: true)
        case .restartFTUE: restartFTUE()
        case .openProject(let id): openProject(id)
        case .treeDirection(let axis):
            projects.screen = .tree
            projects.setDirection(axis)
        case .goTo(let day): calendar.show(day)
        case .openEvent(let id): openEvent(id)
        case .keys: toggleKeys()
        case .resumeReply(let key): resumeReply(key)
        case .shareFreeTimes(let range): _ = shareFreeTimes(range)
        case .useSnippet(let id): _ = useSnippet(id)
        case .applyCalendarSet(let id): applyCalendarSet(id)
        case .showAllCalendars: showAllCalendarsWithUndo()
        case .setSecondTimeZone(let zone): setSecondTimeZone(zone)
        }
    }

    /// Opens the email a kept reply belongs to, with the reply as it was left.
    func resumeReply(_ key: String) {
        show(.mail)
        if openKey != key { open(key) } else if pane != .none { closePane() }
        if openKey == key { startDraft() }
    }

    // MARK: Keys

    /// Returns true when the key was used. Async intents run in a task, so the key returns at once.
    @discardableResult
    func handle(_ key: Key, typing: Bool) -> Bool {
        // The setup card has the window to itself: no list key acts behind it.
        if setup != nil { return false }
        // A link's warning answers Esc first: it cancels the click.
        if key == .escape, LinkStatus.shared.pending != nil { LinkStatus.shared.cancel(); return true }
        // The key sheet answers first: Esc or ? closes it, and all other keys are consumed so nothing leaks behind it.
        if keysOpen {
            if key == .escape || (key == .question && !typing) { keysOpen = false }
            return true
        }
        // The command bar owns the window while open: no background shortcut (⌘F, ⌘R, ⌘D, ⌘[, ⌘], ⌘Return, Home keys) may leak behind it.
        if commandOpen {
            switch key {
            case .commandK, .escape: closeCommandBar(); return true
            case .up: moveCommand(by: -1); return true
            case .down: moveCommand(by: 1); return true
            case .returnKey: Task { await runSelectedCommand() }; return true
            case .commandF, .commandR, .commandD, .commandLeftBracket, .commandRightBracket, .commandReturn, .commandShiftReturn:
                return true
            default: return !typing
            }
        }
        if key == .question, !typing { toggleKeys(); return true }
        if key == .commandF { find(); return true }
        if mode == .calendar { return handleCalendar(key, typing: typing) }
        if mode == .tasks { return handleTasks(key, typing: typing) }
        if mode == .home { return handleHome(key, typing: typing) }
        return handleMail(key, typing: typing)
    }

    /// The mail keys: the list, an open email, the reply and a new email. The calendar hands E, S, U, F, R and B here while an
    /// email is beside the week.
    func handleMail(_ key: Key, typing: Bool) -> Bool {
        // Command-Shift-Return opens Send later; its menu answers its own keys while it is open, even with the caret in the box.
        if let used = handleSendLater(key) { return used }
        // The snooze menu answers its own keys while it is open.
        if snoozeMenuKey != nil, !typing, let used = handleSnoozeMenu(key) { return used }
        if followUpMenu.key != nil, !typing, let used = handleFollowUpMenu(key) { return used }
        if labelPickerKey != nil {
            return handleLabelPicker(key, typing: typing)
        }
        if compose.isOpen {
            // Only what the compose pane itself answers; the letter keys that act on mail do nothing while it is open.
            switch key {
            case .escape: compose.close(); return true
            case .commandReturn: Task { if compose.missingAttachment { await compose.sendAnyway() } else { await compose.send() } }; return true
            case .commandK: toggleCommandBar(); return true
            default: return false
            }
        }
        switch key {
        case .commandK: toggleCommandBar(); return true
        case .commandR: Task { await refresh() }; return true
        case .commandZ:
            // Only while a toast offers an Undo; otherwise text fields keep their own undo.
            guard !typing, canRunToast else { return false }
            runToastAction()
            return true
        default: break
        }
        if commandOpen {
            switch key {
            case .up: moveCommand(by: -1)
            case .down: moveCommand(by: 1)
            case .returnKey: Task { await runSelectedCommand() }
            case .escape: closeCommandBar()
            default: return false
            }
            return true
        }
        if key == .escape {
            // While typing in the search field (with no reply/task pane open), Esc clears/folds search without closing the open email.
            if typing, pane == .none {
                searchLeaveTick += 1
                if searching { clearSearch() }
                return true
            }
            escape()
            return true
        }
        if key == .commandReturn {
            guard pane == .draft else { return false }
            Task { if draft.missingAttachment { await sendReplyAnyway() } else { await sendReply() } }
            return true
        }
        if typing { return false }
        if key == .slash { focusSearch(); return true }
        switch screen {
        case .inbox:
            switch key {
            case .up, .k: moveSelection(by: -1)
            case .down, .j: moveSelection(by: 1)
            case .returnKey: openSelected()
            // From the list, E, S, U, F and B act only on a row the keys have picked, never the unseen top one.
            case .e: guard cursorShown else { return false }; Task { await archive() }
            case .s: guard cursorShown else { return false }; Task { await toggleStar() }
            case .u: guard cursorShown else { return false }; Task { await toggleUnread() }
            case .f: guard cursorShown else { return false }; forward()
            case .b: guard cursorShown, let key = selectedKey, !isArchived(key) else { return false }; openSnoozeMenu(key)
            case .l: guard cursorShown, let key = selectedKey else { return false }; openLabelPicker(for: key)
            case .h: guard cursorShown, let key = selectedKey, canToggleHandled(key) else { return false }; toggleHandled(key)
            case .w: guard cursorShown, let key = selectedKey, canRemind(key) || followUp(key) != nil else { return false }; openFollowUpMenu(key)
            case .n: return openNextNeeding()
            default: return false
            }
            return true
        case .email:
            switch key {
            case .up, .k: guard pane == .none else { return false }; moveSelection(by: -1); openSelected()
            case .down, .j: guard pane == .none else { return false }; moveSelection(by: 1); openSelected()
            case .t where pane == .none: Task { await startTask() }
            case .r where pane == .none: startOwnReply()
            case .one: return pickAnswer(number: 1)
            case .two: return pickAnswer(number: 2)
            case .three: return pickAnswer(number: 3)
            case .four: return pickAnswer(number: 4)
            case .e where pane == .none: Task { await archive() }
            case .s where pane == .none: Task { await toggleStar() }
            case .u where pane == .none: Task { await toggleUnread() }
            case .f where pane == .none: forward()
            case .b where pane == .none: guard let key = openKey, !isArchived(key) else { return false }; openSnoozeMenu(key)
            case .l where pane == .none: guard let key = openKey else { return false }; openLabelPicker(for: key)
            case .h where pane == .none: guard let key = openKey, canToggleHandled(key) else { return false }; toggleHandled(key)
            case .w where pane == .none: guard let key = openKey, canRemind(key) || followUp(key) != nil else { return false }; openFollowUpMenu(key)
            case .returnKey where pane == .task: Task { await addTask() }
            case .n where pane == .none: return openNextNeeding()
            default: return false
            }
            return true
        }
    }

    // MARK: Toast

    /// Shows a note. A quiet one takes the place of the last quiet one; one with an action and `run` stays beside it until its own
    /// time is up. Returns its id, so whoever made it can take it down early.
    @discardableResult
    func showToast(_ text: String, action: String? = nil, duration: Duration = .seconds(2.6), countdown: Bool = false, extra: (title: String, run: () -> Void)? = nil,
                   offer: Bool = false, run: (() -> Void)? = nil) -> Int {
        toastCounter += 1
        let id = toastCounter
        let hasAction = run != nil && action != nil
        if !hasAction {
            for old in toasts where old.action == nil { toastRuns[old.id] = nil }
            toasts.removeAll { $0.action == nil }
        }
        toasts.append(Toast(id: id, text: text, action: hasAction ? action : nil, duration: duration, countdown: countdown, extra: hasAction ? extra?.title : nil,
                            offer: hasAction && offer))
        if hasAction { toastRuns[id] = run }
        if hasAction, let extra { toastExtraRuns[id] = extra.run }
        Task { [weak self] in
            try? await Task.sleep(for: duration)
            self?.dropToast(id)
        }
        return id
    }
}

/// The direction an automatic first draft is written from, for a brief alone (the app has the same rule for a row).
enum AppModelDirections {
    static func first(for brief: Brief) -> String? {
        if let first = brief.directions.first { return first }
        return brief.kind == .needsYou ? ReplyDirection.plainAnswer : nil
    }
}
