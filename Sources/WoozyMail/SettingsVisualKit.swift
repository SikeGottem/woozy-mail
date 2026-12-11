// Shared visual settings kit: theme-aware grouped card containers, miniature-diagram choice grids, tactile pill bars,
// icon-led toggle & action rows, progressive disclosure cards, status pills, live setup health readiness, and instant
// plain-English settings search across all 8 Settings pages.
import SwiftUI
import WoozyMailCore

// MARK: - 1. SettingsPage Metadata

extension SettingsPage {
    var icon: String {
        switch self {
        case .general: "gearshape"
        case .accounts: "at"
        case .mail: "envelope"
        case .calendar: "calendar"
        case .tasks: "checklist"
        case .writing: "signature"
        case .appearance: "paintpalette"
        case .shortcuts: "command"
        }
    }

    var subtitle: String {
        switch self {
        case .general: "Start screen, workspace places, notifications, and everyday defaults."
        case .accounts: "Connected mail accounts and which address new mail starts from."
        case .mail: "Sending safety, privacy, reading layout, and snooze times."
        case .calendar: "Week rhythm, time zones, and defaults for new events."
        case .tasks: "How your projects open, flow, and sort."
        case .writing: "Your name, sign-offs, drafted replies, and reusable snippets."
        case .appearance: "Themes, accent colour, surfaces, typography, and Home backdrop."
        case .shortcuts: "Every keyboard shortcut across mail, calendar, and tasks."
        }
    }
}

// MARK: - Theme-Aware Surface & Icon Helpers

private func settingsCardRadius(_ ink: MailInk) -> CGFloat {
    ink.style.squareShapes ? 0 : ink.radius.card
}

private func settingsControlRadius(_ ink: MailInk) -> CGFloat {
    ink.style.squareShapes ? 0 : ink.radius.control
}

private func settingsCompactRadius(_ ink: MailInk) -> CGFloat {
    ink.style.squareShapes ? 0 : ink.radius.compact
}

/// Applies Woozy Mail's theme-aware card container styling: filled wash with hairline border in Classic/Dark,
/// crisp top & bottom hairlines in ruled themes, solid raised fill + block outline + hard shadow in Neubrutal,
/// and 1 pt rule strokes under Increase Contrast.
private struct SettingsCardSurface: ViewModifier {
    var radius: CGFloat? = nil
    @Environment(\.ink) private var ink

    func body(content: Content) -> some View {
        let r = radius ?? settingsCardRadius(ink)
        let shape = RoundedRectangle(cornerRadius: r, style: .continuous)
        if ink.style.cards == .ruled {
            content
                .overlay(alignment: .top) {
                    Rectangle().fill(ink.rule).frame(height: ink.hairline).accessibilityHidden(true)
                }
                .overlay(alignment: .bottom) {
                    Rectangle().fill(ink.rule).frame(height: ink.hairline).accessibilityHidden(true)
                }
        } else {
            content
                .background {
                    shape.fill(ink.style.outline != nil || ink.style.hardShadow != nil ? ink.raised : ink.wash.opacity(0.45))
                }
                .overlay {
                    if ink.style.outline == nil {
                        shape.strokeBorder(ink.rule, lineWidth: ink.increaseContrast ? Stroke.outline : ink.hairline)
                    }
                }
                .blockOutline(ink, shape: shape)
                .hardShadow(ink, shape: shape)
        }
    }
}

private extension View {
    func settingsCardSurface(radius: CGFloat? = nil) -> some View {
        modifier(SettingsCardSurface(radius: radius))
    }
}

/// Small rounded icon chip used at the start of section headers and visual rows.
private struct SettingsIconChip: View {
    var icon: String
    var size: CGFloat = 28
    var iconSize: CGFloat = IconSize.control
    var active: Bool = false
    var tint: Color? = nil
    @Environment(\.ink) private var ink

    var body: some View {
        let r = settingsCompactRadius(ink)
        let shape = RoundedRectangle(cornerRadius: r, style: .continuous)
        let glyphColour = tint ?? (active ? ink.accentGlyph : ink.secondary)
        let fillColour: Color = {
            if ink.style.controls == .lined { return .clear }
            if let tint { return tint.opacity(ink.isDark ? 0.18 : 0.12) }
            return active ? ink.accent.opacity(ink.isDark ? 0.18 : 0.11) : ink.wash
        }()
        Image(systemName: icon)
            .icon(iconSize, active ? .semibold : .medium)
            .foregroundStyle(glyphColour)
            .frame(width: size, height: size)
            .background { shape.fill(fillColour) }
            .overlay {
                if ink.style.controls == .lined || ink.increaseContrast {
                    shape.strokeBorder(active ? ink.choiceMark : ink.rule, lineWidth: Stroke.outline)
                } else if let outline = ink.style.outline {
                    shape.strokeBorder(outline.colour, lineWidth: min(outline.width, 1.5))
                }
            }
            .accessibilityHidden(true)
    }
}

// MARK: - 2. Consistent Page Header

/// Header shown at the top of each Settings page: SF Symbol badge, title, optional pill badge, and 1-line description.
struct SettingsPageHeader: View {
    var page: SettingsPage
    var badge: String? = nil
    @Environment(\.ink) private var ink

    init(page: SettingsPage, badge: String? = nil) {
        self.page = page
        self.badge = badge
    }

