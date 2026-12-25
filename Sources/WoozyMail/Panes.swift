// The two panes under an email, the Add task strip and the reply, and the writing pieces the reply shares with a new email: the sentence with a blank ("Reply to Tobias, saying ____") and Draft it on its line, the paper box the words go in, and the Send row with its paperclip.
import SwiftUI
import UniformTypeIdentifiers
import WoozyMailCore

/// A pane's top rule, its short title and the note under it that says what it is for.
private struct PaneFrame<Content: View>: View {
    var title: String
    var note: String
    @ViewBuilder var content: Content
    @Environment(\.ink) private var ink

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(title).type(.body, .semibold).foregroundStyle(ink.primary).accessibilityAddTraits(.isHeader)
                Text(note).type(.note).foregroundStyle(ink.secondary).fixedSize(horizontal: false, vertical: true)
            }
            content
        }
        .padding(.top, Space.l)
        .overlay(alignment: .top) { Rectangle().fill(ink.rule).frame(height: ink.hairline) }
    }
}

struct TaskStrip: View {
    @Bindable var model: AppModel
    var row: InboxRow
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot
    @FocusState private var titleFocused: Bool

    var body: some View {
        if let form = model.taskForm {
            PaneFrame(title: "New task", note: freshBrief(row) == nil ? "For \(model.todoName). Change anything before adding it." : "For \(model.todoName), filled in from the email. Change anything before adding it.") {
                FactRow(label: "Task", alignment: .center) {
                    if isSnapshot {
                        Text(form.title).type(.body).boxField(focused: true)
                    } else {
                        TextField(text: Binding(get: { model.taskForm?.title ?? "" }, set: { model.taskForm?.title = $0 }),
                                  prompt: Text("What to do").foregroundStyle(ink.secondary)) { Text("Task") }
                            .textFieldStyle(.plain)
                            .type(.body)
                            .focused($titleFocused)
                            .onSubmit { Task { await model.addTask() } }
                            .boxField(focused: titleFocused)
                            .accessibilityLabel("Task title")
                    }
                }
                FactRow(label: "Due") {
                    if let deadline = form.deadline, let label = deadlineLabel(deadline, now: model.now) {
                        Flow(spacing: Space.s, lineSpacing: Space.xs) {
                            Text(label.full).type(.body, label.tone == .plain ? .regular : .semibold).foregroundStyle(ink.tone(label.tone))
                            Text("from the email: “\(deadline.quote)”").type(.note).foregroundStyle(ink.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    } else {
                        Text("No date. The email doesn't give one, so none is set.").type(.note).foregroundStyle(ink.secondary)
                    }
                }
                FactRow(label: "Project", alignment: .center) {
                    let value = form.project ?? "None"
                    Dropdown(title: value, dot: ink.projectDot(value), label: "Project") {
                        ForEach(["None"] + form.projectOptions, id: \.self) { option in
                            Button(option) { model.taskForm?.project = option == "None" ? nil : option }
                        }
                    }
                }
                FactRow(label: "Priority", alignment: .center) {
                    Dropdown(title: form.priority.rawValue.capitalized, label: "Priority") {
                        ForEach(TaskPriority.allCases.map { $0.rawValue.capitalized }, id: \.self) { option in
                            Button(option) { if let priority = TaskPriority(rawValue: option.lowercased()) { model.taskForm?.priority = priority } }
                        }
                    }
                }
                if let error = model.taskError {
                    Text(error).type(.note).foregroundStyle(ink.red)
                }
                HStack(spacing: Space.s) {
                    MailButton(title: model.addingTask ? Verb.adding : "Add to \(model.todoName)", role: .primary, busy: model.addingTask,
                               help: "Add to \(model.todoName), Return") { Task { await model.addTask() } }
                        .accessibilityLabel("Add to \(model.todoName)")
                    TextButton(title: Verb.cancel, tone: .quiet, size: .regular, help: "Cancel, Esc") { model.closePane() }
                }
                .padding(.top, Space.xs)
            }
            .onAppear { if !isSnapshot { titleFocused = true } }
        }
    }
}

// MARK: - Writing, shared by the reply and a new email

/// Explicit AI drafting, separate from the message body. The field keeps its full width when Draft it appears.
struct DraftSentence<Prefix: View, F: Hashable>: View {
    var label: String
    @Binding var line: String
    var placeholder: String
    var focus: FocusState<F?>.Binding
    var field: F
    /// Draft it shows: the blank holds words not yet drafted from.
    var ready: Bool
    /// Something is being drafted: the blank keeps its words and takes no clicks.
    var writing: Bool
    var disabled: Bool
    var submit: () -> Void
    var draft: () -> Void
    @ViewBuilder var prefix: Prefix
    @Environment(\.ink) private var ink

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(spacing: Space.s) {
                Text("Draft with AI (optional)")
                    .type(.note, .semibold)
                    .foregroundStyle(ink.secondary)
                Spacer(minLength: 0)
                TextButton(title: Verb.draftIt, tone: .accent, help: Verb.help(Verb.draftIt, key: "Return"), action: draft)
                    .opacity(ready ? 1 : 0)
                    .allowsHitTesting(ready && !writing)
                    .disabled(!ready || disabled || writing)
                    .accessibilityHidden(!ready)
            }
            prefix.fixedSize(horizontal: false, vertical: true)
            LineField(label: label, text: $line, placeholder: placeholder, focus: focus, field: field, width: nil, style: .body)
                .onSubmit(submit)
                .disabled(disabled)
                .allowsHitTesting(!writing)
        }
    }
}

