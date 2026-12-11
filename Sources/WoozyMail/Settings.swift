// Settings: the card over the window with a tab for each page (General, Accounts, Mail, Calendar, Tasks, Writing, Appearance, Shortcuts) and Done, and the pieces every page is built from: a section, a row (a label, its control, one line under it, greyed while its choice is not wired yet), a menu of choices and the quiet Reset this tab.
import SwiftUI
import WoozyMailCore

/// Settings over the window. A steady size whichever page is on show (about 680 by 720, smaller in a smaller window), the page
/// scrolling inside it; in a still the page is drawn whole. Every choice is worn and kept the moment it is made; only the
/// Writing page's name and sign-offs wait for Save. Done (and Esc) closes it.
struct SettingsCard: View {
    @Bindable var model: AppModel
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let width: CGFloat = 680
    static let height: CGFloat = 720

    var body: some View {
        ZStack {
            // The window behind is still there, and out of reach until Settings closes; clicking outside closes Settings when cancellable.
            ink.sidebar.opacity(0.94).ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { model.cancelSetup() }
            if isSnapshot {
                card(height: nil)
                    .frame(maxWidth: Self.width)
                    .padding(Space.l)
            } else {
                GeometryReader { proxy in
                    card(height: max(320, min(Self.height, proxy.size.height - 2 * Space.l)))
                        .frame(maxWidth: Self.width)
                        .padding(Space.l)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    private var page: SettingsPage { model.settingsPage }

    private func card(height: CGFloat?) -> some View {
        let shape = RoundedRectangle(cornerRadius: ink.radius.modal, style: .continuous)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: Space.m) {
                Text("Settings").type(.title, .bold).foregroundStyle(ink.primary).accessibilityAddTraits(.isHeader)
                Spacer(minLength: Space.l)
                TextButton(title: Verb.done, tone: .accent, size: .regular, help: Verb.help("Close Settings", key: "Esc")) { model.cancelSetup() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, Space.xl)
            .padding(.top, Space.l)
            SettingsTabs(page: page) { model.settingsPage = $0 }
                .padding(.horizontal, Space.xl)
                .padding(.top, Space.s)
            Rectangle().fill(ink.rule).frame(height: ink.hairline).accessibilityHidden(true)
            if height != nil {
                ScrollViewReader { reader in
                    ScrollView(.vertical) {
                        content
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .onAppear { showAccent(reader) }
                    .onChange(of: model.setup?.atAccent) { showAccent(reader) }
                    .onChange(of: page) { reader.scrollTo(Self.top, anchor: .top) }
                }
                .frame(maxHeight: .infinity)
            } else {
                content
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

    private static let top = "settings-top"

    private var content: some View {
        SettingsPageView(model: model, page: page)
            .padding(.horizontal, Space.xl)
            .padding(.bottom, Space.xl)
            .frame(maxWidth: .infinity, alignment: .leading)
            .id(Self.top)
            .transition(.opacity)
            .animation(Moves.snappy(reduce: reduceMotion), value: page)
    }

    /// From the command bar's Accent colour…: that row in view.
    private func showAccent(_ reader: ScrollViewProxy) {
        guard model.setup?.atAccent == true, page == .appearance else { return }
        reader.scrollTo(AccentRow.id, anchor: .center)
    }
}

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
