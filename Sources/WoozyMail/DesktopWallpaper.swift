// Finds the picture on the Mac's desktop so Home can lie on it: the wallpaper file macOS reports, or, for an Aerial, its still.
import AppKit
import Foundation

/// Where the desktop's picture is. macOS reports the file for an ordinary picture wallpaper. For an Aerial (a moving wallpaper)
/// it reports a stand-in, so the Aerial's own small still is looked up in the wallpaper settings, which is not a documented
/// place: when it isn't there or can't be read, the answer is nil and Home keeps its colours.
enum DesktopWallpaper {
    /// What macOS reports when the wallpaper is not a plain picture file.
    static let standIn = "/System/Library/CoreServices/DefaultDesktop.heic"
    static let aerials = "com.apple.wallpaper.choice.aerials"

    /// The wallpaper settings folder in the person's Library.
    static var settingsFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/com.apple.wallpaper")
    }

    /// The picture to show: the reported file when it is a real picture of the person's; else the chosen Aerial's still; else
    /// the reported stand-in when the settings name no Aerial (the default wallpaper is then what is on the desktop).
    static func picture(reported: URL?, settings: URL = settingsFolder, exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> URL? {
        if let reported, reported.path != standIn, exists(reported) { return reported }
        switch aerialChoice(settings: settings) {
        case .some(let id):
            let still = settings.appendingPathComponent("aerials/thumbnails/\(id).png")
            return exists(still) ? still : nil
        case .none:
            return reported.flatMap { exists($0) ? $0 : nil }
        }
    }

    /// The id of the Aerial the settings name for the desktop, or nil when the desktop is not an Aerial.
    static func aerialChoice(settings: URL) -> String? {
        let index = settings.appendingPathComponent("Store/Index.plist")
        guard let data = try? Data(contentsOf: index),
              let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
        // The desktop shared by every Space and display first, then whatever else names one.
        if let shared = root["AllSpacesAndDisplays"], let id = aerial(in: shared, depth: 0) { return id }
        return aerial(in: root, depth: 0)
    }

    private static func aerial(in node: Any, depth: Int) -> String? {
        guard depth < 8 else { return nil }
        if let dictionary = node as? [String: Any] {
            if dictionary["Provider"] as? String == aerials, let blob = dictionary["Configuration"] as? Data,
               let inner = try? PropertyListSerialization.propertyList(from: blob, format: nil) as? [String: Any],
               let id = inner["assetID"] as? String, id.allSatisfy({ $0.isHexDigit || $0 == "-" }), !id.isEmpty {
                return id
            }
            // Desktop before the screen saver ("Idle"), so a moving screen saver is never taken for the desktop.
            for key in dictionary.keys.sorted(by: { ($0 == "Idle" ? 1 : 0, $0) < ($1 == "Idle" ? 1 : 0, $1) }) where key != "Idle" {
                if let found = dictionary[key].flatMap({ aerial(in: $0, depth: depth + 1) }) { return found }
            }
        } else if let list = node as? [Any] {
            for item in list { if let found = aerial(in: item, depth: depth + 1) { return found } }
        }
        return nil
    }

    /// An Aerial's still shows its light look on the left half and its dark look on the right.
    static func isAerialStill(_ url: URL) -> Bool { url.deletingLastPathComponent().path.hasSuffix("aerials/thumbnails") }

    /// The desktop URL reported by AppKit on the main actor (fast; does not read `Index.plist`).
    @MainActor static func reportedDesktopURL() -> URL? {
        let screen = (NSApp as NSApplication?)?.keyWindow?.screen ?? NSScreen.main
        return screen.flatMap { NSWorkspace.shared.desktopImageURL(for: $0) }
    }

    /// The desktop picture of the screen the app's window is on, as things are now.
    @MainActor static func current() -> URL? {
        picture(reported: reportedDesktopURL())
    }
}
