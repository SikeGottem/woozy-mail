// App lifecycle: settings domain, panel, menu bar item, hotkey, refresh timers, wake and terminate handling, and the test-only demo.
import AppKit
import Carbon
import WoozyTodoCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var model: PanelModel!
    private var controller: PanelController!
    /// Nil on a logged test instance, which leaves no trace in the menu bar or in the bundle's own preferences.
    private var statusItem: NSStatusItem?
    private var keepOpenItem: NSMenuItem?
    private var hotkeyLostItem: NSMenuItem!
    private var hotKeys: HotKeyHolder?
    private var settingsWindow: SettingsWindowController?
    private var timers: [Timer] = []
    private var observers: [NSObjectProtocol] = []
    private var demo: DemoRunner?
    private var testActivity: NSObjectProtocol?
    private var signalSources: [DispatchSourceSignal] = []
    private var instanceLock: InstanceLock?
    private var lastDay = ""
    private let environment = ProcessInfo.processInfo.environment
    private lazy var clock = PanelClock()
    /// The optional Python engine. Most Macs that have the to-do bar through Woozy Mail don't have it, and the panel works without it.
    private let engine = EngineCommands()

    /// The copy inside Woozy Mail keeps out of the way of a stand-alone Woozy Todo, running or installed, so that one carries on as it was.
    /// A test instance has its own database and lock, so it never stands down.
    private func standaloneOwnsThePill() -> Bool {
        guard Bundle.main.bundleIdentifier == TodoBar.bundleID, environment["WOOZY_TODO_DB"] == nil else { return false }
        let running = NSWorkspace.shared.runningApplications.map {
            RunningApp(pid: $0.processIdentifier, bundleID: $0.bundleIdentifier, executableName: $0.executableURL?.lastPathComponent,
                       bundlePath: $0.bundleURL?.path)
        }
        let agent = FileManager.default.fileExists(atPath: TodoBar.standaloneAgentURL().path)
        return standaloneTodoPresent(running: running, agentInstalled: agent)
    }

    /// A test instance can never overwrite his saved position: any WOOZY_TODO_DB override gets its own defaults domain.
    private var settingsDomain: String? {
        if let suite = environment["WOOZY_TODO_DEFAULTS_SUITE"], !suite.isEmpty { return suite }
        return environment["WOOZY_TODO_DB"] != nil ? "com.woozy.todo-panel.dev" : nil
    }

    /// A launch-loop or capture run: a test database and a log to say what it printed.
    private var logsForTest: Bool {
        environment["WOOZY_TODO_DB"] != nil && !(environment["WOOZY_TODO_TEST_LOG"] ?? "").isEmpty
    }

    private func settingsStore() -> UserDefaults {
        settingsDomain.flatMap { UserDefaults(suiteName: $0) } ?? .standard
    }

    /// One panel per database and settings domain. A second copy would draw a second pill and fight over the hotkey, so it leaves quietly,
    /// and never touches the one already running. A test instance with its own database or domain has its own lock.
    private func claimInstance(_ database: URL) -> Bool {
        let lock = InstanceLock(database: database, domain: settingsDomain ?? "standard")
        guard lock.acquire() else { return false }
        instanceLock = lock
        return true
    }

    /// What the helper-down note promises. Only his real instance, and never a test one, which has no business with launchd, and only
    /// where the engine is installed at all.
    private func startHelperIfStopped() {
        guard environment["WOOZY_TODO_DB"] == nil, engine.isInstalled else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = helperStartArguments(uid: getuid())
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        // Off the main thread, so launch to content doesn't wait on it.
        DispatchQueue.global(qos: .utility).async { try? process.run() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        startHelperIfStopped()
        return true
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // First of all, so the copy inside Woozy Mail touches nothing (not even the engine's agent) where a stand-alone install owns the pill.
        if standaloneOwnsThePill() {
            NSLog("woozy-todo: a stand-alone Woozy Todo is installed or running, so the copy inside Woozy Mail is leaving")
            exit(0)
        }
        // Before the instance check: opening a second copy is how he'd follow the note, and it's still the request.
        startHelperIfStopped()
        guard claimInstance(TodoDatabase.defaultURL()) else {
            NSLog("woozy-todo: already running for this database, so this copy is leaving")
            exit(0)
        }
        NSApp.setActivationPolicy(.accessory)
        installMainMenu()
        watchForTermination()
        // Test instances can force an appearance for contrast captures.
        if environment["WOOZY_TODO_DB"] != nil, let forced = environment["WOOZY_TODO_APPEARANCE"] {
            NSApp.appearance = NSAppearance(named: forced == "light" ? .aqua : .darkAqua)
        }
        let databaseURL = TodoDatabase.defaultURL()
        // A new Mac has no database yet. Making it here means the first thing anyone sees is a working list, never an error.
        // Only where the engine has never run: anywhere else a missing file is another tool putting it back.
        if TodoDatabase.mayCreateImplicitly() { _ = try? TodoDatabase(url: databaseURL).createIfMissing() }
        let service = TodoService(database: TodoDatabase(url: databaseURL))
        // The only plan source on this path. Sample data exists only in the --snapshot renderer, which exits before reaching here.
        // Without the engine there is no plan to read and nothing to run: the list, dates, repeats, subtasks and the sticky all work on
        // the database alone, and the engine's own controls (Start in Claude, blocks, approvals) aren't drawn.
        let engineHere = engine.isInstalled
        model = PanelModel(service: service, planSource: FilePlanSource(database: databaseURL, engineInstalled: engineHere),
                           planActions: engineHere ? engine : NoPlanActions())
        model.startsInClaude = engineHere
        model.hasEngine = engineHere
        if AppleCaptureReader.isAvailable {
            model.captureReader = AppleCaptureReader()
            AppleCaptureReader.prewarm()
        }
        model.isSample = false
        model.liveFloor = SystemClock.lastWakeOrBoot()
        // What the pill showed, kept locally for the week's look back. Never on the --snapshot path, which exits before here.
        model.pillLog = PillStateLog(url: PillStateLog.defaultURL())
        model.pillLog?.marker("launch")
        // The sticky journal (sticky/<day>.md), beside state.json by the same rule. Opened off the main actor; written only when he changes it.
        model.sticky.attach(home: StickyJournal.defaultHome())
        let settings = settingsStore()
        // Which parents he has folded is his own preference, kept with the panel's other settings and never in the database.
        model.preferences = settings
        model.refreshFlag = EngineRefreshFlag(planURL: FilePlanSource.defaultURL())
        controller = PanelController(model: model, settings: settings)
        model.requestSettings = { [weak self] in self?.showSettings() }
        controller.preferences.onChange { [weak self] old, new in self?.preferencesChanged(from: old, to: new) }
        applyAppearance(controller.preferences.values.appearance, launch: true)
        // A hidden item is a preference macOS writes to the bundle's domain, where it would hide his real one. So a test run has no item at all.
        if !logsForTest { setUpStatusItem() }
        model.onCountChange = { [weak self] count in self?.showCount(count) }
        registerHotKey()

        if environment["WOOZY_TODO_DB"] != nil {
            // Its clicks never reach his clipboard.
            let pasteboard = NSPasteboard(name: NSPasteboard.Name("com.woozy.todo-panel.test"))
            model.copier = { text in
                pasteboard.clearContents()
                pasteboard.setString(text, forType: .string)
                NSLog("woozy-todo: copied \(text)")
            }
            // Off-screen, App Nap would stretch the 2 s poll out of all recognition, and the run wouldn't be testing what he runs.
            testActivity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated], reason: "Test instance")
        }
        // A test instance can say what it printed, for the launch loop.
        if logsForTest, let log = environment["WOOZY_TODO_TEST_LOG"] {
            FileManager.default.createFile(atPath: log, contents: nil)
            let handle = FileHandle(forWritingAtPath: log)
            model.testLog = { line in
                _ = try? handle?.seekToEnd()
                try? handle?.write(contentsOf: Data("\(line)\n".utf8))
            }
        }
        // A launch whose first read leaves the tutorial at its first step opens the list, with the caret in the field, so the welcome is
        // seen without anyone having to find the pill. However the database was made. A logged test instance never opens on its own.
        if !logsForTest {
            model.onTutorialFirstStepAtLaunch = { [weak self] in
                self?.controller.openByClick()
                self?.controller.focusCapture()
            }
        }
        Task { await model.refresh() }
        controller.start()
        schedule(every: 30) { [weak self] in
            guard let self else { return }
            // didBecomeActive rarely fires for an accessory app, so this is what notices the other app letting go.
            self.retryHotKeyIfLost()
            let today = self.clock.longDay(Date())
            if !self.lastDay.isEmpty, today != self.lastDay {
                self.lastDay = today
                Task { await self.model.clockTick(dayChanged: true) }
            } else {
                Task { await self.model.pollForChanges() }
            }
        }
        schedule(every: 2) { [weak self] in Task { await self?.model.pollForChanges() } }
        scheduleMinuteTick()

        let reduceMotion = NSWorkspace.accessibilityDisplayOptionsDidChangeNotification
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: reduceMotion, object: nil, queue: .main) { _ in
            if ProcessInfo.processInfo.environment["WOOZY_TODO_REDUCE_MOTION"] != "1" {
                Motion.reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            }
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.model.noteWake()
                self.model.requestEngineRefresh()
                self.retryHotKeyIfLost()
                Task { await self.model.refresh(cause: .firstLoad) }
            }
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.model.noteSleep() }
        })
        // The display waking or the screen unlocking without a system sleep: he may have been away, so a running timer stops being live.
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.model.noteScreenAway() }
        })
        observers.append(DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.model.noteScreenAway() }
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.model.noteScreenBack() }
        })
        observers.append(DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.model.noteScreenBack() }
        })
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.retryHotKeyIfLost() }
        })

        // A test instance logs what it would open, so a run can never reach the real Claude app or Terminal.
        if environment["WOOZY_TODO_DB"] != nil, let log = environment["WOOZY_TODO_OPEN_LOG"], !log.isEmpty {
            let refuseLinks = environment["WOOZY_TODO_OPEN_FAIL_LINKS"] == "1"
            model.opener = { url in
                let line = "\(url.absoluteString)\n"
                if let handle = FileHandle(forWritingAtPath: log) {
                    _ = try? handle.seekToEnd()
                    try? handle.write(contentsOf: Data(line.utf8))
                    try? handle.close()
                } else {
                    try? Data(line.utf8).write(to: URL(fileURLWithPath: log))
                }
                return !(refuseLinks && url.scheme == "claude")
            }
        }
        // Test-only frame and stall log for the performance harness (Scripts/perf-harness.py). Nothing starts without both variables.
        FrameProbe.startIfRequested()
        if environment["WOOZY_TODO_DB"] != nil, let steps = DemoRunner.requestedSteps() {
            let runner = DemoRunner(model: model, controller: controller, steps: steps)
            demo = runner
            runner.start()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.sticky.saveBeforeQuit()
        model.flushDelayed()
    }

    /// launchd and `kill` end the app with a signal, which skips applicationWillTerminate. An "Added to Later" already on show must not be lost to one.
    /// SIGKILL can't be caught, so a hold still running then is lost.
    private func watchForTermination() {
        for number in [SIGTERM, SIGINT] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { [weak self] in
                MainActor.assumeIsolated { self?.terminateFromSignal() }
            }
            source.resume()
            signalSources.append(source)
        }
    }

    private func terminateFromSignal() {
        // A wedged main thread never gets here at all. This covers a write stuck past its 3 s busy timeout.
        DispatchQueue.global().asyncAfter(deadline: .now() + 6) { _exit(0) }
        model.flushDelayed()
        NSApp.terminate(nil)
    }

    private func registerHotKey() {
        var keyCode = kVK_Space
        var modifiers = optionKey
        // A test instance uses a separate combination so it never fights his real Option-Space.
        if environment["WOOZY_TODO_DB"] != nil, environment["WOOZY_TODO_TEST_HOTKEY"] != nil {
            // "2" is a second test combination, for a run that needs the first one held by another instance.
            keyCode = environment["WOOZY_TODO_TEST_HOTKEY"] == "2" ? kVK_ANSI_L : kVK_ANSI_K
            modifiers = controlKey | optionKey | shiftKey
        }
        let holder = hotKeys ?? HotKeyHolder { [weak self] in
            HotKey(keyCode: keyCode, modifiers: modifiers) { self?.controller.hotkeyPressed() }
        }
        hotKeys = holder
        holder.apply(enabled: controller.preferences.values.optionSpace)
        syncHotkeyNotes()
        if environment["WOOZY_TODO_DB"] != nil, let status = holder.token?.status { NSLog("woozy-todo: hotkey status \(status)") }
    }

    private func syncHotkeyNotes() {
        model.hotkeyTaken = hotKeys?.taken ?? false
        hotkeyLostItem?.isHidden = !model.hotkeyTaken
    }

    /// Whatever held the combination may have let go. Costs nothing while the hotkey is ours, or switched off.
    func retryHotKeyIfLost() {
        guard model.hotkeyTaken else { return }
        hotKeys?.retryIfTaken(enabled: controller.preferences.values.optionSpace)
        syncHotkeyNotes()
    }

    /// A Settings switch changed: the panel and pill follow it at once, and so do the shortcut, the appearance and the menu.
    private func preferencesChanged(from old: PreferenceValues, to new: PreferenceValues) {
        model.preferencesChanged(from: old, to: new)
        if old.optionSpace != new.optionSpace { registerHotKey() }
        if old.appearance != new.appearance { applyAppearance(new.appearance, launch: false) }
        keepOpenItem?.state = new.keepOpen ? .on : .off
    }

    /// Match system leaves the window appearance to the Mac. A test instance's forced appearance stays unless he chooses one.
    private func applyAppearance(_ choice: AppearanceChoice, launch: Bool) {
        switch choice {
        case .system: if !launch { NSApp.appearance = nil }
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    /// An accessory app shows no menu bar, but the main menu still answers key equivalents while the app is active: Command-comma from the Settings window.
    private func installMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        let settings = NSMenuItem(title: "Settings\u{2026}", action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        appMenu.addItem(settings)
        appItem.submenu = appMenu
        main.addItem(appItem)
        NSApp.mainMenu = main
    }

    func showSettings() {
        if settingsWindow == nil {
            settingsWindow = SettingsWindowController(preferences: controller.preferences, themes: controller.themes, model: model)
        }
        settingsWindow?.show()
    }

    func menuWillOpen(_ menu: NSMenu) {
        retryHotKeyIfLost()
        keepOpenItem?.state = controller.keepOpen ? .on : .off
    }

    private func schedule(every seconds: TimeInterval, _ work: @escaping @MainActor () -> Void) {
        let timer = Timer(timeInterval: seconds, repeats: true) { _ in MainActor.assumeIsolated { work() } }
        timer.tolerance = seconds * 0.1
        RunLoop.main.add(timer, forMode: .common)
        timers.append(timer)
    }

    /// One tick at each minute boundary. Clock text changes without animation; a new day also skips animation.
    private func scheduleMinuteTick() {
        lastDay = clock.longDay(Date())
        let now = Date()
        let next = Date(timeIntervalSinceReferenceDate: (now.timeIntervalSinceReferenceDate / 60).rounded(.up) * 60)
        let timer = Timer(fire: next, interval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let today = self.clock.longDay(Date())
                let changed = today != self.lastDay
                self.lastDay = today
                Task { await self.model.clockTick(dayChanged: changed) }
            }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        timers.append(timer)
    }

    private func setUpStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        // Clears a hidden preference an older test run may have left behind in this domain. Already visible, it writes nothing there.
        if !item.isVisible { item.isVisible = true }
        statusItem = item
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "checklist", accessibilityDescription: "Woozy Todo")
            button.imagePosition = .imageLeading
        }
        showCount(0)
        let menu = NSMenu()
        // The glyph says what the hotkey is. Outside this menu the Carbon hotkey is what answers it.
        let show = NSMenuItem(title: "Show", action: #selector(showPanel), keyEquivalent: " ")
        show.keyEquivalentModifierMask = [.option]
        show.target = self
        menu.addItem(show)
        let keepOpen = NSMenuItem(title: "Keep panel open", action: #selector(toggleKeepOpen), keyEquivalent: "")
        keepOpen.target = self
        keepOpen.state = controller.keepOpen ? .on : .off
        keepOpenItem = keepOpen
        menu.addItem(keepOpen)
        let settings = NSMenuItem(title: "Settings\u{2026}", action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)
        hotkeyLostItem = NSMenuItem(title: "Option-Space is taken by another app", action: nil, keyEquivalent: "")
        hotkeyLostItem.isEnabled = false
        hotkeyLostItem.isHidden = !model.hotkeyTaken
        menu.addItem(hotkeyLostItem)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit Woozy Todo", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        menu.autoenablesItems = false
        menu.delegate = self
        item.menu = menu
    }

    /// For the test harness: what the menu bar item is showing right now.
    var statusItemReport: String {
        guard let item = statusItem, let button = item.button else { return "none" }
        return "visible=\(item.isVisible) glyph=\(button.image != nil) title=\(button.title.trimmingCharacters(in: .whitespaces))"
    }

    /// The number is open Today tasks and nothing else, and says so to a pointer and to VoiceOver.
    private func showCount(_ count: Int) {
        guard let button = statusItem?.button else { return }
        // Zero says nothing the icon doesn't, and before the first read it would be a number nothing has checked.
        let title = statusItemTitle(count: count)
        button.title = title
        button.imagePosition = title.isEmpty ? .imageOnly : .imageLeading
        let words = count == 1 ? "1 task open in Today" : "\(count) tasks open in Today"
        button.toolTip = words
        button.setAccessibilityValue(words)
    }

    @objc private func showPanel() { controller.openByClick() }
    @objc private func openSettings() { showSettings() }
    @objc private func toggleKeepOpen() {
        controller.keepOpen.toggle()
        keepOpenItem?.state = controller.keepOpen ? .on : .off
    }
    @objc private func quit() { NSApp.terminate(nil) }
}
