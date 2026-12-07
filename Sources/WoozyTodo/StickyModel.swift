// The sticky note's live state: today's journal note in the editor, saved as he types to sticky/<day>.md and merged with outside changes, the earlier day he is reading, and the working card's own sticky while it's edited.
import Foundation
import Observation
import WoozyTodoCore

/// The sticky file's own serial queue: stat, read and the locked read-merge-write all happen here, off the main actor.
final class StickyIO: @unchecked Sendable {
    enum Commit: Sendable {
        case saved(String, StickyFile.Stamp?)
        case failed
    }

    struct Read: Sendable {
        let text: String?
        let stamp: StickyFile.Stamp?
    }

    private let queue = DispatchQueue(label: "woozy-todo.sticky", qos: .userInitiated)

    func read(_ file: StickyFile) async -> Read {
        await withCheckedContinuation { done in
            queue.async { done.resume(returning: Read(text: file.read(), stamp: file.stamp())) }
        }
    }

    /// Nil when the file is the version already known.
    func readIfChanged(_ file: StickyFile, since known: StickyFile.Stamp?) async -> Read? {
        await withCheckedContinuation { done in
            queue.async {
                let now = file.stamp()
                done.resume(returning: now == known ? nil : Read(text: file.read(), stamp: now))
            }
        }
    }

    func commit(_ file: StickyFile, base: String, mine: String) async -> Commit {
        await withCheckedContinuation { done in
            queue.async { done.resume(returning: Self.run(file, base: base, mine: mine)) }
        }
    }

    /// The same, waiting for it: only for the quit flush.
    func commitNow(_ file: StickyFile, base: String, mine: String) -> Commit {
        queue.sync { Self.run(file, base: base, mine: mine) }
    }

    /// What opening the journal finds: the old sticky.md moved in (once), today's journal day and its note, and the days with notes.
    struct Opened: Sendable {
        let day: String
        let read: Read
        let days: [String]
    }

    func open(home: URL, now: Date) async -> Opened {
        await withCheckedContinuation { done in
            queue.async {
                _ = try? StickyJournal.migrate(home: home)
                let day = StickyJournal.day(of: now)
                let file = StickyJournal.file(day: day, home: home)
                done.resume(returning: Opened(day: day, read: Read(text: file.read(), stamp: file.stamp()), days: StickyJournal.days(home: home)))
            }
        }
    }

    /// One day's note and the current list of days with notes, for stepping through earlier days.
    func day(_ day: String, home: URL) async -> (text: String, days: [String]) {
        await withCheckedContinuation { done in
            queue.async {
                done.resume(returning: (StickyJournal.file(day: day, home: home).read() ?? "", StickyJournal.days(home: home)))
            }
        }
    }

    private static func run(_ file: StickyFile, base: String, mine: String) -> Commit {
        guard let saved = try? file.commit(base: base, mine: mine) else { return .failed }
        return .saved(saved, file.stamp())
    }
}

/// Which sticky has the keyboard.
enum StickyFocus: Equatable {
    case note
    case task(Int64)
}

/// A line of the note that looks like a task.
struct StickyTaskLine: Equatable {
    let index: Int
    let words: String
}

/// A short quiet line under the note: what Make task did, or why it couldn't.
struct StickyMessage: Equatable {
    let text: String
    let isProblem: Bool
    let token = UUID()
}

@Observable @MainActor
final class StickyNote {
    /// What the editor shows. Changed by his typing (`edited`), by Shift-Return, by Make task, and by a merge with an outside write.
    private(set) var text = ""
    var focus: StickyFocus?
    /// The line under the pointer, and the caret's line while the note has the keyboard. Either can bring the Make task offer.
    var hoverLine: Int?
    var caretLine: Int?
    /// Each line's frame in the editor's visible area (y from its top), as the text view lays it out. The offer sits on its line.
    var lineFrames: [CGRect] = []
    /// The editor's whole text height, so the note grows with its words up to `maxHeight` and then scrolls inside itself.
    var contentHeight: CGFloat = 0
    /// The pointer is on the Make task button itself, so leaving the text for it doesn't take the offer away.
    var offerHovered = false
    var message: StickyMessage?
    /// A Make task is being written.
    var making = false
    /// A working card's sticky just committed, shown until the next read has it.
    var pendingTask: [Int64: String] = [:]
    /// The working card whose sticky is open for editing (its field is on show, even while empty).
    var editingTask: Int64?

