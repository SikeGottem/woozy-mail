// Mail as Unfold draws it: one list of full-width lines, big for what needs you and small for what is just for reading, where the open email unfolds in its own place and every other line stays put.
import AppKit
import SwiftUI
import WoozyMailCore

struct UnfoldMail: View {
    @Bindable var model: AppModel
    @Environment(\.ink) private var ink
    @Environment(\.unfold) private var columns
    @Environment(\.isSnapshot) private var isSnapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var searchFocused: Bool
    @State private var searchShown = false
    @State private var places = LinePlaces()
    /// Where VoiceOver goes: an email's headline when it opens, its line when it closes.
    @AccessibilityFocusState private var spokenLine: String?

    private var searchOpen: Bool { isSnapshot ? !model.listQuery.isEmpty : (searchShown || searchFocused || !model.listQuery.isEmpty) }

    var body: some View {
        Group {
            if model.compose.isOpen { compose } else { list }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(SheetFill().ignoresSafeArea())
        .overlay(alignment: .bottomLeading) { LinkStatusLine() }
        .overlay { LinkWarningCard() }
        .onChange(of: model.openKey) { _, _ in LinkStatus.shared.reset() }
        .modifier(UnfoldMenus(model: model))
        .sendLaterMenu(model: model)
        // Quick Look, opened only by a click on a file.
        .quickLookPreview($model.previewURL)
        .onChange(of: model.searchFocusTick) { _, _ in openSearch() }
        .onChange(of: model.searchLeaveTick) { _, _ in searchFocused = false; searchShown = false }
        .onChange(of: searchFocused) { _, focused in if !focused && model.listQuery.isEmpty { searchShown = false } }
        // The window must not open with the caret in a field, or J, K and E would type into it.
        .onAppear { if !isSnapshot { DispatchQueue.main.async { searchFocused = false; NSApp.keyWindow?.makeFirstResponder(nil) } } }
    }

    /// A new email takes the window, in the open band's tint, on the same middle column as everything else.
    private var compose: some View {
        let gutter = columns.stacked ? columns.leading : Edge.gutter
        return ComposeView(model: model, compact: columns.stacked, gutter: gutter)
            .frame(maxWidth: ReadingPane.column + gutter * 2, alignment: .leading)
            .padding(.leading, columns.stacked ? 0 : columns.middle - gutter)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(OpenBand())
    }

    @ViewBuilder private var list: some View {
        if isSnapshot {
            lines.frame(maxHeight: .infinity, alignment: .top).clipped()
            if columns.stacked, let row = model.openRow { StackedActions(model: model, row: row) }
        } else {
            ScrollViewReader { proxy in
                ScrollView(.vertical) { lines.coordinateSpace(.named(LinePlaces.space)) }
                    .onScrollGeometryChange(for: ScrollPlace.self) { ScrollPlace(offset: $0.contentOffset.y + $0.contentInsets.top, height: $0.containerSize.height) } action: { _, now in
                        places.scroll = now
                    }
                    .onScrollPhaseChange { _, phase in if phase == .tracking || phase == .interacting { places.opened = nil; places.settling = nil } }
                    .onChange(of: openPlace) { was, now in
                        if was.key != now.key {
                            hold(now.key ?? was.key, opened: now.key != nil, swapped: was.key != nil && now.key != nil, proxy)
                            spokenLine = now.key ?? was.key
                        } else if let key = now.key {
                            // Mail came in above it, or a reply moved it up the list: what is being read stays where it is.
                            keep(key, proxy)
                        }
                    }
                    .onChange(of: model.selectedKey) { _, key in
                        guard let key, model.openKey == nil, model.cursorShown else { return }
                        withAnimation(Moves.spring(reduce: reduceMotion, 0.2)) { proxy.scrollTo(key) }
                    }
                    .onChange(of: model.pane) { _, pane in
                        places.opened = nil
                        // The draft opens under the email; bring it into view if it is below the window.
                        guard pane == .draft else {
                            // The draft closed: an email that fits the window again goes back to its place, headline first.
                            if pane == .none, let key = model.openKey { hold(key, opened: true, proxy) }
                            return
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                            withAnimation(Unfold.motion(reduce: reduceMotion)) { proxy.scrollTo(UnfoldReply.anchor) }
                        }
                    }
                    .onAppear {
                        guard let key = model.openKey ?? model.selectedKey else { return }
                        DispatchQueue.main.async { proxy.scrollTo(key, anchor: model.openKey == nil ? .center : .top) }
                    }
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        if columns.stacked, let row = model.openRow { StackedActions(model: model, row: row) }
                    }
            }
        }
    }

