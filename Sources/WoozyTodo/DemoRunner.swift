// Test-only --demo flag: drives the real panel model through a scripted sequence on real animation timing so frames can be captured.
import AppKit
import Foundation
import WoozyTodoCore

@MainActor
final class DemoRunner {
    static let allSteps = ["expand", "collapse", "reversal", "complete", "undo", "accept", "dismiss", "add", "moveToToday",
                           "laterExpand", "moveToLater", "hotkey"]

    /// Only meaningful when WOOZY_TODO_DB is set; AppDelegate checks that before calling.
    static func requestedSteps() -> [String]? {
        let args = CommandLine.arguments
        guard let index = args.firstIndex(of: "--demo"), args.indices.contains(index + 1) else { return nil }
        let raw = args[index + 1]
        return raw == "all" ? allSteps : raw.split(separator: ",").map(String.init)
    }

    private static var landingSection: SecondarySection { ProcessInfo.processInfo.environment["WOOZY_TODO_DEMO_SECTION"].flatMap(SecondarySection.init(rawValue:)) ?? .later }

    private let model: PanelModel
    private let controller: PanelController
    private let steps: [String]
    private let markerPath = ProcessInfo.processInfo.environment["WOOZY_TODO_DEMO_MARKERS"]
    private let gap = Double(ProcessInfo.processInfo.environment["WOOZY_TODO_DEMO_GAP"] ?? "") ?? 2.0

    init(model: PanelModel, controller: PanelController, steps: [String]) {
        self.model = model
        self.controller = controller
        self.steps = steps
    }

    func start() {
        Task {
            try? await Task.sleep(for: .seconds(Double(ProcessInfo.processInfo.environment["WOOZY_TODO_DEMO_DELAY"] ?? "") ?? 3))
            for step in steps {
                mark("BEGIN \(step)")
                await run(step)
                try? await Task.sleep(for: .seconds(gap))
                mark("END \(step)")
                try? await Task.sleep(for: .milliseconds(300))
            }
            mark("DONE")
        }
    }

