// Settings' Appearance parts: live interactive workspace preview, one-click aesthetic moods, categorized theme picker with rich miniature tiles, curated accent swatch palette alongside the system colour wheel, per-theme colour customizers with hex tags, Home on/off, and Home's picture controls.
import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Live Workspace Preview

/// A live miniature preview of Mail & Calendar wearing the exact active theme, accent, custom colours, surface,
/// corners, selection, shadows, dividers, font and text size — updating in real time on every change.
struct AppearanceLivePreview: View {
    @Bindable var model: AppModel
    @Environment(\.ink) private var ink
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let outerShape = RoundedRectangle(cornerRadius: max(ink.radius.sheet, 12), style: .continuous)
        let innerRadius = max(ink.radius.sheet * 0.65, ink.radius.card * 0.75)
        let innerShape = RoundedRectangle(cornerRadius: innerRadius, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            // Header strip: active theme name, mode summary, and live 8-dot palette ribbon.
            HStack(spacing: Space.s) {
                Text(model.theme.name)
                    .type(.note, .semibold)
                    .foregroundStyle(ink.primary)
                Text(statusSummary)
                    .type(.small)
                    .foregroundStyle(ink.secondary)
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    ForEach(Array(ink.dots.enumerated()), id: \.offset) { _, dot in
                        if ink.mark.square {
                            Rectangle().fill(dot).frame(width: 7, height: 7)
                        } else {
                            Circle().fill(dot).frame(width: 7, height: 7)
                        }
                    }
                }
                .accessibilityHidden(true)
            }
            .padding(.horizontal, Space.m)
            .padding(.vertical, Space.s)
            .background(ink.paper.opacity(ink.sheet.glass == nil ? 0.65 : 0.45))
            .overlay(alignment: .bottom) {
                Rectangle().fill(ink.rule).frame(height: ink.hairline)
            }

            // Live two-pane miniature workspace over the theme's ground wash or flat surface.
            ZStack {
                GroundFill()
                HStack(alignment: .top, spacing: Space.s) {
                    // Miniature mail list showing active row selection, dividers, font and corners.
                    VStack(alignment: .leading, spacing: ink.style.rowRules ? 0 : 4) {
                        previewRow(sender: "Maya Lin", subject: "Design sync notes", time: "10:24", unread: true, open: true)
                        previewRow(sender: "Sam Patel", subject: "Lunch tomorrow?", time: "9:40", unread: false, open: false)
                        previewRow(sender: "Alex Chen", subject: "Q3 roadmap draft", time: "8:15", unread: true, open: false)
                    }
                    .padding(6)
                    .frame(width: 174, alignment: .topLeading)
                    .frame(maxHeight: .infinity, alignment: .topLeading)
                    .floodPane()

                    // Miniature reading & calendar sheet showing glass/paper fill, shadows, card surface, and accent button.
                    VStack(alignment: .leading, spacing: Space.s) {
                        HStack(alignment: .firstTextBaseline) {
                            Text("Design sync notes")
                                .type(.note, .semibold)
                                .foregroundStyle(ink.primary)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Text("10:24 am")
                                .type(.small)
                                .foregroundStyle(ink.secondary)
                        }
                        Text("Maya Lin · Ready for review before Friday's launch.")
                            .type(.small)
                            .foregroundStyle(ink.secondary)
                            .lineLimit(1)

                        // In-flow card showing card surface (filled vs ruled) + calendar pill.
                        HStack(spacing: Space.s) {
                            RoundedRectangle(cornerRadius: max(ink.radius.compact * 0.5, 2), style: .continuous)
                                .fill(ink.dots[0])
                                .frame(width: 3, height: 22)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Design Review")
                                    .type(.small, .semibold)
                                    .foregroundStyle(ink.primary)
                                Text("Fri · 2:00 – 2:45 pm")
                                    .type(.small)
                                    .foregroundStyle(ink.secondary)
                            }
                            Spacer(minLength: 0)
                            Text("Reply")
                                .type(.small, .semibold)
                                .foregroundStyle(ink.onAccent)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background {
                                    RoundedRectangle(cornerRadius: ink.radius.compact, style: .continuous)
                                        .fill(ink.accent)
                                }
                        }
                        .padding(.horizontal, Space.s)
                        .padding(.vertical, 6)
                        .cardSurface(radius: max(ink.radius.card * 0.7, 2), fill: ink.card)
                    }
                    .padding(Space.m)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background {
                        if let glass = ink.sheet.glass {
                            innerShape.fill(glass)
                        } else {
                            innerShape.fill(ink.paper)
                        }
                    }
                    .overlay {
                        innerShape.strokeBorder(ink.sheet.edge, lineWidth: ink.sheet.edgeWidth)
                    }
                    .shadows(ink.sheet.shadows, shape: innerShape)
                    .padding(.vertical, Space.s)
                    .padding(.trailing, Space.s)
                }
            }
            .frame(height: 146)
        }
        .clipShape(outerShape)
        .overlay {
            outerShape.strokeBorder(ink.rule, lineWidth: max(ink.hairline, 0.75))
        }
        .animation(Moves.snappy(reduce: reduceMotion), value: ink)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Live preview of \(model.theme.name) theme, \(statusSummary)")
    }

    private func previewRow(sender: String, subject: String, time: String, unread: Bool, open: Bool) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Group {
                if unread {
                    if ink.mark.square {
                        Rectangle().fill(ink.accent).frame(width: 6, height: 6)
                    } else {
                        Circle().fill(ink.accent).frame(width: 6, height: 6)
                    }
                } else {
                    Color.clear.frame(width: 6, height: 6)
                }
            }
            .padding(.top, 5)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(sender)
                        .type(.small, unread ? .semibold : .regular)
                        .foregroundStyle(ink.primary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text(time)
                        .type(.small)
                        .foregroundStyle(ink.secondary)
                }
                Text(subject)
                    .type(.small)
                    .foregroundStyle(ink.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .rowSurface(open: open, marked: false, hovering: false, radius: ink.radius.control, openFill: ink.paper)
        .rowRule()
    }

    private var statusSummary: String {
        var parts: [String] = [ink.isDark ? "Dark" : "Light"]
        if ink.sheet.glass != nil {
            parts.append("Frosted glass")
        } else if ink.style.cards == .ruled {
            parts.append("Crisp ruled")
        } else {
            parts.append("Solid paper")
        }
        return parts.joined(separator: " · ")
    }
}

