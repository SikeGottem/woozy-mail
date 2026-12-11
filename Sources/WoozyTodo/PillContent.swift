// The pill: one line that says what now, with a ring for the day's progress, a breathing dot and timer while work is live, and a still dot once it isn't. Its title travels to the first Today row as the panel opens, and back as it closes.
import SwiftUI
import WoozyTodoCore

struct PillContent: View {
    let model: PanelModel
    @Environment(\.ink) private var ink

    var body: some View {
        let form = model.form
        let line = model.displayedPill
        let open = form == .panel
        let showTrailing = line?.trailing != nil
        let padding = StageGeometry.pillPadding
        // A timer-first theme (step 5) leads with the running value, large, and sets the title small after it.
        let leads = line.map(PanelModel.leadsWithValue) ?? false

        Group {
            // No gap when there's nothing trailing, or the hug width comes up 8 pt short and the title truncates.
            HStack(spacing: showTrailing ? 8 : 0) {
                if let progress = line?.progress {
                    PillRing(progress: progress, dot: PillDot(line), liveSince: line?.workingSince, dimmed: line?.dimRing == true, snap: model.ringSnaps,
                             breathingPaused: !model.pillTitleShown || !model.pillTrailingShown, hidden: open, size: PanelModel.ringSize)
                        .padding(.trailing, showTrailing ? 2 : 10)
                        .modifier(CentredInTab())
                        .opacity(open ? 0 : 1)
                        .animation(open ? Motion.contentOut : Motion.revealIn.delay(Motion.stagger(0.13)), value: open)
                        .transition(.opacity)
                }
                if leads { trailingSlot(line, shown: showTrailing, open: open, lead: true) }
                titleText(open: open, small: leads)
                if !leads { trailingSlot(line, shown: showTrailing, open: open, lead: false) }
            }
            .padding(.horizontal, padding)
            .frame(width: model.pillWidth, height: StageGeometry.pillHeight, alignment: .leading)
            .background { PillUnderline(progress: line?.progress, hidden: open).animation(Motion.contentOut, value: open) }
            .background { PillTabBlock(progress: line?.progress, hidden: open).animation(Motion.contentOut, value: open) }
        }
        .background(DragBackground(model: model, isPill: true))
        .allowsHitTesting(!open)
        .accessibilityElement(children: .ignore)
        .help(model.pillDegraded ? model.pillStatusHelp : "")
        .accessibilityLabel(accessibilityText(line))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { model.requestOpen?() }
        .accessibilityHidden(open)
        .onAppear { model.syncPill() }
        .onChange(of: model.pill) { _, _ in model.syncPill() }
    }

    /// Where the title goes when it can become the first Today row: the row's words, measured against this title's resting place.
    private func travel(to row: Int64?) -> CGSize {
        guard let row, let target = model.frames[.todayTitle(row)], let home = model.frames[.pillTitle] else { return .zero }
        return CGSize(width: target.minX - home.minX, height: target.minY - home.minY)
    }

