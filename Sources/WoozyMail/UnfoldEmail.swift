// The inside of an open line: the email's details in the left column, the email and the answers to it in the middle, and its actions down the right (or in a row along the bottom of a narrow window).
import AppKit
import SwiftUI
import WoozyMailCore

struct OpenEmail: View {
    @Bindable var model: AppModel
    var row: InboxRow
    var headline: String
    var headerHeight: CGFloat
    var bandHeight: CGFloat
    @Environment(\.ink) private var ink
    @Environment(\.unfold) private var columns
    @Environment(\.isSnapshot) private var isSnapshot
    @State private var actionsHeight: CGFloat = 0

    private var brief: Brief? { freshBrief(row) }

    var body: some View {
        Group {
            if columns.stacked {
                VStack(alignment: .leading, spacing: Space.l) { details; middle }
            } else {
                HStack(alignment: .top, spacing: columns.gap) {
                    details.frame(width: columns.left, alignment: .leading)
                    middle.frame(maxWidth: .infinity, alignment: .leading)
                    // The actions stay beside the email however far it scrolls.
                    EmailActions(model: model, row: row)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { actionsHeight = $0 }
                        .modifier(StaysInView(on: !isSnapshot, room: bandHeight - headerHeight - actionsHeight - Space.xl, below: headerHeight))
                        .frame(width: columns.right)
                }
            }
        }
        .padding(.leading, columns.leading).padding(.trailing, columns.trailing)
        .padding(.top, Space.xs)
        .padding(.bottom, Space.xxl)
        .background { if Redraws.marksEmails { OpenEmailMarker() } }
    }

    // MARK: Details

    /// What the headline was made from, the sender's address, the account and the labels.
    private var details: some View {
        let from = row.thread.lastIncoming?.from ?? row.thread.messages.first?.from ?? MailAddress(email: row.account.email)
        return VStack(alignment: .leading, spacing: 10) {
            if brief != nil, headline != row.thread.subject {
                Text("AI summary of “\(row.thread.subject)”").fixedSize(horizontal: false, vertical: true)
            } else if brief == nil, !row.thread.isBulk {
                Text(noBriefWords(row, engine: model.snapshot.engine, reader: model.reader)).fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: Space.hair) {
                // Breaks are offered after the @ and before each dot, so a long address wraps where it reads. They would come along
                // in a selection, so the address is copied from its menu instead.
                Text(from.email.replacingOccurrences(of: "@", with: "@\u{200B}").replacingOccurrences(of: ".", with: "\u{200B}."))
                    .fixedSize(horizontal: false, vertical: true)
                    .help(from.email)
                    .contextMenu {
                        Button("Copy address") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(from.email, forType: .string) }
                    }
                    .accessibilityLabel(from.email)
                Text("To \(row.account.label)")
            }
            if !model.labels(for: row).isEmpty || !model.suggestedLabels(for: row).isEmpty { MailLabelBar(model: model, row: row, adds: false) }
            UnsubscribeLine(model: model, row: row)
        }
        .type(.note)
        .foregroundStyle(ink.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: The email

    private var middle: some View {
        VStack(alignment: .leading, spacing: 0) {
            InviteBlock(model: model, row: row).padding(.bottom, model.hasInviteCard(row.id) ? Space.l : 0)
            letter
        }
        .frame(maxWidth: Unfold.answers, alignment: .leading)
    }

    private var letter: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            EventLine(model: model, row: row)
            if let link = row.link { WoozyRow(link: link, deadline: brief?.deadline, now: model.now) }
            if model.pane == .task { TaskStrip(model: model, row: row) }
            if let error = model.actionError {
                Text(error).type(.note).foregroundStyle(ink.red).fixedSize(horizontal: false, vertical: true)
            }
            MessagesView(model: model, row: row, now: model.now, newestOnly: true)
                .environment(\.reading, Reading(width: Unfold.words, quote: brief?.deadline?.quote))
            // The email ends with room of its own, so the answers sit close under it.
            UnfoldReply(model: model, row: row).padding(.top, -Space.l)
        }
    }
}

/// How an email's plain words are set: no wider than this, with the words its due day came from underlined.
struct Reading: Equatable {
    var width: CGFloat = .infinity
    var quote: String?
}

extension EnvironmentValues {
    @Entry var reading: Reading = Reading()
}

extension AttributedString {
    /// Underlines the first place `quote` stands in the text, in `colour`. Nothing when it is not there word for word.
    func underlining(_ quote: String?, in colour: Color) -> AttributedString {
        guard let quote = quote?.trimmingCharacters(in: .whitespacesAndNewlines), !quote.isEmpty,
              let range = range(of: quote, options: .caseInsensitive) else { return self }
        var out = self
        out[range].underlineStyle = Text.LineStyle(pattern: .solid, color: colour)
        return out
    }
}

/// The event an email states, on a line of its own with Add to calendar at its end; or, once added, where it is; or the page it
/// links to that may say when.
private struct EventLine: View {
    @Bindable var model: AppModel
    var row: InboxRow
    @Environment(\.ink) private var ink

