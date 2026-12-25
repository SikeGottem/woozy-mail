// The SwiftUI app: one window holding RootView (Settings is drawn over it), Check for updates… and Settings… in the app menu, the Mail, Message, View (with Show the To-Do Bar), Calendar and Help menus (with Show Home, ⌘0, and Show Tasks, ⌘3), the app delegate that keeps the window's loss from quitting and flushes what is waiting on quit, and the key monitor that turns key presses into AppModel.handle calls.
import AppKit
import SwiftUI
import WoozyMailCore
import WoozyMailIMAP

struct WoozyMailApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model: AppModel
    @State private var clock: Task<Void, Never>?
    /// When the app last went to the back, so coming back after a while fetches the calendar again.
    @State private var awaySince: Date?
    @State private var tasksWatch: Task<Void, Never>?
    /// Checks for a new version once a day. Nil in the demo and outside the packaged app.
    @State private var updates: Updates?
    /// Ensures one-time launch setup only runs once even if the main window is closed and reopened from the Dock.
    @State private var hasLaunched = false

    init() {
        let arguments = CommandLine.arguments
        let demo = arguments.contains("--demo")
        // Days and hours follow the Mac's own time zone in the installed app; the demo and pictures keep their sample zone.
        if MailNotifications.isPackagedApp(arguments: arguments, bundleIdentifier: Bundle.main.bundleIdentifier, bundleURL: Bundle.main.bundleURL) {
            LocalTime.followMac()
        }
        // Remembered state and kept drafts belong to the real app; the demo keeps nothing.
        let model = AppModel(service: makeService(arguments: arguments), calendar: makeCalendar(arguments: arguments),
                             tasks: makeTasks(arguments: arguments), projects: makeProjects(arguments: arguments), defaults: demo ? nil : .standard, drafts: demo ? nil : DraftStore.inFolder(MailHome.url()),
                             handled: demo ? nil : HandledStore.inFolder(MailHome.url(), asyncWrites: true))
        // Emails set to go later are kept in the app's own folder; the demo keeps them in memory.
        model.useScheduledStore(demo ? nil : ScheduledStore.inFolder(MailHome.url()))
        // Reply snippets and saved calendar sets live in ~/.woozy-mail/; the demo keeps them in memory.
        model.useWritingStores(
            snippets: demo ? nil : SnippetStore(url: MailHome.url().appendingPathComponent("snippets.json")),
            calendarSets: demo ? nil : CalendarSetStore(url: MailHome.url().appendingPathComponent("calendar-sets.json"))
        )
        // Send holds for Settings' Undo send time (8 seconds unless changed), so Undo can take it back.
        model.followUndoSend()
        // The live service polls as often as Settings says and drafts with whom it says, from launch and on each change.
        if let live = model.service as? LaunchingMailService {
            model.setsRefreshInterval = { [weak live] seconds in live?.setPollInterval(seconds: seconds) }
            model.setsDraftWriter = { [weak live] choice in live?.setDraftWriter(choice) }
            model.pushServicePreferences()
        }
        // A new email starts from the account last sent from. The demo remembers nothing.
        model.compose.lastAccountDefaults = demo ? nil : .standard
        // Each account's signature, from accounts.json, goes under the words of a new email, reply or forward. The demo has none.
        if !demo {
            let signatures = SignatureCache(home: MailHome.url())
            model.signature = { signatures.signature(for: $0) }
        }
        // After Send, Archive and Make task the keys go back to the window, so J and K work at once. Nothing comes forward.
        model.releaseFocus = { NSApp.keyWindow?.makeFirstResponder(nil) }
        model.setsDockBadge = !demo
        // New-mail banners, in the packaged app only (Notification Center stops a process that has no bundle).
        model.installNotifications(arguments: arguments)
        // The Mac moves to another time zone: days, the calendar and every alert move with it.
        model.watchTimeZone()
        // Without Woozy Todo's engine the app shares the to-do bar's task database, and says so. On launch it opens it (moving an
        // old tasks.json in once and writing the read-only export) and says what the move did, once.
        let environment = ProcessInfo.processInfo.environment
        if !demo, !TasksBackend.hasWoozyTodo(environment: environment) {
            model.todoName = "your tasks"
            let store = TasksBackend.database(environment: environment)
            Task { @MainActor [weak model] in
                do { try await store.start() } catch {
                    Log.note("tasks", "the task list couldn't be opened on launch")
                    return
                }
                if let notice = await store.takeNotice() { _ = model?.showToast(notice, duration: .seconds(10)) }
            }
        }
        model.preloadsLabels = true
        model.searchesAsYouType = true
        // Replies to mail that needs him are written ahead, so they are there to read. Nothing is sent without a click on Send.
        model.predrafting = true
        // Reply opens an empty draft; an answer is only written out when its own line is picked.
        model.autoDraft = false
        // The Tasks screen reads Woozy Todo's projects again every few seconds while it is on show.
        model.watchesProjects = true
        // Home is off until it is switched on in Settings: the app opens on Mail.
        model.showsHome = model.stateDefaults?.object(forKey: "home.shown") as? Bool ?? false
        // One Mail Accounts model for the window and Settings' Accounts page, made when first wanted.
        // Wired before `loadProfile()` so resuming FTUE on `.accounts` initializes it on launch.
        model.makeAccountsSettings = { [unowned model] in Self.accountsModel(app: model) }
        // Whose mail this is. The first launch asks; the demo is always the sample person.
        if !demo {
            model.profileURL = MailHome.url().appendingPathComponent("profile.json")
            model.loadProfile()
            model.homePictures = HomePictureStore(folder: MailHome.url())
            if let kept = model.stateDefaults?.object(forKey: "home.wallpaper") as? Bool { model.usesWallpaper = kept }
            if model.showsHome { model.loadHomePictureAsync() }
        }
        // Settings' clock choice is worn by every time word in the app (the demo's choice lasts until it quits).
        model.applyClockEverywhere()
        _model = State(initialValue: model)
        let updates = Updates.start(checks: model.preferences.checksForUpdates)
        updates?.onOffer = { [weak model] version in model?.updateOffer = version }
        model.showUpdate = { [weak updates] in updates?.checkNow() }
        model.setsUpdateChecks = { [weak updates] on in updates?.setChecks(on) }
        _updates = State(initialValue: updates)
        AppDelegate.model = model
        KeyMonitor.shared.install(model: model)
        SwipeMonitor.shared.install(model: model)
        TitleBarZoom.shared.install()
    }

    var body: some Scene {
        Window("Woozy Mail", id: "main") {
            RootView(model: model)
                .frame(minWidth: 460, minHeight: 480)
                // Size and place are kept between launches by name. This only names the window.
                .background(WindowFrameName(name: "WoozyMailMain"))
                .background(ReopenHook())
                .onAppear {
                    guard !hasLaunched else { return }
                    hasLaunched = true
                    model.restoreState()
                    if !CommandLine.arguments.contains("--demo"), model.showsHome, model.usesWallpaper { model.loadWallpaper() }
                    model.start()
                    model.watchNetwork()
                    // What is scheduled is checked every 30 seconds; nothing goes before the first sync of the launch.
                    model.startScheduledClock()
                    // Fetched from the start, so mail can say what an event clashes with before the calendar is opened.
                    model.calendar.start()
                    clock = clock ?? Task { await model.runCalendarClock() }
                    // Woozy Todo's list is read again every few seconds, so a change made in the pill or a chat shows here.
                    tasksWatch = tasksWatch ?? Task { await model.tasks.run() }
                    // Home, unless the launch asked for a side; what was on show at quit never decides.
                    model.startOnLaunch(arguments: CommandLine.arguments)
                    // For checking the look by hand or by screenshot: `--demo --open-first` starts with the first email open.
                    if CommandLine.arguments.contains("--open-first") {
                        Task { try? await Task.sleep(for: .milliseconds(600)); model.openSelected() }
                    }
                }
                // Only listens: nothing here brings the app or a window forward.
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
                    awaySince = Date()
                    model.appActive = false
                    model.setTasksAppActive(false)
                    model.rememberState()
                    model.saveDraftsAsync()
                }
                // A reply held for Undo send goes before the Mac sleeps, so it isn't stuck until it wakes.
                .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)) { _ in
                    Task {
                        await model.flushSends()
                        await model.flushTasksExport()
                    }
                }
                // Scheduled emails that fell due while the Mac slept go once it wakes (offline, once it is back online).
                .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)) { _ in
                    model.calendar.tick()
                    model.rescheduleAlerts()
                    model.calendar.refreshIfStale(after: 300)
                    let mailStale = model.snapshot.lastSync.map { Date().timeIntervalSince($0) > 300 } ?? true
                    let hasErrors = !model.snapshot.accountErrors.isEmpty
                    Task {
                        await (model.service as? DueWakingMailService)?.wakeDue()
                        if mailStale || hasErrors {
                            await model.service.refreshNow()
                        }
                        await model.checkScheduled()
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    model.appActive = true
                    model.setTasksAppActive(true)
                    // The desktop picture may have been changed while the app was at the back.
                    if !CommandLine.arguments.contains("--demo"), model.showsHome, model.usesWallpaper { model.loadWallpaper() }
                    model.calendar.returned(awaySince: awaySince)
                    awaySince = nil
                }
        }
        .defaultSize(width: 1320, height: 860)
        .windowStyle(.hiddenTitleBar)
        .commands {
            let modalBlocked = model.setup != nil || model.commandOpen || model.keysOpen
            let requiredFTUE = model.isFTUEOpen && model.setup?.canCancel == false
            UpdateCommands(updates: updates)
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { model.openSetup() }
                    .keyboardShortcut(",", modifiers: .command)
                    .disabled(requiredFTUE)
                MailAccountsCommand()
                Divider()
                Button("Restart First-Time Setup…") { model.restartFTUE() }
                    .disabled(requiredFTUE || model.commandOpen || model.keysOpen)
            }
            CommandGroup(replacing: .newItem) {
                // Command-N makes whatever the side on show makes; Command-Shift-N the other one.
                if model.mode == .calendar {
                    Button("New Event") { model.newEvent() }
                        .keyboardShortcut("n", modifiers: .command)
                        .disabled(modalBlocked || !model.calendarIsOn)
                    Button("New Email") { model.startCompose() }
                        .keyboardShortcut("n", modifiers: [.command, .shift])
                        .disabled(modalBlocked)
                } else {
                    Button("New Email") { model.startCompose() }
                        .keyboardShortcut("n", modifiers: .command)
                        .disabled(modalBlocked)
                    Button("New Event") { model.newEvent() }
                        .keyboardShortcut("n", modifiers: [.command, .shift])
                        .disabled(modalBlocked || !model.calendarIsOn)
                }
            }
            CommandGroup(replacing: .printItem) {
                Button("Print…") { model.printOpenEmail() }
                    .keyboardShortcut("p", modifiers: .command)
                    .disabled(modalBlocked || !model.canPrint)
                Button("Save as PDF…") { model.saveOpenEmailAsPDF() }
                    .disabled(modalBlocked || !model.canPrint)
            }
            CommandMenu("Mail") {
                // The key monitor answers these keys first; the menu shows them and works by click.
                Button("Command Bar") { model.toggleCommandBar() }
                    .keyboardShortcut("k", modifiers: .command)
                    .disabled(modalBlocked)
                Button(model.mode == .calendar ? "Find an Event" : model.mode == .tasks ? "Find a Project" : "Find") { model.find() }
                    .keyboardShortcut("f", modifiers: .command)
                    .disabled(modalBlocked)
                Button("Refresh") {
                    Task {
                        switch model.mode {
                        case .calendar: await model.calendar.refresh()
                        case .tasks: await model.projects.refresh()
                        case .mail: await model.refresh()
                        case .home: await model.refreshHome()
                        }
                    }
                }
                    .keyboardShortcut("r", modifiers: .command)
                    .disabled(modalBlocked)
                Divider()
                Button("Show Home") { model.show(.home) }
                    .keyboardShortcut("0", modifiers: .command)
                    .disabled(modalBlocked || !model.showsHome)
                Button("Show Mail") { model.show(.mail) }
                    .keyboardShortcut("1", modifiers: .command)
                    .disabled(modalBlocked)
                Button("Show Calendar") { model.show(.calendar) }
                    .keyboardShortcut("2", modifiers: .command)
                    .disabled(modalBlocked || !model.calendarIsOn)
                Button("Show Tasks") { model.show(.tasks) }
                    .keyboardShortcut("3", modifiers: .command)
                    .disabled(modalBlocked || !model.tasksIsOn)
            }
            // Only Command shortcuts go on menu items: a plain letter there would fire while typing in a field. The letter keys
            // are in the key sheet and the command bar.
            CommandMenu("Message") {
                Button("Reply") { model.startDraft() }.disabled(!model.canReply)
                Button("Forward") { model.forward() }.disabled(!model.canForward)
                Button("Make Task") { Task { await model.startTask() } }.disabled(!model.canMakeTaskNow)
                Button("Add to Calendar") { Task { await model.addToCalendar() } }.disabled(!model.canAddToCalendar)
                Divider()
                Button("Archive") { Task { await model.archive(model.actionKey) } }.disabled(!model.canArchive)
                Button("Snooze…") { model.snoozeFromMenu() }.disabled(!model.canSnooze)
                Button("Labels…") { model.openLabelPicker() }.disabled(model.actionKey == nil)
                Button(model.actionKey.flatMap(model.row)?.thread.isStarred == true ? "Remove Star" : "Star") { Task { await model.toggleStar() } }
                    .disabled(!model.canStar)
                Button("Mark as Unread") { Task { await model.toggleUnread() } }.disabled(!model.canMarkUnread)
                // Title case like its neighbours: the same words as everywhere else.
                Button(model.handledMenuWord == Verb.markNotHandled ? "Mark as Not Handled" : "Mark as Handled") {
                    if let key = model.actionKey { model.toggleHandled(key) }
                }
                .disabled(!model.canToggleHandled)
                Button("Move to Inbox") { Task { await model.unarchive() } }.disabled(!model.canMoveToInbox)
                Divider()
                Button(model.webLabel ?? "Open in Gmail") { model.openInWeb() }.disabled(!model.canOpenInWeb)
            }
            CommandGroup(before: .toolbar) {
                ForEach(AppModel.ListFilter.allCases, id: \.self) { filter in
                    Toggle(filter.rawValue, isOn: Binding(get: { model.mode == .mail && model.filter == filter },
                                                          set: { _ in model.show(.mail); model.filter = filter }))
                }
                Divider()
                Button(model.bulkOpen ? "Hide Receipts and Newsletters" : "Show Receipts and Newsletters") { model.show(.mail); model.toggleBulk() }
                Button("Next Email") { model.stepEmail(1) }.disabled(!model.canStepEmail)
                Button("Previous Email") { model.stepEmail(-1) }.disabled(!model.canStepEmail)
                Divider()
                ForEach([CalendarSpan.day, .week, .month], id: \.self) { span in
                    Toggle(span.label, isOn: Binding(get: { model.mode == .calendar && model.calendar.span == span },
                                                     set: { _ in model.show(.calendar); model.calendar.setSpan(span) }))
                        .disabled(!model.calendarIsOn)
                }
                Divider()
                ForEach(FlowAxis.allCases, id: \.self) { axis in
                    Toggle(axis.commandLabel, isOn: Binding(get: { model.mode == .tasks && model.projects.screen == .tree && model.projects.direction == axis },
                                                            set: { _ in
                                                                model.show(.tasks)
                                                                model.projects.screen = .tree
                                                                model.projects.setDirection(axis)
                                                            }))
                        .disabled(!model.tasksIsOn)
                }
                Divider()
                // The pill at the top of the screen. Remembered; off quits it until switched on again.
                Toggle("Show the To-Do Bar", isOn: Binding(get: { TodoBarLauncher.shared.isOn }, set: { TodoBarLauncher.shared.setOn($0) }))
                    .disabled(!TodoBarLauncher.shared.helperPresent)
                Menu("Theme") {
                    Picker("Theme", selection: Binding(get: { model.themeID }, set: { model.setTheme($0) })) {
                        ForEach(Theme.all) { theme in Text(theme.name).tag(theme.id) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
                Divider()
            }
            CommandMenu("Calendar") {
                Button("New Event") { model.newEvent() }.disabled(modalBlocked || !model.calendarIsOn)
                Button("Today") { model.show(.calendar); model.calendar.showToday() }.disabled(modalBlocked || !model.calendarIsOn)
                Button("Previous") { model.show(.calendar); model.calendar.step(-1) }
                    .keyboardShortcut("[", modifiers: .command)
                    .disabled(modalBlocked || !model.calendarIsOn)
                Button("Next") { model.show(.calendar); model.calendar.step(1) }
                    .keyboardShortcut("]", modifiers: .command)
                    .disabled(modalBlocked || !model.calendarIsOn)
                Divider()
                Menu("Calendars") {
                    ForEach(model.calendar.calendars) { info in
                        Toggle(info.title, isOn: Binding(get: { !model.calendar.isHidden(info) }, set: { _ in model.calendar.toggle(info) }))
                    }
                }
                .disabled(modalBlocked || model.calendar.calendars.isEmpty)
            }
            CommandGroup(replacing: .help) {
                Button("Keyboard Shortcuts") { if !model.keysOpen { model.toggleKeys() } }
                    .disabled(model.setup != nil)
                Divider()
                Button("Restart First-Time Setup…") { model.restartFTUE() }
                    .disabled(requiredFTUE || model.commandOpen || model.keysOpen)
            }
        }
        // Every account: list, rename, colour, remove, and add Gmail, Outlook or IMAP. Its own small window; what changes here reaches
        // the main window without a relaunch. The demo's window reaches nothing outside the app.
        Window("Mail Accounts", id: MailAccountsWindow.id) {
            MailAccountsView(model: model.accountsSettingsModel() ?? Self.accountsModel(app: model))
                .inked()
                .environment(\.theme, model.themeID)
                .environment(\.accentHex, model.accentHex)
                .environment(\.themeColours, model.themeColours)
                .environment(\.look, model.preferences.look)
                .background(ThemeWindowAppearance(dark: ThemeWindowAppearance.asked(theme: model.theme, look: model.preferences.look)))
        }
        .windowResizability(.contentSize)
    }
}

