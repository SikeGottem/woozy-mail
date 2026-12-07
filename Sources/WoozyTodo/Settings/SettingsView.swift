// The Settings window's content: theme and text size, what the pill shows, what the list shows, behaviour, and About. Every control applies at once.
import AppKit
import SwiftUI

struct SettingsView: View {
    let preferences: Preferences
    let themes: ThemeStore
    let model: PanelModel
    var openStateFolder: () -> Void = {}
    /// Whether the dark picture is drawn in the miniatures when the Mac itself is in the other appearance.
    @Environment(\.colorScheme) private var scheme
    @State private var confirmingReset = false

    var body: some View {
        Form {
            appearanceSection
            pillSection
            listSection
            behaviourSection
            aboutSection
        }
        .formStyle(.grouped)
        .frame(minWidth: 540, idealWidth: 560, minHeight: 480)
        .confirmationDialog("Reset every setting to its default?", isPresented: $confirmingReset, titleVisibility: .visible) {
            Button("Reset to Defaults", role: .destructive) { preferences.resetToDefaults() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The theme, text size and every switch go back to how the app first came. Your tasks aren't touched.")
        }
    }

    // MARK: Sections

    private var appearanceSection: some View {
        Section("Appearance") {
            VStack(alignment: .leading, spacing: 10) {
                Text("Theme")
                ForEach(ThemeFamily.allCases) { family in
                    VStack(alignment: .leading, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(family.title).fontWeight(.medium)
                            Text(family.blurb).font(.callout).foregroundStyle(.secondary)
                        }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 170), spacing: 14, alignment: .top)], alignment: .leading, spacing: 14) {
                            ForEach(themes.registry.themes(in: family)) { theme in
                                ThemeCard(theme: theme, dark: miniatureDark(for: theme), selected: themes.registry.theme(id: themes.themeID).id == theme.id) {
                                    themes.themeID = theme.id
                                }
                            }
                        }
                    }
                    .padding(.top, 6)
                }
            }
            .padding(.vertical, 4)
            Picker("Appearance", selection: binding(\.appearance)) {
                ForEach(AppearanceChoice.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .disabled(forcedAppearanceNote != nil)
            if let note = forcedAppearanceNote {
                Text(note).font(.callout).foregroundStyle(.secondary)
            }
            Picker("Text size", selection: Binding(get: { themes.textSize }, set: { themes.textSize = $0 })) {
                ForEach(TextSize.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            toggle("Theme animations", "Moving backdrops and the short burst when you tick a task off, in themes that have them. Off, they hold still. Reduce Motion always stops them.", \.themeAnimations)
        }
    }

    private var pillSection: some View {
        Section("Pill") {
            toggle("Show the progress ring", "Today's done out of total, at the front of the pill.", \.showRing)
            toggle("Show the live timer", "The running time on the task you're working on. Off, it reads \u{201C}since 9:40 am\u{201D}.", \.showLiveTimer)
            toggle("Late-night mode", "From 10 pm to 4 am the pill goes quiet and dims the ring.", \.lateNightMode)
            // Events come only from the engine's calendar read, so without it the switch would change nothing.
            if model.hasEngine {
                toggle("Event states", "\u{201C}In an event\u{201D} and \u{201C}event soon\u{201D}. Off, the pill shows your next task instead.", \.eventStates)
            }
            toggle("Done elsewhere flash", "A brief \u{201C}Done: \u{2026}\u{201D} when something is finished outside the panel.", \.doneElsewhere)
        }
    }

    private var listSection: some View {
        Section("List") {
            toggle("Open \u{201C}Everything else\u{201D} by default", "When the whole list fits without scrolling.", \.openEverythingElse)
            // Picks are the engine's.
            if model.hasEngine { toggle("Show Suggested", "The group of picks that fill out Today.", \.showSuggested) }
            toggle("Show project dots", "A dot (or the theme's tag) at the end of each row.", \.showProjectDots)
            toggle("Show subtasks nested", "Indented under their task. Off, they're drawn as ordinary rows.", \.nestSubtasks)
        }
    }

    private var behaviourSection: some View {
        Section("Behaviour") {
            toggle("Keep panel open", "It stays open until you close it.", \.keepOpen)
            toggle("Option-Space shortcut", "Opens the panel with the keyboard, ready to type.", \.optionSpace)
            if preferences.values.optionSpace, model.hotkeyTaken {
                Label("Option-Space is taken by another app, so click the pill to open it.", systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
            toggle("Completion sound", "A short sound when you tick a task off.", \.completionSound)
        }
    }

    private var aboutSection: some View {
        Section("About") {
            LabeledContent("Version", value: Self.versionText)
            LabeledContent("State folder") {
                Button("Open in Finder", action: openStateFolder)
            }
            LabeledContent("Settings") {
                Button("Reset to Defaults\u{2026}", role: .destructive) { confirmingReset = true }
            }
        }
    }

    // MARK: Pieces

    private func toggle(_ title: String, _ detail: String, _ path: WritableKeyPath<PreferenceValues, Bool>) -> some View {
        Toggle(isOn: binding(path)) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private func binding<T>(_ path: WritableKeyPath<PreferenceValues, T>) -> Binding<T> {
        Binding(get: { preferences.values[keyPath: path] }, set: { new in preferences.update { $0[keyPath: path] = new } })
    }

    /// Why Appearance can't be changed, when the chosen theme is only ever one of them.
    private var forcedAppearanceNote: String? {
        let theme = themes.theme
        switch theme.appearance {
        case .matchSystem: return nil
        case .alwaysLight: return "\(theme.name) is always light."
        case .alwaysDark: return "\(theme.name) is always dark."
        }
    }

    /// The miniatures show the appearance the panel will be in.
    private func miniatureDark(for theme: Theme) -> Bool {
        switch preferences.values.appearance {
        case .system: scheme == .dark
        case .light: false
        case .dark: true
        }
    }

    static var versionText: String {
        let info = Bundle.main.infoDictionary
        guard let short = info?["CFBundleShortVersionString"] as? String else { return "Development build" }
        let build = info?["CFBundleVersion"] as? String
        return build.map { "\(short) (\($0))" } ?? short
    }
}

/// One theme in the picker: its miniature and its name, selected with a ring.
private struct ThemeCard: View {
    let theme: Theme
    let dark: Bool
    let selected: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            VStack(alignment: .leading, spacing: 6) {
                ThemeMiniature(theme: theme, dark: dark)
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.12), lineWidth: selected ? 3 : 1)
                    }
                HStack(spacing: 4) {
                    Text(theme.name).fontWeight(selected ? .semibold : .regular)
                    if selected { Image(systemName: "checkmark").font(.caption.weight(.bold)).foregroundStyle(Color.accentColor) }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(theme.name) theme")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}
