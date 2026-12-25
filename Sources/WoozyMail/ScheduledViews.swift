// Send later on screen: the clock beside Send and the menu it opens (three times and a date and time of your own, each with the exact time it means), the quiet line on a thread with a reply scheduled, and the Scheduled list.
import SwiftUI
import WoozyMailCore

/// Where the Send later menu hangs: the bounds of the clock beside Send.
struct SendLaterAnchorKey: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = nextValue() ?? value }
}

/// "Send later" beside Send, which opens its menu. A quiet word, so Send stays the one filled button.
struct SendLaterButton: View {
    var on: Bool
    var action: () -> Void

    var body: some View {
        TextButton(title: "Send later", tone: .quiet, size: .regular, help: "Send later, ⌘⇧Return", action: action)
            .accessibilityAddTraits(on ? .isSelected : [])
            .anchorPreference(key: SendLaterAnchorKey.self, value: .bounds) { $0 }
    }
}

extension View {
    /// Draws the Send later menu over the sheet, by the clock that opened it: under it when there is room, else above it.
    func sendLaterMenu(model: AppModel) -> some View {
        modifier(SendLaterOverlay(model: model))
    }
}

private struct SendLaterOverlay: ViewModifier {
    @Bindable var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.overlayPreferenceValue(SendLaterAnchorKey.self) { anchor in
            GeometryReader { proxy in
                let isOpen = model.scheduled.menu.map { model.sendLaterStillOn($0) } ?? false
                ZStack(alignment: .topLeading) {
                    if isOpen, let anchor {
                        FloatingMenuHost(
                            anchor: proxy[anchor],
                            container: proxy.size,
                            width: SendLaterMenu.width,
                            initialHeight: 250,
                            dismiss: { model.closeSendLater() }
                        ) {
                            SendLaterMenu(model: model)
                        }
                    }
                }
                .animation(Moves.snappy(reduce: reduceMotion), value: isOpen)
            }
        }
    }
}

/// The Send later menu, a card by the clock: tomorrow morning, tomorrow afternoon and Monday morning, each with the exact
/// time it means, then a date and time of your own. Up and Down move, Return picks, Esc closes.
struct SendLaterMenu: View {
    @Bindable var model: AppModel
    static let width: CGFloat = 320
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoveredIndex: Int?

    private var book: ScheduledBook { model.scheduled }

    var body: some View {
        let options = model.sendLaterOptions
        VStack(alignment: .leading, spacing: Space.hair) {
            SectionHeader(title: "Send later") {
                IconButton(icon: "xmark", label: "Close", help: "Close, Esc") { model.closeSendLater() }
                    .padding(.trailing, -Space.xs)
            }
            .padding(.top, -Space.xl)
            .padding(.leading, 10)
            if case .mentionsFile(let date) = book.problem {
                mentionsFile(date)
                    .transition(Moves.view(reduce: reduceMotion))
            } else {
                ForEach(Array(options.enumerated()), id: \.offset) { index, option in
                    let on = (index == book.selection && !book.picking) || hoveredIndex == index
                    line(option.label, detail: SendLaterTimes.exact(option.date, now: model.now), on: on) {
                        Task { await model.sendLater(at: option.date) }
                    }
                    .onHover { inside in
                        if inside {
                            hoveredIndex = index
                            model.scheduled.selection = index
                        } else if hoveredIndex == index {
                            hoveredIndex = nil
                        }
                    }
                    .accessibilityLabel("\(option.label), \(SnoozeTimes.words(option.date, now: model.now))")
                }
                Rectangle().fill(ink.rule).frame(height: ink.hairline).padding(.vertical, 6).padding(.horizontal, 10)
                if book.picking {
                    picker
                        .transition(Moves.view(reduce: reduceMotion))
                } else {
                    let pickIndex = options.count
                    let on = book.selection >= pickIndex || hoveredIndex == pickIndex
                    line("Pick a time…", detail: nil, on: on) { model.scheduled.picking = true }
                        .onHover { inside in
                            if inside {
                                hoveredIndex = pickIndex
                                model.scheduled.selection = pickIndex
                            } else if hoveredIndex == pickIndex {
                                hoveredIndex = nil
                            }
                        }
                        .transition(.opacity)
                }
                Text("It waits on this Mac and goes at that time while Woozy Mail is open, or as soon as it next opens.")
                    .type(.note).foregroundStyle(ink.secondary).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10).padding(.top, 6)
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 6)
        .frame(width: Self.width, alignment: .leading)
        .elevation(.floating, radius: ink.radius.box)
        .animation(Moves.snappy(reduce: reduceMotion), value: book.picking)
        .animation(Moves.snappy(reduce: reduceMotion), value: book.problem)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Send later")
    }

