// The key sheet: one table of every key and what it does for the part of the app on show (Home, the mail list, an open email, the reply pane, a new email, the calendar, the Tasks screen), and the floating card that shows it on ?.
import SwiftUI

/// The part of the app the keys act on.
enum KeyContext: CaseIterable {
    case home, mailList, openEmail, replyPane, compose, calendar, tasks
}

/// The one table the key sheet is drawn from. A test checks that every key the app answers in a context is listed for it.
enum KeyHelp {
    struct Row: Identifiable, Equatable {
        /// What the sheet shows on the key caps: "J", "⌘K", "↑ ↓".
        var caps: [String]
        var words: String
        /// The keys this row stands for, so the table can be checked against what the app really answers.
        var keys: [AppModel.Key]
        var id: String { caps.joined() + words }
    }

    struct Section: Identifiable, Equatable {
        var title: String
        var rows: [Row]
        var id: String { title }
    }

    static func sections(for context: KeyContext) -> [Section] {
        switch context {
        case .home:
            return [
                Section(title: "Home", rows: [
                    Row(caps: ["J", "K", "↓", "↑"], words: "Next and previous email that needs you", keys: [.j, .k, .down, .up]),
                    Row(caps: ["Return"], words: "Open it in Mail", keys: [.returnKey]),
                    Row(caps: ["Tab"], words: "Move through every item", keys: []),
                    Row(caps: ["Esc"], words: "Let go of the picked email, then go to Mail", keys: [.escape]),
                ]),
                Section(title: "Anywhere", rows: [
                    Row(caps: ["⌘", "K"], words: "Command bar", keys: [.commandK]),
                    Row(caps: ["⌘", "F"], words: "Find anything", keys: [.commandF]),
                    Row(caps: ["⌘", "R"], words: "Refresh mail, calendar and tasks", keys: [.commandR]),
                    Row(caps: ["⌘", "Z"], words: "Undo, while a note offers it", keys: [.commandZ]),
                    Row(caps: ["⌘", "1"], words: "Show mail", keys: []),
                    Row(caps: ["⌘", "2"], words: "Show the calendar", keys: []),
                    Row(caps: ["⌘", "3"], words: "Show tasks", keys: []),
                    Row(caps: ["?"], words: "These keys", keys: [.question]),
                ]),
            ]
        case .mailList:
            return [
                Section(title: "The list", rows: [
                    Row(caps: ["J", "K", "↓", "↑"], words: "Next and previous email", keys: [.j, .k, .down, .up]),
                    Row(caps: ["Return"], words: "Open it", keys: [.returnKey]),
                    Row(caps: ["E"], words: "Archive the picked email", keys: [.e]),
                    Row(caps: ["S"], words: "Star or unstar it", keys: [.s]),
                    Row(caps: ["U"], words: "Mark it read or unread", keys: [.u]),
                    Row(caps: ["F"], words: "Forward it", keys: [.f]),
                    Row(caps: ["B"], words: "Snooze it", keys: [.b]),
                    Row(caps: ["L"], words: "Labels for the picked email", keys: [.l]),
                    Row(caps: ["W"], words: "Remind me if no reply", keys: [.w]),
                    Row(caps: ["H"], words: "Mark it as handled, or not handled", keys: [.h]),
                    Row(caps: ["N"], words: "Open the next one that needs you", keys: [.n]),
                    Row(caps: ["Esc"], words: "Clear the search", keys: [.escape]),
                ]),
                anywhereInMail,
            ]
        case .openEmail:
            return [
                Section(title: "An open email", rows: [
                    Row(caps: ["1", "2", "3", "4"], words: "Start that answer as a draft", keys: [.one, .two, .three, .four]),
                    Row(caps: ["R"], words: "Write your own reply", keys: [.r]),
                    Row(caps: ["F"], words: "Forward", keys: [.f]),
                    Row(caps: ["T"], words: "Add a task from it", keys: [.t]),
                    Row(caps: ["E"], words: "Archive", keys: [.e]),
                    Row(caps: ["B"], words: "Snooze", keys: [.b]),
                    Row(caps: ["L"], words: "Labels", keys: [.l]),
                    Row(caps: ["W"], words: "Remind me if no reply", keys: [.w]),
                    Row(caps: ["S"], words: "Star or unstar", keys: [.s]),
                    Row(caps: ["U"], words: "Mark as unread and go back", keys: [.u]),
                    Row(caps: ["H"], words: "Mark as handled, or not handled", keys: [.h]),
                    Row(caps: ["J", "K", "↓", "↑"], words: "Next and previous email", keys: [.j, .k, .down, .up]),
                    Row(caps: ["N"], words: "Open the next one that needs you", keys: [.n]),
                    Row(caps: ["⌘", "P"], words: "Print it. Save as PDF is in the ⋯ menu", keys: []),
                    Row(caps: ["Return"], words: "Add the task, in the task strip", keys: [.returnKey]),
                    Row(caps: ["Esc"], words: "Back to the list", keys: [.escape]),
                ]),
                anywhereInMail,
            ]
        case .replyPane:
            return [
                Section(title: "The reply", rows: [
                    Row(caps: ["⌘", "Return"], words: "Send", keys: [.commandReturn]),
                    Row(caps: ["⌘", "⇧", "Return"], words: "Send later", keys: [.commandShiftReturn]),
                    Row(caps: ["Esc"], words: "Close it. The reply is kept", keys: [.escape]),
                ]),
                anywhereInMail,
            ]
        case .compose:
            return [
                Section(title: "A new email", rows: [
                    Row(caps: ["⌘", "Return"], words: "Send", keys: [.commandReturn]),
                    Row(caps: ["⌘", "⇧", "Return"], words: "Send later", keys: [.commandShiftReturn]),
                    Row(caps: ["Esc"], words: "Close it. What you wrote is kept", keys: [.escape]),
                    Row(caps: ["⌘", "K"], words: "Command bar", keys: [.commandK]),
                    Row(caps: ["⌘", "F"], words: "Search the list", keys: [.commandF]),
                    Row(caps: ["?"], words: "These keys", keys: [.question]),
                ]),
            ]
        case .calendar:
            return [
                Section(title: "Moving around", rows: [
                    Row(caps: ["J", "K", "⌘]", "⌘["], words: "Next and previous period", keys: [.j, .k, .commandRightBracket, .commandLeftBracket]),
                    Row(caps: ["←", "→"], words: "Previous and next day", keys: [.left, .right]),
                    Row(caps: ["↑", "↓"], words: "Previous and next event, or week in Month", keys: [.up, .down]),
                    Row(caps: ["T"], words: "Today", keys: [.t]),
                    Row(caps: ["D", "W", "M"], words: "Day, week or month", keys: [.d, .w, .m]),
                ]),
                Section(title: "Events", rows: [
                    Row(caps: ["N"], words: "New event, filled in from an email beside it that states one", keys: [.n]),
                    Row(caps: ["Return"], words: "Change the open event", keys: [.returnKey]),
                    Row(caps: ["Delete"], words: "Delete the open event, with Undo", keys: [.delete]),
                    Row(caps: ["⌘", "D"], words: "Duplicate the open event", keys: [.commandD]),
                    Row(caps: ["⌘", "Return"], words: "Save the event form", keys: [.commandReturn]),
                    Row(caps: ["Esc"], words: "Call off a drag, close the form or the event", keys: [.escape]),
                ]),
                Section(title: "Email beside the week", rows: [
                    Row(caps: ["R"], words: "Reply, beside the week", keys: [.r]),
                    Row(caps: ["E"], words: "Archive it", keys: [.e]),
                    Row(caps: ["S"], words: "Star it", keys: [.s]),
                    Row(caps: ["U"], words: "Mark it as unread", keys: [.u]),
                    Row(caps: ["F"], words: "Forward it", keys: [.f]),
                    Row(caps: ["B"], words: "Snooze it", keys: [.b]),
                ]),
                Section(title: "Anywhere", rows: [
                    Row(caps: ["⌘", "K"], words: "Command bar: actions, days and events", keys: [.commandK]),
                    Row(caps: ["⌘", "F"], words: "Find an event", keys: [.commandF]),
                    Row(caps: ["⌘", "R"], words: "Refresh the calendar", keys: [.commandR]),
                    Row(caps: ["⌘", "Z"], words: "Undo, while a note offers it", keys: [.commandZ]),
                    Row(caps: ["⌘", "0"], words: "Show home", keys: []),
                    Row(caps: ["⌘", "1"], words: "Show mail", keys: []),
                    Row(caps: ["⌘", "3"], words: "Show tasks", keys: []),
                    Row(caps: ["?"], words: "These keys", keys: [.question]),
                ]),
            ]
        case .tasks:
            return [
                Section(title: "Projects", rows: [
                    Row(caps: ["Esc"], words: "Close the step card, then the Sort with AI preview", keys: [.escape]),
                    Row(caps: ["Return"], words: "Add the step typed in a line", keys: []),
                ]),
                Section(title: "Anywhere", rows: [
                    Row(caps: ["⌘", "K"], words: "Command bar: open a project", keys: [.commandK]),
                    Row(caps: ["⌘", "F"], words: "Find a project", keys: [.commandF]),
                    Row(caps: ["⌘", "R"], words: "Read your projects again", keys: [.commandR]),
                    Row(caps: ["⌘", "Z"], words: "Undo, while a note offers it", keys: [.commandZ]),
                    Row(caps: ["⌘", "0"], words: "Show home", keys: []),
                    Row(caps: ["⌘", "1"], words: "Show mail", keys: []),
                    Row(caps: ["⌘", "2"], words: "Show the calendar", keys: []),
                    Row(caps: ["?"], words: "These keys", keys: [.question]),
                ]),
            ]
        }
    }

