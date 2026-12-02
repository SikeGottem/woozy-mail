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
    @ObservationIgnored private var watch: NSKeyValueObservation?
    /// False while a check is already under way.
    private(set) var canCheck = false

    /// Nil when this launch should not check for updates.
    static func start(arguments: [String] = CommandLine.arguments, bundle: Bundle = .main) -> Updates? {
        isWanted(arguments: arguments, feed: bundle.object(forInfoDictionaryKey: "SUFeedURL")) ? Updates() : nil
    }

    private init() {
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        canCheck = controller.updater.canCheckForUpdates
        watch = controller.updater.observe(\.canCheckForUpdates, options: [.new]) { [weak self] updater, _ in
            let can = updater.canCheckForUpdates
            Task { @MainActor in self?.canCheck = can }
        }
    }

    func checkNow() { controller.checkForUpdates(nil) }
}

/// The app menu's Check for updates… item, right after About. Absent when there is no updater.
struct UpdateCommands: Commands {
    let updates: Updates?

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            if let updates {
                Button(Verb.checkForUpdates) { updates.checkNow() }
                    .disabled(!updates.canCheck)
            }
        }
    }
}