    private func line(_ title: String, detail: String?, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).type(.body).foregroundStyle(ink.primary)
                Spacer(minLength: Space.m)
                if let detail { Text(detail).type(.note).foregroundStyle(ink.secondary).monospacedDigit() }
            }
            .padding(.horizontal, 10)
            .frame(minHeight: Height.regular)
            .background(RoundedRectangle(cornerRadius: ink.radius.control - 2, style: .continuous).fill(on ? ink.wash : .clear))
            .animation(Moves.hover, value: on)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle(radius: ink.radius.control - 2))
    }

    /// A date and time of your own, in the future, starting tomorrow morning.
    @ViewBuilder private var picker: some View {
        let value = Binding(get: { model.scheduled.picked ?? model.sendLaterPickerStart },
                            set: { model.scheduled.picked = $0; model.scheduled.problem = nil })
        VStack(alignment: .leading, spacing: Space.s) {
            if isSnapshot {
                Text(SendLaterTimes.exact(value.wrappedValue, now: model.now)).type(.body).foregroundStyle(ink.primary).boxField()
            } else {
                DatePicker("When", selection: value, in: model.now.addingTimeInterval(60)..., displayedComponents: [.date, .hourAndMinute])
                    .labelsHidden()
                    .datePickerStyle(.field)
                    .environment(\.timeZone, LocalTime.timeZone)
            }
            if book.problem == .past {
                Text("That time has passed. Pick a later one.").type(.note).foregroundStyle(ink.red)
            }
            HStack(spacing: Space.s) {
                MailButton(title: "Schedule", role: .primary, size: .compact) { Task { await model.sendLater(at: value.wrappedValue) } }
                    .disabled(value.wrappedValue <= model.now)
                TextButton(title: "Back", tone: .quiet) { model.scheduled.picking = false; model.scheduled.problem = nil }
            }
        }
        .padding(.horizontal, 10)
    }

    /// Asked once, as Send asks: the words mention a file and none is attached.
    private func mentionsFile(_ date: Date) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text("You mention an attachment but none is attached.").type(.body).foregroundStyle(ink.primary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Space.l) {
                TextButton(title: "Attach", tone: .accent) {
                    model.scheduled.problem = nil
                    FilePanels.pickFiles { urls in
                        if case .compose = model.scheduled.menu { model.compose.addFiles(urls) } else { model.addReplyFiles(urls) }
                    }
                }
                TextButton(title: "Schedule anyway", tone: .quiet) { Task { await model.sendLater(at: date, anyway: true) } }
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, Space.xs)
    }
}

/// The quiet line on a thread with a reply scheduled: "Reply sends Mon 8 am", Edit and Cancel. One that couldn't go says why in
/// red, with Try again (or Send anyway, when it may have gone).
struct ScheduledReplyLine: View {
    @Bindable var model: AppModel
    var item: ScheduledEmail
    @Environment(\.ink) private var ink

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                Image(systemName: "timer").icon(IconSize.inline).foregroundStyle(ink.secondary).accessibilityHidden(true)
                Text(item.state == .failed ? "Your scheduled reply didn't go"
                     : model.scheduledWaiting(item).map { "Your scheduled reply \($0.prefix(1).lowercased() + $0.dropFirst())" }
                     ?? SendLaterTimes.replySends(item.sendAt, now: model.now))
                    .type(.note).foregroundStyle(ink.secondary).lineLimit(1)
                ScheduledActions(model: model, item: item)
                Spacer(minLength: 0)
            }
            if let reason = item.reason, item.state == .failed {
                Text(reason).type(.note).foregroundStyle(ink.red).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .contain)
    }
}

/// Edit, Cancel, and Try again or Send anyway on one that didn't go. Nothing while it is on its way.
struct ScheduledActions: View {
    @Bindable var model: AppModel
    var item: ScheduledEmail
    @Environment(\.ink) private var ink

    var body: some View {
        HStack(spacing: Space.xs) {
            if item.state == .sending {
                Text(Verb.sending).type(.note).foregroundStyle(ink.secondary)
            } else {
                if item.state == .failed, !item.newer {
                    TextButton(title: item.maySent ? "Send anyway" : Verb.tryAgain, tone: .accent,
                               help: item.maySent ? "Check Sent first. This sends it again now" : "Send it now") {
                        Task { await model.sendScheduledNow(item.id) }
                    }
                }
                TextButton(title: Verb.edit, tone: item.newer ? .accent : .quiet, help: "Open it to change it. It won't go until you send it") {
                    model.editScheduled(item.id)
                }
                TextButton(title: Verb.cancel, tone: .quiet, help: "Don't send it. It is kept as a draft") { model.cancelScheduled(item.id) }
            }
        }
    }
}

