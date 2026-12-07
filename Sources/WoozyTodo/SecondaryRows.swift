// Everything else: one flat list under Today, in the panel's own scroll. Each group is a label, a rule and a count over one-line rows; a second line only where it carries a decision.
import SwiftUI
import WoozyTodoCore

struct SecondaryBlock: View {
    let model: PanelModel
    let cursorSpace: Namespace.ID

    var body: some View {
        let questions = model.content.suggestionsAreAllQuestions
        let comingUp = model.displayComingUp
        let whenever = model.displayWhenever
        // Which groups are on show, in order, so a numbered header can say where it is: Today is 01, Suggested 02 when it's there.
        let shown = [!model.displayAttention.isEmpty, !comingUp.isEmpty, !whenever.isEmpty, model.sectionIsShown(.chats), model.sectionIsShown(.waiting),
                     model.sectionIsShown(.dueSoon), model.sectionIsShown(.toConfirm), !model.content.repoIssues.isEmpty || model.content.githubStatus != nil,
                     !model.moreNotes.isEmpty]
        let first = model.displayPicks.isEmpty ? 2 : 3
        let number = { (slot: Int) in first + shown.prefix(slot).filter { $0 }.count }
        VStack(alignment: .leading, spacing: 10) {
            if shown[0] {
                ListGroup(word: "Needs a look", count: model.displayAttention.count, number: number(0)) { AttentionBlock(model: model) }
            }
            // His own tasks first, by date and then the rest. The first of the two labels is where the Later section starts.
            if shown[1] {
                ListGroup(word: "Coming up", section: .later, count: comingUp.filter { $0.phase == nil }.count, model: model, number: number(1), rowIDs: comingUp.map(\.id)) {
                    LaterList(rows: comingUp, model: model, cursorSpace: cursorSpace)
                }
            }
            if shown[2] {
                ListGroup(word: "Whenever", section: comingUp.isEmpty ? .later : nil, count: whenever.filter { $0.phase == nil }.count, model: model, number: number(2), rowIDs: whenever.map(\.id)) {
                    LaterList(rows: whenever, model: model, cursorSpace: cursorSpace)
                }
            }
            // What's waiting on a decision comes before dates from months ago.
            if shown[3] {
                ListGroup(word: questions ? "To decide" : "From chats and email", section: .chats, count: model.counts.suggestions, model: model, number: number(3)) {
                    ChatsList(model: model, cursorSpace: cursorSpace)
                }
            }
            if shown[4] {
                ListGroup(word: "Waiting on", section: .waiting, count: model.counts.waiting, model: model, number: number(4), rowIDs: model.displayWaiting.map(\.id)) { WaitingList(model: model, cursorSpace: cursorSpace) }
            }
            if shown[5] {
                ListGroup(word: "Due", section: .dueSoon, count: model.content.dueSoon.count, model: model, number: number(5), rowIDs: model.content.dueSoon.map { RowID.listItem($0.id) }) { DueList(model: model, cursorSpace: cursorSpace) }
            }
            if shown[6] {
                ListGroup(word: "Old deadlines to check", section: .toConfirm, count: model.counts.toConfirm, model: model, number: number(6)) {
                    ToConfirmList(model: model, cursorSpace: cursorSpace)
                }
            }
            if shown[7] {
                ListGroup(word: "Issues on GitHub", count: model.content.repoIssues.count, number: number(7)) { IssueList(model: model, cursorSpace: cursorSpace) }
            }
            if shown[8] {
                // "From the app", not "Notes": the panel's own status lines, kept apart in name from the sticky note.
                ListGroup(word: "From the app", number: number(8)) { AppStatusList(model: model) }
            }
        }
        .padding(.bottom, 4)
    }
}

/// A label with its rule and count, and the rows under it. There's nothing to open: what's in the list is on show.
private struct ListGroup<Rows: View>: View {
    let word: String
    var section: SecondarySection?
    var count = 0
    var model: PanelModel?
    var number: Int?
    /// The rows whose completion effect may clip to this group (`.group`); needs `model`.
    var rowIDs: [RowID] = []
    @ViewBuilder let rows: Rows
    @Environment(\.theme) private var theme

