// Settings' Shortcuts page: every key the app answers, read only, grouped by where it works: the menu keys and the to-do bar's Option-Space first, then each part of the app's own keys from the key sheet's table (KeyHelp), less what Everywhere already says.
import SwiftUI

enum SettingsShortcuts {
    struct Group: Identifiable, Equatable {
        var title: String
        var rows: [KeyHelp.Row]
        var id: String { title }
    }

    /// The keys on the menus (WoozyMailApp's commands) and the to-do bar's, which work wherever the app is.
    static let everywhere: [KeyHelp.Row] = [
        .init(caps: ["⌘", ","], words: "Settings", keys: []),
        .init(caps: ["⌘", "N"], words: "New email, or a new event while the calendar is on show", keys: []),
        .init(caps: ["⇧", "⌘", "N"], words: "New event, or a new email while the calendar is on show", keys: []),
        .init(caps: ["⌘", "K"], words: "Command bar", keys: [.commandK]),
        .init(caps: ["⌘", "F"], words: "Find: mail, an event or a project, by what is on show", keys: [.commandF]),
        .init(caps: ["⌘", "R"], words: "Refresh what is on show", keys: [.commandR]),
        .init(caps: ["⌘", "Z"], words: "Undo, while a note offers it", keys: [.commandZ]),
        .init(caps: ["⌘", "0"], words: "Show home, when Home is on", keys: []),
        .init(caps: ["⌘", "1"], words: "Show mail", keys: []),
        .init(caps: ["⌘", "2"], words: "Show the calendar", keys: []),
        .init(caps: ["⌘", "3"], words: "Show tasks", keys: []),
        .init(caps: ["⌘", "["], words: "Previous day, week or month in the calendar", keys: [.commandLeftBracket]),
        .init(caps: ["⌘", "]"], words: "Next day, week or month in the calendar", keys: [.commandRightBracket]),
        .init(caps: ["?"], words: "The keys for what is on show", keys: [.question]),
        .init(caps: ["⌥", "Space"], words: "Show or hide the to-do bar, from any app", keys: []),
    ]

    /// Clearer names for the key sheet's headings where they stand alone here.
    private static let titles = ["Moving around": "Moving around the calendar", "Events": "Calendar events",
                                 "Email beside the week": "An email beside the week", "Projects": "Tasks",
                                 "Anywhere in mail": "Anywhere in mail"]

    /// Every group, in order: Everywhere, then each part of the app as the key sheet lists it. A key Everywhere already says is
    /// not said again in a part; a part's own keys are all kept, since the same letter can mean a different thing elsewhere.
    static var groups: [Group] {
        let covered = Set(everywhere.map { $0.caps.joined() })
        var groups = [Group(title: "Everywhere", rows: everywhere)]
        for context in KeyContext.allCases {
            for section in KeyHelp.sections(for: context) {
                let title = titles[section.title] ?? section.title
                let index = groups.firstIndex { $0.title == title }
                // Sections of one name (the Anywhere in mail of each mail context) are one group, each row in it once.
                let already = Set((index.map { groups[$0].rows } ?? []).map(id))
                let rows = section.rows.filter { !covered.contains($0.caps.joined()) && !already.contains(id($0)) }
                guard !rows.isEmpty else { continue }
                if let index { groups[index].rows += rows } else { groups.append(Group(title: title, rows: rows)) }
            }
        }
        return groups
    }

    private static func id(_ row: KeyHelp.Row) -> String { row.caps.joined() + "|" + row.words }
}

struct ShortcutsSettings: View {
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var query = ""
    @State private var selectedCategory: ShortcutCategory = .all
    @FocusState private var filterFocused: Bool

    var body: some View {
        let allGroups = SettingsShortcuts.groups
        let totalCount = allGroups.reduce(0) { $0 + $1.rows.count }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let categories = Self.availableCategories(from: allGroups)
        let activeCategory = categories.contains(selectedCategory) ? selectedCategory : .all
        let visibleGroups = Self.filter(groups: allGroups, category: activeCategory, query: trimmed)
        let shownCount = visibleGroups.reduce(0) { $0 + $1.rows.count }
        let hasActiveFilter = !trimmed.isEmpty || activeCategory != .all

        VStack(alignment: .leading, spacing: Space.l) {
            VStack(alignment: .leading, spacing: Space.m) {
                filterField(trimmed: trimmed)

                VisualPillBar(
                    selection: activeCategory,
                    options: categories.map { category in
                        VisualPillOption(
                            value: category,
                            title: category.title,
                            icon: category.icon,
                            help: category == .all ? "Show shortcuts for every area" : "Show \(category.title) shortcuts"
                        )
                    },
                    label: "Shortcut categories"
                ) { next in
                    selectedCategory = next
                }

                statusStrip(
                    shownCount: shownCount,
                    totalCount: totalCount,
                    category: activeCategory,
                    hasActiveFilter: hasActiveFilter
                )
            }

            if visibleGroups.isEmpty {
                emptyResults(
                    trimmed: trimmed,
                    category: activeCategory,
                    allGroups: allGroups
                )
            } else {
                ForEach(visibleGroups) { group in
                    shortcutGroupCard(group)
                }
            }
        }
    }

