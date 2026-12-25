// The list column, on the window's ground: the day as title with Search, New email and Refresh, a quiet line of filters, a search field drawn only while in use that can search all mail, a status note only when it has something to say, and rows shaped like the app's icon (a blue dot in the margin when unread, who, then what they want) under quiet group headings, with receipts folded behind a chevron.
import AppKit
import SwiftUI
import WoozyMailCalendar
import WoozyMailCore

/// The left column. One text edge runs down it (`Edge.text`): the date, every group heading and every sender start there, and
/// the only thing left of it is the unread dot. Heavy black type in the rows means unread and nothing else.
struct ListColumn: View {
    @Bindable var model: AppModel
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var searchFocused: Bool
    /// The magnifier, / or Command-F asked for the field; it folds away again once it is empty and loses the caret.
    @State private var searchShown = false
    /// The search field is drawn only while in use: asked for, holding the caret, or holding words.
    private var searchOpen: Bool { isSnapshot ? !model.listQuery.isEmpty : (searchShown || searchFocused || !model.listQuery.isEmpty) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if isSnapshot {
                header
                rows.frame(maxHeight: .infinity, alignment: .top).clipped()
                footer
            } else {
                ScrollViewReader { proxy in
                    // The header floats: rows scroll up underneath it and soften at the edge.
                    ScrollView(.vertical) { rows }
                        .safeAreaBar(edge: .top, spacing: 0) { header }
                        // A hard edge: no row text shows through behind the title, search or status words.
                        .scrollEdgeEffectStyle(.hard, for: .top)
                        .onChange(of: model.selectedKey) { _, key in
                            guard let key else { return }
                            withAnimation(Moves.spring(reduce: reduceMotion, 0.2)) { proxy.scrollTo(key) }
                        }
                        // Coming back to the list (one pane at a time) keeps the picked row in sight.
                        .onAppear {
                            guard let key = model.selectedKey else { return }
                            DispatchQueue.main.async { proxy.scrollTo(key, anchor: .center) }
                        }
                }
                // Pinned under the rows, only when it has something to say.
                footer
            }
        }
        .onChange(of: model.searchFocusTick) { _, _ in openSearch() }
        .onChange(of: model.searchLeaveTick) { _, _ in searchFocused = false; searchShown = false }
        // Empty and left, the field folds back behind the magnifier.
        .onChange(of: searchFocused) { _, focused in if !focused && model.listQuery.isEmpty { searchShown = false } }
        // The snooze menu for a row picked with the keys: smart auto-flipping above/below + click-outside dismissal.
        .overlayPreferenceValue(SnoozeAnchorKey.self) { anchors in
            GeometryReader { proxy in
                let activeKey = (model.snoozeMenuKey != nil && model.openKey != model.snoozeMenuKey) ? model.snoozeMenuKey : nil
                ZStack(alignment: .topLeading) {
                    if let key = activeKey, let anchor = anchors[key] {
                        FloatingMenuHost(
                            anchor: proxy[anchor],
                            container: proxy.size,
                            width: SnoozeMenu.width,
                            initialHeight: 290,
                            gap: 2,
                            margin: Edge.box,
                            alignLeadingInset: -24,
                            dismiss: { model.snoozeMenuKey = nil }
                        ) {
                            SnoozeMenu(model: model, key: key)
                        }
                    }
                }
                .animation(Moves.snappy(reduce: reduceMotion), value: activeKey)
            }
        }
        // The Remind me if no reply menu for a row picked with the keys: smart auto-flipping + click-outside dismissal.
        .overlayPreferenceValue(FollowUpAnchorKey.self) { anchors in
            GeometryReader { proxy in
                let activeKey = (model.followUpMenu.key != nil && model.openKey != model.followUpMenu.key) ? model.followUpMenu.key : nil
                ZStack(alignment: .topLeading) {
                    if let key = activeKey, let anchor = anchors[key] {
                        FloatingMenuHost(
                            anchor: proxy[anchor],
                            container: proxy.size,
                            width: FollowUpMenu.width,
                            initialHeight: 230,
                            gap: 2,
                            margin: Edge.box,
                            alignLeadingInset: -24,
                            dismiss: { model.closeFollowUpMenu() }
                        ) {
                            FollowUpMenu(model: model, key: key)
                        }
                    }
                }
                .animation(Moves.snappy(reduce: reduceMotion), value: activeKey)
            }
        }
        // The Label Picker for a row picked with L or right-click Labels…: smart auto-flipping + click-outside dismissal.
        .overlayPreferenceValue(LabelPickerAnchorKey.self) { anchors in
            GeometryReader { proxy in
                let activeKey = (model.labelPickerKey != nil && model.openKey != model.labelPickerKey) ? model.labelPickerKey : nil
                ZStack(alignment: .topLeading) {
                    if let key = activeKey, let anchor = anchors[key] {
                        FloatingMenuHost(
                            anchor: proxy[anchor],
                            container: proxy.size,
                            width: MailLabelPicker.width,
                            initialHeight: 280,
                            gap: 2,
                            margin: Edge.box,
                            alignLeadingInset: -24,
                            dismiss: { model.closeLabelPicker() }
                        ) {
                            MailLabelPicker(model: model, threadKey: key)
                        }
                    }
                }
                .animation(Moves.snappy(reduce: reduceMotion), value: activeKey)
            }
        }
        // The window must not open with the caret in search, or J, K and E would type into it.
        .onAppear { DispatchQueue.main.async { searchFocused = false; NSApp.keyWindow?.makeFirstResponder(nil) } }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            HStack(alignment: .center, spacing: Space.xs) {
                // "Thursday 26 November", or "Thu 26 Nov" when the column is narrow. Never cut short.
                ViewThatFits(in: .horizontal) {
                    Text("\(Words.weekday(model.now, long: true)) \(Self.longDay(model.now))").fixedSize()
                    Text("\(Words.weekday(model.now)) \(Words.dayMonth(model.now, now: model.now))").fixedSize()
                    Text(Words.dayMonth(model.now, now: model.now))
                }
                .type(.title, .bold)
                .foregroundStyle(ink.primary)
                .lineLimit(1)
                .layoutPriority(-1)
                .accessibilityAddTraits(.isHeader)
                Spacer()
                IconButton(icon: "magnifyingglass", label: searchPrompt, help: "\(searchPrompt), /", on: searchOpen) { openSearch() }
                // Writing something new is the one way forward from here: its glyph is accent, Refresh stays quiet.
                IconButton(icon: "square.and.pencil", label: Verb.newEmail,
                           help: model.compose.isEmpty ? Verb.help(Verb.newEmail, key: "⌘N") : "Go on with your unsent email, ⌘N",
                           glyph: ink.accentGlyph) {
                    model.startCompose()
                }
                ListRefreshButton(model: model, isSnapshot: isSnapshot)
            }
            .padding(.leading, Edge.text)
            .padding(.trailing, Edge.box + Space.xs)
            // The next thing in the calendar today, one quiet line that opens the calendar. Not when the day's strip is beside
            // the email: it already shows the day. Isolated in its own child view so the 60s clock tick does not rebuild ListColumn.rows.
            if !model.showsTodayStrip {
                ListComingHeader(model: model)
            }
            FilterLine(model: model)
                .padding(.leading, Edge.text)
                .padding(.trailing, Edge.box + Space.xs)
                .padding(.vertical, -Space.xs)
            if searchOpen {
                VStack(alignment: .leading, spacing: Space.xs) {
                    search.padding(.horizontal, Edge.box)
                    // Gmail's own search words work in a search of all mail; said only while the field has the caret.
                    if searchFocused {
                        Text(model.searching && !model.navigable.isEmpty ? "↓ Select first result" : "Try from: or has:attachment")
                            .type(.note).foregroundStyle(ink.secondary).lineLimit(1)
                            .padding(.leading, Edge.text)
                            .padding(.trailing, Edge.box + Space.xs)
                            .transition(.opacity)
                    }
                }
                .transition(Moves.view(reduce: reduceMotion))
            }
            // Trouble is said once, here at the top of the column it belongs to; "all is well" sits in Refresh's tooltip.
            let trouble = model.status.filter { $0.tone != .live }
            let listTrouble = model.filter.list.flatMap { list in model.labelBanner(list).map { (list, $0) } }
            if !trouble.isEmpty || listTrouble != nil || model.refreshTimedOut {
                VStack(alignment: .leading, spacing: Space.s) {
                    ForEach(Array(trouble.enumerated()), id: \.offset) { _, item in
                        StatusBanner(model: model, item: item).transition(Moves.view(reduce: reduceMotion))
                    }
                    if model.refreshTimedOut {
                        Banner(tone: .red, text: "Couldn't check for mail", actionTitle: Verb.tryAgain, action: { Task { await model.refresh() } }, inMargin: true)
                            .transition(Moves.view(reduce: reduceMotion))
                    }
                    // A list that could not be refreshed stays on show, and this says how old it is.
                    if let (list, words) = listTrouble {
                        Banner(tone: .red, text: words, actionTitle: Verb.tryAgain, action: { Task { await model.loadLabel(list, force: true) } }, inMargin: true)
                            .transition(Moves.view(reduce: reduceMotion))
                    }
                }
                .padding(.leading, Edge.text)
                .padding(.trailing, Edge.box)
            }
        }
        .padding(.top, Space.s)
        .padding(.bottom, Space.s)
        // A banner coming or going moves the rows on one spring, not a jump.
        .animation(Moves.spring(reduce: reduceMotion), value: model.status.filter { $0.tone != .live })
        .animation(Moves.spring(reduce: reduceMotion), value: model.filter.list.flatMap(model.labelBanner))
        .animation(Moves.spring(reduce: reduceMotion), value: model.refreshTimedOut)
        .animation(Moves.spring(reduce: reduceMotion), value: searchOpen)
        // Solid behind the header, up through the title bar: the hard edge alone still let blurred rows show through.
        .background(GroundFill(patch: true).ignoresSafeArea(edges: .top))
    }

    /// The one line under the list, drawn in its own child view so the 60s `calendar.now` tick never invalidates `ListColumn.rows`.
    private var footer: some View {
        ListFooterView(model: model)
    }

    static let monthLong = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]

    /// "26 November", with the year when it isn't this year.
    static func longDay(_ date: Date) -> String {
        let parts = LocalTime.calendar.dateComponents([.day, .month], from: date)
        return "\(parts.day ?? 1) \(monthLong[(parts.month ?? 1) - 1])"
    }

    /// The search box: the one paper box, with an accent edge while typing.
    private var search: some View {
        HStack(spacing: Space.s) {
            Image(systemName: "magnifyingglass").icon(IconSize.control).foregroundStyle(ink.secondary)
            if isSnapshot {
                Text(model.listQuery.isEmpty ? searchPrompt : model.listQuery)
                    .type(.note)
                    .foregroundStyle(model.listQuery.isEmpty ? ink.secondary : ink.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                TextField(text: $model.listQuery, prompt: Text(searchPrompt).foregroundStyle(ink.secondary)) { Text("Search") }
                    .textFieldStyle(.plain)
                    .type(.note)
                    .focused($searchFocused)
                    .onSubmit { model.submitSearch() }
                    .onKeyPress(.downArrow) {
                        guard model.focusFirstSearchResult() else { return .ignored }
                        searchFocused = false
                        return .handled
                    }
                    .accessibilityLabel(searchPrompt)
                    .accessibilityHint("Return searches all mail. Down arrow selects the first result.")
            }
            if !model.listQuery.isEmpty {
                IconButton(icon: "xmark.circle.fill", label: "Clear search", help: "Clear search, Esc") { model.clearSearch() }
                    .padding(.vertical, -Space.xs)
                    .padding(.trailing, -6)
            }
        }
        .boxField(focused: searchFocused)
    }

    /// Draws the field, then puts the caret in it on the next turn, once the field is there to take it.
    private func openSearch() {
        searchShown = true
        DispatchQueue.main.async { searchFocused = true }
    }

    private var searchPrompt: String {
        switch model.filter {
        case .all, .unread: "Search inbox"
        case .left: "Search what's left"
        default: "Search \(model.filter.rawValue.lowercased())"
        }
    }

    /// What an empty list says, for each filter. A list still on its way says so before anything else: nothing is "matched" or
    /// "empty" while Gmail has not answered.
    private var emptyWords: String {
        if let label = model.selectedLabel {
            if model.userLabelLoading.contains(label.key) { return "Getting \(label.name)" }
            if model.searching { return "Nothing in \(label.name) matches “\(model.listQuery)”." }
            return "No emails labelled “\(label.name)”."
        }
        if let list = model.filter.list, loading(list) {
            return list == .important ? "Getting what Gmail marks important" : "Getting \(list.mailWords)"
        }
        if model.searching {
            let place = model.filter == .all || model.filter == .unread ? "in your inbox" : model.filter == .left ? "left" : model.filter.rawValue.lowercased()
            return "Nothing \(place) matches “\(model.listQuery)”."
        }
        if let list = model.filter.list, case .failed(let why) = model.labelState(list) { return why }
        switch model.filter {
        case .all: return model.isFirstSync ? "Getting your mail" : model.headlineText
        // Its own head says this, with what was checked (LeftHead).
        case .left: return model.leftHead.title
        case .unread: return "Nothing unread."
        case .starred: return "Nothing starred."
        case .important: return "Nothing is marked important in Gmail."
        case .snoozed: return "Nothing snoozed."
        case .scheduled: return "Nothing scheduled."
        case .sent: return "Nothing sent in the last 60 days."
        case .archived: return "Nothing archived."
        }
    }

    private func loading(_ list: AppModel.LabelList) -> Bool {
        switch model.labelState(list) {
        case .looking, .idle: true
        default: false
        }
    }

    /// The one next move an empty list offers: Try again after a failed fetch.
    private var emptyAction: EmptyState.Action? {
        guard !model.searching, let list = model.filter.list, case .failed = model.labelState(list) else { return nil }
        return EmptyState.Action(title: Verb.tryAgain) { Task { await model.loadLabel(list, force: true) } }
    }

    private var rows: some View {
        let groups = model.groups
        // Scheduled draws its own list, with its own empty words.
        let left = model.showsLeft
        let nothing = groups.navigable(bulkOpen: true).isEmpty && model.filter != .scheduled && !(left && (!model.searching || !model.leftDrafts.isEmpty))
        let list = model.filter.list
        return LazyVStack(alignment: .leading, spacing: Space.hair) {
            // Labels can grow to many lines. Only the date, scope and search field need to stay pinned.
            if model.filter != .scheduled {
                MailLabelsSection(model: model)
                    .padding(.leading, Edge.text - Edge.box)
                    .padding(.trailing, Space.xs)
                    .padding(.bottom, Space.xs)
            }
            if model.filter == .scheduled {
                ScheduledList(model: model)
            }
            // What all of Gmail holds for these words comes first, directly under the search field.
            if model.searching, model.filter != .scheduled {
                AllMailResults(model: model)
            }
            // With nothing here matching, the all-mail line or its results stand in for the empty sentence.
            if nothing && !(model.searching && model.allMailState != .idle) {
                let loadingSelectedLabel = model.selectedLabelKey.map { model.userLabelLoading.contains($0) } ?? false
                EmptyState(title: emptyWords, busy: loadingSelectedLabel || (model.isFirstSync && model.filter == .all && !model.searching) || (list.map(loading) ?? false), action: emptyAction)
                    .padding(.leading, Edge.text - Edge.box)
                    .padding(.trailing, Space.m)
                    .padding(.top, Space.m)
            }
            if left {
                if !model.searching { LeftHeadView(model: model) }
                if !groups.owed.isEmpty {
                    SectionHeader(title: "Waiting on you", count: groups.owed.count).padding(.leading, Edge.text - Edge.box)
                    ForEach(groups.owed) { row in rowView(row, style: .owed) }
                }
                if !groups.silent.isEmpty {
                    SectionHeader(title: "Haven't replied", count: groups.silent.count).padding(.leading, Edge.text - Edge.box)
                    ForEach(groups.silent) { row in rowView(row, style: .noReply) }
                }
                LeftDraftList(model: model)
            }
            if !groups.noReply.isEmpty {
                SectionHeader(title: "No reply yet", count: groups.noReply.count).padding(.leading, Edge.text - Edge.box)
                ForEach(groups.noReply) { row in rowView(row, style: .noReply) }
            }
            if !groups.need.isEmpty {
                SectionHeader(title: "Needs you", count: groups.waiting).padding(.leading, Edge.text - Edge.box)
                ForEach(groups.need) { row in rowView(row, style: .need) }
            }
            if !groups.unread.isEmpty {
                SectionHeader(title: groups.need.isEmpty ? "New" : "Not sorted yet", count: groups.unread.count).padding(.leading, Edge.text - Edge.box)
                ForEach(groups.unread) { row in rowView(row, style: .unread) }
            }
            if !groups.fyi.isEmpty {
                if let label = model.selectedLabel {
                    SectionHeader(title: label.name, count: groups.fyi.count) {
                        HStack(spacing: Space.s) {
                            if model.userLabelLoading.contains(label.key) {
                                ProgressDot()
                            }
                            TextButton(title: "Clear", tone: .quiet, help: "Show all mail") {
                                model.clearUserLabelFilter()
                            }
                        }
                    }
                    .padding(.leading, Edge.text - Edge.box)
                    .padding(.trailing, Space.m)
                } else {
                    SectionHeader(title: model.filter.heading ?? "Just for reading", count: groups.fyi.count).padding(.leading, Edge.text - Edge.box)
                }
                ForEach(groups.fyi) { row in rowView(row, style: .fyi) }
            }
            if !groups.bulk.isEmpty {
                BulkToggle(model: model, count: groups.bulk.count)
                if model.bulkShown {
                    ForEach(groups.bulk) { row in rowView(row, style: .bulk) }
                }
            }
            // The rest of the list is on its way: it lands below, and nothing above it moves.
            if let list, model.isLoadingMore(list) {
                EmptyState(title: "Loading more", busy: true)
                    .padding(.leading, Edge.text - Edge.box)
                    .padding(.trailing, Space.m)
                    .padding(.top, Space.m)
            }
            if model.filter == .snoozed && !nothing {
                Text("Snoozed mail is hidden on this Mac only. Gmail still shows it in the inbox.")
                    .type(.note).foregroundStyle(ink.secondary).fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, Edge.text - Edge.box).padding(.trailing, Space.m).padding(.top, Space.l)
            }
            if model.filter == .archived {
                TextButton(title: "Open All Mail in Gmail", tone: .accent, leaves: true) { model.openURL(URL(string: "https://mail.google.com/mail/#all")!) }
                .padding(.leading, Edge.text - Edge.box)
                .padding(.trailing, Space.m)
                .padding(.top, Space.l)
            }
        }
        .padding(.horizontal, Edge.box)
        .padding(.bottom, Space.l)
        .animation(Moves.spring(reduce: reduceMotion), value: model.navigable.map(\.id))
    }

    private func rowView(_ row: InboxRow, style: InboxRowView.Style) -> InboxRowView {
        InboxRowView(model: model, row: row, style: style, state: InboxRowState.make(model: model, row: row))
    }
}

