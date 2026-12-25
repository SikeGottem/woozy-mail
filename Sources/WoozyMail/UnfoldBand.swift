// One line of the mail list and what it unfolds into: who, what is wanted and the one fact that matters, then in the same place the whole email with its details at the left and its actions at the right.
import AppKit
import SwiftUI
import WoozyMailCore

/// A line, closed or open. Its header is the same button both ways: a click opens it, another closes it.
struct UnfoldBand: View {
    @Bindable var model: AppModel
    var row: InboxRow
    var style: InboxRowView.Style
    var state: InboxRowState
    var spoken: AccessibilityFocusState<String?>.Binding
    var places: LinePlaces
    @Environment(\.ink) private var ink
    @Environment(\.unfold) private var columns
    @Environment(\.isSnapshot) private var isSnapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false
    @State private var height: CGFloat = 0
    @State private var headerHeight: CGFloat = Unfold.header

    private var open: Bool { state.isOpen }
    private var brief: Brief? { freshBrief(row) }
    /// Drawn big: someone is waiting, or the reply is with them.
    private var needs: Bool { style == .need || style == .owed || style == .noReply }
    /// The headline: what is asked, or the subject.
    private var headline: String {
        let words = style == .noReply ? row.thread.subject : (brief?.ask ?? row.thread.subject)
        return words.isEmpty ? "No subject" : words
    }

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: 0).id(UnfoldMail.top(row.id))
            header
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
                .background { if open { OpenBand() } }
                // The headline stays at the top of the window while its email scrolls under it.
                .modifier(StaysInView(on: open && !isSnapshot, room: height - headerHeight))
                .zIndex(2)
            if open {
                OpenEmail(model: model, row: row, headline: headline, headerHeight: headerHeight, bandHeight: height)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity)
        .background { if open { OpenBand() } else { closedFill } }
        .clipped()
        .overlay(alignment: .bottom) { BandRule() }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(LinePlaces.space)) } action: { frame in
            places.lines[row.id] = frame
            if height != frame.height { height = frame.height }
        }
        .onDisappear { places.lines[row.id] = nil }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var closedFill: some View {
        if state.isSelected { ink.wash } else if hovering { ink.hover } else { Color.clear }
    }

    // MARK: The line

    private var header: some View {
        Button(action: press) {
            face.contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle(radius: 0))
        .help(open ? "Close, Esc" : tooltip)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(open ? "\(headline). From \(name)" : words)
        .accessibilityHint(open ? "Closes this email" : "Opens this email here")
        .accessibilityAddTraits(open ? [.isButton, .isHeader, .isSelected] : .isButton)
        // One element for the whole line drops the button's own press, so it is given back.
        .accessibilityAction { press() }
        .accessibilityFocused(spoken, equals: row.id)
        .accessibilityActions { actions }
        .overlay(alignment: .trailing) { if !open, let quick { quick.padding(.trailing, columns.trailing) } }
        .onHover { hovering = $0 }
        .contextMenu { LineMenu(model: model, row: row, state: state, waiting: style == .noReply, owed: style == .owed) }
        .anchorPreference(key: SnoozeAnchorKey.self, value: .bounds) { state.hasSnoozeMenu && !open ? [row.id: $0] : [:] }
        .anchorPreference(key: FollowUpAnchorKey.self, value: .bounds) { state.hasFollowUpMenu && !open ? [row.id: $0] : [:] }
        .anchorPreference(key: LabelPickerAnchorKey.self, value: .bounds) { state.hasLabelPicker && !open ? [row.id: $0] : [:] }
    }

    private func press() { if open { model.closeOpenEmail() } else { model.open(row.id) } }

    @ViewBuilder private var face: some View {
        if open { openFace } else if needs { needFace } else { readFace }
    }

    private var openFace: some View {
        UnfoldLineFrame(height: Unfold.header) {
            who(weight: .semibold, stacked: true)
        } middle: {
            Text(headline)
                .font(ink.headline(columns.open, .semibold))
                .roleCase(.display)
                .foregroundStyle(ink.primary)
                .lineLimit(3)
                .minimumScaleFactor(0.7)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, columns.stacked ? 0 : Space.l)
        } trailing: { fact }
    }

    private var needFace: some View {
        UnfoldLineFrame(height: Unfold.need) {
            who(weight: .semibold, stacked: true)
        } middle: {
            VStack(alignment: .leading, spacing: 1) {
                Text(headline)
                    .font(ink.headline(columns.line, .medium))
                    .roleCase(.display)
                    .foregroundStyle(row.thread.isReplied && style == .need ? ink.secondary : ink.primary)
                    .lineLimit(columns.stacked ? 2 : 1)
                    .multilineTextAlignment(.leading)
                if style == .noReply, let followUp = row.followUp {
                    Text(FollowingUp.words(followUp, now: model.now)).type(.note).foregroundStyle(ink.secondary).lineLimit(1)
                }
            }
        } trailing: { fact }
        .overlay(alignment: .topLeading) { unreadDot(y: columns.stacked ? 18 : 23) }
    }

    private var readFace: some View {
        let unread = row.thread.isUnread
        return UnfoldLineFrame(height: Unfold.read) {
            who(weight: .regular, stacked: false)
        } middle: {
            Text(headline).font(ink.words(15)).foregroundStyle(unread ? ink.primary : ink.secondary).lineLimit(1)
        } trailing: { fact }
        .overlay(alignment: .topLeading) { unreadDot(y: columns.stacked ? 18 : Unfold.read / 2) }
    }

    /// Who it is from, with the time under the name on a big line. On a small one the time is the fact at the end.
    @ViewBuilder private func who(weight: Font.Weight, stacked twoLines: Bool) -> some View {
        let strong = needs || open || row.thread.isUnread
        let nameText = Text(name).font(ink.words(15, weight)).foregroundStyle(strong ? ink.primary : ink.secondary).lineLimit(1)
        let time = Text(timeLabel(row.thread.lastDate, now: model.now)).font(ink.words(15)).foregroundStyle(ink.secondary).monospacedDigit().lineLimit(1)
        if columns.stacked {
            HStack(spacing: Space.s) {
                nameText
                if twoLines { time }
                Spacer(minLength: 0)
            }
        } else if twoLines {
            VStack(alignment: .leading, spacing: 1) { nameText; time }
        } else {
            nameText
        }
    }

    @ViewBuilder private func unreadDot(y: CGFloat) -> some View {
        if row.thread.isUnread {
            Dot(color: ink.accent, size: 8).position(x: Unfold.dot, y: y).frame(width: columns.leading, height: y * 2).accessibilityHidden(true)
        }
    }

    // MARK: The one fact

    /// The one thing worth knowing at the end of the line. Amber or red only for a due day.
    private var fact: some View {
        HStack(spacing: 5) {
            if row.thread.isStarred { Image(systemName: "star.fill").icon(11).foregroundStyle(ink.amber).accessibilityHidden(true) }
            if let due = dueWords {
                Text(due.words).font(ink.words(15, due.tone == .plain ? .regular : .semibold)).foregroundStyle(ink.tone(due.tone))
            } else {
                Text(facts.first ?? "").font(ink.words(15)).foregroundStyle(ink.secondary).monospacedDigit()
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.85)
        .opacity(quick == nil ? 1 : 0)
    }

    private var dueWords: (words: String, tone: DeadlineTone)? {
        guard style == .need || style == .owed, !row.thread.isReplied, let deadline = brief?.deadline, let label = deadlineLabel(deadline, now: model.now) else { return nil }
        guard let day = LocalTime.date(fromDay: deadline.date) else { return nil }
        let days = Words.dayOffset(day, from: model.now)
        if days < 0 { return ("Was due \(label.short)", .late) }
        if days == 0 { return ("Due today", label.tone) }
        // Amber is the one colour for a due day on a big line, as the email's own words are underlined in it.
        return (days < 7 ? "Due \(Words.weekday(day, long: true))" : "Due \(label.short)", .soon)
    }

    /// What else could be said, most useful first. The line shows the first; the tooltip and VoiceOver have the rest.
    private var facts: [String] {
        var out: [String] = []
        if let snooze = state.snooze { out.append(snooze.woke ? "Snooze over" : "Until \(SnoozeTimes.words(snooze.until, now: model.now))") }
        if let scheduled = state.scheduledReply { out.append(SendLaterTimes.replySends(scheduled.sendAt, now: model.now)) }
        if state.hasKeptDraft { out.append("Your draft") }
        if !needs, !open { out.append(timeLabel(row.thread.lastDate, now: model.now)) }
        if row.thread.isReplied, style != .noReply { out.append("Replied") }
        if let link = row.link { out.append(link.done ? "Task done" : "Task added") }
        let files = row.thread.messages.reduce(0) { $0 + $1.attachments.count }
        if files > 0 { out.append(files == 1 ? "1 file" : "\(files) files") }
        if row.thread.messages.count > 1 { out.append("\(row.thread.messages.count) messages") }
        if state.hasPredraft { out.append("Reply drafted") }
        return out
    }

    /// Under the pointer the fact gives way to the one thing done straight from the list. Snoozed mail says Wake now, and a
    /// reply being waited on says Nudge, at all times.
    private var quick: TextButton? {
        if state.snooze?.woke == false, hovering || state.isSnoozedFilter && hovering {
            return TextButton(title: Verb.wakeNow, tone: .accent, help: "Back in your inbox now") { Task { await model.wakeNow(row.id) } }
        }
        if style == .noReply { return TextButton(title: "Nudge", tone: .accent, help: "Write to them again") { model.nudge(row.id) } }
        guard hovering, !open else { return nil }
        if style == .owed { return TextButton(title: "No reply needed", help: "Take it off this list until they write again") { Task { await model.noReplyNeeded(row.id) } } }
        if !state.isArchived { return TextButton(title: Verb.archive, help: Verb.help(Verb.archive, key: "E")) { Task { await model.archive(row.id) } } }
        if state.movesToInbox { return TextButton(title: Verb.moveToInbox) { Task { await model.unarchive(row.id) } } }
        return nil
    }

    // MARK: Words

    /// Who the line is from, or in Sent who it went to.
    private var name: String {
        guard state.isSentFilter || (!row.thread.messages.isEmpty && row.thread.messages.allSatisfy(\.isFromMe)) else { return row.senderName }
        return row.thread.messages.last?.to.first.map { "To \($0.displayName)" } ?? row.senderName
    }

    private var labels: String? { state.userLabels.isEmpty ? nil : "Labels: \(state.userLabels.map(\.name).joined(separator: ", "))" }

    private var tooltip: String {
        ([headline, dueWords?.words].compactMap { $0 } + facts + [labels, row.account.accountWords].compactMap { $0 }).joined(separator: ". ")
    }

    private var words: String {
        var parts: [String] = []
        if row.thread.isUnread { parts.append("Unread") }
        if row.thread.isStarred { parts.append("Starred") }
        parts += [name, headline]
        if style == .noReply, let followUp = row.followUp { parts.append(FollowingUp.words(followUp, now: model.now)) }
        if style == .owed { parts.append("Waiting on you") }
        if style == .unread, !row.thread.isReplied { parts.append("Not sorted yet") }
        if style == .need || style == .owed, let deadline = brief?.deadline, let label = deadlineLabel(deadline, now: model.now) { parts.append(label.spoken) }
        if headline != row.thread.subject { parts.append("Subject: \(row.thread.subject)") }
        parts += facts
        if let labels { parts.append(labels) }
        parts.append(row.account.accountWords)
        if needs { parts.append(timeLabel(row.thread.lastDate, now: model.now)) }
        return parts.joined(separator: ", ")
    }

    @ViewBuilder private var actions: some View {
        if state.snooze?.woke == false { Button(Verb.wakeNow) { Task { await model.wakeNow(row.id) } } }
        if style == .noReply {
            Button("Nudge") { model.nudge(row.id) }
            Button("Done waiting") { Task { await model.doneWaiting(row.id) } }
        }
        if style == .owed { Button("No reply needed") { Task { await model.noReplyNeeded(row.id) } } }
        if state.offersHandled { Button(Verb.markHandled) { model.markHandled(row.id) } }
        if !state.isArchived {
            Button(Verb.archive) { Task { await model.archive(row.id) } }
        } else if state.movesToInbox {
            Button(Verb.moveToInbox) { Task { await model.unarchive(row.id) } }
        }
        Button(row.thread.isStarred ? Verb.removeStar : Verb.star) { Task { await model.toggleStar(row.id) } }
    }
}

