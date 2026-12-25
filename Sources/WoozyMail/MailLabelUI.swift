// Theme-adaptive email label pills, reading-pane removable label bar, and sidebar Labels filter section across all 20 themes.
import SwiftUI
import WoozyMailCore

/// Converts canonical "#RRGGBB" hex swatches into SwiftUI colors and computes WCAG-safe pill styling across all 20 themes.
enum MailLabelColor {
    struct PillSurface {
        var foreground: Color
        var fill: Color?
        var border: Color
        var borderWidth: CGFloat
    }

    /// Parses "#rrggbb" hex to SwiftUI `Color`, falling back to `ink.accent`.
    static func resolve(_ hex: String?, ink: MailInk) -> Color {
        guard let normalized = MailLabel.normalizedHex(hex) else { return ink.accent }
        let body = String(normalized.dropFirst())
        guard let value = UInt32(body, radix: 16) else { return ink.accent }
        return Color.hex(value)
    }

    /// Computes pill foreground, fill, and border respecting `controls == .lined`, `outline`, `increaseContrast`, and inverted rows.
    static func pillSurface(swatch: Color, ink: MailInk, compact: Bool = false, inInvertedRow: Bool = false) -> PillSurface {
        let fg = ink.primary
        let fill: Color?
        if ink.style.controls == .lined {
            fill = nil
        } else if inInvertedRow || ink.increaseContrast {
            fill = ink.wash
        } else {
            fill = swatch.opacity(ink.isDark ? 0.15 : 0.09)
        }

        let border: Color
        let borderWidth: CGFloat
        if let outline = ink.style.outline {
            border = outline.colour
            borderWidth = min(outline.width, 1.25)
        } else if ink.increaseContrast || ink.style.controls == .lined {
            border = ink.rule
            borderWidth = Stroke.outline
        } else {
            border = inInvertedRow ? ink.rule : swatch.opacity(ink.isDark ? 0.36 : 0.30)
            borderWidth = ink.hairline
        }
        return PillSurface(foreground: fg, fill: fill, border: border, borderWidth: borderWidth)
    }

    /// Computes dashed AI-suggestion chip foreground, fill, and border across all 20 themes (`lined`, `outline`, `increaseContrast`, `FloodPane`).
    static func suggestionSurface(swatch: Color, ink: MailInk, hovering: Bool = false) -> PillSurface {
        let fg = ink.primary
        let fill: Color?
        if ink.style.controls == .lined {
            fill = nil
        } else if hovering {
            fill = ink.wash
        } else if ink.increaseContrast {
            fill = nil
        } else {
            fill = swatch.opacity(ink.isDark ? 0.08 : 0.05)
        }

        let border: Color
        let borderWidth: CGFloat
        if let outline = ink.style.outline {
            border = outline.colour
            borderWidth = min(outline.width, 1.25)
        } else if ink.increaseContrast || ink.style.controls == .lined {
            border = ink.rule
            borderWidth = Stroke.outline
        } else {
            border = swatch.opacity(ink.isDark ? 0.55 : 0.48)
            borderWidth = max(ink.hairline, 1)
        }
        return PillSurface(foreground: fg, fill: fill, border: border, borderWidth: borderWidth)
    }
}

/// Compact theme-adaptive pill for a user email label, supporting all 20 themes, inverted rows, and optional hover removal.
struct MailLabelPill: View {
    var label: MailLabel
    var compact: Bool = false
    var removable: Bool = false
    var inInvertedRow: Bool = false
    var onTap: (() -> Void)? = nil
    var onRemove: (() -> Void)? = nil

    @Environment(\.ink) private var ink
    @State private var hovering = false
    @FocusState private var removeFocused: Bool

    var body: some View {
        let swatch = MailLabelColor.resolve(label.colorHex, ink: ink)
        let surface = MailLabelColor.pillSurface(swatch: swatch, ink: ink, compact: compact, inInvertedRow: inInvertedRow)
        let radius: CGFloat = ink.style.squareShapes ? 0 : 999
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)

