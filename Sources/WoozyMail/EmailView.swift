// The reading pane, a white sheet: a toolbar (Reply, Forward, Add task, Archive, Snooze, Star, Open in Gmail/Outlook), then the open email in one centred column with its subject, sender, Claude's brief, the done prompt, the linked Woozy Todo row, the open pane and the messages oldest first, each with its files.
import QuickLook
import SwiftUI
import WoozyMailCore

/// The right side: a toolbar of visible actions, then the open email, or a calm summary when nothing is open.
struct ReadingPane: View {
    @Bindable var model: AppModel
    /// True when the window shows one pane at a time: the toolbar then leads with a way back to the list.
    var compact = false
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The sheet's own gutter: it narrows under 560, whatever the window does. The width itself is not kept, so dragging the
    /// divider or the window's edge does not build the pane again at every point.
    @State private var gutter = Edge.gutter

    /// `Edge.gutter`, or `Edge.gutterCompact` on a sheet under 560 wide.
    static func gutter(_ width: CGFloat) -> CGFloat { width < 560 ? Edge.gutterCompact : Edge.gutter }

    var body: some View {
        let _ = Redraws.note("ReadingPane")
        VStack(alignment: .leading, spacing: 0) {
            if model.compose.isOpen {
                ComposeView(model: model, compact: compact, gutter: gutter)
            } else if let row = model.openRow {
                // The toolbar is the glass layer: it floats, and the email scrolls underneath it. The group keeps its words
                // when the whole row fits, else every cell is an icon; Reply keeps its word either way.
                let bar = ViewThatFits(in: .horizontal) {
                    toolbar(row, words: true)
                    toolbar(row, words: false)
                    toolbar(row, words: false, stacked: true)
                }
                // The same column as the email below, so Reply lines up with the subject and Close with the right edge of the text.
                .frame(maxWidth: Self.column)
                .padding(.horizontal, gutter)
                .padding(.top, Space.l)
                .padding(.bottom, Space.m)
                .frame(maxWidth: .infinity)
                .background(SheetFill().ignoresSafeArea(edges: .top))
                // The bar sits outside the email's own animation: it steps back and comes back with the pane on one spring.
                .animation(Moves.spring(reduce: reduceMotion), value: model.pane)
                if isSnapshot {
                    bar.zIndex(1)
                    content(row).frame(maxHeight: .infinity, alignment: .top).clipped()
                } else {
                    ThreadScroll(newest: row.thread.messages.count >= 3 ? row.thread.messages.last?.id : nil) { content(row) }
                        .id(row.id)
                        .safeAreaBar(edge: .top, spacing: 0) { bar }
                        .transition(.opacity)
                }
            } else {
                empty
            }
        }
        .onGeometryChange(for: CGFloat.self) { Self.gutter($0.size.width) } action: { gutter = $0 }
        // Opening the first email and closing the last fade. One email after another swaps at once: faded, both were laid out and
        // drawn over each other for a third of a second at every step.
        .animation(Moves.snappy(reduce: reduceMotion), value: model.openRow == nil)
        .overlay(alignment: .bottomLeading) { LinkStatusLine() }
        .overlay { LinkWarningCard() }
        .onChange(of: model.openRow?.id) { _, _ in LinkStatus.shared.reset() }
        // The snooze menu for the open email, under the toolbar's Snooze button (flips above if needed, click outside to dismiss).
        .overlayPreferenceValue(SnoozeAnchorKey.self) { anchors in
            GeometryReader { proxy in
                let activeKey = (model.snoozeMenuKey != nil && model.snoozeMenuKey == model.openKey) ? model.snoozeMenuKey : nil
                ZStack(alignment: .topLeading) {
                    if let key = activeKey {
                        let rect = anchors["toolbar"].map { proxy[$0] } ?? CGRect(x: proxy.size.width - SnoozeMenu.width - Edge.gutter, y: Space.m, width: 0, height: Height.regular)
                        FloatingMenuHost(
                            anchor: rect,
                            container: proxy.size,
                            width: SnoozeMenu.width,
                            initialHeight: 290,
                            dismiss: { model.snoozeMenuKey = nil }
                        ) {
                            SnoozeMenu(model: model, key: key)
                        }
                    }
                }
                .animation(Moves.snappy(reduce: reduceMotion), value: activeKey)
            }
        }
        // The Remind me if no reply menu for the open email, under the toolbar's Remind me button.
        .overlayPreferenceValue(FollowUpAnchorKey.self) { anchors in
            GeometryReader { proxy in
                let activeKey = (model.followUpMenu.key != nil && model.followUpMenu.key == model.openKey) ? model.followUpMenu.key : nil
                ZStack(alignment: .topLeading) {
                    if let key = activeKey, let anchor = anchors["toolbar"] {
                        FloatingMenuHost(
                            anchor: proxy[anchor],
                            container: proxy.size,
                            width: FollowUpMenu.width,
                            initialHeight: 230,
                            dismiss: { model.closeFollowUpMenu() }
                        ) {
                            FollowUpMenu(model: model, key: key)
                        }
                    }
                }
                .animation(Moves.snappy(reduce: reduceMotion), value: activeKey)
            }
        }
        // The Label Picker for the open email, anchored under the toolbar Labels button or the + Label chip.
        .overlayPreferenceValue(LabelPickerAnchorKey.self) { anchors in
            GeometryReader { proxy in
                let activeKey = (model.labelPickerKey != nil && model.labelPickerKey == model.openKey) ? model.labelPickerKey : nil
                ZStack(alignment: .topLeading) {
                    if let key = activeKey {
                        let preferred = anchors[model.labelPickerAnchor] ?? anchors["toolbar"] ?? anchors["bar"]
                        let rect = preferred.map { proxy[$0] } ?? CGRect(x: proxy.size.width - MailLabelPicker.width - Edge.gutter, y: Space.m, width: 0, height: Height.regular)
                        FloatingMenuHost(
                            anchor: rect,
                            container: proxy.size,
                            width: MailLabelPicker.width,
                            initialHeight: 280,
                            dismiss: { model.closeLabelPicker() }
                        ) {
                            MailLabelPicker(model: model, threadKey: key)
                        }
                    }
                }
                .animation(Moves.snappy(reduce: reduceMotion), value: activeKey)
            }
        }
        // Send later's menu, by the clock beside Send in the reply or the new email.
        .sendLaterMenu(model: model)
        // Quick Look, opened only by a click on a file.
        .quickLookPreview($model.previewURL)
    }