/// The Scheduled list: everything set to go later, soonest first, each with who it goes to, what it is, when it goes, and
/// Edit and Cancel. The search field narrows it.
struct ScheduledList: View {
    @Bindable var model: AppModel
    @Environment(\.ink) private var ink

    var body: some View {
        let items = model.scheduledShown
        VStack(alignment: .leading, spacing: 2) {
            if items.isEmpty {
                EmptyState(title: model.searching ? "Nothing scheduled matches “\(model.listQuery)”." : "Nothing scheduled.",
                           detail: model.searching ? nil : "Send later, beside Send, keeps an email to go at a time you pick.")
                    .padding(.leading, Edge.text - Edge.box)
                    .padding(.trailing, Space.m)
                    .padding(.top, Space.m)
            } else {
                SectionHeader(title: "Scheduled", count: items.count).padding(.leading, Edge.text - Edge.box)
                ForEach(items) { item in ScheduledRow(model: model, item: item) }
                Text("Scheduled emails wait on this Mac. Each goes at its time while Woozy Mail is open, or as soon as it next opens.")
                    .type(.note).foregroundStyle(ink.secondary).fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, Edge.text - Edge.box).padding(.trailing, Space.m).padding(.top, Space.l)
            }
        }
    }
}

/// One scheduled email in the list.
struct ScheduledRow: View {
    @Bindable var model: AppModel
    var item: ScheduledEmail
    @Environment(\.ink) private var ink

    var body: some View {
        VStack(alignment: .leading, spacing: Space.hair) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                Text(item.name).type(.body).foregroundStyle(ink.primary).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(when).type(.note, item.state == .failed ? .semibold : .regular)
                    .foregroundStyle(item.state == .failed ? ink.red : ink.secondary).lineLimit(1).fixedSize()
            }
            Text(item.isReply ? "Reply: \(item.subject)" : item.subject).type(.note).foregroundStyle(ink.secondary).lineLimit(1)
            if let reason = item.reason, item.state == .failed {
                Text(reason).type(.note).foregroundStyle(ink.red).fixedSize(horizontal: false, vertical: true)
            } else if let waiting = model.scheduledWaiting(item) {
                // Due and not gone yet: says why, so a time in the past never sits there unexplained.
                Text(waiting).type(.note, .semibold).foregroundStyle(ink.amber).fixedSize(horizontal: false, vertical: true)
            }
            ScheduledActions(model: model, item: item).padding(.top, Space.xs)
        }
        .padding(.leading, Edge.text - Edge.box)
        .padding(.trailing, Space.m)
        .padding(.vertical, Space.s)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(item.name), \(item.subject), \(when)")
    }

    private var when: String {
        switch item.state {
        case .waiting: SendLaterTimes.exact(item.sendAt, now: model.now)
        case .sending: Verb.sending
        case .failed: "Didn't go"
        }
    }
}

extension AppModel {
    /// What the Scheduled list shows: everything scheduled, narrowed by the search words and the account picked.
    var scheduledShown: [ScheduledEmail] {
        let words = listQuery.lowercased().split(separator: " ").map(String.init)
        let account = shownAccountFilter
        return scheduled.sorted.filter { item in
            if let account, item.accountID != account { return false }
            guard !words.isEmpty else { return true }
            let text = "\(item.name) \(item.subject) \(item.body) \((item.to + item.cc).joined(separator: " "))".lowercased()
            return words.allSatisfy { text.contains($0) }
        }
    }

    /// Why one whose time has come hasn't gone yet, or nil: offline, or mail hasn't checked in this launch, or the next check
    /// (every 30 seconds) is about to send it.
    func scheduledWaiting(_ item: ScheduledEmail) -> String? {
        guard item.state == .waiting, item.sendAt <= now else { return nil }
        if isOffline { return "Waits until you're back online" }
        if !scheduled.synced { return "Waits for mail to check in" }
        return "Goes in a moment"
    }

    /// The empty reading pane's line under "Scheduled".
    var scheduledSubline: String {
        let count = scheduled.items.count
        guard count > 0 else { return "Nothing scheduled." }
        let failed = scheduled.items.filter { $0.state == .failed }.count
        let lead = count == 1 ? "1 email waiting to go." : "\(count) emails waiting to go."
        return failed > 0 ? "\(lead) \(failed) didn't go." : lead
    }
}