    /// When the words are the first Today row's, they travel there on the shape's own spring and hand over at the end, and back on close.
    /// Any other words fade in place, and only ever return once the panel's words are under 10%, so the two are never both readable.
    private func titleText(open: Bool, small: Bool = false) -> some View {
        let row = model.travelRow
        let travelling = row != nil
        let trip = travel(to: row)
        let along = open ? Motion.titleTravel : Motion.closeW
        // On the trip the words are the row's own first line, uncut, so they can only ever hand over to the same string. The resting title keeps the layout.
        let carried = travelling ? model.travellingTitle : nil
        return Text(verbatim: model.displayedPillTitle)
            .modifier(PillTitleType(small: small))
            .foregroundStyle(ink.primary)
            .lineLimit(1)
            .truncationMode(.tail)
            .fixedSize(horizontal: false, vertical: true)
            .opacity(carried == nil ? 1 : 0)
            .overlay(alignment: .topLeading) {
                if let carried {
                    // In the landing row's own weight, so the handover is the same glyphs in the same place.
                    Text(verbatim: carried).type(.body, model.travelWeight).foregroundStyle(ink.primary).lineLimit(1).fixedSize()
                }
            }
            // The width's spring covers this whole subtree. The words themselves change in one step, while they're hidden, and never
            // crossfade. The group keeps that from also pinning their position, so the trip still animates from outside.
            .transaction { $0.animation = nil }
            .geometryGroup()
            .frame(maxWidth: .infinity, alignment: .leading)
            .offset(x: open ? trip.width : 0)
            .animation(along, value: open)
            .geometryGroup() // Without this one spring would drive both axes.
            .offset(y: open ? trip.height : 0)
            .animation(along, value: open)
            // A title on its trip stays solid until the row's own line is up under it.
            .opacity(open && (!travelling || model.titleLetGo) ? 0 : 1)
            .animation(fade(open: open, travelling: travelling), value: open)
            .animation(travelling && open ? .linear(duration: Motion.titleLetGoFade) : nil, value: model.titleLetGo)
            // Home again: its own cut takes over while the words are under half, so they never visibly re-truncate.
            .opacity(model.titleDimmed ? Motion.titleDimOpacity : 1)
            .animation(.linear(duration: Motion.titleDim), value: model.titleDimmed)
            .opacity(model.pillTitleShown ? 1 : 0)
            .animation(model.pillTitleShown ? Motion.contentIn : .linear(duration: 0.07), value: model.pillTitleShown)
            // Measured outside the travel, so this stays the resting place however far the words have gone.
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named("surface")) }, action: { model.frames[.pillTitle] = $0 })
            // Words pass clicks through to the drag region behind them.
            .allowsHitTesting(false)
    }

    private func fade(open: Bool, travelling: Bool) -> Animation? {
        if travelling { return nil }
        return open ? (Motion.reduce ? Motion.contentOut : .linear(duration: 0.06)) : Motion.revealIn.delay(Motion.pillTitleBack)
    }

    /// The value, with how it comes and goes: at the end, or leading at title size in a timer-first theme.
    private func trailingSlot(_ line: PillLine?, shown: Bool, open: Bool, lead: Bool) -> some View {
        trailing(line, shown: shown, lead: lead)
            .opacity(model.pillTrailingShown ? 1 : 0)
            .animation(model.pillTrailingShown ? Motion.contentIn : .linear(duration: Motion.trailingClears), value: model.pillTrailingShown)
            // Out before the panel's words arrive on this line, and back only once they've gone.
            .opacity(open ? 0 : 1)
            .animation(open ? (Motion.reduce ? Motion.contentOut : .linear(duration: Motion.trailingClears - 0.005)) : Motion.revealIn.delay(Motion.stagger(0.13)), value: open)
    }

    @ViewBuilder private func trailing(_ line: PillLine?, shown: Bool, lead: Bool = false) -> some View {
        if shown, let text = line?.trailing {
            if line?.tone == .undo {
                Button { model.undoFromPill() } label: {
                    Text(verbatim: text).type(.body, .medium).foregroundStyle(ink.accent)
                        .frame(minWidth: 40, minHeight: 40).contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .allowsWindowActivationEvents()
                .transition(Self.trailingLeaves)
            } else {
                Text(verbatim: text)
                    .modifier(PillValueType(lead: lead))
                    .monospacedDigit()
                    .foregroundStyle(line?.tone == .amber ? ink.amber : (line?.live == true ? ink.green : ink.secondary))
                    .lineLimit(1)
                    .fixedSize()
                    .transaction { $0.animation = nil }
                    .geometryGroup()
                    .allowsHitTesting(false)
                    .transition(Self.trailingLeaves)
            }
        }
    }

    /// Old trailing words are gone on the clearing token before the pill narrows. Left on the shape's spring they stay put as the title grows into them.
    private static var trailingLeaves: AnyTransition {
        .asymmetric(insertion: .identity, removal: .opacity.animation(.linear(duration: Motion.trailingClears)))
    }

    private func accessibilityText(_ line: PillLine?) -> String {
        let lead: String? = switch line?.kind {
        case .working?, .workingSince?: "Working on"
        case .overdue?: "Overdue"
        default: nil
        }
        let trailing = line?.kind == .working ? line?.trailing.map { "for \($0)" } : line?.trailing
        var parts = [lead, line?.title, trailing,
                     line?.progress.map { "\($0.done) of \($0.total) done today" }].compactMap { $0 }
        if model.pillDegraded {
            if model.timesDegraded { parts.append("times may be out of date") }
            else if !model.content.intakeStale, let moodle = model.moodleProblem { parts.append(moodle) }
            else { parts.append("suggestions have stopped") }
        }
        return parts.joined(separator: ", ")
    }
}

