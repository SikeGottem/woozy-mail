// The --liveshot <directory> mode: stages each screen on sample mail in a real window and captures that window with screencapture, so Liquid Glass, scroll views and text fields show as they really draw. For review only.
import AppKit
import SwiftUI
import WoozyMailCore

/// Unlike `--snapshot`, this needs a logged-in screen and Screen Recording permission for whatever launched it. Windows open one
/// at a time behind every other window and never take focus, so they don't interrupt whoever is using the Mac. `WOOZY_MAIL_SNAPSHOT_ONLY=<names>` stages just those (commas, and a trailing * for a prefix).
@MainActor
func runLiveShots(to directory: URL) async -> Int32 {
    do {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    } catch {
        FileHandle.standardError.write(Data("could not make \(directory.path): \(error.localizedDescription)\n".utf8))
        return 1
    }
    NSApp.setActivationPolicy(.accessory)
    let only = ProcessInfo.processInfo.environment["WOOZY_MAIL_SNAPSHOT_ONLY"]
    var written = 0
    for test in stageCases() where stageCaseMatches(test.name, only) {
        let service = SampleMailService(scenario: test.scenario, now: snapshotNow, draftDelay: .zero, accountErrors: test.errors)
        let sampleCalendar = SampleCalendarSource(now: snapshotNow)
        let model = AppModel(service: service, calendar: CalendarModel(source: sampleCalendar, clock: { snapshotNow }),
                             tasks: TasksModel(source: SampleTaskList(now: snapshotNow, calendar: sampleCalendar, earlier: test.earlierTasks, pile: test.piledTasks), clock: { snapshotNow }),
                             projects: await test.projects?() ?? ProjectsModel(source: SampleProjects(now: snapshotNow), planner: SampleProjectPlanner(), clock: { snapshotNow }), clock: { snapshotNow })
        await model.calendar.refresh()
        await model.tasks.refresh()
        // Each case says when a draft is written, so the empty reply pane can still be shown.
        model.autoDraft = false
        // Off until it is turned on, as in the app itself. Home's own cases turn it on.
        model.showsHome = false
        model.setTheme(stageTheme(test))
        model.setAccent(test.accent ?? ProcessInfo.processInfo.environment["WOOZY_MAIL_ACCENT"])
        // `WOOZY_MAIL_LOOK=serif,larger,square,dark`: every screen wearing Settings' Look choices, by their kept names.
        model.preferences.wearLook(ProcessInfo.processInfo.environment["WOOZY_MAIL_LOOK"])
        model.apply(service.current)

        let size = NSSize(width: test.width, height: test.height ?? 800)
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: 80, y: 80), size: size),
                              styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: test.dark ? .darkAqua : .aqua)
        // `WOOZY_MAIL_COLOURS=background,panels,text,accent` (hex each, "-" to skip one) pictures a theme in colours of one's own.
        if let asked = ProcessInfo.processInfo.environment["WOOZY_MAIL_COLOURS"] {
            let hexes = asked.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            let dark = test.dark || Theme.named(model.themeID).alwaysDark
            for (role, hex) in zip(ThemeColours.Role.allCases, hexes) where hex != "-" { model.setThemeColour(role, hex, dark: dark) }
        }
        let panes = PaneStore()
        for (boundary, width) in test.paneWidths { panes.set(boundary, to: width) }
        panes.showsHints = !test.paneWidths.isEmpty
        window.contentView = NSHostingView(rootView: RootView(model: model, panes: panes).environment(\.forceIncreaseContrast, test.contrast)
            .environment(\.homeHoverOff, true))
        window.setContentSize(size)
        // Stay out of the way: sit under every normal window, at the back, and never take the mouse or the keyboard.
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.normalWindow)) - 1)
        window.ignoresMouseEvents = true
        window.orderBack(nil)

        // Drive after the window is up, so scroll-to and focus changes have a view to act on.
        try? await Task.sleep(for: .milliseconds(250))
        await test.drive(model, service)
        if !test.keepsSnapshot { model.apply(service.current) }
        try? await Task.sleep(for: .milliseconds(900))

        let url = directory.appendingPathComponent("\(test.name).png")
        let capture = Process()
        capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        capture.arguments = ["-x", "-o", "-l", "\(window.windowNumber)", url.path]
        do {
            try capture.run()
            capture.waitUntilExit()
        } catch {
            FileHandle.standardError.write(Data("screencapture failed for \(test.name): \(error.localizedDescription)\n".utf8))
        }
        window.close()
        if FileManager.default.fileExists(atPath: url.path) {
            written += 1
        } else {
            FileHandle.standardError.write(Data("no capture for \(test.name)\n".utf8))
        }
    }
    written += await liveShotMailAccounts(to: directory, only: only)
    print("captured \(written) live windows to \(directory.path)")
    return written > 0 ? 0 : 1
}