    // MARK: Journal state (read only by the sticky's own views)

    /// The journal day the editor writes to. It changes only when he isn't editing (`rollIfDue`), never under his typing.
    private(set) var editingDay = ""
    /// An earlier day he is reading, or nil for today's note.
    private(set) var shownDay: String?
    /// The earlier day's words: read-only.
    private(set) var pastText = ""
    /// Days before the editing day that have a note, oldest first.
    private(set) var pastDays: [String] = []
    /// The reader should take the keyboard when it comes up, because the editor had it when he stepped back.
    var readerWantsFocus = false

    @ObservationIgnored private(set) var file: StickyFile?
    /// The woozy home of a journal (nil for a single fixed file, which tests use).
    @ObservationIgnored private(set) var home: URL?
    /// The clock the journal day is read from. Tests set it.
    @ObservationIgnored var clock: () -> Date = { Date() }
    @ObservationIgnored private var appends = 0
    /// What the file held when last read or written: the merge's common ancestor.
    @ObservationIgnored private var base = ""
    @ObservationIgnored private var stamp: StickyFile.Stamp?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var messageTask: Task<Void, Never>?
    /// A save or read is on the file queue now; another save asked for meanwhile waits for it.
    @ObservationIgnored private var busy = false
    @ObservationIgnored private var saveAgain = false
    /// How long typing waits before a save. Tests shorten it.
    @ObservationIgnored var saveDelay: Duration = .milliseconds(400)
    /// Every file touch (stat, read, lock, merge, write) runs here, never on the main actor. Typing never waits on the lock.
    @ObservationIgnored private let io = StickyIO()

    static let maxHeight: CGFloat = 168
    static let lineHeight: CGFloat = 20

    var lines: [String] { text.components(separatedBy: "\n") }
    var isPast: Bool { shownDay != nil }
    var canStepBack: Bool { StickyJournal.step(from: shownDay ?? editingDay, back: true, in: pastDays) != nil }

    /// Opens the journal in a woozy home: on the file queue, the old sticky.md is moved in, today's note is read and the days listed.
    func attach(home: URL) {
        self.home = home
        busy = true
        let now = clock()
        Task { [weak self] in
            guard let self else { return }
            let opened = await self.io.open(home: home, now: now)
            self.busy = false
            self.switchTo(opened.day, read: opened.read, days: opened.days)
            self.runPendingSave()
        }
    }

    private func switchTo(_ day: String, read: StickyIO.Read, days: [String]) {
        editingDay = day
        if let home { file = StickyJournal.file(day: day, home: home) }
        pastDays = days.filter { $0 < day }
        // He may have typed before the first read landed: the same rule as any outside change.
        take(read.text ?? "", stamp: read.stamp)
    }

    /// The journal day has moved on (4 am) and he isn't editing: the editor moves to the new day's note. Never while the note has the
    /// keyboard, and never with words not yet saved, so nothing he typed ever moves between days.
    func rollIfDue() {
        guard let home, !busy, focus != .note, !editingDay.isEmpty else { return }
        let today = StickyJournal.day(of: clock())
        guard today != editingDay else { return }
        guard text == base, saveTask == nil else {
            save()
            return
        }
        busy = true
        Task { [weak self] in
            guard let self else { return }
            let found = await self.io.day(today, home: home)
            self.busy = false
            guard self.text == self.base, self.focus != .note else { return self.runPendingSave() }
            let file = StickyJournal.file(day: today, home: home)
            self.editingDay = today
            self.file = file
            self.pastDays = found.days.filter { $0 < today }
            self.text = found.text
            self.base = found.text
            self.stamp = nil
            self.hoverLine = nil
            self.caretLine = nil
            self.runPendingSave()
        }
    }