/// Static pill for the snapshot renderer, which runs one layout pass and can't feed measured widths back.
struct SnapshotPill: View {
    let model: PanelModel
    @Environment(\.ink) private var ink
    @Environment(\.theme) private var theme

    var body: some View {
        let line = model.pill
        let leads = line.map(PanelModel.leadsWithValue) ?? false
        HStack(spacing: 8) {
            if let progress = line?.progress {
                PillRing(progress: progress, dot: PillDot(line), liveSince: line?.workingSince, dimmed: line?.dimRing == true, snap: true, breathingPaused: true, size: PanelModel.ringSize)
                    .padding(.trailing, 2)
                    .modifier(CentredInTab())
            }
            if leads, let trailing = line?.trailing {
                Text(verbatim: trailing).modifier(PillValueType(lead: true)).monospacedDigit()
                    .foregroundStyle(line?.tone == .amber ? ink.amber : (line?.live == true ? ink.green : ink.secondary)).lineLimit(1).fixedSize()
            }
            Text(verbatim: model.printedPillTitle(line)).modifier(PillTitleType(small: leads)).foregroundStyle(ink.primary).lineLimit(1).truncationMode(.tail)
            if !leads, let trailing = line?.trailing {
                Text(verbatim: trailing)
                    .type(.body, line?.tone == .undo ? .medium : .regular)
                    .monospacedDigit()
                    .foregroundStyle(line?.tone == .amber ? ink.amber : (line?.tone == .undo ? ink.accent : (line?.live == true ? ink.green : ink.secondary)))
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .padding(.horizontal, StageGeometry.pillPadding)
        .frame(minWidth: StageGeometry.pillMinWidth, maxWidth: StageGeometry.pillMaxWidth, minHeight: StageGeometry.pillHeight, maxHeight: StageGeometry.pillHeight, alignment: .leading)
        .fixedSize()
        .background { PillUnderline(progress: line?.progress) }
        .background { PillTabBlock(progress: line?.progress).clipShape(RoundedRectangle(cornerRadius: theme.shape.pillCorner, style: .continuous)) }
        .background(SurfaceBackground(form: .pill, isKey: false, radius: theme.shape.pillCorner))
    }
}

/// What sits in the ring's middle while work is on: a breathing dot while it's live, a still one once nobody can vouch it's live.
enum PillDot: Equatable {
    case none, live, still

    init(_ line: PillLine?) {
        switch line?.kind {
        case .working?: self = .live
        case .workingSince?: self = .still
        default: self = .none
        }
    }
}

/// The day's progress as a ring: it springs up when something gets done, glides down for anything else, and takes a first load, a wake
/// or a new day without moving. A dot sits in the middle while work is on; when the day's done, a check, with one pulse of the ring.
/// While the panel is open the ring is hidden, so it holds the value it last showed and plays the change once it's back in view.
struct PillRing: View {
    let progress: PillProgress
    let dot: PillDot
    /// When the live task started: the theme's dot beat keeps time with the timer from here.
    var liveSince: Date?
    var dimmed = false
    var snap = false
    var breathingPaused = false
    var hidden = false
    let size: CGFloat
    @Environment(\.ink) private var ink
    @Environment(\.theme) private var theme
    /// The value and counts on show. They start at the real value, so the first change moves from it and a still renders it.
    @State private var shown: Double
    @State private var shownProgress: PillProgress
    /// The arc goes only once a glide to zero has finished, so an Undo of the only done task is seen going down.
    @State private var arcVisible: Bool
    @State private var pulse = false
    @State private var breathing = false
    /// A first load, wake or new day happened while hidden: the catch-up on reveal snaps too.
    @State private var snapPending = false
    @State private var reveal: Task<Void, Never>?
    @State private var arcHide: Task<Void, Never>?

    init(progress: PillProgress, dot: PillDot, liveSince: Date? = nil, dimmed: Bool = false, snap: Bool = false, breathingPaused: Bool = false, hidden: Bool = false, size: CGFloat) {
        self.progress = progress
        self.dot = dot
        self.liveSince = liveSince
        self.dimmed = dimmed
        self.snap = snap
        self.breathingPaused = breathingPaused
        self.hidden = hidden
        self.size = size
        _shown = State(initialValue: progress.fraction)
        _shownProgress = State(initialValue: progress)
        _arcVisible = State(initialValue: progress.done > 0)
    }

    private var complete: Bool { shownProgress.total > 0 && shownProgress.done >= shownProgress.total }
    private var shouldBreathe: Bool { dot == .live && !breathingPaused && !Motion.reduce && !hidden }

    /// The mark's width for a style: the ring is `size` square; the bar is its segments and, after them, the dot's or check's own slot.
    /// The bar's length comes from the theme (`shape.pillBarWidth`), read from `Theme.active` like every other pre-layout measure.
    static func width(_ style: PillProgressStyle, size: CGFloat, barWidth: CGFloat = Theme.active.shape.pillBarWidth) -> CGFloat {
        switch style {
        case .ring: size
        case .segmentedBar, .pips: barWidth + barGap + size * 0.5
        case .underline: size * 0.5
        }
    }

    /// Classic's bar, the default in `ThemeShape`.
    static let barWidth: CGFloat = 30
    static let barGap: CGFloat = 5
    static let barHeight: CGFloat = 6
    /// More tasks than this and the bar fills smoothly instead of in segments, which would be too thin to read.
    static let maxSegments = 8

    var body: some View {
        let line = theme.shape.ringStroke
        let style = theme.dress.pillProgress
        ZStack(alignment: style == .ring ? .center : .trailing) {
            switch style {
            case .ring:
                Circle().stroke(ink.ringTrack, lineWidth: line)
                Circle()
                    .trim(from: 0, to: max(0.001, shown))
                    .stroke(ink.green, style: StrokeStyle(lineWidth: line, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .opacity(arcVisible ? 1 : 0)
            case .segmentedBar:
                SegmentedBar(fraction: shown, total: shownProgress.total, track: ink.ringTrack, fill: ink.green, arcVisible: arcVisible)
                    .frame(width: theme.shape.pillBarWidth, height: theme.shape.pillBarHeight)
                    .frame(maxWidth: .infinity, alignment: .leading)
            case .pips:
                SegmentedBar(fraction: shown, total: shownProgress.total, track: ink.ringTrack, fill: ink.green, arcVisible: arcVisible,
                             pip: PipShape(tick: theme.shape.tick))
                    .frame(width: theme.shape.pillBarWidth, height: max(theme.shape.pillBarHeight, 6))
                    .frame(maxWidth: .infinity, alignment: .leading)
            case .underline:
                // The bar itself runs along the pill's bottom edge (`PillUnderline`); only the dot or check sits here.
                EmptyView()
            }
            ZStack {
                if style != .ring, !complete, dot == .none {
                    // The bar's lamp, off: a hollow ring where the live dot will light, so the slot never reads as a gap.
                    Circle().strokeBorder(ink.ringTrack, lineWidth: 1.5)
                        .frame(width: size * 0.44, height: size * 0.44)
                        .transition(.opacity)
                }
                if complete {
                    Image(systemName: "checkmark").symbol(size * 0.42, .bold).foregroundStyle(ink.green)
                        .transition(Motion.reduce ? .opacity : .asymmetric(insertion: .scale(scale: 0.4).combined(with: .opacity),
                                                                             removal: .opacity.animation(.linear(duration: 0.2))))
                } else if dot != .none {
                    dotView
                        .transition(Motion.reduce ? .opacity : .scale(scale: 0.2).combined(with: .opacity))
                }
            }
            .frame(width: style == .ring ? size : size * 0.5, height: size)
        }
        .themeGlow(ink.green)
        .frame(width: Self.width(style, size: size, barWidth: theme.shape.pillBarWidth), height: size)
        .scaleEffect(pulse ? 1.06 : 1)
        .opacity(dimmed ? 0.7 : 1)
        .animation(.linear(duration: 0.3), value: dimmed)
        .animation(Motion.ringComplete, value: complete)
        .animation(Motion.ringDot, value: dot == .none)
        .onChange(of: progress) { _, new in
            guard !hidden else {
                if snap { snapPending = true }
                return
            }
            move(to: new, snap: snap)
        }
        .onChange(of: hidden) { _, nowHidden in
            reveal?.cancel()
            guard !nowHidden, shownProgress != progress else { return }
            // Once the ring has faded back in: the pill's reveal waits this long before it starts.
            reveal = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(Int((Motion.stagger(0.13) + 0.12) * 1000)))
                guard !Task.isCancelled, !hidden else { return }
                let snapNow = snapPending || snap
                snapPending = false
                move(to: progress, snap: snapNow)
            }
        }
        // Breathing is Core Animation's loop on one flag, not a redraw per frame. It starts at full size once the dot has settled,
        // and eases back to full size when it pauses, so it never pops.
        .task(id: shouldBreathe) {
            if shouldBreathe {
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled else { return }
                withAnimation(Motion.breath) { breathing = true }
            } else if breathing {
                withAnimation(Motion.breathRest) { breathing = false }
            }
        }
        .accessibilityHidden(true)
    }

    /// Green while it's live. Once nobody can vouch for it, a still grey dot: green only ever means live or progress.
    private var dotView: some View {
        let diameter = size * (theme.dress.pillProgress == .ring ? 0.36 : 0.44)
        return Circle().fill(dot == .live ? ink.green : ink.secondary)
            .frame(width: diameter, height: diameter)
            .opacity(dot == .still ? 0.6 : 1)
            .animation(.linear(duration: 0.4), value: dot)
            .scaleEffect(breathing ? 0.6 : 1)
            // Step 6: the theme's beat, once a second with the live timer.
            .themeLiveBeat(since: liveSince, active: dot == .live && !hidden)
    }

    private func move(to new: PillProgress, snap: Bool) {
        let old = shownProgress
        let wasComplete = complete
        let motion = pillRingMotion(from: old, to: new, snap: snap, reduceMotion: Motion.reduce)
        arcHide?.cancel()
        if new.done > 0, !arcVisible {
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) { arcVisible = true }
        }
        switch motion {
        case .none:
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                shown = new.fraction
                shownProgress = new
                arcVisible = new.done > 0
            }
        case .spring:
            // After the words have swapped: one thing moves at a time.
            shownProgress = new
            withAnimation(Motion.ringFill) { shown = new.fraction }
            if complete, !wasComplete { celebrate() }
        case .smooth:
            shownProgress = new
            withAnimation(Motion.ringGlide) { shown = new.fraction }
            if new.done == 0 {
                arcHide = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(360))
                    guard !Task.isCancelled, shownProgress.done == 0 else { return }
                    var still = Transaction()
                    still.disablesAnimations = true
                    withTransaction(still) { arcVisible = false }
                }
            }
        }
    }

    /// The day's one moment: the check is in, then the ring swells once.
    private func celebrate() {
        guard !Motion.reduce else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            withAnimation(Motion.pulseOut) { pulse = true }
            try? await Task.sleep(for: .milliseconds(200))
            withAnimation(Motion.pulseBack) { pulse = false }
        }
    }
}