    // MARK: - Inline Filter Field

    private func filterField(trimmed: String) -> some View {
        let radius: CGFloat = ink.style.squareShapes ? 0 : ink.radius.compact
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return HStack(spacing: Space.xs + 2) {
            Image(systemName: "magnifyingglass")
                .icon(IconSize.inline)
                .foregroundStyle(filterFocused ? ink.accentGlyph : ink.secondary)
                .accessibilityHidden(true)

            if isSnapshot {
                Text("Filter shortcuts or keys…")
                    .type(.small)
                    .foregroundStyle(ink.secondary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                TextField("Filter shortcuts or keys…", text: $query)
                    .textFieldStyle(.plain)
                    .type(.small)
                    .foregroundStyle(ink.primary)
                    .focused($filterFocused)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel("Filter keyboard shortcuts")
            }

            if !trimmed.isEmpty && !isSnapshot {
                Button {
                    withAnimation(Moves.snappy(reduce: reduceMotion)) {
                        query = ""
                    }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .icon(IconSize.inline)
                        .foregroundStyle(ink.secondary)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Clear shortcut filter")
                .accessibilityLabel("Clear shortcut filter")
            }
        }
        .padding(.horizontal, Space.s)
        .frame(height: Height.compact + 4)
        .background {
            if ink.style.controls != .lined {
                shape.fill(ink.style.outline != nil ? ink.raised : ink.wash.opacity(0.45))
            }
        }
        .overlay {
            if filterFocused {
                shape.strokeBorder(ink.choiceMark, lineWidth: Stroke.focus)
            } else if let outline = ink.style.outline {
                shape.strokeBorder(outline.colour, lineWidth: min(outline.width, 1.5))
            } else {
                shape.strokeBorder(ink.rule, lineWidth: ink.increaseContrast || ink.style.controls == .lined ? Stroke.outline : ink.hairline)
            }
        }
    }

    // MARK: - Status & Remapping Note

    private func statusStrip(shownCount: Int, totalCount: Int, category: ShortcutCategory, hasActiveFilter: Bool) -> some View {
        let countSummary: String = {
            if hasActiveFilter {
                let scope = category == .all ? "" : " in \(category.title)"
                return "\(shownCount) of \(totalCount) shortcuts\(scope)"
            }
            return "\(totalCount) shortcuts"
        }()

        let countRow = HStack(alignment: .center, spacing: Space.s) {
            Text(countSummary)
                .type(.small)
                .foregroundStyle(ink.secondary)
            if hasActiveFilter {
                TextButton(title: "Reset", tone: .accent, help: "Show all shortcuts") {
                    withAnimation(Moves.snappy(reduce: reduceMotion)) {
                        query = ""
                        selectedCategory = .all
                    }
                }
            }
        }

        let remappingBadge = SettingsBadgePill(
            "Custom remapping coming soon",
            icon: "slider.horizontal.3",
            tone: .neutral
        )

        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: Space.s) {
                countRow
                Spacer(minLength: Space.s)
                remappingBadge
            }
            VStack(alignment: .leading, spacing: Space.xs) {
                countRow
                remappingBadge
            }
        }
    }

    // MARK: - Group Card