    var body: some View {
        // Step 5: the group as a container, or its label in a column beside its rows. Inline is the panel's own.
        Group {
            switch theme.structure.groups {
            case .inline:
                VStack(alignment: .leading, spacing: 0) {
                    GroupHeader(text: word, count: count, section: section, model: model, number: number)
                    rows
                }
            case .contained(let style):
                VStack(alignment: .leading, spacing: 0) {
                    GroupHeader(text: word, count: count, section: section, model: model, number: number)
                    rows
                }
                .modifier(ContainedGroup(style: style))
            case .sidebar(let style):
                SidebarGroup(style: style, text: word, count: count, number: number, section: section, model: model) { rows }
            }
        }
        // Step 6: the group's bounds (the container, the sidebar's label and rows, or the inline stack) for a `.group` clip.
        .modifier(OptionalGroupAnchor(rows: rowIDs, model: model))
        .transition(.content(towardAnchor: model?.anchor.towardAnchorY ?? 0))
    }
}

/// `completionGroupAnchor` for a group that may have no model (a list with nothing to complete).
private struct OptionalGroupAnchor: ViewModifier {
    let rows: [RowID]
    let model: PanelModel?

    func body(content: Content) -> some View {
        if let model { content.completionGroupAnchor(rows: rows, model: model) } else { content }
    }
}

/// First 5 rows enter at a 20 ms stagger; the rest enter with the fifth.
private func staggerDelay(_ index: Int) -> Double { Motion.stagger(0.02 * Double(min(index, 4))) }

/// A line of quiet fine print in the titles' own column.
private struct ListNote: View {
    /// Read so this lays out again when a theme changes the rhythm (`StageGeometry.rhythm`).
    @Environment(\.theme) private var rhythmTheme
    let text: String
    @Environment(\.ink) private var ink

    var body: some View {
        Text(verbatim: text.keepingLastWordsTogether)
            .type(.note)
            .foregroundStyle(ink.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, StageGeometry.rowTextLeading)
            .padding(.trailing, StageGeometry.gutter)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Due

private struct DueList: View {
    let model: PanelModel
    let cursorSpace: Namespace.ID

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // First: it's what changes how the rest of this list reads.
            if let note = model.content.moodleNote {
                ListNote(text: note).reportFrame(.listItem("note:moodle"), to: model)
            }
            ForEach(Array(model.content.dueSoon.enumerated()), id: \.element.id) { index, row in
                let id = RowID.listItem(row.id)
                TaskRow(spec: spec(row, id: id), model: model, cursorSpace: cursorSpace) {
                    StartNoteLine(id: id, model: model)
                }
                .reportFrame(id, to: model)
                .modifier(RowCell(id: id, index: index, count: model.content.dueSoon.count))
                .transition(.themeRow(delay: staggerDelay(index)))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(row.title)
                .accessibilityValue(spokenParts([row.countdown, row.project.map { "Project \($0)" }, row.why?.factsText, model.startNotes[id]?.text]))
                .accessibilityActions {
                    if model.startsInClaude, let target = row.startTarget { Button("Start in Claude") { model.startInClaude(target, from: id) } }
                    if let url = row.why?.originURL { Button("Open the source") { model.open(url) } }
                }
            }
            ForEach(model.content.dueNotes, id: \.self) { note in
                ListNote(text: note).reportFrame(.listItem("note:\(note)"), to: model)
            }
            if let status = model.content.deadlineStatus {
                ListNote(text: status).reportFrame(.listItem("note:deadlines"), to: model)
            }
        }
    }

    private func spec(_ row: DueRow, id: RowID) -> RowSpec {
        var spec = RowSpec(id: id, title: row.title)
        // Not his to tick here: a deadline is closed where it's handed in. The flag says what kind of line this is.
        spec.leading = .glyph(row.isDeadline ? "flag" : "calendar")
        spec.trailing = .chip(row.chip)
        spec.project = row.project
        // Lateness in words, once, where the date is.
        spec.chipHelp = row.countdown
        spec.detailHelp = row.why.map { "\(row.title)\n\($0.factsText)" }
        spec.hovered = model.isHovered(id)
        spec.buttons = [model.startButton(row.startTarget, row: id, title: row.title), model.sourceButton(row.why?.originURL)].compactMap { $0 }
        spec.revealed = model.reveals(id)
        model.applyDrag(to: &spec)
        return spec
    }
}

// MARK: - Old deadlines

