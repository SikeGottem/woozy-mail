// The one window's content: Home's dashboard panel, or the mail list (or the calendar's column, or the projects column) on the window's ground at the left, the Tasks screen's tree, table or board on its own sheet, then the open email and the calendar on white sheets, the one not in use narrowed to a strip, with the command bar over a veil and the toast under the sheet in use. The event form lives on the calendar's sheet, beside its slot.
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
    /// Under 760 points: one pane at a time, and no calendar column.
    @State private var narrow = false
    /// Where the window's ground is, so a header's ground patch can line its wash up with it.
    @State private var groundFrame: CGRect = .zero

    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.width < 760
            // The rail of places takes the left edge of every window wide enough for two panes; the panes get the rest.
            let rail: CGFloat = compact ? 0 : NavRail.width
            let room = geometry.size.width - rail
            // Wide enough for both: mail and calendar share the screen, and the one not in use waits as a strip.
            let both = room >= Self.bothWidth
            HStack(alignment: .top, spacing: 0) {
            if !compact {
                // On the window's ground in its own ink, never a pane's flood.
                NavRail(model: model, still: snapshotWidth != nil)
                    // Over the panes: a list's header and footer patches hang past its leading edge.
                    .zIndex(1)
            }
            Group {
                if model.mode == .home {
                    // Home is one panel at every width: three columns, or stacked when narrow.
                    HomeScreen(model: model, compact: compact, railed: !compact)
                } else if model.mode == .tasks {
                    // Tasks is a screen of its own at every width: the projects on the ground, the open one on the sheet.
                    tasksScreen(width: room, compact: compact)
                } else if both {
                    oneScreen(width: room)
                } else if model.mode == .calendar {
                    // The same two surfaces as mail: the month and calendars on the ground, the week on the sheet.
                    if compact {
                        WeekSheet(model: model, compact: true).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                            .background(SheetFill().ignoresSafeArea())
                            .overlay(alignment: .bottom) { toastLayer }
                    } else {
                        HStack(alignment: .top, spacing: 0) {
                            CalendarColumn(model: model)
                                .frame(width: width(.calendarColumn, room))
                                .frame(maxHeight: .infinity, alignment: .top)
                                .floodPane()
                            onSheet(WeekSheet(model: model).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top))
                        }
                    }
                } else if compact {
                    // One pane at a time: the list, or the open email with a way back.
                    if model.screen == .inbox && !model.compose.isOpen {
                        ListColumn(model: model).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                            .floodPane()
                            .overlay(alignment: .bottom) { toastLayer }
                    } else {
                        ReadingPane(model: model, compact: true).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                            .background(SheetFill().ignoresSafeArea())
                            .overlay(alignment: .bottom) { toastLayer }
                    }
                } else {
                    HStack(alignment: .top, spacing: 0) {
                        ListColumn(model: model)
                            .frame(width: width(.mailList, room))
                            .frame(maxHeight: .infinity, alignment: .top)
                            .floodPane()
                        // No rule between the panes: the list sits on the window's ground and the email on a white sheet
                        // laid on it, so the edge of the sheet is the divide.
                        onSheet(ReadingPane(model: model, compact: false).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top))
                    }
                }
            }
            // The invisible drag handles in the gaps, below the title bar strip so its double-click still zooms.
            .overlay(alignment: .topLeading) {
                if snapshotWidth == nil && !compact && model.mode != .home {
                    handles(width: room, both: both, top: max(0, TitleBarZoom.height - geometry.safeAreaInsets.top))
                }
            }
            .frame(width: room)
            }
            .onChange(of: compact, initial: true) { _, now in model.advanceAfterArchive = !now }
            .onChange(of: both, initial: true) { _, now in model.oneScreen = now }
            .onChange(of: compact, initial: true) { _, now in narrow = now }
            // Three days when the week has little room: a narrow window, or an email open beside it.
            .onChange(of: compact || (both && model.emailBesideShown), initial: true) { _, now in model.calendar.setNarrow(now) }
        }
        // Mail or Calendar, in the title bar beside the window buttons, where it is in reach from both.
        .overlay(alignment: .topLeading) {
            HStack(spacing: Space.s) {
                // The capsule of words is the narrow window's switch; from two panes up the rail has the places.
                if narrow { ModeSwitch(model: model) }
                // In a window too narrow for the list to sit beside mail or in the calendar's column, it is behind one word.
                // The Tasks screen has its own list, so the Today button stays away from it.
                // With the Today strip switched off, wide Mail has no list of today's tasks either, so the button comes back there.
                if model.tasks.isOn, model.mode != .tasks, model.mode != .home, model.mode == .mail ? !model.showsTodayStrip : narrow { TasksButton(model: model) }
                // A newer version found without being asked for: one accent word that opens the updater's own window.
                if narrow, let version = model.updateOffer {
                    TextButton(title: Updates.buttonTitle(version), tone: .accent, help: "Install Woozy Mail \(version) and reopen it") { model.showUpdate() }
                }
            }
                .padding(.leading, snapshotWidth == nil ? 82 : 20)
                .padding(.top, snapshotWidth == nil ? 4 : 8)
                .ignoresSafeArea(edges: .top)
                .floodPane(fill: false)
        }
        .frame(width: snapshotWidth)
        // Stills are cut to their width. The live window is not: the sheet runs up past the safe area into the title bar.
        .clipped(snapshotWidth != nil)
        .overlay { overlays }
        .environment(\.groundFrame, groundFrame)
        .background(GroundFill().ignoresSafeArea()
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }, action: { groundFrame = $0 }))
        // Start the web view a designed email needs before one is opened. Stills never show one.
        .task { if snapshotWidth == nil { WebViews.warm() } }
    }

    /// From this width on, mail and calendar are on one screen.
    static let bothWidth: CGFloat = 1100
    /// The open email when it is kept beside the week.
    private static let besideWidth: CGFloat = 448

    /// A boundary's width in use at this window width.
    private func width(_ boundary: PaneBoundary, _ window: CGFloat) -> CGFloat {
        PaneMath.width(boundary, window: window, stored: panes.width(boundary))
    }

    /// The wide layout's left column and, in Mail, the strip of a day: stored or computed, then kept inside the window.
    private func oneScreenWidths(width: CGFloat) -> (left: CGFloat, strip: CGFloat) {
        let event = model.openSuggestion != nil
        if model.mode == .mail {
            let wide = PaneMath.wideMail(window: width, list: panes.width(.mailListWide), strip: panes.width(.todayStrip), eventStrip: event,
                                         hasStrip: model.preferences.todayBesideMail)
            return (wide.list, wide.strip)
        }
        let beside = model.emailBesideShown
        let left = PaneMath.width(.calendarColumn, window: width, stored: panes.width(.calendarColumn),
                                  others: beside ? Self.besideWidth : 0, emailBeside: beside)
        return (left, PaneMath.defaultWidth(.todayStrip, window: width, eventStrip: event))
    }

    /// The handles for the layout on show, each centred on a gap (or on the sheet's edge, where the ground has none).
    @ViewBuilder private func handles(width: CGFloat, both: Bool, top: CGFloat) -> some View {
        let mail = model.mode == .mail
        ZStack(alignment: .topLeading) {
            if model.mode == .tasks {
                let col = self.width(.projects, width)
                handle(.projects, at: col, current: col, range: PaneMath.range(.projects, window: width))
            } else if both {
                let (left, strip) = oneScreenWidths(width: width)
                if mail {
                    handle(.mailListWide, at: left, current: left, range: PaneMath.range(.mailListWide, window: width, others: strip))
                    if model.preferences.todayBesideMail {
                        handle(.todayStrip, at: width - strip - Self.sheetGap / 2, current: strip, direction: -1, gap: true,
                               range: PaneMath.range(.todayStrip, window: width, others: left))
                    }
                } else {
                    let beside = model.emailBesideShown
                    handle(.calendarColumn, at: left, current: left,
                           range: PaneMath.range(.calendarColumn, window: width, others: beside ? Self.besideWidth : 0, emailBeside: beside))
                }
            } else if model.mode == .calendar {
                let col = self.width(.calendarColumn, width)
                handle(.calendarColumn, at: col, current: col, range: PaneMath.range(.calendarColumn, window: width))
            } else {
                let list = self.width(.mailList, width)
                handle(.mailList, at: list, current: list, range: PaneMath.range(.mailList, window: width))
            }
        }
        .padding(.top, top)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func handle(_ boundary: PaneBoundary, at x: CGFloat, current: CGFloat, direction: CGFloat = 1, gap: Bool = false,
                        range: ClosedRange<CGFloat>) -> some View {
        PaneHandle(boundary: boundary, store: panes, current: current, range: range, direction: direction, hintShift: gap ? 0 : -2)
            .frame(maxHeight: .infinity)
            .offset(x: x - PaneHandle.hit / 2)
    }

    /// Both on one screen. On the ground at the left, the mail list or the calendar's own column. Then two sheets: the open
    /// email, and the calendar, which is a strip of one day while mail is in use and the whole period once it is clicked.
    /// The widths move with what is in use; nothing is swapped out from under the pointer except the left column.
    private func oneScreen(width: CGFloat) -> some View {
        let mail = model.mode == .mail
        // The calendar's column gives a little room up while an email shares the screen with the week.
        let (left, strip) = oneScreenWidths(width: width)
        let email: CGFloat = mail ? width - left - strip : (model.emailBesideShown ? Self.besideWidth : 0)
        let calendar = width - left - email
        return HStack(alignment: .top, spacing: 0) {
            ZStack(alignment: .topLeading) {
                if mail {
                    ListColumn(model: model).transition(.opacity)
                } else {
                    CalendarColumn(model: model).transition(.opacity)
                }
            }
            .frame(width: left)
            .frame(maxHeight: .infinity, alignment: .top)
            .floodPane()
            if email > 0 {
                onSheet(ReadingPane(model: model, compact: false).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top), toasts: mail)
                    .frame(width: email)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .leading)))
            }
            // Mail without its Today strip has no third pane: the email takes the room.
            if !mail || model.preferences.todayBesideMail {
                onSheet(ZStack(alignment: .top) {
                    if mail {
                        TodayStrip(model: model).transition(.opacity)
                    } else {
                        WeekSheet(model: model, shared: model.emailBesideShown).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                            .transition(.opacity)
                    }
                }, toasts: !mail)
                .frame(width: calendar)
            }
        }
        .animation(Moves.spring(reduce: reduceMotion, 0.34), value: model.mode)
        .animation(Moves.spring(reduce: reduceMotion, 0.34), value: model.emailBesideShown)
        .animation(Moves.spring(reduce: reduceMotion, 0.3), value: model.openSuggestion == nil)
    }

    /// The Tasks screen: the projects column on the window's ground and the open project on the sheet; in a narrow window the
    /// sheet alone, with the projects behind its title.
    @ViewBuilder private func tasksScreen(width: CGFloat, compact: Bool) -> some View {
        if compact {
            TasksSheet(model: model, compact: true).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .background(SheetFill().ignoresSafeArea())
                .overlay(alignment: .bottom) { toastLayer }
        } else {
            HStack(alignment: .top, spacing: 0) {
                ProjectsColumn(model: model.projects)
                    .frame(width: self.width(.projects, width))
                    .frame(maxHeight: .infinity, alignment: .top)
                    .floodPane()
                onSheet(TasksSheet(model: model).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top))
            }
        }
    }

    /// The room left around the sheet, and its corner: the window's own corner less that room, so the two curves stay parallel.
    private static let sheetGap: CGFloat = 8
    private var sheet: RoundedRectangle { RoundedRectangle(cornerRadius: ink.radius.sheet, style: .continuous) }

    /// Lays a pane on the white sheet: rounded, a hair of shadow, running up into the title bar, with the toast under it.
    private func onSheet(_ pane: some View, toasts: Bool = true) -> some View {
        pane
            // The toast belongs to what the sheet shows, so it centres under the sheet in use.
            .overlay(alignment: .bottom) { if toasts { toastLayer } }
            .mask { sheet.fill(.black).padding(.top, Self.sheetGap).ignoresSafeArea(edges: .top) }
            .overlay {
                // A sheet whose edge is drawn line work keeps it over strips that cover the sheet (a toolbar, the tasks list).
                if ink.sheet.edgeOnTop {
                    sheet.strokeBorder(ink.sheet.edge, lineWidth: ink.sheet.edgeWidth)
                        .padding(.top, Self.sheetGap)
                        .ignoresSafeArea(edges: .top)
                        .allowsHitTesting(false)
                }
            }
            .background {
                sheet.fill(ink.sheet.glass ?? ink.paper)
                    .overlay(sheet.strokeBorder(ink.sheet.edge, lineWidth: ink.sheet.edgeWidth))
                    .shadows(ink.sheet.shadows, shape: sheet)
                    .overlay(alignment: .leading) { ColumnRule() }
                    .padding(.top, Self.sheetGap)
                    .ignoresSafeArea(edges: .top)
            }
            // A style of blocks draws the sheet's edge over the pane too, so a strip at its top never covers the outline.
            .overlay {
                if ink.style.outline != nil {
                    sheet.strokeBorder(ink.sheet.edge, lineWidth: ink.sheet.edgeWidth)
                        .padding(.top, Self.sheetGap)
                        .ignoresSafeArea(edges: .top)
                        .allowsHitTesting(false)
                }
            }
            .padding([.trailing, .bottom], Self.sheetGap)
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

    /// The toasts, isolated in a child view so showing/dismissing a toast never invalidates `RootBody`.
    private var toastLayer: some View {
        ToastOverlayView(model: model, reduceMotion: reduceMotion)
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