    var body: some View {
        if model.hasInviteCard(row.id) {
            EmptyView()
        } else if let made = row.event {
            line(made.event.title, when(made.event), note: "In your calendar", clash: false) {
                if model.calendarIsOn { TextButton(title: Verb.show, tone: .accent, help: "Show it in the calendar, ⌘2") { model.showInCalendar(made) } }
            }
        } else if let event = model.event(for: row) {
            let free = model.calendar.availability(for: event)
            let adding = model.addingEvent.contains(row.id)
            line(event.title, when(event), note: free ?? source(event), clash: free?.hasPrefix("Clashes") == true) {
                TextButton(title: adding ? Verb.adding : Verb.addToCalendar, tone: .accent, busy: adding, help: source(event)) { Task { await model.addToCalendarClick() } }
            }
        } else if let page = model.eventPage(for: row) {
            let reading = model.readingPage.contains(row.id)
            line("This links to a page on \(page.site) that may give the date", nil, note: nil, clash: false) {
                TextButton(title: reading ? "Reading the page…" : "Read the page", tone: .accent, busy: reading,
                           help: "Fetches \(page.site) once and looks for a date. The site can tell the link was opened.") { Task { await model.readEventPage() } }
            }
        }
    }

    private func line(_ title: String, _ when: String?, note: String?, clash: Bool, @ViewBuilder action: () -> some View) -> some View {
        VStack(spacing: 0) {
            BandRule()
            HStack(alignment: .firstTextBaseline, spacing: Space.l) {
                VStack(alignment: .leading, spacing: Space.hair) {
                    Text(title).type(.body, when == nil ? .regular : .semibold).foregroundStyle(ink.primary).fixedSize(horizontal: false, vertical: true)
                    if let when { Text(when).font(ink.words(15)).foregroundStyle(ink.primary).fixedSize(horizontal: false, vertical: true) }
                    if let note { Text(note).type(.note).foregroundStyle(clash ? ink.amber : ink.secondary).fixedSize(horizontal: false, vertical: true) }
                }
                Spacer(minLength: Space.s)
                action()
            }
            .padding(.vertical, 10)
            // A thread's first message brings its own rule.
            if row.thread.messages.count == 1 { BandRule() }
        }
        .accessibilityElement(children: .contain)
    }

    /// "Wednesday 2 Dec, 10:30 am to 12 pm, Marrickville centre".
    private func when(_ event: BriefEvent) -> String {
        var words = deadlineLabel(day: event.date, time: event.time, now: model.now)?.full ?? event.date
        if event.time != nil, let end = event.endTime.flatMap(readableTime) { words += " to \(end)" }
        if let place = event.place, !place.isEmpty { words += ", \(place)" }
        return words
    }

    private func source(_ event: BriefEvent) -> String {
        event.source?.host.map { "From the page on \($0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0): \(event.quote)" } ?? "“\(event.quote)”"
    }
}

// MARK: - Actions

/// Everything that can be done to the open email, as words with their keys. Only what applies is listed.
struct EmailActions: View {
    @Bindable var model: AppModel
    var row: InboxRow

    var body: some View {
        // With a reply or a task open those come first; the email itself waits.
        let busy = model.pane != .none
        VStack(spacing: 0) {
            ActionRow(title: row.thread.isReplied ? Verb.replyAgain : Verb.reply, key: "R", help: "Write your own reply, R") { model.startOwnReply() }
            Group {
                if model.movesToInbox(row.id) {
                    ActionRow(title: "To inbox", help: Verb.moveToInbox) { Task { await model.unarchive() } }
                } else if !model.isArchived(row.id) {
                    ActionRow(title: Verb.archive, key: "E", help: Verb.help(Verb.archive, key: "E")) { Task { await model.archive() } }
                    ActionRow(title: Verb.snooze, key: "B", help: Verb.help(Verb.snooze, key: "B")) {
                        if model.snoozeMenuKey == row.id { model.snoozeMenuKey = nil } else { model.openSnoozeMenu(row.id) }
                    }
                    .anchorPreference(key: SnoozeAnchorKey.self, value: .bounds) { ["toolbar": $0] }
                }
                if row.link == nil {
                    ActionRow(title: model.addingTask ? Verb.adding : Verb.addTask, key: "T", busy: model.addingTask, help: "Add task, T. Option-click to change it first") {
                        let edit = NSEvent.modifierFlags.contains(.option)
                        Task { await model.startTask(edit: edit) }
                    }
                }
                if model.canToggleHandled(row.id) {
                    let handled = model.row(row.id)?.isHandled == true
                    ActionRow(title: handled ? "Not handled" : "Handled", key: "H", help: Verb.help(handled ? Verb.markNotHandled : Verb.markHandled, key: "H")) {
                        model.toggleHandled(row.id)
                    }
                } else if model.isLeftOwed(row.id) {
                    ActionRow(title: "Not needed", help: "No reply needed: take it off Anything left? until they write again") { letGo { await model.noReplyNeeded(row.id) } }
                } else if model.isLeftSilent(row.id) {
                    ActionRow(title: "Done waiting", help: "Take it off Anything left? until someone writes on it again") { letGo { await model.doneWaiting(row.id) } }
                }
                MoreActions(model: model, row: row) { ActionRowFace(title: "More") }
            }
            .disabled(busy)
            Color.clear.frame(height: 14)
            ActionRow(title: "Next", key: "J", help: "Next email, J") { model.moveSelection(by: 1); model.openSelected() }
                .disabled(model.draft.sending)
            ActionRow(title: Verb.close, key: "Esc", help: busy ? "Close the reply, Esc. It is kept." : "Close, Esc") {
                if busy { model.closePane() } else { model.back() }
            }
            .disabled(model.draft.sending)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Actions")
    }

    /// Lets go of it and closes it, since its line leaves the list.
    private func letGo(_ work: @escaping () async -> Void) {
        Task { await work(); if model.openKey == row.id { model.back() } }
    }
}

/// The rest of the actions, as a menu behind the word it is given.
struct MoreActions<Face: View>: View {
    @Bindable var model: AppModel
    var row: InboxRow
    @ViewBuilder var face: Face
    @Environment(\.isSnapshot) private var isSnapshot