/// Deadlines past the grace period that nobody closed. Two words, each a click, always on show. Only he knows which is true.
private struct ToConfirmList: View {
    let model: PanelModel
    let cursorSpace: Namespace.ID

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(model.displayToConfirm.enumerated()), id: \.element.id) { index, item in
                let id = RowID.listItem("confirm:\(item.id)")
                ZStack(alignment: .topLeading) {
                    if let strip = item.strip {
                        StripRow(id: id, strip: strip, model: model, onUndo: { model.undoConfirm(item.row) })
                            .transition(.suggestionStrip)
                    } else {
                        row(item.row, id: id).transition(.suggestionStrip)
                    }
                }
                .geometryGroup()
                .clipped()
                .reportFrame(id, to: model)
                .modifier(RowCell(id: id, index: index, count: model.displayToConfirm.count, node: item.strip == nil ? .row : nil))
                .id(id)
                .transition(.themeRow(delay: staggerDelay(index)))
            }
        }
    }

    /// The title with its date in the date column, then the question and its two answers on one quiet line. The whole sentence is the tooltip.
    private func row(_ row: ConfirmRow, id: RowID) -> some View {
        var spec = RowSpec(id: id, title: row.title)
        spec.leading = .glyph("questionmark")
        spec.trailing = .chip(row.day.isEmpty ? nil : DateChip(text: row.day, tone: .plain))
        spec.chipHelp = row.detail
        spec.detailHelp = "\(row.title)\n\(row.detail)"
        spec.hovered = model.isHovered(id)
        return TaskRow(spec: spec, model: model, cursorSpace: cursorSpace) {
            AnswerLine(question: row.day.isEmpty ? row.detail : "Did you hand it in?", buttons: [
                RowButton(title: "Handed in", label: "Handed in: \(row.title)", compact: true) { model.confirmDeadline(row, status: "submitted", word: "Handed in") },
                RowButton(title: "Not needed", label: "Not needed: \(row.title)", compact: true) { model.confirmDeadline(row, status: "cancelled", word: "Not needed") }])
            InlineMessageLine(id: id, model: model)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.title)
        .accessibilityValue(spokenParts([row.detail, model.inlineMessages[id]]))
        .accessibilityActions {
            Button("Handed in") { model.confirmDeadline(row, status: "submitted", word: "Handed in") }
            Button("Not needed") { model.confirmDeadline(row, status: "cancelled", word: "Not needed") }
        }
    }
}

// MARK: - From chats and email

private struct ChatsList: View {
    let model: PanelModel
    let cursorSpace: Namespace.ID

    var body: some View {
        let rows = model.displaySuggestions
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                ZStack(alignment: .topLeading) {
                    if case .strip(let strip)? = row.phase {
                        StripRow(id: row.id, strip: strip, model: model).transition(.suggestionStrip)
                    } else {
                        SuggestionRowView(suggestion: row.suggestion, id: row.id, model: model, cursorSpace: cursorSpace).transition(.suggestionStrip)
                    }
                }
                .geometryGroup()
                .clipped()
                .reportFrame(row.id, to: model)
                .modifier(RowCell(id: row.id, index: index, count: rows.count, node: row.phase == nil ? .row : nil))
                .id(row.id)
                .transition(.themeRow(delay: staggerDelay(index)))
            }
            if model.content.suggestionsMore > 0 {
                ListNote(text: "+\(model.content.suggestionsMore) more waiting")
                    .reportFrame(.listItem("note:more-waiting"), to: model)
            }
        }
    }
}

/// A suggestion keeps its quote: that's what the decision rests on. The title has the first line to itself, and the buttons come in over the end of the second.
private struct SuggestionRowView: View {
    /// Read so this lays out again when a theme changes the rhythm (`StageGeometry.rhythm`).
    @Environment(\.theme) private var rhythmTheme
    let suggestion: Suggestion
    let id: RowID
    let model: PanelModel
    let cursorSpace: Namespace.ID
    @Environment(\.ink) private var ink

    private static var width: CGFloat { RowSpec.textWidth }
    private static let noteLine: CGFloat = 19