/// Holds a view at the top of the window while the band it belongs to scrolls past, and lets it go with the band's end.
struct StaysInView: ViewModifier {
    var on: Bool
    /// How far it may travel: the band's height less its own.
    var room: CGFloat
    /// How far below the window's top it is held.
    var below: CGFloat = 0

    func body(content: Content) -> some View {
        content.visualEffect { [on, room, below] view, proxy in
            let top = proxy.frame(in: .scrollView).minY
            return view.offset(y: on ? min(max(below - top, 0), max(room, 0)) : 0)
        }
    }
}

/// A line's right-click menu: everything that can be done to its email without opening it.
struct LineMenu: View {
    @Bindable var model: AppModel
    var row: InboxRow
    var state: InboxRowState
    var waiting: Bool
    /// Under "Anything left?", waiting on him.
    var owed = false

    var body: some View {
        Button("Open") { model.open(row.id) }
        Button("Reply") { model.reply(to: row.id) }
        Button("Forward") { model.forward(row.id) }
        if row.link == nil { Button(Verb.addTask) { Task { await model.makeTask(for: row.id) } } }
        if !state.isArchived {
            Button("Archive") { Task { await model.archive(row.id) } }
        } else if state.movesToInbox {
            Button(Verb.moveToInbox) { Task { await model.unarchive(row.id) } }
        }
        Button("Labels…") { model.openLabelPicker(for: row.id) }
        Divider()
        Button(row.thread.isStarred ? "Remove star" : "Star") { Task { await model.toggleStar(row.id) } }
        Button(row.thread.isUnread ? "Mark as read" : "Mark as unread") { Task { await model.toggleUnread(row.id) } }
        if state.canToggleHandled { Button(row.isHandled ? Verb.markNotHandled : Verb.markHandled) { model.toggleHandled(row.id) } }
        if owed, !state.canToggleHandled { Button("No reply needed") { Task { await model.noReplyNeeded(row.id) } } }
        if waiting {
            Button("Nudge") { model.nudge(row.id) }
            Button("Done waiting") { Task { await model.doneWaiting(row.id) } }
        } else if state.canRemind {
            Menu("Remind me if no reply") {
                ForEach(FollowingUp.choices, id: \.days) { choice in
                    Button("In \(choice.label)") { Task { await model.remindIfNoReply(days: choice.days, row.id) } }
                }
            }
        }
        if state.snooze?.woke == false {
            Button("Wake now") { Task { await model.wakeNow(row.id) } }
        } else if !state.isArchived {
            Menu("Snooze") {
                ForEach(model.snoozeOptions, id: \.label) { option in
                    Button("\(option.label), \(SnoozeTimes.words(option.date, now: model.now))") { Task { await model.snooze(until: option.date, row.id) } }
                }
                Divider()
                Button("Pick a time…") { model.openSnoozeMenu(row.id) }
            }
        }
        Divider()
        if let url = row.thread.webURL { Button(row.account.kind == .gmail ? "Open in Gmail" : "Open in Outlook") { model.openURL(url) } }
        SenderRuleButton(model: model, row: row)
        Button("Copy address") {
            let sender = row.thread.lastIncoming?.from ?? row.thread.messages.first?.from ?? MailAddress(email: row.account.email)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(sender.email, forType: .string)
        }
    }
}

/// Always show, always fold, or stop doing either, for this sender.
struct SenderRuleButton: View {
    @Bindable var model: AppModel
    var row: InboxRow

    var body: some View {
        if row.senderRule != nil {
            Button(row.senderRule == .show ? "Stop always showing \(row.senderName)" : "Stop always folding \(row.senderName)") {
                Task { await model.setSenderRule(nil, for: row.id) }
            }
        } else if row.thread.isBulk {
            Button("Always show mail from \(row.senderName)") { Task { await model.setSenderRule(.show, for: row.id) } }
        } else {
            Button("Always fold mail from \(row.senderName)") { Task { await model.setSenderRule(.fold, for: row.id) } }
        }
    }
}