    private func shortcutGroupCard(_ group: SettingsShortcuts.Group) -> some View {
        let meta = ShortcutGroupMeta.forTitle(group.title)
        return SettingsCardSection(
            icon: meta.icon,
            title: group.title,
            subtitle: meta.subtitle
        ) {
            SettingsBadgePill("\(group.rows.count)", tone: .neutral)
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(group.rows.enumerated()), id: \.element.id) { index, row in
                    if index > 0 {
                        VisualCardDivider()
                    }
                    ShortcutRowView(row: row)
                        .padding(.top, index == 0 ? 0 : Space.s)
                        .padding(.bottom, index == group.rows.count - 1 ? 0 : Space.s)
                }
            }
        }
    }

    // MARK: - Empty Filter State

    private func emptyResults(trimmed: String, category: ShortcutCategory, allGroups: [SettingsShortcuts.Group]) -> some View {
        let otherMatches = category == .all
            ? 0
            : Self.filter(groups: allGroups, category: .all, query: trimmed).reduce(0) { $0 + $1.rows.count }

        return VStack(spacing: Space.s) {
            Image(systemName: "keyboard")
                .icon(22, .regular)
                .foregroundStyle(ink.secondary)
                .accessibilityHidden(true)

            Text(category == .all
                 ? "No shortcuts match \"\(trimmed)\""
                 : "No \(category.title) shortcuts match \"\(trimmed)\"")
                .type(.body, .semibold)
                .foregroundStyle(ink.primary)
                .multilineTextAlignment(.center)

            Text(otherMatches > 0
                 ? "Found \(otherMatches) \(otherMatches == 1 ? "shortcut" : "shortcuts") in other areas."
                 : "Try searching by action (archive, snooze, reply) or key (⌘K, Esc, Return).")
                .type(.small)
                .foregroundStyle(ink.secondary)
                .multilineTextAlignment(.center)

            HStack(spacing: Space.s) {
                if otherMatches > 0 {
                    TextButton(title: "Show all areas", tone: .accent) {
                        withAnimation(Moves.snappy(reduce: reduceMotion)) {
                            selectedCategory = .all
                        }
                    }
                }
                TextButton(title: "Clear filter", tone: otherMatches > 0 ? .quiet : .accent) {
                    withAnimation(Moves.snappy(reduce: reduceMotion)) {
                        query = ""
                    }
                }
            }
            .padding(.top, Space.xs)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Space.xxl)
    }

    // MARK: - Filtering & Categorisation

    private static func availableCategories(from groups: [SettingsShortcuts.Group]) -> [ShortcutCategory] {
        var categories: [ShortcutCategory] = [.all]
        for group in groups {
            let category = ShortcutGroupMeta.forTitle(group.title).category
            if !categories.contains(category) {
                categories.append(category)
            }
        }
        return categories
    }

    private static func filter(
        groups: [SettingsShortcuts.Group],
        category: ShortcutCategory,
        query: String
    ) -> [SettingsShortcuts.Group] {
        let tokens = query
            .lowercased()
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)

        return groups.compactMap { group in
            let meta = ShortcutGroupMeta.forTitle(group.title)
            if category != .all && meta.category != category {
                return nil
            }
            guard !tokens.isEmpty else { return group }

            let matchingRows = group.rows.filter { row in
                matches(row: row, groupTitle: group.title, categoryTitle: meta.category.title, tokens: tokens)
            }
            guard !matchingRows.isEmpty else { return nil }
            return SettingsShortcuts.Group(title: group.title, rows: matchingRows)
        }
    }

    private static func matches(
        row: KeyHelp.Row,
        groupTitle: String,
        categoryTitle: String,
        tokens: [String]
    ) -> Bool {
        let joinedCaps = row.caps.joined()
        let spacedCaps = row.caps.joined(separator: " ")
        let expandedCaps = row.caps.map(keyAliases(for:)).joined(separator: " ")
        let haystack = "\(row.words) \(groupTitle) \(categoryTitle) \(joinedCaps) \(spacedCaps) \(expandedCaps)".lowercased()
        return tokens.allSatisfy { haystack.contains($0) }
    }

    private static func keyAliases(for cap: String) -> String {
        var parts = [cap]
        if cap.contains("⌘") { parts.append("command cmd") }
        if cap.contains("⌥") { parts.append("option opt alt") }
        if cap.contains("⇧") { parts.append("shift") }
        if cap.contains("⌃") { parts.append("control ctrl") }
        switch cap {
        case "Return": parts.append("enter")
        case "Esc": parts.append("escape")
        case "Delete": parts.append("backspace")
        case "↑": parts.append("up arrow")
        case "↓": parts.append("down arrow")
        case "←": parts.append("left arrow")
        case "→": parts.append("right arrow")
        case "Space": parts.append("spacebar")
        case "/": parts.append("slash")
        case "?": parts.append("question help")
        default: break
        }
        return parts.joined(separator: " ")
    }
}

// MARK: - Shortcut Categories & Group Metadata

private enum ShortcutCategory: Hashable {
    case all
    case everywhere
    case home
    case mail
    case calendar
    case tasks
    case custom(String)

