// The answers under an open email: numbered lines, each opening in its own place into a draft that can be changed, the last one empty for your own words. Only Send sends.
import SwiftUI
import WoozyMailCore

struct UnfoldReply: View {
    @Bindable var model: AppModel
    var row: InboxRow
    @Environment(\.ink) private var ink
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// What the list scrolls to when a draft opens.
    static let anchor = "the draft"

    private var answers: [String] { model.answers(for: row) }
    private var drafting: Bool { model.pane == .draft }
    /// The answer whose line is open as the draft. Nil with a draft open means it is your own.
    private var picked: String? { drafting ? model.draft.direction.flatMap { answers.contains($0) ? $0 : nil } : nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let item = model.scheduledReply(row.id) { ScheduledReplyLine(model: model, item: item).padding(.bottom, Space.m) }
            if model.donePromptKey == row.id, let link = row.link, !link.done {
                DonePrompt(model: model, title: link.title).padding(.bottom, Space.m)
            } else if model.nextPromptKey == row.id, let next = model.nextNeedingName {
                NextLine(model: model, name: next).padding(.bottom, Space.m)
            }
            if drafting || model.takesReply(row) {
                heading
                ForEach(Array(answers.enumerated()), id: \.element) { index, answer in
                    BandRule()
                    AnswerLine(number: index + 1, title: answer, on: picked == answer) { model.pickAnswer(answer) }
                    if picked == answer { draft }
                }
                BandRule()
                AnswerLine(number: answers.count + 1, title: ownTitle, on: drafting && picked == nil, numbered: !answers.isEmpty) { model.startOwnReply() }
                if drafting, picked == nil { draft }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Reply")
    }

    private var ownTitle: String {
        if model.hasKeptDraft(row.id), !drafting { return "Go on with your draft" }
        return row.thread.isReplied ? "Write another reply" : "Write your own"
    }

    private var heading: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.l) {
            Text(answers.isEmpty ? "Reply" : "Start a reply").type(.note).foregroundStyle(ink.secondary).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            // Are you free on the day it asks about? One line, which opens that day.
            if let free = model.freeLine(for: row) { FreeLink(words: free.words) { model.openCalendar(on: free.day) } }
        }
        .frame(height: 34)
    }

    private var draft: some View {
        UnfoldDraft(model: model, row: row)
            .id(Self.anchor)
            .padding(.bottom, Space.l)
            .transition(.opacity)
    }
}

/// "Friday is clear from 8 am to 4 pm": quiet words with a line under them, since they lead to the calendar.
private struct FreeLink: View {
    var words: String
    var action: () -> Void
    @Environment(\.ink) private var ink
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(words).type(.note).foregroundStyle(hovering ? ink.primary : ink.secondary)
                .overlay(alignment: .bottom) { Rectangle().fill(hovering ? ink.primary : ink.secondary.opacity(0.6)).frame(height: 1).offset(y: 2) }
                .lineLimit(1)
                .contentShape(Rectangle())
        }
        .buttonStyle(FaceStyle(radius: 3, scales: false))
        .onHover { hovering = $0 }
        .help("Open that day in the calendar")
    }
}

/// One answer: its number, which is also its key, and what it says.
private struct AnswerLine: View {
    var number: Int
    var title: String
    var on: Bool
    var numbered = true
    var action: () -> Void
    @Environment(\.ink) private var ink
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                if numbered { Text("\(number)").type(.note).foregroundStyle(ink.secondary).monospacedDigit().frame(width: 26, alignment: .leading) }
                Text(title).font(ink.words(17, on ? .semibold : .medium)).foregroundStyle(ink.primary)
                    .fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 7)
            .frame(minHeight: Unfold.answer)
            .background(hovering && !on ? ink.hover : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle(radius: 0))
        .onHover { hovering = $0 }
        .accessibilityLabel(numbered ? "\(number), \(title)" : title)
        .accessibilityHint(on ? "" : "Opens a draft you can change. Nothing is sent.")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The draft under the line that opened it: the words on paper, what can be changed about them, then Send, Cancel and who it
/// goes to.
private struct UnfoldDraft: View {
    @Bindable var model: AppModel
    var row: InboxRow
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot
    @FocusState private var focus: Field?

    private enum Field { case line, text, adjust }

