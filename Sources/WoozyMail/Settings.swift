// Settings: the spacious two-pane settings shell over the window (left visual navigation sidebar with live search,
// setup-readiness pill, 8 icon-led tabs, and a Restart Setup Tour footer; right header + scrollable page or grouped
// search results), collapsing smoothly to a compact top tab strip in narrow windows, plus the classic building blocks
// (SettingsTabs, SettingsPageView, SettingsSection, SettingRow, ChoiceMenu, ResetRow) preserved for all pages.
import SwiftUI
import WoozyMailCore

/// Settings over the window. Spacious ~840×720 two-pane shell that adapts down to narrow windows (collapsing the left
/// sidebar into a top tab strip below 640 pt); in a snapshot the active page is drawn whole. Every choice is worn and kept
/// the moment it is made; only the Writing page's name and sign-offs wait for Save. Done (and Esc) closes it.
struct SettingsCard: View {
    @Bindable var model: AppModel
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var searchQuery = ""
    @FocusState private var searchFocused: Bool

    static let width: CGFloat = 840
    static let height: CGFloat = 720
    private static let sidebarWidth: CGFloat = 212
    private static let sidebarBreakpoint: CGFloat = 640
    private static let top = "settings-top"

    var body: some View {
        ZStack {
            // The window behind is still there, and out of reach until Settings closes; clicking outside closes Settings when cancellable.
            ink.sidebar.opacity(0.94).ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { model.cancelSetup() }
            if isSnapshot {
                card(width: Self.width, height: nil)
                    .frame(maxWidth: Self.width)
                    .padding(Space.l)
            } else {
                GeometryReader { proxy in
                    let availableWidth = min(Self.width, max(360, proxy.size.width - 2 * Space.l))
                    let availableHeight = max(320, min(Self.height, proxy.size.height - 2 * Space.l))
                    card(width: availableWidth, height: availableHeight)
                        .frame(width: availableWidth)
                        .padding(Space.l)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    private var page: SettingsPage { model.settingsPage }
    private var trimmedQuery: String { searchQuery.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isSearching: Bool { !trimmedQuery.isEmpty }
    private var searchResults: [SettingsSearchEntry] { SettingsSearchCatalog.search(trimmedQuery) }

    private func card(width: CGFloat, height: CGFloat?) -> some View {
        let shape = RoundedRectangle(cornerRadius: ink.radius.modal, style: .continuous)
        let showsSidebar = width >= Self.sidebarBreakpoint
        let health = SetupHealthSummary.evaluate(model: model)

        return Group {
            if showsSidebar {
                twoPaneCard(height: height, health: health)
            } else {
                compactCard(height: height, health: health)
            }
        }
        .frame(height: height)
        .background(shape.fill(ink.paper))
        .clipShape(shape)
        .blockOutline(ink, shape: shape)
        .hardShadow(ink, shape: shape)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Settings")
        .accessibilityAddTraits(.isModal)
    }

    // MARK: - Wide Two-Pane Shell (Sidebar + Content)

    private func twoPaneCard(height: CGFloat?, health: SetupHealthSummary) -> some View {
        HStack(alignment: .top, spacing: 0) {
            sidebar(height: height, health: health)
                .frame(width: Self.sidebarWidth)
                .frame(maxHeight: height == nil ? nil : .infinity, alignment: .top)
            Rectangle()
                .fill(ink.rule)
                .frame(width: ink.hairline)
                .accessibilityHidden(true)
            rightPane(height: height)
                .frame(maxWidth: .infinity, maxHeight: height == nil ? nil : .infinity, alignment: .topLeading)
        }
        .background(alignment: .leading) {
            if ink.style.cards != .ruled {
                sidebarBackdrop
                    .frame(width: Self.sidebarWidth)
                    .accessibilityHidden(true)
            }
        }
    }

    private var sidebarBackdrop: Color {
        if ink.style.outline != nil { return ink.surface }
        return ink.wash.opacity(ink.isDark ? 0.52 : 0.42)
    }

    private func sidebar(height: CGFloat?, health: SetupHealthSummary) -> some View {
        let changedTotal = totalCustomizedCount
        return VStack(alignment: .leading, spacing: 0) {
            // Header: title + setup badge only when something still needs attention
            VStack(alignment: .leading, spacing: Space.s) {
                Text("Settings")
                    .type(.title, .bold)
                    .foregroundStyle(ink.primary)
                    .accessibilityAddTraits(.isHeader)
                if !health.allCoreReady {
                    SetupHealthBanner(summary: health, compact: true) {
                        jumpToHealthAttention(health)
                    }
                }
            }
            .padding(.horizontal, Space.l)
            .padding(.top, Space.l)
            .padding(.bottom, Space.m)

            // Instant live search field
            searchField
                .padding(.horizontal, Space.m)
                .padding(.bottom, Space.m)

            // 8 visual navigation rows
            VStack(alignment: .leading, spacing: Space.hair) {
                ForEach(SettingsPage.allCases, id: \.self) { item in
                    SettingsSidebarRow(
                        page: item,
                        active: !isSearching && item == page,
                        customized: pageHasChanges(item)
                    ) {
                        selectPage(item)
                    }
                }
            }
            .padding(.horizontal, Space.s)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Settings pages")

            if height != nil {
                Spacer(minLength: Space.m)
            } else {
                Spacer(minLength: Space.xl)
            }

            // Bottom pinned footer: Restart Setup Tour + customized hint
            Rectangle()
                .fill(ink.rule)
                .frame(height: ink.hairline)
                .padding(.horizontal, Space.m)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: Space.xs) {
                RestartTourButton {
                    searchQuery = ""
                    model.restartFTUE()
                }
                Text(changedTotal == 0 ? "All defaults" : "\(changedTotal) \(changedTotal == 1 ? "choice" : "choices") customised")
                    .type(.tiny)
                    .foregroundStyle(ink.secondary)
                    .padding(.horizontal, Space.s)
            }
            .padding(.horizontal, Space.s)
            .padding(.vertical, Space.m)
        }
    }

    private func rightPane(height: CGFloat?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // Top bar: page header (or search results header) + Done button
            HStack(alignment: .center, spacing: Space.m) {
                if isSearching {
                    searchHeader
                } else {
                    SettingsPageHeader(page: page, badge: pageBadge(page))
                }
                Spacer(minLength: Space.m)
                TextButton(title: Verb.done, tone: .accent, size: .regular, help: Verb.help("Close Settings", key: "Esc")) {
                    model.cancelSetup()
                }
                .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, Space.xl)
            .padding(.vertical, Space.l)

            Rectangle()
                .fill(ink.rule)
                .frame(height: ink.hairline)
                .accessibilityHidden(true)

            scrollableBody(height: height)
        }
    }

    // MARK: - Narrow Compact Shell (< 640 pt)

    private func compactCard(height: CGFloat?, health: SetupHealthSummary) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: Space.m) {
                Text("Settings")
                    .type(.title, .bold)
                    .foregroundStyle(ink.primary)
                    .accessibilityAddTraits(.isHeader)
                if !health.allCoreReady {
                    SetupHealthBanner(summary: health, compact: true) {
                        jumpToHealthAttention(health)
                    }
                }
                Spacer(minLength: Space.s)
                TextButton(title: Verb.done, tone: .accent, size: .regular, help: Verb.help("Close Settings", key: "Esc")) {
                    model.cancelSetup()
                }
                .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, Space.l)
            .padding(.top, Space.l)

            searchField
                .padding(.horizontal, Space.l)
                .padding(.top, Space.s)

            SettingsTabs(page: page) { selectPage($0) }
                .padding(.horizontal, Space.l)
                .padding(.top, Space.xs)

            Rectangle()
                .fill(ink.rule)
                .frame(height: ink.hairline)
                .accessibilityHidden(true)

            scrollableBody(height: height)

            Rectangle()
                .fill(ink.rule)
                .frame(height: ink.hairline)
                .accessibilityHidden(true)

            HStack(spacing: Space.m) {
                RestartTourButton {
                    searchQuery = ""
                    model.restartFTUE()
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Space.m)
            .padding(.vertical, Space.s)
        }
    }

    // MARK: - Search Input & Results

    private var searchField: some View {
        let radius: CGFloat = ink.style.squareShapes ? 0 : ink.radius.compact
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return HStack(spacing: Space.xs + 2) {
            Image(systemName: "magnifyingglass")
                .icon(IconSize.inline)
                .foregroundStyle(searchFocused ? ink.accentGlyph : ink.secondary)
                .accessibilityHidden(true)
            if isSnapshot {
                Text("Search settings…")
                    .type(.small)
                    .foregroundStyle(ink.secondary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                TextField("Search settings…", text: $searchQuery)
                    .textFieldStyle(.plain)
                    .type(.small)
                    .foregroundStyle(ink.primary)
                    .focused($searchFocused)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel("Search settings")
            }
            if !searchQuery.isEmpty && !isSnapshot {
                Button {
                    searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .icon(IconSize.inline)
                        .foregroundStyle(ink.secondary)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Clear search")
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, Space.s)
        .frame(height: Height.compact + 2)
        .background {
            if ink.style.controls != .lined {
                shape.fill(ink.paper)
            }
        }
        .overlay {
            if searchFocused {
                shape.strokeBorder(ink.choiceMark, lineWidth: Stroke.focus)
            } else if let outline = ink.style.outline {
                shape.strokeBorder(outline.colour, lineWidth: min(outline.width, 1.5))
            } else {
                shape.strokeBorder(ink.rule, lineWidth: ink.increaseContrast || ink.style.controls == .lined ? Stroke.outline : ink.hairline)
            }
        }
    }

    private var searchHeader: some View {
        let count = searchResults.count
        return HStack(alignment: .center, spacing: Space.m) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .center, spacing: Space.s) {
                    Text("Search results")
                        .type(.title, .bold)
                        .foregroundStyle(ink.primary)
                        .accessibilityAddTraits(.isHeader)
                    SettingsBadgePill("\(count)", tone: count > 0 ? .accent : .neutral)
                }
                Text("Click any setting to jump straight to its tab.")
                    .type(.small)
                    .foregroundStyle(ink.secondary)
            }
        }
    }

    private var searchResultsContent: some View {
        let results = searchResults
        let grouped: [(page: SettingsPage, entries: [SettingsSearchEntry])] = SettingsPage.allCases.compactMap { target in
            let matches = results.filter { $0.page == target }
            return matches.isEmpty ? nil : (target, matches)
        }

        return VStack(alignment: .leading, spacing: Space.l) {
            if grouped.isEmpty {
                VStack(spacing: Space.s) {
                    Image(systemName: "magnifyingglass")
                        .icon(22, .regular)
                        .foregroundStyle(ink.secondary)
                        .accessibilityHidden(true)
                    Text("No settings match \"\(trimmedQuery)\"")
                        .type(.body, .semibold)
                        .foregroundStyle(ink.primary)
                    Text("Try searching for theme, snooze, notifications, sign-off, or time zone.")
                        .type(.small)
                        .foregroundStyle(ink.secondary)
                        .multilineTextAlignment(.center)
                    TextButton(title: "Clear search", tone: .accent) {
                        searchQuery = ""
                    }
                    .padding(.top, Space.xs)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, Space.xxl)
            } else {
                ForEach(grouped, id: \.page) { group in
                    SettingsCardSection(icon: group.page.icon, title: group.page.title) {
                        VStack(alignment: .leading, spacing: Space.xs) {
                            ForEach(Array(group.entries.enumerated()), id: \.element.id) { index, entry in
                                if index > 0 {
                                    VisualCardDivider(inset: 38)
                                }
                                SettingsSearchResultRow(entry: entry) {
                                    openSearchEntry(entry)
                                }
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, Space.xl)
        .padding(.top, Space.l)
        .padding(.bottom, Space.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Scrollable Page Body

    @ViewBuilder
    private func scrollableBody(height: CGFloat?) -> some View {
        if height != nil {
            ScrollViewReader { reader in
                ScrollView(.vertical) {
                    if isSearching {
                        searchResultsContent
                    } else {
                        pageContent
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .onAppear { showAccent(reader) }
                .onChange(of: model.setup?.atAccent) { showAccent(reader) }
                .onChange(of: page) { reader.scrollTo(Self.top, anchor: .top) }
            }
            .frame(maxHeight: .infinity)
        } else {
            if isSearching {
                searchResultsContent
            } else {
                pageContent
            }
        }
    }

    private var pageContent: some View {
        SettingsPageView(model: model, page: page)
            .padding(.horizontal, Space.xl)
            .padding(.top, Space.l)
            .padding(.bottom, Space.xl)
            .frame(maxWidth: .infinity, alignment: .leading)
            .id(Self.top)
            .transition(.opacity)
            .animation(Moves.snappy(reduce: reduceMotion), value: page)
    }

    // MARK: - Navigation & Status Helpers

    private func selectPage(_ target: SettingsPage) {
        searchQuery = ""
        model.settingsPage = target
    }

    private func openSearchEntry(_ entry: SettingsSearchEntry) {
        searchQuery = ""
        model.settingsPage = entry.page
        if entry.id == "appearance-accent" {
            model.setup?.atAccent = true
        }
    }

    private func jumpToHealthAttention(_ health: SetupHealthSummary) {
        searchQuery = ""
        if let needsAttention = health.items.first(where: { $0.status == .needsAttention }) {
            model.settingsPage = needsAttention.settingsPage
        } else {
            model.settingsPage = .general
        }
    }

    /// True when any preference or customisation on `target` differs from its default.
    private func pageHasChanges(_ target: SettingsPage) -> Bool {
        if Preferences.Key.allCases.contains(where: { $0.page == target && model.preferences.isChanged($0) }) {
            return true
        }
        switch target {
        case .appearance:
            return model.themeID != Theme.classic.id || model.accentHex != nil || !model.themeColours.isEmpty
        case .writing:
            return model.setup?.isChanged == true
        default:
            return false
        }
    }

    private var totalCustomizedCount: Int {
        var count = Preferences.Key.allCases.filter { model.preferences.isChanged($0) }.count
        if model.themeID != Theme.classic.id { count += 1 }
        if model.accentHex != nil { count += 1 }
        if !model.themeColours.isEmpty { count += 1 }
        return count
    }

    private func pageBadge(_ target: SettingsPage) -> String? {
        switch target {
        case .accounts:
            let n = model.accounts.count
            return n == 0 ? "None connected" : (n == 1 ? "1 account" : "\(n) accounts")
        case .appearance:
            return model.theme.name
        case .writing:
            return model.setup?.isChanged == true ? "Unsaved edits" : nil
        default:
            return nil
        }
    }

    /// From the command bar's Accent colour…: that row in view.
    private func showAccent(_ reader: ScrollViewProxy) {
        guard model.setup?.atAccent == true, page == .appearance else { return }
        reader.scrollTo(AccentRow.id, anchor: .center)
    }
}

// MARK: - Sidebar & Search Helper Views

private struct SettingsSidebarRow: View {
    var page: SettingsPage
    var active: Bool
    var customized: Bool
    var action: () -> Void
    @Environment(\.ink) private var ink
    @State private var hovering = false

    var body: some View {
        let radius: CGFloat = ink.style.squareShapes ? 0 : ink.radius.compact
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let inverted = active && ink.style.selection == .inverted

        Button(action: action) {
            HStack(spacing: Space.s) {
                Image(systemName: page.icon)
                    .icon(IconSize.control, active ? .semibold : .medium)
                    .foregroundStyle(inverted ? ink.paper : (active ? ink.accentGlyph : ink.secondary))
                    .frame(width: 18)
                    .accessibilityHidden(true)
                Text(page.title)
                    .type(.note, active ? .semibold : .regular, role: .label)
                    .foregroundStyle(inverted ? ink.paper : (active || hovering ? ink.primary : ink.secondary))
                    .lineLimit(1)
                Spacer(minLength: Space.xs)
                if customized {
                    Dot(color: inverted ? ink.paper : ink.choiceMark, size: 6)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, Space.s + Space.hair)
            .frame(height: 32)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(alignment: .leading) {
                if inverted {
                    shape.fill(ink.primary)
                } else if active && ink.style.selection == .bar {
                    ZStack(alignment: .leading) {
                        shape.fill(ink.selection)
                        RoundedRectangle(cornerRadius: ink.style.squareShapes ? 0 : 2, style: .continuous)
                            .fill(ink.choiceMark)
                            .frame(width: 2.5)
                            .padding(.vertical, 5)
                    }
                } else if active {
                    shape.fill(ink.selection)
                } else if hovering {
                    shape.fill(ink.hover)
                }
            }
            .overlay {
                if active && !inverted {
                    if let outline = ink.style.outline {
                        shape.strokeBorder(outline.colour, lineWidth: min(outline.width, 1.5))
                    } else if ink.increaseContrast {
                        shape.strokeBorder(ink.rule, lineWidth: Stroke.outline)
                    }
                }
            }
            .contentShape(shape)
            .animation(Moves.hover, value: hovering)
        }
        .buttonStyle(FaceStyle(radius: radius, scales: false))
        .onHover { hovering = $0 }
        .help("\(page.title) settings")
        .accessibilityLabel(customized ? "\(page.title), customised" : page.title)
        .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
    }
}

private struct RestartTourButton: View {
    var action: () -> Void
    @Environment(\.ink) private var ink
    @State private var hovering = false

    var body: some View {
        let radius: CGFloat = ink.style.squareShapes ? 0 : ink.radius.compact
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)

        Button(action: action) {
            HStack(spacing: Space.s) {
                Image(systemName: "arrow.counterclockwise.circle")
                    .icon(IconSize.control, .medium)
                    .foregroundStyle(hovering ? ink.accentGlyph : ink.secondary)
                    .accessibilityHidden(true)
                Text("Restart Setup Tour")
                    .type(.small, .medium, role: .label)
                    .foregroundStyle(hovering ? ink.primary : ink.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Space.s)
            .frame(height: Height.compact)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(hovering ? ink.hover : .clear))
            .contentShape(shape)
            .animation(Moves.hover, value: hovering)
        }
        .buttonStyle(FaceStyle(radius: radius, scales: false))
        .onHover { hovering = $0 }
        .help("Replay the first-time setup guide")
        .accessibilityLabel("Restart Setup Tour")
    }
}

private struct SettingsSearchResultRow: View {
    var entry: SettingsSearchEntry
    var action: () -> Void
    @Environment(\.ink) private var ink
    @State private var hovering = false

    var body: some View {
        let radius: CGFloat = ink.style.squareShapes ? 0 : ink.radius.compact
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)

        Button(action: action) {
            HStack(alignment: .center, spacing: Space.m) {
                Image(systemName: entry.icon)
                    .icon(IconSize.control, .medium)
                    .foregroundStyle(hovering ? ink.accentGlyph : ink.secondary)
                    .frame(width: 26, height: 26)
                    .background {
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .fill(ink.style.controls == .lined ? .clear : ink.wash)
                    }
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.title)
                        .type(.note, .medium)
                        .foregroundStyle(ink.primary)
                    Text(entry.subtitle)
                        .type(.small)
                        .foregroundStyle(ink.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .icon(IconSize.inline, .semibold)
                    .foregroundStyle(ink.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, Space.s)
            .padding(.vertical, Space.s)
            .background(shape.fill(hovering ? ink.hover : .clear))
            .contentShape(shape)
            .animation(Moves.hover, value: hovering)
        }
        .buttonStyle(FaceStyle(radius: radius, scales: false))
        .onHover { hovering = $0 }
        .accessibilityLabel("\(entry.title), in \(entry.page.title)")
    }
}

// MARK: - Preserved Settings Chrome & Page Building Blocks

/// The tabs across the card. Short of room, the last ones fold into a More menu that names the page on show when it is one of them.
struct SettingsTabs: View {
    var page: SettingsPage
    var pick: (SettingsPage) -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(showing: SettingsPage.allCases.count)
            row(showing: 5)
            row(showing: 3)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Settings pages")
    }

    private func row(showing count: Int) -> some View {
        let shown = Array(SettingsPage.allCases.prefix(count))
        let folded = Array(SettingsPage.allCases.dropFirst(count))
        return TabRow(spacing: Space.xs) {
            ForEach(shown, id: \.self) { item in
                Tab(title: item.title, on: item == page, help: "\(item.title) settings") { pick(item) }
            }
            if !folded.isEmpty {
                TabMenu(title: folded.contains(page) ? page.title : "More", on: folded.contains(page), label: "More settings") {
                    ForEach(folded, id: \.self) { item in
                        Button { pick(item) } label: {
                            if item == page { Label(item.title, systemImage: "checkmark") } else { Text(item.title) }
                        }
                    }
                }
            }
        }
    }
}

/// One page's content.
struct SettingsPageView: View {
    @Bindable var model: AppModel
    var page: SettingsPage

    var body: some View {
        switch page {
        case .general: GeneralSettings(model: model)
        case .accounts: AccountsSettings(model: model)
        case .mail: MailSettings(model: model)
        case .calendar: CalendarSettings(model: model)
        case .tasks: TasksSettings(model: model)
        case .writing: WritingSettings(model: model)
        case .appearance: AppearanceSettings(model: model)
        case .shortcuts: ShortcutsSettings()
        }
    }
}

// MARK: - The pieces of a page

/// A small heading and its rows: `Space.xl` above the heading, `Space.s` under it, rows `Space.m` apart.
struct SettingsSection<Content: View>: View {
    var title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: title)
            VStack(alignment: .leading, spacing: Space.m) { content }
        }
    }
}

/// One setting: the label in a column of its own, the control on the text edge after it, and where it isn't obvious one plain
/// line under the control. A choice whose key is still in `Preferences.notWiredYet` draws greyed with "Coming in this update"
/// and can't be changed.
struct SettingRow<Control: View>: View {
    var label: String
    var note: String? = nil
    var key: Preferences.Key? = nil
    /// False greys the control for a reason of its own (the to-do bar in a build without it); `note` then says why.
    var enabled = true
    @ViewBuilder var control: Control
    @Environment(\.ink) private var ink

    /// The label column: room for "New emails are sent from" on one line at the note size.
    static var labelWidth: CGFloat { 176 }

    var body: some View {
        let wired = key.map(Preferences.isWired) ?? true
        let line = wired ? note : Self.comingSoon
        HStack(alignment: .firstTextBaseline, spacing: Space.l) {
            // Plain note words, as a fact's label is, so the section headings above still read as headings in every theme.
            Text(label).type(.note).foregroundStyle(ink.secondary)
                .frame(width: Self.labelWidth, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: Space.xs) {
                control
                    .disabled(!wired || !enabled)
                if let line {
                    Text(line).type(.note).foregroundStyle(ink.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: Height.compact)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }

    /// What a row says while its choice does nothing yet.
    static var comingSoon: String { "Coming in this update" }
}

/// Picks one of a few values: words with an up-down chevron on the field's line, the Mac's menu on a click. Faded when it can't
/// be used, in pictures too (where the menu draws only its face).
struct ChoiceMenu<Value: Hashable>: View {
    struct Option: Identifiable {
        var value: Value
        var title: String
        var dot: Color? = nil
        var id: Value { value }
    }

    var value: Value
    var options: [Option]
    /// For VoiceOver: what is being picked.
    var label: String
    var pick: (Value) -> Void
    @Environment(\.isEnabled) private var enabled
    @Environment(\.isSnapshot) private var isSnapshot

    var body: some View {
        let current = options.first { $0.value == value }
        MenuWord(title: current?.title ?? "", dot: current?.dot, label: label) {
            ForEach(options) { option in
                Button { pick(option.value) } label: {
                    if option.value == value { Label(option.title, systemImage: "checkmark") } else { Text(option.title) }
                }
            }
        }
        .opacity(isSnapshot && !enabled ? Opacity.disabled : 1)
    }
}

extension ChoiceMenu where Value: PreferenceChoice {
    /// Every case of a choice, in its own order, with its own words.
    init(_ value: Value, label: String, only: [Value]? = nil, pick: @escaping (Value) -> Void) {
        self.init(value: value, options: (only ?? Value.allCases).map { Option(value: $0, title: $0.title) }, label: label, pick: pick)
    }
}

extension ChoiceMenu where Value == Int {
    /// Hours of the day, written as the clock writes them ("8 am", or "08:00").
    static func hours(_ value: Int, in range: ClosedRange<Int>, label: String, pick: @escaping (Int) -> Void) -> ChoiceMenu<Int> {
        ChoiceMenu(value: value, options: range.map { Option(value: $0, title: readableTime(String(format: "%02d:00", $0)) ?? "\($0)") },
                   label: label, pick: pick)
    }
}

/// The quiet last line of a page with choices: everything on the page back as it came. Greyed while nothing differs.
struct ResetRow: View {
    var preferences: Preferences
    var page: SettingsPage

    var body: some View {
        let changed = Preferences.Key.allCases.contains { $0.page == page && preferences.isChanged($0) }
        TextButton(title: "Reset this tab", tone: .quiet, help: "Puts the choices on this tab back as they came") { preferences.reset(page) }
            .disabled(!changed)
            .padding(.top, Space.xl)
    }
}