    /// Focus left the note: the moment a waiting day change can happen.
    func focusLeft() {
        save()
        Task { [weak self] in
            await self?.settled()
            self?.rollIfDue()
        }
    }

    // MARK: Earlier days

    /// One step back or forward through the days that have a note; forward from the newest earlier day is today's note again.
    func step(back: Bool) {
        guard let home else { return }
        let from = shownDay ?? editingDay
        guard let target = StickyJournal.step(from: from, back: back, in: pastDays) else {
            if !back { showToday() }
            return
        }
        if shownDay == nil {
            readerWantsFocus = focus == .note
            save()
        }
        Task { [weak self] in
            guard let self else { return }
            let found = await self.io.day(target, home: home)
            self.pastDays = found.days.filter { $0 < self.editingDay || self.editingDay.isEmpty }
            self.pastText = found.text
            self.shownDay = target
            self.hoverLine = nil
        }
    }

    /// Back to today's note, editable.
    func showToday() {
        guard shownDay != nil else { return }
        readerWantsFocus = focus == .note
        shownDay = nil
        pastText = ""
        hoverLine = nil
        rollIfDue()
    }

    var isEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// Starts reading and writing the file. The first read happens off the main actor; nothing is written until he changes something.
    func attach(_ file: StickyFile) {
        self.file = file
        busy = true
        Task { [weak self] in
            guard let self else { return }
            let read = await self.io.read(file)
            self.busy = false
            // He may have typed before the first read landed: the same rule as any outside change.
            self.take(read.text ?? "", stamp: read.stamp)
            self.runPendingSave()
        }
    }

    /// The still renderer's words, with no file behind them.
    func showForSnapshot(_ words: String) {
        text = words
        base = words
    }

    /// The still renderer's journal: today's words, the days with notes, and an earlier day shown.
    func showJournalForSnapshot(today: String, day: String, pastDays: [String], shown: String? = nil, shownText: String = "") {
        showForSnapshot(today)
        editingDay = day
        self.pastDays = pastDays
        shownDay = shown
        pastText = shownText
    }

    // MARK: Editing

    /// His typing, from the editor.
    func edited(_ new: String) {
        guard new != text else { return }
        text = new
        scheduleSave()
    }

    /// Shift-Return in the capture field: the line goes on the end of today's note, as typed, and is saved at once. If the day has moved
    /// on and he isn't editing, today's note is opened first, so the line lands on the right day.
    func append(_ line: String) {
        guard home != nil, focus != .note, !editingDay.isEmpty, StickyJournal.day(of: clock()) != editingDay else {
            text = StickyLines.appending(line, to: text)
            save()
            return
        }
        appends += 1
        Task { [weak self] in
            guard let self else { return }
            self.rollIfDue()
            while self.busy { try? await Task.sleep(for: .milliseconds(5)) }
            self.text = StickyLines.appending(line, to: self.text)
            self.appends -= 1
            self.save()
        }
    }

    /// After Make task: that line comes off the note. False, with nothing changed, when he has since changed the line.
    @discardableResult
    func remove(_ line: String, near index: Int) -> Bool {
        guard let next = StickyLines.removing(line, near: index, from: text) else { return false }
        text = next
        hoverLine = nil
        save()
        return true
    }