extension WoozyMailApp {
    /// The live window works on ~/.woozy-mail; the demo's on a folder of its own that nothing else reads.
    @MainActor
    static func accountsModel(app: AppModel) -> MailAccountsModel {
        guard CommandLine.arguments.contains("--demo") else {
            return MailAccountsModel(home: MailHome.url(), services: .live(home: MailHome.url(), app: app))
        }
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-mail-demo-accounts", isDirectory: true)
        return MailAccountsModel(home: home, passwords: InMemoryPasswordStore(), services: .offline(home: home))
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// The app's model, so quitting can send what is waiting first.
    @MainActor static weak var model: AppModel?
    /// The longest quitting waits for what is pending before it goes anyway.
    static let flushCap: Duration = .seconds(10)

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Run straight from the build folder it isn't a bundle, so it has to ask to be a regular app with a Dock icon.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        // The to-do bar comes with the app: started here unless it is switched off, a stand-alone Woozy Todo owns the pill, or this is
        // the demo or a test. A copy left running from before an update is replaced.
        MainActor.assumeIsolated { TodoBarLauncher.shared.apply() }
    }

    /// Closing the window keeps the app running, so a held send, an archive's Undo time and the drafts all carry on. A click on
    /// the Dock icon opens the window again.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Opens the window again, set by the window itself once it has shown.
    @MainActor static var reopen: (() -> Void)?