/// Isolated Refresh button reading `calendar.now` for its tooltip so the 60s tick never invalidates `ListColumn.rows`.
private struct ListRefreshButton: View {
    @Bindable var model: AppModel
    var isSnapshot: Bool

    private var refreshHelp: String {
        var parts: [String] = []
        if !model.isOffline, let last = model.snapshot.lastSync {
            let checked = Words.lastChecked(last, now: model.calendar.now).text
            parts.append(checked.hasPrefix("Last ") ? String(checked.dropFirst(5)) : checked)
        }
        parts += model.status.filter(\.routine).map(\.text)
        let words = parts.enumerated().map { index, part in index == 0 ? part.prefix(1).uppercased() + part.dropFirst() : part.prefix(1).lowercased() + part.dropFirst() }
        return words.isEmpty ? Verb.help("Check for new mail", key: "⌘R") : "Check for new mail, ⌘R. \(words.joined(separator: ", "))"
    }

    var body: some View {
        IconButton(icon: "arrow.clockwise", label: model.refreshing ? "Checking for new mail" : "Refresh", help: refreshHelp,
                   busy: model.refreshing && !isSnapshot) { Task { await model.refresh() } }
    }
}

/// Isolated coming-today line reading `calendar.now` so the 60s tick never invalidates `ListColumn.rows`.
private struct ListComingHeader: View {
    @Bindable var model: AppModel
    @Environment(\.ink) private var ink