    /// Keeps the line that was clicked where it is on screen while another closes above it, then moves only as far as the opened
    /// email needs to fit.
    private func hold(_ key: String?, opened: Bool, swapped: Bool = false, _ proxy: ScrollViewProxy) {
        guard let key else { return }
        let motion = swapped ? nil : Unfold.motion(reduce: reduceMotion)
        let height = max(places.scroll.height, 1)
        // A line past the edge has no place yet: it opens at the top.
        let was = places.lines[key].map { min(max($0.minY - places.scroll.offset, 0), max(height - Unfold.header, 0)) } ?? 0
        func fitted(_ tall: CGFloat) -> CGFloat { opened ? min(was, max(height - tall, 0)) : was }
        DispatchQueue.main.async {
            let y = fitted(places.lines[key]?.height ?? 0)
            guard let motion else { return put(key, at: y, proxy) }
            places.settling = nil
            places.rest = nil
            withAnimation(motion) { places.lines[key] == nil ? proxy.scrollTo(key, anchor: .top) : proxy.scrollTo(Self.top(key), anchor: UnitPoint(x: 0, y: y / height)) }
        }
        guard opened else { places.opened = nil; return }
        // A designed email's height comes a moment later: it is fitted again then, unless the list was scrolled first.
        places.opened = LinePlaces.Opened(key: key, at: .now) { tall in put(key, at: fitted(tall), proxy) }
    }

    /// Keeps the open email where it is on screen while lines above it come and go.
    private func keep(_ key: String, _ proxy: ScrollViewProxy) {
        guard let frame = places.lines[key] else { return }
        let y = frame.minY - places.scroll.offset
        DispatchQueue.main.async { put(key, at: y, proxy) }
    }

    /// Puts a line `y` below the top of the window, at once.
    private func put(_ key: String, at y: CGFloat, _ proxy: ScrollViewProxy) {
        jump(key, to: y, proxy)
        places.settling = y
        places.rest = nil
        settle(key, at: y, proxy)
    }

    private func jump(_ key: String, to y: CGFloat, _ proxy: ScrollViewProxy) {
        var still = Transaction()
        still.disablesAnimations = true
        let seen = places.scroll.offset..<(places.scroll.offset + max(places.scroll.height, 1))
        let drawn = places.lines[key].map { $0.maxY > seen.lowerBound && $0.minY < seen.upperBound } ?? false
        withTransaction(still) {
            // The mark at a line's top is only there once the line is drawn; until then the line itself is gone to.
            if drawn { proxy.scrollTo(Self.top(key), anchor: UnitPoint(x: 0, y: y / max(places.scroll.height, 1))) } else { proxy.scrollTo(key, anchor: .top) }
        }
    }

