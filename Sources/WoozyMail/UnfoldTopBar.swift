// The one bar along the top of every place: Mail, Calendar and Projects as words beside the window buttons, then on the far side which mail is on show, Find, and the one thing you make here.
import AppKit
import SwiftUI
import WoozyMailCore

struct UnfoldTopBar: View {
    @Bindable var model: AppModel
    /// Stills have no window buttons to clear.
    var still = false
    @Environment(\.ink) private var ink
    @Environment(\.unfold) private var columns

    var body: some View {
        ViewThatFits(in: .horizontal) {
            bar(keys: true)
            bar(keys: false)
            bar(keys: false, short: true)
        }
        .padding(.trailing, columns.trailing)
        .frame(height: Unfold.bar)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SheetFill())
        .background { if !still { WindowButtons(height: Unfold.bar, leading: 20) } }
        .overlay(alignment: .bottom) { BandRule() }
        .accessibilityElement(children: .contain)
    }

    private func bar(keys: Bool, short: Bool = false) -> some View {
        HStack(spacing: short ? 14 : 22) {
            places
            Spacer(minLength: short ? 10 : 22)
            if let version = model.updateOffer {
                TextButton(title: short ? "Update" : Updates.buttonTitle(version), tone: .accent, help: "Install Woozy Mail \(version) and reopen it") { model.showUpdate() }
            }
            if model.mode == .mail { MailMenu(model: model) } else if model.mode == .calendar { CalendarsMenu(model: model) }
            if !short || model.mode != .mail {
                BarWord(title: "Find", key: keys ? "⌘K" : nil, help: "Search and commands, ⌘K") { model.toggleCommandBar() }
            }
            make(keys: keys, short: short)
        }
        .padding(.leading, max(columns.middle, still ? columns.leading : 98))
    }

    private var places: some View {
        let failed = model.mode != .calendar && model.calendar.writeFailed
        let kept = model.mode != .calendar && model.calendar.formKept
        return HStack(spacing: 22) {
            // Only for those who turned Home on in Settings.
            if model.showsHome { BarWord(title: "Home", on: model.mode == .home, help: "Home, ⌘0") { model.show(.home) } }
            BarWord(title: "Mail", on: model.mode == .mail, help: "Mail, ⌘1") { model.show(.mail) }
            if model.calendarIsOn {
                BarWord(title: "Calendar", on: model.mode == .calendar,
                        help: failed ? "Event not saved, ⌘2" : kept ? "Go back to the event you were writing, ⌘2" : "Calendar, ⌘2") { model.show(.calendar) }
                    .overlay(alignment: .topTrailing) {
                        // Something is left half done there.
                        if failed || kept { Dot(color: failed ? ink.red : ink.accent, size: 6).offset(x: 6, y: 9) }
                    }
                    .accessibilityValue(failed ? "Event not saved" : kept ? "Event in progress" : "")
            }
            if model.tasksIsOn {
                BarWord(title: "Projects", on: model.mode == .tasks, help: "Projects and tasks, ⌘3") { model.show(.tasks) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Places")
    }

    /// The one thing made in this place.
    @ViewBuilder private func make(keys: Bool, short: Bool) -> some View {
        switch model.mode {
        case .calendar:
            BarWord(title: short ? "New" : Verb.newEvent, key: keys ? "N" : nil, help: Verb.help(Verb.newEvent, key: "N")) { model.newEvent() }
                .accessibilityLabel(Verb.newEvent)
        case .mail, .home:
            let kept = !model.compose.isEmpty && !model.compose.isOpen
            BarWord(title: short ? "New" : Verb.newEmail, key: keys ? "⌘N" : nil,
                    help: kept ? "Go on with your unsent email, ⌘N" : Verb.help(Verb.newEmail, key: "⌘N")) { model.startCompose() }
                .accessibilityLabel(Verb.newEmail)
        case .tasks:
            EmptyView()
        }
    }
}

/// Which mail the list shows, as a word that opens a menu: the inbox, a filter, one account or one label. Refresh and Settings
/// are at its foot.
struct MailMenu: View {
    @Bindable var model: AppModel
    @Environment(\.isSnapshot) private var isSnapshot
    @State private var hovering = false
    @State private var creatingLabel = false

    private var title: String {
        if let label = model.selectedLabel { return label.name }
        if model.filter != .all { return model.filter.rawValue }
        if let id = model.shownAccountFilter, let account = model.accounts.first(where: { $0.id == id }) { return account.label }
        return "Inbox"
    }

    /// Anything but the whole inbox is on show, so the word is drawn as picked.
    private var narrowed: Bool { title != "Inbox" }

    var body: some View {
        let face = BarWordFace(title: title, chevron: true, on: narrowed, hovering: hovering)
        if isSnapshot { face } else {
            Menu { items } label: { face }
                .menuStyle(.button)
                .buttonStyle(FaceStyle(radius: 5, scales: false))
                .menuIndicator(.hidden)
                .fixedSize()
                .onHover { hovering = $0 }
                .help("Which mail is on show")
                .accessibilityLabel("Show")
                .accessibilityValue(title)
                .popover(isPresented: $creatingLabel, arrowEdge: .bottom) {
                    MailLabelCreatePopover(model: model, isPresented: $creatingLabel).inked()
                }
                .popover(item: $model.labelEditorTarget, arrowEdge: .bottom) { MailLabelEditPopover(model: model, label: $0).inked() }
        }
    }

    @ViewBuilder private var items: some View {
        ForEach(AppModel.ListFilter.allCases, id: \.self) { filter in
            pick(filter == .all ? "Inbox" : filter.rawValue, on: model.filter == filter && model.selectedLabelKey == nil) {
                model.clearUserLabelFilter()
                model.filter = filter
            }
        }
        if model.offersAccountFilter {
            Divider()
            pick("All accounts", on: model.shownAccountFilter == nil) { model.accountFilter = nil }
            ForEach(model.accounts) { account in
                pick(account.label, on: model.shownAccountFilter == account.id) { model.accountFilter = account.id }
            }
        }
        let labels = model.visibleLabels
        Divider()
        Menu("Labels") {
            ForEach(labels, id: \.key) { label in
                pick(label.name, on: model.selectedLabelKey == label.key) { model.selectUserLabel(label.key) }
            }
            if !labels.isEmpty { Divider() }
            Button("New label…") { creatingLabel = true }
            if !labels.isEmpty {
                Menu("Edit label") {
                    ForEach(labels, id: \.key) { label in Button(label.name) { model.labelEditorTarget = label } }
                }
            }
        }
        Divider()
        Button(model.refreshing ? "Checking for new mail" : "Check for new mail") { Task { await model.refresh() } }.disabled(model.refreshing)
        Button("Settings…") { model.openSetup() }
    }

    private func pick(_ title: String, on: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { if on { Label(title, systemImage: "checkmark") } else { Text(title) } }
    }
}

/// Sets the window's close, minimise and zoom buttons on the bar's own line, level with its words. macOS puts them back at each
/// resize, so they are placed again then. Full screen keeps its own.
private struct WindowButtons: NSViewRepresentable {
    var height: CGFloat
    var leading: CGFloat

    func makeNSView(context: Context) -> Holder { Holder(height: height, leading: leading) }
    func updateNSView(_ view: Holder, context: Context) { view.place() }

    final class Holder: NSView {
        private let height: CGFloat
        private let leading: CGFloat
        private var watching: [NSObjectProtocol] = []

        init(height: CGFloat, leading: CGFloat) {
            self.height = height
            self.leading = leading
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            watching.forEach(NotificationCenter.default.removeObserver)
            watching = []
            guard let window else { return }
            for name in [NSWindow.didResizeNotification, NSWindow.didExitFullScreenNotification, NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
                watching.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.place() }
                })
            }
            place()
            DispatchQueue.main.async { [weak self] in self?.place() }
        }

        override func layout() {
            super.layout()
            place()
        }

        func place() {
            guard let window, !window.styleMask.contains(.fullScreen), window.styleMask.contains(.fullSizeContentView),
                  let close = window.standardWindowButton(.closeButton), let mini = window.standardWindowButton(.miniaturizeButton),
                  let zoom = window.standardWindowButton(.zoomButton), let bar = close.superview?.superview else { return }
            let step = mini.frame.minX - close.frame.minX
            var frame = bar.frame
            frame.size.height = height
            frame.origin.y = window.frame.height - height
            if bar.frame != frame { bar.frame = frame }
            for (index, button) in [close, mini, zoom].enumerated() {
                let origin = NSPoint(x: leading + CGFloat(index) * step, y: ((height - button.frame.height) / 2).rounded())
                if button.frame.origin != origin { button.setFrameOrigin(origin) }
            }
        }
    }
}