    private static var anywhereInMail: Section {
        Section(title: "Anywhere in mail", rows: [
            Row(caps: ["⌘", "K"], words: "Command bar", keys: [.commandK]),
            Row(caps: ["/", "⌘F"], words: "Search the list", keys: [.slash, .commandF]),
            Row(caps: ["⌘", "R"], words: "Check for new mail", keys: [.commandR]),
            Row(caps: ["⌘", "Z"], words: "Undo, while a note offers it", keys: [.commandZ]),
            Row(caps: ["⌘", "N"], words: "New email", keys: []),
            Row(caps: ["⌘", "0"], words: "Show home", keys: []),
            Row(caps: ["⌘", "2"], words: "Show the calendar", keys: []),
            Row(caps: ["⌘", "3"], words: "Show tasks", keys: []),
            Row(caps: ["?"], words: "These keys", keys: [.question]),
        ])
    }
}

/// The key sheet: the command bar's card (solid, modal depth, modal radius) over the sheet, closed with Esc, ? or a click
/// outside it.
struct KeySheet: View {
    @Bindable var model: AppModel
    @Environment(\.ink) private var ink

    var body: some View {
        let sections = KeyHelp.sections(for: model.keyContext)
        ZStack {
            ink.veil.ignoresSafeArea().contentShape(Rectangle())
                .onTapGesture { model.toggleKeys() }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center) {
                    Text("Keys").type(.title, .bold).foregroundStyle(ink.primary).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: Space.l)
                    // How it closes, as the key itself.
                    KeyCap(text: "Esc").help("Esc or ? closes this").accessibilityLabel("Esc or ? closes this")
                }
                // Two columns when there is more than one section, so the card stays short: the first section on the left, the
                // rest on the right. A narrow window gets one column.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: Space.xxl) {
                        column(Array(sections.prefix(1)))
                        if sections.count > 1 { column(Array(sections.dropFirst())) }
                    }
                    column(sections)
                }
            }
            .padding(Space.xl)
            .fixedSize(horizontal: true, vertical: false)
            .elevation(.modal, radius: ink.radius.modal)
            .padding(Space.xl)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Keys")
            .accessibilityAddTraits(.isModal)
        }
    }

    /// Sections stacked in one grid, so the caps column is as wide as the widest caps in it and every row's words share
    /// one edge, across sections too.
    private func column(_ sections: [KeyHelp.Section]) -> some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Space.l, verticalSpacing: Space.s) {
            ForEach(sections) { section in
                GridRow {
                    SectionHeader(title: section.title).padding(.bottom, -Space.s).gridCellColumns(2)
                }
                ForEach(section.rows) { row in
                    GridRow {
                        // Keys pressed together are written together ("⌘K"); alternatives ("J", "K") sit a little apart.
                        HStack(spacing: Space.s) {
                            ForEach(Array(KeyHelp.caps(row.caps).enumerated()), id: \.offset) { _, keys in
                                KeyCap(text: keys.joined())
                            }
                        }
                        Text(row.words).type(.note).foregroundStyle(ink.primary)
                            .frame(width: 260, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(row.caps.joined(separator: " ")): \(row.words)")
                }
            }
        }
    }
}

extension KeyHelp {
    /// One cap per key, grouped by what is pressed together: ["⌘", "Return"] is one group of two, "⌘]" becomes "⌘" and "]",
    /// and ["J", "K"] are two groups, being alternatives. "Return" and "Esc" stay whole.
    static func caps(_ caps: [String]) -> [[String]] {
        let modifiers = "⌘⌥⇧⌃"
        var groups: [[String]] = []
        var pending: [String] = []
        for cap in caps {
            if cap.count == 1, modifiers.contains(cap) {
                pending.append(cap)
                continue
            }
            var keys = pending
            pending = []
            if cap.count > 1, let first = cap.first, modifiers.contains(first) {
                keys += [String(first), String(cap.dropFirst())]
            } else {
                keys.append(cap)
            }
            groups.append(keys)
        }
        if !pending.isEmpty { groups.append(pending) }
        return groups
    }
}
