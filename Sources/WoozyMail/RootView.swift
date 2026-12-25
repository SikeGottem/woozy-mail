// The one window's content: the bar of places along the top, then Mail as one list whose lines open in place, the calendar, the Tasks screen or Home, with the command bar over a veil and the toast at the foot. The event form lives on the calendar's sheet, beside its slot.
import SwiftUI
import WoozyMailCore

struct RootView: View {
    @Bindable var model: AppModel
    /// Set by the snapshot renderer: lays out at this width with no scroll view, which ImageRenderer can't draw.
    var snapshotWidth: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The widths the person has dragged the panes to, kept in the model's defaults (none in the demo, tests and pictures).
    @State private var panes: PaneStore

    init(model: AppModel, snapshotWidth: CGFloat? = nil, panes: PaneStore? = nil) {
        self.model = model
        self.snapshotWidth = snapshotWidth
        _panes = State(initialValue: panes ?? PaneStore(defaults: model.stateDefaults))
    }

    var body: some View {
        RootBody(model: model, panes: panes, snapshotWidth: snapshotWidth, reduceMotion: reduceMotion)
            // The time words read Settings' clock choice outside SwiftUI: a change draws every screen again, with the new words.
            .id(model.preferences.clock)
            .overlay { SetupCard(model: model) }
            .overlay(alignment: .bottom) { ToastOverlayView(model: model, reduceMotion: reduceMotion) }
            .inked()
            .environment(\.theme, model.themeID)
            .environment(\.accentHex, model.accentHex)
            .environment(\.themeColours, model.themeColours)
            .environment(\.look, model.preferences.look)
            // A theme that is always dark (or Settings' Appearance) asks the window for it too, so the Mac's own controls and menus
            // match; leaving it gives the window back the appearance it had.
            .background(ThemeWindowAppearance(dark: ThemeWindowAppearance.asked(theme: model.theme, look: model.preferences.look)))
            .focusEffectDisabled()
    }
}

