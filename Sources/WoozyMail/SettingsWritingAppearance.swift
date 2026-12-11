// Visual Settings pages for Writing and Appearance, built on SettingsVisualKit.swift:
// - WritingSettings: Your Voice & Live Reply Preview card (name, casual/formal sign-offs, tone starter chips, live
//   updating email preview, Save ⌘↩ & Revert), Replies Written Ahead card (toggle + 2-card visual model selector),
//   Reply Snippets card (embedding SnippetsSettingsSection), and ResetRow.
// - AppearanceSettings: Studio Preview & Moods, Themes & Accent Colour (preserving AccentRow.id), Look & Craft
//   (LookSettings with primary pickers + Surface, Shape & Contrast disclosure card and fixedLine helper),
//   Custom Theme Colours (ThemeColourSettings disclosure card with 2×2 grid), Home Backdrop, and ResetRow.
import SwiftUI
import WoozyMailCore

// MARK: - Writing Settings

struct WritingSettings: View {
    @Bindable var model: AppModel
    @Environment(\.ink) private var ink
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focus: Field?
    @State private var previewFormal = false

    enum Field: Hashable { case name, casual, formal, style }

    var body: some View {
        let prefs = model.preferences

        VStack(alignment: .leading, spacing: Space.l) {
            voiceAndPreviewCard
            repliesAheadCard(prefs: prefs)
            snippetsCard
            ResetRow(preferences: prefs, page: .writing)
        }
    }

    // MARK: 1. Your Voice & Live Reply Preview Card