/// The day's progress as a short bar of one segment per task, filled from the left. It's driven by the same animated fraction as the ring,
/// so it springs and glides exactly as the ring does.
private struct SegmentedBar: View, Animatable {
    var fraction: Double
    let total: Int
    let track: Color
    let fill: Color
    let arcVisible: Bool
    /// Pips instead of segments: one mark per task in this shape, filled when done.
    var pip: PipShape?

    var animatableData: Double {
        get { fraction }
        set { fraction = newValue }
    }

    var body: some View {
        Canvas { context, size in
            let segments = total > 0 && total <= PillRing.maxSegments ? total : 1
            let gap: CGFloat = segments > 1 ? 2 : 0
            let width = (size.width - gap * CGFloat(segments - 1)) / CGFloat(segments)
            let filled = (arcVisible ? max(0, min(1, fraction)) : 0) * Double(segments)
            if let pip, total > 0, total <= PillRing.maxSegments {
                // One pip per task, centred in its share of the room, filled from the left as the day fills.
                let side = min(size.height, size.width / CGFloat(total) - 2)
                let share = size.width / CGFloat(total)
                for index in 0..<total {
                    let rect = CGRect(x: CGFloat(index) * share + (share - side) / 2, y: (size.height - side) / 2, width: side, height: side)
                    let path = pip.path(in: rect)
                    let lit = max(0, min(1, filled * Double(total) / Double(segments) - Double(index)))
                    if lit >= 0.5 {
                        context.fill(path, with: .color(fill))
                    } else {
                        context.stroke(path, with: .color(track), lineWidth: 1.2)
                    }
                }
                return
            }
            for index in 0..<segments {
                let rect = CGRect(x: CGFloat(index) * (width + gap), y: 0, width: width, height: size.height)
                let path = Path(roundedRect: rect, cornerRadius: min(2, size.height / 2), style: .continuous)
                context.fill(path, with: .color(track))
                let share = max(0, min(1, filled - Double(index)))
                if share > 0 {
                    // A copy of the context, so the clip stays with this one segment.
                    var segment = context
                    segment.clip(to: Path(CGRect(x: rect.minX, y: 0, width: rect.width * share, height: size.height)))
                    segment.fill(path, with: .color(fill))
                }
            }
        }
    }
}