    /// Where it came from, and whether it's only a maybe, as one line.
    private var origin: String { originPhrase(originLine(suggestion.origin, occurredAt: suggestion.occurredAt, now: model.rowNow), isMaybe: suggestion.isMaybe) }
    /// The task it's about when it has one, which also says why a twin of that task is on the list. Otherwise where it came from.
    private var reviewOrigin: String {
        questionAboutLine(model.content.questionTasks[suggestion.id] ?? [], width: Self.width) { TextMeasure.note($0) }
            ?? originLine("From your list review", occurredAt: suggestion.occurredAt, now: model.rowNow)
    }

    /// Evidence as one paragraph, in two lines at most. The whole of it is in the tooltip and for VoiceOver, and in the thread Start in Claude opens.
    private var questionDetail: String {
        fitParagraph(suggestion.reason, maxLines: 2) { TextMeasure.noteLines($0.keepingLastWordsTogether, width: Self.width) }.keepingLastWordsTogether
    }

    private var buttons: [RowButton] {
        let start = model.startButton(StartTarget(kind: .suggestion, id: suggestion.id), row: id, title: suggestion.title)
        if suggestion.isQuestion {
            // There's nothing to add: it asks about a task that's already open. Answering it happens in Claude, which can change the tasks.
            return [start, RowButton(title: "\u{00D7}", label: "Clear: \(suggestion.title)", help: "Clear. Nothing changes.", isGlyph: true) { model.dismiss(suggestion) }].compactMap { $0 }
        }
        // Three, so most of the quote stays readable at the moment of deciding. Add to Later and the source are a right-click away, and in VoiceOver's actions.
        return [RowButton(title: "Today", label: "Add to Today: \(suggestion.title)") { model.accept(suggestion, toToday: true) },
                start,
                RowButton(title: "\u{00D7}", label: "Dismiss: \(suggestion.title)", help: "Dismiss. Right-click for Add to Later and the source.", isGlyph: true) { model.dismiss(suggestion) }].compactMap { $0 }
    }

    /// What kind of line this is, where a task would have its tick.
    private var glyph: String {
        if suggestion.isQuestion { return "questionmark" }
        return suggestion.origin.localizedCaseInsensitiveContains("mail") ? "envelope" : "bubble.left"
    }

    /// Everything the row can do, by name. The buttons on hover are the three used most.
    @ViewBuilder private var menu: some View {
        if suggestion.isQuestion {
            if model.startsInClaude { Button("Start in Claude") { model.startInClaude(StartTarget(kind: .suggestion, id: suggestion.id), from: id) } }
            if let url = suggestion.url { Button("Open the source") { model.open(url) } }
            Divider()
            Button("Clear") { model.dismiss(suggestion) }
        } else {
            Button("Add to Today") { model.accept(suggestion, toToday: true) }
            Button("Add to Later") { model.accept(suggestion, toToday: false) }
            if model.startsInClaude { Button("Start in Claude") { model.startInClaude(StartTarget(kind: .suggestion, id: suggestion.id), from: id) } }
            if let url = suggestion.url { Button("Open the source") { model.open(url) } }
            Divider()
            Button("Dismiss") { model.dismiss(suggestion) }
        }
    }

