// Visual pickers for Settings › Appearance's Look & Craft controls: miniature tactile cards for Appearance, Surface, Selection, Depth, Corners, Font, Text size, List dividers and Increase contrast so every option shows what it looks like before you click it.
import SwiftUI

// MARK: - Shared Visual Picker Chrome

/// A compact header and full-width row of visual option cards for one Look control.
struct VisualControlGroup<Content: View>: View {
    var title: String
    var fixedNote: String? = nil
    var enabled: Bool = true
    @ViewBuilder var content: Content
    @Environment(\.ink) private var ink

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                Text(title)
                    .type(.note, .semibold)
                    .foregroundStyle(enabled ? ink.primary : ink.secondary)
                if let fixedNote {
                    Text(fixedNote)
                        .type(.small)
                        .foregroundStyle(ink.secondary)
                }
                Spacer(minLength: 0)
            }
            content
                .opacity(enabled ? 1 : 0.48)
                .disabled(!enabled)
        }
    }
}

/// One tactile visual option tile: draws a miniature graphic preview above a short label, with hover lift and an active ring.
private struct VisualOptionTile<Graphic: View>: View {
    var label: String
    var active: Bool
    var help: String? = nil
    var pick: () -> Void
    @ViewBuilder var graphic: Graphic
    @Environment(\.ink) private var ink
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        let outerRadius: CGFloat = ink.radius.card == 0 ? 0 : max(ink.radius.card * 0.85, 6)
        let innerRadius: CGFloat = ink.radius.control == 0 ? 0 : max(ink.radius.control * 0.8, 4)
        let shape = RoundedRectangle(cornerRadius: outerRadius, style: .continuous)
        Button(action: pick) {
            VStack(spacing: 6) {
                ZStack {
                    graphic
                }
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .background {
                    RoundedRectangle(cornerRadius: innerRadius, style: .continuous)
                        .fill(ink.ground.base.opacity(ink.isDark ? 0.85 : 0.72))
                }
                .clipShape(RoundedRectangle(cornerRadius: innerRadius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: innerRadius, style: .continuous)
                        .strokeBorder(ink.rule.opacity(0.7), lineWidth: ink.hairline)
                }
                .overlay(alignment: .topTrailing) {
                    if active {
                        Image(systemName: "checkmark")
                            .font(.system(size: 7.5, weight: .bold))
                            .foregroundStyle(ink.onAccent)
                            .frame(width: 15, height: 15)
                            .background(Circle().fill(ink.accent))
                            .padding(4)
                    }
                }

                Text(label)
                    .type(.small, active ? .semibold : .regular)
                    .foregroundStyle(active ? ink.primary : ink.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .padding(6)
            .frame(maxWidth: .infinity)
            .background {
                shape.fill(active ? ink.selection.opacity(0.75) : (hovering ? ink.hover : ink.wash.opacity(0.55)))
            }
            .overlay {
                shape.strokeBorder(active ? ink.choiceMark : (hovering ? ink.secondary.opacity(0.55) : ink.rule),
                                   lineWidth: active ? Stroke.ring : ink.hairline)
            }
            .scaleEffect(hovering && !reduceMotion ? 1.015 : 1)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .focusRing(radius: outerRadius)
        .onHover { hovering = $0 }
        .animation(Moves.hover, value: hovering)
        .help(help ?? label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
    }
}

/// Shared mini badge for "Theme's own" across visual pickers.
private struct ThemeDefaultPreview: View {
    @Environment(\.ink) private var ink

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: "sparkles")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(ink.accentText)
            HStack(spacing: 3) {
                Circle().fill(ink.dots[0]).frame(width: 5, height: 5)
                Circle().fill(ink.dots[1]).frame(width: 5, height: 5)
                Circle().fill(ink.dots[2]).frame(width: 5, height: 5)
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - 1. Appearance (Light / Dark / Match Mac)

struct AppearanceVisualPicker: View {
    var selection: LookAppearance
    var pick: (LookAppearance) -> Void
    @Environment(\.ink) private var ink

    var body: some View {
        HStack(spacing: Space.s) {
            ForEach(LookAppearance.allCases, id: \.self) { option in
                VisualOptionTile(label: shortLabel(option), active: selection == option, help: option.title) {
                    pick(option)
                } graphic: {
                    windowPreview(option)
                }
            }
        }
    }

    private func shortLabel(_ option: LookAppearance) -> String {
        switch option {
        case .system: "Match Mac"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    @ViewBuilder
    private func windowPreview(_ option: LookAppearance) -> some View {
        switch option {
        case .light:
            miniWindow(bg: Color.hex(0xF2F3F7), sheet: .white, line: Color.hex(0x222226), accent: ink.accent)
        case .dark:
            miniWindow(bg: Color.hex(0x111216), sheet: Color.hex(0x1E2028), line: Color.hex(0xEAECEF), accent: ink.accent)
        case .system:
            HStack(spacing: 0) {
                miniHalfWindow(bg: Color.hex(0xF2F3F7), sheet: .white, line: Color.hex(0x222226), leading: true)
                miniHalfWindow(bg: Color.hex(0x111216), sheet: Color.hex(0x1E2028), line: Color.hex(0xEAECEF), leading: false)
            }
            .overlay {
                Rectangle().fill(ink.rule).frame(width: 0.75)
            }
        }
    }

    private func miniWindow(bg: Color, sheet: Color, line: Color, accent: Color) -> some View {
        ZStack {
            bg
            HStack(spacing: 5) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 2) {
                        Circle().fill(Color.hex(0xFF5F56)).frame(width: 4, height: 4)
                        Circle().fill(Color.hex(0xFFBD2E)).frame(width: 4, height: 4)
                        Circle().fill(Color.hex(0x27C93F)).frame(width: 4, height: 4)
                    }
                    Capsule().fill(line.opacity(0.65)).frame(width: 18, height: 2.5).padding(.top, 3)
                    Capsule().fill(line.opacity(0.3)).frame(width: 14, height: 2.5)
                    Spacer(minLength: 0)
                }
                .padding(.top, 6)
                .padding(.leading, 6)
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(sheet)
                    .overlay(alignment: .topLeading) {
                        VStack(alignment: .leading, spacing: 4) {
                            Capsule().fill(line.opacity(0.75)).frame(width: 34, height: 3)
                            Capsule().fill(line.opacity(0.32)).frame(width: 48, height: 2.5)
                            Capsule().fill(accent).frame(width: 18, height: 5).padding(.top, 2)
                        }
                        .padding(6)
                    }
                    .padding([.top, .trailing, .bottom], 5)
            }
        }
        .accessibilityHidden(true)
    }

    private func miniHalfWindow(bg: Color, sheet: Color, line: Color, leading: Bool) -> some View {
        ZStack {
            bg
            VStack(alignment: leading ? .leading : .trailing, spacing: 4) {
                if leading {
                    HStack(spacing: 2) {
                        Circle().fill(Color.hex(0xFF5F56)).frame(width: 4, height: 4)
                        Circle().fill(Color.hex(0xFFBD2E)).frame(width: 4, height: 4)
                    }
                    .padding(.top, 5)
                    .padding(.leading, 6)
                }
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(sheet)
                    .overlay(alignment: .topLeading) {
                        VStack(alignment: .leading, spacing: 3) {
                            Capsule().fill(line.opacity(0.75)).frame(width: 24, height: 3)
                            Capsule().fill(line.opacity(0.35)).frame(width: 32, height: 2.5)
                        }
                        .padding(5)
                    }
                    .padding(.top, leading ? 2 : 11)
                    .padding(leading ? .leading : .trailing, 6)
                    .padding(.bottom, 6)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityHidden(true)
    }
}

// MARK: - 2. Surface (Theme / Solid / Frosted Glass / Crisp Ruled)

struct SurfaceVisualPicker: View {
    var selection: LookSurface
    var pick: (LookSurface) -> Void
    @Environment(\.ink) private var ink

    var body: some View {
        HStack(spacing: Space.s) {
            ForEach(LookSurface.allCases, id: \.self) { option in
                VisualOptionTile(label: shortLabel(option), active: selection == option, help: option.title) {
                    pick(option)
                } graphic: {
                    surfacePreview(option)
                }
            }
        }
    }

    private func shortLabel(_ option: LookSurface) -> String {
        switch option {
        case .theme: "Theme"
        case .solid: "Solid paper"
        case .glass: "Frosted glass"
        case .ruled: "Crisp ruled"
        }
    }

    @ViewBuilder
    private func surfacePreview(_ option: LookSurface) -> some View {
        switch option {
        case .theme:
            ThemeDefaultPreview()
        case .solid:
            ZStack {
                ink.sidebar
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(ink.paper)
                    .overlay {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(ink.rule, lineWidth: 0.75)
                    }
                    .overlay(alignment: .topLeading) {
                        VStack(alignment: .leading, spacing: 4) {
                            Capsule().fill(ink.primary.opacity(0.75)).frame(width: 34, height: 3)
                            Capsule().fill(ink.secondary.opacity(0.45)).frame(width: 48, height: 2.5)
                        }
                        .padding(7)
                    }
                    .padding(7)
            }
            .accessibilityHidden(true)
        case .glass:
            ZStack {
                LinearGradient(
                    colors: [ink.accent.opacity(ink.isDark ? 0.50 : 0.32), ink.dots[1].opacity(ink.isDark ? 0.45 : 0.28)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(ink.isDark ? Color.white.opacity(0.14) : Color.white.opacity(0.62))
                    .overlay {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(.white.opacity(ink.isDark ? 0.30 : 0.90), lineWidth: 1)
                    }
                    .overlay(alignment: .topLeading) {
                        VStack(alignment: .leading, spacing: 4) {
                            Capsule().fill(ink.primary.opacity(0.8)).frame(width: 34, height: 3)
                            Capsule().fill(ink.secondary.opacity(0.5)).frame(width: 48, height: 2.5)
                        }
                        .padding(7)
                    }
                    .padding(7)
            }
            .accessibilityHidden(true)
        case .ruled:
            ZStack {
                ink.paper
                VStack(alignment: .leading, spacing: 6) {
                    Rectangle().fill(ink.primary.opacity(0.65)).frame(height: 1)
                    VStack(alignment: .leading, spacing: 3.5) {
                        Capsule().fill(ink.primary.opacity(0.8)).frame(width: 38, height: 2.5)
                        Capsule().fill(ink.secondary.opacity(0.5)).frame(width: 52, height: 2)
                    }
                    Rectangle().fill(ink.rule).frame(height: 0.75)
                }
                .padding(.horizontal, 10)
            }
            .accessibilityHidden(true)
        }
    }
}

// MARK: - 3. Selection (Theme / Soft Fill / Accent Bar / Inverted)

struct SelectionVisualPicker: View {
    var selection: LookSelection
    var pick: (LookSelection) -> Void
    @Environment(\.ink) private var ink

    var body: some View {
        HStack(spacing: Space.s) {
            ForEach(LookSelection.allCases, id: \.self) { option in
                VisualOptionTile(label: shortLabel(option), active: selection == option, help: option.title) {
                    pick(option)
                } graphic: {
                    selectionPreview(option)
                }
            }
        }
    }

    private func shortLabel(_ option: LookSelection) -> String {
        switch option {
        case .theme: "Theme"
        case .wash: "Soft fill"
        case .bar: "Accent bar"
        case .inverted: "Inverted"
        }
    }

    @ViewBuilder
    private func selectionPreview(_ option: LookSelection) -> some View {
        switch option {
        case .theme:
            ThemeDefaultPreview()
        case .wash:
            VStack(spacing: 4) {
                HStack(spacing: 5) {
                    Circle().fill(ink.accent).frame(width: 4.5, height: 4.5)
                    Capsule().fill(ink.primary.opacity(0.85)).frame(width: 42, height: 3)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 6)
                .background {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(ink.paper)
                        .shadow(color: ink.shadow.opacity(0.14), radius: 2, y: 1)
                }
                HStack(spacing: 5) {
                    Circle().fill(.clear).frame(width: 4.5, height: 4.5)
                    Capsule().fill(ink.secondary.opacity(0.45)).frame(width: 34, height: 2.5)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 7)
            }
            .padding(.horizontal, 7)
            .accessibilityHidden(true)
        case .bar:
            VStack(spacing: 4) {
                HStack(spacing: 6) {
                    Capsule().fill(ink.accent).frame(width: 3, height: 12)
                    Capsule().fill(ink.primary.opacity(0.85)).frame(width: 42, height: 3)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(ink.selection)
                }
                HStack(spacing: 6) {
                    Color.clear.frame(width: 3, height: 6)
                    Capsule().fill(ink.secondary.opacity(0.45)).frame(width: 34, height: 2.5)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 6)
            }
            .padding(.horizontal, 7)
            .accessibilityHidden(true)
        case .inverted:
            VStack(spacing: 4) {
                HStack(spacing: 5) {
                    Circle().fill(ink.paper).frame(width: 4.5, height: 4.5)
                    Capsule().fill(ink.paper).frame(width: 42, height: 3)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 6)
                .background {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(ink.primary)
                }
                HStack(spacing: 5) {
                    Circle().fill(.clear).frame(width: 4.5, height: 4.5)
                    Capsule().fill(ink.secondary.opacity(0.45)).frame(width: 34, height: 2.5)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 7)
            }
            .padding(.horizontal, 7)
            .accessibilityHidden(true)
        }
    }
}

// MARK: - 4. Depth (Theme / Flat / Soft / Deep)

struct DepthVisualPicker: View {
    var selection: LookDepth
    var pick: (LookDepth) -> Void
    @Environment(\.ink) private var ink

    var body: some View {
        HStack(spacing: Space.s) {
            ForEach(LookDepth.allCases, id: \.self) { option in
                VisualOptionTile(label: shortLabel(option), active: selection == option, help: option.title) {
                    pick(option)
                } graphic: {
                    depthPreview(option)
                }
            }
        }
    }

    private func shortLabel(_ option: LookDepth) -> String {
        switch option {
        case .theme: "Theme"
        case .flat: "Flat"
        case .soft: "Soft"
        case .elevated: "Deep"
        }
    }

    @ViewBuilder
    private func depthPreview(_ option: LookDepth) -> some View {
        switch option {
        case .theme:
            ThemeDefaultPreview()
        case .flat:
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(ink.paper)
                .overlay {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(ink.secondary.opacity(0.45), lineWidth: 1)
                }
                .frame(width: 56, height: 28)
                .accessibilityHidden(true)
        case .soft:
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(ink.paper)
                .overlay {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(ink.rule, lineWidth: 0.5)
                }
                .shadow(color: ink.shadow.opacity(ink.isDark ? 0.55 : 0.16), radius: 5, y: 3)
                .frame(width: 56, height: 28)
                .accessibilityHidden(true)
        case .elevated:
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(ink.paper)
                .overlay {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(ink.rule.opacity(0.6), lineWidth: 0.5)
                }
                .shadow(color: ink.shadow.opacity(ink.isDark ? 0.78 : 0.28), radius: 11, y: 7)
                .frame(width: 56, height: 28)
                .offset(y: -3)
                .accessibilityHidden(true)
        }
    }
}

// MARK: - 5. Corners (Theme / Square / Soft / Round)

struct CornersVisualPicker: View {
    var selection: LookCorners
    var pick: (LookCorners) -> Void
    @Environment(\.ink) private var ink

    var body: some View {
        HStack(spacing: Space.s) {
            ForEach(LookCorners.allCases, id: \.self) { option in
                VisualOptionTile(label: shortLabel(option), active: selection == option, help: option.title) {
                    pick(option)
                } graphic: {
                    cornerPreview(option)
                }
            }
        }
    }

    private func shortLabel(_ option: LookCorners) -> String {
        switch option {
        case .theme: "Theme"
        case .square: "Square"
        case .soft: "Soft"
        case .round: "Round"
        }
    }

    @ViewBuilder
    private func cornerPreview(_ option: LookCorners) -> some View {
        switch option {
        case .theme:
            ThemeDefaultPreview()
        case .square:
            cornerTile(radius: 0)
        case .soft:
            cornerTile(radius: 7)
        case .round:
            cornerTile(radius: 14)
        }
    }

    private func cornerTile(radius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(ink.paper)
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(ink.accent, lineWidth: 1.75)
            }
            .frame(width: 44, height: 28)
            .accessibilityHidden(true)
    }
}

// MARK: - 6. Font (Theme / System / Rounded / Serif / Mono)

struct FontVisualPicker: View {
    var selection: LookFont
    var pick: (LookFont) -> Void
    @Environment(\.ink) private var ink

    var body: some View {
        HStack(spacing: Space.s) {
            ForEach(LookFont.allCases, id: \.self) { option in
                VisualOptionTile(label: shortLabel(option), active: selection == option, help: option.title) {
                    pick(option)
                } graphic: {
                    fontSpecimen(option)
                }
            }
        }
    }

    private func shortLabel(_ option: LookFont) -> String {
        switch option {
        case .theme: "Theme"
        case .system: "System"
        case .rounded: "Rounded"
        case .serif: "Serif"
        case .mono: "Mono"
        }
    }

    @ViewBuilder
    private func fontSpecimen(_ option: LookFont) -> some View {
        switch option {
        case .theme:
            ThemeDefaultPreview()
        case .system:
            Text("Aa").font(.system(size: 20, weight: .semibold, design: .default)).foregroundStyle(ink.primary)
        case .rounded:
            Text("Aa").font(.system(size: 20, weight: .semibold, design: .rounded)).foregroundStyle(ink.primary)
        case .serif:
            Text("Aa").font(.system(size: 20, weight: .semibold, design: .serif)).foregroundStyle(ink.primary)
        case .mono:
            Text("Aa").font(.system(size: 19, weight: .semibold, design: .monospaced)).foregroundStyle(ink.primary)
        }
    }
}

// MARK: - 7. Text Size (Small / Default / Large / Larger)

struct TextSizeVisualPicker: View {
    var selection: LookTextSize
    var pick: (LookTextSize) -> Void
    @Environment(\.ink) private var ink

    var body: some View {
        HStack(spacing: Space.s) {
            ForEach(LookTextSize.allCases, id: \.self) { option in
                VisualOptionTile(label: option.title, active: selection == option, help: option.title) {
                    pick(option)
                } graphic: {
                    Text("Aa")
                        .font(.system(size: previewSize(option), weight: .semibold))
                        .foregroundStyle(ink.primary)
                        .accessibilityHidden(true)
                }
            }
        }
    }

    private func previewSize(_ option: LookTextSize) -> CGFloat {
        switch option {
        case .small: 13
        case .standard: 16
        case .large: 19.5
        case .larger: 23
        }
    }
}

// MARK: - 8. List Dividers (Theme / Hairlines / None)

struct DividersVisualPicker: View {
    var selection: LookDividers
    var pick: (LookDividers) -> Void
    @Environment(\.ink) private var ink

    var body: some View {
        HStack(spacing: Space.s) {
            ForEach(LookDividers.allCases, id: \.self) { option in
                VisualOptionTile(label: shortLabel(option), active: selection == option, help: option.title) {
                    pick(option)
                } graphic: {
                    dividersPreview(option)
                }
            }
        }
    }

    private func shortLabel(_ option: LookDividers) -> String {
        switch option {
        case .theme: "Theme"
        case .shown: "Hairlines"
        case .hidden: "No dividers"
        }
    }

    @ViewBuilder
    private func dividersPreview(_ option: LookDividers) -> some View {
        switch option {
        case .theme:
            ThemeDefaultPreview()
        case .shown:
            VStack(spacing: 0) {
                miniRow(width: 48)
                Rectangle().fill(ink.secondary.opacity(0.45)).frame(height: 0.75)
                miniRow(width: 38)
                Rectangle().fill(ink.secondary.opacity(0.45)).frame(height: 0.75)
                miniRow(width: 44)
            }
            .padding(.horizontal, 12)
            .accessibilityHidden(true)
        case .hidden:
            VStack(spacing: 4) {
                miniRow(width: 48)
                miniRow(width: 38)
                miniRow(width: 44)
            }
            .padding(.horizontal, 12)
            .accessibilityHidden(true)
        }
    }

    private func miniRow(width: CGFloat) -> some View {
        HStack(spacing: 5) {
            Circle().fill(ink.accent.opacity(0.7)).frame(width: 4, height: 4)
            Capsule().fill(ink.primary.opacity(0.75)).frame(width: width, height: 2.5)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
    }
}

// MARK: - 9. Increase Contrast Card

struct ContrastVisualCard: View {
    var on: Bool
    var macForced: Bool
    var toggle: () -> Void
    @Environment(\.ink) private var ink

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ink.radius.card == 0 ? 0 : max(ink.radius.card, 8), style: .continuous)
        HStack(spacing: Space.m) {
            Image(systemName: "circle.lefthalf.filled")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(on ? ink.accent : ink.secondary)
                .frame(width: 32, height: 32)
                .background {
                    RoundedRectangle(cornerRadius: ink.radius.compact, style: .continuous)
                        .fill(ink.wash)
                }
            VStack(alignment: .leading, spacing: 1) {
                Text("Increase contrast")
                    .type(.note, .semibold)
                    .foregroundStyle(ink.primary)
                Text(macForced
                     ? "On for every app in macOS Accessibility settings."
                     : "Firmer edges, solid panels and darker notes for Woozy Mail.")
                    .type(.small)
                    .foregroundStyle(ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: Space.m)
            SwitchToggle(title: "Increase contrast", on: on, help: "For this app only", showsLabel: false) { toggle() }
                .disabled(macForced)
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, 10)
        .background {
            shape.fill(ink.wash.opacity(0.55))
        }
        .overlay {
            shape.strokeBorder(ink.rule, lineWidth: ink.hairline)
        }
    }
}
