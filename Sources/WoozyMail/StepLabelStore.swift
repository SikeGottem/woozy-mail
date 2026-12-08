// Keeps the names given to nodes on the Tasks tree in one small JSON file in Woozy Mail's own folder, never in the task database; with an in-memory twin for tests and pictures.
import Foundation
import WoozyMailCore

/// Where step labels (step id to label) are kept. Loading never fails: nothing, or something broken, is no labels.
protocol StepLabelStoring: Sendable {
    func load() -> [Int: String]
    func save(_ labels: [Int: String])
}

/// `step-labels.json` in the app's own folder: `{"12": "Visuals"}`. Written in one step (a temporary file moved into place), so
/// a quit half-way leaves the old file whole.
struct FileStepLabelStore: StepLabelStoring {
    let url: URL

    static func inFolder(_ folder: URL) -> FileStepLabelStore { FileStepLabelStore(url: folder.appendingPathComponent("step-labels.json")) }

    func load() -> [Int: String] {
        guard let data = try? Data(contentsOf: url), let object = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        var labels: [Int: String] = [:]
        for (key, value) in object {
            if let id = Int(key), id > 0, let label = StepLabels.clean(value) { labels[id] = label }
        }
        return labels
    }

    func save(_ labels: [Int: String]) {
        let manager = FileManager.default
        guard !labels.isEmpty else {
            try? manager.removeItem(at: url)
            return
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        guard let data = try? encoder.encode(Dictionary(uniqueKeysWithValues: labels.map { (String($0.key), $0.value) })) else { return }
        let folder = url.deletingLastPathComponent()
        try? manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let temporary = folder.appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        guard manager.createFile(atPath: temporary.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            Log.failure("labels", "step labels were not saved to disk")
            return
        }
        do {
            _ = try manager.replaceItemAt(url, withItemAt: temporary)
        } catch {
            try? manager.removeItem(at: temporary)
            Log.failure("labels", "step labels could not be put in place")
        }
    }
}

/// Labels kept in memory only: the demo, the tests and the pictures, which never touch the real folder.
final class MemoryStepLabelStore: StepLabelStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var labels: [Int: String]
    private var writes = 0

    init(_ labels: [Int: String] = [:]) { self.labels = labels }

    func load() -> [Int: String] { lock.withLock { labels } }
    func save(_ labels: [Int: String]) { lock.withLock { self.labels = labels; writes += 1 } }
    /// How many times it was saved.
    var saves: Int { lock.withLock { writes } }
}