// MARK: - One-Click Aesthetic Mood Presets

/// A curated starting point combining a theme with matching Look craft choices (surface, selection, depth, corners, font).
struct AppearanceMood: Identifiable, Sendable {
    let id: String
    let name: String
    let subtitle: String
    let themeID: String
    let swatch: UInt32
    let font: LookFont
    let corners: LookCorners
    let surface: LookSurface
    let selection: LookSelection
    let depth: LookDepth
    let dividers: LookDividers

    static let all: [AppearanceMood] = [
        AppearanceMood(
            id: "studio", name: "Clean Studio", subtitle: "Crisp & minimal",
            themeID: "classic", swatch: 0x0058D0,
            font: .system, corners: .soft, surface: .solid, selection: .wash, depth: .soft, dividers: .hidden
        ),
        AppearanceMood(
            id: "botanical", name: "Botanical Glass", subtitle: "Sage frosted calm",
            themeID: "matcha", swatch: 0x2C6E46,
            font: .theme, corners: .round, surface: .glass, selection: .bar, depth: .soft, dividers: .hidden
        ),
        AppearanceMood(
            id: "swiss", name: "Swiss Modern", subtitle: "Bauhaus & signal red",
            themeID: "swiss", swatch: 0xCC2416,
            font: .theme, corners: .theme, surface: .theme, selection: .bar, depth: .theme, dividers: .shown
        ),
        AppearanceMood(
            id: "atelier", name: "Parisian Atelier", subtitle: "Ivory & antique gold",
            themeID: "atelier", swatch: 0x825617,
            font: .theme, corners: .theme, surface: .theme, selection: .bar, depth: .flat, dividers: .shown
        ),
        AppearanceMood(
            id: "reading", name: "Warm Reading", subtitle: "Book paper & serif",
            themeID: "parchment", swatch: 0x1A6E6A,
            font: .serif, corners: .soft, surface: .solid, selection: .bar, depth: .flat, dividers: .shown
        ),
        AppearanceMood(
            id: "synth", name: "Synthwave Neon", subtitle: "Ultraviolet glow",
            themeID: "synthwave", swatch: 0xCC22A8,
            font: .theme, corners: .soft, surface: .glass, selection: .bar, depth: .elevated, dividers: .hidden
        ),
    ]