    var body: some View {
        let buttons = buttons
        let shows = model.reveals(id)
        let hasDetail = !suggestion.reason.isEmpty
        let fitted = TextMeasure.fitLine(suggestion.title, width: Self.width, weight: .regular)
        let reach = RowButton.width(of: buttons) + RowSpec.titleGap
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: fitted)
                .type(.body)
                .foregroundStyle(ink.primary)
                .lineLimit(1)
                .fixedSize()
                .frame(width: Self.width, height: StageGeometry.rowHeight, alignment: .leading)
                .mask { TrailingCut(width: reach, active: shows && !hasDetail) }
                .help("\(suggestion.title)\n\(suggestion.isQuestion ? reviewOrigin : origin)")
                .overlay(alignment: .trailing) { if !hasDetail { RevealedButtons(buttons: buttons, shows: shows) } }
            if hasDetail {
                // A question's evidence is his list review's own summary. Only words someone actually said get quote marks.
                Text(verbatim: suggestion.isQuestion ? questionDetail : "\u{201C}\(suggestion.reason)\u{201D}")
                    .type(.note)
                    .foregroundStyle(ink.secondary)
                    .lineLimit(suggestion.isQuestion ? 2 : 1)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: Self.width, alignment: .leading)
                    .mask { TrailingCut(width: reach, active: shows, lastLineOnly: Self.noteLine) }
                    .help(suggestion.reason)
                    .overlay(alignment: .bottomTrailing) {
                        RevealedButtons(buttons: buttons, shows: shows).offset(y: (StageGeometry.rowHeight - Self.noteLine) / 2)
                    }
                    .padding(.top, -4)
                    .padding(.bottom, 9)
            }
            InlineMessageLine(id: id, model: model)
            StartNoteLine(id: id, model: model)
        }
        .padding(.leading, StageGeometry.rowTextLeading)
        .padding(.trailing, StageGeometry.gutter)
        .frame(maxWidth: .infinity, alignment: .leading)
        // In the tick's column, which a theme can put at the row's trailing end (step 5).
        .overlay(alignment: rhythmTheme.structure.tickSide == .trailing ? .topTrailing : .topLeading) {
            Image(systemName: glyph)
                .symbol(12, .medium)
                .foregroundStyle(ink.secondary.opacity(ink.increaseContrast ? 1 : 0.7))
                .frame(width: 44, height: StageGeometry.rowHeight)
                .padding(rhythmTheme.structure.tickSide == .trailing ? .trailing : .leading, 10)
                .accessibilityHidden(true)
        }
        .background(RowBackground(hovered: model.isHovered(id), inCursor: model.isCursor(id), namespace: cursorSpace).padding(.horizontal, 8))
        .transaction { $0.animation = nil }
        .contentShape(Rectangle())
        .contextMenu { menu }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(suggestion.title)
        .accessibilityValue(spokenParts([suggestion.reason.isEmpty ? nil : suggestion.reason, suggestion.isQuestion ? reviewOrigin : origin,
                                         model.inlineMessages[id], model.startNotes[id]?.text]))
        // A question is something to act on: its plain activation is the action it leads with.
        .accessibilityAddTraits(suggestion.isQuestion ? .isButton : [])
        .accessibilityHint(suggestion.isQuestion ? "Starts a Claude thread about it" : "")
        .accessibilityAction { if suggestion.isQuestion, model.startsInClaude { model.startInClaude(StartTarget(kind: .suggestion, id: suggestion.id), from: id) } }
        .accessibilityActions {
            if suggestion.isQuestion {
                Button("Clear") { model.dismiss(suggestion) }
            } else {
                Button("Add to Later") { model.accept(suggestion, toToday: false) }
                Button("Add to Today") { model.accept(suggestion, toToday: true) }
                Button("Dismiss") { model.dismiss(suggestion) }
            }
            if model.startsInClaude { Button("Start in Claude") { model.startInClaude(StartTarget(kind: .suggestion, id: suggestion.id), from: id) } }
            if let url = suggestion.url { Button("Open the source") { model.open(url) } }
        }
    }

}

// MARK: - Waiting on

/// A reason that only says the title again is noise. VoiceOver still gets it.
private func waitingReason(_ task: TodoTask) -> String? {
    guard let reason = task.blockedReason, !reasonRepeatsTitle(reason, title: task.title) else { return nil }
    return reason
}