        HStack(spacing: compact ? 3 : 4) {
            if let onTap {
                Button(action: onTap) {
                    pillLabel(swatch: swatch, foreground: surface.foreground)
                }
                .buttonStyle(.plain)
                .help("Filter by \(label.name)")
                .accessibilityLabel("Filter by label \(label.name)")
            } else {
                pillLabel(swatch: swatch, foreground: surface.foreground)
            }

            if removable, let onRemove, hovering || removeFocused {
                Button(action: onRemove) {
                    Image(systemName: "xmark")
                        .icon(compact ? 8 : 9, .semibold)
                        .foregroundStyle(surface.foreground.opacity(0.78))
                        .frame(width: 14, height: 14)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focused($removeFocused)
                .help("Remove \(label.name)")
                .accessibilityLabel("Remove label \(label.name)")
            }
        }
        .padding(.horizontal, compact ? 6 : 7)
        .padding(.vertical, compact ? 1.5 : 2.5)
        .background {
            if let fill = surface.fill {
                shape.fill(fill)
            }
        }
        .overlay {
            shape.strokeBorder(surface.border, lineWidth: surface.borderWidth)
        }
        .fixedSize()
        .onHover { hovering = $0 }
        .animation(Moves.hover, value: hovering)
        .accessibilityElement(children: removable ? .contain : .ignore)
        .accessibilityLabel("Label: \(label.name)")
        .accessibilityActions {
            if removable, let onRemove {
                Button("Remove label \(label.name)", action: onRemove)
            }
        }
    }

    private func pillLabel(swatch: Color, foreground: Color) -> some View {
        HStack(spacing: compact ? 3.5 : 4) {
            Dot(color: inInvertedRow ? foreground : swatch, size: compact ? 5 : 6)
            Text(label.name)
                .type(.tiny, .medium, role: .label)
                .foregroundStyle(foreground)
                .lineLimit(1)
        }
    }
}

/// Dashed sparkle chip for an unapplied AI-suggested user label: 1-click apply + inline `×` dismiss across all 20 themes.
struct MailLabelSuggestionChip: View {
    var label: MailLabel
    var suggestion: SuggestedLabel
    var onAccept: () -> Void
    var onDismiss: () -> Void

    @Environment(\.ink) private var ink
    @State private var hovering = false
    @FocusState private var dismissFocused: Bool

    private var confidencePercent: Int {
        Int((suggestion.confidence * 100).rounded())
    }