    var body: some View {
        HStack(alignment: .center, spacing: Space.m) {
            SettingsIconChip(icon: page.icon, size: 34, iconSize: 15, active: true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .center, spacing: Space.s) {
                    Text(page.title)
                        .type(.title, .bold)
                        .foregroundStyle(ink.primary)
                        .accessibilityAddTraits(.isHeader)
                    if let badge, !badge.isEmpty {
                        SettingsBadgePill(badge, tone: .accent)
                    }
                }
                Text(page.subtitle)
                    .type(.small)
                    .foregroundStyle(ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - 3. Grouped Card Container

/// Grouped visual card container with optional SF Symbol icon, title, concise 1-line subtitle, optional trailing control,
/// and theme-aware surface chrome.
struct SettingsCardSection<Trailing: View, Content: View>: View {
    var icon: String? = nil
    var title: String
    var subtitle: String? = nil
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var content: Content
    @Environment(\.ink) private var ink

    init(icon: String? = nil, title: String, subtitle: String? = nil,
         @ViewBuilder trailing: () -> Trailing,
         @ViewBuilder content: () -> Content) {
        self.icon = icon
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing()
        self.content = content()
    }

    var body: some View {
        let ruled = ink.style.cards == .ruled
        VStack(alignment: .leading, spacing: Space.m) {
            HStack(alignment: .center, spacing: Space.s) {
                if let icon {
                    SettingsIconChip(icon: icon, size: 24, iconSize: IconSize.inline, active: true)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .type(.note, .semibold, role: .label)
                        .foregroundStyle(ink.primary)
                        .accessibilityAddTraits(.isHeader)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .type(.small)
                            .foregroundStyle(ink.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: Space.s)
                trailing
            }
            VStack(alignment: .leading, spacing: Space.m) {
                content
            }
        }
        .padding(.horizontal, ruled ? Space.xs : Space.l)
        .padding(.vertical, Space.m + Space.hair)
        .frame(maxWidth: .infinity, alignment: .leading)
        .settingsCardSurface()
    }
}

extension SettingsCardSection where Trailing == EmptyView {
    init(icon: String? = nil, title: String, subtitle: String? = nil,
         @ViewBuilder content: () -> Content) {
        self.init(icon: icon, title: title, subtitle: subtitle, trailing: { EmptyView() }, content: content)
    }
}

// MARK: - 4. Subtle Inner Divider

/// Subtle hairline divider separating rows inside a `SettingsCardSection`.
struct VisualCardDivider: View {
    var inset: CGFloat = 0
    @Environment(\.ink) private var ink

    init(inset: CGFloat = 0) {
        self.inset = inset
    }

    var body: some View {
        Rectangle()
            .fill(ink.rule)
            .frame(height: ink.hairline)
            .padding(.leading, inset)
            .accessibilityHidden(true)
    }
}

// MARK: - 5. Generalised Visual Option Tile & Grid

struct VisualChoiceOption<Value: Hashable>: Identifiable {
    var value: Value
    var title: String
    var subtitle: String? = nil
    var help: String? = nil
    var id: Value { value }

    init(value: Value, title: String, subtitle: String? = nil, help: String? = nil) {
        self.value = value
        self.title = title
        self.subtitle = subtitle
        self.help = help
    }
}

/// Reusable miniature-diagram option tile with hover lift, active choice ring, and corner checkmark badge.
struct VisualChoiceTile<Graphic: View>: View {
    var title: String
    var subtitle: String? = nil
    var active: Bool
    var previewHeight: CGFloat = 54
    var enabled: Bool = true
    var help: String? = nil
    var pick: () -> Void
    @ViewBuilder var graphic: Graphic
    @Environment(\.ink) private var ink
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    init(title: String,
         subtitle: String? = nil,
         active: Bool,
         previewHeight: CGFloat = 54,
         enabled: Bool = true,
         help: String? = nil,
         pick: @escaping () -> Void,
         @ViewBuilder graphic: () -> Graphic) {
        self.title = title
        self.subtitle = subtitle
        self.active = active
        self.previewHeight = previewHeight
        self.enabled = enabled
        self.help = help
        self.pick = pick
        self.graphic = graphic()
    }

    var body: some View {
        let outerRadius = ink.style.squareShapes ? 0 : max(ink.radius.card * 0.85, 6)
        let innerRadius = ink.style.squareShapes ? 0 : max(ink.radius.control * 0.8, 4)
        let outerShape = RoundedRectangle(cornerRadius: outerRadius, style: .continuous)
        let innerShape = RoundedRectangle(cornerRadius: innerRadius, style: .continuous)
        let hot = hovering && enabled

        Button(action: pick) {
            VStack(spacing: 6) {
                ZStack {
                    graphic
                }
                .frame(maxWidth: .infinity)
                .frame(height: previewHeight)
                .background {
                    innerShape.fill(ink.ground.base.opacity(ink.isDark ? 0.85 : 0.72))
                }
                .clipShape(innerShape)
                .overlay {
                    innerShape.strokeBorder(ink.rule.opacity(0.75), lineWidth: ink.hairline)
                }
                .overlay(alignment: .topTrailing) {
                    if active {
                        Image(systemName: "checkmark")
                            .font(.system(size: 7.5, weight: .bold))
                            .foregroundStyle(ink.style.links == .underlinedInk ? ink.paper : ink.onAccent)
                            .frame(width: 15, height: 15)
                            .background {
                                if ink.style.squareShapes {
                                    Rectangle().fill(ink.choiceMark)
                                } else {
                                    Circle().fill(ink.choiceMark)
                                }
                            }
                            .padding(4)
                            .accessibilityHidden(true)
                    }
                }

                VStack(spacing: 1) {
                    Text(title)
                        .type(.small, active ? .semibold : .regular)
                        .foregroundStyle(active ? ink.primary : ink.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .type(.tiny)
                            .foregroundStyle(ink.secondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(6)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background {
                let fill: Color = {
                    if ink.style.cards == .ruled {
                        return active ? ink.selection.opacity(0.6) : (hot ? ink.hover : .clear)
                    }
                    if ink.style.outline != nil || ink.style.hardShadow != nil {
                        return active ? ink.selection : (hot ? ink.hover : ink.raised)
                    }
                    return active ? ink.selection.opacity(0.78) : (hot ? ink.hover : ink.wash.opacity(0.55))
                }()
                outerShape.fill(fill)
            }
            .overlay {
                if active {
                    outerShape.strokeBorder(ink.choiceMark, lineWidth: Stroke.ring)
                } else if let outline = ink.style.outline {
                    outerShape.strokeBorder(outline.colour, lineWidth: outline.width)
                } else {
                    outerShape.strokeBorder(hot ? ink.secondary.opacity(0.55) : ink.rule,
                                            lineWidth: ink.increaseContrast ? Stroke.outline : ink.hairline)
                }
            }
            .hardShadow(ink, shape: outerShape, on: ink.style.hardShadow != nil && active)
            .scaleEffect(hot && !reduceMotion ? 1.015 : 1)
            .contentShape(outerShape)
        }
        .buttonStyle(.plain)
        .focusRing(radius: outerRadius)
        .disabled(!enabled)
        .opacity(enabled ? 1 : Opacity.disabled)
        .onHover { hovering = $0 }
        .animation(Moves.hover, value: hovering)
        .help(help ?? subtitle ?? title)
        .accessibilityLabel(subtitle.map { "\(title), \($0)" } ?? title)
        .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
    }
}

/// Multi-column grid of miniature visual option cards.
struct VisualChoiceCardGrid<Value: Hashable, Graphic: View>: View {
    var selection: Value
    var options: [VisualChoiceOption<Value>]
    var columns: Int = 3
    var previewHeight: CGFloat = 54
    var enabled: Bool = true
    var pick: (Value) -> Void
    @ViewBuilder var graphic: (Value) -> Graphic
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(selection: Value,
         options: [VisualChoiceOption<Value>],
         columns: Int = 3,
         previewHeight: CGFloat = 54,
         enabled: Bool = true,
         pick: @escaping (Value) -> Void,
         @ViewBuilder graphic: @escaping (Value) -> Graphic) {
        self.selection = selection
        self.options = options
        self.columns = columns
        self.previewHeight = previewHeight
        self.enabled = enabled
        self.pick = pick
        self.graphic = graphic
    }

    var body: some View {
        let count = max(1, columns)
        let gridColumns = Array(repeating: GridItem(.flexible(), spacing: Space.s, alignment: .top), count: count)
        LazyVGrid(columns: gridColumns, spacing: Space.s) {
            ForEach(options) { option in
                VisualChoiceTile(
                    title: option.title,
                    subtitle: option.subtitle,
                    active: option.value == selection,
                    previewHeight: previewHeight,
                    enabled: enabled,
                    help: option.help
                ) {
                    withAnimation(Moves.snappy(reduce: reduceMotion)) {
                        pick(option.value)
                    }
                } graphic: {
                    graphic(option.value)
                }
            }
        }
        .allowsHitTesting(enabled)
    }
}

// MARK: - 6. Crisp Horizontal Pill Bar

struct VisualPillOption<Value: Hashable>: Identifiable {
    var value: Value
    var title: String
    var icon: String? = nil
    var dot: Color? = nil
    var help: String? = nil
    var id: Value { value }

    init(value: Value, title: String, icon: String? = nil, dot: Color? = nil, help: String? = nil) {
        self.value = value
        self.title = title
        self.icon = icon
        self.dot = dot
        self.help = help
    }
}

/// Compact tactile single-choice pill bar with optional SF Symbols or colour dots; wraps cleanly when narrow.
struct VisualPillBar<Value: Hashable>: View {
    var selection: Value
    var options: [VisualPillOption<Value>]
    var label: String
    var enabled: Bool = true
    var pick: (Value) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(selection: Value,
         options: [VisualPillOption<Value>],
         label: String,
         enabled: Bool = true,
         pick: @escaping (Value) -> Void) {
        self.selection = selection
        self.options = options
        self.label = label
        self.enabled = enabled
        self.pick = pick
    }

    var body: some View {
        Flow(spacing: 6, lineSpacing: 6) {
            ForEach(options) { option in
                VisualPillItem(
                    title: option.title,
                    icon: option.icon,
                    dot: option.dot,
                    active: option.value == selection,
                    enabled: enabled,
                    help: option.help
                ) {
                    withAnimation(Moves.snappy(reduce: reduceMotion)) {
                        pick(option.value)
                    }
                }
            }
        }
        .allowsHitTesting(enabled)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

private struct VisualPillItem: View {
    var title: String
    var icon: String?
    var dot: Color?
    var active: Bool
    var enabled: Bool
    var help: String?
    var action: () -> Void
    @Environment(\.ink) private var ink
    @State private var hovering = false

    var body: some View {
        let radius = settingsCompactRadius(ink)
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let hot = hovering && enabled
        let inverted = active && ink.style.selection == .inverted

        Button(action: action) {
            HStack(spacing: 6) {
                if let dot {
                    Dot(color: dot, size: 7)
                } else if let icon {
                    Image(systemName: icon)
                        .icon(IconSize.inline, active ? .semibold : .medium)
                        .foregroundStyle(inverted ? ink.paper : (active ? ink.accentGlyph : ink.secondary))
                        .accessibilityHidden(true)
                }
                ZStack {
                    Text(title).type(.note, .semibold, role: .label).hidden()
                    Text(title).type(.note, active ? .semibold : .regular, role: .label)
                }
                .foregroundStyle(inverted ? ink.paper : (active || hot ? ink.primary : ink.secondary))
            }
            .padding(.horizontal, Space.m - Space.hair)
            .frame(minHeight: Height.compact)
            .background {
                let fill: Color = {
                    if inverted { return ink.primary }
                    if ink.style.controls == .lined { return hot ? ink.hover : .clear }
                    if active {
                        if ink.style.outline != nil { return ink.selection }
                        return ink.accent.opacity(ink.isDark ? 0.22 : 0.12)
                    }
                    return hot ? ink.hover : ink.wash.opacity(0.65)
                }()
                shape.fill(fill)
            }
            .overlay {
                if active && !inverted {
                    shape.strokeBorder(ink.choiceMark, lineWidth: Stroke.focus)
                } else if let outline = ink.style.outline {
                    shape.strokeBorder(outline.colour, lineWidth: min(outline.width, 1.5))
                } else if ink.style.controls == .lined || ink.increaseContrast {
                    shape.strokeBorder(hot ? ink.secondary : ink.rule, lineWidth: Stroke.outline)
                } else {
                    shape.strokeBorder(ink.rule.opacity(0.8), lineWidth: ink.hairline)
                }
            }
            .contentShape(shape)
            .animation(Moves.hover, value: hot)
        }
        .buttonStyle(FaceStyle(radius: radius))
        .disabled(!enabled)
        .onHover { hovering = $0 }
        .modifier(OptionalHelp(help: help))
        .modifier(SpokenAsWritten(words: title))
        .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - 7. Friendly Icon-Led Toggle Row

/// Clean icon-backed toggle row for grouped cards: optional leading icon chip, primary title, optional short subtitle,
/// and a trailing theme-aware switch. Automatically respects `Preferences.isWired(_:)` and `enabled`.
struct VisualToggleRow: View {
    var icon: String? = nil
    var title: String
    var subtitle: String? = nil
    var on: Bool
    var key: Preferences.Key? = nil
    var enabled: Bool = true
    var help: String? = nil
    var toggle: () -> Void
    @Environment(\.ink) private var ink

    init(icon: String? = nil, title: String, subtitle: String? = nil,
         on: Bool, key: Preferences.Key? = nil, enabled: Bool = true,
         help: String? = nil, toggle: @escaping () -> Void) {
        self.icon = icon
        self.title = title
        self.subtitle = subtitle
        self.on = on
        self.key = key
        self.enabled = enabled
        self.help = help
        self.toggle = toggle
    }

    var body: some View {
        let wired = key.map(Preferences.isWired) ?? true
        let active = wired && enabled
        let line = wired ? subtitle : SettingRow<EmptyView>.comingSoon

        HStack(alignment: .center, spacing: Space.m) {
            if let icon {
                SettingsIconChip(icon: icon, active: on && active)
                    .opacity(active ? 1 : Opacity.disabled)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .type(.note, .medium)
                    .foregroundStyle(ink.primary)
                    .fixedSize(horizontal: false, vertical: true)
                if let line, !line.isEmpty {
                    Text(line)
                        .type(.small)
                        .foregroundStyle(ink.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .opacity(active ? 1 : Opacity.disabled)
            .frame(maxWidth: .infinity, alignment: .leading)

            VisualSwitchControl(title: title, on: on, help: help, action: toggle)
                .disabled(!active)
        }
        .frame(minHeight: Height.compact)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

/// Trailing-only switch button mirroring `SwitchToggle`'s exact 26×16 track and 12 pt knob across all theme styles.
private struct VisualSwitchControl: View {
    var title: String
    var on: Bool
    var help: String?
    var action: () -> Void
    @Environment(\.ink) private var ink
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    private static let track = CGSize(width: 26, height: 16)
    private static let knob: CGFloat = 12

    var body: some View {
        Button(action: action) {
            face
                .frame(minWidth: 32, minHeight: Height.compact, alignment: .trailing)
                .contentShape(Rectangle())
        }
        .buttonStyle(FaceStyle(radius: ink.radius.compact, scales: false))
        .fixedSize()
        .onHover { hovering = $0 }
        .modifier(OptionalHelp(help: help))
        .accessibilityLabel(title)
        .accessibilityValue(on ? "On" : "Off")
        .accessibilityAddTraits(.isToggle)
    }

    @ViewBuilder private var face: some View {
        let hot = hovering && enabled
        let travel = (Self.track.width - Self.knob) / 2 - Space.hair
        if ink.style.controls == .lined {
            Rectangle()
                .strokeBorder(on ? ink.accent : (hot ? ink.primary : ink.secondary), lineWidth: Stroke.outline)
                .overlay {
                    Rectangle()
                        .fill(on ? ink.accent : ink.secondary)
                        .frame(width: Self.knob - 2, height: Self.knob - 2)
                        .offset(x: on ? travel : -travel)
                }
                .frame(width: Self.track.width, height: Self.track.height)
                .animation(Moves.spring(reduce: reduceMotion), value: on)
                .animation(Moves.hover, value: hot)
                .accessibilityHidden(true)
        } else if ink.style.squareShapes {
            Rectangle()
                .fill(on ? ink.accent : (hot ? ink.buttonFill : ink.selection))
                .overlay { if ink.increaseContrast && !on && ink.style.outline == nil { Rectangle().strokeBorder(ink.rule, lineWidth: Stroke.outline) } }
                .overlay { if let outline = ink.style.outline { Rectangle().strokeBorder(outline.colour, lineWidth: outline.width) } }
                .overlay {
                    Rectangle()
                        .fill(on ? ink.onAccent : (ink.isDark ? ink.secondary : ink.raised))
                        .overlay(Rectangle().strokeBorder(ink.boxEdge(ink.isDark || ink.increaseContrast ? ink.rule : ink.rim),
                                                          lineWidth: min(ink.boxEdgeWidth(Stroke.edge(ink)), 1.5)))
                        .frame(width: Self.knob, height: Self.knob)
                        .offset(x: on ? travel : -travel)
                }
                .frame(width: Self.track.width, height: Self.track.height)
                .animation(Moves.spring(reduce: reduceMotion), value: on)
                .animation(Moves.hover, value: hot)
                .accessibilityHidden(true)
        } else {
            Capsule()
                .fill(on ? ink.accent : (hot ? ink.buttonFill : ink.selection))
                .overlay { if ink.increaseContrast && !on && ink.style.outline == nil { Capsule().strokeBorder(ink.rule, lineWidth: Stroke.outline) } }
                .overlay { if let outline = ink.style.outline { Capsule().strokeBorder(outline.colour, lineWidth: outline.width) } }
                .overlay {
                    Circle()
                        .fill(on ? ink.onAccent : (ink.isDark ? ink.secondary : ink.raised))
                        .overlay(Circle().strokeBorder(ink.boxEdge(ink.isDark || ink.increaseContrast ? ink.rule : ink.rim),
                                                       lineWidth: min(ink.boxEdgeWidth(Stroke.edge(ink)), 1.5)))
                        .frame(width: Self.knob, height: Self.knob)
                        .offset(x: on ? travel : -travel)
                }
                .frame(width: Self.track.width, height: Self.track.height)
                .animation(Moves.spring(reduce: reduceMotion), value: on)
                .animation(Moves.hover, value: hot)
                .accessibilityHidden(true)
        }
    }
}

// MARK: - 8. Friendly Icon-Led Control/Action Row

/// Icon-backed row for inline menus, hour pickers, pill bars, or trailing action buttons inside a card.
struct VisualActionRow<Control: View>: View {
    var icon: String? = nil
    var title: String
    var subtitle: String? = nil
    var key: Preferences.Key? = nil
    var enabled: Bool = true
    @ViewBuilder var control: Control
    @Environment(\.ink) private var ink

    init(icon: String? = nil, title: String, subtitle: String? = nil,
         key: Preferences.Key? = nil, enabled: Bool = true,
         @ViewBuilder control: () -> Control) {
        self.icon = icon
        self.title = title
        self.subtitle = subtitle
        self.key = key
        self.enabled = enabled
        self.control = control()
    }

    var body: some View {
        let wired = key.map(Preferences.isWired) ?? true
        let active = wired && enabled
        let line = wired ? subtitle : SettingRow<EmptyView>.comingSoon

        HStack(alignment: .center, spacing: Space.m) {
            if let icon {
                SettingsIconChip(icon: icon)
                    .opacity(active ? 1 : Opacity.disabled)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .type(.note, .medium)
                    .foregroundStyle(ink.primary)
                    .fixedSize(horizontal: false, vertical: true)
                if let line, !line.isEmpty {
                    Text(line)
                        .type(.small)
                        .foregroundStyle(ink.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .opacity(active ? 1 : Opacity.disabled)
            .frame(maxWidth: .infinity, alignment: .leading)

            control
                .disabled(!active)
        }
        .frame(minHeight: Height.compact)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

// MARK: - 9. Progressive Disclosure Card

/// Collapsible card for secondary or fine-tuning options so advanced controls stay accessible without clutter.
struct VisualDisclosureCard<Content: View>: View {
    var icon: String? = "slider.horizontal.3"
    var title: String
    var subtitle: String? = nil
    var initiallyExpanded: Bool = false
    @ViewBuilder var content: Content
    @Environment(\.ink) private var ink
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expanded: Bool
    @State private var hovering = false

    init(icon: String? = "slider.horizontal.3", title: String, subtitle: String? = nil,
         initiallyExpanded: Bool = false, @ViewBuilder content: () -> Content) {
        self.icon = icon
        self.title = title
        self.subtitle = subtitle
        self.initiallyExpanded = initiallyExpanded
        self.content = content()
        _expanded = State(initialValue: initiallyExpanded)
    }

    var body: some View {
        let ruled = ink.style.cards == .ruled
        let radius = settingsCardRadius(ink)
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(Moves.snappy(reduce: reduceMotion)) { expanded.toggle() }
            } label: {
                HStack(alignment: .center, spacing: Space.s) {
                    if let icon {
                        SettingsIconChip(icon: icon, size: 24, iconSize: IconSize.inline, active: expanded)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title)
                            .type(.note, .semibold, role: .label)
                            .foregroundStyle(ink.primary)
                        if let subtitle, !subtitle.isEmpty {
                            Text(subtitle)
                                .type(.small)
                                .foregroundStyle(ink.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: Space.s)
                    Image(systemName: "chevron.right")
                        .icon(IconSize.inline, .semibold)
                        .foregroundStyle(ink.secondary)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .animation(Moves.snappy(reduce: reduceMotion), value: expanded)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, ruled ? Space.xs : Space.l)
                .padding(.vertical, Space.m)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    if !ruled && hovering {
                        RoundedRectangle(cornerRadius: radius, style: .continuous).fill(ink.hover)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(FaceStyle(radius: radius, scales: false))
            .onHover { hovering = $0 }
            .accessibilityLabel(title)
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")

            if expanded {
                VisualCardDivider(inset: ruled ? 0 : Space.l)
                VStack(alignment: .leading, spacing: Space.m) {
                    content
                }
                .padding(.horizontal, ruled ? Space.xs : Space.l)
                .padding(.vertical, Space.m + Space.hair)
                .transition(Moves.view(reduce: reduceMotion))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .settingsCardSurface(radius: radius)
    }
}

// MARK: - 10. Small Status / Info Pill Badge

struct SettingsBadgePill: View {
    enum Tone { case neutral, accent, green, amber, red }

    var text: String
    var icon: String? = nil
    var tone: Tone = .neutral
    @Environment(\.ink) private var ink

    init(_ text: String, icon: String? = nil, tone: Tone = .neutral) {
        self.text = text
        self.icon = icon
        self.tone = tone
    }

    var body: some View {
        let radius: CGFloat = ink.style.squareShapes ? 0 : 999
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let colours = palette
        HStack(spacing: 4) {
            if let icon {
                Image(systemName: icon)
                    .icon(10, .semibold)
                    .accessibilityHidden(true)
            }
            Text(text)
                .type(.tiny, .semibold, role: .label)
                .lineLimit(1)
        }
        .foregroundStyle(colours.foreground)
        .padding(.horizontal, 7)
        .padding(.vertical, 2.5)
        .background {
            if ink.style.controls != .lined {
                shape.fill(colours.fill)
            }
        }
        .overlay {
            if let outline = ink.style.outline {
                shape.strokeBorder(outline.colour, lineWidth: min(outline.width, 1.25))
            } else {
                shape.strokeBorder(colours.border, lineWidth: ink.increaseContrast || ink.style.controls == .lined ? Stroke.outline : ink.hairline)
            }
        }
        .fixedSize()
    }

    private var palette: (foreground: Color, fill: Color, border: Color) {
        let opacity = ink.isDark ? 0.22 : 0.12
        switch tone {
        case .neutral:
            return (ink.secondary, ink.wash, ink.rule)
        case .accent:
            let fg = ink.style.links == .underlinedInk ? ink.primary : ink.accentText
            return (fg, ink.accent.opacity(opacity), ink.choiceMark.opacity(0.35))
        case .green:
            return (ink.green, ink.green.opacity(opacity), ink.green.opacity(0.35))
        case .amber:
            return (ink.amber, ink.amber.opacity(opacity), ink.amber.opacity(0.35))
        case .red:
            return (ink.red, ink.red.opacity(opacity), ink.red.opacity(0.35))
        }
    }
}

// MARK: - 11. Live Setup Health Readiness Model & Banner

struct SetupHealthSummary: Equatable {
    struct Item: Identifiable, Equatable {
        enum Status: Equatable { case ready, optional, needsAttention }
        var id: String
        var title: String
        var detail: String
        var icon: String
        var status: Status
        var settingsPage: SettingsPage
        var ftueStep: FTUEStep
    }

    var items: [Item]

    var readyCount: Int { items.filter { $0.status == .ready }.count }
    var totalCount: Int { items.count }
    var allCoreReady: Bool { !items.contains { $0.status == .needsAttention } }

    var headline: String {
        let attention = items.filter { $0.status == .needsAttention }.count
        if attention == 0 {
            return readyCount == totalCount ? "Everything is set up" : "\(readyCount) of \(totalCount) areas ready"
        }
        return attention == 1 ? "1 setup step needs attention" : "\(attention) setup steps need attention"
    }

    @MainActor
    static func evaluate(model: AppModel) -> SetupHealthSummary {
        let prefs = model.preferences

        // 1. Accounts
        let accountCount = model.accounts.count
        let accountsReady = accountCount > 0 && !model.needsAccount
        let accountsItem = Item(
            id: "accounts",
            title: "Mail accounts",
            detail: accountsReady
                ? (accountCount == 1 ? "1 account connected" : "\(accountCount) accounts connected")
                : "Connect Gmail, Outlook, or IMAP",
            icon: "at",
            status: accountsReady ? .ready : .needsAttention,
            settingsPage: .accounts,
            ftueStep: .accounts
        )

        // 2. Writing voice
        let activeName = (model.setup?.fullName ?? model.currentProfile().fullName)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let voiceReady = !activeName.isEmpty
        let voiceItem = Item(
            id: "voice",
            title: "Writing voice",
            detail: voiceReady ? "Signed as \(activeName)" : "Add your name and sign-offs",
            icon: "signature",
            status: voiceReady ? .ready : .needsAttention,
            settingsPage: .writing,
            ftueStep: .voice
        )

        // 3. Theme & look
        let lookDetail = model.accentHex != nil
            ? "\(model.theme.name) · Custom accent"
            : "\(model.theme.name) theme"
        let lookItem = Item(
            id: "look",
            title: "Look & theme",
            detail: lookDetail,
            icon: "paintpalette",
            status: .ready,
            settingsPage: .appearance,
            ftueStep: .look
        )

        // 4. Workspace places
        var places: [String] = []
        if model.showsHome { places.append("Home") }
        places.append("Mail")
        if model.calendarIsOn { places.append("Calendar") }
        if model.tasksIsOn { places.append("Tasks") }
        let workspaceItem = Item(
            id: "workspace",
            title: "Workspace",
            detail: places.joined(separator: " · "),
            icon: "square.grid.2x2",
            status: .ready,
            settingsPage: .general,
            ftueStep: .workspace
        )

        // 5. Focus & safety
        let undoText = prefs.undoSendSeconds > 0 ? "\(prefs.undoSendSeconds)s undo send" : "Instant send"
        let trackerText = prefs.blockTrackers ? "Trackers blocked" : "Trackers allowed"
        let focusReady = prefs.undoSendSeconds > 0 || prefs.blockTrackers
        let focusItem = Item(
            id: "focus",
            title: "Focus & safety",
            detail: "\(undoText) · \(trackerText)",
            icon: "bell.badge",
            status: focusReady ? .ready : .optional,
            settingsPage: .mail,
            ftueStep: .focus
        )

        return SetupHealthSummary(items: [accountsItem, voiceItem, lookItem, workspaceItem, focusItem])
    }
}

/// Compact pill or expanded readiness card showing live setup health.
struct SetupHealthBanner: View {
    var summary: SetupHealthSummary
    var compact: Bool = false
    var onTap: (() -> Void)? = nil
    @Environment(\.ink) private var ink
    @State private var hovering = false

    init(summary: SetupHealthSummary, compact: Bool = false, onTap: (() -> Void)? = nil) {
        self.summary = summary
        self.compact = compact
        self.onTap = onTap
    }

    var body: some View {
        if compact {
            compactBody
        } else {
            expandedBody
        }
    }

    @ViewBuilder
    private var compactBody: some View {
        let tone: SettingsBadgePill.Tone = summary.allCoreReady ? .green : .amber
        let icon = summary.allCoreReady ? "checkmark.seal.fill" : "exclamationmark.circle.fill"
        let text = summary.allCoreReady ? "Setup ready" : "\(summary.readyCount)/\(summary.totalCount) ready"
        let pill = SettingsBadgePill(text, icon: icon, tone: tone)

        if let onTap {
            Button(action: onTap) {
                pill.opacity(hovering ? 0.85 : 1)
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .help(summary.headline)
            .accessibilityLabel("\(text). \(summary.headline)")
        } else {
            pill
                .help(summary.headline)
                .accessibilityLabel("\(text). \(summary.headline)")
        }
    }

    @ViewBuilder
    private var expandedBody: some View {
        let content = VStack(alignment: .leading, spacing: Space.s) {
            HStack(alignment: .center, spacing: Space.s) {
                Image(systemName: summary.allCoreReady ? "checkmark.seal.fill" : "sparkles")
                    .icon(IconSize.control, .semibold)
                    .foregroundStyle(summary.allCoreReady ? ink.green : ink.amber)
                    .accessibilityHidden(true)
                Text(summary.headline)
                    .type(.note, .semibold)
                    .foregroundStyle(ink.primary)
                Spacer(minLength: Space.s)
                SettingsBadgePill(
                    "\(summary.readyCount)/\(summary.totalCount) ready",
                    tone: summary.allCoreReady ? .green : .amber
                )
            }
            Flow(spacing: 6, lineSpacing: 6) {
                ForEach(summary.items) { item in
                    HStack(spacing: 5) {
                        Dot(color: statusColour(item.status), size: 6)
                        Text(item.title)
                            .type(.tiny, .medium)
                            .foregroundStyle(ink.primary)
                        Text("· \(item.detail)")
                            .type(.tiny)
                            .foregroundStyle(ink.secondary)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background {
                        let r = settingsCompactRadius(ink)
                        RoundedRectangle(cornerRadius: r, style: .continuous)
                            .fill(ink.style.controls == .lined ? .clear : ink.paper.opacity(ink.isDark ? 0.45 : 0.75))
                    }
                    .overlay {
                        let r = settingsCompactRadius(ink)
                        RoundedRectangle(cornerRadius: r, style: .continuous)
                            .strokeBorder(ink.rule, lineWidth: ink.hairline)
                    }
                }
            }
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .settingsCardSurface()

        if let onTap {
            Button(action: onTap) { content }
                .buttonStyle(.plain)
                .onHover { hovering = $0 }
                .accessibilityLabel(summary.headline)
        } else {
            content
        }
    }

    private func statusColour(_ status: SetupHealthSummary.Item.Status) -> Color {
        switch status {
        case .ready: ink.green
        case .optional: ink.secondary
        case .needsAttention: ink.amber
        }
    }
}

// MARK: - 12. Instant Live Settings Search Index

struct SettingsSearchEntry: Identifiable, Hashable, Sendable {
    var id: String
    var title: String
    var subtitle: String
    var page: SettingsPage
    var icon: String
    var keywords: [String]
}

enum SettingsSearchCatalog {
    static let all: [SettingsSearchEntry] = [
        // General
        SettingsSearchEntry(
            id: "general-opens-on",
            title: "Opening screen",
            subtitle: "Choose whether Woozy Mail opens on Home, Mail, Calendar, Tasks, or where you left off",
            page: .general,
            icon: "macwindow",
            keywords: ["opens on", "startup", "launch", "default", "home", "last used", "start screen"]
        ),
        SettingsSearchEntry(
            id: "general-home",
            title: "Home screen",
            subtitle: "Show or hide the daily Home overview at the top of the sidebar",
            page: .general,
            icon: "house",
            keywords: ["home", "dashboard", "today", "briefing", "overview", "show home"]
        ),
        SettingsSearchEntry(
            id: "general-places-calendar",
            title: "Show Calendar",
            subtitle: "Keep Calendar in the sidebar places, View menu, and command bar",
            page: .general,
            icon: "calendar",
            keywords: ["places", "sidebar", "rail", "hide calendar", "calendar"]
        ),
        SettingsSearchEntry(
            id: "general-places-tasks",
            title: "Show Tasks & active projects",
            subtitle: "Show Tasks and your active Woozy Todo projects in the sidebar",
            page: .general,
            icon: "checklist",
            keywords: ["places", "tasks", "todo", "projects", "rail", "sidebar", "woozy todo"]
        ),
        SettingsSearchEntry(
            id: "general-notifications",
            title: "Mail notification banners",
            subtitle: "Choose which new emails show macOS notification banners",
            page: .general,
            icon: "bell.badge",
            keywords: ["notifications", "banners", "alerts", "needs you", "all mail", "mute", "off"]
        ),
        SettingsSearchEntry(
            id: "general-quiet-hours",
            title: "Quiet hours",
            subtitle: "Pause notification banners at night while keeping your Dock badge up to date",
            page: .general,
            icon: "moon.zzz",
            keywords: ["quiet hours", "night", "do not disturb", "dnd", "from", "until", "sleep", "schedule"]
        ),
        SettingsSearchEntry(
            id: "general-event-alerts",
            title: "Calendar event alerts",
            subtitle: "Alert before timed events and optional morning alerts for all-day events",
            page: .general,
            icon: "calendar.badge.clock",
            keywords: ["event alerts", "reminders", "minutes before", "all day", "all-day", "morning"]
        ),
        SettingsSearchEntry(
            id: "general-task-reminders",
            title: "Task due reminders",
            subtitle: "Remind you at the time a task for today is due",
            page: .general,
            icon: "checkmark.circle",
            keywords: ["task reminders", "due", "alerts", "notifications", "todo"]
        ),
        SettingsSearchEntry(
            id: "general-dock-badge",
            title: "Dock badge",
            subtitle: "Count unread mail that needs you, all unread mail, or hide the badge",
            page: .general,
            icon: "app.badge",
            keywords: ["dock", "badge", "unread", "counter", "count", "red dot"]
        ),
        SettingsSearchEntry(
            id: "general-todo-bar",
            title: "To-do bar",
            subtitle: "Show your tasks in a small bar at the top of the screen (Option-Space)",
            page: .general,
            icon: "menubar.rectangle",
            keywords: ["to-do bar", "todo bar", "menu bar", "option space", "floating", "helper"]
        ),
        SettingsSearchEntry(
            id: "general-clock",
            title: "Clock format",
            subtitle: "Display times in 12-hour (2:30 pm) or 24-hour (14:30) format",
            page: .general,
            icon: "clock",
            keywords: ["clock", "12-hour", "24-hour", "military time", "am", "pm", "time format"]
        ),
        SettingsSearchEntry(
            id: "general-updates",
            title: "Automatic updates",
            subtitle: "Check for new Woozy Mail releases from GitHub automatically",
            page: .general,
            icon: "arrow.down.circle",
            keywords: ["updates", "version", "github", "sparkle", "upgrade", "automatic"]
        ),

        // Accounts
        SettingsSearchEntry(
            id: "accounts-new-mail-from",
            title: "Default sending account",
            subtitle: "Choose which account new emails start from (last used or a specific address)",
            page: .accounts,
            icon: "paperplane",
            keywords: ["from", "sending", "default account", "new emails", "sender", "address"]
        ),
        SettingsSearchEntry(
            id: "accounts-manage",
            title: "Connected mail accounts",
            subtitle: "Add, remove, or check the health of Gmail, Outlook, and IMAP accounts",
            page: .accounts,
            icon: "person.2",
            keywords: ["accounts", "gmail", "outlook", "imap", "connect", "add account", "remove", "login", "password"]
        ),

        // Mail
        SettingsSearchEntry(
            id: "mail-undo-send",
            title: "Undo send delay",
            subtitle: "Hold outgoing emails for 5–30 seconds so you can pull them back",
            page: .mail,
            icon: "arrow.uturn.backward.circle",
            keywords: ["undo send", "delay", "cancel send", "seconds", "safety", "hold"]
        ),
        SettingsSearchEntry(
            id: "mail-reply-default",
            title: "Default reply behavior",
            subtitle: "Choose whether Reply (R) replies to everyone or only the sender",
            page: .mail,
            icon: "arrowshape.turn.up.left.2",
            keywords: ["reply", "reply all", "sender", "everyone", "r key"]
        ),
        SettingsSearchEntry(
            id: "mail-undo-duration",
            title: "Undo toast duration",
            subtitle: "How long Undo stays visible after Archive, Star, or Snooze",
            page: .mail,
            icon: "clock.arrow.circlepath",
            keywords: ["undo", "toast", "archive", "star", "snooze", "seconds"]
        ),
        SettingsSearchEntry(
            id: "mail-mark-read",
            title: "Mark as read on open",
            subtitle: "Automatically mark an email as read when you open it",
            page: .mail,
            icon: "envelope.open",
            keywords: ["read", "unread", "opening", "mark as read"]
        ),
        SettingsSearchEntry(
            id: "mail-remote-images",
            title: "Remote images",
            subtitle: "Load or block pictures hosted on the web inside emails",
            page: .mail,
            icon: "photo",
            keywords: ["pictures", "images", "remote", "web", "privacy", "block images"]
        ),
        SettingsSearchEntry(
            id: "mail-trackers",
            title: "Block email trackers",
            subtitle: "Strip hidden tracking pixels senders use to see when you opened mail",
            page: .mail,
            icon: "eye.slash",
            keywords: ["trackers", "tracking pixels", "privacy", "spy", "block"]
        ),
        SettingsSearchEntry(
            id: "mail-plain-text",
            title: "Open designed emails as plain text",
            subtitle: "Prefer clean plain text over HTML newsletters and styled mail",
            page: .mail,
            icon: "doc.plaintext",
            keywords: ["plain text", "html", "designed emails", "reading", "minimal"]
        ),
        SettingsSearchEntry(
            id: "mail-after-archive",
            title: "After archiving",
            subtitle: "Move to the next email, return to the list, or decide by window width",
            page: .mail,
            icon: "archivebox",
            keywords: ["after archive", "next email", "back to list", "triage", "automatic"]
        ),
        SettingsSearchEntry(
            id: "mail-refresh",
            title: "Check for new mail frequency",
            subtitle: "How often Woozy Mail syncs new messages in the background",
            page: .mail,
            icon: "arrow.clockwise",
            keywords: ["refresh", "sync", "poll", "interval", "seconds", "minutes", "fetch"]
        ),
        SettingsSearchEntry(
            id: "mail-opening-filter",
            title: "Opening inbox filter",
            subtitle: "Start on All, Unread, Important, or where you left off",
            page: .mail,
            icon: "line.3.horizontal.decrease.circle",
            keywords: ["filter", "opening", "all", "unread", "important", "inbox"]
        ),
        SettingsSearchEntry(
            id: "mail-receipts",
            title: "Receipts & newsletters fold",
            subtitle: "Keep low-priority receipts and newsletters folded or open at launch",
            page: .mail,
            icon: "newspaper",
            keywords: ["receipts", "newsletters", "folded", "open", "clutter", "section"]
        ),
        SettingsSearchEntry(
            id: "mail-second-line",
            title: "Second line in mail list",
            subtitle: "Show the action summary or subject line under each sender",
            page: .mail,
            icon: "list.bullet.below.rectangle",
            keywords: ["second line", "preview", "snippet", "subject", "list density", "compact"]
        ),
        SettingsSearchEntry(
            id: "mail-today-strip",
            title: "Today strip beside mail",
            subtitle: "Show today's calendar alongside the open email in wide windows",
            page: .mail,
            icon: "sidebar.right",
            keywords: ["today beside mail", "strip", "calendar", "wide", "layout", "one screen"]
        ),
        SettingsSearchEntry(
            id: "mail-snooze",
            title: "Snooze preset times",
            subtitle: "Customize Tomorrow morning, This weekend, and Later today snooze hours",
            page: .mail,
            icon: "zzz",
            keywords: ["snooze", "tomorrow morning", "weekend", "saturday", "later today", "hours"]
        ),

        // Calendar
        SettingsSearchEntry(
            id: "calendar-week-start",
            title: "Week starts on",
            subtitle: "Start your calendar week on Monday, Sunday, or Saturday",
            page: .calendar,
            icon: "calendar.day.timeline.left",
            keywords: ["week starts", "monday", "sunday", "saturday", "first weekday"]
        ),
        SettingsSearchEntry(
            id: "calendar-opens-on",
            title: "Calendar opening view",
            subtitle: "Open Calendar on Day, Week, Month, or where you left off",
            page: .calendar,
            icon: "rectangle.grid.3x2",
            keywords: ["calendar opens", "day", "week", "month", "view", "last used"]
        ),
        SettingsSearchEntry(
            id: "calendar-weekends",
            title: "Show weekends",
            subtitle: "Include Saturday and Sunday in week views",
            page: .calendar,
            icon: "sun.max",
            keywords: ["weekends", "saturday", "sunday", "work week", "5 day", "7 day"]
        ),
        SettingsSearchEntry(
            id: "calendar-day-starts",
            title: "Day starts at hour",
            subtitle: "First hour scrolled into view when opening a day or week",
            page: .calendar,
            icon: "sunrise",
            keywords: ["days start", "morning", "scroll", "working hours", "hour"]
        ),
        SettingsSearchEntry(
            id: "calendar-second-timezone",
            title: "Second time zone",
            subtitle: "Display a companion time zone column beside day and week hours",
            page: .calendar,
            icon: "globe",
            keywords: ["time zone", "timezone", "second", "world clock", "utc", "travel", "free times"]
        ),
        SettingsSearchEntry(
            id: "calendar-new-event-length",
            title: "Default new event length",
            subtitle: "Set default meeting duration (30 min, 1 h, 1 h 30, 2 h, or last picked)",
            page: .calendar,
            icon: "timer",
            keywords: ["event length", "duration", "minutes", "meeting", "30 min", "1 hour"]
        ),
        SettingsSearchEntry(
            id: "calendar-new-event-hour",
            title: "Default new event start hour",
            subtitle: "Default starting hour when adding an event on a future day",
            page: .calendar,
            icon: "clock.badge.plus",
            keywords: ["starts at", "new event", "default time", "hour"]
        ),
        SettingsSearchEntry(
            id: "calendar-default-calendar",
            title: "Default calendar for new events",
            subtitle: "Pick which editable calendar new events go into",
            page: .calendar,
            icon: "calendar.badge.plus",
            keywords: ["goes in", "default calendar", "main calendar", "account calendar"]
        ),

        // Tasks
        SettingsSearchEntry(
            id: "tasks-opens-on",
            title: "Tasks opening view",
            subtitle: "Open projects in Tree, Table, Board, or where you left off",
            page: .tasks,
            icon: "square.grid.2x2",
            keywords: ["tasks opens", "tree", "table", "board", "kanban", "projects"]
        ),
        SettingsSearchEntry(
            id: "tasks-tree-direction",
            title: "Project tree flow direction",
            subtitle: "Lay out project trees left-to-right, top-to-bottom, or as last picked",
            page: .tasks,
            icon: "arrow.triangle.branch",
            keywords: ["trees run", "horizontal", "vertical", "left to right", "top to bottom", "direction", "axis"]
        ),
        SettingsSearchEntry(
            id: "tasks-table-sort",
            title: "Tasks table sort order",
            subtitle: "Default column sorting for the project tasks table",
            page: .tasks,
            icon: "arrow.up.arrow.down",
            keywords: ["sort", "table", "order", "due", "priority", "status"]
        ),

        // Writing
        SettingsSearchEntry(
            id: "writing-profile",
            title: "Your name & sign-offs",
            subtitle: "Set your full name, casual sign-off, formal sign-off, and writing style",
            page: .writing,
            icon: "person.text.rectangle",
            keywords: ["name", "sign-off", "sign off", "signature", "casual", "formal", "voice", "tone", "style", "how you write"]
        ),
        SettingsSearchEntry(
            id: "writing-drafts-ahead",
            title: "Write replies ahead",
            subtitle: "Prepare draft replies automatically for mail that needs you",
            page: .writing,
            icon: "sparkles",
            keywords: ["write ahead", "predraft", "auto draft", "ai", "replies", "drafts"]
        ),
        SettingsSearchEntry(
            id: "writing-draft-writer",
            title: "Reply draft writer model",
            subtitle: "Choose Claude when configured or only the on-device Mac model",
            page: .writing,
            icon: "cpu",
            keywords: ["written by", "claude", "on device", "local model", "ai", "apple intelligence", "writer"]
        ),
        SettingsSearchEntry(
            id: "writing-snippets",
            title: "Text snippets",
            subtitle: "Create reusable templates and shortcuts that expand while typing",
            page: .writing,
            icon: "text.insert",
            keywords: ["snippets", "templates", "canned responses", "shortcuts", "expand", "macros"]
        ),

        // Appearance
        SettingsSearchEntry(
            id: "appearance-themes",
            title: "Themes & mood presets",
            subtitle: "Preview and switch between Classic, Dusk, Sakura, Editorial, Terminal, Neubrutal, and more",
            page: .appearance,
            icon: "swatchpalette",
            keywords: ["theme", "mood", "preset", "classic", "dusk", "sakura", "bento", "atelier", "blueprint", "editorial", "terminal", "neubrutal", "swiss", "synthwave", "parchment", "riso", "graphite"]
        ),
        SettingsSearchEntry(
            id: "appearance-accent",
            title: "Accent colour",
            subtitle: "Pick one custom accent colour across every theme",
            page: .appearance,
            icon: "drop.halffull",
            keywords: ["accent", "colour", "color", "tint", "highlight", "swatch", "picker"]
        ),
        SettingsSearchEntry(
            id: "appearance-mode",
            title: "Light or dark appearance",
            subtitle: "Match macOS or lock Woozy Mail to Light or Dark mode",
            page: .appearance,
            icon: "circle.lefthalf.filled",
            keywords: ["light", "dark", "system", "appearance", "mode", "match mac"]
        ),
        SettingsSearchEntry(
            id: "appearance-surface",
            title: "Surface & depth",
            subtitle: "Choose solid paper, frosted glass, crisp ruled hairlines, and shadow depth",
            page: .appearance,
            icon: "square.3.layers.3d",
            keywords: ["surface", "glass", "frosted", "solid", "ruled", "depth", "shadows", "flat", "elevated"]
        ),
        SettingsSearchEntry(
            id: "appearance-selection-corners",
            title: "Selection style & corners",
            subtitle: "Customize active row highlights, corner roundness, and list dividers",
            page: .appearance,
            icon: "rectangle.roundedtop",
            keywords: ["selection", "corners", "square", "soft", "round", "dividers", "hairlines", "inverted", "accent bar"]
        ),
        SettingsSearchEntry(
            id: "appearance-typography",
            title: "Font & text size",
            subtitle: "Choose System, Rounded, Serif, or Mono type and adjust reading size",
            page: .appearance,
            icon: "textformat.size",
            keywords: ["font", "typography", "text size", "serif", "mono", "rounded", "larger", "small", "scale"]
        ),
        SettingsSearchEntry(
            id: "appearance-contrast",
            title: "Increase contrast",
            subtitle: "Firmer borders, solid panels, and darker secondary text",
            page: .appearance,
            icon: "accessibility",
            keywords: ["contrast", "accessibility", "borders", "readable", "high contrast"]
        ),
        SettingsSearchEntry(
            id: "appearance-theme-colours",
            title: "Custom theme colours",
            subtitle: "Override background, panel, text, and accent colours for the active theme",
            page: .appearance,
            icon: "eyedropper",
            keywords: ["theme colours", "colors", "background", "panels", "override", "custom"]
        ),
        SettingsSearchEntry(
            id: "appearance-home-picture",
            title: "Home picture & desktop wallpaper",
            subtitle: "Pick a custom Home backdrop photo or softly blur your Mac wallpaper",
            page: .appearance,
            icon: "photo.on.rectangle.angled",
            keywords: ["home picture", "wallpaper", "backdrop", "background", "desktop", "photo"]
        ),

        // Shortcuts
        SettingsSearchEntry(
            id: "shortcuts-reference",
            title: "Keyboard shortcuts",
            subtitle: "Browse every keybinding for Mail, Calendar, Tasks, and global commands",
            page: .shortcuts,
            icon: "keyboard",
            keywords: ["shortcuts", "keys", "hotkeys", "keybindings", "command", "j", "k", "e", "r", "archive", "snooze"]
        ),
    ]

    static func search(_ query: String) -> [SettingsSearchEntry] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return [] }
        let tokens = trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !tokens.isEmpty else { return [] }

        var scored: [(entry: SettingsSearchEntry, score: Int, index: Int)] = []
        for (index, entry) in all.enumerated() {
            let title = entry.title.lowercased()
            let subtitle = entry.subtitle.lowercased()
            let pageTitle = entry.page.title.lowercased()
            let keywords = entry.keywords.map { $0.lowercased() }

            var totalScore = 0
            var matchesAll = true
            for token in tokens {
                if title.hasPrefix(token) {
                    totalScore += 100
                } else if title.contains(token) {
                    totalScore += 70
                } else if keywords.contains(where: { $0 == token }) {
                    totalScore += 60
                } else if keywords.contains(where: { $0.hasPrefix(token) }) {
                    totalScore += 45
                } else if keywords.contains(where: { $0.contains(token) }) {
                    totalScore += 30
                } else if pageTitle.contains(token) {
                    totalScore += 20
                } else if subtitle.contains(token) {
                    totalScore += 15
                } else {
                    matchesAll = false
                    break
                }
            }
            if matchesAll {
                scored.append((entry, totalScore, index))
            }
        }

        return scored
            .sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.index < rhs.index
            }
            .map(\.entry)
    }
}
