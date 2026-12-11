// Anchored floating Label Picker popover with instant search, checkboxes, keyboard navigation, and inline create + color swatch picker.
import SwiftUI
import WoozyMailCore

/// Where the floating Label Picker hangs: bounds of what opened it, keyed by thread key ("toolbar" / "bar" in ReadingPane).
struct LabelPickerAnchorKey: PreferenceKey {
    static let defaultValue: [String: Anchor<CGRect>] = [:]
    static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) {
        value.merge(nextValue()) { _, new in new }
    }
}

/// Anchored floating Label Picker card: instant search, keyboard navigation, checkboxes, and inline create with 12-swatch palette.
struct MailLabelPicker: View {
    @Bindable var model: AppModel
    var threadKey: String
    static let width: CGFloat = 264

    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var hoveredIndex: Int?
    @State private var hoveredSuggestionKey: String?

    @FocusState private var searchFocused: Bool
    @FocusState private var createNameFocused: Bool

    private var row: InboxRow? { model.row(threadKey) }

    private var accountLabels: [MailLabel] { model.labelPickerAccountLabels }

    private var trimmedQuery: String {
        model.labelPicker.query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var filteredLabels: [MailLabel] { model.labelPickerFilteredLabels }

    private var unappliedSuggestions: [(MailLabel, SuggestedLabel)] {
        guard trimmedQuery.isEmpty, let row else { return [] }
        return model.suggestedLabels(for: row)
    }

    private var showsCreateQueryRow: Bool { model.labelPickerShowsCreateQueryRow }

    private var appliedIDs: Set<String> {
        Set(row?.thread.labelIDs ?? [])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            header
            if model.labelPicker.creating {
                inlineCreateForm
                    .transition(Moves.view(reduce: reduceMotion))
            } else {
                searchField
                Rectangle().fill(ink.rule).frame(height: ink.hairline).padding(.horizontal, 6)
                labelList
                Rectangle().fill(ink.rule).frame(height: ink.hairline).padding(.horizontal, 6)
                footerCreateButton
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 6)
        .frame(width: Self.width, alignment: .leading)
        .elevation(.floating, radius: ink.radius.box)
        .animation(Moves.snappy(reduce: reduceMotion), value: model.labelPicker.creating)
        .onAppear {
            if !isSnapshot {
                DispatchQueue.main.async { searchFocused = true }
            }
        }
        .onChange(of: model.labelPicker.query) { _, _ in
            model.labelPicker.selection = 0
        }
        .onChange(of: model.labelPicker.creating) { _, isCreating in
            guard !isSnapshot else { return }
            DispatchQueue.main.async {
                if isCreating {
                    createNameFocused = true
                } else {
                    searchFocused = true
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Labels")
    }

    private var header: some View {
        SectionHeader(title: model.labelPicker.creating ? "New label" : "Labels") {
            IconButton(icon: "xmark", label: "Close", help: "Close, Esc") {
                model.closeLabelPicker()
            }
            .padding(.trailing, -Space.xs)
        }
        .padding(.top, -Space.xl)
        .padding(.leading, 8)
    }

    private var searchField: some View {
        HStack(spacing: Space.xs) {
            Image(systemName: "magnifyingglass")
                .icon(IconSize.inline)
                .foregroundStyle(ink.secondary)
                .accessibilityHidden(true)
            if isSnapshot {
                Text(model.labelPicker.query.isEmpty ? "Search or create label…" : model.labelPicker.query)
                    .type(.note)
                    .foregroundStyle(model.labelPicker.query.isEmpty ? ink.secondary : ink.primary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                TextField(text: $model.labelPicker.query, prompt: Text("Search or create label…").foregroundStyle(ink.secondary)) {
                    Text("Search labels")
                }
                .textFieldStyle(.plain)
                .type(.note)
                .foregroundStyle(ink.primary)
                .focused($searchFocused)
                .accessibilityLabel("Search or create label")
            }
            if !model.labelPicker.query.isEmpty {
                Button { model.labelPicker.query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .icon(IconSize.inline)
                        .foregroundStyle(ink.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .well(focused: searchFocused)
        .padding(.horizontal, 6)
    }

    @ViewBuilder
    private var labelList: some View {
        let items = filteredLabels
        let suggestions = unappliedSuggestions
        let applied = appliedIDs
        if items.isEmpty && suggestions.isEmpty && !showsCreateQueryRow {
            Text(accountLabels.isEmpty ? "No labels yet." : "No matching labels.")
                .type(.note)
                .foregroundStyle(ink.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, Space.s)
        } else {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 2) {
                    if !suggestions.isEmpty {
                        HStack(spacing: 4) {
                            Image(systemName: "sparkles")
                                .icon(9, .medium)
                                .foregroundStyle(ink.secondary)
                                .accessibilityHidden(true)
                            Text("Suggested")
                                .type(.tiny, .semibold, role: .label)
                                .foregroundStyle(ink.secondary)
                        }
                        .padding(.horizontal, 8)
                        .padding(.top, 2)
                        .padding(.bottom, 1)

                        ForEach(suggestions, id: \.0.key) { label, suggestion in
                            suggestedRow(label: label, suggestion: suggestion)
                        }

                        if !items.isEmpty || showsCreateQueryRow {
                            Rectangle()
                                .fill(ink.rule)
                                .frame(height: ink.hairline)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                        }
                    }

                    ForEach(Array(items.enumerated()), id: \.element.key) { index, label in
                        let checked = applied.contains(label.id)
                        let active = model.labelPicker.selection == index || hoveredIndex == index
                        Button {
                            Task { await model.toggleLabel(label, on: threadKey) }
                        } label: {
                            HStack(spacing: Space.s) {
                                Image(systemName: checked ? "checkmark.square.fill" : "square")
                                    .icon(IconSize.control, .medium)
                                    .foregroundStyle(checked ? ink.accent : ink.secondary)
                                    .accessibilityHidden(true)
                                Dot(color: MailLabelColor.resolve(label.colorHex, ink: ink), size: 8)
                                Text(label.name)
                                    .type(.note, checked ? .medium : .regular)
                                    .foregroundStyle(ink.primary)
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                if label.isLocalOnly {
                                    Text("Local")
                                        .type(.tiny, .medium, role: .label)
                                        .foregroundStyle(ink.secondary)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(
                                            RoundedRectangle(cornerRadius: ink.style.squareShapes ? 0 : 999, style: .continuous)
                                                .fill(ink.wash)
                                        )
                                }
                            }
                            .padding(.horizontal, 8)
                            .frame(minHeight: 30)
                            .background(
                                RoundedRectangle(cornerRadius: ink.radius.compact, style: .continuous)
                                    .fill(active ? ink.wash : .clear)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(RowPressStyle(radius: ink.radius.compact))
                        .onHover { inside in
                            if inside {
                                hoveredIndex = index
                                model.labelPicker.selection = index
                            } else if hoveredIndex == index {
                                hoveredIndex = nil
                            }
                        }
                        .accessibilityLabel("\(label.name), \(checked ? "checked" : "unchecked")")
                    }

                    if showsCreateQueryRow {
                        let createIdx = items.count
                        let active = model.labelPicker.selection == createIdx || hoveredIndex == createIdx
                        Button {
                            model.openLabelPickerCreate(prefill: trimmedQuery)
                        } label: {
                            HStack(spacing: Space.s) {
                                Image(systemName: "plus")
                                    .icon(IconSize.inline, .semibold)
                                    .foregroundStyle(ink.accentText)
                                    .accessibilityHidden(true)
                                Text("Create \"\(trimmedQuery)\"")
                                    .type(.note, .medium)
                                    .foregroundStyle(ink.accentText)
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(.horizontal, 8)
                            .frame(minHeight: 30)
                            .background(
                                RoundedRectangle(cornerRadius: ink.radius.compact, style: .continuous)
                                    .fill(active ? ink.wash : .clear)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(RowPressStyle(radius: ink.radius.compact))
                        .onHover { inside in
                            if inside {
                                hoveredIndex = createIdx
                                model.labelPicker.selection = createIdx
                            } else if hoveredIndex == createIdx {
                                hoveredIndex = nil
                            }
                        }
                    }
                }
                .padding(.horizontal, 2)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: suggestions.isEmpty ? 210 : 256)
        }
    }

    private func suggestedRow(label: MailLabel, suggestion: SuggestedLabel) -> some View {
        let pct = Int((suggestion.confidence * 100).rounded())
        let hovering = hoveredSuggestionKey == label.key
        let badgeRadius: CGFloat = ink.style.squareShapes ? 0 : 999
        let badgeShape = RoundedRectangle(cornerRadius: badgeRadius, style: .continuous)
        return HStack(spacing: Space.xs) {
            Button {
                Task { await model.acceptSuggestedLabel(label, on: threadKey) }
            } label: {
                HStack(spacing: Space.s) {
                    Image(systemName: "plus")
                        .icon(IconSize.inline, .semibold)
                        .foregroundStyle(ink.accentText)
                        .frame(width: 14)
                        .accessibilityHidden(true)
                    Dot(color: MailLabelColor.resolve(label.colorHex, ink: ink), size: 8)
                    Text(label.name)
                        .type(.note, .medium)
                        .foregroundStyle(ink.primary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text("\(pct)%")
                        .type(.tiny, .medium, role: .label)
                        .monospacedDigit()
                        .foregroundStyle(ink.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background {
                            if ink.style.controls != .lined {
                                badgeShape.fill(ink.wash)
                            }
                        }
                        .overlay {
                            if ink.style.controls == .lined || ink.increaseContrast {
                                badgeShape.strokeBorder(ink.rule, lineWidth: Stroke.outline)
                            }
                        }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Suggested by AI (\(pct)%) · Click to apply")
            .accessibilityLabel("Apply suggested label \(label.name), \(pct)% confidence")

            Button {
                Task { await model.dismissSuggestedLabel(label, on: threadKey) }
            } label: {
                Image(systemName: "xmark")
                    .icon(9, .semibold)
                    .foregroundStyle(hovering ? ink.primary : ink.secondary)
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Dismiss suggestion")
            .accessibilityLabel("Dismiss suggestion \(label.name)")
        }
        .padding(.horizontal, 8)
        .frame(minHeight: 30)
        .background(
            RoundedRectangle(cornerRadius: ink.radius.compact, style: .continuous)
                .fill(hovering && ink.style.controls != .lined ? ink.wash : .clear)
        )
        .overlay {
            if hovering && ink.style.controls == .lined {
                RoundedRectangle(cornerRadius: ink.radius.compact, style: .continuous)
                    .strokeBorder(ink.rule, lineWidth: Stroke.outline)
            }
        }
        .onHover { inside in
            if inside {
                hoveredSuggestionKey = label.key
            } else if hoveredSuggestionKey == label.key {
                hoveredSuggestionKey = nil
            }
        }
    }

    private var footerCreateButton: some View {
        Button {
            model.openLabelPickerCreate(prefill: trimmedQuery)
        } label: {
            HStack(spacing: Space.xs) {
                Image(systemName: "plus")
                    .icon(IconSize.inline, .semibold)
                    .accessibilityHidden(true)
                Text("New label")
                    .type(.note, .medium, role: .label)
                Spacer(minLength: 0)
            }
            .foregroundStyle(ink.accentText)
            .padding(.horizontal, 8)
            .frame(minHeight: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle(radius: ink.radius.compact))
        .padding(.horizontal, 2)
    }

    private var inlineCreateForm: some View {
        let canSubmit = !model.labelPicker.saving && !model.labelPicker.newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack(alignment: .leading, spacing: Space.s) {
            if isSnapshot {
                Text(model.labelPicker.newName.isEmpty ? "Label name" : model.labelPicker.newName)
                    .type(.note)
                    .foregroundStyle(model.labelPicker.newName.isEmpty ? ink.secondary : ink.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .well(focused: true)
            } else {
                TextField(text: $model.labelPicker.newName, prompt: Text("Label name").foregroundStyle(ink.secondary)) {
                    Text("Label name")
                }
                .textFieldStyle(.plain)
                .type(.note)
                .foregroundStyle(ink.primary)
                .focused($createNameFocused)
                .well(focused: createNameFocused, bad: model.labelPicker.createError != nil)
                .onChange(of: model.labelPicker.newName) { _, _ in
                    if model.labelPicker.createError != nil { model.labelPicker.createError = nil }
                }
            }

            MailLabelSwatchGrid(selectedHex: $model.labelPicker.newColorHex)

            if let createError = model.labelPicker.createError {
                Text(createError)
                    .type(.tiny)
                    .foregroundStyle(ink.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: Space.s) {
                TextButton(title: Verb.cancel, tone: .quiet) {
                    model.cancelLabelPickerCreate()
                }
                Spacer(minLength: 0)
                MailButton(title: model.labelPicker.saving ? "Creating…" : "Create & apply", role: .primary, size: .compact, busy: model.labelPicker.saving) {
                    Task { await model.submitLabelPickerCreate() }
                }
                .disabled(!canSubmit)
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 2)
    }
}

/// 12-swatch curated color grid (2 rows x 6) shared across label create and edit forms.
struct MailLabelSwatchGrid: View {
    @Binding var selectedHex: String
    @Environment(\.ink) private var ink

    private let columns = Array(repeating: GridItem(.flexible(), spacing: Space.s), count: 6)

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ink.style.squareShapes ? 0 : 999, style: .continuous)
        LazyVGrid(columns: columns, spacing: Space.s) {
            ForEach(MailLabelPalette.swatches) { swatch in
                let selected = selectedHex.lowercased() == swatch.hex.lowercased()
                let fill = MailLabelColor.resolve(swatch.hex, ink: ink)
                let checkColor = MailLabelColor.resolve(swatch.gmailTextHex, ink: ink)
                Button {
                    selectedHex = swatch.hex
                } label: {
                    ZStack {
                        shape
                            .fill(fill)
                            .frame(width: 24, height: 24)
                        if selected {
                            Image(systemName: "checkmark")
                                .icon(10, .bold)
                                .foregroundStyle(checkColor)
                                .accessibilityHidden(true)
                        }
                    }
                    .padding(2)
                    .overlay {
                        if selected {
                            shape.strokeBorder(ink.choiceMark, lineWidth: Stroke.focus)
                        } else if let outline = ink.style.outline {
                            shape.strokeBorder(outline.colour, lineWidth: min(outline.width, 1))
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(swatch.name)
                .accessibilityLabel("\(swatch.name) colour")
                .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            }
        }
    }
}

/// Shared opt-in AI auto-apply toggle and optional matching rule input for label create/edit popovers across all 20 themes.
private struct MailLabelAIRuleFields: View {
    @Binding var autoApply: Bool
    @Binding var aiRule: String
    var onSubmit: () -> Void

    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot
    @FocusState private var ruleFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Rectangle()
                .fill(ink.rule)
                .frame(height: ink.hairline)

            VStack(alignment: .leading, spacing: 3) {
                SwitchToggle(title: "Auto-apply with AI", on: autoApply) {
                    autoApply.toggle()
                }
                Text("Auto-apply at ≥85% confidence (e.g. Jev); lower confidence shows a 1-click suggestion.")
                    .type(.tiny)
                    .foregroundStyle(ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("AI matching rule (optional)")
                    .type(.tiny, .medium, role: .label)
                    .foregroundStyle(ink.secondary)
                if isSnapshot {
                    Text(aiRule.isEmpty ? "e.g. Invoices, receipts, or billing notices" : aiRule)
                        .type(.note)
                        .foregroundStyle(aiRule.isEmpty ? ink.secondary : ink.primary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .well(focused: false)
                } else {
                    TextField(
                        text: $aiRule,
                        prompt: Text("e.g. Invoices, receipts, or billing notices").foregroundStyle(ink.secondary)
                    ) {
                        Text("AI matching rule (optional)")
                    }
                    .textFieldStyle(.plain)
                    .type(.note)
                    .foregroundStyle(ink.primary)
                    .focused($ruleFocused)
                    .onSubmit { onSubmit() }
                    .well(focused: ruleFocused)
                    .onChange(of: aiRule) { _, newValue in
                        if newValue.count > MailLabelAI.maxRuleLength {
                            aiRule = String(newValue.prefix(MailLabelAI.maxRuleLength))
                        }
                    }
                    .accessibilityLabel("AI matching rule (optional)")
                }
            }
        }
    }
}

/// Popover for creating a new label directly from the sidebar `MailLabelsSection` `+` button.
struct MailLabelCreatePopover: View {
    @Bindable var model: AppModel
    @Binding var isPresented: Bool
    @Environment(\.ink) private var ink

    @State private var name = ""
    @State private var colorHex: String = MailLabelPalette.swatches[7].hex
    @State private var autoApply = false
    @State private var aiRule = ""
    @State private var error: String?
    @State private var saving = false
    @FocusState private var focused: Bool

    var body: some View {
        let canSave = !saving && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        VStack(alignment: .leading, spacing: Space.m) {
            Text("New label")
                .type(.body, .semibold)
                .foregroundStyle(ink.primary)
            TextField(text: $name, prompt: Text("Label name").foregroundStyle(ink.secondary)) {
                Text("Label name")
            }
            .textFieldStyle(.plain)
            .type(.note)
            .foregroundStyle(ink.primary)
            .focused($focused)
            .onSubmit { Task { await save() } }
            .well(focused: focused, bad: error != nil)
            .onChange(of: name) { _, _ in if error != nil { error = nil } }

            MailLabelSwatchGrid(selectedHex: $colorHex)

            MailLabelAIRuleFields(autoApply: $autoApply, aiRule: $aiRule) {
                Task { await save() }
            }

            if let error {
                Text(error)
                    .type(.tiny)
                    .foregroundStyle(ink.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: Space.s) {
                TextButton(title: Verb.cancel, tone: .quiet) { isPresented = false }
                Spacer(minLength: 0)
                MailButton(title: saving ? "Creating…" : "Create", role: .primary, size: .compact, busy: saving) {
                    Task { await save() }
                }
                .disabled(!canSave)
            }
        }
        .padding(Space.m)
        .frame(width: 276)
        .background(ink.surface)
        .presentationBackground(ink.surface)
        .environment(\.colorScheme, ink.isDark ? .dark : .light)
        .onAppear { DispatchQueue.main.async { focused = true } }
    }

    private func save() async {
        guard !saving else { return }
        do {
            let clean = try MailLabelSafety.validateLabelName(name)
            saving = true
            error = nil
            defer { saving = false }
            let created = try await model.createAndApplyLabel(name: clean, colorHex: colorHex, on: nil)
            let cleanRule = MailLabelAI.validateRule(aiRule)
            if autoApply || cleanRule != nil {
                _ = try await model.setLabelAIRule(created, autoApply: autoApply, aiRule: cleanRule)
            }
            isPresented = false
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Popover for renaming, recoloring, or configuring AI auto-apply rules on an existing label from `MailLabelsSection`'s context menu.
struct MailLabelEditPopover: View {
    @Bindable var model: AppModel
    var label: MailLabel
    @Environment(\.ink) private var ink

    @State private var name: String
    @State private var colorHex: String
    @State private var autoApply: Bool
    @State private var aiRule: String
    @State private var error: String?
    @State private var saving = false
    @FocusState private var focused: Bool

    init(model: AppModel, label: MailLabel) {
        self.model = model
        self.label = label
        _name = State(initialValue: label.name)
        _colorHex = State(initialValue: MailLabelPalette.nearestSwatch(for: label.colorHex)?.hex ?? MailLabelPalette.swatches[7].hex)
        _autoApply = State(initialValue: label.autoApply)
        _aiRule = State(initialValue: label.aiRule ?? "")
    }

    var body: some View {
        let canSave = !saving && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        VStack(alignment: .leading, spacing: Space.m) {
            Text("Edit label")
                .type(.body, .semibold)
                .foregroundStyle(ink.primary)
            TextField(text: $name, prompt: Text("Label name").foregroundStyle(ink.secondary)) {
                Text("Label name")
            }
            .textFieldStyle(.plain)
            .type(.note)
            .foregroundStyle(ink.primary)
            .focused($focused)
            .onSubmit { Task { await save() } }
            .well(focused: focused, bad: error != nil)
            .onChange(of: name) { _, _ in if error != nil { error = nil } }

            MailLabelSwatchGrid(selectedHex: $colorHex)

            MailLabelAIRuleFields(autoApply: $autoApply, aiRule: $aiRule) {
                Task { await save() }
            }

            if let error {
                Text(error)
                    .type(.tiny)
                    .foregroundStyle(ink.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: Space.s) {
                TextButton(title: Verb.cancel, tone: .quiet) { model.labelEditorTarget = nil }
                Spacer(minLength: 0)
                MailButton(title: saving ? "Saving…" : Verb.save, role: .primary, size: .compact, busy: saving) {
                    Task { await save() }
                }
                .disabled(!canSave)
            }
        }
        .padding(Space.m)
        .frame(width: 276)
        .background(ink.surface)
        .presentationBackground(ink.surface)
        .environment(\.colorScheme, ink.isDark ? .dark : .light)
        .onAppear { DispatchQueue.main.async { focused = true } }
    }

    private func save() async {
        guard !saving else { return }
        do {
            let clean = try MailLabelSafety.validateLabelName(name)
            let cleanRule = MailLabelAI.validateRule(aiRule)
            let normalizedHex = MailLabel.normalizedHex(colorHex)
            let nameOrColorChanged = clean != label.name || normalizedHex != label.colorHex
            let aiChanged = autoApply != label.autoApply || cleanRule != label.aiRule
            saving = true
            error = nil
            defer { saving = false }
            var target = label
            if nameOrColorChanged {
                target = try await model.updateLabel(label, name: clean, colorHex: colorHex)
            }
            if aiChanged {
                _ = try await model.setLabelAIRule(target, autoApply: autoApply, aiRule: cleanRule)
            }
            model.labelEditorTarget = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}
