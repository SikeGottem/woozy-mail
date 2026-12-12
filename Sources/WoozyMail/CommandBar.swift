// The Command-K bar: a search field over a veil. On the mail side it finds rows by ask, sender or subject and runs the mail actions; on the calendar side it runs the calendar's actions, goes to a typed day and finds events. Up/Down move, Return runs, Esc closes.
import SwiftUI
import WoozyMailCore

struct CommandBar: View {
    @Bindable var model: AppModel
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focused: Bool
    @State private var measuredHeight: CGFloat = 0

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .top) {
                ink.veil
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { model.closeCommandBar() }
                    .accessibilityHidden(true)
                card(maxListHeight: min(max(96, geometry.size.height * 0.46), max(96, geometry.size.height - 150)))
                    .frame(maxWidth: 560)
                    .padding(.horizontal, 16)
                    .padding(.top, min(64, geometry.size.height * 0.14))
            }
        }
    }

    private func card(maxListHeight: CGFloat) -> some View {
        let items = model.commandItems
        let prompt = switch model.mode {
        case .calendar: "Search events or run a command"
        case .tasks: "Find a project or run a command"
        case .mail, .home: "Search mail or run a command"
        }
        return VStack(spacing: 0) {
            HStack(spacing: Space.m) {
                Image(systemName: "magnifyingglass").icon(IconSize.control, .semibold).foregroundStyle(ink.secondary)
                    .frame(width: IconSize.control + 4).accessibilityHidden(true)
                Group {
                    if isSnapshot {
                        Text(model.commandQuery.isEmpty ? prompt : model.commandQuery)
                            .type(.title)
                            .foregroundStyle(model.commandQuery.isEmpty ? ink.secondary : ink.primary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        TextField(text: $model.commandQuery, prompt: Text(prompt).foregroundStyle(ink.secondary)) { Text("Search") }
                            .textFieldStyle(.plain)
                            .type(.title)
                            .focused($focused)
                            .accessibilityLabel(prompt)
                    }
                }
            }
            // The glyph sits where the rows' icons do, so the typed words start on the rows' text edge.
            .padding(.horizontal, Space.s + Space.m)
            .padding(.vertical, Space.l)
            Rectangle().fill(ink.rule).frame(height: ink.hairline)
            list(items, maxHeight: maxListHeight)
            CommandBarFooter(hasResults: !items.isEmpty)
        }
        .clipShape(RoundedRectangle(cornerRadius: ink.radius.modal, style: .continuous))
        // Solid, at modal depth: the veil is light, so the card lifts itself off the window.
        .elevation(.modal, radius: ink.radius.modal)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Command bar")
        .accessibilityAddTraits(.isModal)
        .onAppear { if !isSnapshot { focused = true } }
    }

    @ViewBuilder private func list(_ items: [AppModel.CommandItem], maxHeight: CGFloat) -> some View {
        if isSnapshot {
            let rows = VStack(alignment: .leading, spacing: 0) {
                rowContents(items)
            }
            .padding(Space.s)
            ViewThatFits(in: .vertical) {
                rows
                rows.frame(height: maxHeight, alignment: .top).clipped()
            }
        } else {
            // Single LazyVStack inside ScrollViewReader: short lists hug their measured height, long ones scroll inside maxHeight.
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        rowContents(items)
                    }
                    .padding(Space.s)
                    .animation(Moves.spring(reduce: reduceMotion), value: items.map(\.id))
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { measuredHeight = $0 }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: measuredHeight > 0 ? min(maxHeight, measuredHeight) : nil)
                .frame(maxHeight: maxHeight)
                .animation(Moves.snappy(reduce: reduceMotion), value: min(maxHeight, measuredHeight))
                .onChange(of: model.commandSelection) { _, index in
                    if items.indices.contains(index) { proxy.scrollTo(items[index].id) }
                }
            }
        }
    }

    @ViewBuilder private func rowContents(_ items: [AppModel.CommandItem]) -> some View {
        if items.isEmpty {
            EmptyState(
                title: model.commandQuery.isEmpty ? "Nothing to show" : "No results for “\(model.commandQuery)”",
                detail: "Try a different name or a shorter command."
            )
                .padding(.horizontal, Space.m)
                .padding(.vertical, Space.m)
        }
        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
            // A heading wherever the kind changes: Mail, Actions, Days, Events.
            if index == 0 || items[index - 1].group != item.group {
                SectionHeader(title: item.group.rawValue)
                    .padding(.leading, Space.m + IconSize.control + 4 + Space.m)
                    .padding(.top, index == 0 ? -Space.l : -Space.s)
            }
            CommandRow(item: item, selected: index == model.commandSelection) {
                Task { await model.run(item) }
            } hover: {
                if model.commandSelection != index { model.commandSelection = index }
            }
            .id(item.id)
            .transition(.opacity)
        }
    }
}