    private var draft: AppModel.DraftState { model.draft }
    private var lineReady: Bool { !draft.line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !model.lineIsWritten }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            WritingBox(label: "Your reply", text: $model.draft.text, placeholder: "Write to \(model.replyWords(row).sendTo)", writing: draft.writing,
                       disabled: draft.sending, focus: $focus, field: .text, minHeight: 120, stop: { model.stopDrafting() })
            if !draft.writing, !draft.sending {
                if model.draftHasWords {
                    AdjustLine(model: model, focus: $focus, field: Field.adjust)
                } else {
                    askForDraft
                }
            }
            if !draft.files.isEmpty { FileList(files: draft.files) { model.removeReplyFile($0) } }
            notices
            send
            to
        }
        // Not in a still: ImageRenderer can't draw a drop target.
        .modifier(FileDropTarget(on: !isSnapshot) { model.addReplyFiles($0) })
        // Typing while a draft is on its way calls it off and keeps what was typed; also expands ;shortcut snippets.
        .onChange(of: model.draft.text) { _, text in
            if draft.writing && !text.isEmpty { model.stopDrafting() }
            model.checkReplySnippetExpansion(text)
        }
        .onChange(of: model.draft.text.isEmpty) { wasEmpty, isEmpty in
            if wasEmpty && !isEmpty && !model.draft.writing && focus == nil { focus = .text }
        }
        .onChange(of: model.replyFocusTick) { _, _ in if !draft.writing && !draft.sending { focus = .text } }
        .onAppear { if !isSnapshot { focus = .text } }
    }

    /// Your own draft, still empty: say what it should say to have it written, only when asked.
    private var askForDraft: some View {
        LineField(label: "Say what the reply should say", text: $model.draft.line, placeholder: "or say what to write, and Claude drafts it", focus: $focus,
                  field: Field.line, width: nil, style: .body, trailingInset: lineReady ? 76 : 0)
            .onSubmit { Task { await model.writeFromLine() } }
            .overlay(alignment: .trailing) {
                if lineReady { TextButton(title: Verb.draftIt, tone: .accent, help: Verb.help(Verb.draftIt, key: "Return")) { Task { await model.writeFromLine() } } }
            }
    }

    @ViewBuilder private var notices: some View {
        if let error = draft.error {
            HStack(alignment: .top, spacing: Space.s) {
                Text(error).type(.note).foregroundStyle(ink.red).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                TextButton(title: "AI Settings") { model.openSetup(page: .writing) }
            }
        } else if let alert = model.aiHealthAlert {
            HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                Text(alert.summary).type(.note).foregroundStyle(alert.fellBackToOnDevice ? ink.amber : ink.red).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: Space.xs)
                TextButton(title: "Fix AI") { model.openSetup(page: .writing) }
                TextButton(title: "Dismiss") { model.dismissAIHealthAlert() }
            }
        }
        if draft.missingAttachment {
            MissingAttachmentLine(attach: attach, sendAnyway: { Task { await model.sendReplyAnyway() } })
        }
        // The last send gave no clear answer: Send is off until you have looked and say to send it anyway.
        if draft.maySent, !draft.sending {
            MaySentLine(sendAnyway: { Task { await model.sendReplyAnyway() } })
        } else if draft.newerSince {
            Text("A newer message arrived after you wrote this. It is above.").type(.note, .semibold).foregroundStyle(ink.amber)
                .fixedSize(horizontal: false, vertical: true)
        }
        // A clash is said before the reply is sent.
        if let clash = model.predrafts[row.id]?.calendar, clash.hasPrefix("Clashes") {
            Text("Your calendar: \(clash.prefix(1).lowercased() + clash.dropFirst())").type(.note, .semibold).foregroundStyle(ink.amber)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var send: some View {
        Flow(spacing: Space.l, lineSpacing: Space.s) {
            MailButton(title: draft.sending ? Verb.sending : Verb.send, role: .primary, busy: draft.sending, help: Verb.help(Verb.send, key: "⌘Return")) {
                Task { await model.sendReply() }
            }
            .disabled(!model.canSend && !draft.sending)
            .accessibilityLabel("Send to \(model.replyWords(row).sendTo)")
            .accessibilityHint("Sends this reply. Command Return.")
            TextButton(title: Verb.cancel, size: .regular, help: "Close it, Esc. What you wrote is kept.") { model.closePane() }.disabled(draft.sending)
            SendLaterButton(on: model.scheduled.menu == .reply(row.id)) { model.toggleSendLater(.reply(row.id)) }.disabled(!model.canSend || draft.sending)
            TextButton(title: Verb.attach, size: .regular, help: "Attach files. You can also drop them on the reply.", action: attach).disabled(draft.sending)
            WritingToolMenus(model: model, disabled: draft.sending)
        }
    }

    /// "To Nadia, from Freelance. Nothing goes out until you press Send." With more people on the thread, the name is a menu.
    private var to: some View {
        let names = model.replyNames(row)
        return HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text("To ")
            if names.others {
                MenuWord(title: draft.replyAll ? names.everyone : "just \(names.sender)", style: .note, colour: ink.primary, label: "Who the reply goes to") {
                    Button { model.draft.replyAll = true } label: { if draft.replyAll { Label(names.everyone, systemImage: "checkmark") } else { Text(names.everyone) } }
                    Button { model.draft.replyAll = false } label: { if draft.replyAll { Text("Just \(names.sender)") } else { Label("Just \(names.sender)", systemImage: "checkmark") } }
                }
                .help(names.line)
                .disabled(draft.sending)
                .alignmentGuide(.firstTextBaseline) { $0[.firstTextBaseline] + 1.5 }
            } else {
                Text(names.sender).help(names.line)
            }
            Text(", from \(row.account.label). Nothing goes out until you press Send.").lineLimit(2).fixedSize(horizontal: false, vertical: true)
        }
        .type(.note)
        .foregroundStyle(ink.secondary)
    }

    private func attach() { FilePanels.pickFiles { model.addReplyFiles($0) } }
}