    /// The lines out of sight are only guessed at until they are drawn, so a jump past them can land short, and can be moved again
    /// as they are. It is looked at over the next few frames and put right.
    private func settle(_ key: String, at y: CGFloat, _ proxy: ScrollViewProxy) {
        for wait in [0, 16, 33, 66, 120] {
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(wait)) {
                guard model.openKey == key, places.settling == y, places.rest == nil else { return }
                if let frame = places.lines[key], abs(frame.minY - places.scroll.offset - y) < 1 {
                    if wait == 120 { places.rest = places.scroll.offset }
                    return
                }
                jump(key, to: y, proxy)
            }
        }
    }

    private struct OpenPlace: Equatable {
        var key: String?
        var index: Int?
    }

    private var openPlace: OpenPlace {
        guard let key = model.openKey else { return OpenPlace() }
        return OpenPlace(key: key, index: model.navigable.firstIndex { $0.id == key })
    }

    static func top(_ key: String) -> String { "top of \(key)" }

    // MARK: Lines

    @ViewBuilder private var lines: some View {
        if isSnapshot { VStack(spacing: 0) { allLines } } else {
            LazyVStack(spacing: 0) { allLines }
                // Going from one open email to the next swaps at once: fading would lay both out, one over the other.
                .animation(Unfold.motion(reduce: reduceMotion), value: model.openKey == nil)
                .animation(Unfold.motion(reduce: reduceMotion), value: model.pane)
                // With an email open, lines above it come and go without moving it, so there is nothing to follow.
                .animation(model.openKey == nil ? Moves.spring(reduce: reduceMotion) : nil, value: model.navigable.map(\.id))
        }
    }

    @ViewBuilder private var allLines: some View {
        let groups = model.groups
        let left = model.showsLeft
        // "Anything left?" says so in its own first line, but for a search that finds nothing.
        let nothing = groups.navigable(bulkOpen: true).isEmpty && model.filter != .scheduled && !(left && (!model.searching || !model.leftDrafts.isEmpty))
        trouble
        if searchOpen { search }
        if model.isFirstSync || model.needsAccount {
            start
        } else {
            if model.searching, model.filter != .scheduled { AllMailLines(model: model, spoken: $spokenLine, places: places) }
            if model.filter == .scheduled {
                PlainLine(tall: true) { ScheduledList(model: model).padding(.leading, -(Edge.text - Edge.box)) }
            }
            if nothing, !(model.searching && model.allMailState != .idle) { empty }
            if left, !model.searching { LeftHeadLine(model: model) }
            ForEach(sorted(groups)) { line($0.row, $0.style) }
            if left { LeftDraftLines(model: model) }
            if !groups.bulk.isEmpty {
                BulkLine(model: model, count: groups.bulk.count)
                if model.bulkShown { ForEach(groups.bulk) { row in line(row, .bulk) } }
            }
            if let list = model.filter.list, model.isLoadingMore(list) { PlainLine { EmptyState(title: "Loading more", busy: true) } }
            if model.filter == .snoozed, !nothing { note("Snoozed mail is hidden on this Mac only. Gmail still shows it in the inbox.") }
            if model.filter == .archived {
                PlainLine { TextButton(title: "Open All Mail in Gmail", tone: .accent, leaves: true) { model.openURL(URL(string: "https://mail.google.com/mail/#all")!) } }
            }
            UnfoldFooter(model: model)
        }
    }

    private struct Line: Identifiable {
        var row: InboxRow
        var style: InboxRowView.Style
        var id: String { row.id }
    }

    /// Every line but the folded ones, top to bottom. One list, so an email that changes group is drawn as its new kind: from a
    /// list each, the stack goes on showing the line as it was.
    private func sorted(_ groups: InboxGroups) -> [Line] {
        // One that is open but not among these: from Find, or just answered or handled in a narrower list.
        let away = openElsewhere(groups).map { [Line(row: $0, style: .fyi)] } ?? []
        let kinds: [([InboxRow], InboxRowView.Style)] = [(groups.owed, .owed), (groups.silent, .noReply), (groups.noReply, .noReply),
                                                        (groups.need, .need), (groups.unread, .unread), (groups.fyi, .fyi)]
        return away + kinds.flatMap { rows, style in rows.map { Line(row: $0, style: style) } }
    }

    private func openElsewhere(_ groups: InboxGroups) -> InboxRow? {
        guard let row = model.openRow else { return nil }
        let listed = groups.navigable(bulkOpen: model.bulkShown) + (model.searching ? model.allMailResults : [])
        return listed.contains { $0.id == row.id } ? nil : row
    }

    private func line(_ row: InboxRow, _ style: InboxRowView.Style) -> some View {
        UnfoldBand(model: model, row: row, style: style, state: InboxRowState.make(model: model, row: row), spoken: $spokenLine, places: places)
            .id(row.id)
    }

    private func note(_ words: String) -> some View {
        PlainLine { Text(words).type(.note).foregroundStyle(ink.secondary).fixedSize(horizontal: false, vertical: true) }
    }

    /// Trouble, said once above the lines.
    @ViewBuilder private var trouble: some View {
        let items = model.status.filter { $0.tone != .live }
        let listTrouble = model.filter.list.flatMap { list in model.labelBanner(list).map { (list, $0) } }
        if !items.isEmpty || listTrouble != nil || model.refreshTimedOut {
            VStack(alignment: .leading, spacing: Space.s) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in StatusBanner(model: model, item: item) }
                if model.refreshTimedOut {
                    Banner(tone: .red, text: "Couldn't check for mail", actionTitle: Verb.tryAgain, action: { Task { await model.refresh() } }, inMargin: true)
                }
                if let (list, words) = listTrouble {
                    Banner(tone: .red, text: words, actionTitle: Verb.tryAgain, action: { Task { await model.loadLabel(list, force: true) } }, inMargin: true)
                }
            }
            .padding(.leading, columns.leading)
            .padding(.trailing, columns.trailing)
            .padding(.vertical, Space.m)
            .overlay(alignment: .bottom) { BandRule() }
        }
    }

    // MARK: Search

    /// Searching is a line like the rest: what is being looked for, in the headline's face, with the way out at its end.
    private var search: some View {
        UnfoldLineFrame(height: Unfold.need) {
            Text("Find").font(ink.words(15, .semibold)).foregroundStyle(ink.primary)
        } middle: {
            Group {
                if isSnapshot {
                    Text(model.listQuery).font(ink.headline(columns.line, .medium)).foregroundStyle(ink.primary)
                } else {
                    TextField(text: $model.listQuery, prompt: Text(searchPrompt).foregroundStyle(ink.secondary)) { Text("Search") }
                        .textFieldStyle(.plain)
                        .font(ink.headline(columns.line, .medium))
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
            }
        } trailing: {
            TextButton(title: Verb.close, help: "Close the search, Esc") { model.clearSearch(); searchFocused = false; searchShown = false }
        }
        .overlay(alignment: .bottom) { BandRule() }
    }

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

    // MARK: Nothing to show

    /// Before the first sync, or with no account.
    private var start: some View {
        PlainLine(tall: true) {
            VStack(alignment: .leading, spacing: Space.l) {
                HStack(spacing: Space.m) {
                    Text(model.isFirstSync && !model.needsAccount ? "Getting your mail" : model.paneHeadline)
                        .font(ink.headline(columns.open, .semibold)).foregroundStyle(ink.primary)
                        .accessibilityAddTraits(.isHeader)
                    if model.isFirstSync, !model.needsAccount { ProgressDot() }
                }
                if model.needsAccount { ConnectCard(model: model).frame(maxWidth: Unfold.words, alignment: .leading) }
            }
            .padding(.vertical, Space.l)
        }
    }

    private var empty: some View {
        let list = model.filter.list
        let loadingLabel = model.selectedLabelKey.map { model.userLabelLoading.contains($0) } ?? false
        let busy = loadingLabel || (list.map(model.isGetting) ?? false)
        return PlainLine(tall: true) {
            HStack(spacing: Space.m) {
                Text(model.emptyListWords).font(ink.headline(columns.line, .medium)).foregroundStyle(ink.primary)
                    .fixedSize(horizontal: false, vertical: true)
                if busy { ProgressDot() }
                if !model.searching, let list, case .failed = model.labelState(list) {
                    TextButton(title: Verb.tryAgain, tone: .accent) { Task { await model.loadLabel(list, force: true) } }
                }
            }
        }
    }
}