    private var voiceAndPreviewCard: some View {
        let isChanged = model.setup?.isChanged == true
        let needsRequired = !(model.setup?.canSave ?? false)

        return SettingsCardSection(
            icon: "signature",
            title: "Your voice",
            subtitle: "Replies are drafted in your name and signed the way you sign. Nothing is ever sent without your click."
        ) {
            if isChanged {
                SettingsBadgePill("Unsaved edits", icon: "pencil.circle.fill", tone: .amber)
            } else if needsRequired {
                SettingsBadgePill("Name & sign-offs required", icon: "exclamationmark.circle", tone: .amber)
            }
        } content: {
            // Name & Sign-offs
            VStack(alignment: .leading, spacing: Space.m) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text("Your name")
                        .type(.small, .semibold, role: .label)
                        .foregroundStyle(ink.secondary)
                    LineField(
                        label: "Your name",
                        text: name,
                        placeholder: "First and last name",
                        focus: $focus,
                        field: Field.name,
                        width: nil
                    )
                }

                HStack(alignment: .top, spacing: Space.m) {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text("Casual sign-off")
                            .type(.small, .semibold, role: .label)
                            .foregroundStyle(ink.secondary)
                        LineField(
                            label: "Sign-off for people you know",
                            text: casual,
                            placeholder: "Cheers, Alex C",
                            focus: $focus,
                            field: Field.casual,
                            width: nil
                        )
                        Text("Used for people you already know.")
                            .type(.tiny)
                            .foregroundStyle(ink.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text("Formal sign-off")
                            .type(.small, .semibold, role: .label)
                            .foregroundStyle(ink.secondary)
                        LineField(
                            label: "Sign-off for formal mail",
                            text: formal,
                            placeholder: "Kind Regards, Alex",
                            focus: $focus,
                            field: Field.formal,
                            width: nil
                        )
                        Text("Used for new contacts and formal threads.")
                            .type(.tiny)
                            .foregroundStyle(ink.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            VisualCardDivider()

            // How you write + 1-click tone starter chips
            VStack(alignment: .leading, spacing: Space.s) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("How you write")
                        .type(.note, .semibold)
                        .foregroundStyle(ink.primary)
                    Text("Pick a tone starter or describe your own voice in plain words.")
                        .type(.small)
                        .foregroundStyle(ink.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Flow(spacing: Space.s, lineSpacing: Space.s) {
                    ForEach(ToneStarter.all) { starter in
                        ToneStarterChip(starter: starter, active: isSelected(starter)) {
                            withAnimation(Moves.snappy(reduce: reduceMotion)) {
                                model.applyToneStarter(starter)
                            }
                        }
                    }
                }

                LineField(
                    label: "How you write",
                    text: style,
                    placeholder: "A few lines on how your emails sound",
                    focus: $focus,
                    field: Field.style,
                    width: nil,
                    style: .note,
                    lines: 3...7
                )
            }

            VisualCardDivider()

            // Live Reply Preview Card
            WritingLiveReplyPreview(
                casualSignOff: model.setup?.casual ?? "",
                formalSignOff: model.setup?.formal ?? "",
                starterID: activeStarterID,
                previewFormal: $previewFormal
            )

            // Save & Revert/Cancel actions
            HStack(alignment: .center, spacing: Space.m) {
                MailButton(
                    title: Verb.save,
                    role: .primary,
                    help: Verb.help(Verb.save, key: "Command Return")
                ) {
                    model.saveSetup()
                }
                .disabled(!canSave)
                .keyboardShortcut(.return, modifiers: .command)

                if isChanged {
                    TextButton(
                        title: "Revert",
                        tone: .quiet,
                        size: .regular,
                        help: "Back to what is saved"
                    ) {
                        model.revertSetup()
                    }
                }

                Spacer(minLength: 0)

                if canSave {
                    Text("⌘↩ to save")
                        .type(.tiny)
                        .foregroundStyle(ink.secondary)
                }
            }
            .padding(.top, Space.xs)
        }
    }

    // MARK: 2. Replies Written Ahead Card

    private func repliesAheadCard(prefs: Preferences) -> some View {
        SettingsCardSection(
            icon: "sparkles",
            title: "Replies written ahead",
            subtitle: "Prepare calm draft replies quietly in the background for mail that needs you."
        ) {
            SettingsBadgePill(
                prefs.draftsAhead ? "On" : "Off",
                icon: prefs.draftsAhead ? "checkmark.circle.fill" : "pause.circle",
                tone: prefs.draftsAhead ? .green : .neutral
            )
        } content: {
            VisualToggleRow(
                icon: "wand.and.stars",
                title: "Write replies ahead",
                subtitle: "Mail that needs you has a draft waiting when you open it — nothing is ever sent without your click.",
                on: prefs.draftsAhead,
                key: .draftsAhead
            ) {
                withAnimation(Moves.snappy(reduce: reduceMotion)) {
                    prefs.draftsAhead.toggle()
                }
            }

            VisualCardDivider()

            VStack(alignment: .leading, spacing: Space.s) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Written by")
                        .type(.note, .semibold)
                        .foregroundStyle(ink.primary)
                    Text("Choose which model drafts replies ahead and on request.")
                        .type(.small)
                        .foregroundStyle(ink.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                VisualChoiceCardGrid(
                    selection: prefs.draftWriter,
                    options: draftWriterOptions,
                    columns: 2,
                    previewHeight: 62,
                    enabled: Preferences.isWired(.draftWriter)
                ) { choice in
                    prefs.draftWriter = choice
                } graphic: { choice in
                    DraftWriterMiniDiagram(choice: choice, active: choice == prefs.draftWriter)
                }
            }
        }
    }

    // MARK: 3. Reply Snippets Card

    private var snippetsCard: some View {
        let count = model.snippets.items.count
        return SettingsCardSection(
            icon: "text.insert",
            title: "Reply snippets",
            subtitle: "Reusable blurbs kept on this Mac — insert from a reply, ⌘K, or by typing ;shortcut + space."
        ) {
            if count > 0 {
                SettingsBadgePill(count == 1 ? "1 snippet" : "\(count) snippets", tone: .neutral)
            }
        } content: {
            SnippetsSettingsSection(model: model)
                .padding(.top, -Space.xl)
        }
    }

    // MARK: Helpers & Bindings

    private var draftWriterOptions: [VisualChoiceOption<DraftWriter>] {
        [
            VisualChoiceOption(
                value: .claudeWhenAvailable,
                title: "Claude, when set up",
                subtitle: "Nuanced, full thread context",
                help: DraftWriter.claudeWhenAvailable.title
            ),
            VisualChoiceOption(
                value: .onDeviceOnly,
                title: "Only on this Mac",
                subtitle: "100% private & on-device",
                help: DraftWriter.onDeviceOnly.title
            ),
        ]
    }

    private func isSelected(_ starter: ToneStarter) -> Bool {
        let current = (model.setup?.style ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return current == starter.styleText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var activeStarterID: String? {
        ToneStarter.all.first(where: isSelected)?.id
    }

    private var canSave: Bool { (model.setup?.canSave ?? false) && (model.setup?.isChanged ?? false) }

    private var name: Binding<String> {
        Binding(get: { model.setup?.fullName ?? "" }, set: { model.setup?.fullName = $0; model.setup?.nameChanged() })
    }
    private var casual: Binding<String> {
        Binding(get: { model.setup?.casual ?? "" }, set: { model.setup?.casual = $0; model.setup?.casualTouched = true })
    }
    private var formal: Binding<String> {
        Binding(get: { model.setup?.formal ?? "" }, set: { model.setup?.formal = $0; model.setup?.formalTouched = true })
    }
    private var style: Binding<String> {
        Binding(get: { model.setup?.style ?? "" }, set: { model.setup?.style = $0 })
    }
}

// MARK: - Writing Helper Views

private struct ToneStarterChip: View {
    var starter: ToneStarter
    var active: Bool
    var action: () -> Void
    @Environment(\.ink) private var ink
    @State private var hovering = false

    var body: some View {
        let radius: CGFloat = ink.style.squareShapes ? 0 : ink.radius.compact
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let inverted = active && ink.style.selection == .inverted

        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: starter.icon)
                    .icon(IconSize.inline, .semibold)
                    .foregroundStyle(inverted ? ink.paper : (active ? ink.accentGlyph : ink.secondary))
                    .accessibilityHidden(true)
                Text(starter.title)
                    .type(.small, active ? .semibold : .medium, role: .label)
                    .foregroundStyle(inverted ? ink.paper : (active || hovering ? ink.primary : ink.secondary))
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background {
                let fill: Color = {
                    if inverted { return ink.primary }
                    if ink.style.controls == .lined { return hovering ? ink.hover : .clear }
                    if active {
                        return ink.style.outline != nil ? ink.selection : ink.accent.opacity(ink.isDark ? 0.22 : 0.12)
                    }
                    return hovering ? ink.hover : ink.wash.opacity(0.65)
                }()
                shape.fill(fill)
            }
            .overlay {
                if active && !inverted {
                    shape.strokeBorder(ink.choiceMark, lineWidth: Stroke.focus)
                } else if let outline = ink.style.outline {
                    shape.strokeBorder(outline.colour, lineWidth: min(outline.width, 1.5))
                } else {
                    shape.strokeBorder(
                        hovering ? ink.secondary.opacity(0.55) : ink.rule,
                        lineWidth: ink.increaseContrast || ink.style.controls == .lined ? Stroke.outline : ink.hairline
                    )
                }
            }
            .contentShape(shape)
            .animation(Moves.hover, value: hovering)
        }
        .buttonStyle(FaceStyle(radius: radius))
        .onHover { hovering = $0 }
        .help("Apply the \(starter.title.lowercased()) writing tone")
        .accessibilityLabel("\(starter.title) tone")
        .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
    }
}

private struct WritingLiveReplyPreview: View {
    var casualSignOff: String
    var formalSignOff: String
    var starterID: String?
    @Binding var previewFormal: Bool
    @Environment(\.ink) private var ink
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let radius: CGFloat = ink.style.squareShapes ? 0 : ink.radius.control
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let casualClean = casualSignOff.trimmingCharacters(in: .whitespacesAndNewlines)
        let formalClean = formalSignOff.trimmingCharacters(in: .whitespacesAndNewlines)
        let casualDisplay = SetupState.twoLines(casualClean.isEmpty ? "Cheers, You" : casualClean)
        let formalDisplay = SetupState.twoLines(formalClean.isEmpty ? "Kind Regards, You" : formalClean)
        let activeSignOff = previewFormal ? formalDisplay : casualDisplay

        VStack(alignment: .leading, spacing: Space.s) {
            // Header row + Casual/Formal switcher
            HStack(alignment: .center, spacing: Space.s) {
                HStack(spacing: 6) {
                    Image(systemName: "envelope.open")
                        .icon(IconSize.inline, .semibold)
                        .foregroundStyle(ink.accentGlyph)
                        .accessibilityHidden(true)
                    Text("Live reply preview")
                        .type(.note, .semibold)
                        .foregroundStyle(ink.primary)
                }
                Spacer(minLength: Space.s)
                HStack(spacing: 4) {
                    previewModePill(title: "Casual", active: !previewFormal) {
                        withAnimation(Moves.snappy(reduce: reduceMotion)) { previewFormal = false }
                    }
                    previewModePill(title: "Formal", active: previewFormal) {
                        withAnimation(Moves.snappy(reduce: reduceMotion)) { previewFormal = true }
                    }
                }
            }

            // Realistic mini email card
            VStack(alignment: .leading, spacing: Space.s) {
                HStack(spacing: 6) {
                    Text("Re: Friday launch deck")
                        .type(.small, .semibold)
                        .foregroundStyle(ink.primary)
                        .lineLimit(1)
                    Text("· To \(previewFormal ? "Dr. Elena Brooks" : "Maya Lin")")
                        .type(.small)
                        .foregroundStyle(ink.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    SettingsBadgePill("Draft ready", tone: .green)
                }

                Rectangle()
                    .fill(ink.rule)
                    .frame(height: ink.hairline)
                    .accessibilityHidden(true)

                Text(sampleBody(for: starterID, formal: previewFormal))
                    .type(.note)
                    .foregroundStyle(ink.primary)
                    .fixedSize(horizontal: false, vertical: true)

                Text(activeSignOff)
                    .type(.note, .medium)
                    .foregroundStyle(ink.accentText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
            .padding(Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if ink.style.cards != .ruled {
                    shape.fill(ink.paper)
                }
            }
            .overlay {
                if let outline = ink.style.outline {
                    shape.strokeBorder(outline.colour, lineWidth: min(outline.width, 1.5))
                } else {
                    shape.strokeBorder(ink.rule, lineWidth: ink.increaseContrast ? Stroke.outline : ink.hairline)
                }
            }

            // Side-by-side live casual & formal sign-off summary
            HStack(spacing: Space.s) {
                signOffSummaryChip(
                    label: "Casual",
                    value: SetupState.oneLine(casualDisplay),
                    active: !previewFormal
                ) {
                    withAnimation(Moves.snappy(reduce: reduceMotion)) { previewFormal = false }
                }
                signOffSummaryChip(
                    label: "Formal",
                    value: SetupState.oneLine(formalDisplay),
                    active: previewFormal
                ) {
                    withAnimation(Moves.snappy(reduce: reduceMotion)) { previewFormal = true }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Live reply preview")
    }

    private func previewModePill(title: String, active: Bool, action: @escaping () -> Void) -> some View {
        let radius: CGFloat = ink.style.squareShapes ? 0 : ink.radius.compact
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return Button(action: action) {
            Text(title)
                .type(.tiny, active ? .semibold : .medium, role: .label)
                .foregroundStyle(active ? ink.onAccent : ink.secondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background {
                    shape.fill(active ? ink.accent : ink.wash.opacity(0.65))
                }
                .overlay {
                    if !active {
                        shape.strokeBorder(ink.rule, lineWidth: ink.hairline)
                    }
                }
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
    }

    private func signOffSummaryChip(label: String, value: String, active: Bool, action: @escaping () -> Void) -> some View {
        let radius: CGFloat = ink.style.squareShapes ? 0 : ink.radius.compact
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return Button(action: action) {
            HStack(spacing: 6) {
                Text(label)
                    .type(.tiny, .semibold, role: .label)
                    .foregroundStyle(active ? ink.accentText : ink.secondary)
                Text(value)
                    .type(.small, active ? .medium : .regular)
                    .foregroundStyle(ink.primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Space.s)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if ink.style.controls != .lined {
                    shape.fill(active ? ink.selection.opacity(0.6) : ink.wash.opacity(0.4))
                }
            }
            .overlay {
                shape.strokeBorder(
                    active ? ink.choiceMark.opacity(0.75) : ink.rule,
                    lineWidth: active ? Stroke.outline : ink.hairline
                )
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(label) sign-off: \(value)")
        .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
    }

    private func sampleBody(for starterID: String?, formal: Bool) -> String {
        let greeting = formal ? "Hi Elena," : "Hi Maya,"
        switch starterID {
        case "direct-crisp":
            return "\(greeting)\n\nYes, I'll review the deck and send notes by 2 pm today."
        case "friendly-detailed":
            return "\(greeting)\n\nThanks for pulling the deck together! I'll go through the launch slides this afternoon and send over my comments before 2 pm so we have plenty of buffer before 3."
        case "formal-polished":
            return "\(greeting)\n\nThank you for sharing the Friday launch deck. I will review the presentation this afternoon and provide my feedback prior to 2:00 pm."
        default:
            return "\(greeting)\n\nSounds good — I'll look through the deck this afternoon and send notes before 2 pm."
        }
    }
}

private struct DraftWriterMiniDiagram: View {
    var choice: DraftWriter
    var active: Bool
    @Environment(\.ink) private var ink

    var body: some View {
        let badgeColor = active ? ink.accentGlyph : ink.secondary
        switch choice {
        case .claudeWhenAvailable:
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: ink.style.squareShapes ? 0 : 7, style: .continuous)
                        .fill(active ? ink.accent.opacity(ink.isDark ? 0.24 : 0.14) : ink.wash)
                        .frame(width: 34, height: 34)
                    Image(systemName: "sparkles")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(badgeColor)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Capsule().fill(ink.primary.opacity(active ? 0.85 : 0.55)).frame(width: 68, height: 3.5)
                    Capsule().fill(ink.secondary.opacity(0.45)).frame(width: 92, height: 3)
                    HStack(spacing: 4) {
                        Capsule().fill(active ? ink.accent : ink.secondary.opacity(0.45)).frame(width: 24, height: 3)
                        Capsule().fill(ink.secondary.opacity(0.35)).frame(width: 44, height: 3)
                    }
                }
            }
            .padding(.horizontal, Space.m)
            .accessibilityHidden(true)

        case .onDeviceOnly:
            HStack(spacing: 10) {
                ZStack(alignment: .bottomTrailing) {
                    RoundedRectangle(cornerRadius: ink.style.squareShapes ? 0 : 7, style: .continuous)
                        .fill(active ? ink.green.opacity(ink.isDark ? 0.24 : 0.14) : ink.wash)
                        .frame(width: 34, height: 34)
                    Image(systemName: "laptopcomputer")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(active ? ink.green : ink.secondary)
                        .frame(width: 34, height: 34)
                    Image(systemName: "lock.fill")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(ink.paper)
                        .padding(3)
                        .background(Circle().fill(active ? ink.green : ink.secondary))
                        .offset(x: 3, y: 3)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Capsule().fill(ink.primary.opacity(active ? 0.85 : 0.55)).frame(width: 62, height: 3.5)
                    Capsule().fill(ink.secondary.opacity(0.45)).frame(width: 84, height: 3)
                    HStack(spacing: 4) {
                        Circle().fill(active ? ink.green : ink.secondary.opacity(0.5)).frame(width: 5, height: 5)
                        Capsule().fill(ink.secondary.opacity(0.45)).frame(width: 48, height: 3)
                    }
                }
            }
            .padding(.horizontal, Space.m)
            .accessibilityHidden(true)
        }
    }
}

// MARK: - Appearance Settings

struct AppearanceSettings: View {
    @Bindable var model: AppModel
    @Environment(\.ink) private var ink

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            // 1. Studio Preview & Moods
            SettingsCardSection(
                icon: "macwindow",
                title: "Studio preview & moods",
                subtitle: "See changes live, or pick a curated mood preset to set theme and craft together."
            ) {
                SettingsBadgePill(model.theme.name, tone: .accent)
            } content: {
                AppearanceLivePreview(model: model)
                MoodPresetStrip(model: model)
            }

            // 2. Themes & Accent Colour
            SettingsCardSection(
                icon: "paintpalette",
                title: "Themes & accent colour",
                subtitle: "Choose a theme, then optionally pick one accent colour across every theme."
            ) {
                ThemePicker(model: model)

                VisualCardDivider()

                VStack(alignment: .leading, spacing: Space.s) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Accent colour")
                            .type(.note, .semibold)
                            .foregroundStyle(ink.primary)
                        Text("One accent colour for every theme, adjusted automatically to stay readable.")
                            .type(.small)
                            .foregroundStyle(ink.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    AccentRow(model: model)
                }
                .id(AccentRow.id)
            }

            // 3. Look & Craft
            LookSettings(model: model)

            // 4. Custom Theme Colours
            ThemeColourSettings(model: model)

            // 5. Home Backdrop (only where there is a folder to keep a picture in: never in the demo)
            if model.homePictures != nil, model.showsHome {
                homeBackdropCard
            }

            // 6. Reset tab
            ResetRow(preferences: model.preferences, page: .appearance)
        }
    }

    private var homeBackdropCard: some View {
        SettingsCardSection(
            icon: "photo.on.rectangle.angled",
            title: "Home backdrop",
            subtitle: "Lay your daily Home screen on a personal photo or your Mac's desktop wallpaper."
        ) {
            VisualActionRow(
                icon: "photo",
                title: "Home picture",
                subtitle: model.homePicture == nil
                    ? "Copied into Woozy Mail's folder and softly blurred under a readable veil."
                    : "Showing your custom Home picture."
            ) {
                HomePictureRow(model: model)
            }

            if model.homePicture == nil {
                VisualCardDivider(inset: 40)
                VisualToggleRow(
                    icon: "desktopcomputer",
                    title: "Desktop wallpaper",
                    subtitle: "Home lies on your Mac's desktop picture, softly blurred. Off, the theme's colour.",
                    on: model.usesWallpaper
                ) {
                    model.setUsesWallpaper(!model.usesWallpaper)
                }
            }
        }
    }
}

// MARK: - Custom Theme Colours

/// Colours of your own on the theme worn: background, panels, text and accent, wrapped in a collapsible card
/// that opens automatically when snapshots render or when colours are already customised.
struct ThemeColourSettings: View {
    @Bindable var model: AppModel
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot

    var body: some View {
        let modeName = ink.askedDark ? "dark" : "light"
        let customized = !model.colours(dark: ink.askedDark).isEmpty

        VisualDisclosureCard(
            icon: "eyedropper",
            title: "Custom theme colours",
            subtitle: "Override \(model.theme.name)'s background, panels, text, and accent in \(modeName).",
            initiallyExpanded: isSnapshot || customized
        ) {
            Text("Customise \(model.theme.name) in \(modeName). Text is nudged lighter or darker only as far as needed to stay readable.")
                .type(.small)
                .foregroundStyle(ink.secondary)
                .fixedSize(horizontal: false, vertical: true)

            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: Space.m),
                    GridItem(.flexible(), spacing: Space.m),
                ],
                spacing: Space.m
            ) {
                ForEach(ThemeColours.Role.allCases, id: \.self) { role in
                    ThemeColourCard(model: model, role: role)
                }
            }

            ThemeColoursReset(model: model)
        }
    }
}

// MARK: - Look & Craft

/// The Look: primary quick pickers (Appearance, Font, Text size) stay visible in a clean card while deeper craft
/// controls (Surface, Selection, Depth, Corners, List dividers, Increase contrast) live in a progressive disclosure card.
struct LookSettings: View {
    @Bindable var model: AppModel
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot
    @Environment(\.colorSchemeContrast) private var systemContrast
    @Environment(\.forceIncreaseContrast) private var forcedContrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let prefs = model.preferences
        let name = model.theme.name
        let darkTheme = ink.fixes(.appearance)
        let ownShapes = ink.fixes(.corners)
        let ownSurface = ink.fixes(.surface)
        let ownSelection = ink.fixes(.selection)
        let macContrast = systemContrast == .increased || forcedContrast
        let hasCustomCraft = prefs.surface != .theme
            || prefs.selection != .theme
            || prefs.depth != .theme
            || prefs.corners != .theme
            || prefs.dividers != .theme
            || prefs.increaseContrast

        VStack(alignment: .leading, spacing: Space.l) {
            SettingsCardSection(
                icon: "textformat.size",
                title: "Look & Craft",
                subtitle: "Appearance mode, typeface, and reading scale."
            ) {
                VStack(alignment: .leading, spacing: Space.l) {
                    VisualControlGroup(
                        title: "Appearance",
                        fixedNote: darkTheme ? "Always dark in \(name)" : nil,
                        enabled: !darkTheme
                    ) {
                        AppearanceVisualPicker(selection: darkTheme ? .dark : prefs.appearance) { choice in
                            withAnimation(Moves.snappy(reduce: reduceMotion)) { prefs.appearance = choice }
                        }
                    }

                    VisualControlGroup(title: "Font") {
                        FontVisualPicker(selection: prefs.font) { choice in
                            withAnimation(Moves.snappy(reduce: reduceMotion)) { prefs.font = choice }
                        }
                    }

                    VisualControlGroup(title: "Text size") {
                        TextSizeVisualPicker(selection: prefs.textSize) { choice in
                            withAnimation(Moves.snappy(reduce: reduceMotion)) { prefs.textSize = choice }
                        }
                    }
                }
            }

            VisualDisclosureCard(
                icon: "square.3.layers.3d",
                title: "Surface, Shape & Contrast",
                subtitle: "Surface finish, row selection, depth, corners, list dividers, and contrast.",
                initiallyExpanded: isSnapshot || hasCustomCraft
            ) {
                VStack(alignment: .leading, spacing: Space.l) {
                    VisualControlGroup(
                        title: "Surface",
                        fixedNote: ownSurface ? "Set by \(name)" : nil,
                        enabled: !ownSurface
                    ) {
                        SurfaceVisualPicker(selection: ownSurface ? .theme : prefs.surface) { choice in
                            withAnimation(Moves.snappy(reduce: reduceMotion)) { prefs.surface = choice }
                        }
                    }

                    VisualControlGroup(
                        title: "Selection",
                        fixedNote: ownSelection ? "Set by \(name)" : nil,
                        enabled: !ownSelection
                    ) {
                        SelectionVisualPicker(selection: ownSelection ? .theme : prefs.selection) { choice in
                            withAnimation(Moves.snappy(reduce: reduceMotion)) { prefs.selection = choice }
                        }
                    }

                    VisualControlGroup(title: "Depth") {
                        DepthVisualPicker(selection: prefs.depth) { choice in
                            withAnimation(Moves.snappy(reduce: reduceMotion)) { prefs.depth = choice }
                        }
                    }

                    VisualControlGroup(
                        title: "Corners",
                        fixedNote: ownShapes ? "Square shapes in \(name)" : nil,
                        enabled: !ownShapes
                    ) {
                        CornersVisualPicker(selection: ownShapes ? .theme : prefs.corners) { choice in
                            withAnimation(Moves.snappy(reduce: reduceMotion)) { prefs.corners = choice }
                        }
                    }

                    VisualControlGroup(title: "List dividers") {
                        DividersVisualPicker(selection: prefs.dividers) { choice in
                            withAnimation(Moves.snappy(reduce: reduceMotion)) { prefs.dividers = choice }
                        }
                    }

                    ContrastVisualCard(on: macContrast || prefs.increaseContrast, macForced: macContrast) {
                        withAnimation(Moves.snappy(reduce: reduceMotion)) { prefs.increaseContrast.toggle() }
                    }
                }
            }
        }
    }

    /// The one plain line saying which rows are decided elsewhere (by the theme, or the Mac's Increase Contrast), or nil.
    static func fixedLine(name: String, dark: Bool, shapes: Bool, blocks: Bool = false, macContrast: Bool) -> String? {
        var traits: [String] = []
        if dark { traits.append("is always dark") }
        if shapes { traits.append("draws its own shapes") }
        if blocks { traits.append("prints its own surfaces") }
        let theme: String? = traits.isEmpty ? nil : "\(name) \(traits.joined(separator: " and "))."
        let mac: String? = macContrast ? "Increase contrast is on for every app in the Mac's Accessibility settings." : nil
        let words = [theme, mac].compactMap { $0 }
        return words.isEmpty ? nil : words.joined(separator: " ")
    }
}