/// A pip in the pill's row of pips: round for round ticks, a diamond for diamond ticks, a square for the rest.
struct PipShape {
    let tick: TickStyle

    func path(in rect: CGRect) -> Path {
        switch tick {
        case .circle, .handDrawnCircle, .brackets: Path(ellipseIn: rect)
        case .diamond, .hexagon: TickShape(style: tick).path(in: rect)
        case .roundedSquare: Path(roundedRect: rect, cornerRadius: rect.width * 0.3)
        case .square, .pixelSquare: Path(rect)
        }
    }
}

/// `PillProgressStyle.underline`: the day's progress as a thin bar along the pill's bottom edge. Hidden while the panel is open.
struct PillUnderline: View {
    let progress: PillProgress?
    var hidden = false
    @Environment(\.ink) private var ink
    @Environment(\.theme) private var theme

    var body: some View {
        if theme.dress.pillProgress == .underline, let progress {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(ink.ringTrack)
                    Capsule().fill(ink.green).frame(width: proxy.size.width * progress.fraction)
                        .animation(Motion.ringFill, value: progress.fraction)
                        .themeGlow(ink.green)
                }
            }
            .frame(height: max(2, theme.shape.pillBarHeight / 2))
            .padding(.horizontal, theme.shape.pillCorner * 0.7)
            .padding(.bottom, 5)
            .frame(maxHeight: .infinity, alignment: .bottom)
            .opacity(hidden ? 0 : 1)
            .accessibilityHidden(true)
        }
    }
}

