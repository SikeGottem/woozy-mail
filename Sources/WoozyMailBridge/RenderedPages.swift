// Keeps the last few sanitized email pages, so an open email is not sanitized again each time the mailbox updates.
import Foundation
import WoozyMailCore

/// Holds only what `BodyHTML.render` returned, and only for the exact HTML and choices it was given: anything else is rendered.
struct RenderedPages {
    private struct Entry {
        let messageID: String
        let html: String
        let loadRemoteImages: Bool
        let blockTrackers: Bool
        let result: BodyHTML.RenderResult
        var bytes: Int { html.utf8.count + result.sanitizedHtml.utf8.count }
    }

    /// Oldest use first.
    private var entries: [Entry] = []
    private var bytes = 0
    private static let maxEntries = 40
    private static let maxBytes = 16 * 1024 * 1024
    /// How many pages were really rendered, for the tests.
    private(set) var renders = 0
    var count: Int { entries.count }

    mutating func page(messageID: String, html: String, loadRemoteImages: Bool, blockTrackers: Bool) -> BodyHTML.RenderResult {
        if let index = entries.firstIndex(where: {
            $0.messageID == messageID && $0.loadRemoteImages == loadRemoteImages && $0.blockTrackers == blockTrackers && $0.html == html
        }) {
            let entry = entries.remove(at: index)
            entries.append(entry)
            return entry.result
        }
        renders += 1
        let result = BodyHTML.render(for: html, loadRemoteImages: loadRemoteImages, blockTrackers: blockTrackers)
        let entry = Entry(messageID: messageID, html: html, loadRemoteImages: loadRemoteImages, blockTrackers: blockTrackers, result: result)
        entries.append(entry)
        bytes += entry.bytes
        while entries.count > Self.maxEntries || bytes > Self.maxBytes, !entries.isEmpty {
            bytes -= entries.removeFirst().bytes
        }
        return result
    }
}