    var title: String {
        switch self {
        case .all: "All"
        case .everywhere: "Everywhere"
        case .home: "Home"
        case .mail: "Mail"
        case .calendar: "Calendar"
        case .tasks: "Tasks"
        case .custom(let title): title
        }
    }

    var icon: String {
        switch self {
        case .all: "square.grid.2x2"
        case .everywhere: "command"
        case .home: "house"
        case .mail: "envelope"
        case .calendar: "calendar"
        case .tasks: "checklist"
        case .custom: "keyboard"
        }
    }
}

private struct ShortcutGroupMeta {
    var category: ShortcutCategory
    var icon: String
    var subtitle: String?

    static func forTitle(_ title: String) -> ShortcutGroupMeta {
        switch title {
        case "Everywhere":
            ShortcutGroupMeta(
                category: .everywhere,
                icon: "command",
                subtitle: "Menus and global shortcuts that work anywhere in the app."
            )
        case "Home":
            ShortcutGroupMeta(
                category: .home,
                icon: "house",
                subtitle: "Navigate items that need you on the Home overview."
            )
        case "The list":
            ShortcutGroupMeta(
                category: .mail,
                icon: "tray.full",
                subtitle: "Move through and triage emails in your inbox list."
            )
        case "Anywhere in mail":
            ShortcutGroupMeta(
                category: .mail,
                icon: "envelope",
                subtitle: "Quick search from anywhere inside Mail."
            )
        case "An open email":
            ShortcutGroupMeta(
                category: .mail,
                icon: "envelope.open",
                subtitle: "Reply, triage, or create a task from an open message."
            )
        case "The reply":
            ShortcutGroupMeta(
                category: .mail,
                icon: "arrowshape.turn.up.left",
                subtitle: "Send, schedule, or tuck away an inline reply."
            )
        case "A new email":
            ShortcutGroupMeta(
                category: .mail,
                icon: "square.and.pencil",
                subtitle: "Send or close while composing a new email."
            )
        case "Moving around the calendar":
            ShortcutGroupMeta(
                category: .calendar,
                icon: "calendar",
                subtitle: "Jump across days, weeks, months, and calendar views."
            )
        case "Calendar events":
            ShortcutGroupMeta(
                category: .calendar,
                icon: "calendar.badge.clock",
                subtitle: "Create, edit, duplicate, or remove events."
            )
        case "An email beside the week":
            ShortcutGroupMeta(
                category: .calendar,
                icon: "rectangle.split.2x1",
                subtitle: "Act on an email open alongside your calendar."
            )
        case "Tasks":
            ShortcutGroupMeta(
                category: .tasks,
                icon: "checklist",
                subtitle: "Add steps and review AI sorting in your projects."
            )
        default:
            ShortcutGroupMeta(
                category: .custom(title),
                icon: "keyboard",
                subtitle: nil
            )
        }
    }
}

// MARK: - Shortcut Row & Tactile KeyCap Badge

private struct ShortcutRowView: View {
    var row: KeyHelp.Row
    @Environment(\.ink) private var ink

    var body: some View {
        HStack(alignment: .center, spacing: Space.m) {
            Text(row.words)
                .type(.note)
                .foregroundStyle(ink.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)

            // Keys pressed together stay in one badge ("⌘K"); alternatives ("J", "K") sit side by side.
            HStack(spacing: Space.xs) {
                ForEach(Array(KeyHelp.caps(row.caps).enumerated()), id: \.offset) { _, keys in
                    ShortcutKeyBadge(text: keys.joined())
                }
            }
            .fixedSize()
        }
        .frame(minHeight: 24)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(row.words): \(row.caps.joined(separator: " "))")
    }
}

/// Tactile keycap pill wrapping `KeyCap` with theme-aware surface and crisp border.
private struct ShortcutKeyBadge: View {
    var text: String
    @Environment(\.ink) private var ink

    var body: some View {
        let radius: CGFloat = ink.style.squareShapes ? 0 : min(ink.radius.compact, 5)
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let fill: Color = ink.style.cards == .ruled ? ink.wash : ink.paper

        KeyCap(text: text)
            .frame(minWidth: 20)
            .padding(.horizontal, 6)
            .padding(.vertical, 2.5)
            .background {
                if ink.style.controls != .lined {
                    shape.fill(fill)
                }
            }
            .overlay {
                if let outline = ink.style.outline {
                    shape.strokeBorder(outline.colour, lineWidth: min(outline.width, 1.25))
                } else {
                    shape.strokeBorder(
                        ink.rule,
                        lineWidth: ink.increaseContrast || ink.style.controls == .lined ? Stroke.outline : 0.75
                    )
                }
            }
    }
}