    private func pressKey(_ code: UInt16, modifiers: NSEvent.ModifierFlags = .command) -> Bool {
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil,
                                           characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code) else { return false }
        return controller.pressForTest(event)
    }

    private func mark(_ text: String) {
        let line = "\(String(format: "%.3f", Date().timeIntervalSince1970)) \(text)\n"
        try? FileHandle.standardOutput.write(contentsOf: Data(line.utf8))
        FrameProbe.shared?.mark(text)
        if let markerPath, let handle = FileHandle(forWritingAtPath: markerPath) {
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(line.utf8))
            try? handle.close()
        } else if let markerPath {
            try? Data(line.utf8).write(to: URL(fileURLWithPath: markerPath))
        }
    }

    private func ensurePanel(section: SecondarySection? = nil) async {
        if model.form != .panel { controller.openByClick() }
        if section != nil { model.setMore(open: true) }
        try? await Task.sleep(for: .milliseconds(450))
    }

    private func run(_ step: String) async {
        switch step {
        case "expand":
            controller.openByClick()
        case "collapse":
            await ensurePanel()
            mark("GO collapse")
            controller.closeFromAction(explicit: true)
        case "reversal":
            // Ten toggles a second must stay smooth.
            if model.form == .pill { controller.openByClick() } else { controller.closeFromAction(explicit: true) }
            for _ in 0..<10 {
                try? await Task.sleep(for: .milliseconds(100))
                if model.form == .pill { controller.openByClick() } else { controller.closeFromAction(explicit: true) }
            }
        case "complete":
            await ensurePanel()
            mark("GO complete")
            if let row = model.content.today.first { model.complete(row) }
            try? await Task.sleep(for: .milliseconds(800))
        case "undo":
            await ensurePanel()
            mark("GO undo")
            model.undoLatestStrip()
        case "accept":
            await ensurePanel(section: .chats)
            mark("GO accept")
            if let suggestion = model.content.suggestions.first(where: { !$0.isQuestion }) { model.accept(suggestion, toToday: false) }
        case "dismiss":
            await ensurePanel(section: .chats)
            mark("GO dismiss")
            if let suggestion = model.content.suggestions.first(where: { !$0.isQuestion && model.ghosts[.suggestion($0.id)] == nil }) { model.dismiss(suggestion) }
        case "add":
            await ensurePanel()
            model.draft = "Book the venue for the demo"
            CaptureFieldBox.shared.field.stringValue = model.draft
            try? await Task.sleep(for: .milliseconds(200))
            mark("GO add")
            model.submitCapture(toToday: false)
        case "moveToToday":
            await ensurePanel(section: .later)
            mark("GO moveToToday")
            if let task = model.content.later.first { model.moveLaterToToday(task) }
        case "laterExpand":
            await ensurePanel()
            model.setMore(open: false)
            try? await Task.sleep(for: .milliseconds(400))
            mark("GO laterExpand")
            model.toggleMore()
        case "moveToLaterClosed":
            // With no list open, so the chip has somewhere to fly.
            await ensurePanel()
            model.setMore(open: false)
            try? await Task.sleep(for: .milliseconds(450))
            mark("GO moveToLaterClosed")
            if let row = model.content.today.first { model.moveOutOfToday(row) }
            try? await Task.sleep(for: .milliseconds(1200))
        case "addPick":
            await ensurePanel()
            model.setMore(open: false)
            try? await Task.sleep(for: .milliseconds(450))
            mark("GO addPick")
            if let pick = model.content.picks.first(where: { !$0.isDeadline }) { model.addPick(pick) } else { mark("NOPICK") }
            try? await Task.sleep(for: .milliseconds(1200))
        case "planLanding":
            // The harness rewrites the plan at GO. The list is open, the picks block arrives, and the frames show what moves.
            await ensurePanel(section: Self.landingSection)
            try? await Task.sleep(for: .milliseconds(500))
            mark("GO planLanding")
            try? await Task.sleep(for: .seconds(Double(ProcessInfo.processInfo.environment["WOOZY_TODO_DEMO_HOLD"] ?? "") ?? 4))
        case "planLandingClosed":
            await ensurePanel()
            model.setMore(open: false)
            try? await Task.sleep(for: .milliseconds(500))
            mark("GO planLandingClosed")
            try? await Task.sleep(for: .seconds(Double(ProcessInfo.processInfo.environment["WOOZY_TODO_DEMO_HOLD"] ?? "") ?? 4))
        case "openChats":
            await ensurePanel(section: .chats)
            mark("GO openChats")
        case "answerFirst":
            await ensurePanel(section: .chats)
            try? await Task.sleep(for: .milliseconds(300))
            mark("GO answerFirst")
            if let suggestion = model.content.suggestions.first(where: \.isQuestion) { model.dismiss(suggestion) } else { mark("NOQUESTION") }
            try? await Task.sleep(for: .seconds(1))
        case "completeHoverless":
            await ensurePanel()
            model.setMore(open: false)
            try? await Task.sleep(for: .milliseconds(450))
            mark("GO completeHoverless")
            if let row = model.content.today.first { model.complete(row) }
            try? await Task.sleep(for: .milliseconds(1200))
        case "hoverFirst":
            await ensurePanel()
            model.setMore(open: false)
            try? await Task.sleep(for: .milliseconds(450))
            mark("GO hoverFirst")
            model.hoveredRow = model.content.today.first.map { .today($0.id) }
            try? await Task.sleep(for: .milliseconds(700))
            model.hoveredRow = nil
            try? await Task.sleep(for: .milliseconds(500))
        case "openList":
            await ensurePanel(section: .later)
            mark("GO openList")
            try? await Task.sleep(for: .milliseconds(600))
            model.hoveredRow = model.content.today.first.map { .today($0.id) }
            try? await Task.sleep(for: .milliseconds(500))
            model.hoveredRow = nil
        case "moveToLater":
            await ensurePanel()
            mark("GO moveToLater")
            if let row = model.content.today.first { model.moveOutOfToday(row) }
        case "hotkey":
            if model.form == .panel { controller.closeFromAction(explicit: true) }
            try? await Task.sleep(for: .milliseconds(500))
            mark("GO hotkey")
            controller.hotkeyPressed()
            try? await Task.sleep(for: .milliseconds(1200))
            controller.leave()
        case "undoPendingMove":
            // The harness holds the database when it sees LOCK. Undo lands while the move is still queued.
            await ensurePanel()
            mark("LOCK")
            try? await Task.sleep(for: .milliseconds(300))
            mark("GO undoPendingMove")
            if let row = model.content.today.first {
                model.moveOutOfToday(row)
                try? await Task.sleep(for: .milliseconds(300))
                mark("CLICK undo")
                model.undo(.today(row.id))
            }
            try? await Task.sleep(for: .seconds(4))
        case "undoDuringCountdown":
            await ensurePanel(section: .chats)
            mark("GO undoDuringCountdown")
            if let suggestion = model.content.suggestions.first(where: { model.ghosts[.suggestion($0.id)] == nil }) {
                model.accept(suggestion, toToday: false)
                try? await Task.sleep(for: .seconds(2))
                mark("CLICK undo")
                model.undo(.suggestion(suggestion.id))
            }
            try? await Task.sleep(for: .seconds(1))
        case "undoDuringCommit":
            // Past the countdown the write has begun: the strip no longer offers Undo, and a late click changes nothing.
            await ensurePanel(section: .chats)
            mark("GO undoDuringCommit")
            if let suggestion = model.content.suggestions.first(where: { model.ghosts[.suggestion($0.id)] == nil }) {
                model.accept(suggestion, toToday: false)
                try? await Task.sleep(for: .milliseconds(3600))
                mark("LOCK")
                try? await Task.sleep(for: .milliseconds(1000))
                mark("CLICK undo")
                model.undo(.suggestion(suggestion.id))
            }
            try? await Task.sleep(for: .seconds(4))
        case "bottomCycle":
            // A list opening and closing with Today and the other labels in place, for the bottom-pose label check.
            await ensurePanel()
            model.setMore(open: false)
            try? await Task.sleep(for: .milliseconds(500))
            mark("GO bottomCycle")
            model.toggleMore()
            try? await Task.sleep(for: .milliseconds(900))
            model.toggleMore()
            try? await Task.sleep(for: .milliseconds(900))
            model.toggleMore()
            try? await Task.sleep(for: .milliseconds(900))
            model.toggleMore()
        case "failThenUndo":
            // The harness holds the database at LOCK and lets go at UNLOCK. A failed Complete must not swallow the next one's Undo.
            await ensurePanel()
            guard let row = model.content.today.first else { break }
            mark("LOCK")
            try? await Task.sleep(for: .milliseconds(300))
            mark("GO failThenUndo")
            model.complete(row)
            try? await Task.sleep(for: .seconds(4))
            mark("UNLOCK")
            try? await Task.sleep(for: .milliseconds(500))
            model.complete(row)
            try? await Task.sleep(for: .seconds(1))
            mark("CLICK undo")
            model.undo(.today(row.id))
            try? await Task.sleep(for: .seconds(2))
        case "pillUndoTarget":
            // Complete one, close, reopen, move another, close: the pill's Undo must reverse the task it names, not the newest strip.
            await ensurePanel()
            guard model.content.today.count >= 2 else { break }
            let first = model.content.today[0], second = model.content.today[1]
            model.complete(first)
            try? await Task.sleep(for: .milliseconds(700))
            controller.closeFromAction(explicit: true)
            try? await Task.sleep(for: .milliseconds(500))
            controller.openByClick()
            try? await Task.sleep(for: .milliseconds(400))
            model.moveOutOfToday(second)
            try? await Task.sleep(for: .milliseconds(400))
            mark("GO pillUndoTarget")
            controller.closeFromAction(explicit: true)
            try? await Task.sleep(for: .milliseconds(500))
            mark("CLICK undo")
            model.undoFromPill()
            try? await Task.sleep(for: .seconds(1))
        case "scrollLater":
            // The open list scrolls in its own region, with Today still in place above it.
            await ensurePanel(section: .later)
            try? await Task.sleep(for: .milliseconds(300))
            mark("GO scrollLater")
            model.cursor = model.displayLater.last?.id
            try? await Task.sleep(for: .milliseconds(800))
            model.cursor = nil
        case "approveFirst":
            await ensurePanel()
            mark("GO approveFirst")
            if let card = model.content.confirmations.first { model.resolve(card, approve: true) }
            try? await Task.sleep(for: .seconds(2))
        case "rejectFirst":
            await ensurePanel()
            mark("GO rejectFirst")
            if let card = model.content.confirmations.first { model.resolve(card, approve: false) }
            try? await Task.sleep(for: .seconds(2))
        case "startToday":
            await ensurePanel()
            mark("GO startToday")
            if let row = model.content.today.first { model.startInClaude(StartTarget(kind: .task, id: row.id), from: .today(row.id)) }
            try? await Task.sleep(for: .seconds(2))
        case "startPick":
            await ensurePanel()
            mark("GO startPick")
            if let pick = model.content.picks.first, let target = pick.startTarget { model.startInClaude(target, from: .pick(pick.id)) }
            try? await Task.sleep(for: .seconds(2))
        case "startSuggestion":
            await ensurePanel(section: .chats)
            mark("GO startSuggestion")
            if let suggestion = model.content.suggestions.first { model.startInClaude(StartTarget(kind: .suggestion, id: suggestion.id), from: .suggestion(suggestion.id)) }
            try? await Task.sleep(for: .seconds(2))
        case "close":
            controller.closeFromAction(explicit: true)
        case "hold":
            // Stays open for a while, so the harness can change the plan under it: the live path for a card going away.
            await ensurePanel()
            mark("GO hold")
            try? await Task.sleep(for: .seconds(Double(ProcessInfo.processInfo.environment["WOOZY_TODO_DEMO_HOLD"] ?? "") ?? 6))
        case "holdPill":
            if model.form == .panel { controller.closeFromAction(explicit: true) }
            mark("GO holdPill")
            try? await Task.sleep(for: .seconds(Double(ProcessInfo.processInfo.environment["WOOZY_TODO_DEMO_HOLD"] ?? "") ?? 6))
        case "openGo":
            // An open with its frames counted from the click, unlike "expand", which is the first one and starts with the capture.
            if model.form == .panel { controller.closeFromAction(explicit: true) }
            try? await Task.sleep(for: .seconds(1.2))
            mark("GO openGo")
            controller.openByClick()
        case "open":
            await ensurePanel()
            mark("GO open")
        case "removeBlock":
            // Through the real engine with a fake gog, then back.
            await ensurePanel()
            guard let card = model.displayAttention.first(where: { $0.removal != nil }) else { mark("NOCARD \(model.displayAttention.map(\.id))"); break }
            mark("CARD \(card.text)")
            mark("GO removeBlock")
            model.removeBlock(card)
            try? await Task.sleep(for: .seconds(2.5))
            mark("REMOVED \(model.rescheduleResults[card.id] ?? "nil") change=\(model.rescheduleChanges[card.id] != nil)")
            model.undoReschedule(card)
            try? await Task.sleep(for: .seconds(2))
            mark("UNDONE \(model.rescheduleResults[card.id] ?? "cleared")")
        case "statusItem":
            mark("STATUS \((NSApp.delegate as? AppDelegate)?.statusItemReport ?? "no delegate") count=\(model.snapshot.menuBarCount)")
        case "copyNote":
            guard let note = model.statusNotes.first(where: { $0.copies != nil }) else { mark("NONOTE"); break }
            await ensurePanel()
            mark("GO copyNote")
            model.copyCommand(of: note)
            mark("COPIED \(note.copies ?? "")")
            try? await Task.sleep(for: .seconds(1))
        case "findTime":
            // Through the real engine with a fake gog, then back.
            await ensurePanel()
            guard let card = model.displayAttention.first(where: \.canReschedule) else { mark("NOCARD"); break }
            mark("GO findTime")
            // Where the first Today row sits on every frame, so a dip can be read off rather than spotted.
            let tracing = Task { @MainActor [model] in
                var seen: [Int] = []
                let first = model.content.today.first.map { RowID.today($0.id) }
                while !Task.isCancelled {
                    if let first, let y = model.frames[first]?.minY, seen.last != Int(y.rounded()) { seen.append(Int(y.rounded())) }
                    try? await Task.sleep(for: .milliseconds(8))
                }
                return seen
            }
            model.findNewTime(card)
            let settle = Double(ProcessInfo.processInfo.environment["WOOZY_TODO_DEMO_FIND_WAIT"] ?? "") ?? 2.5
            try? await Task.sleep(for: .seconds(settle))
            tracing.cancel()
            mark("TRACE firstRowY=\(await tracing.value)")
            mark("MOVED \(model.rescheduleResults[card.id] ?? "nil")")
            model.undoReschedule(card)
            try? await Task.sleep(for: .seconds(2))
            mark("UNDONE \(model.rescheduleResults[card.id] ?? "cleared")")
        case "blockTime":
            await ensurePanel()
            guard let row = model.content.today.first(where: { $0.blockSlot != nil }), let slot = row.blockSlot else { mark("NOSLOT"); break }
            mark("GO blockTime")
            model.hoveredRow = .today(row.id)
            try? await Task.sleep(for: .milliseconds(600))
            model.blockTime(taskID: row.id, slot: slot, from: .today(row.id))
            try? await Task.sleep(for: .seconds(2.5))
            mark("BLOCKED \(model.blockResults[.today(row.id)]?.text ?? "nil")")
            model.undoBlock(.today(row.id))
            try? await Task.sleep(for: .seconds(2))
            mark("UNDONE \(model.blockResults[.today(row.id)]?.text ?? "cleared")")
            model.hoveredRow = nil
        case "confirmDeadline":
            await ensurePanel(section: .toConfirm)
            guard let row = model.content.toConfirm.first else { mark("NOROW"); break }
            try? await Task.sleep(for: .milliseconds(300))
            mark("GO confirmDeadline")
            model.confirmDeadline(row, status: "submitted", word: "Handed in")
            try? await Task.sleep(for: .seconds(2.5))
            mark("ANSWERED \(model.counts.toConfirm)")
            model.undoConfirm(row)
            try? await Task.sleep(for: .seconds(2))
            mark("UNDONE \(model.counts.toConfirm)")
        case "stall":
            // The harness's own check: one known 50 ms block of the main thread must show as one long frame.
            await ensurePanel()
            try? await Task.sleep(for: .milliseconds(300))
            mark("GO stall")
            usleep(50_000)
            try? await Task.sleep(for: .milliseconds(300))
        case "idleOpen":
            // The open panel left alone: what the scenery and timers cost on their own.
            await ensurePanel()
            try? await Task.sleep(for: .milliseconds(600))
            mark("GO idleOpen")
            try? await Task.sleep(for: .seconds(Double(ProcessInfo.processInfo.environment["WOOZY_TODO_DEMO_HOLD"] ?? "") ?? 3))
        case "idlePill":
            if model.form == .panel { controller.closeFromAction(explicit: true) }
            try? await Task.sleep(for: .milliseconds(800))
            mark("GO idlePill")
            try? await Task.sleep(for: .seconds(Double(ProcessInfo.processInfo.environment["WOOZY_TODO_DEMO_HOLD"] ?? "") ?? 3))
        case "openClose":
            // Opening and closing at a human pace, each one its own window in the log.
            if model.form == .panel { controller.closeFromAction(explicit: true) }
            try? await Task.sleep(for: .milliseconds(900))
            for index in 0..<5 {
                mark("GO open\(index)")
                controller.openByClick()
                try? await Task.sleep(for: .milliseconds(900))
                mark("GO close\(index)")
                controller.closeFromAction(explicit: true)
                try? await Task.sleep(for: .milliseconds(900))
            }
        case "refreshMidOpen":
            // A refresh with nothing changed, landing in the middle of the open.
            if model.form == .panel { controller.closeFromAction(explicit: true) }
            try? await Task.sleep(for: .milliseconds(900))
            for index in 0..<3 {
                mark("GO refreshOpen\(index)")
                controller.openByClick()
                try? await Task.sleep(for: .milliseconds(90))
                await model.refresh()
                try? await Task.sleep(for: .milliseconds(800))
                controller.closeFromAction(explicit: true)
                try? await Task.sleep(for: .milliseconds(900))
            }
        case "refreshIdle":
            // The 30 s refresh and the 2 s poll, on demand, with nothing changed, while open.
            await ensurePanel()
            try? await Task.sleep(for: .milliseconds(600))
            mark("GO refreshIdle")
            for _ in 0..<5 {
                await model.refresh()
                try? await Task.sleep(for: .milliseconds(300))
                await model.pollForChanges()
                try? await Task.sleep(for: .milliseconds(300))
                await model.clockTick()
                try? await Task.sleep(for: .milliseconds(300))
            }
        case "hoverSweep":
            // The pointer running down every row and back, at about a row every 60 ms.
            await ensurePanel(section: .later)
            try? await Task.sleep(for: .milliseconds(600))
            let rows = model.displayToday.map(\.id) + model.displayLater.map(\.id)
            mark("GO hoverSweep rows=\(rows.count)")
            for row in rows + rows.reversed() {
                model.hoveredRow = row
                try? await Task.sleep(for: .milliseconds(60))
            }
            model.hoveredRow = nil
            try? await Task.sleep(for: .milliseconds(300))
        case "arrowSweep":
            await ensurePanel(section: .later)
            try? await Task.sleep(for: .milliseconds(600))
            mark("GO arrowSweep rows=\(model.actionableRows.count)")
            for _ in 0..<model.actionableRows.count { _ = pressKey(125, modifiers: []); try? await Task.sleep(for: .milliseconds(70)) }
            for _ in 0..<model.actionableRows.count { _ = pressKey(126, modifiers: []); try? await Task.sleep(for: .milliseconds(70)) }
            model.cursor = nil
            try? await Task.sleep(for: .milliseconds(300))
        case "typeSentence":
            // Typed a key at a time through the field's own delegate, as the field would report it, then cleared without adding.
            await ensurePanel()
            try? await Task.sleep(for: .milliseconds(500))
            let field = CaptureFieldBox.shared.field
            let sentence = "Email Nadia the November post schedule next friday at 3pm every week"
            mark("GO typeSentence")
            var typed = ""
            for character in sentence {
                typed.append(character)
                field.stringValue = typed
                field.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: field))
                try? await Task.sleep(for: .milliseconds(80))
            }
            try? await Task.sleep(for: .milliseconds(300))
            field.stringValue = ""
            field.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: field))
            try? await Task.sleep(for: .milliseconds(300))
        case "typeSticky":
            // A line typed into the sticky note a key at a time, through the model as the text view reports it (the editor then applies
            // it back, measures its lines and saves off the main actor), with the caret and pointer moving over its lines; then put back.
            await ensurePanel(section: .later)
            try? await Task.sleep(for: .milliseconds(600))
            let before = model.sticky.text
            let line = "Call the dentist about Thursday at 3pm"
            mark("GO typeSticky")
            model.sticky.focus = .note
            var typed = before.isEmpty ? "" : before + "\n"
            for character in line {
                typed.append(character)
                model.sticky.edited(typed)
                model.sticky.caretLine = typed.components(separatedBy: "\n").count - 1
                try? await Task.sleep(for: .milliseconds(80))
            }
            for index in 0..<model.sticky.lines.count {
                model.sticky.hoverLine = index
                try? await Task.sleep(for: .milliseconds(60))
            }
            model.sticky.hoverLine = nil
            model.sticky.focus = nil
            model.sticky.edited(before)
            try? await Task.sleep(for: .milliseconds(600))
        case "dragRow":
            // A row lifted and carried down the list at the display's rate, then put back with nothing done.
            await ensurePanel(section: .later)
            try? await Task.sleep(for: .milliseconds(600))
            guard let row = model.displayToday.first(where: { $0.phase == nil })?.id, let start = model.frames[row] else { mark("NOROW"); break }
            mark("GO dragRow")
            for step in 0..<120 {
                model.dragRow(row, location: CGPoint(x: start.midX, y: start.midY + CGFloat(step) * 3))
                try? await Task.sleep(for: .milliseconds(8))
            }
            model.cancelRowDrag(row)
            try? await Task.sleep(for: .milliseconds(400))
        case "completeCycle":
            // Tick, wait, Undo, five times over, with the list open.
            await ensurePanel()
            try? await Task.sleep(for: .milliseconds(500))
            for index in 0..<5 {
                guard let row = model.content.today.first else { mark("NOROW"); break }
                mark("GO completeTick\(index)")
                model.complete(row)
                try? await Task.sleep(for: .milliseconds(1200))
                mark("GO completeUndo\(index)")
                model.undo(.today(row.id))
                try? await Task.sleep(for: .milliseconds(1200))
            }
        case "hoverRows":
            await ensurePanel()
            mark("GO hoverRows")
            for row in model.content.today {
                model.hoveredRow = .today(row.id)
                try? await Task.sleep(for: .milliseconds(700))
            }
            model.hoveredRow = nil
        case "retryHotkey":
            // The harness has let go of the combination by now, or hasn't: either way the status line in the log says what happened.
            mark("GO retryHotkey taken=\(model.hotkeyTaken)")
            (NSApp.delegate as? AppDelegate)?.retryHotKeyIfLost()
            mark("AFTER retryHotkey taken=\(model.hotkeyTaken)")
        case "keyboardFlow":
            // Command-Return starts the cursor's row, and Command-Z presses the Undo on show. The window's own handler, so no real key is touched.
            await ensurePanel()
            guard let row = model.content.today.first else { mark("NOROW"); break }
            model.cursor = .today(row.id)
            mark("HINT \(model.hint)")
            mark("GO keyboardFlow")
            mark("COMMANDRETURN \(pressKey(KeyCode.returnKey))")
            try? await Task.sleep(for: .seconds(1.5))
            mark("NOTE \(model.startNotes[.today(row.id)]?.text ?? "none")")
            model.cursor = nil
            let plain = pressKey(KeyCode.z)
            mark("COMMANDZ-NOTHING handled=\(plain) open=\(model.content.today.count)")
            model.complete(row)
            try? await Task.sleep(for: .milliseconds(800))
            mark("DONE-COUNT \(model.content.today.count) live=\(model.hasLiveUndo)")
            mark("COMMANDZ \(pressKey(KeyCode.z))")
            try? await Task.sleep(for: .seconds(1.2))
            mark("UNDONE-COUNT \(model.content.today.count) live=\(model.hasLiveUndo)")
        case "listReport":
            await ensurePanel(section: Self.landingSection)
            try? await Task.sleep(for: .milliseconds(600))
            mark("GO listReport")
            mark("LIST open=\(model.moreOpen) max=\(model.maxPanelHeight) capture=\(model.captureHeight) body=\(model.bodyHeight) panel=\(model.panelHeight) needsScroll=\(model.needsScroll) todayRows=\(model.displayToday.count)")
            try? await Task.sleep(for: .seconds(1))
        case "captureBusy":
            // The harness holds the database at LOCK. The failure has to show whole, above the field, whatever the panel's height.
            await ensurePanel(section: Self.landingSection)
            model.draft = "Book the venue for the demo"
            CaptureFieldBox.shared.field.stringValue = model.draft
            try? await Task.sleep(for: .milliseconds(200))
            mark("LOCK")
            try? await Task.sleep(for: .milliseconds(300))
            mark("GO captureBusy")
            model.submitCapture(toToday: false)
            try? await Task.sleep(for: .seconds(4.5))
            mark("MESSAGE \(model.captureMessage ?? "none") capture=\(model.captureHeight) ride=\(model.rideY) max=\(model.maxPanelHeight)")
            mark("UNLOCK")
            try? await Task.sleep(for: .milliseconds(500))
            model.draft = ""
            CaptureFieldBox.shared.field.stringValue = ""
            model.captureEdited()
        case "scrollCount":
            await ensurePanel(section: .later)
            try? await Task.sleep(for: .milliseconds(500))
            mark("GO scrollCount")
            mark("COUNT label=\(model.counts.later)")
        default:
            mark("UNKNOWN \(step)")
        }
    }
}