/// Where each line sits in the list and how far the list is scrolled. A plain class: writing to it never draws anything again.
@MainActor
final class LinePlaces {
    static let space = "unfold lines"
    var lines: [String: CGRect] = [:]
    var scroll = ScrollPlace(offset: 0, height: 0)
    var opened: Opened?
    /// How far down the open email is being put, until the list is scrolled by hand.
    var settling: CGFloat?
    /// Where the list came to rest after that.
    var rest: CGFloat?

    /// The email that just opened, and how to fit it again once its height is known.
    struct Opened {
        var key: String
        var at: ContinuousClock.Instant
        var fit: (CGFloat) -> Void
    }

    func place(_ key: String, _ frame: CGRect) {
        let grew = abs((lines[key]?.height ?? 0) - frame.height) > 1
        // Scrolled away from where it was put: whoever is reading it has it where they want it.
        let moved = rest.map { abs(scroll.offset - $0) > 2 } ?? false
        lines[key] = frame
        guard grew, let opened, opened.key == key else { return }
        guard !moved, opened.at.duration(to: .now) < .seconds(2) else { self.opened = nil; return }
        DispatchQueue.main.async { if self.opened?.key == key { opened.fit(frame.height) } }
    }
}

struct ScrollPlace: Equatable {
    var offset: CGFloat
    var height: CGFloat
}