    @MainActor func matches(_ model: AppModel) -> Bool {
        let p = model.preferences
        return model.themeID == themeID
            && model.accentHex == nil
            && p.font == font
            && p.corners == corners
            && p.surface == surface
            && p.selection == selection
            && p.depth == depth
            && p.dividers == dividers
    }

    @MainActor func apply(to model: AppModel) {
        let p = model.preferences
        model.setTheme(themeID)
        model.setAccent(nil)
        p.font = font
        p.corners = corners
        p.surface = surface
        p.selection = selection
        p.depth = depth
        p.dividers = dividers
    }
}

struct MoodPresetStrip: View {
    @Bindable var model: AppModel
    @Environment(\.ink) private var ink
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 160), spacing: Space.s)],
            alignment: .leading,
            spacing: Space.s
        ) {
            ForEach(AppearanceMood.all) { mood in
                MoodChip(mood: mood, active: mood.matches(model)) {
                    withAnimation(Moves.snappy(reduce: reduceMotion)) {
                        mood.apply(to: model)
                    }
                }
            }
        }
        .padding(.vertical, 2)
    }
}

private struct MoodChip: View {
    var mood: AppearanceMood
    var active: Bool
    var pick: () -> Void
    @Environment(\.ink) private var ink
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ink.radius.control, style: .continuous)
        Button(action: pick) {
            HStack(spacing: Space.s) {
                Circle()
                    .fill(Color.hex(mood.swatch))
                    .frame(width: 10, height: 10)
                    .overlay(Circle().strokeBorder(.white.opacity(0.45), lineWidth: 0.75))
                VStack(alignment: .leading, spacing: 0) {
                    Text(mood.name)
                        .type(.small, active ? .semibold : .medium)
                        .foregroundStyle(ink.primary)
                        .lineLimit(1)
                    Text(mood.subtitle)
                        .type(.small)
                        .foregroundStyle(ink.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Space.m)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                shape.fill(active ? ink.selection : (hovering ? ink.hover : ink.wash))
            }
            .overlay {
                shape.strokeBorder(active ? ink.choiceMark : ink.rule, lineWidth: active ? Stroke.outline : ink.hairline)
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .focusRing(radius: ink.radius.control)
        .onHover { hovering = $0 }
        .animation(Moves.hover, value: hovering)
        .accessibilityLabel("\(mood.name) preset, \(mood.subtitle)")
        .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - Categorized Theme Picker

struct ThemePicker: View {
    @Bindable var model: AppModel
    @Environment(\.ink) private var ink
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var filter: ThemeCategory? = nil

    private var visibleThemes: [Theme] {
        guard let filter else { return Theme.all }
        return Theme.all.filter { $0.category == filter }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            // Category filter pills for quick browsing across all 15 themes.
            HStack(spacing: Space.xs) {
                CategoryFilterPill(title: "All", count: Theme.all.count, active: filter == nil) {
                    withAnimation(Moves.snappy(reduce: reduceMotion)) { filter = nil }
                }
                ForEach(ThemeCategory.allCases) { category in
                    let count = Theme.all.filter { $0.category == category }.count
                    CategoryFilterPill(title: category.title, count: count, active: filter == category) {
                        withAnimation(Moves.snappy(reduce: reduceMotion)) { filter = category }
                    }
                }
                Spacer(minLength: 0)
            }

            // A balanced 4-column grid that keeps every tile crisp and aligned inside Settings.
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 132, maximum: 164), spacing: Space.m, alignment: .top)], alignment: .leading, spacing: Space.m) {
                ForEach(visibleThemes) { theme in
                    ThemeTile(theme: theme, on: theme.id == model.themeID) {
                        withAnimation(Moves.snappy(reduce: reduceMotion)) {
                            model.setTheme(theme.id)
                        }
                    }
                }
            }
            if !model.theme.hasItsFont(), let font = model.theme.font {
                Text(font.howToGet).type(.note).foregroundStyle(ink.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct CategoryFilterPill: View {
    var title: String
    var count: Int
    var active: Bool
    var pick: () -> Void
    @Environment(\.ink) private var ink
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ink.radius.compact, style: .continuous)
        Button(action: pick) {
            HStack(spacing: 4) {
                Text(title)
                    .type(.small, active ? .semibold : .medium)
                    .foregroundStyle(active ? ink.onAccent : ink.primary)
                Text("\(count)")
                    .type(.small)
                    .foregroundStyle(active ? ink.onAccent.opacity(0.82) : ink.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background {
                shape.fill(active ? ink.accent : (hovering ? ink.hover : ink.wash))
            }
            .overlay {
                if !active {
                    shape.strokeBorder(ink.rule, lineWidth: ink.hairline)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .focusRing(radius: ink.radius.compact)
        .onHover { hovering = $0 }
        .animation(Moves.hover, value: hovering)
        .accessibilityLabel("\(title) themes, \(count)")
        .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - Curated Accent Palette + Wheel

/// One accent colour for every theme: 10 curated tactile swatches alongside the Mac's colour wheel, worn live as it
/// moves, plus a hex readout and a way back to the theme's own.
struct AccentRow: View {
    static let id = "accent-row"
    @Bindable var model: AppModel
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    struct Swatch: Identifiable, Sendable {
        let id: String
        let name: String
        let hex: String
        let value: UInt32
    }

    static let swatches: [Swatch] = [
        Swatch(id: "cobalt", name: "Cobalt", hex: "#2570E6", value: 0x2570E6),
        Swatch(id: "forest", name: "Forest", hex: "#2C6E46", value: 0x2C6E46),
        Swatch(id: "berry", name: "Berry", hex: "#A8295C", value: 0xA8295C),
        Swatch(id: "sunset", name: "Sunset", hex: "#D44828", value: 0xD44828),
        Swatch(id: "iris", name: "Iris", hex: "#6B4CE6", value: 0x6B4CE6),
        Swatch(id: "teal", name: "Teal", hex: "#167A78", value: 0x167A78),
        Swatch(id: "amber", name: "Amber", hex: "#D97706", value: 0xD97706),
        Swatch(id: "crimson", name: "Crimson", hex: "#C82838", value: 0xC82838),
        Swatch(id: "plum", name: "Plum", hex: "#8E3B9E", value: 0x8E3B9E),
        Swatch(id: "slate", name: "Slate", hex: "#475569", value: 0x475569),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: 7) {
                ForEach(Self.swatches) { swatch in
                    let active = model.accentHex?.uppercased() == swatch.hex
                    AccentSwatchDot(swatch: swatch, active: active) {
                        withAnimation(Moves.snappy(reduce: reduceMotion)) {
                            model.setAccent(swatch.hex)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: Space.m) {
                if isSnapshot {
                    // Pictures can't draw the AppKit well: the colour in a small round swatch.
                    Circle().fill(shown).frame(width: 22, height: 22)
                        .overlay(Circle().strokeBorder(ink.rule, lineWidth: ink.hairline))
                } else {
                    ColorPicker("Custom colour", selection: picked, supportsOpacity: false)
                        .labelsHidden()
                        .help("Pick any colour. It is adjusted only as far as it needs to be to stay readable.")
                }
                Text(currentHex)
                    .type(.small)
                    .monospaced()
                    .foregroundStyle(ink.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background {
                        RoundedRectangle(cornerRadius: ink.radius.compact, style: .continuous)
                            .fill(ink.wash)
                    }
                if model.accentHex != nil {
                    TextButton(title: "Use the theme's colour", tone: .quiet, help: "Back to \(model.theme.name)'s own accent") {
                        withAnimation(Moves.snappy(reduce: reduceMotion)) {
                            model.setAccent(nil)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: Height.compact)
        }
    }

    /// The colour as picked (not as adjusted), or the theme's own.
    private var shown: Color { AccentColour.parse(model.accentHex)?.color ?? ink.accent }

    private var currentHex: String {
        model.accentHex?.uppercased() ?? AccentColour.hex(Contrast.RGBA(ink.accent))
    }

    private var picked: Binding<Color> {
        Binding(get: { shown }, set: { model.setAccent(AccentColour.hex(Contrast.RGBA($0))) })
    }
}

private struct AccentSwatchDot: View {
    var swatch: AccentRow.Swatch
    var active: Bool
    var pick: () -> Void
    @Environment(\.ink) private var ink
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        Button(action: pick) {
            ZStack {
                Circle()
                    .fill(Color.hex(swatch.value))
                    .frame(width: 20, height: 20)
                    .overlay {
                        Circle().strokeBorder(.black.opacity(0.14), lineWidth: 0.75)
                    }
                if active {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white)
                }
            }
            .padding(2)
            .overlay {
                if active {
                    Circle().strokeBorder(ink.choiceMark, lineWidth: Stroke.outline)
                } else if hovering {
                    Circle().strokeBorder(ink.secondary.opacity(0.6), lineWidth: 1)
                }
            }
            .scaleEffect(hovering && !reduceMotion ? 1.1 : 1)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .focusRing(radius: 12)
        .onHover { hovering = $0 }
        .animation(Moves.hover, value: hovering)
        .help("\(swatch.name) (\(swatch.hex))")
        .accessibilityLabel("\(swatch.name) accent")
        .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - Per-Theme Custom Colours

/// One compact visual colour card for customising a single role (Background, Panels, Text, Accent) on the active theme.
struct ThemeColourCard: View {
    @Bindable var model: AppModel
    var role: ThemeColours.Role
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot
    @State private var hovering = false

    var body: some View {
        let hex = model.colours(dark: ink.askedDark)[role]
        let shape = RoundedRectangle(cornerRadius: max(ink.radius.card * 0.85, 6), style: .continuous)
        HStack(spacing: Space.m) {
            RoundedRectangle(cornerRadius: max(ink.radius.compact, 4), style: .continuous)
                .fill(shown)
                .frame(width: 28, height: 28)
                .overlay {
                    RoundedRectangle(cornerRadius: max(ink.radius.compact, 4), style: .continuous)
                        .strokeBorder(ink.rule, lineWidth: 1)
                }
            VStack(alignment: .leading, spacing: 1) {
                Text(role.title)
                    .type(.note, .semibold)
                    .foregroundStyle(ink.primary)
                Text(hex ?? AccentColour.hex(Contrast.RGBA(shown)))
                    .type(.small)
                    .monospaced()
                    .foregroundStyle(hex != nil ? ink.accentText : ink.secondary)
            }
            Spacer(minLength: 4)
            if hex != nil {
                Button {
                    model.setThemeColour(role, nil, dark: ink.askedDark)
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(ink.secondary)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(ink.wash))
                }
                .buttonStyle(.plain)
                .focusRing(radius: 11)
                .help("Back to \(model.theme.name)'s own \(role.title.lowercased())")
                .accessibilityLabel("Reset \(role.title.lowercased())")
            }
            if !isSnapshot {
                ColorPicker(role.title, selection: picked, supportsOpacity: false)
                    .labelsHidden()
                    .help("Pick any colour for \(model.theme.name)'s \(role.title.lowercased()).")
            }
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, 9)
        .background {
            shape.fill(hovering ? ink.hover : ink.wash.opacity(0.55))
        }
        .overlay {
            shape.strokeBorder(hex != nil ? ink.choiceMark.opacity(0.65) : ink.rule, lineWidth: ink.hairline)
        }
        .onHover { hovering = $0 }
        .animation(Moves.hover, value: hovering)
    }

    private var shown: Color {
        if let picked = AccentColour.parse(model.colours(dark: ink.askedDark)[role]) { return picked.color }
        switch role {
        case .background: return ink.style.flood?.block ?? ink.ground.base
        case .panels: return ink.paper
        case .text: return ink.primary
        case .accent: return ink.accent
        }
    }

    private var picked: Binding<Color> {
        Binding(get: { shown }, set: { model.setThemeColour(role, AccentColour.hex(Contrast.RGBA($0)), dark: ink.askedDark) })
    }
}

/// The colours of your own on the theme worn: a well for each of background, panels, text and accent, kept for this theme
/// in the appearance on show, each with a live hex badge and a way back to the theme's own.
struct ThemeColourRow: View {
    @Bindable var model: AppModel
    var role: ThemeColours.Role
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot

    var body: some View {
        let hex = model.colours(dark: ink.askedDark)[role]
        HStack(spacing: Space.m) {
            if isSnapshot {
                // Pictures can't draw the AppKit well: the colour in a small round swatch.
                Circle().fill(shown).frame(width: 22, height: 22)
                    .overlay(Circle().strokeBorder(ink.rule, lineWidth: ink.hairline))
            } else {
                ColorPicker(role.title, selection: picked, supportsOpacity: false)
                    .labelsHidden()
                    .help("Pick any colour for \(model.theme.name)'s \(role.title.lowercased()).")
            }
            Text(hex ?? AccentColour.hex(Contrast.RGBA(shown)))
                .type(.small)
                .monospaced()
                .foregroundStyle(hex != nil ? ink.primary : ink.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background {
                    RoundedRectangle(cornerRadius: ink.radius.compact, style: .continuous)
                        .fill(ink.wash)
                }
            if hex != nil {
                TextButton(title: "Use the theme's", tone: .quiet, help: "Back to \(model.theme.name)'s own \(role.title.lowercased())") {
                    model.setThemeColour(role, nil, dark: ink.askedDark)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: Height.compact)
    }

    /// The colour as picked (not as adjusted), or what the theme draws there now.
    private var shown: Color {
        if let picked = AccentColour.parse(model.colours(dark: ink.askedDark)[role]) { return picked.color }
        switch role {
        case .background: return ink.style.flood?.block ?? ink.ground.base
        case .panels: return ink.paper
        case .text: return ink.primary
        case .accent: return ink.accent
        }
    }

    private var picked: Binding<Color> {
        Binding(get: { shown }, set: { model.setThemeColour(role, AccentColour.hex(Contrast.RGBA($0)), dark: ink.askedDark) })
    }
}

/// Every colour picked for the theme worn, in the appearance on show, back to the theme's own.
struct ThemeColoursReset: View {
    @Bindable var model: AppModel
    @Environment(\.ink) private var ink

    var body: some View {
        if !model.colours(dark: ink.askedDark).isEmpty {
            TextButton(title: "Use \(model.theme.name)'s own colours", tone: .quiet, help: "Every colour picked for \(model.theme.name) back to the theme's") {
                model.resetThemeColours(dark: ink.askedDark)
            }
        }
    }
}

// MARK: - Rich Theme Tiles

/// One theme: a miniature window drawn in that theme (its ground, glass/paper sheet, card, accent mark and dots),
/// an active badge or dark-only moon badge, and its name underneath.
private struct ThemeTile: View {
    var theme: Theme
    var on: Bool
    var pick: () -> Void
    @Environment(\.ink) private var ink
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        Button(action: pick) {
            VStack(alignment: .leading, spacing: Space.xs) {
                // Inked reads the theme from outside it, so the tile's own theme goes on after.
                // The tile's box is fixed here, so every theme's picture is the same size whatever it draws.
                Color.clear
                    .frame(maxWidth: .infinity).frame(height: 78)
                    .overlay { ThemePreview().inked().environment(\.theme, theme.id) }
                    .overlay(alignment: .topTrailing) {
                        if on {
                            Image(systemName: "checkmark")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(ink.onAccent)
                                .frame(width: 17, height: 17)
                                .background(Circle().fill(ink.accent))
                                .padding(6)
                        } else if theme.alwaysDark {
                            Image(systemName: "moon.fill")
                                .font(.system(size: 8, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.85))
                                .frame(width: 17, height: 17)
                                .background(Circle().fill(.black.opacity(0.45)))
                                .padding(6)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: ink.radius.card, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: ink.radius.card, style: .continuous)
                            .strokeBorder(on ? ink.choiceMark : (hovering ? ink.secondary : ink.rule), lineWidth: on ? Stroke.ring : ink.hairline)
                    }
                    .scaleEffect(hovering && !reduceMotion ? 1.02 : 1)
                HStack(spacing: 4) {
                    Text(theme.name)
                        .type(.note, on ? .semibold : .regular)
                        .foregroundStyle(ink.primary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusRing(radius: ink.radius.card)
        .onHover { hovering = $0 }
        .animation(Moves.hover, value: hovering)
        .help(theme.summary)
        .accessibilityLabel("\(theme.name) theme")
        .accessibilityHint(theme.summary)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
}

/// The picture inside a tile, in whatever theme the environment wears.
private struct ThemePreview: View {
    @Environment(\.ink) private var ink

    var body: some View {
        if ink.style.cards == .ruled { ruled } else { filled }
    }

    /// A ruled style's own preview: crisp lines on its ground, optional head rule, hairline dividers, and its accent mark.
    private var ruled: some View {
        ZStack(alignment: .topLeading) {
            GroundFill()
            VStack(alignment: .leading, spacing: 3) {
                if ink.style.headRule > 0 {
                    Rectangle().fill(ink.primary).frame(height: min(ink.style.headRule, 1.5))
                }
                Rectangle().fill(ink.primary).frame(width: 50, height: 1.5)
                Rectangle().fill(ink.primary).frame(width: 34, height: 1.5).padding(.leading, 12)
                Rectangle().fill(ink.rule).frame(height: 0.75).padding(.top, 5)
                HStack(spacing: 4) {
                    if ink.style.selection == .bar {
                        Rectangle().fill(ink.accent).frame(width: 2, height: 9)
                    }
                    Rectangle().fill(ink.secondary).frame(width: 30, height: 1.5)
                }
                Rectangle().fill(ink.rule).frame(height: 0.75)
            }
            .padding(.top, 11)
            .padding(.horizontal, 9)
            Group {
                if ink.mark.square {
                    Rectangle().fill(ink.accent).frame(width: 12, height: 12)
                } else {
                    Circle().fill(ink.accent).frame(width: 13, height: 13)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            .padding(8)
        }
        .accessibilityHidden(true)
    }

    private var filled: some View {
        ZStack(alignment: .topLeading) {
            GroundFill()
            HStack(alignment: .top, spacing: 6) {
                VStack(alignment: .leading, spacing: 4) {
                    Capsule().fill(ink.primary).frame(width: 22, height: 3)
                    Capsule().fill(ink.secondary.opacity(0.7)).frame(width: 16, height: 3)
                    Capsule().fill(ink.secondary.opacity(0.7)).frame(width: 19, height: 3)
                    Spacer(minLength: 0)
                    HStack(spacing: 2.5) {
                        Circle().fill(ink.dots[0]).frame(width: 4, height: 4)
                        Circle().fill(ink.dots[1]).frame(width: 4, height: 4)
                        Circle().fill(ink.dots[2]).frame(width: 4, height: 4)
                    }
                }
                .padding(.top, 10)
                .padding(.bottom, 8)
                .padding(.leading, 8)
                .frame(maxHeight: .infinity, alignment: .top)
                .floodPane()

                let corner = ink.radius.sheet == 0 ? CGFloat(0) : max(ink.radius.sheet / 2.5, 2)
                let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
                VStack(alignment: .leading, spacing: 4) {
                    Capsule().fill(ink.primary).frame(width: 42, height: 4)
                    Capsule().fill(ink.secondary.opacity(0.7)).frame(width: 54, height: 3)
                    RoundedRectangle(cornerRadius: corner > 0 ? 3 : 0, style: .continuous).fill(ink.card).frame(height: 13)
                        .overlay {
                            if let outline = ink.style.outline {
                                RoundedRectangle(cornerRadius: corner > 0 ? 3 : 0, style: .continuous)
                                    .strokeBorder(outline.colour, lineWidth: 0.75)
                            }
                        }
                    RoundedRectangle(cornerRadius: corner > 0 ? 3.5 : 0, style: .continuous).fill(ink.accent).frame(width: 24, height: 7)
                }
                .padding(7)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background {
                    if let glass = ink.sheet.glass {
                        shape.fill(glass)
                    } else {
                        shape.fill(ink.paper)
                    }
                }
                .overlay(shape.strokeBorder(ink.sheet.edge, lineWidth: min(ink.sheet.edgeWidth, 1.5)))
                .background {
                    if let hard = ink.style.hardShadow {
                        shape.fill(hard.colour).offset(x: hard.offset, y: hard.offset)
                    }
                }
                .padding([.top, .trailing, .bottom], 6)
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Home Screen Controls

/// Home on or off: off, the switcher has no Home and nothing opens on it. The control only.
struct HomeShownRow: View {
    @Bindable var model: AppModel
    @Environment(\.ink) private var ink

    var body: some View {
        HStack(spacing: Space.m) {
            SwitchToggle(title: "Show the Home screen", on: model.showsHome,
                         help: "Home is a screen of the day's top things, first in the places at the left") {
                model.setShowsHome(!model.showsHome)
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: Height.compact)
    }
}

/// Home's own picture: pick an image (copied into the app's folder, shown softly blurred under the veil), or go back to the
/// theme's colours. The control only.
struct HomePictureRow: View {
    @Bindable var model: AppModel
    @Environment(\.ink) private var ink

    var body: some View {
        HStack(spacing: Space.m) {
            TextButton(title: model.homePicture == nil ? "Home picture…" : "Change picture…", tone: .accent,
                       help: "Lay Home on a picture of your own. It is copied into Woozy Mail's folder.") { pick() }
            if model.homePicture != nil {
                TextButton(title: "Remove picture", tone: .quiet, help: "Back to the theme's colours") { model.removeHomePicture() }
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: Height.compact)
    }

    private func pick() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.prompt = "Use picture"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await model.setHomePictureAsync(from: url) }
    }
}