    var body: some View {
        let coming = model.calendar.comingToday()
        if let next = coming.first {
            let more = coming.count - 1
            HStack(spacing: Space.s) {
                Button { model.show(.calendar) } label: {
                    HStack(spacing: Space.xs) {
                        if next.meetingURL != nil {
                            Image(systemName: "video.fill").icon(IconSize.inline).foregroundStyle(ink.secondary).accessibilityLabel("Video call")
                        }
                        let lines = Words.comingLine(now: next.start <= model.now, title: next.title, time: clockTime(next.start), more: more)
                        ViewThatFits(in: .horizontal) {
                            ForEach(lines.dropLast(), id: \.self) { line in Text(line).type(.note).foregroundStyle(ink.secondary).lineLimit(1).fixedSize() }
                            Text(lines.last ?? "").type(.note).foregroundStyle(ink.secondary).lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(RowPressStyle(radius: ink.radius.compact))
                .help("Open the calendar, ⌘2")
                if let meeting = next.meetingURL, CalendarModel.joinable(next, now: model.calendar.now) {
                    TextButton(title: Verb.join, tone: .accent, help: "Join the call") { model.openURL(meeting) }
                        .padding(.vertical, -Space.s)
                }
            }
            .padding(.leading, Edge.text)
            .padding(.trailing, Edge.box + Space.xs)
            .padding(.top, -Space.s)
        } else if case .failed = model.calendar.status {
            HStack(spacing: Space.s) {
                Text(Words.calendarNotLoaded).type(.note).foregroundStyle(ink.secondary).lineLimit(1)
                TextButton(title: Verb.tryAgain, tone: .accent, help: "Fetch your calendar again") { Task { await model.calendar.refresh() } }
                    .padding(.vertical, -Space.s)
                Spacer(minLength: 0)
            }
            .padding(.leading, Edge.text)
            .padding(.trailing, Edge.box + Space.xs)
            .padding(.top, -Space.s)
        }
    }
}

/// Isolated list footer reading `calendar.now` so the 60s tick never invalidates `ListColumn.rows`.
private struct ListFooterView: View {
    @Bindable var model: AppModel
    @Environment(\.ink) private var ink

    private var footerWords: (lead: String, checked: String?, late: Bool)? {
        let sample = model.service is SampleMailService
        var live = model.status.filter { $0.tone == .live && !$0.routine }.map(\.text)
        let busy = !live.isEmpty
        let older = model.snapshot.olderNotFetched
        if older > 0 { live.append("\(older) older in the mailbox not shown") }
        let words = Words.listFooter(sample: sample, live: live,
                                     checked: model.isOffline ? nil : model.snapshot.lastSync, now: model.calendar.now)
        return sample || busy || words.late || older > 0 ? words : nil
    }

    var body: some View {
        if let words = footerWords {
            footerLine(words)
        }
    }

    private func footerLine(_ words: (lead: String, checked: String?, late: Bool)) -> some View {
        let line: Text = if words.late, let checked = words.checked {
            Text("\(Text(words.lead))\(Text(words.lead.isEmpty ? checked : ", \(checked)").foregroundStyle(ink.amber))")
        } else {
            Text(words.lead)
        }
        return line
            .type(.note)
            .foregroundStyle(ink.secondary)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, Edge.text)
            .padding(.trailing, Edge.box + Space.m)
            .padding(.top, Space.s)
            .padding(.bottom, Space.m)
            .background(GroundFill(patch: true))
    }
}

/// Precomputed per-row presentation flags so `InboxRowView` avoids repeated model array scans and unnecessary `@Observable` tracking.
struct InboxRowState: Equatable {
    var isOpen: Bool
    var isSelected: Bool
    var hasSnoozeMenu: Bool
    var hasFollowUpMenu: Bool
    var hasLabelPicker: Bool
    var userLabels: [MailLabel]
    var isArchived: Bool
    var movesToInbox: Bool
    var canToggleHandled: Bool
    var offersHandled: Bool
    var canRemind: Bool
    var snooze: Snooze?
    var hasKeptDraft: Bool
    var hasPredraft: Bool
    var scheduledReply: ScheduledEmail?
    var showAccountDot: Bool
    var isSentFilter: Bool
    var isSnoozedFilter: Bool
    var secondLine: Bool
    var todoName: String

    @MainActor
    static func make(model: AppModel, row: InboxRow) -> InboxRowState {
        let key = row.id
        let archived = model.isArchived(key)
        let moves = archived && !model.isSentOnly(key)
        let canHandle = !archived && !model.hiddenKeys.contains(key) && (row.isHandled || needsYou(row))
        let offers = needsYou(row) && canHandle
        let remind = model.sendingKey == nil && FollowingUp.canWait(row.thread)
        let snooze = model.snoozeState(key) ?? row.snooze
        let kept = model.hasKeptDraft(key)
        let predraft = !kept && model.predraft(for: row) != nil
        return InboxRowState(
            isOpen: model.openKey == key,
            isSelected: model.selectedKey == key && model.cursorShown,
            hasSnoozeMenu: model.snoozeMenuKey == key,
            hasFollowUpMenu: model.followUpMenu.key == key,
            hasLabelPicker: model.labelPickerKey == key,
            userLabels: model.labels(for: row),
            isArchived: archived,
            movesToInbox: moves,
            canToggleHandled: canHandle,
            offersHandled: offers,
            canRemind: remind,
            snooze: snooze,
            hasKeptDraft: kept,
            hasPredraft: predraft,
            scheduledReply: model.scheduledReply(key),
            showAccountDot: model.offersAccountFilter && model.shownAccountFilter == nil,
            isSentFilter: model.filter == .sent,
            isSnoozedFilter: model.filter == .snoozed,
            secondLine: model.preferences.secondLine,
            todoName: model.todoName
        )
    }
}

/// Where things start in the list column, measured from its left side.
enum Edge {
    /// Boxes: the search field and a row's highlight.
    static let box: CGFloat = 10
    /// Words: the date, group headings, senders. The unread dot sits in the margin between the two.
    static let text: CGFloat = 32
    /// The sheets' side gutter.
    static let gutter: CGFloat = 32
    /// The sheets' gutter when the sheet is under 560 pt wide.
    static let gutterCompact: CGFloat = 20
    /// How far an in-flow card hangs outside the text edge, so its words stay on it.
    static let hang: CGFloat = 12
    /// How far a word button's hover fill hangs past its words.
    static let word: CGFloat = 8
}

/// One piece of trouble as a banner at the top of the list: its tone's dot in the rows' margin, the words, and the doing word
/// when there is something to do.
struct StatusBanner: View {
    @Bindable var model: AppModel
    var item: StatusItem

    var body: some View {
        Banner(tone: item.tone == .error ? .red : .amber, text: item.text, actionTitle: item.action.map(title),
               action: item.action.map { action in { run(action) } }, inMargin: true)
    }

    private func title(_ action: StatusAction) -> String {
        switch action {
        case .copy: "Copy sign-in command"
        case .retry: Verb.tryAgain
        case .openAccounts: "Add account"
        }
    }

    private func run(_ action: StatusAction) {
        switch action {
        case .copy(let command):
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(command, forType: .string)
            model.showToast("Copied. Paste it into Terminal.")
        case .retry:
            Task { await model.refresh() }
        case .openAccounts:
            model.openSetup(page: .accounts)
        }
    }
}

extension Words {
    /// The list's one footer line, in two parts so the checked part can turn amber: "Sample data, sorted up to 2:02 pm" and
    /// "checked just now". `live` are the reader's quiet status words; `checked` is nil while offline or before the first fetch.
    static func listFooter(sample: Bool, live: [String], checked: Date?, now: Date) -> (lead: String, checked: String?, late: Bool) {
        var parts = (sample ? ["Sample data"] : []) + live
        var checkedWords: String?
        var late = false
        if let checked {
            let words = lastChecked(checked, now: now)
            late = words.late
            checkedWords = words.text.hasPrefix("Last ") ? String(words.text.dropFirst(5)) : words.text
        }
        // One sentence: only its first word keeps a capital.
        parts = parts.enumerated().map { index, part in index == 0 ? part : lowerFirst(part) }
        if let words = checkedWords { checkedWords = parts.isEmpty ? words.prefix(1).uppercased() + words.dropFirst() : lowerFirst(words) }
        return (parts.joined(separator: ", "), checkedWords, late)
    }

    private static func lowerFirst(_ text: String) -> String { text.prefix(1).lowercased() + text.dropFirst() }
}

struct CommandHint: View {
    @Environment(\.ink) private var ink
    @Bindable var model: AppModel

    var body: some View {
        Button { model.openCommandBar() } label: {
            KeyCap(text: "⌘K")
        }
        .buttonStyle(RowPressStyle(radius: ink.radius.compact))
        .accessibilityLabel("Command bar")
        .help("Search mail or do something, ⌘K")
    }
}

/// One mail row, drawn as the app's icon draws one: a blue dot in the margin when unread, who it is from, and under that what
/// they want (or the subject). Unread is heavy and black, read is light and grey. The open row is white like the sheet beside
/// it. Archive comes in over the time on hover; a right click gives the rest.
struct InboxRowView: View {
    enum Style { case need, unread, fyi, bulk, noReply, owed }

    var model: AppModel
    var row: InboxRow
    var style: Style
    var state: InboxRowState
    @Environment(\.ink) private var ink
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    private var brief: Brief? { freshBrief(row) }
    private var replied: Bool { row.thread.isReplied }
    private var sender: MailAddress { row.thread.lastIncoming?.from ?? row.thread.messages.first?.from ?? MailAddress(email: row.account.email) }
    private var unread: Bool { row.thread.isUnread }
    /// Answered mail and receipts step back; everything else is full strength.
    /// Someone is waiting: drawn with when it is due and how much it matters.
    private var asks: Bool { style == .need || style == .owed }
    /// Has its two doing words on a line of their own under the second line.
    private var hasActions: Bool { style == .noReply || style == .owed }
    private var dim: Bool { (replied && style != .noReply) || style == .bulk }

    /// The slot kept at the end of the second line for Wake now, in Snoozed only. Star and archive need none: on hover they
    /// take the place of the marks and time on the first line.
    private static let wakeSlot: CGFloat = 72
    /// How far the hover buttons reach in from the end of the marks: 28 each, the last one hung by its glyph's inset.
    private var hoverWidth: CGFloat {
        let count = 1 + (!state.isArchived || state.movesToInbox ? 1 : 0) + (state.offersHandled ? 1 : 0)
        return CGFloat(count) * Height.compact - (Height.compact - IconSize.control) / 2
    }
    /// A snoozed row in Snoozed, which offers Wake now at all times.
    private var wakes: Bool { state.isSnoozedFilter && state.snooze?.woke == false }
    /// The line under the sender is drawn: always, unless Settings' "Second line" is off. A row still waiting in Snoozed keeps it
    /// then, since it says when the row wakes and holds Wake now.
    private var showsNote: Bool { Self.showsSecondLine(secondLine: state.secondLine, waitingToWake: wakes) }

    static func showsSecondLine(secondLine: Bool, waitingToWake: Bool) -> Bool { secondLine || waitingToWake }

    var body: some View {
        let open = state.isOpen
        let now = model.now
        let timeText = timeLabel(row.thread.lastDate, now: now)
        let dueLabel: DeadlineLabel? = (asks ? brief?.deadline.flatMap { deadlineLabel($0, now: now) } : nil)
        let snooze = state.snooze
        let scheduled = state.scheduledReply
        Button { model.open(row.id) } label: {
            HStack(alignment: .top, spacing: 0) {
                // The unread mark has the margin to itself, so it reads down the list at a glance.
                Dot(color: unread ? ink.accent : .clear, size: 8).frame(width: Edge.text - Edge.box, height: 21)
                VStack(alignment: .leading, spacing: Space.xs) {
                    HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                        Text(name)
                            .type(.body, unread ? .semibold : .regular)
                            .foregroundStyle(dim ? ink.secondary : ink.primary)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        // Marks in the colour of what they say, never in heavier type: heavy black means unread alone.
                        HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                            // States as small marks beside the time, so the second line keeps its width for the ask.
                            // Each its own glyph: the pencil line is not New email's pencil, and a linked task is a list, so a
                            // check means done and nothing else.
                            if state.hasKeptDraft || state.hasPredraft {
                                mark("pencil.line")
                            }
                            if scheduled != nil {
                                mark("timer")
                            }
                            if replied {
                                mark("arrowshape.turn.up.left")
                            }
                            if let link = row.link {
                                mark(link.done ? "checkmark.circle.fill" : "list.bullet")
                            }
                            if row.thread.hasAttachments {
                                Image(systemName: "paperclip").icon(IconSize.inline).foregroundStyle(ink.secondary)
                                    .accessibilityHidden(true)
                            }
                            if row.thread.isStarred {
                                Image(systemName: "star.fill").icon(IconSize.inline).foregroundStyle(ink.amber)
                                    .accessibilityHidden(true)
                            }
                            if let brief = freshBrief(row) {
                                if brief.importance == .high, asks {
                                    Image(systemName: "exclamationmark.circle.fill")
                                        .icon(IconSize.inline)
                                        .foregroundStyle(ink.accentGlyph)
                                        .help("High importance")
                                        .accessibilityLabel("High importance")
                                }
                                if let label = brief.label, !(label == .action && asks) {
                                    Text(label.displayName)
                                        .type(.tiny, .medium, role: .label)
                                        .foregroundStyle(ink.secondary)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Capsule().fill(ink.wash))
                                        .accessibilityLabel("Label: \(label.displayName)")
                                }
                            }
                            // Which account it came to: its dot, only while two or more accounts share the list unnarrowed.
                            if state.showAccountDot {
                                Circle().fill(ink.accountDot(row.account)).frame(width: 6, height: 6)
                                    .help(row.account.accountWords)
                                    .accessibilityHidden(true)
                            }
                            // Accent is only for what can be clicked: an unread time is secondary like any other. It never hides.
                            Text(timeText)
                                .type(.note)
                                .foregroundStyle(ink.secondary)
                                .monospacedDigit()
                        }
                        .fixedSize()
                        // Star and archive come in here on hover, over the marks and the time. A long name gives way to them
                        // then; a short one does not move.
                        .frame(minWidth: hovering && !wakes ? hoverWidth : 0, alignment: .trailing)
                        .opacity(hovering && !wakes ? 0 : 1)
                        .animation(Moves.hover, value: hovering)
                    }
                    if showsNote {
                        HStack(alignment: .top, spacing: Space.s) {
                            // Unread is the dot and the name; the second line is the same quiet ink for every row.
                            note(now: now, snooze: snooze, dueLabel: dueLabel).type(.note)
                                .lineSpacing(Space.hair)
                                .foregroundStyle(ink.secondary)
                                .lineLimit(style == .bulk ? 1 : 2)
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if wakes { Color.clear.frame(width: Self.wakeSlot, height: 1) }
                        }
                    }
                    if !state.userLabels.isEmpty {
                        let shown = Array(state.userLabels.prefix(2))
                        let overflow = state.userLabels.count - shown.count
                        let invertedRow = open && ink.style.selection == .inverted
                        HStack(spacing: Space.xs) {
                            ForEach(shown, id: \.key) { label in
                                MailLabelPill(label: label, compact: true, inInvertedRow: invertedRow)
                            }
                            if overflow > 0 {
                                Text("+\(overflow)")
                                    .type(.tiny, .medium, role: .label)
                                    .monospacedDigit()
                                    .foregroundStyle(ink.secondary)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(
                                        RoundedRectangle(cornerRadius: ink.style.squareShapes ? 0 : 999, style: .continuous)
                                            .fill(ink.style.controls == .lined ? .clear : ink.wash)
                                    )
                                    .overlay {
                                        if ink.style.controls == .lined || ink.increaseContrast {
                                            RoundedRectangle(cornerRadius: ink.style.squareShapes ? 0 : 999, style: .continuous)
                                                .strokeBorder(ink.rule, lineWidth: Stroke.outline)
                                        }
                                    }
                            }
                        }
                    }
                    // Nudge and Done waiting (Reply and No reply needed) get a line of their own under it, so the second line keeps
                    // its width.
                    if hasActions { Color.clear.frame(height: Height.compact) }
                }
            }
            .padding(.trailing, Space.m)
            .padding(.vertical, Space.m)
            // With no second line the row is the first line and its padding, and never less than a compact control.
            .frame(maxWidth: .infinity, minHeight: Height.compact, alignment: .leading)
            .rowSurface(open: open, marked: state.isSelected, hovering: hovering, radius: ink.radius.control, openFill: ink.paper)
            .contentShape(RoundedRectangle(cornerRadius: ink.radius.control, style: .continuous))
        }
        .buttonStyle(RowPressStyle())
        .rowRule()
        // The marks give way to star and archive under the pointer, so their words are the row's own tooltip.
        .help(stateWords(now: now, scheduled: scheduled).joined(separator: ". "))
        // The hover buttons sit over the row, not inside its button: Wake now level with the second line's first words, star
        // and archive centred on the first line where the time was. Under inverted selection, flip overlay ink so buttons stay legible.
        .overlay(alignment: .topTrailing) {
            Group {
                if wakes {
                    TextButton(title: Verb.wakeNow, tone: .accent, help: "Back in your inbox now") { Task { await model.wakeNow(row.id) } }
                        // The second line starts 12 + 21 + 2 down; a 28 control centred on its first line of 18.
                        .padding(.top, Space.m + 21 + Space.hair - (Height.compact - 18) / 2)
                        .padding(.trailing, Space.m)
                } else if hovering {
                        // Star on every row. Archive where archiving applies; on mail already out of the inbox, Move to inbox. A
                        // Sent-only thread has neither.
                        HStack(spacing: 0) {
                            if state.offersHandled {
                                IconButton(icon: "text.badge.checkmark", label: Verb.markHandled, help: Verb.help(Verb.markHandled, key: "H")) {
                                    model.markHandled(row.id)
                                }
                            }
                            IconButton(icon: row.thread.isStarred ? "star.fill" : "star", label: row.thread.isStarred ? Verb.removeStar : Verb.star,
                                       help: Verb.help(row.thread.isStarred ? Verb.removeStar : Verb.star, key: "S"),
                                       on: row.thread.isStarred, onColour: open && ink.style.selection == .inverted ? overlayInk.primary : ink.amber) { Task { await model.toggleStar(row.id) } }
                            if !state.isArchived {
                                IconButton(icon: "archivebox", label: Verb.archive, help: Verb.help(Verb.archive, key: "E")) { Task { await model.archive(row.id) } }
                            } else if state.movesToInbox {
                                IconButton(icon: "tray.and.arrow.down", label: Verb.moveToInbox, help: Verb.moveToInbox) { Task { await model.unarchive(row.id) } }
                            }
                        }
                        // The first line is 21 tall from 12 down; the 28 buttons centred on it.
                        .padding(.top, Space.m + (21 - Height.compact) / 2)
                        .padding(.trailing, Space.m - (Height.compact - IconSize.control) / 2)
                        .transition(Moves.view(reduce: reduceMotion))
                }
            }
            .environment(\.ink, overlayInk)
        }
        .anchorPreference(key: SnoozeAnchorKey.self, value: .bounds) { state.hasSnoozeMenu ? [row.id: $0] : [:] }
        .overlay(alignment: .bottomLeading) {
            if hasActions {
                Group {
                    if style == .owed { OwedActions(model: model, key: row.id) } else { NoReplyActions(model: model, key: row.id) }
                }
                    .padding(.leading, Edge.text - Edge.box)
                    .padding(.bottom, Space.m - Space.xs)
                    .environment(\.ink, overlayInk)
            }
        }
        .anchorPreference(key: FollowUpAnchorKey.self, value: .bounds) { state.hasFollowUpMenu ? [row.id: $0] : [:] }
        .anchorPreference(key: LabelPickerAnchorKey.self, value: .bounds) { state.hasLabelPicker ? [row.id: $0] : [:] }
        .zIndex(state.hasSnoozeMenu || state.hasFollowUpMenu || state.hasLabelPicker ? 1 : 0)
        .onHover { hovering = $0 }
        .animation(Moves.hover, value: hovering)
        .contextMenu {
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
            if state.canToggleHandled {
                Button(row.isHandled ? Verb.markNotHandled : Verb.markHandled) { model.toggleHandled(row.id) }
            }
            if style == .owed, !state.canToggleHandled { Button("No reply needed") { Task { await model.noReplyNeeded(row.id) } } }
            if style == .noReply {
                Button("Nudge") { model.nudge(row.id) }
                Button("Done waiting") { Task { await model.doneWaiting(row.id) } }
            } else if state.canRemind {
                Menu("Remind me if no reply") {
                    ForEach(FollowingUp.choices, id: \.days) { choice in
                        Button("In \(choice.label)") { Task { await model.remindIfNoReply(days: choice.days, row.id) } }
                    }
                }
            }
            if snooze?.woke == false {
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
            if let url = row.thread.webURL {
                Button(row.account.kind == .gmail ? "Open in Gmail" : "Open in Outlook") { model.openURL(url) }
            }
            if row.senderRule != nil {
                Button(row.senderRule == .show ? "Stop always showing \(row.senderName)" : "Stop always folding \(row.senderName)") {
                    Task { await model.setSenderRule(nil, for: row.id) }
                }
            } else if row.thread.isBulk {
                Button("Always show mail from \(row.senderName)") { Task { await model.setSenderRule(.show, for: row.id) } }
            } else {
                Button("Always fold mail from \(row.senderName)") { Task { await model.setSenderRule(.fold, for: row.id) } }
            }
            Button("Copy address") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(sender.email, forType: .string)
            }
        }
        .id(row.id)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken(now: now, timeText: timeText, snooze: snooze, scheduled: scheduled, dueLabel: dueLabel))
        .accessibilityAddTraits(open ? [.isButton, .isSelected] : .isButton)
        .accessibilityActions {
            if wakes {
                Button(Verb.wakeNow) { Task { await model.wakeNow(row.id) } }
            }
            if style == .noReply {
                Button("Nudge") { model.nudge(row.id) }
                Button("Done waiting") { Task { await model.doneWaiting(row.id) } }
            }
            if style == .owed {
                Button(Verb.reply) { model.reply(to: row.id) }
                Button("No reply needed") { Task { await model.noReplyNeeded(row.id) } }
            }
            if state.offersHandled {
                Button(Verb.markHandled) { model.markHandled(row.id) }
            }
            if !state.isArchived {
                Button(Verb.archive) { Task { await model.archive(row.id) } }
            } else if state.movesToInbox {
                Button(Verb.moveToInbox) { Task { await model.unarchive(row.id) } }
            }
            Button(row.thread.isStarred ? Verb.removeStar : Verb.star) { Task { await model.toggleStar(row.id) } }
        }
    }

    /// Ink for controls overlaid on this row: matches inverted/openBlock rows so hover and follow-up actions stay readable.
    private var overlayInk: MailInk {
        guard state.isOpen, ink.style.selection == .inverted else { return ink }
        if let block = ink.style.openBlock {
            var copy = ink
            copy.primary = block.words
            copy.secondary = block.words.opacity(block.notes)
            copy.accentText = block.words
            copy.hover = block.words.opacity(0.14)
            return copy
        }
        return ink.inverted
    }

    /// Who the row is from, or in Sent who it went to.
    private var name: String {
        guard state.isSentFilter || (row.thread.messages.allSatisfy(\.isFromMe) && !row.thread.messages.isEmpty) else { return row.senderName }
        let to = row.thread.messages.last?.to.first
        return to.map { "To \($0.displayName)" } ?? row.senderName
    }

    /// Claude's one-sentence ask when there is one, else the subject.
    private var title: String { brief?.ask ?? row.thread.subject }

    /// One state mark beside the time: a small quiet glyph. Its words are the row's tooltip, `stateWords`, and VoiceOver reads
    /// them in `spoken`.
    private func mark(_ icon: String) -> some View {
        Image(systemName: icon).icon(IconSize.inline).foregroundStyle(ink.secondary)
            .accessibilityHidden(true)
    }

    /// What the marks beside the time say, in their order, for the row's tooltip.
    private func stateWords(now: Date, scheduled: ScheduledEmail?) -> [String] {
        var words: [String] = []
        if state.hasKeptDraft { words.append("Your draft is kept") } else if state.hasPredraft { words.append("Reply drafted") }
        if let scheduled { words.append(SendLaterTimes.replySends(scheduled.sendAt, now: now)) }
        if replied { words.append("Replied") }
        if let link = row.link { words.append(link.done ? "Done in \(state.todoName)" : "In \(state.todoName)") }
        return words
    }

    /// The second line: the snooze or due words when there are any, then Claude's ask or the subject. Drafted, replied and
    /// task states are marks on the first line.
    private func note(now: Date, snooze: Snooze?, dueLabel: DeadlineLabel?) -> Text {
        var text = Text("")
        if let snooze {
            // Semibold, not accent: accent is only for what can be clicked.
            let prefix = Text(snooze.woke ? "Back from snooze. " : "Wakes \(SnoozeTimes.words(snooze.until, now: now)). ")
                .fontWeight(.semibold)
            text = Text("\(text)\(prefix)")
        }
        if style == .noReply, let followUp = row.followUp {
            // What he wrote about, not the old ask he has already answered.
            let lead = Text(FollowingUp.lead(followUp, now: now)).fontWeight(.semibold)
            return Text("\(text)\(lead)\(Text(row.thread.subject))")
        }
        if state.isSentFilter || row.thread.messages.allSatisfy(\.isFromMe) {
            return Text("\(text)You wrote. \(row.thread.subject)")
        }
        if let label = dueLabel {
            let due = Text("Due \(label.short). ").foregroundStyle(ink.tone(label.tone)).fontWeight(label.tone == .plain ? .regular : .semibold)
            text = Text("\(text)\(due)")
        }
        return Text("\(text)\(Text(title))")
    }

    private func spoken(now: Date, timeText: String, snooze: Snooze?, scheduled: ScheduledEmail?, dueLabel: DeadlineLabel?) -> String {
        // Who first, then what they want, then the rest.
        var parts: [String] = []
        if row.thread.isUnread { parts.append("Unread") }
        if row.thread.isStarred { parts.append("Starred") }
        if let snooze { parts.append(snooze.woke ? "Back from snooze" : "Snoozed until \(SnoozeTimes.words(snooze.until, now: now))") }
        if style == .noReply, let followUp = row.followUp { parts.append(FollowingUp.words(followUp, now: now)) }
        if state.hasKeptDraft { parts.append("Draft kept") } else if state.hasPredraft { parts.append("Reply drafted") }
        if let scheduled { parts.append(SendLaterTimes.replySends(scheduled.sendAt, now: now)) }
        parts.append(name)
        switch style {
        case .need, .fyi, .owed: parts.append(title)
        case .noReply: parts.append(row.thread.subject)
        case .unread: parts.append(replied ? row.thread.subject : "Not sorted yet. \(row.thread.subject)")
        case .bulk: parts.append(row.thread.subject)
        }
        if let label = dueLabel { parts.append(label.spoken) }
        if asks || style == .fyi { parts.append("Subject: \(row.thread.subject)") }
        parts.append(row.account.accountWords)
        if replied { parts.append("replied") }
        if let link = row.link { parts.append(link.done ? "task done in \(state.todoName)" : "task in \(state.todoName)") }
        if row.thread.hasAttachments { parts.append("has attachments") }
        if !state.userLabels.isEmpty { parts.append("labels: \(state.userLabels.map(\.name).joined(separator: ", "))") }
        parts.append(timeText)
        return parts.joined(separator: ", ")
    }
}

