// Saved calendar focus sets kept in ~/.woozy-mail/calendar-sets.json: switch between Work, Personal, Uni or All calendars in one click or ⌘K.
import Foundation
import Observation
import WoozyMailCalendar
import WoozyMailCore

/// One named set of visible calendars. Stores the shown calendar IDs so newly subscribed calendars stay out of focused sets.
struct CalendarSet: Identifiable, Codable, Equatable, Sendable {
    var id: String
    var name: String
    var shownIDs: [String]

    init(id: String = UUID().uuidString, name: String, shownIDs: [String]) {
        self.id = id
        self.name = name
        self.shownIDs = Array(Set(shownIDs)).sorted()
    }
}

/// Private (0600) JSON store for calendar sets, using serialized off-MainActor writes.
final class CalendarSetStore: @unchecked Sendable {
    let url: URL
    private let queue = DispatchQueue(label: "com.woozy.mail.calendar-sets", qos: .utility)

    init(url: URL) { self.url = url }

    func load() -> [CalendarSet] {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([CalendarSet].self, from: data)
        else { return [] }
        return decoded
    }

    func saveAsync(_ sets: [CalendarSet]) {
        queue.async { [url] in Self.write(sets, to: url) }
    }

    func saveSync(_ sets: [CalendarSet]) {
        queue.sync { [url] in Self.write(sets, to: url) }
    }

    private static func write(_ sets: [CalendarSet], to url: URL) {
        let folder = url.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(sets)
            let temp = folder.appendingPathComponent(".calendar-sets-\(UUID().uuidString).tmp")
            FileManager.default.createFile(atPath: temp.path, contents: data, attributes: [.posixPermissions: 0o600])
            defer { try? FileManager.default.removeItem(at: temp) }
            if FileManager.default.fileExists(atPath: url.path) {
                _ = try FileManager.default.replaceItemAt(url, withItemAt: temp)
            } else {
                try FileManager.default.moveItem(at: temp, to: url)
            }
        } catch {
            Log.failure("calendar-sets", "save", error)
        }
    }
}

/// Observable book of saved calendar focus sets.
@Observable @MainActor
final class CalendarSetBook {
    private(set) var sets: [CalendarSet] = []
    @ObservationIgnored let store: CalendarSetStore?

    init(store: CalendarSetStore? = nil, initial: [CalendarSet]? = nil) {
        self.store = store
        if let initial {
            self.sets = initial
        } else if let store {
            self.sets = store.load()
        }
    }

    /// Saves or updates a set with the given name and shown calendar IDs.
    @discardableResult
    func save(name: String, shownIDs: [String]) -> CalendarSet? {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !shownIDs.isEmpty else { return nil }
        let sorted = Array(Set(shownIDs)).sorted()
        if let existing = sets.firstIndex(where: { $0.name.caseInsensitiveCompare(clean) == .orderedSame }) {
            sets[existing].name = clean
            sets[existing].shownIDs = sorted
            persist()
            return sets[existing]
        }
        let created = CalendarSet(name: clean, shownIDs: sorted)
        sets.append(created)
        persist()
        return created
    }

    func remove(id: String) {
        guard sets.contains(where: { $0.id == id }) else { return }
        sets.removeAll { $0.id == id }
        persist()
    }

    func set(id: String) -> CalendarSet? {
        sets.first { $0.id == id }
    }

    /// The set whose shown calendars match what is currently visible, if any.
    func activeSet(for calendars: [CalendarInfo], hidden: Set<String>) -> CalendarSet? {
        let visible = Set(calendars.map(\.id)).subtracting(hidden)
        return sets.first { set in
            let knownShown = Set(set.shownIDs).intersection(calendars.map(\.id))
            return !knownShown.isEmpty && knownShown == visible
        }
    }

    /// Computes the `hidden` set needed to display only `set`'s calendars among `calendars`.
    static func hiddenIDs(for set: CalendarSet, among calendars: [CalendarInfo]) -> Set<String> {
        let shown = Set(set.shownIDs)
        return Set(calendars.map(\.id).filter { !shown.contains($0) })
    }

    func flush() {
        store?.saveSync(sets)
    }

    private func persist() {
        store?.saveAsync(sets)
    }
}
