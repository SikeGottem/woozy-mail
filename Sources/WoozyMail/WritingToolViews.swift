// Calm UI controls for Calendar Sets, Copy Free Times (in the Calendar sidebar) and Reply Snippets (in Settings › Writing).
import SwiftUI
import WoozyMailCore

/// Quiet one-line strip under the calendar names in CalendarColumn: switch or save Calendar Sets, and copy free times in one click.
struct CalendarSetsBar: View {
    @Bindable var model: AppModel
    @Environment(\.ink) private var ink
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var saving = false
    @State private var setName = ""

    private var calendar: CalendarModel { model.calendar }
    private var active: CalendarSet? { model.calendarSets.activeSet(for: calendar.calendars, hidden: calendar.hidden) }
    private var setTitle: String {
        if let active { return active.name }
        return calendar.hidden.isEmpty ? "All sets" : "Custom"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(spacing: Space.m) {
                if calendar.calendars.count > 1 {
                    MenuWord(title: setTitle, style: .small, colour: ink.secondary, label: "Calendar sets") {
                        Button {
                            model.showAllCalendarsWithUndo()
                        } label: {
                            if calendar.hidden.isEmpty {
                                Label("All calendars", systemImage: "checkmark")
                            } else {
                                Text("All calendars")
                            }
                        }
                        if !model.calendarSets.sets.isEmpty {
                            Divider()
                            ForEach(model.calendarSets.sets) { set in
                                Button {
                                    model.applyCalendarSet(set.id)
                                } label: {
                                    if active?.id == set.id {
                                        Label(set.name, systemImage: "checkmark")
                                    } else {
                                        Text(set.name)
                                    }
                                }
                            }
                        }
                        Divider()
                        Button("Save current view as set…") {
                            setName = active?.name ?? ""
                            saving = true
                        }
                        if !model.calendarSets.sets.isEmpty {
                            Menu("Remove set") {
                                ForEach(model.calendarSets.sets) { set in
                                    Button(set.name, role: .destructive) {
                                        model.calendarSets.remove(id: set.id)
                                    }
                                }
                            }
                        }
                    }
                    .help("Switch or save a calendar focus set")
                }

                MenuWord(title: "Copy free times", style: .small, colour: ink.secondary, label: "Copy free times") {
                    ForEach(FreeTimes.RangeChoice.allCases, id: \.self) { choice in
                        Button(choice.title) { _ = model.shareFreeTimes(choice, forceCopy: true) }
                    }
                }
                .help("Copy open slots from visible calendars to the clipboard")

                Spacer(minLength: 0)
            }

            if saving {
                HStack(spacing: Space.xs) {
                    TextField("Set name (e.g. Work)", text: $setName)
                        .textFieldStyle(.plain)
                        .type(.note)
                        .padding(.horizontal, Space.xs)
                        .padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: ink.radius.compact, style: .continuous).fill(ink.hover))
                        .onSubmit { commitSet() }
                    TextButton(title: Verb.save, tone: .accent) { commitSet() }
                        .disabled(setName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    TextButton(title: Verb.cancel, tone: .quiet) { saving = false }
                }
                .padding(.top, Space.hair)
                .transition(Moves.view(reduce: reduceMotion))
            }
        }
        .animation(Moves.snappy(reduce: reduceMotion), value: saving)
    }

    private func commitSet() {
        guard model.saveCurrentCalendarSet(name: setName) != nil else { return }
        saving = false
        setName = ""
    }
}

/// Settings › Writing section for managing local reply snippets (~/.woozy-mail/snippets.json).
struct SnippetsSettingsSection: View {
    @Bindable var model: AppModel
    var embedded = false
    @Environment(\.ink) private var ink
    @FocusState private var focus: Field?
    @State private var name = ""
    @State private var shortcut = ""
    @State private var bodyText = ""

    private enum Field: Hashable { case name, shortcut, body }

    private var canAdd: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        if embedded {
            VStack(alignment: .leading, spacing: Space.m) {
                snippetsBody
            }
        } else {
            SettingsSection(title: "Snippets") {
                Text("Reusable blurbs kept on this Mac. Pick one from the quote button in a reply, ⌘K, or type its ;shortcut followed by a space.")
                    .type(.note).foregroundStyle(ink.secondary).fixedSize(horizontal: false, vertical: true)
                snippetsBody
            }
        }
    }

    @ViewBuilder
    private var snippetsBody: some View {
        if !model.snippets.items.isEmpty {
            VStack(alignment: .leading, spacing: Space.s) {
                ForEach(model.snippets.items) { snippet in
                    HStack(alignment: .top, spacing: Space.m) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: Space.s) {
                                Text(snippet.name).type(.body, .semibold).foregroundStyle(ink.primary)
                                if !snippet.shortcut.isEmpty {
                                    Text(snippet.shortcut).type(.small).monospaced().foregroundStyle(ink.secondary)
                                }
                            }
                            Text(snippet.body).type(.note).foregroundStyle(ink.secondary).lineLimit(2)
                        }
                        Spacer(minLength: Space.s)
                        TextButton(title: "Remove", tone: .destructive) {
                            model.snippets.remove(id: snippet.id)
                        }
                    }
                    .padding(.vertical, Space.xs)
                }
            }
        }

        SettingRow(label: "Name") {
            LineField(label: "Snippet name", text: $name, placeholder: "Zoom link", focus: $focus, field: .name, width: nil)
        }
        SettingRow(label: "Shortcut", note: "Optional. Type it with a space after to expand while writing.") {
            LineField(label: "Snippet shortcut", text: $shortcut, placeholder: ";zoom", focus: $focus, field: .shortcut, width: nil)
        }
        SettingRow(label: "Text") {
            LineField(label: "Snippet text", text: $bodyText, placeholder: "What gets inserted", focus: $focus, field: .body,
                      width: nil, style: .note, lines: 2...5)
        }
        HStack(spacing: Space.s) {
            MailButton(title: "Add snippet", role: .primary) {
                if model.snippets.add(name: name, shortcut: shortcut, body: bodyText) != nil {
                    name = ""
                    shortcut = ""
                    bodyText = ""
                }
            }
            .disabled(!canAdd)
            Spacer(minLength: 0)
        }
        .padding(.leading, SettingRow<EmptyView>.labelWidth + Space.l)
        .padding(.top, Space.xs)
    }
}