/// The quiet line of filters under the date: text tabs, the chosen one in black with a short accent rule under it. Short of room,
/// Snoozed, Sent and Archived fold into More, which names the chosen one when it is one of them. With two or more accounts, the
/// line ends in a menu that narrows the list to one account ("All accounts", then each label with its dot).
struct FilterLine: View {
    @Bindable var model: AppModel
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot

    var body: some View {
        // Each width tried in turn, the account menu (two or more accounts) always whole at the end of the line.
        ViewThatFits(in: .horizontal) {
            line(spacing: 0) { ForEach(AppModel.ListFilter.allCases, id: \.self) { tab($0) } }
            line(spacing: 0) {
                ForEach([AppModel.ListFilter.all, .left, .unread, .important, .starred], id: \.self) { tab($0) }
                more(AppModel.ListFilter.more)
            }
            // Narrower still: a little less air between them, so Important and Starred both stay in reach.
            line(spacing: -Space.xs) {
                ForEach([AppModel.ListFilter.all, .left, .unread, .important, .starred], id: \.self) { tab($0) }
                more(AppModel.ListFilter.more)
            }
            // With the account menu in a narrow column: Important and Starred fold into More too.
            line(spacing: -Space.xs) {
                ForEach([AppModel.ListFilter.all, .left, .unread], id: \.self) { tab($0) }
                more([.important, .starred] + AppModel.ListFilter.more)
            }
            line(spacing: -Space.xs) {
                ForEach([AppModel.ListFilter.all, .left], id: \.self) { tab($0) }
                more([.unread, .important, .starred] + AppModel.ListFilter.more)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Show")
    }

    private func line<Tabs: View>(spacing: CGFloat, @ViewBuilder _ tabs: () -> Tabs) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.m) {
            TabRow(spacing: spacing) { tabs() }
            if model.offersAccountFilter {
                Spacer(minLength: 0)
                accountMenu
            }
        }
        .fixedSize(horizontal: !model.offersAccountFilter, vertical: false)
    }