private struct RootBody: View {
    @Bindable var model: AppModel
    var panes: PaneStore
    var snapshotWidth: CGFloat?
    var reduceMotion: Bool
    @Environment(\.ink) private var ink
    /// Where the window's ground is, so a header's ground patch can line its wash up with it.
    @State private var groundFrame: CGRect = .zero

    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.width < 760
            let room = geometry.size.width
            // One bar along the top of every place, then the place itself across the whole window. The bar holds the window
            // buttons, so it runs up under the title bar.
            VStack(spacing: 0) {
                UnfoldTopBar(model: model, still: snapshotWidth != nil).zIndex(1)
                Group {
                    switch model.mode {
                    case .home: HomeScreen(model: model, compact: compact)
                    case .tasks: tasksScreen(width: room, compact: compact)
                    case .calendar: WeekSheet(model: model).background(SheetFill().ignoresSafeArea())
                    case .mail: UnfoldMail(model: model)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                // The invisible drag handles in the gaps.
                .overlay(alignment: .topLeading) {
                    if snapshotWidth == nil && !compact && model.mode == .tasks { handles(width: room) }
                }
            }
            .environment(\.unfold, UnfoldColumns.at(room))
            .ignoresSafeArea(edges: .top)
            // An archived email gives way to the next one in the same place, at every width.
            .onAppear { model.advanceAfterArchive = true; model.oneScreen = false }
            .onChange(of: compact, initial: true) { _, now in model.calendar.setNarrow(now) }
        }
        .frame(width: snapshotWidth)
        // Stills are cut to their width. The live window is not: the bar runs up past the safe area into the title bar.
        .clipped(snapshotWidth != nil)
        .overlay { overlays }
        .environment(\.groundFrame, groundFrame)
        .background(GroundFill().ignoresSafeArea()
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }, action: { groundFrame = $0 }))
        // Start the web view a designed email needs before one is opened. Stills never show one.
        .task { if snapshotWidth == nil { WebViews.warm() } }
    }

    /// A boundary's width in use at this window width.
    private func width(_ boundary: PaneBoundary, _ window: CGFloat) -> CGFloat {
        PaneMath.width(boundary, window: window, stored: panes.width(boundary))
    }

    /// The handle for the layout on show, centred on the gap between its two panes.
    @ViewBuilder private func handles(width: CGFloat) -> some View {
        let boundary = PaneBoundary.projects
        let column = self.width(boundary, width)
        handle(boundary, at: column, current: column, range: PaneMath.range(boundary, window: width))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func handle(_ boundary: PaneBoundary, at x: CGFloat, current: CGFloat, direction: CGFloat = 1, gap: Bool = false,
                        range: ClosedRange<CGFloat>) -> some View {
        PaneHandle(boundary: boundary, store: panes, current: current, range: range, direction: direction, hintShift: gap ? 0 : -2)
            .frame(maxHeight: .infinity)
            .offset(x: x - PaneHandle.hit / 2)
    }

    /// The Tasks screen: the projects column and the open project, a line between them; in a narrow window the
    /// project alone, with the projects behind its title.
    @ViewBuilder private func tasksScreen(width: CGFloat, compact: Bool) -> some View {
        if compact {
            TasksSheet(model: model, compact: true).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .background(SheetFill().ignoresSafeArea())
        } else {
            HStack(alignment: .top, spacing: 0) {
                ProjectsColumn(model: model.projects)
                    .frame(width: self.width(.projects, width))
                    .frame(maxHeight: .infinity, alignment: .top)
                    .floodPane()
                Rectangle().fill(ink.rule).frame(width: max(ink.hairline, 1)).accessibilityHidden(true)
                TasksSheet(model: model).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            .background(SheetFill().ignoresSafeArea())
        }
    }

    @ViewBuilder private var overlays: some View {
        ZStack {
            if model.commandOpen {
                CommandBar(model: model)
                    .transition(Moves.modal(reduce: reduceMotion, anchor: .top))
            }
            if model.keysOpen {
                KeySheet(model: model)
                    .transition(Moves.modal(reduce: reduceMotion))
            }
        }
        .animation(Moves.snappy(reduce: reduceMotion), value: model.commandOpen)
        .animation(Moves.snappy(reduce: reduceMotion), value: model.keysOpen)
    }
}

/// Isolated toast overlay observing `model.shownToasts` so toast churn does not rebuild `RootBody`.
struct ToastOverlayView: View {
    @Bindable var model: AppModel
    var reduceMotion: Bool
    var bottomPadding: CGFloat = Space.xl

    var body: some View {
        VStack(spacing: Space.s) {
            ForEach(model.shownToasts.reversed()) { toast in
                ToastView(text: toast.text, action: toast.action, extra: toast.extra, countdown: toast.countdown ? toast.duration : nil,
                          runExtra: { model.runToastExtra(toast.id) }) { model.runToastAction(toast.id) }
                    .transition(reduceMotion ? .opacity : .asymmetric(
                        insertion: .opacity.combined(with: .scale(scale: 0.96, anchor: .bottom)).combined(with: .offset(y: 10)),
                        removal: .opacity.combined(with: .scale(scale: 0.97, anchor: .bottom)).combined(with: .offset(y: 6))
                    ))
                    .allowsHitTesting(toast.action != nil)
            }
        }
        // Each card fills the stack's width, which is the widest card's own: the two read as one pile.
        .fixedSize(horizontal: true, vertical: false)
        .padding(.bottom, bottomPadding)
        .padding(.horizontal, Space.l)
        .animation(Moves.spring(reduce: reduceMotion, 0.3), value: model.shownToasts)
    }
}

/// What a toast's leading dot says: done (green), failed (red), or nothing for a note that only explains.
enum ToastTone: Equatable {
    case done, failed, note

    /// Read from the words, which always say what happened: failures start "Couldn't" or "Not …:"; notes say how to go on.
    static func of(_ text: String) -> ToastTone {
        if text.hasPrefix("Couldn't") || text.hasPrefix("Can't") || text.hasPrefix("Not ") { return .failed }
        let notes = ["Send or discard", "Still sending", "None of", "This one can only", "Reply kept", "Writing a new reply", "Sending to"]
        if notes.contains(where: text.hasPrefix) { return .note }
        return .done
    }
}

/// One toast: a solid floating card with a dot for how it went (or the countdown ring of a held send), up to two lines of
/// words, and its doing word with the key that runs it, level with the first line.
struct ToastView: View {
    var text: String
    var action: String?
    var extra: String?
    var countdown: Duration?
    var runExtra: () -> Void = {}
    var run: () -> Void = {}
    @Environment(\.ink) private var ink

    var body: some View {
        ToastFace(text: text, action: action, extra: extra, countdown: countdown, runExtra: runExtra, run: run)
            .environment(\.ink, ink.forToast)
    }
}

/// The toast as drawn, in the toast's own ink (the theme's toast colours, or the window's ink in Classic).
private struct ToastFace: View {
    var text: String
    var action: String?
    /// A second doing word before the first (Change).
    var extra: String?
    /// For a held send: how long until it goes, drawn as a ring that empties.
    var countdown: Duration?
    var runExtra: () -> Void = {}
    var run: () -> Void = {}
    @Environment(\.ink) private var ink

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.m) {
            if let countdown {
                CountdownRing(duration: countdown).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
            } else if let dot = dot {
                Dot(color: dot, size: 8).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 1 }
            }
            // A long note (a failure with its reason) wraps to a second line inside the sheet, never off its edges.
            Text(text).type(.note).foregroundStyle(ink.primary).lineLimit(2).multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let action {
                HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                    if let extra { TextButton(title: extra, tone: .accent, help: "Change it first", action: runExtra) }
                    // No key hint beside it: the tooltip says it.
                    TextButton(title: action, tone: .accent, help: Verb.help(action, key: "⌘Z"), action: run)
                }
                .fixedSize()
                .padding(.vertical, -Space.s)
            }
        }
        .frame(maxWidth: 400, alignment: .leading)
        .padding(.horizontal, Space.l)
        .padding(.vertical, Space.m)
        // Solid and floating: toasts are not glass.
        .elevation(.floating, radius: ink.radius.box)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.updatesFrequently)
        .onAppear { AccessibilityNotification.Announcement(text).post() }
    }

    private var dot: Color? {
        switch ToastTone.of(text) {
        case .done: ink.green
        case .failed: ink.red
        case .note: nil
        }
    }
}

private extension View {
    /// `clipped()` only when asked.
    @ViewBuilder func clipped(_ on: Bool) -> some View {
        if on { clipped() } else { self }
    }
}