    var body: some View {
        let swatch = MailLabelColor.resolve(label.colorHex, ink: ink)
        let surface = MailLabelColor.suggestionSurface(swatch: swatch, ink: ink, hovering: hovering)
        let radius: CGFloat = ink.style.squareShapes ? 0 : 999
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let sparkleColor = (ink.style.controls == .lined || ink.increaseContrast) ? surface.foreground : swatch
        let pct = confidencePercent

        HStack(spacing: 4) {
            Button(action: onAccept) {
                HStack(spacing: 4) {
                    Image(systemName: "sparkles")
                        .icon(9, .medium)
                        .foregroundStyle(sparkleColor)
                        .accessibilityHidden(true)
                    Text("+ \(label.name)")
                        .type(.tiny, .medium, role: .label)
                        .foregroundStyle(surface.foreground)
                        .lineLimit(1)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Suggested by AI (\(pct)%) · Click to apply")
            .accessibilityLabel("Apply suggested label \(label.name), \(pct)% confidence")

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .icon(8.5, .semibold)
                    .foregroundStyle(hovering || dismissFocused ? surface.foreground : ink.secondary)
                    .frame(width: 14, height: 14)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focused($dismissFocused)
            .help("Dismiss suggestion")
            .accessibilityLabel("Dismiss suggestion \(label.name)")
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 2.5)
        .background {
            if let fill = surface.fill {
                shape.fill(fill)
            }
        }
        .overlay {
            shape.strokeBorder(
                surface.border,
                style: StrokeStyle(lineWidth: surface.borderWidth, dash: [3.5, 2.5])
            )
        }
        .fixedSize()
        .onHover { hovering = $0 }
        .animation(Moves.hover, value: hovering)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Suggested label: \(label.name), \(pct)% confidence")
        .accessibilityActions {
            Button("Apply suggested label \(label.name)", action: onAccept)
            Button("Dismiss suggestion \(label.name)", action: onDismiss)
        }
    }
}

/// Wrapping label bar rendered beneath the email subject in `EmailView`, with removable pills, AI suggestion chips, and a `+ Label` picker trigger.
struct MailLabelBar: View {
    @Bindable var model: AppModel
    var row: InboxRow
    /// The "+ Label" chip. Off where Labels… is among the actions already.
    var adds = true
    @Environment(\.ink) private var ink
    @State private var hoveringAdd = false

    var body: some View {
        let applied = model.labels(for: row)
        let suggestions = model.suggestedLabels(for: row)
        let radius: CGFloat = ink.style.squareShapes ? 0 : 999
        let addShape = RoundedRectangle(cornerRadius: radius, style: .continuous)

        Flow(spacing: Space.xs, lineSpacing: Space.xs) {
            ForEach(applied, id: \.key) { label in
                MailLabelPill(
                    label: label,
                    compact: false,
                    removable: true,
                    onTap: { model.selectUserLabel(label.key) },
                    onRemove: { Task { await model.toggleLabel(label, on: row.id) } }
                )
            }

            ForEach(suggestions, id: \.0.key) { label, suggestion in
                MailLabelSuggestionChip(
                    label: label,
                    suggestion: suggestion,
                    onAccept: { Task { await model.acceptSuggestedLabel(label, on: row.id) } },
                    onDismiss: { Task { await model.dismissSuggestedLabel(label, on: row.id) } }
                )
            }

            if adds { Button {
                if model.labelPickerKey == row.id {
                    model.closeLabelPicker()
                } else {
                    model.openLabelPicker(for: row.id, anchor: "bar")
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "tag")
                        .icon(10, .medium)
                        .accessibilityHidden(true)
                    Text("+ Label")
                        .type(.tiny, .medium, role: .label)
                        .lineLimit(1)
                }
                .foregroundStyle(hoveringAdd ? ink.primary : ink.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background {
                    if ink.style.controls != .lined {
                        addShape.fill(hoveringAdd ? ink.wash : .clear)
                    }
                }
                .overlay {
                    if let outline = ink.style.outline {
                        addShape.strokeBorder(outline.colour, lineWidth: min(outline.width, 1.25))
                    } else {
                        addShape.strokeBorder(ink.rule, lineWidth: ink.increaseContrast || ink.style.controls == .lined ? Stroke.outline : ink.hairline)
                    }
                }
                .contentShape(addShape)
            }
            .buttonStyle(FaceStyle(radius: radius))
            .onHover { hoveringAdd = $0 }
            .animation(Moves.hover, value: hoveringAdd)
            .help("Add or remove labels, L")
            .accessibilityLabel("Add label")
            .anchorPreference(key: LabelPickerAnchorKey.self, value: .bounds) { ["bar": $0] } }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Labels")
    }
}

/// Collapsible sidebar Labels section in `ListColumn.header` with color dots, prominent unread badges, click-to-filter, and create/edit popovers.
struct MailLabelsSection: View {
    @Bindable var model: AppModel
    @Environment(\.ink) private var ink
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var creatingLabel = false
    @State private var searchLabelsExpanded = false

    // A search starts with the matches in view, without changing the saved inbox preference.
    private var expanded: Bool { model.searching ? searchLabelsExpanded : model.labelsSectionExpanded }

    var body: some View {
        let labels = model.visibleLabels
        let activeLabel = model.selectedLabel
        VStack(alignment: .leading, spacing: Space.xs) {
            // Section header line: disclosure chevron + "Labels" + trailing "+" create trigger.
            HStack(spacing: Space.xs) {
                Button {
                    withAnimation(Moves.snappy(reduce: reduceMotion)) {
                        if model.searching { searchLabelsExpanded.toggle() }
                        else { model.labelsSectionExpanded.toggle() }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: expanded ? "chevron.down" : "chevron.right")
                            .icon(9, .semibold)
                            .foregroundStyle(ink.secondary)
                            .frame(width: 10)
                            .accessibilityHidden(true)
                        Text("Labels")
                            .type(.note, .semibold, role: .label)
                            .foregroundStyle(ink.secondary)
                    }
                    .frame(minHeight: Height.compact)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(expanded ? "Collapse labels" : "Expand labels")
                .accessibilityLabel(expanded ? "Collapse labels" : "Expand labels")

                if !expanded, let activeLabel {
                    activeFilterChip(activeLabel)
                }

                Spacer(minLength: 0)

                IconButton(icon: "plus", label: "New label", help: "New label") {
                    creatingLabel = true
                }
                .popover(isPresented: $creatingLabel, arrowEdge: .bottom) {
                    MailLabelCreatePopover(model: model, isPresented: $creatingLabel)
                        .inked()
                }
            }

            if expanded {
                if labels.isEmpty {
                    HStack(spacing: Space.xs) {
                        Text("No labels yet")
                            .type(.tiny, .regular, role: .label)
                            .foregroundStyle(ink.secondary)
                        Text("·")
                            .type(.tiny)
                            .foregroundStyle(ink.secondary)
                            .accessibilityHidden(true)
                        Button("New label") { creatingLabel = true }
                            .buttonStyle(.plain)
                            .type(.tiny, .medium, role: .label)
                            .foregroundStyle(ink.accentText)
                    }
                    .padding(.leading, 14)
                } else {
                    Flow(spacing: Space.xs, lineSpacing: Space.xs) {
                        ForEach(labels, id: \.key) { label in
                            SidebarLabelChip(
                                label: label,
                                active: model.selectedLabelKey == label.key,
                                totalCount: model.labelCount(for: label),
                                unreadCount: model.labelUnreadCount(for: label),
                                onSelect: { model.selectUserLabel(label.key) },
                                onEdit: { model.labelEditorTarget = label }
                            )
                        }
                    }
                }
            }
        }
        .onChange(of: model.searching) { _, _ in searchLabelsExpanded = false }
        .popover(item: $model.labelEditorTarget, arrowEdge: .bottom) { target in
            MailLabelEditPopover(model: model, label: target)
                .inked()
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Labels")
    }

    private func activeFilterChip(_ label: MailLabel) -> some View {
        let swatch = MailLabelColor.resolve(label.colorHex, ink: ink)
        let radius: CGFloat = ink.style.squareShapes ? 0 : 999
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return HStack(spacing: 4) {
            Dot(color: swatch, size: 5)
            Text("Filtered by \(label.name)")
                .type(.tiny, .medium, role: .label)
                .foregroundStyle(ink.primary)
                .lineLimit(1)
            Button {
                model.clearUserLabelFilter()
            } label: {
                Image(systemName: "xmark")
                    .icon(8, .semibold)
                    .foregroundStyle(ink.secondary)
                    .frame(width: 14, height: 14)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Clear label filter")
            .accessibilityLabel("Clear filter \(label.name)")
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 1.5)
        .background {
            if ink.style.controls != .lined {
                shape.fill(ink.selection)
            }
        }
        .overlay {
            if let outline = ink.style.outline {
                shape.strokeBorder(outline.colour, lineWidth: min(outline.width, 1.25))
            } else {
                shape.strokeBorder(ink.rule, lineWidth: ink.increaseContrast || ink.style.controls == .lined ? Stroke.outline : ink.hairline)
            }
        }
    }
}

/// One clickable sidebar label filter chip showing its color dot, name, prominent unread count badge (when > 0), or subtle total count.
private struct SidebarLabelChip: View {
    var label: MailLabel
    var active: Bool
    var totalCount: Int
    var unreadCount: Int
    var onSelect: () -> Void
    var onEdit: () -> Void

    @Environment(\.ink) private var ink
    @State private var hovering = false

    private var tooltipText: String {
        let base: String
        if unreadCount > 0 {
            base = "\(label.name) — \(unreadCount) unread · \(totalCount) total"
        } else if totalCount > 0 {
            base = "\(label.name) — \(totalCount) total"
        } else {
            base = label.name
        }
        return label.autoApply ? "\(base) · Auto-applied by AI at high confidence" : base
    }

    private var spokenLabel: String {
        var parts = [label.name]
        if label.autoApply { parts.append("auto-applied by AI") }
        if unreadCount > 0 { parts.append("\(unreadCount) unread") }
        if totalCount > 0 { parts.append("\(totalCount) total") }
        if active { parts.append("selected") }
        return parts.joined(separator: ", ")
    }

    var body: some View {
        let swatch = MailLabelColor.resolve(label.colorHex, ink: ink)
        let radius: CGFloat = ink.style.squareShapes ? 0 : 999
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let badgeShape = RoundedRectangle(cornerRadius: ink.style.squareShapes ? 0 : 999, style: .continuous)

        Button(action: onSelect) {
            HStack(spacing: 4) {
                Dot(color: swatch, size: 6)
                Text(label.name)
                    .type(.tiny, active ? .semibold : .medium, role: .label)
                    .foregroundStyle(active ? (ink.style.links == .underlinedInk ? ink.primary : ink.accentText) : ink.primary)
                    .lineLimit(1)
                if label.autoApply {
                    Image(systemName: "sparkles")
                        .icon(8.5, .medium)
                        .foregroundStyle(active ? (ink.style.links == .underlinedInk ? ink.primary : ink.accentText) : ink.secondary)
                        .help("Auto-applied by AI at high confidence")
                        .accessibilityHidden(true)
                }
                if unreadCount > 0 {
                    // Prominent unread badge when unread > 0.
                    Text("\(unreadCount)")
                        .type(.tiny, .bold, role: .label)
                        .monospacedDigit()
                        .foregroundStyle(ink.style.controls == .lined ? ink.primary : ink.onAccent)
                        .padding(.horizontal, 4.5)
                        .padding(.vertical, 0.5)
                        .background {
                            if ink.style.controls != .lined {
                                badgeShape.fill(ink.accent)
                            }
                        }
                        .overlay {
                            if ink.style.controls == .lined {
                                badgeShape.strokeBorder(ink.primary, lineWidth: Stroke.outline)
                            }
                        }
                } else if totalCount > 0 {
                    // Subtle total count when all labelled threads are read.
                    Text("\(totalCount)")
                        .type(.tiny, .regular, role: .label)
                        .monospacedDigit()
                        .foregroundStyle(ink.secondary)
                }
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background {
                if ink.style.controls != .lined {
                    shape.fill(active ? ink.selection : (hovering ? ink.hover : ink.wash))
                }
            }
            .overlay {
                if let outline = ink.style.outline {
                    shape.strokeBorder(outline.colour, lineWidth: min(outline.width, active ? 1.5 : 1.0))
                } else if active {
                    shape.strokeBorder(ink.choiceMark, lineWidth: Stroke.outline)
                } else if ink.increaseContrast || ink.style.controls == .lined {
                    shape.strokeBorder(ink.rule, lineWidth: Stroke.outline)
                } else {
                    shape.strokeBorder(ink.rule.opacity(0.6), lineWidth: ink.hairline)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(FaceStyle(radius: radius))
        .onHover { hovering = $0 }
        .animation(Moves.hover, value: hovering)
        .help(tooltipText)
        .accessibilityLabel(spokenLabel)
        .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
        .contextMenu {
            Button(active ? "Clear filter" : "Filter by \"\(label.name)\"") { onSelect() }
            Button("Edit label…") { onEdit() }
        }
    }
}