extension AppModel {
    func isGetting(_ list: LabelList) -> Bool {
        switch labelState(list) {
        case .looking, .idle: true
        default: false
        }
    }

    /// What an empty list says. A list still on its way says so before anything else.
    var emptyListWords: String {
        if let label = selectedLabel {
            if userLabelLoading.contains(label.key) { return "Getting \(label.name)" }
            return searching ? "Nothing in \(label.name) matches “\(listQuery)”" : "Nothing labelled “\(label.name)”"
        }
        if let list = filter.list, isGetting(list) { return list == .important ? "Getting what Gmail marks important" : "Getting \(list.mailWords)" }
        if searching {
            return "Nothing \(filter == .all || filter == .unread ? "in your inbox" : filter == .left ? "left" : filter.rawValue.lowercased()) matches “\(listQuery)”"
        }
        if let list = filter.list, case .failed(let why) = labelState(list) { return why }
        switch filter {
        case .all: return headlineText
        case .left: return "Nothing left"
        case .unread: return "Nothing unread"
        case .starred: return "Nothing starred"
        case .important: return "Nothing is marked important in Gmail"
        case .snoozed: return "Nothing snoozed"
        case .scheduled: return "Nothing scheduled"
        case .sent: return "Nothing sent in the last 60 days"
        case .archived: return "Nothing archived"
        }
    }
}

// MARK: - Plain lines

/// The three columns of a line, or one column when stacked.
struct UnfoldLineFrame<Leading: View, Middle: View, Trailing: View>: View {
    var height: CGFloat
    @ViewBuilder var leading: Leading
    @ViewBuilder var middle: Middle
    @ViewBuilder var trailing: Trailing
    @Environment(\.unfold) private var columns

    var body: some View {
        if columns.stacked {
            VStack(alignment: .leading, spacing: Space.xs) {
                HStack(spacing: Space.m) {
                    leading.frame(maxWidth: .infinity, alignment: .leading)
                    trailing.fixedSize()
                }
                middle.frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.leading, columns.leading).padding(.trailing, columns.trailing)
            .padding(.vertical, Space.m)
        } else {
            HStack(spacing: columns.gap) {
                leading.frame(width: columns.left, alignment: .leading)
                middle.frame(maxWidth: .infinity, alignment: .leading)
                trailing.frame(width: columns.right, alignment: .trailing)
            }
            .padding(.leading, columns.leading).padding(.trailing, columns.trailing)
            .frame(minHeight: height)
        }
    }
}

/// A line that only says something, in the middle column.
struct PlainLine<Content: View>: View {
    var tall = false
    @ViewBuilder var content: Content
    @Environment(\.unfold) private var columns

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, columns.middle).padding(.trailing, columns.trailing)
            .padding(.vertical, Space.s)
            .frame(minHeight: tall ? Unfold.need : Unfold.read)
    }
}