private struct WaitingList: View {
    let model: PanelModel
    let cursorSpace: Namespace.ID

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(model.displayWaiting.enumerated()), id: \.element.id) { index, row in
                let task = row.task
                TaskRow(spec: spec(row), model: model, cursorSpace: cursorSpace) {
                    InlineMessageLine(id: row.id, model: model)
                    StartNoteLine(id: row.id, model: model)
                }
                .reportFrame(row.id, to: model)
                .modifier(RowCell(id: row.id, index: index, count: model.displayWaiting.count, node: .task(card: false, subtask: row.nest.isSubtask)))
                .id(row.id)
                .transition(.themeRow(delay: staggerDelay(index)))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(task.title)
                .accessibilityValue(spokenParts([row.phase == nil ? nil : "Done", nestSpoken(row.nest), task.blockedReason, task.shownProject.map { "Project \($0)" },
                                                 model.inlineMessages[row.id], model.startNotes[row.id]?.text]))
                .accessibilityActions {
                    if row.phase == nil {
                        if model.startsInClaude { Button("Start in Claude") { model.startInClaude(StartTarget(kind: .task, id: task.id), from: row.id) } }
                        Button("Mark done") { model.complete(task, from: row.id) }
                        NestActions(taskID: task.id, id: row.id, title: task.title, nest: row.nest, model: model)
                    }
                    if row.undoOffered { Button("Undo") { model.undo(row.id) } }
                }
                .contextMenu { if row.phase == nil { NestActions(taskID: task.id, id: row.id, title: task.title, nest: row.nest, model: model) } }
            }
        }
    }

    private func spec(_ row: WaitingDisplay) -> RowSpec {
        let task = row.task
        let checked = row.phase != nil
        var spec = RowSpec(id: row.id, title: task.title)
        spec.leading = .tick(checked: checked, enabled: !checked, label: checked ? "Done: \(task.title)" : "Mark done: \(task.title)") { model.complete(task, from: row.id) }
        spec.trailing = .chip(task.dateChip(now: model.rowNow, clock: model.clock))
        spec.project = task.shownProject
        spec.chipHelp = dueAndRepeatLabel(date: task.dueDate, time: task.dueTime, recurring: task.recurring, now: model.rowNow, clock: model.clock)
        // What it's waiting on, a hover away.
        spec.detailHelp = waitingReason(task).map { "\(task.title)\n\($0)" }
        spec.quiet = checked
        spec.struck = checked
        spec.hovered = model.isHovered(row.id) && !checked
        model.applyNest(row.nest, to: &spec, taskID: task.id, canAct: !checked)
        if row.undoOffered {
            spec.buttons = [model.undoButton(row.id)]
            spec.revealed = true
        } else if !checked, let undo = model.nestUndoButton(task.id, title: task.title) {
            spec.buttons = [undo]
            spec.revealed = true
        } else if !checked {
            spec.buttons = [model.startButton(StartTarget(kind: .task, id: task.id), row: row.id, title: task.title),
                            model.unnestButton(task.id, row: row.id, title: task.title, nest: row.nest)].compactMap { $0 }
            spec.revealed = model.reveals(row.id)
        }
        return spec
    }
}

// MARK: - Coming up and Whenever

private struct LaterList: View {
    let rows: [LaterDisplay]
    let model: PanelModel
    let cursorSpace: Namespace.ID

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                ZStack(alignment: .topLeading) {
                    if case .strip(let strip)? = row.phase, !strip.keepsRow {
                        StripRow(id: row.id, strip: strip, model: model).transition(.rowSwap)
                    } else {
                        LaterRowView(row: row, model: model, cursorSpace: cursorSpace).transition(.rowSwap)
                    }
                }
                .geometryGroup()
                .clipped()
                .modifier(GivesWordsToChip(id: row.id, model: model))
                .opacity(model.arrivals.contains(row.id) ? 0.22 : 1)
                .animation(Motion.contentOut, value: model.arrivals.contains(row.id))
                .reportFrame(row.id, to: model)
                .modifier(RowCell(id: row.id, index: index, count: rows.count, node: laterNode(row)))
                .id(row.id)
                .transition(.themeRow(delay: staggerDelay(index)))
            }
        }
    }
}

/// A Later row's tick, for a rail's node: none on a strip that has taken the row's place.
private func laterNode(_ row: LaterDisplay) -> RowNode? {
    if case .strip(let strip)? = row.phase, !strip.keepsRow { return nil }
    return .task(card: false, subtask: row.nest.isSubtask)
}

private struct LaterRowView: View {
    let row: LaterDisplay
    let model: PanelModel
    let cursorSpace: Namespace.ID

    var body: some View {
        let why = row.task.flatMap(model.laterWhy)
        let checked = row.phase != nil
        let canAct = !checked && !row.provisional && row.task != nil
        TaskRow(spec: spec(why: why, checked: checked, canAct: canAct), model: model, cursorSpace: cursorSpace) {
            InlineMessageLine(id: row.id, model: model)
            StartNoteLine(id: row.id, model: model)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.title)
        .accessibilityValue(spokenParts([checked ? "Done" : nil, nestSpoken(row.nest), why?.factsText, row.task?.shownProject.map { "Project \($0)" },
                                         model.inlineMessages[row.id], model.startNotes[row.id]?.text]))
        .contextMenu { if let task = row.task, canAct { NestActions(taskID: task.id, id: row.id, title: row.title, nest: row.nest, model: model) } }
        .accessibilityActions {
            if let task = row.task, canAct {
                if !model.movesWithParent(task.id) { Button("Move to Today") { model.moveLaterToToday(task) } }
                if model.startsInClaude { Button("Start in Claude") { model.startInClaude(StartTarget(kind: .task, id: task.id), from: row.id) } }
                Button("Mark done") { model.complete(task, from: row.id) }
                NestActions(taskID: task.id, id: row.id, title: row.title, nest: row.nest, model: model)
            }
            if row.undoOffered { Button("Undo") { model.undo(row.id) } }
            if let url = why?.originURL { Button("Open the source") { model.open(url) } }
        }
    }

