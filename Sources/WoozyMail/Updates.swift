// Automatic updates with Sparkle: the updater that checks the feed in Info.plist once a day, and the Check for updates… menu item.
import Foundation
import Observation
import Sparkle
import SwiftUI

/// Sparkle's standard updater, started at launch. Only the packaged app has one, because only its Info.plist names a feed
/// (SUFeedURL): a build run from its folder and the tests never touch the network for updates, and neither do the demo or snapshots.
@MainActor
@Observable
final class Updates {
    /// Whether this launch should check for updates at all.
    static func isWanted(arguments: [String], feed: Any?) -> Bool {
        guard let feed = feed as? String, !feed.isEmpty else { return false }
        return !arguments.contains("--demo") && !arguments.contains("--snapshot") && !arguments.contains("--liveshot")
    }

    @ObservationIgnored private let controller: SPUStandardUpdaterController
    @ObservationIgnored private let driver: DriverDelegate
    @ObservationIgnored private var watch: NSKeyValueObservation?
    /// False while a check is already under way.
    private(set) var canCheck = false
    /// The version found by a check the person did not ask for, until they have looked at it. The window shows it as a
    /// button, because Sparkle may hold its own window back until the app is next brought forward.
    private(set) var offered: String?
    /// Told each time `offered` changes, so the window can show or drop its button.
    @ObservationIgnored var onOffer: (String?) -> Void = { _ in }

    /// Nil when this launch should not check for updates.
    static func start(arguments: [String] = CommandLine.arguments, bundle: Bundle = .main) -> Updates? {
        isWanted(arguments: arguments, feed: bundle.object(forInfoDictionaryKey: "SUFeedURL")) ? Updates() : nil
    }

    private init() {
        let driver = DriverDelegate()
        self.driver = driver
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: driver, userDriverDelegate: driver)
        canCheck = controller.updater.canCheckForUpdates
        watch = controller.updater.observe(\.canCheckForUpdates, options: [.new]) { [weak self] updater, _ in
            let can = updater.canCheckForUpdates
            Task { @MainActor in self?.canCheck = can }
        }
        driver.offer = { [weak self] version in
            Task { @MainActor in
                guard let self, self.offered != version else { return }
                self.offered = version
                self.onOffer(version)
            }
        }
        // Sparkle's own timer waits a full interval after the first launch before it looks. Looking as the app opens as well
        // means someone who opens it the day a version comes out is offered it then; Sparkle shows what it finds this soon
        // after launch at once, in front.
        if controller.updater.automaticallyChecksForUpdates { controller.updater.checkForUpdatesInBackground() }
    }

    /// Installs an update that is already downloaded and reopens the app; else looks for one, or brings one already found
    /// to the front.
    func checkNow() {
        if let install = driver.install { install() } else { controller.checkForUpdates(nil) }
    }
}

/// Hears from Sparkle when a check nobody asked for finds a version, and when that version has been looked at or the check ends.
private final class DriverDelegate: NSObject, SPUStandardUserDriverDelegate, SPUUpdaterDelegate {
    /// Installs the downloaded update and reopens the app. Set once an update is waiting for the app to quit.
    var install: (() -> Void)?

    /// An update came down by itself and will go in when the app quits. Sparkle says nothing about it, so someone who
    /// leaves the app open never hears: the window's button offers it, and installs it at once.
    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem, immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
        install = immediateInstallHandler
        offer(item.displayVersionString)
        return true
    }

    /// Called with the version found, or nil once it has had the person's attention.
    var offer: (String?) -> Void = { _ in }

    var supportsGentleScheduledUpdateReminders: Bool { true }

    /// Sparkle shows its window itself only when it would do so at once and in front (just after launch). Otherwise it would
    /// wait for the app to be brought forward again, which may be hours: the window's button offers the version instead.
    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool {
        immediateFocus
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        if !state.userInitiated, !handleShowingUpdate { offer(update.displayVersionString) }
    }

    func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) { if install == nil { offer(nil) } }

    func standardUserDriverWillFinishUpdateSession() { if install == nil { offer(nil) } }
}

/// What the app menu's item and the window's button do with the updater.
extension Updates {
    /// The words on the window's button.
    static func buttonTitle(_ version: String) -> String { "Update to \(version)" }
}

/// The app menu's Check for updates… item, right after About. Absent when there is no updater.
struct UpdateCommands: Commands {
    let updates: Updates?

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            if let updates {
                Button(Verb.checkForUpdates) { updates.checkNow() }
                    .disabled(!updates.canCheck && updates.offered == nil)
            }
        }
    }
}
