// Starts, replaces and stops the to-do bar (the Woozy Todo helper inside this app's bundle) as Mail opens and as its View menu switch changes.
import AppKit
import Observation
import WoozyTodoCore

@MainActor
@Observable
final class TodoBarLauncher {
    static let shared = TodoBarLauncher()

    /// Where package-app.sh puts the helper. Run from the build folder there is no bundle, so no helper and nothing to start.
    @ObservationIgnored let helperURL: URL
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let isDemoOrTest: Bool
    /// The View menu's tick. On unless it has been switched off.
    private(set) var isOn: Bool
    @ObservationIgnored private var working = false

    init(bundleURL: URL = Bundle.main.bundleURL, defaults: UserDefaults = .standard,
         arguments: [String] = CommandLine.arguments, environment: [String: String] = ProcessInfo.processInfo.environment) {
        helperURL = bundleURL.appendingPathComponent("Contents/Helpers/Woozy Todo.app")
        self.defaults = defaults
        isDemoOrTest = Self.isDemoOrTest(arguments: arguments, environment: environment) || Self.runningUnderXCTest
        isOn = defaults.object(forKey: TodoBar.enabledKey) as? Bool ?? true
    }

    var helperPresent: Bool { FileManager.default.fileExists(atPath: helperURL.appendingPathComponent("Contents/MacOS/\(TodoBar.executableName)").path) }

    /// The demo, the picture modes, the windowless modes and tests never start the to-do bar.
    nonisolated static func isDemoOrTest(arguments: [String], environment: [String: String]) -> Bool {
        let modes: Set<String> = ["--demo", "--snapshot", "--liveshot", "--smoke", "--calendar-check", "--read-page", "--compare-local", "--outlook-signin"]
        if arguments.contains(where: modes.contains) { return true }
        return environment["XCTestConfigurationFilePath"] != nil || environment["XCTestSessionIdentifier"] != nil
            || environment["XCTestBundlePath"] != nil
    }

    /// SwiftPM's test runner sets none of Xcode's variables, but XCTest is loaded into the process, and never into the app.
    nonisolated static var runningUnderXCTest: Bool { NSClassFromString("XCTestCase") != nil }

    private var needsReconcile = false

    func setOn(_ on: Bool) {
        isOn = on
        defaults.set(on, forKey: TodoBar.enabledKey)
        apply()
    }

    /// As Mail opens and whenever the switch changes. Serializes transitions and re-checks desired state
    /// after each step so rapid toggles never drop the final preference.
    func apply() {
        if working {
            needsReconcile = true
            return
        }
        needsReconcile = false
        let action = todoBarAction(situation())
        switch action {
        case .none, .keep:
            return
        case .stop, .standDown:
            defaults.removeObject(forKey: TodoBar.launchRecordKey)
            guard let running = runningHelper() else { return }
            working = true
            quit(running) { [weak self] in
                guard let self else { return }
                self.working = false
                if self.needsReconcile { self.apply() }
            }
        case .start:
            working = true
            start { [weak self] in
                guard let self else { return }
                self.working = false
                if self.needsReconcile { self.apply() }
            }
        case .replace:
            guard let running = runningHelper() else {
                working = true
                start { [weak self] in
                    guard let self else { return }
                    self.working = false
                    if self.needsReconcile { self.apply() }
                }
                return
            }
            working = true
            quit(running) { [weak self] in
                guard let self else { return }
                // Re-evaluate desired state in case the user toggled it off while quitting.
                guard self.isOn else {
                    self.working = false
                    if self.needsReconcile { self.apply() }
                    return
                }
                self.start { [weak self] in
                    guard let self else { return }
                    self.working = false
                    if self.needsReconcile { self.apply() }
                }
            }
        }
    }

    private func situation() -> TodoBarSituation {
        let apps = NSWorkspace.shared.runningApplications.map(Self.describe)
        let agent = FileManager.default.fileExists(atPath: TodoBar.standaloneAgentURL().path)
        return TodoBarSituation(isDemoOrTest: isDemoOrTest, switchOn: isOn,
                                standalonePresent: standaloneTodoPresent(running: apps, agentInstalled: agent),
                                helperPresent: helperPresent, running: apps.first(where: \.isEmbeddedPanel),
                                record: TodoBarLaunchRecord(stored: defaults.string(forKey: TodoBar.launchRecordKey)),
                                current: identity())
    }

    private static func describe(_ app: NSRunningApplication) -> RunningApp {
        RunningApp(pid: app.processIdentifier, bundleID: app.bundleIdentifier, executableName: app.executableURL?.lastPathComponent,
                   bundlePath: app.bundleURL?.path)
    }

    private func runningHelper() -> NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: TodoBar.bundleID).first
    }

    /// The helper's version, build and the time its binary was written: an update changes at least one, even a rebuild at the same number.
    private func identity() -> TodoBarLaunchRecord.Identity {
        let plist = helperURL.appendingPathComponent("Contents/Info.plist")
        let info = (NSDictionary(contentsOf: plist) as? [String: Any]) ?? [:]
        let binary = helperURL.appendingPathComponent("Contents/MacOS/\(TodoBar.executableName)").path
        let written = ((try? FileManager.default.attributesOfItem(atPath: binary))?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let build = "\(info["CFBundleShortVersionString"] as? String ?? "?") (\(info["CFBundleVersion"] as? String ?? "?")) \(Int(written))"
        return TodoBarLaunchRecord.Identity(build: build, path: helperURL.standardizedFileURL.path)
    }

    private func start(then done: @escaping @MainActor () -> Void = {}) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.addsToRecentItems = false
        configuration.createsNewApplicationInstance = false
        let current = identity()
        NSWorkspace.shared.openApplication(at: helperURL, configuration: configuration) { [weak self] app, error in
            Task { @MainActor in
                guard let self else { return }
                if let app {
                    self.defaults.set(TodoBarLaunchRecord(pid: app.processIdentifier, identity: current).stored, forKey: TodoBar.launchRecordKey)
                } else if let error {
                    NSLog("woozy-mail: the to-do bar didn't start: \(error.localizedDescription)")
                }
                done()
            }
        }
    }

    /// Asks it to quit, so it saves the sticky and anything held for Undo, and only forces it after five seconds.
    private func quit(_ app: NSRunningApplication, then done: @escaping @MainActor () -> Void) {
        app.terminate()
        Task { @MainActor in
            for _ in 0..<50 where !app.isTerminated { try? await Task.sleep(for: .milliseconds(100)) }
            if !app.isTerminated {
                app.forceTerminate()
                try? await Task.sleep(for: .milliseconds(300))
            }
            done()
        }
    }
}