    /// Everything on the sheet keeps to one column this wide, centred: the toolbar, the subject, the brief and the letter share
    /// their left and right edges. About 85 characters a line at body size, and room for a 600-wide designed email.
    static let column: CGFloat = 720

    private func content(_ row: InboxRow) -> some View {
        EmailView(model: model, row: row)
            .frame(maxWidth: Self.column, alignment: .leading)
            .padding(.horizontal, gutter)
            .padding(.top, Space.s)
            .padding(.bottom, 60)
            .frame(maxWidth: .infinity)
    }

    /// Reply, the glass group, More, and the close circle, all 36 tall. `words` gives every cell of the group its word. While a
    /// reply or task pane is open the bar steps back to the close circle (the back chevron when narrow), which closes the pane,
    /// so the pane's own Send is the one filled button on screen.
    private func toolbar(_ row: InboxRow, words: Bool, stacked: Bool = false) -> some View {
        let busy = model.pane != .none
        // A reply on its way can't be closed: the pane stays until the send has an answer.
        let locked = model.pane == .draft && model.draft.sending
        return GlassEffectContainer(spacing: Space.m) {
            VStack(alignment: .leading, spacing: Space.s) {
                HStack(spacing: Space.m) {
                    if compact {
                        GlassIconButton(icon: "chevron.left", label: busy ? closeLabel : "Back to inbox", help: busy ? closeHelp : "Back, Esc") { close() }
                            .disabled(locked)
                    }
                    if model.pane == .none {
                        actions(row, words: words, busy: busy, stacked: stacked).transition(Moves.view(reduce: reduceMotion))
                    }
                    Spacer(minLength: 0)
                    if !compact {
                        GlassIconButton(icon: "xmark", label: busy ? closeLabel : "Close email", help: busy ? closeHelp : "Close, Esc") { close() }
                            .disabled(locked)
                    }
                }
                .frame(height: Height.regular)
                if stacked && !busy { toolGroup(row, words: false, busy: false) }
            }
        }
    }

    /// With a pane open the circle closes the pane at once, even while Esc would first dismiss a line inside it.
    private func close() {
        if model.pane != .none { model.closePane() } else { model.escape() }
    }

    /// What the close circle closes while a pane is open.
    private var closeLabel: String { model.pane == .draft ? "Close reply" : "Close" }
    private var closeHelp: String { model.pane == .draft ? "Close reply, Esc. Your reply is kept." : "Close, Esc" }

    /// Reply, the glass group and More: drawn only while no pane is open.
    @ViewBuilder private func actions(_ row: InboxRow, words: Bool, busy: Bool, stacked: Bool) -> some View {
        HStack(spacing: Space.m) {
            // The one primary: never greyed. With the reply open it puts the caret back in it.
            MailButton(title: row.thread.isReplied ? Verb.replyAgain : Verb.reply, icon: "arrowshape.turn.up.left", role: .primary,
                       help: Verb.help(Verb.reply, key: "R")) { model.replyFromToolbar() }
            if !stacked { toolGroup(row, words: words, busy: busy) }
            IconMenu(icon: "ellipsis", label: "More", help: model.webLabel.map { "Forward, mark as unread, \($0.prefix(1).lowercased() + $0.dropFirst())" } ?? "Forward, mark as unread") {
                Button(Verb.forward) { model.forward() }.disabled(busy)
                Button(Verb.markUnread) { Task { await model.toggleUnread() } }.disabled(busy)
                if model.row(row.id)?.isHandled == true {
                    Button(Verb.markNotHandled) { model.markNotHandled(row.id) }.disabled(busy)
                }
                Button("Save as PDF…") { model.saveOpenEmailAsPDF() }
                if let web = model.webLabel {
                    Divider()
                    Button(web) { model.openInWeb() }
                }
            }
        }
    }

