// Entry point: runs the hidden --snapshot renderer when asked, otherwise starts the menu bar floating panel app.
import AppKit

if let options = SnapshotOptions.parse(CommandLine.arguments) {
    exit(MainActor.assumeIsolated { runSnapshot(options) })
}

let application = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
application.delegate = delegate
application.run()