    private func spec(why: WhyLine?, checked: Bool, canAct: Bool) -> RowSpec {
        var spec = RowSpec(id: row.id, title: row.title)
        spec.leading = .tick(checked: checked, enabled: canAct, label: checked ? "Done: \(row.title)" : "Mark done: \(row.title)") {
            if let task = row.task { model.complete(task, from: row.id) }
        }
        spec.trailing = .chip(row.task?.dateChip(now: model.rowNow, clock: model.clock))
        spec.project = row.task?.shownProject
        spec.chipHelp = row.task.flatMap { dueAndRepeatLabel(date: $0.dueDate, time: $0.dueTime, recurring: $0.recurring, now: model.rowNow, clock: model.clock) }
        spec.detailHelp = why.map { "\(row.title)\n\($0.factsText)" }
        spec.quiet = checked || row.provisional
        spec.struck = checked
        spec.hovered = model.isHovered(row.id) && !checked
        spec.inCursor = model.isCursor(row.id)
        model.applyNest(row.nest, to: &spec, taskID: row.task?.id, canAct: canAct)
        if row.undoOffered {
            spec.buttons = [model.undoButton(row.id)]
            spec.revealed = true
        } else if canAct, let task = row.task, let undo = model.nestUndoButton(task.id, title: row.title) {
            spec.buttons = [undo]
            spec.revealed = true
        } else if canAct, let task = row.task {
            spec.buttons = [model.movesWithParent(task.id) ? nil : RowButton(title: "Today", label: "Move to Today: \(row.title)") { model.moveLaterToToday(task) },
                            model.startButton(StartTarget(kind: .task, id: task.id), row: row.id, title: row.title),
                            model.sourceButton(why?.originURL),
                            model.unnestButton(task.id, row: row.id, title: row.title, nest: row.nest)].compactMap { $0 }
            spec.revealed = model.reveals(row.id)
        }
        return spec
    }
}

private struct IssueList: View {
    let model: PanelModel
    let cursorSpace: Namespace.ID

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(model.content.repoIssues.enumerated()), id: \.element.id) { index, issue in
                let id = RowID.listItem("issue:\(issue.id)")
                // The whole row is the link, and the arrow says so.
                Button { model.open(issue.url) } label: {
                    TaskRow(spec: spec(issue, id: id), model: model, cursorSpace: cursorSpace)
                        .contentShape(Rectangle())
                }
                .reportFrame(id, to: model)
                .modifier(RowCell(id: id, index: index, count: model.content.repoIssues.count))
                .buttonStyle(PressStyle())
                .allowsWindowActivationEvents()
                .help("\(issue.title)\n\(issue.repository) #\(issue.number)")
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(issue.title)
                .accessibilityValue("\(issue.repository) #\(issue.number)")
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("Opens on GitHub")
            }
            if let status = model.content.githubStatus {
                ListNote(text: status).reportFrame(.listItem("note:github"), to: model)
            }
        }
    }

    private func spec(_ issue: RepoIssue, id: RowID) -> RowSpec {
        var spec = RowSpec(id: id, title: issue.title)
        spec.leading = .glyph("number")
        spec.trailing = .words("#\(issue.number) \u{2197}")
        return spec
    }
}

/// The fine print about what's feeding the list. It's on the foot of the list, and never on the short view.
private struct AppStatusList: View {
    /// Read so this lays out again when a theme changes the rhythm (`StageGeometry.rhythm`).
    @Environment(\.theme) private var rhythmTheme
    let model: PanelModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(model.moreNotes, id: \.self) { StatusNoteLine(note: $0, model: model) }
        }
        .padding(.horizontal, StageGeometry.gutter)
        .padding(.vertical, 6)
    }
}
