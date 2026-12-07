// A small live picture of a theme: its real pill and two real rows, drawn with the theme's own surface, type, ticks and date labels.
import SwiftUI
import WoozyTodoCore

struct ThemeMiniature: View {
    let theme: Theme
    let dark: Bool

    /// The composition is laid out at the size the panel really draws, then shrunk, so every proportion is the theme's own.
    static let fullSize = CGSize(width: 320, height: 214)
    static let scale: CGFloat = 0.5

    var body: some View {
        let ink = theme.ink(dark: dark, increaseContrast: false)
        VStack(alignment: .leading, spacing: 12) {
            pill
            panel
        }
        .padding(16)
        .frame(width: Self.fullSize.width, height: Self.fullSize.height, alignment: .topLeading)
        .background {
            // Glass needs something behind it to be glass over. Everything else sits on the plain ground the stills use.
            if theme.surface.kind == .liquidGlass {
                GlassBackdrop(dark: theme.appearance.isDark(system: dark))
            } else {
                ink.isDark ? Color(white: 0.12) : Color(white: 0.82)
            }
        }
        .environment(\.isSnapshot, true)
        .themed(theme, dark: dark, increaseContrast: false)
        .scaleEffect(Self.scale, anchor: .topLeading)
        .frame(width: Self.fullSize.width * Self.scale, height: Self.fullSize.height * Self.scale, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityHidden(true)
    }

    private var pill: some View {
        MiniPill()
            .frame(width: 288, height: StageGeometry.pillHeight, alignment: .leading)
            .background(SurfaceBackground(form: .pill, isKey: false, radius: theme.shape.pillCorner))
    }

    private var panel: some View {
        MiniPanel()
            .frame(width: 288, alignment: .leading)
            .background(SurfaceBackground(form: .panel, isKey: false, radius: theme.shape.panelRadius))
    }
}

private struct MiniPill: View {
    @Environment(\.ink) private var ink
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 8) {
            PillRing(progress: PillProgress(done: 2, total: 5), dot: .none, snap: true, breathingPaused: true, size: PanelModel.ringSize)
                .padding(.trailing, 2)
                .modifier(CentredInTab())
            if theme.structure.pill == .timerFirst {
                // Step 5: the running timer leads, large, and the title is small after it.
                Text(verbatim: "24m").type(.title, .semibold, role: .chrome).monospacedDigit().foregroundStyle(ink.green).lineLimit(1).fixedSize()
                Text(verbatim: "Plan Kelp posts").type(.note, .medium, role: .content).foregroundStyle(ink.primary).lineLimit(1)
                Spacer(minLength: 0)
            } else {
                Text(verbatim: "Plan Kelp posts").type(.body, .semibold).foregroundStyle(ink.primary).lineLimit(1)
                Spacer(minLength: 0)
                Text(verbatim: "+2").type(.body).monospacedDigit().foregroundStyle(ink.secondary).lineLimit(1).fixedSize()
            }
        }
        .padding(.horizontal, StageGeometry.pillPadding)
        .frame(maxHeight: .infinity)
        .background { PillUnderline(progress: PillProgress(done: 2, total: 5)) }
        .background { PillTabBlock(progress: PillProgress(done: 2, total: 5)).clipShape(RoundedRectangle(cornerRadius: theme.shape.pillCorner, style: .continuous)) }
    }
}

private struct MiniPanel: View {
    @Environment(\.ink) private var ink
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            heading
            row("Fernhill proofs", DateChip(text: "Today", tone: .today), index: 0)
            row("Book the venue", DateChip(text: "Fri", tone: .plain), index: 1)
            Spacer().frame(height: 6)
        }
    }

    /// The theme's heading style, roughly (step 5): enough for the picker to show a hero, a masthead, a status bar or a banner.
    @ViewBuilder private var heading: some View {
        let title = theme.type.labelCase.apply("Today")
        switch theme.structure.header {
        case .compact:
            Text(verbatim: title).type(.title, .semibold).foregroundStyle(ink.primary)
                .padding(.horizontal, 16)
                .padding(.top, 12)
        case .hero(let hero):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: hero.figure == .remaining ? "3" : "11").display(min(46, hero.clampedSize), .bold).foregroundStyle(ink.primary)
                Text(verbatim: hero.figure == .remaining ? theme.type.labelCase.apply("left") : title).type(.title, .semibold).foregroundStyle(ink.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
        case .masthead(let masthead):
            HStack(spacing: 8) {
                Rectangle().fill(ink.secondary).frame(height: masthead.ruleWidth)
                Text(verbatim: title).display(ceil(theme.type.size(.title) * masthead.clampedScale), .bold).foregroundStyle(ink.primary).fixedSize()
                Rectangle().fill(ink.secondary).frame(height: masthead.ruleWidth)
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
        case .statusBar(let bar):
            Text(verbatim: title + "  2/5").type(.note, .bold, role: .chrome).foregroundStyle(ink.primary)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: theme.shape.rowRadius, style: .continuous).fill(bar.fill.resolve(ink)))
                .padding(.horizontal, 8)
                .padding(.top, 8)
        case .banner(let banner):
            Text(verbatim: title).type(.title, .bold).foregroundStyle(banner.text.resolve(ink))
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(banner.fill.resolve(ink))
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: theme.shape.panelRadius, topTrailingRadius: theme.shape.panelRadius, style: .continuous))
        }
    }

    private func row(_ title: String, _ chip: DateChip, index: Int) -> some View {
        let trailingTick = theme.structure.tickSide == .trailing
        return HStack(spacing: 10) {
            if !trailingTick { TickMark(checked: false) }
            Text(verbatim: title).type(.body).foregroundStyle(ink.primary).lineLimit(1)
            Spacer(minLength: 0)
            DateChipView(chip: chip)
            if trailingTick { TickMark(checked: false) }
        }
        .padding(.horizontal, 16)
        .frame(height: StageGeometry.rowHeight)
        // What the theme's rows sit in, drawn the way the panel draws it.
        .modifier(RowCell(id: .today(Int64(index + 1)), index: index, count: 2, node: nil))
    }
}