    /// A click on the Dock icon with the window closed opens it again, here rather than leaving it to the system.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainActor.assumeIsolated {
            guard !flag, let reopen = Self.reopen else { return true }
            reopen()
            return false
        }
    }

    /// Quit waits for what is pending (held sends first, then archives, then calendar deletes and writes), for at most ten
    /// seconds. A send that fails is kept in the drafts file.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated {
            guard let model = Self.model else { return .terminateNow }
            model.rememberState()
            model.snippets.flush()
            model.calendarSets.flush()
            guard model.hasPending || model.hasDatabaseTasksExport else {
                model.saveDraftsNow()
                model.handledStore?.flush()
                return .terminateNow
            }
            Task { @MainActor in
                await AppModel.run(within: Self.flushCap) {
                    await model.flushPending()
                    await model.flushTasksExport()
                }
                model.saveDraftsNow()
                model.handledStore?.flush()
                NSApp.reply(toApplicationShouldTerminate: true)
            }
            return .terminateLater
        }
    }
}

/// Reads key presses before the window does. Letters and arrows go to a text field when one has focus; Esc, Command-K, Command-R and
/// Command-Return always reach the model; Command-Z only while an archive can be undone.
@MainActor
final class KeyMonitor {
    static let shared = KeyMonitor()
    private var token: Any?
    private weak var model: AppModel?