/// The pill title's type: body semibold, or, after a timer-first value (step 5), note medium.
struct PillTitleType: ViewModifier {
    let small: Bool

    func body(content: Content) -> some View {
        if small { content.type(.note, .medium, role: .content) } else { content.type(.body, .semibold) }
    }
}

/// The pill's value: body, or leading a timer-first pill at title size in the chrome role, as `PanelModel.leadValueWidth` measures it.
struct PillValueType: ViewModifier {
    let lead: Bool

    func body(content: Content) -> some View {
        if lead { content.type(.title, .semibold, role: .chrome) } else { content.type(.body) }
    }
}

/// `PillArrangement.tab` (step 5): a filled block at the pill's leading edge, behind the progress mark, cut by the pill's own shape.
/// Nothing in any other arrangement, or with no progress mark on the line.
struct PillTabBlock: View {
    let progress: PillProgress?
    var hidden = false
    @Environment(\.ink) private var ink
    @Environment(\.theme) private var theme

    /// The block's width: the pill's padding, the mark, and 4 pt, so the title keeps 6 pt clear of its edge.
    static var width: CGFloat { StageGeometry.pillPadding + PanelModel.progressWidth + 4 }
    /// How far the mark is drawn left of its place to sit centred in the block. Drawing only: the pill's measured layout doesn't move.
    static var markOffset: CGFloat { (width - PanelModel.progressWidth) / 2 - StageGeometry.pillPadding }

    var body: some View {
        if case .tab(let tab) = theme.structure.pill, progress != nil {
            HStack(spacing: 0) {
                Rectangle().fill(tab.fill.resolve(ink))
                Rectangle().fill(ink.rule).frame(width: max(ink.hairlineWidth, 0.5))
            }
            .frame(width: Self.width)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .opacity(hidden ? 0 : 1)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

/// In a tab pill, the progress mark drawn centred in the tab. Nothing in any other arrangement.
struct CentredInTab: ViewModifier {
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        if case .tab = theme.structure.pill { content.offset(x: PillTabBlock.markOffset) } else { content }
    }
}