    /// A separate line keeps the full set of actions accessible when the pane is very narrow.
    private func toolGroup(_ row: InboxRow, words: Bool, busy: Bool) -> some View {
        ToolGroup {
            if model.movesToInbox(row.id) {
                ToolButton(title: Verb.moveToInbox, icon: "tray.and.arrow.down", key: nil, compact: !words) { Task { await model.unarchive() } }
                    .disabled(busy)
            } else if !model.isArchived(row.id) {
                ToolButton(title: Verb.archive, icon: "archivebox", key: "E", compact: !words) { Task { await model.archive() } }
                    .disabled(busy)
                ToolButton(title: Verb.snooze, icon: "clock", key: "B", compact: !words) {
                    if model.snoozeMenuKey == row.id { model.snoozeMenuKey = nil } else { model.openSnoozeMenu(row.id) }
                }
                .disabled(busy)
                .anchorPreference(key: SnoozeAnchorKey.self, value: .bounds) { ["toolbar": $0] }
                // Only under Needs you: out of it and into Just for reading, without archiving.
                if model.canToggleHandled(row.id), model.row(row.id)?.isHandled != true {
                    ToolButton(title: Verb.markHandled, icon: "text.badge.checkmark", key: "H", compact: !words) { model.markHandled(row.id) }
                        .disabled(busy)
                }
            }
            // He wrote last: it can wait on a reply, and come back if nobody writes.
            if model.canRemind(row.id) || model.followUp(row.id) != nil {
                FollowUpToolButton(model: model, key: row.id, compact: !words).disabled(busy)
            }
            ToolButton(title: "Labels", icon: "tag", key: "L", compact: !words) {
                if model.labelPickerKey == row.id { model.closeLabelPicker() } else { model.openLabelPicker(for: row.id, anchor: "toolbar") }
            }
            .disabled(busy)
            .anchorPreference(key: LabelPickerAnchorKey.self, value: .bounds) { ["toolbar": $0] }
            if row.link == nil {
                // One click makes the task from the brief. Holding Option opens the form to change it first.
                ToolButton(title: model.addingTask ? Verb.adding : Verb.addTask, icon: "checkmark.circle", key: "T", compact: !words,
                           busy: model.addingTask, help: "Add task, T. Option-click to change it first") {
                    let edit = NSEvent.modifierFlags.contains(.option)
                    Task { await model.startTask(edit: edit) }
                }
                .disabled(busy)
            }
            // Not when the brief already offers the email's event: its Add to calendar is right there.
            if row.event == nil && model.event(for: row) == nil && !model.hasInviteCard(row.id) {
                // Works on any email: uses the event already found, else looks for one.
                let adding = model.addingEvent.contains(row.id)
                ToolButton(title: adding ? "Looking…" : Verb.addToCalendar, icon: "calendar.badge.plus", key: nil, compact: !words,
                           help: "Add to calendar. Option-click to change it first") {
                    Task { await model.addToCalendarClick() }
                }
                .disabled(busy || adding)
                .help("Adds this email's event to your calendar. If the email gives no date, the event page it links to is opened to find one.")
            }
        }
    }

    /// Only cached row data belongs here. The explicit Open or Next action loads the thread.
    @ViewBuilder private var empty: some View {
        if model.isFirstSync || model.needsAccount {
            VStack(alignment: .leading, spacing: Space.m) {
                if model.isFirstSync {
                    HStack(spacing: Space.s) {
                        Text("Getting your mail").type(.title, .bold).foregroundStyle(ink.primary)
                        ProgressDot()
                    }
                    .accessibilityAddTraits(.isHeader)
                } else {
                    Text(model.paneHeadline).type(.title, .bold).foregroundStyle(ink.primary)
                        .accessibilityAddTraits(.isHeader)
                }
                if model.needsAccount { ConnectCard(model: model) }
            }
            .frame(maxWidth: Self.column, alignment: .leading)
            .padding(.horizontal, gutter)
            .padding(.top, Space.l)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        } else {
            let preview = model.mailPreview
            let scoped = model.hasMailScope
            let selected = model.cursorShown || scoped
            VStack(alignment: .leading, spacing: Space.l) {
                if let preview {
                    HStack(spacing: Space.s) {
                        Image(systemName: model.searching ? "magnifyingglass" : "tray")
                            .icon(IconSize.control).accessibilityHidden(true)
                        Text(previewContext).type(.note, .semibold).lineLimit(1)
                    }
                    .foregroundStyle(ink.secondary)
                    VStack(alignment: .leading, spacing: Space.s) {
                        Text(preview.thread.subject.isEmpty ? "No subject" : preview.thread.subject)
                            .type(.title, .bold).foregroundStyle(ink.primary).lineLimit(2)
                            .accessibilityAddTraits(.isHeader)
                        HStack(spacing: Space.s) {
                            Dot(color: ink.accountDot(preview.account), size: 6)
                            Text(selected ? "\(preview.senderName) · \(preview.account.label)" : preview.account.label)
                                .lineLimit(1).truncationMode(.middle)
                            Text(timeLabel(preview.thread.lastDate, now: model.now)).monospacedDigit().fixedSize()
                        }
                        .type(.note).foregroundStyle(ink.secondary)
                    }
                    if let brief = freshBrief(preview), !preview.thread.isBulk, !brief.want.isEmpty {
                        Text(brief.want).type(.body).lineSpacing(Space.hair).foregroundStyle(ink.primary)
                            .lineLimit(3).accessibilityLabel("AI brief: \(brief.want)")
                    }
                    HStack(spacing: Space.m) {
                        let title = selected ? "Open email" : "Next: \(preview.senderName)"
                        let key = selected ? "Return" : "N"
                        MailButton(title: title, icon: "envelope.open", help: model.searching ? title : "\(title), \(key)") {
                            model.open(preview.id)
                        }
                        .lineLimit(1)
                        if !model.searching { KeyCap(text: key).accessibilityHidden(true) }
                    }
                    .padding(.top, Space.xs)
                } else {
                    Text(previewContext).type(.title, .bold).foregroundStyle(ink.primary)
                        .accessibilityAddTraits(.isHeader)
                    if model.searching {
                        TextButton(title: "Back to mail", tone: .accent) { model.clearSearch() }
                    } else if model.filter == .scheduled {
                        Text(model.scheduledSubline).type(.body).foregroundStyle(ink.secondary)
                    } else if !scoped && model.hasSnapshot && model.snapshot.lastSync != nil {
                        Text(model.sublineText).type(.body).foregroundStyle(ink.secondary)
                    }
                }
                Rectangle().fill(ink.rule).frame(height: ink.hairline).padding(.top, Space.s)
                Flow(spacing: Space.l, lineSpacing: Space.s) {
                    if !model.navigable.isEmpty { shortcut("J  K", "Move") }
                    shortcut("/", "Search")
                    shortcut("⌘K", "Commands")
                }
            }
            .frame(maxWidth: 440, alignment: .leading)
            .padding(.horizontal, gutter)
            .padding(.vertical, Space.xl)
            .padding(.bottom, Space.xxl)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .accessibilityElement(children: .contain)
        }
    }