/// "14 more, Receipts and newsletters", which opens in place, with Archive all at its end.
private struct BulkLine: View {
    @Bindable var model: AppModel
    var count: Int
    @Environment(\.ink) private var ink
    @State private var hovering = false

    var body: some View {
        Button { model.toggleBulk() } label: {
            UnfoldLineFrame(height: Unfold.read) {
                Text("\(count) more").font(ink.words(15)).foregroundStyle(ink.secondary).monospacedDigit()
            } middle: {
                HStack(spacing: 6) {
                    Text("Receipts and newsletters").font(ink.words(15)).foregroundStyle(ink.secondary)
                    Image(systemName: model.bulkShown ? "chevron.up" : "chevron.down").icon(10, .semibold).foregroundStyle(ink.secondary)
                }
            } trailing: { Color.clear.frame(width: 1, height: 1) }
                .background(hovering ? ink.hover : .clear)
                .overlay(alignment: .bottom) { BandRule() }
                .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle(radius: 0))
        .onHover { hovering = $0 }
        .accessibilityLabel("\(count) receipts and newsletters, \(model.bulkShown ? "open" : "folded")")
        // Over the line, not inside its button. It has Undo, so it needs no "are you sure".
        .overlay(alignment: .trailing) {
            TextButton(title: "Archive all \(count)", help: "Archive every receipt and newsletter shown here. Nothing is deleted, and you can undo.") {
                Task { await model.archiveAllBulk() }
            }
            .padding(.trailing, trailing)
        }
    }

    @Environment(\.unfold) private var columns
    private var trailing: CGFloat { columns.trailing }
}

/// What all of Gmail holds for the words being searched, above the list's own matches.
private struct AllMailLines: View {
    @Bindable var model: AppModel
    var spoken: AccessibilityFocusState<String?>.Binding
    var places: LinePlaces
    @Environment(\.ink) private var ink

    var body: some View {
        let query = model.listQuery.trimmingCharacters(in: .whitespaces)
        switch model.allMailState {
        case .idle:
            ruled { TextButton(title: "Search all mail for “\(query)”", tone: .accent, cuts: true, help: "Look through all of Gmail, not just the inbox, Return") { model.searchAllMail() } }
        case .looking:
            ruled { EmptyState(title: "Looking through all mail", busy: true) }
            results
        case .failed(let why):
            ruled { EmptyState(title: why, action: EmptyState.Action(title: Verb.tryAgain) { model.searchAllMail() }) }
            results
        case .done:
            if model.navigable.isEmpty { ruled { EmptyState(title: "No email matches “\(query)”.") } } else { results }
        }
    }

    private func ruled(@ViewBuilder _ content: () -> some View) -> some View {
        PlainLine { content() }.overlay(alignment: .bottom) { BandRule() }
    }

    @ViewBuilder private var results: some View {
        ForEach(model.allMailResults) { row in
            UnfoldBand(model: model, row: row, style: .fyi, state: InboxRowState.make(model: model, row: row), spoken: spoken, places: places).id(row.id)
        }
    }
}

/// The one quiet line under the list, when there is something to say about where the mail came from or how old it is.
private struct UnfoldFooter: View {
    @Bindable var model: AppModel
    @Environment(\.ink) private var ink

    var body: some View {
        let sample = model.service is SampleMailService
        let live = model.status.filter { $0.tone == .live && !$0.routine }.map(\.text)
        let older = model.snapshot.olderNotFetched
        let words = Words.listFooter(sample: sample, live: live + (older > 0 ? ["\(older) older in the mailbox not shown"] : []),
                                     checked: model.isOffline ? nil : model.snapshot.lastSync, now: model.calendar.now)
        if sample || !live.isEmpty || words.late || older > 0 {
            PlainLine {
                Text([words.lead, words.checked ?? ""].filter { !$0.isEmpty }.joined(separator: ", "))
                    .type(.note).foregroundStyle(words.late ? ink.amber : ink.secondary)
            }
        }
    }
}

// MARK: - Menus

