// The Settings window: a standard titled macOS window that an accessory app can still bring to the front and type into.
import AppKit
import SwiftUI
import WoozyTodoCore

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private(set) var window: NSWindow?
    private let preferences: Preferences
    private let themes: ThemeStore
    private let model: PanelModel

    init(preferences: Preferences, themes: ThemeStore, model: PanelModel) {
        self.preferences = preferences
        self.themes = themes
        self.model = model
        super.init()
    }

    /// Brings it up, creating it the first time. The app has no Dock icon, so it also has to make itself active, or the window opens
    /// behind whatever he was using and can't take keys.
    func show() {
        let window = window ?? makeWindow()
        self.window = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> NSWindow {
        let view = SettingsView(preferences: preferences, themes: themes, model: model, openStateFolder: { [weak self] in self?.openStateFolder() })
        let hosting = NSHostingController(rootView: view)
        let window = SettingsWindow(contentViewController: hosting)
        window.title = "Settings"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 560, height: 700))
        window.contentMinSize = NSSize(width: 540, height: 480)
        window.center()
        window.setFrameAutosaveName("WoozyTodoSettings")
        window.delegate = self
        return window
    }

    private func openStateFolder() {
        let folder = FilePlanSource.defaultURL().deletingLastPathComponent()
        // A test instance only says what it would open.
        if ProcessInfo.processInfo.environment["WOOZY_TODO_DB"] != nil {
            NSLog("woozy-todo: would open \(folder.path)")
            return
        }
        // Without the engine nothing may have made it yet, and opening a folder that isn’t there would do nothing at all.
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }
}

/// Always able to take keys, whatever the app's activation policy.
final class SettingsWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    /// Command-W closes it, as in any window.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, event.charactersIgnoringModifiers == "w" {
            performClose(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}