    private var previewContext: String {
        if model.searching {
            let count = model.navigable.count
            if count == 0 { return model.allMailState == .looking ? "Searching mail…" : "No matching email" }
            return count == 1 ? "1 search result" : "\(count) search results"
        }
        if let label = model.selectedLabel { return label.name }
        if model.filter == .all, let account = model.shownAccountFilter,
           let label = model.accounts.first(where: { $0.id == account })?.label { return label }
        return model.paneHeadline
    }

    private func shortcut(_ key: String, _ label: String) -> some View {
        HStack(spacing: Space.s) {
            KeyCap(text: key)
                .padding(.horizontal, Space.s)
                .padding(.vertical, Space.xs)
                .background(RoundedRectangle(cornerRadius: ink.radius.compact).fill(ink.wash))
            Text(label).type(.note).foregroundStyle(ink.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

struct EmailView: View {
    @Bindable var model: AppModel
    var row: InboxRow
    @Environment(\.ink) private var ink
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var brief: Brief? { freshBrief(row) }

    var body: some View {
        let _ = Redraws.note("EmailView")
        VStack(alignment: .leading, spacing: 0) {
            // The subject wraps, never cut; Star sits at the end of its first line, amber when set.
            HStack(alignment: .top, spacing: Space.s) {
                Text(row.thread.subject)
                    .type(.title, .bold)
                    .foregroundStyle(ink.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .accessibilityAddTraits(.isHeader)
                IconButton(icon: row.thread.isStarred ? "star.fill" : "star", label: row.thread.isStarred ? Verb.removeStar : Verb.star,
                           help: Verb.help(row.thread.isStarred ? Verb.removeStar : Verb.star, key: "S"),
                           on: row.thread.isStarred, onColour: ink.amber) { Task { await model.toggleStar() } }
                    .padding(.trailing, -(Height.compact - IconSize.control) / 2)
            }

            fromLines.padding(.top, Space.m)
            MailLabelBar(model: model, row: row).padding(.top, Space.s)
            UnsubscribeLine(model: model, row: row).padding(.top, Space.xs)
            // An invitation in the email: its card, with Accept, Maybe and Decline.
            InviteBlock(model: model, row: row)

            briefBlock

            // A reply already waiting is read here, without opening the pane.
            if model.pane == .none, model.waitingReply(for: row) != nil || model.predraftingKey == row.id {
                WaitingReplyCard(model: model, row: row).padding(.top, Space.xl)
            }
            // A reply set to go later: when, with Edit and Cancel.
            if let scheduled = model.scheduledReply(row.id) {
                ScheduledReplyLine(model: model, item: scheduled).padding(.top, Space.l)
            }

            if model.donePromptKey == row.id, let link = row.link, !link.done {
                DonePrompt(model: model, title: link.title).padding(.top, Space.l)
            } else if model.nextPromptKey == row.id, let next = model.nextNeedingName {
                NextLine(model: model, name: next).padding(.top, Space.l)
            }
            if let link = row.link {
                WoozyRow(link: link, deadline: brief?.deadline, now: model.now).padding(.top, Space.l)
            }
            if let error = model.actionError {
                Text(error).type(.note).foregroundStyle(ink.red).fixedSize(horizontal: false, vertical: true).padding(.top, Space.l)
            }

            Group {
                switch model.pane {
                case .none: EmptyView()
                case .task: TaskStrip(model: model, row: row).padding(.top, Space.xl)
                case .draft: DraftPane(model: model, row: row).padding(.top, Space.xl)
                }
            }
            .transition(Moves.view(reduce: reduceMotion))

            // A reply above the letter (open, or waiting) is set off from it by a rule, so its words never run into hers.
            let replyAbove = model.pane != .none || model.waitingReply(for: row) != nil || model.predraftingKey == row.id
            MessagesView(model: model, row: row, now: model.now, ruled: replyAbove).padding(.top, Space.xl)
        }
        // On the whole column, so the thread slides down with the pane instead of snapping.
        .animation(Moves.spring(reduce: reduceMotion), value: model.pane)
    }

    /// Who and when on one line; then, quieter, their address (the only part that may be cut, in its middle) and which of
    /// your accounts it came to.
    private var fromLines: some View {
        let from = row.thread.lastIncoming?.from ?? row.thread.messages.first?.from ?? MailAddress(email: row.account.email)
        return VStack(alignment: .leading, spacing: Space.xs) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                Text(from.displayName).type(.body, .semibold).foregroundStyle(ink.primary).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(fullTime(row.thread.lastIncoming?.date ?? row.thread.lastDate, now: model.now))
                    .type(.note).foregroundStyle(ink.secondary).monospacedDigit().fixedSize()
            }
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(from.email).lineLimit(1).truncationMode(.middle).help(from.email).textSelection(.enabled)
                Text(", to your \(row.account.accountWords)").lineLimit(1).fixedSize()
            }
            .type(.note)
            .foregroundStyle(ink.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// The brief as a flat wash block, like Woozy Todo's capture field, so what was read out of the email sits apart from the
    /// sender's words. The ask isn't repeated: the row the user just clicked shows it. A receipt or newsletter gets the block
    /// only for what can be acted on (a due day, an event, a link to an event page). With nothing to show there is no box, and
    /// anything but a receipt says why in one quiet line.
    @ViewBuilder private var briefBlock: some View {
        let bulk = row.thread.isBulk
        // The invitation card, when there is one, says the event once.
        let invited = model.hasInviteCard(row.id)
        let event = invited ? nil : model.event(for: row)
        let page = invited ? nil : model.eventPage(for: row)
        let full = brief != nil && !bulk
        if full || event != nil || (row.event != nil && !invited) || page != nil || (bulk && brief?.deadline != nil) {
            briefBox(full: full, event: event, page: page).padding(.top, Space.l)
        } else if !bulk {
            Text(noBriefWords).type(.note).foregroundStyle(ink.secondary).fixedSize(horizontal: false, vertical: true)
                .padding(.top, Space.l)
                .accessibilityLabel("Brief: \(noBriefWords)")
        }
    }

    /// "Wednesday 2 Dec, 10:30 am to 12 pm, Marrickville centre".
    private func eventWords(_ event: BriefEvent) -> String {
        var words = deadlineLabel(day: event.date, time: event.time, now: model.now)?.full ?? event.date
        if event.time != nil, let end = event.endTime.flatMap(readableTime) { words += " to \(end)" }
        if let place = event.place, !place.isEmpty { words += ", \(place)" }
        return words
    }

    @ViewBuilder private func eventRow(event: BriefEvent?, page: EventLinks.Candidate?) -> some View {
        if let made = row.event, !model.hasInviteCard(row.id) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("\(Text(made.event.title).fontWeight(.semibold))  \(eventWords(made.event))").type(.body).foregroundStyle(ink.primary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill").icon(IconSize.control).foregroundStyle(ink.green).accessibilityHidden(true)
                    Text("In your calendar").type(.note).foregroundStyle(ink.secondary)
                    if model.calendarIsOn {
                        TextButton(title: "Show", tone: .accent, help: "Show it in the calendar, ⌘2") { model.showInCalendar(made) }
                            .padding(.leading, Space.xs)
                    }
                }
                .frame(height: Height.compact)
            }
        } else if let event {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("\(Text(event.title).fontWeight(.semibold))  \(eventWords(event))").type(.body).foregroundStyle(ink.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(event.source?.host.map { "From the page on \($0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0): \(event.quote)" } ?? "“\(event.quote)”")
                    .type(.note).foregroundStyle(ink.secondary).fixedSize(horizontal: false, vertical: true)
                // What the calendar already holds at that time, so a clash is seen before the event is added.
                if let free = model.calendar.availability(for: event) {
                    Text(free).type(.note, free.hasPrefix("Clashes") ? .semibold : .regular)
                        .foregroundStyle(free.hasPrefix("Clashes") ? ink.amber : ink.secondary).fixedSize(horizontal: false, vertical: true)
                }
                let adding = model.addingEvent.contains(row.id)
                TextButton(title: adding ? Verb.adding : Verb.addToCalendar, tone: .accent, busy: adding) { Task { await model.addToCalendarClick() } }
                    .padding(.top, Space.s)
            }
        } else if let page {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("This email links to a page on \(page.site) that may give the date.").type(.body).foregroundStyle(ink.primary)
                    .fixedSize(horizontal: false, vertical: true)
                TextButton(title: model.readingPage.contains(row.id) ? "Reading the page…" : "Read the page", tone: .accent,
                           busy: model.readingPage.contains(row.id),
                           help: "Fetches \(page.site) once and looks for a date. The site can tell the link was opened.") { Task { await model.readEventPage() } }
                    .padding(.top, Space.s)
            }
        }
    }

    private func briefBox(full: Bool, event: BriefEvent?, page: EventLinks.Candidate?) -> some View {
        // The words hang on the same edge as the subject and the message; the wash reaches past it.
        InfoCard {
            VStack(alignment: .leading, spacing: Space.s) {
            if full, let brief {
                Text("AI brief").type(.note, .semibold).foregroundStyle(ink.secondary)
                Text(brief.want).type(.body).lineSpacing(Space.hair).foregroundStyle(ink.primary).fixedSize(horizontal: false, vertical: true)
            }
            if let deadline = brief?.deadline, let label = deadlineLabel(deadline, now: model.now) {
                Flow(spacing: Space.s, lineSpacing: Space.hair) {
                    Text("Due \(label.full)").type(.note, label.tone == .plain ? .regular : .semibold).foregroundStyle(ink.tone(label.tone))
                    Text("“\(deadline.quote)”").type(.note).foregroundStyle(ink.secondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(label.spoken). From the email: \(deadline.quote)")
            }
            eventRow(event: event, page: page)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Brief")
    }

    private var noBriefWords: String { WoozyMail.noBriefWords(row, engine: model.snapshot.engine, reader: model.reader) }
}

/// "Today 2:02 pm", "Yesterday 4:10 pm", "Mon 24 Nov, 4:10 pm".
func fullTime(_ date: Date, now: Date) -> String {
    switch Words.dayOffset(date, from: now) {
    case 0: return clockTime(date)
    case -1: return "Yesterday, \(clockTime(date))"
    default: return "\(Words.weekday(date)) \(Words.dayMonth(date, now: now)), \(clockTime(date))"
    }
}

/// "You replied. Is <title> done?" with Mark done and Not yet.
struct DonePrompt: View {
    @Bindable var model: AppModel
    var title: String
    @Environment(\.ink) private var ink

    var body: some View {
        // Words on the sheet, with Mark done as the one filled button.
        Flow(spacing: Space.s, lineSpacing: Space.s) {
            Text("You replied. Is \(Text(title).fontWeight(.semibold)) done?")
                .type(.body)
                .foregroundStyle(ink.primary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.trailing, Space.xs)
            MailButton(title: model.completing ? "Marking…" : "Mark done", role: .primary, size: .compact, busy: model.completing) {
                Task { await model.markTaskDone() }
            }
            TextButton(title: "Not yet", tone: .quiet) { model.notYet() }
                .padding(.leading, Space.l - Space.s)
            if let next = model.nextNeedingName {
                TextButton(title: "Next: \(next)", tone: .quiet, help: "Next: \(next), N") { model.openNextNeeding() }
                    .padding(.leading, Space.l - Space.s)
            }
        }
    }
}

/// "Sent. Next: Kofi" after a reply, so the next email that needs you is one key away.
struct NextLine: View {
    @Bindable var model: AppModel
    var name: String
    @Environment(\.ink) private var ink

    var body: some View {
        // One line on the sheet, no card.
        HStack(spacing: Space.l) {
            Text("Sent.").type(.body).foregroundStyle(ink.secondary)
            TextButton(title: "Next: \(name)", tone: .accent, help: "Next: \(name), N") { model.openNextNeeding() }
            Spacer(minLength: 0)
        }
        .frame(minHeight: Height.compact)
    }
}

/// Where the newest message of the open thread starts, in the scroll's content.
struct NewestTopKey: PreferenceKey {
    /// The name of the scroll's content space.
    static let space = "threadScroll"
    static let defaultValue: CGFloat? = nil
    static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) { value = nextValue() ?? value }
}

/// The open email's scroll. A long thread opens on its newest message (the folded lines and the brief are a scroll up);
/// one that nearly fits opens at the top. Decided once, on the first layout.
struct ThreadScroll<Content: View>: View {
    var newest: String?
    @ViewBuilder var content: () -> Content
    @State private var settled = false
    @State private var height: CGFloat = 0
    @State private var newestTop: CGFloat?

    var body: some View {
        ScrollViewReader { proxy in
            // Either measure can arrive first, so both ask for the decision; it is made once both are known.
            ScrollView(.vertical) { content().coordinateSpace(.named(NewestTopKey.space)) }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0; decide(proxy) }
                .onPreferenceChange(NewestTopKey.self) { top in newestTop = top; decide(proxy) }
        }
    }

    private func decide(_ proxy: ScrollViewProxy) {
        guard !settled, let top = newestTop, let newest, height > 0 else { return }
        settled = true
        if ThreadFold.opensOnNewest(newestTop: top, visibleHeight: height) {
            DispatchQueue.main.async { proxy.scrollTo(newest, anchor: .top) }
        }
    }
}

/// Which messages of a thread show whole and which fold to one line: with three or more, all but the last two fold, unless the
/// user opened them.
enum ThreadFold {
    /// `whole` is how many of the newest always show: two, or only the newest where the email opens in the list itself. `opened`
    /// is how many messages there were when the thread was opened: a reply landing while it is read goes below, and what is
    /// being read above it stays whole.
    static func folded(_ messages: [MailMessage], unfolded: Set<String>, whole: Int = 2, opened: Int? = nil) -> [(message: MailMessage, folded: Bool)] {
        let counted = min(opened ?? messages.count, messages.count)
        let foldable = counted > whole ? counted - whole : 0
        return messages.enumerated().map { index, message in (message, index < foldable && !unfolded.contains(message.id)) }
    }

    /// Whether a thread should open scrolled to its newest message rather than at its subject and brief: only when the newest
    /// message starts so low that less than `glimpse` points of it would show. A thread that nearly fits opens at the top, so
    /// the brief is never cut in half.
    static func opensOnNewest(newestTop: CGFloat, visibleHeight: CGFloat, glimpse: CGFloat = 160) -> Bool {
        visibleHeight > 0 && newestTop > visibleHeight - glimpse
    }

    private static let spacesRegex = try! NSRegularExpression(pattern: "  +")
    private static let greetingRegex = try! NSRegularExpression(pattern: #"^(hi|hey|hello|dear|yo)\b[^,.!?]{0,30}[,.!]?\s*"#, options: [.caseInsensitive])
    private static let sentenceEndRegex = try! NSRegularExpression(pattern: #"[.!?](\s|$)"#)
    private nonisolated(unsafe) static var sentenceCache: [String: String] = [:]
    private static let sentenceCacheLock = NSLock()

    /// The first sentence of a message, for its folded line.
    static func firstSentence(_ text: String) -> String {
        let prefix = String(text.prefix(600))
        sentenceCacheLock.lock()
        if let hit = sentenceCache[prefix] {
            sentenceCacheLock.unlock()
            return hit
        }
        sentenceCacheLock.unlock()

        let plain = BodyText.plain(prefix).replacingOccurrences(of: "\n", with: " ")
        let flatRange = NSRange(location: 0, length: (plain as NSString).length)
        let flat = spacesRegex.stringByReplacingMatches(in: plain, range: flatRange, withTemplate: " ").trimmingCharacters(in: .whitespaces)
        // Skip a greeting line such as "Hi the user," so the line says something.
        let bodyRange = NSRange(location: 0, length: (flat as NSString).length)
        let body = greetingRegex.stringByReplacingMatches(in: flat, range: bodyRange, withTemplate: "")
        let result: String
        let endRange = NSRange(location: 0, length: (body as NSString).length)
        if let match = sentenceEndRegex.firstMatch(in: body, range: endRange), let swiftRange = Range(match.range, in: body) {
            result = String(body[..<swiftRange.upperBound]).trimmingCharacters(in: .whitespaces)
        } else {
            result = body
        }

        sentenceCacheLock.lock()
        if sentenceCache.count >= 500 { sentenceCache.removeAll(keepingCapacity: true) }
        sentenceCache[prefix] = result
        sentenceCacheLock.unlock()
        return result
    }
}

/// The task as Woozy Todo shows it: tick, title, project dot, date. Its tick says whether it is done, so no line under it.
struct WoozyRow: View {
    var link: TaskLink
    var deadline: BriefDeadline?
    var now: Date
    @Environment(\.ink) private var ink

    var body: some View {
        // The in-flow card at object depth, hung like the brief so the title sits on the text edge.
        InfoCard(elevation: .object) {
            HStack(spacing: Space.s) {
                Tick(done: link.done)
                Text(link.title)
                    .type(.body)
                    .strikethrough(link.done, color: ink.secondary)
                    .foregroundStyle(link.done ? ink.secondary : ink.primary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let dot = ink.projectDot(link.project) {
                    Dot(color: dot).help(link.project ?? "")
                }
                if let label = dueLabel {
                    Text(label.short).type(.note, label.tone == .plain ? .regular : .semibold).foregroundStyle(ink.tone(label.tone))
                } else {
                    Text("No date").type(.note).foregroundStyle(ink.secondary)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private var dueLabel: DeadlineLabel? {
        if let day = link.dueDate { return deadlineLabel(day: day, now: now) }
        return nil
    }

    private var spoken: String {
        var parts = [link.done ? "Done task" : "Task", link.title]
        if let project = link.project { parts.append("project \(project)") }
        parts.append(dueLabel?.spoken ?? "no date")
        return parts.joined(separator: ", ")
    }
}

/// One message's heading in a thread of two or more: a rule, who wrote it, and when at the trailing end. Folded, its first
/// sentence sits between the two in quiet ink, and the name steps back too. A one-message email has no heading.
struct MessageHeader: View {
    var name: String
    var date: String
    var folded: String? = nil
    @Environment(\.ink) private var ink

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Rectangle().fill(ink.rule).frame(height: ink.hairline)
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                Text(name).type(.body, .semibold).foregroundStyle(folded != nil ? ink.secondary : ink.primary).lineLimit(1)
                    .layoutPriority(1)
                if let folded {
                    Text(folded).type(.note).foregroundStyle(ink.secondary).lineLimit(1)
                }
                Spacer(minLength: Space.s)
                Text(date).type(.note).foregroundStyle(ink.secondary).monospacedDigit().fixedSize()
            }
        }
    }
}

/// The thread, oldest first, each message under one `MessageHeader`. Older messages of a long thread fold to one line.
struct MessagesView: View {
    @Bindable var model: AppModel
    var row: InboxRow
    var now: Date
    /// A one-message email under a reply: a hairline above its words, still with no name or time.
    var ruled = false
    /// Every message but the newest folds to its line.
    var newestOnly = false
    @Environment(\.ink) private var ink
    @Environment(\.reading) private var reading
    @Environment(\.isSnapshot) private var isSnapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// How many messages there were when the thread was opened.
    @State private var opened: Int

    init(model: AppModel, row: InboxRow, now: Date, ruled: Bool = false, newestOnly: Bool = false) {
        self.model = model
        self.row = row
        self.now = now
        self.ruled = ruled
        self.newestOnly = newestOnly
        _opened = State(initialValue: row.thread.messages.count)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if row.thread.messages.count == 1, let message = row.thread.messages.first {
                // The sender line above already says who and when, so the words start straight under the brief.
                VStack(alignment: .leading, spacing: Space.m) {
                    if ruled { Rectangle().fill(ink.rule).frame(height: ink.hairline) }
                    bodyText(message)
                    files(message)
                }
                .padding(.bottom, Space.xl)
            } else {
                let lines = ThreadFold.folded(row.thread.messages, unfolded: model.unfoldedMessages, whole: newestOnly ? 1 : 2, opened: opened)
                let hidden = lines.filter(\.folded).count
                // One earlier message is its own line already, so it needs no button as well.
                if hidden > (newestOnly ? 1 : 0) {
                    // On the folded lines' text edge, where the names start.
                    TextButton(title: newestOnly ? "Open \(hidden) earlier messages" : "Show all \(row.thread.messages.count) messages", tone: .accent, icon: "chevron.down") { model.unfoldAll(row) }
                        .padding(.bottom, Space.s)
                }
                ForEach(lines, id: \.message.id) { line in
                    if line.folded {
                        foldedLine(line.message)
                    } else {
                        whole(line.message)
                            .transition(Moves.view(reduce: reduceMotion))
                    }
                }
            }
        }
        .animation(Moves.snappy(reduce: reduceMotion), value: model.unfoldedMessages)
    }

    /// One folded message: who, its first sentence and when, in quiet ink. A click opens it.
    private func foldedLine(_ message: MailMessage) -> some View {
        Button { model.unfoldedMessages.insert(message.id) } label: {
            MessageHeader(name: message.isFromMe ? "You" : message.from.displayName, date: fullTime(message.date, now: now),
                          folded: ThreadFold.firstSentence(message.bodyText))
                .padding(.bottom, Space.m)
                .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle(radius: 0))
        .id(message.id)
        .accessibilityLabel("Folded message from \(message.isFromMe ? "you" : message.from.displayName), \(fullTime(message.date, now: now))")
        .accessibilityHint("Opens it")
    }

    /// One message whole: who, when, its words and files.
    private func whole(_ message: MailMessage) -> some View {
        VStack(alignment: .leading, spacing: Space.m) {
            MessageHeader(name: message.isFromMe ? "You replied" : message.from.displayName, date: fullTime(message.date, now: now))
            bodyText(message)
            files(message)
        }
        .padding(.bottom, Space.xl)
        .id(message.id)
        // The newest message tells the scroll where it starts, so a long thread can open on it.
        .background {
            if message.id == row.thread.messages.last?.id {
                GeometryReader { proxy in
                    Color.clear.preference(key: NewestTopKey.self, value: proxy.frame(in: .named(NewestTopKey.space)).minY)
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    /// The files sent with a message, as chips under its words. Nothing is fetched until one is clicked.
    @ViewBuilder private func files(_ message: MailMessage) -> some View {
        if !message.attachments.isEmpty {
            Flow(spacing: Space.s, lineSpacing: Space.s) {
                ForEach(message.attachments) { attachment in AttachmentChip(model: model, attachment: attachment, threadKey: row.id) }
                if message.attachments.count >= 2 { SaveAllButton(model: model, attachments: message.attachments, threadKey: row.id) }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(message.attachments.count == 1 ? "1 file" : "\(message.attachments.count) files")
        }
    }

    /// A designed email shows in its sender's layout, with a way to read it as plain text; everything else is plain text.
    /// With Settings' pictures from the web off, a line above it says its pictures are off, with Show pictures for this email.
    /// Stills always get text: the still renderer cannot draw a web view (they still draw the pictures line).
    @ViewBuilder private func bodyText(_ message: MailMessage) -> some View {
        let page = isSnapshot ? nil : model.page(for: message.id, in: row.id)
        let plain = model.showsPlainText(row.id)
        let picturesOff = !plain && model.picturesOff(message.id, in: row.id)
        let blocked = plain ? nil : Trackers.note(model.trackersBlocked(message.id))
        VStack(alignment: .leading, spacing: Space.s) {
            if picturesOff {
                HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                    Text("Pictures are off for this email").type(.note).foregroundStyle(ink.secondary)
                    TextButton(title: "Show pictures", tone: .accent, help: "Loads this email's pictures until you quit. The sender may see it was opened.") {
                        model.showPictures(row.id)
                    }
                    Spacer(minLength: Space.s)
                    if let blocked { Text(blocked).type(.note).foregroundStyle(ink.secondary) }
                    if page != nil { plainToggle(plain) }
                }
            } else if page != nil || blocked != nil {
                // Above the email, so it is in reach however long the email is.
                HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                    Spacer(minLength: Space.s)
                    if let blocked { Text(blocked).type(.note).foregroundStyle(ink.secondary) }
                    if page != nil { plainToggle(plain) }
                }
            }
            if let page, !plain {
                HTMLBody(page: page, key: message.id, showQuotes: QuoteChoices.shared.isShown(message.id)).id(message.id)
                if model.hidesQuotes(for: message.id) { QuotedText(messageID: message.id, quoted: nil) }
            } else {
                plainBody(message).modifier(HeldBack(until: isSnapshot || plain || model.bodyIsSettled(message)))
            }
        }
    }

    private func plainToggle(_ plain: Bool) -> some View {
        TextButton(title: plain ? "Show the sender's layout" : "Show as plain text", tone: .quiet) { model.setPlainText(!plain, for: row.id) }
    }

    private func plainBody(_ message: MailMessage) -> some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Text(linked(message.bodyText, accent: ink.style.links == .underlinedInk ? ink.primary : ink.accentText, underlined: ink.style.links == .underlinedInk).underlining(reading.quote, in: ink.amber))
                .type(.body)
                .lineSpacing(5)
                .foregroundStyle(ink.primary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            if let quoted = message.quotedText { QuotedText(messageID: message.id, quoted: quoted) }
            if BodyText.wasCut(message.bodyText) {
                Text("This email is longer than Woozy Mail shows. \(row.account.kind == .gmail ? "Open in Gmail" : "Open in Outlook") to read the rest.")
                    .type(.note)
                    .foregroundStyle(ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: reading.width, alignment: .leading)
        .environment(\.openURL, OpenURLAction { url in
            // A link whose words name another site asks first; every other link opens as before.
            LinkStatus.shared.clicked(url, shown: (BodyText.pieces(message.bodyText) + BodyText.pieces(message.quotedText ?? "")).firstNamed(url))
            return .handled
        })
    }
}

/// Keeps its place but stays unseen until `ready`, or until waiting any longer would be felt.
private struct HeldBack: ViewModifier {
    var ready: Bool
    @State private var waited = false

    init(until ready: Bool) { self.ready = ready }

    func body(content: Content) -> some View {
        content
            .opacity(ready || waited ? 1 : 0)
            .task {
                guard !ready else { return }
                try? await Task.sleep(for: .milliseconds(200))
                waited = true
            }
    }
}

private enum LinkedTextCache {
    struct Key: Hashable {
        var text: String
        var accent: Color
        var underlined: Bool
    }
    nonisolated(unsafe) static var store: [Key: AttributedString] = [:]
    nonisolated(unsafe) static var order: [Key] = []
    static let lock = NSLock()
}

/// The message text for reading: a link shows as its words, or as its site name when it was a bare address, in the accent colour.
/// Only http, https and mailto links are made clickable. Cached to avoid repeated regex + AttributedString work during redraws.
func linked(_ text: String, accent: Color, underlined: Bool = false) -> AttributedString {
    let key = LinkedTextCache.Key(text: text, accent: accent, underlined: underlined)
    LinkedTextCache.lock.lock()
    if let cached = LinkedTextCache.store[key] {
        LinkedTextCache.lock.unlock()
        return cached
    }
    LinkedTextCache.lock.unlock()

    var out = AttributedString()
    for piece in BodyText.pieces(text) {
        switch piece {
        case .text(let words):
            out += AttributedString(words)
        case .link(let label, let url):
            var run = AttributedString(label)
            if ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") {
                run.link = url
                run.foregroundColor = accent
                if underlined { run.underlineStyle = .single }
            }
            out += run
        }
    }

    LinkedTextCache.lock.lock()
    if LinkedTextCache.store[key] == nil {
        LinkedTextCache.store[key] = out
        LinkedTextCache.order.append(key)
        if LinkedTextCache.order.count > 200 {
            let oldest = LinkedTextCache.order.removeFirst()
            LinkedTextCache.store.removeValue(forKey: oldest)
        }
    }
    LinkedTextCache.lock.unlock()
    return out
}

/// The dashed rule above a reply the user wrote.
struct Dashed: View {
    @Environment(\.ink) private var ink

    var body: some View {
        Line()
            .stroke(ink.rule, style: StrokeStyle(lineWidth: Stroke.outline, dash: [4, 3]))
            .frame(height: 1)
    }

    private struct Line: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            path.move(to: CGPoint(x: rect.minX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            return path
        }
    }
}