    /// Which account the list shows: "All accounts", or one by its label and dot. Only with two or more accounts.
    private var accountMenu: some View {
        let picked = model.accounts.first { $0.id == model.shownAccountFilter }
        return MenuWord(title: picked?.label ?? "All accounts", dot: picked.map(ink.accountDot), label: "Account") {
            Button { model.accountFilter = nil } label: {
                if picked == nil { Label("All accounts", systemImage: "checkmark") } else { Text("All accounts") }
            }
            Divider()
            ForEach(model.accounts) { account in
                Button { model.accountFilter = account.id } label: {
                    if picked?.id == account.id { Label(account.label, systemImage: "checkmark") } else { Text(account.label) }
                }
            }
        }
        .fixedSize()
        .help("Show mail from one account")
    }

    /// A background refresh of the list on show: its old rows stay, and a dot sits beside its tab.
    private var refreshingList: Bool { model.filter.list.map(model.isRefreshing) ?? (model.filter == .left && model.leftLooking && model.leftCheck != nil) }

    private func tab(_ filter: AppModel.ListFilter) -> some View {
        Tab(title: filter.rawValue, on: model.filter == filter, help: filter == .all ? "Your inbox" : filter == .left ? "Who's waiting on you, who hasn't replied, and drafts never sent" : "Show \(filter.rawValue.lowercased())",
            busy: model.filter == filter && refreshingList) {
            model.filter = filter
        }
    }