private struct CommandRow: View {
    var item: AppModel.CommandItem
    var selected: Bool
    var run: () -> Void
    var hover: () -> Void
    @Environment(\.ink) private var ink

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ink.radius.control, style: .continuous)
        Button(action: run) {
            HStack(spacing: Space.m) {
                Image(systemName: item.icon).icon(IconSize.control).foregroundStyle(ink.secondary)
                    .frame(width: IconSize.control + 4).accessibilityHidden(true)
                Text(item.label).type(.body).foregroundStyle(ink.primary).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                if let caps = CommandHint.caps(item.hint) {
                    KeyCap(text: caps.joined()).accessibilityHidden(true)
                } else if !item.hint.isEmpty {
                    Text(item.hint).type(.note).foregroundStyle(ink.secondary).lineLimit(1).fixedSize()
                }
            }
            .padding(.horizontal, Space.m)
            .frame(minHeight: 40)
            .rowSurface(open: selected, marked: false, hovering: false, radius: ink.radius.control, openFill: ink.selection)
            .contentShape(shape)
        }
        .buttonStyle(RowPressStyle(radius: ink.radius.control))
        .onHover { if $0 { hover() } }
        .accessibilityLabel(item.label)
        .accessibilityValue(item.hint)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .help(item.label)
    }
}

/// The bar's keyboard map, shown once below results so it stays useful without competing with command-specific hints.
private struct CommandBarFooter: View {
    var hasResults: Bool
    @Environment(\.ink) private var ink

    var body: some View {
        HStack(spacing: Space.m) {
            if hasResults {
                hint("↑ ↓", "move")
                hint("Return", "select")
            }
            Spacer(minLength: 0)
            hint("Esc", "close")
        }
        .padding(.horizontal, Space.l)
        .padding(.vertical, Space.s)
        .overlay(alignment: .top) { Rectangle().fill(ink.rule).frame(height: ink.hairline) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(hasResults ? "Use Up and Down to move, Return to select, Escape to close" : "Escape to close")
    }

    private func hint(_ key: String, _ words: String) -> some View {
        HStack(spacing: Space.xs) {
            KeyCap(text: key)
            Text(words).type(.small).foregroundStyle(ink.secondary)
        }
    }
}

extension CommandHint {
    /// The key caps a command's hint stands for, one per key ("⌘R" is "⌘" and "R"), or nil when the hint is words (a sender,
    /// "tomorrow 8 am", "All day").
    static func caps(_ hint: String) -> [String]? {
        let named = ["Esc", "Return", "Delete", "Tab", "Space"]
        var rest = Substring(hint)
        var caps: [String] = []
        while let first = rest.first, "⌘⌥⇧⌃".contains(first) {
            caps.append(String(first))
            rest = rest.dropFirst()
        }
        let key = String(rest)
        let single = key.count == 1 && key.unicodeScalars.allSatisfy { CharacterSet.uppercaseLetters.contains($0) || CharacterSet.decimalDigits.contains($0) || "?/[]←→↑↓".unicodeScalars.contains($0) }
        guard single || named.contains(key) else { return nil }
        return caps + [key]
    }
}

extension AppModel.CommandItem {
    /// The glyph before the words: what the item does.
    var icon: String {
        switch action {
        case .makeTask: "checkmark.circle"
        case .draftReply, .resumeReply: "arrowshape.turn.up.left"
        case .archive, .archiveBulk: "archivebox"
        case .back: "chevron.left"
        case .refresh, .refreshCalendar: "arrow.clockwise"
        case .filterUnread, .filterAll, .filter: "line.3.horizontal.decrease"
        case .toggleBulk: "tray"
        case .newEmail: "square.and.pencil"
        case .open, .showMail: "envelope"
        case .star: "star"
        case .openLabelPicker: "tag"
        case .filterLabel: "tag.fill"
        case .unread: "envelope.badge"
        case .handled: "text.badge.checkmark"
        case .forward: "arrowshape.turn.up.right"
        case .snooze: "clock"
        case .searchAll: "magnifyingglass"
        case .newEvent, .quickAdd: "calendar.badge.plus"
        case .stepPeriod(let step): step < 0 ? "chevron.left" : "chevron.right"
        case .toggleCalendar: "eye"
        case .today, .span, .showCalendar, .goTo, .openEvent: "calendar"
        case .keys: "keyboard"
        case .showTasks: "checklist"
        case .showHome: "house"
        case .openProject: "folder"
        case .treeDirection(let axis): axis.glyph
        case .theme: "paintpalette"
        case .accentColour: "eyedropper"
        case .restartFTUE: "sparkles"
        case .shareFreeTimes: "calendar.badge.clock"
        case .useSnippet: "text.quote"
        case .applyCalendarSet, .showAllCalendars: "square.stack"
        case .setSecondTimeZone: "globe"
        }
    }
}