    /// True when the event targets the visible key main window rather than a sheet, NSPanel (Quick Look / Open / Save / Print),
    /// popover, child window, or secondary window such as Mail Accounts.
    static func isMainWindow(_ window: NSWindow) -> Bool {
        guard window.isVisible, window.isKeyWindow else { return false }
        if window.isSheet || window is NSPanel { return false }
        if NSStringFromClass(type(of: window)).contains("Popover") { return false }
        if window.parent != nil { return false }
        if window.frameAutosaveName == "WoozyMailMain" { return true }
        if NSApp.windows.contains(where: { $0.frameAutosaveName == "WoozyMailMain" }) { return false }
        return window.canBecomeMain && window.title != "Mail Accounts"
    }

    func install(model: AppModel) {
        self.model = model
        guard token == nil else { return }
        token = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let model = self.model,
                  let window = event.window, Self.isMainWindow(window),
                  let key = Self.key(for: event) else { return event }
            let typing = window.firstResponder is NSText
            return model.handle(key, typing: typing) ? nil : event
        }
    }

    static func key(for event: NSEvent) -> AppModel.Key? {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""
        let isReturn = event.keyCode == 36 || event.keyCode == 76
        if flags == [.command, .shift], isReturn { return .commandShiftReturn }
        if flags == .command {
            if isReturn { return .commandReturn }
            switch chars {
            case "k": return .commandK
            case "r": return .commandR
            case "z": return .commandZ
            case "f": return .commandF
            case "d": return .commandD
            case "[": return .commandLeftBracket
            case "]": return .commandRightBracket
            default: return nil
            }
        }
        // ? is Shift-/: the one shifted key the app answers.
        if flags == .shift, event.keyCode == 44 || event.charactersIgnoringModifiers == "?" { return .question }
        guard flags.isEmpty else { return nil }
        switch event.keyCode {
        case 126: return .up
        case 125: return .down
        case 53: return .escape
        case 123: return .left
        case 124: return .right
        case 51, 117: return .delete
        default: break
        }
        if isReturn { return .returnKey }
        switch chars {
        case "j": return .j
        case "k": return .k
        case "t": return .t
        case "r": return .r
        case "e": return .e
        case "n": return .n
        case "d": return .d
        case "w": return .w
        case "m": return .m
        case "s": return .s
        case "u": return .u
        case "f": return .f
        case "b": return .b
        case "l": return .l
        case "h": return .h
        case "/": return .slash
        case "1": return .one
        case "2": return .two
        case "3": return .three
        case "4": return .four
        default: return nil
        }
    }
}

/// Hands the app delegate a way to open the main window, so a Dock click can bring it back after it was closed.
private struct ReopenHook: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Color.clear.onAppear { AppDelegate.reopen = { [openWindow] in openWindow(id: "main") } }
    }
}