/// The snooze, remind me and label menus, hung from the line or the action that opened them.
private struct UnfoldMenus: ViewModifier {
    @Bindable var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.unfold) private var columns

    func body(content: Content) -> some View {
        content
            .overlayPreferenceValue(SnoozeAnchorKey.self) { anchors in
                host(model.snoozeMenuKey, anchors, width: SnoozeMenu.width, height: 290, row: 2) { model.snoozeMenuKey = nil } menu: { SnoozeMenu(model: model, key: $0) }
            }
            .overlayPreferenceValue(FollowUpAnchorKey.self) { anchors in
                host(model.followUpMenu.key, anchors, width: FollowUpMenu.width, height: 230, row: 5) { model.closeFollowUpMenu() } menu: { FollowUpMenu(model: model, key: $0) }
            }
            .overlayPreferenceValue(LabelPickerAnchorKey.self) { anchors in
                host(model.labelPickerKey, anchors, width: MailLabelPicker.width, height: 280, row: 5) { model.closeLabelPicker() } menu: { MailLabelPicker(model: model, threadKey: $0) }
            }
    }

    private func host<Menu: View>(_ key: String?, _ anchors: [String: Anchor<CGRect>], width: CGFloat, height: CGFloat, row: CGFloat,
                                  dismiss: @escaping () -> Void, @ViewBuilder menu: @escaping (String) -> Menu) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                if let key {
                    let open = key == model.openKey
                    let found = (open ? anchors["toolbar"] : anchors[key]).map { proxy[$0] }
                    let rect = placed(found, open: open, row: row, width: width, in: proxy.size)
                    FloatingMenuHost(anchor: rect, container: proxy.size, width: width, initialHeight: height, dismiss: dismiss) { menu(key) }
                }
            }
            .animation(Moves.snappy(reduce: reduceMotion), value: key)
        }
    }

    /// Beside the open email's actions, so they stay in sight, and under the right end of a closed line. The actions follow the
    /// scroll by drawing alone, so the menu goes where they are drawn: never above the open email's header.
    private func placed(_ rect: CGRect?, open: Bool, row: CGFloat, width: CGFloat, in size: CGSize) -> CGRect {
        guard let rect else { return CGRect(x: size.width - columns.trailing - width, y: Unfold.need, width: 0, height: 0) }
        // A narrow window's actions run along the bottom: the menu opens over the word that asked for it.
        if open, columns.stacked { return rect }
        guard open else { return CGRect(x: rect.maxX - columns.trailing - width + Space.m, y: rect.minY, width: 0, height: rect.height) }
        let y = min(max(rect.minY, Unfold.header + Unfold.action * row), size.height - Unfold.action)
        return CGRect(x: rect.minX - width, y: y - Space.s, width: 0, height: 0)
    }
}

extension InboxGroups {
    /// These groups with the row `key` where it was in `before`: in the same group, after the same line. A reply, or being read,
    /// must not take an email from under the person reading it. It never stays among the folded ones it has left, as "Archive all"
    /// acts on those.
    func holding(_ key: String, asIn before: InboxGroups) -> InboxGroups {
        let all: [WritableKeyPath<InboxGroups, [InboxRow]>] = [\.noReply, \.owed, \.silent, \.need, \.unread, \.fyi, \.bulk]
        func home(_ groups: InboxGroups) -> (group: WritableKeyPath<InboxGroups, [InboxRow]>, index: Int)? {
            for group in all { if let index = groups[keyPath: group].firstIndex(where: { $0.id == key }) { return (group, index) } }
            return nil
        }
        guard let was = home(before), let now = home(self), was.group != \.bulk || now.group == \.bulk else { return self }
        var out = self
        let row = out[keyPath: now.group].remove(at: now.index)
        let old = before[keyPath: was.group]
        let places = Dictionary(out[keyPath: was.group].enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        let above = old[..<was.index].reversed().lazy.compactMap { places[$0.id] }.first
        let below = old[(was.index + 1)...].lazy.compactMap { places[$0.id] }.first
        out[keyPath: was.group].insert(row, at: above.map { $0 + 1 } ?? below ?? 0)
        return out
    }
}