/// The paper box the words of a reply or a new email are written in. Its edge sits on the text edge like every filled
/// control. Empty, it offers to be typed in; while a draft is on its way, a slow dot and "Drafting…" sit where the words will come.
struct WritingBox<F: Hashable>: View {
    var label: String
    @Binding var text: String
    var placeholder: String
    var writing: Bool
    var disabled: Bool
    var focus: FocusState<F?>.Binding
    var field: F
    var minHeight: CGFloat
    /// Stop, beside "Drafting…". Typing in the box calls the draft off too.
    var stop: (() -> Void)?
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot
    /// Where the cursor is. Set only to bring it to the top of a box that holds nothing but a signature.
    @State private var selection: TextSelection?

    /// Nothing written yet: the box is empty, or holds only a signature under the first line.
    private var blank: Bool { SignatureText.split(text).words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        if isSnapshot {
            Group {
                if text.isEmpty { empty } else {
                    ZStack(alignment: .topLeading) {
                        Text(text).type(.body).lineSpacing(5).foregroundStyle(ink.primary)
                        if blank { empty }
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .boxField(multiline: true, minHeight: minHeight)
            .fixedSize(horizontal: false, vertical: true)
        } else {
            ZStack(alignment: .topLeading) {
                TextEditor(text: $text, selection: $selection)
                    .scrollContentBackground(.hidden)
                    .font(ink.font(.body))
                    .lineSpacing(5)
                    .foregroundStyle(ink.primary)
                    .focused(focus, equals: field)
                    .disabled(disabled)
                    .accessibilityLabel(label)
                    // The editor's own inset, taken back so its words start where the placeholder's do.
                    .padding(.horizontal, -5)
                if blank {
                    empty.allowsHitTesting(writing).accessibilityHidden(!writing)
                }
            }
            .boxField(focused: focus.wrappedValue == field, multiline: true, minHeight: minHeight)
            // A box that opens with only a signature in it is written in above the signature, not after it.
            .onChange(of: focus.wrappedValue == field) { _, focused in
                if focused && blank && !text.isEmpty { selection = TextSelection(insertionPoint: text.startIndex) }
            }
            // A click anywhere in the box, not only on a line of text, puts the cursor in it.
            .contentShape(RoundedRectangle(cornerRadius: ink.radius.box, style: .continuous))
            .simultaneousGesture(TapGesture().onEnded { if !disabled { focus.wrappedValue = field } })
        }
    }

    private var empty: some View {
        HStack(alignment: .center, spacing: Space.s) {
            if writing { ProgressDot().accessibilityHidden(true) }
            Text(writing ? Verb.drafting : placeholder).type(.body).foregroundStyle(ink.secondary)
            if writing, let stop {
                TextButton(title: Verb.stop, tone: .accent, help: "Stop drafting. Your own words stay.", action: stop)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The bottom of a reply or a new email: the one primary Send, clearly named writing tools, then on the far side what is left
/// (a quiet note, or Discard draft).
struct SendRow<Trailing: View>: View {
    /// "Send", "Sending…", "Getting files…".
    var title: String
    var busy: Bool
    var enabled = true
    /// For VoiceOver: "Send to Nadia". Nil reads the title.
    var sendLabel: String? = nil
    var sendHint: String = "Sends it. Command Return."
    var attachHelp: String
    var attachDisabled: Bool
    var send: () -> Void
    var attach: () -> Void
    /// Opens Send later (ScheduledViews.swift), when it is offered; `laterOn` while its menu is open.
    var later: (() -> Void)? = nil
    var laterOn = false
    /// Optional writing tools (Share free times & Reply snippets) shown beside Attach when provided.
    var toolsModel: AppModel? = nil
    @ViewBuilder var trailing: Trailing

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Space.l) {
                actions
                Spacer(minLength: Space.s)
                trailing
            }
            VStack(alignment: .leading, spacing: Space.s) {
                Flow(spacing: Space.l, lineSpacing: Space.s) { actions }
                HStack {
                    Spacer(minLength: 0)
                    trailing
                }
            }
        }
    }

    @ViewBuilder private var actions: some View {
        MailButton(title: title, role: .primary, busy: busy, help: Verb.help(Verb.send, key: "⌘Return"), action: send)
            .disabled(!enabled && !busy)
            .accessibilityLabel(sendLabel ?? title)
            .accessibilityHint(sendHint)
        if let later {
            SendLaterButton(on: laterOn, action: later).disabled(!enabled || busy)
        }
        TextButton(title: "Attach", tone: .quiet, size: .regular, help: attachHelp, action: attach)
            .disabled(attachDisabled)
        if let toolsModel {
            WritingToolMenus(model: toolsModel, disabled: attachDisabled)
        }
    }
}

/// A writing tool's name, drawn as the quiet doing words beside it are.
private struct ToolWord: View {
    var title: String
    @Environment(\.ink) private var ink

    var body: some View {
        // A menu's label drops the theme's letter case and weight, so both are set on the words themselves.
        Text(ink.style.label.uppercase ? title.uppercased() : title)
            .font(ink.font(.body, .regular, role: .label))
            .tracking(ink.tracking(.body, role: .label))
            .underline(ink.style.links == .underlinedInk)
            .foregroundStyle(ink.secondary)
            .lineLimit(1)
            .frame(minHeight: Height.regular)
            .contentShape(Rectangle())
    }
}

/// Clearly labelled writing-tool menus beside Attach in Reply and Compose.
struct WritingToolMenus: View {
    @Bindable var model: AppModel
    var disabled: Bool
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot

    var body: some View {
        if !isSnapshot {
            if model.calendarIsOn {
                Menu {
                    ForEach(FreeTimes.RangeChoice.allCases, id: \.self) { choice in
                        Button(choice.title) { _ = model.shareFreeTimes(choice) }
                    }
                } label: { ToolWord(title: "Free times") }
                .menuStyle(.button)
                .buttonStyle(FaceStyle(radius: 5, scales: false))
                .menuIndicator(.hidden)
                .fixedSize()
                .disabled(disabled)
                .help("Insert free times from your calendar")
                .accessibilityLabel("Insert free times")
            }
            Menu {
                if model.snippets.items.isEmpty {
                    Text("No snippets yet")
                } else {
                    ForEach(model.snippets.items) { snippet in
                        Button(snippet.shortcut.isEmpty ? snippet.name : "\(snippet.name)  \(snippet.shortcut)") {
                            _ = model.useSnippet(snippet.id)
                        }
                    }
                }
                Divider()
                Button("Manage snippets…") { model.openSetup(page: .writing) }
            } label: { ToolWord(title: "Snippets") }
            .menuStyle(.button)
            .buttonStyle(FaceStyle(radius: 5, scales: false))
            .menuIndicator(.hidden)
            .fixedSize()
            .disabled(disabled)
            .help("Insert a saved snippet (or type its ;shortcut)")
            .accessibilityLabel("Insert snippet")
        }
    }
}

// MARK: - The reply

/// The reply under an open email, as one sentence with a blank: "Reply to Tobias, saying ____". The reader's directions sit
/// under it as chips when it gave any, then one white box holds the reply, then Send and a paperclip. Only Send sends.
struct DraftPane: View {
    @Bindable var model: AppModel
    var row: InboxRow
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot
    @FocusState private var focus: Field?

    private enum Field { case line, text, adjust }

    private var directions: [String] { freshBrief(row)?.directions ?? [] }
    private var draft: AppModel.DraftState { model.draft }
    /// The chip the reply was written from, while the blank still says its words. An edit in the blank unpicks it.
    private var picked: String? {
        guard let direction = draft.direction,
              AppModel.inSentence(direction).caseInsensitiveCompare(draft.line.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame
        else { return nil }
        return direction
    }
    /// Draft it shows at the end of the blank once it holds words the reply was not already written from.
    private var writeReady: Bool {
        !draft.line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !draft.writing && !model.lineIsWritten
    }

    var body: some View {
        let names = model.replyNames(row)
        VStack(alignment: .leading, spacing: 0) {
            // No close button of its own: the toolbar's close circle closes the reply, so the blank gets the width.
            DraftSentence(label: "Say what the reply should say", line: $model.draft.line, placeholder: "what you want to say",
                          focus: $focus, field: .line, ready: writeReady, writing: draft.writing, disabled: draft.sending,
                          submit: {
                              // The blank still says what the reply was written from: Return goes on to the reply instead of writing it again.
                              if model.lineIsWritten { focus = .text } else { Task { await model.writeFromLine() } }
                          },
                          draft: { Task { await model.writeFromLine() } }) { prefix(names) }
            if !directions.isEmpty {
                Flow(spacing: Space.xl, lineSpacing: Space.s) {
                    ForEach(directions, id: \.self) { direction in
                        Chip(kind: .choice, title: direction, on: picked == direction, busy: draft.writing && picked == direction) {
                            Task { await model.pickDirection(direction) }
                        }
                        .disabled(draft.sending)
                        .accessibilityHint("Writes a reply in this direction")
                    }
                }
                .padding(.top, Space.m)
            }
            WritingBox(label: "Your reply", text: $model.draft.text, placeholder: "Or write it yourself", writing: draft.writing,
                       disabled: draft.sending, focus: $focus, field: .text, minHeight: 120,
                       stop: { model.stopDrafting() })
                .padding(.top, Space.m)
            if !draft.writing, !draft.sending, model.draftHasWords {
                AdjustLine(model: model, focus: $focus, field: Field.adjust).padding(.top, Space.m)
            }
            if !draft.files.isEmpty {
                FileList(files: draft.files) { model.removeReplyFile($0) }.padding(.top, Space.m)
            }
            if let error = draft.error {
                HStack(alignment: .top, spacing: Space.s) {
                    Text(error).type(.note).foregroundStyle(ink.red).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    TextButton(title: "AI Settings", tone: .quiet, size: .compact) {
                        model.openSetup(page: .writing)
                    }
                }
                .padding(.top, Space.m)
            } else if let alert = model.aiHealthAlert {
                let shape = RoundedRectangle(cornerRadius: ink.radius.compact, style: .continuous)
                HStack(alignment: .top, spacing: Space.s) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .icon(12, .semibold)
                        .foregroundStyle(alert.fellBackToOnDevice ? ink.amber : ink.red)
                        .padding(.top, 2)
                    Text(alert.summary)
                        .type(.small)
                        .foregroundStyle(ink.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: Space.xs)
                    TextButton(title: "Fix AI", tone: .quiet, size: .compact) {
                        model.openSetup(page: .writing)
                    }
                    TextButton(title: "Dismiss", tone: .quiet, size: .compact) {
                        model.dismissAIHealthAlert()
                    }
                }
                .padding(Space.s)
                .background(shape.fill((alert.fellBackToOnDevice ? ink.amber : ink.red).opacity(ink.isDark ? 0.16 : 0.10)))
                .overlay(shape.strokeBorder((alert.fellBackToOnDevice ? ink.amber : ink.red).opacity(0.4), lineWidth: ink.hairline))
                .padding(.top, Space.m)
            }
            if draft.missingAttachment {
                MissingAttachmentLine(attach: { FilePanels.pickFiles { model.addReplyFiles($0) } }, sendAnyway: { Task { await model.sendReplyAnyway() } })
                    .padding(.top, Space.m)
            }
            // The last send gave no clear answer: Send is off until he has looked and says to send it anyway.
            if draft.maySent, !draft.sending {
                MaySentLine(sendAnyway: { Task { await model.sendReplyAnyway() } }).padding(.top, Space.m)
            } else if draft.newerSince {
                Text("A newer message arrived after you wrote this. It is below.").type(.note, .semibold).foregroundStyle(ink.amber)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, Space.m)
            }
            SendRow(title: draft.sending ? Verb.sending : Verb.send, busy: draft.sending, enabled: model.canSend,
                    sendLabel: "Send to \(model.replyWords(row).sendTo)", sendHint: "Sends this reply. Command Return.",
                    attachHelp: "Attach files. You can also drop them on the reply.", attachDisabled: draft.sending,
                    send: { Task { await model.sendReply() } }, attach: { FilePanels.pickFiles { model.addReplyFiles($0) } },
                    later: { model.toggleSendLater(.reply(row.id)) }, laterOn: model.scheduled.menu == .reply(row.id),
                    toolsModel: model) {
                // Under the box it describes, so it never pushes the sentence's blank onto a line of its own.
                if draft.kept != nil && draft.text == draft.kept {
                    Text("Kept from earlier").type(.note).foregroundStyle(ink.secondary).fixedSize()
                }
            }
            .padding(.top, Space.m)
        }
        // Files dropped anywhere on the reply go with it. Not in a still: ImageRenderer can't draw a drop target.
        .modifier(FileDropTarget(on: !isSnapshot) { model.addReplyFiles($0) })
        // Typing while a draft is on its way calls the draft off and keeps what was typed; also expands ;shortcut snippets.
        .onChange(of: model.draft.text) { _, text in
            if draft.writing && !text.isEmpty { model.stopDrafting() }
            model.checkReplySnippetExpansion(text)
        }
        .onChange(of: model.draft.text.isEmpty) { wasEmpty, isEmpty in
            // A draft arriving puts the cursor in it.
            if wasEmpty && !isEmpty && !model.draft.writing && focus == nil { focus = .text }
        }
        // Reply in the toolbar while the reply is open: the caret goes back to the box.
        .onChange(of: model.replyFocusTick) { _, _ in if !draft.writing && !draft.sending { focus = .text } }
        .onAppear { if !isSnapshot { focus = openingFocus } }
    }

    /// The cursor opens in the box, for a kept reply, an empty one with its chips ready, and one being drafted.
    private var openingFocus: Field? {
        // The box is never locked: with a draft on its way the caret is already in it, and typing calls the draft off.
        .text
    }

    private func prefix(_ names: (everyone: String, sender: String, others: Bool, line: String)) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text("Reply to ").type(.body).foregroundStyle(ink.secondary)
            if names.others {
                // The comma comes inside the menu, so its chevron sits between the two parts of the sentence, not inside one.
                MenuWord(title: draft.replyAll ? names.everyone : "just \(names.sender)", tail: ",", style: .body, colour: ink.primary,
                         label: "Who the reply goes to") {
                    Button { model.draft.replyAll = true } label: {
                        if draft.replyAll { Label(names.everyone, systemImage: "checkmark") } else { Text(names.everyone) }
                    }
                    Button { model.draft.replyAll = false } label: {
                        if draft.replyAll { Text("Just \(names.sender)") } else { Label("Just \(names.sender)", systemImage: "checkmark") }
                    }
                }
                .help(names.line)
                .disabled(draft.sending)
                // The menu's small chevron sets its baseline a point and a half above its words; this puts the words on the sentence's line.
                .alignmentGuide(.firstTextBaseline) { $0[.firstTextBaseline] + 1.5 }
                Text(" saying").type(.body).foregroundStyle(ink.secondary)
            } else {
                Text(names.sender).type(.body).foregroundStyle(ink.primary).help(names.line)
                Text(", saying").type(.body).foregroundStyle(ink.secondary)
            }
        }
    }
}

/// Takes files dropped on the view it wraps, when `on`. Off in pictures: ImageRenderer can't draw a drop target.
struct FileDropTarget: ViewModifier {
    var on: Bool
    var add: @MainActor ([URL]) -> Void

    func body(content: Content) -> some View {
        if on {
            content.onDrop(of: [.fileURL], isTargeted: nil) { providers in
                FileDrops.read(providers, add)
                return true
            }
        } else {
            content
        }
    }
}

/// Reads the file addresses out of a drop.
enum FileDrops {
    @MainActor
    static func read(_ providers: [NSItemProvider], _ done: @escaping @MainActor ([URL]) -> Void) {
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url, url.isFileURL else { return }
                Task { @MainActor in done([url]) }
            }
        }
    }
}