    func say(_ words: String, problem: Bool = false) {
        let note = StickyMessage(text: words, isProblem: problem)
        message = note
        messageTask?.cancel()
        messageTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(problem ? 8 : 4))
            guard let self, self.message?.token == note.token else { return }
            self.message = nil
        }
    }

    private func scheduleSave() {
        saveTask?.cancel()
        let delay = saveDelay
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.save()
        }
    }

    /// Writes what the editor holds. Off the main actor, under the engine's sticky lock: re-read, merge his text into what is there
    /// now, write atomically. One at a time; he keeps typing meanwhile, and what he typed during the write is kept on top of what it wrote.
    func save() {
        saveTask?.cancel()
        saveTask = nil
        guard let file else { return }
        guard !busy else {
            saveAgain = true
            return
        }
        guard text != base else {
            check()
            return
        }
        let sent = text
        let sentBase = base
        busy = true
        Task { [weak self] in
            guard let self else { return }
            let result = await self.io.commit(file, base: sentBase, mine: sent)
            self.busy = false
            switch result {
            case .saved(let saved, let stamp):
                self.base = saved
                self.stamp = stamp
                // What he typed while it was writing stays; whatever the write merged in from outside is added to it.
                let next = self.text == sent ? saved : StickyMerge.merge(base: sent, mine: self.text, theirs: saved)
                if next != self.text { self.text = next }
                if self.text != self.base { self.saveAgain = true }
            case .failed:
                self.say("Couldn\u{2019}t save the sticky. It\u{2019}s still here.", problem: true)
                self.scheduleSave()
            }
            self.runPendingSave()
        }
    }

    private func runPendingSave() {
        guard saveAgain else { return }
        saveAgain = false
        save()
    }

    /// Waits until no save or read is in flight. Tests and the terminate flush.
    func settled() async {
        while busy || saveTask != nil || saveAgain || appends > 0 {
            if let pending = saveTask, !busy {
                pending.cancel()
                saveTask = nil
                save()
            }
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    /// At quit: the last words, written before the process ends. Blocks only the quitting app, on the file queue.
    func saveBeforeQuit() {
        guard let file, text != base else { return }
        _ = io.commitNow(file, base: base, mine: text)
    }

    // MARK: Outside changes

    /// The 2 s poll: a stat off the main actor, and a read only when the file is a different version.
    func poll() {
        rollIfDue()
        check()
    }

    private func check() {
        guard let file, !busy else { return }
        let known = stamp
        busy = true
        Task { [weak self] in
            guard let self else { return }
            let read = await self.io.readIfChanged(file, since: known)
            self.busy = false
            if let read { self.take(read.text ?? "", stamp: read.stamp) }
            self.runPendingSave()
        }
    }

    /// Takes in the file's words. With no edit of his pending, they replace the note; while he is editing, his text wins and the lines
    /// added outside are merged in (`StickyMerge.merge`). A merged result that differs from the file is written back.
    private func take(_ disk: String, stamp current: StickyFile.Stamp?) {
        stamp = current
        guard disk != base else { return }
        let merged = StickyMerge.merge(base: base, mine: text, theirs: disk)
        base = disk
        if merged != text { text = merged }
        if text != base { scheduleSave() }
    }

    // MARK: The offer

    /// The line Make task is offered on: under the pointer, or the caret's line while he's typing in the note. Only a line that looks
    /// like a task.
    func offerLine(now: Date) -> Int? {
        guard shownDay == nil else { return nil } // Earlier days are read-only: no Make task.
        let all = lines
        let tasks = Set(taskLines(now: now).map(\.index))
        for candidate in [hoverLine, focus == .note ? caretLine : nil] {
            if let index = candidate, all.indices.contains(index), tasks.contains(index) { return index }
        }
        return nil
    }

    /// Every line that looks like a task, for the offer and VoiceOver's actions. Worked out once per text and minute, not per render.
    func taskLines(now: Date) -> [StickyTaskLine] {
        let minute = Int(now.timeIntervalSince1970 / 60)
        if let cached = taskLineCache, cached.text == text, cached.minute == minute { return cached.lines }
        let found = lines.enumerated().compactMap { StickyLines.looksLikeTask($0.element, now: now) ? StickyTaskLine(index: $0.offset, words: StickyLines.strippingMarker($0.element)) : nil }
        taskLineCache = (text, minute, found)
        return found
    }

    @ObservationIgnored private var taskLineCache: (text: String, minute: Int, lines: [StickyTaskLine])?
}