    var body: some View {
        Group {
            if isSnapshot { face } else {
                Menu { items } label: { face }
                    .menuStyle(.button)
                    .buttonStyle(FaceStyle(radius: 5, scales: false))
                    .menuIndicator(.hidden)
                    .accessibilityLabel("More actions")
            }
        }
        .anchorPreference(key: FollowUpAnchorKey.self, value: .bounds) { ["toolbar": $0] }
        .anchorPreference(key: LabelPickerAnchorKey.self, value: .bounds) { ["toolbar": $0] }
    }

    @ViewBuilder private var items: some View {
        Button("Forward  (F)") { model.forward() }
        Button("Labels…  (L)") { model.openLabelPicker(for: row.id, anchor: "toolbar") }
        Button("\(row.thread.isStarred ? Verb.removeStar : Verb.star)  (S)") { Task { await model.toggleStar() } }
        Button("\(Verb.markUnread)  (U)") { Task { await model.toggleUnread() } }
        if model.canRemind(row.id) || model.followUp(row.id) != nil {
            Button(model.followUp(row.id) == nil ? "Remind me if no reply…  (W)" : "Change the reminder…  (W)") { model.openFollowUpMenu(row.id) }
        }
        if row.event == nil, model.event(for: row) == nil, !model.hasInviteCard(row.id) {
            Button(model.addingEvent.contains(row.id) ? "Looking for a date…" : Verb.addToCalendar) { Task { await model.addToCalendarClick() } }
        }
        Divider()
        Button("Print…") { model.printOpenEmail() }
        Button("Save as PDF…") { model.saveOpenEmailAsPDF() }
        if let web = model.webLabel { Button(web) { model.openInWeb() } }
        Divider()
        SenderRuleButton(model: model, row: row)
    }
}

/// A narrow window's actions: one row along the bottom, in reach of the thumb and the eye whatever the email's length.
struct StackedActions: View {
    @Bindable var model: AppModel
    var row: InboxRow
    @Environment(\.unfold) private var columns

    var body: some View {
        let busy = model.pane != .none
        HStack(spacing: 0) {
            Group {
                BarWord(title: Verb.reply, help: Verb.help(Verb.reply, key: "R")) { model.startOwnReply() }
                Spacer(minLength: Space.s)
                if model.movesToInbox(row.id) {
                    BarWord(title: "To inbox", help: Verb.moveToInbox) { Task { await model.unarchive() } }
                } else if !model.isArchived(row.id) {
                    BarWord(title: Verb.archive, help: Verb.help(Verb.archive, key: "E")) { Task { await model.archive() } }
                    Spacer(minLength: Space.s)
                    BarWord(title: Verb.snooze, help: Verb.help(Verb.snooze, key: "B")) { model.openSnoozeMenu(row.id) }
                        .anchorPreference(key: SnoozeAnchorKey.self, value: .bounds) { ["toolbar": $0] }
                } else if model.isLeftSilent(row.id) {
                    BarWord(title: "Done waiting") { Task { await model.doneWaiting(row.id); if model.openKey == row.id { model.back() } } }
                }
                Spacer(minLength: Space.s)
                MoreActions(model: model, row: row) { BarWordFace(title: "More") }.fixedSize()
            }
            .disabled(busy)
            Spacer(minLength: Space.s)
            BarWord(title: Verb.close, help: "Close, Esc") { if busy { model.closePane() } else { model.back() } }.disabled(model.draft.sending)
        }
        .padding(.leading, columns.leading).padding(.trailing, columns.trailing)
        .frame(height: Unfold.bar)
        .background(SheetFill())
        .overlay(alignment: .top) { BandRule() }
    }
}