    private func more(_ folded: [AppModel.ListFilter]) -> some View {
        let chosen = folded.contains(model.filter) ? model.filter : nil
        return TabMenu(title: chosen?.rawValue ?? "More", on: chosen != nil,
                       label: chosen.map { "More, showing \($0.rawValue.lowercased())" } ?? "More filters", busy: chosen != nil && refreshingList) {
            ForEach(folded, id: \.self) { filter in
                Button { model.filter = filter } label: {
                    if model.filter == filter { Label(filter.rawValue, systemImage: "checkmark") } else { Text(filter.rawValue) }
                }
            }
        }
    }
}

/// Directly under the search field, the first group: a line saying all of Gmail is being looked through (or offering to), then what
/// that search found under "From all mail" ("From all starred mail" inside a filter), leaving out rows already shown below. The
/// first hits show at once and the rest follow underneath them.
struct AllMailResults: View {
    @Bindable var model: AppModel
    @Environment(\.ink) private var ink

    var body: some View {
        let query = model.listQuery.trimmingCharacters(in: .whitespaces)
        let edge = Edge.text - Edge.box
        switch model.allMailState {
        case .idle:
            HStack(spacing: 0) {
                Image(systemName: "magnifyingglass").icon(IconSize.inline, .semibold).foregroundStyle(ink.secondary)
                    .frame(width: edge)
                    .accessibilityHidden(true)
                TextButton(title: "Search all mail for “\(query)”", tone: .accent, cuts: true, help: "Look through all of Gmail, not just the inbox, Return") {
                    model.searchAllMail()
                }
                Spacer(minLength: Space.s)
                KeyCap(text: "Return").accessibilityHidden(true)
            }
            .padding(.trailing, Space.m)
            .padding(.top, Space.s)
        case .looking:
            EmptyState(title: "Looking through all mail", busy: true)
                .padding(.leading, edge)
                .padding(.top, Space.s)
            results
        case .failed(let why):
            EmptyState(title: why, action: EmptyState.Action(title: Verb.tryAgain) { model.searchAllMail() })
                .padding(.leading, edge)
                .padding(.trailing, Space.m)
                .padding(.top, Space.s)
            // What this Mac keeps was found before a mailbox failed: it stays, under the line saying what couldn't be searched.
            results
        case .done:
            if model.navigable.isEmpty {
                EmptyState(title: "No email matches “\(query)”.")
                    .padding(.leading, edge)
                    .padding(.trailing, Space.m)
                    .padding(.top, Space.s)
            } else {
                results
            }
        }
    }

    @ViewBuilder private var results: some View {
        let found = model.allMailResults
        if !found.isEmpty {
            SectionHeader(title: model.allMailHeading, count: found.count).padding(.leading, Edge.text - Edge.box)
            ForEach(found) { row in InboxRowView(model: model, row: row, style: .fyi, state: InboxRowState.make(model: model, row: row)) }
        }
    }
}

/// The folded group: a group heading like the others, with a chevron in the margin where a row's unread dot would be, and
/// Archive all as its doing word.
struct BulkToggle: View {
    @Bindable var model: AppModel
    var count: Int

    var body: some View {
        SectionHeader(title: "Receipts and newsletters", count: count, fold: .init(open: model.bulkShown) { model.toggleBulk() }) {
            // Archive all sits on the heading it clears. It has Undo, so it needs no "are you sure".
            TextButton(title: Verb.archiveAll, tone: .accent,
                       help: "Archive every receipt and newsletter shown here. Nothing is deleted, and you can undo.") { Task { await model.archiveAllBulk() } }
                .accessibilityLabel("Archive all \(count) receipts and newsletters")
        }
        .padding(.leading, Edge.text - Edge.box)
        .padding(.trailing, Space.m)
    }
}
