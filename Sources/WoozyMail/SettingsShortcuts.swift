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

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Shortcuts can't be changed yet.")
                .type(.note).foregroundStyle(ink.secondary)
                .padding(.top, Space.l)
            ForEach(SettingsShortcuts.groups) { group in
                SettingsSection(title: group.title) {
                    ForEach(group.rows) { row in
                        HStack(alignment: .firstTextBaseline, spacing: Space.l) {
                            // Keys pressed together are written together ("⌘K"); alternatives ("J", "K") sit a little apart.
                            HStack(spacing: Space.s) {
                                ForEach(Array(KeyHelp.caps(row.caps).enumerated()), id: \.offset) { _, keys in
                                    KeyCap(text: keys.joined())
                                }
                            }
                            .frame(width: SettingRow<EmptyView>.labelWidth, alignment: .leading)
                            Text(row.words).type(.note).foregroundStyle(ink.primary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(row.caps.joined(separator: " ")): \(row.words)")
                    }
                }
            }
        }
    }
}
