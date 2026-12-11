// The sticky note as a daily journal: which journal day a moment belongs to (Sydney, starting at 4 am), one file per day in sticky/, the days that have a note, and the one-time move of the old sticky.md.
import Foundation

public enum StickyJournal {
    /// A journal day starts at 4:00 am Sydney time, matching the pill's late-night window: 1 am still belongs to the evening before.
    public static let dayStartHour = 4
    public static let folderName = "sticky"
    public static let legacyName = "sticky.md"
    public static let migratedName = "sticky.md.migrated"

    private static var calendar: Calendar { Formatters.gregorian(TodoDatabase.timeZone) }
    private static var dayFormat: DateFormatter { Formatters.date("yyyy-MM-dd", locale: "en_US_POSIX", timeZone: TodoDatabase.timeZone) }

    /// The journal day ("yyyy-MM-dd") a moment belongs to. Before 4 am it's the calendar day before. Worked out on Sydney's wall clock, so
    /// a daylight-saving change (which happens at 2 or 3 am) never moves the boundary.
    public static func day(of moment: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day, .hour], from: moment)
        var noon = DateComponents(year: parts.year, month: parts.month, day: parts.day, hour: 12)
        if let hour = parts.hour, hour < dayStartHour, let date = calendar.date(from: noon),
           let before = calendar.date(byAdding: .day, value: -1, to: date) {
            noon = calendar.dateComponents([.year, .month, .day], from: before)
            noon.hour = 12
        }
        return calendar.date(from: noon).map { dayFormat.string(from: $0) } ?? dayFormat.string(from: moment)
    }

    /// "Mon 9 Nov", for the label beside the step controls.
    public static func label(_ day: String) -> String {
        guard let date = noon(day) else { return day }
        return Formatters.date("EEE d MMM", locale: "en_AU", timeZone: TodoDatabase.timeZone).string(from: date).replacingOccurrences(of: ".", with: "")
    }

    /// "Monday 9 November", for VoiceOver.
    public static func spokenLabel(_ day: String) -> String {
        guard let date = noon(day) else { return day }
        return Formatters.date("EEEE d MMMM", locale: "en_AU", timeZone: TodoDatabase.timeZone).string(from: date)
    }

    private static func noon(_ day: String) -> Date? {
        guard let date = Formatters.date("yyyy-MM-dd", locale: "en_US_POSIX", timeZone: TodoDatabase.timeZone, lenient: false).date(from: day) else { return nil }
        return calendar.date(byAdding: .hour, value: 12, to: date)
    }

    public static func isDay(_ name: String) -> Bool {
        name.count == 10 && Formatters.date("yyyy-MM-dd", locale: "en_US_POSIX", timeZone: TodoDatabase.timeZone, lenient: false).date(from: name) != nil
    }

    // MARK: Files

    public static func folder(home: URL) -> URL { home.appendingPathComponent(folderName) }
    public static func lockURL(home: URL) -> URL { home.appendingPathComponent("sticky.lock") }

    /// `sticky/YYYY-MM-DD.md`, under the home's `sticky` lock. Exists only once something is written to it.
    public static func file(day: String, home: URL) -> StickyFile {
        StickyFile(url: folder(home: home).appendingPathComponent("\(day).md"), lockURL: lockURL(home: home))
    }

    /// The home holding state.json, sticky.lock and sticky/: WOOZY_TODO_HOME, a database copy's own home, or ~/.woozy-todo.
    public static func defaultHome(environment: [String: String] = ProcessInfo.processInfo.environment,
                                   homeDirectory: String = TodoPlatformPaths.homeDirectory()) -> URL {
        FilePlanSource.defaultURL(environment: environment, homeDirectory: homeDirectory).deletingLastPathComponent()
    }

    /// Days that have a note (a file with more than whitespace in it), oldest first. Read from disk: call off the main actor.
    public static func days(home: URL) -> [String] {
        let folder = folder(home: home)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: TodoPlatformPaths.nativePath(for: folder)) else { return [] }
        return names.compactMap { name -> String? in
            guard name.hasSuffix(".md") else { return nil }
            let day = String(name.dropLast(3))
            guard isDay(day), let text = StickyFile(url: folder.appendingPathComponent(name)).read(),
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return day
        }.sorted()
    }

    /// The day with a note just before (`back`) or after `day` in `days`, skipping days with none. Nil at either end.
    public static func step(from day: String, back: Bool, in days: [String]) -> String? {
        back ? days.last { $0 < day } : days.first { $0 > day }
    }

    // MARK: The old single note

    public enum Migration: Equatable, Sendable {
        /// No sticky.md: nothing to do (never had one, or already moved, by this panel or the engine).
        case nothing
        /// Its words were added to that day's file, and it was renamed.
        case moved(day: String)
        /// It was empty, and was only renamed.
        case renamedEmpty
    }

    /// Moves the old `sticky.md` into the journal, once. Under the `sticky` lock, so the engine doing the same at the same moment is safe:
    /// whoever goes second finds no sticky.md. Its words are added to the day file of its own modification time (created, or appended to
    /// with a newline between), then it is renamed to `sticky.md.migrated` (or `.migrated.1`, `.2`, … if that exists). Nothing is deleted.
    @discardableResult
    public static func migrate(home: URL) throws -> Migration {
        let legacy = home.appendingPathComponent(legacyName)
        let legacyPath = TodoPlatformPaths.nativePath(for: legacy)
        guard FileManager.default.fileExists(atPath: legacyPath) else { return .nothing }
        return try StickyFile(url: legacy, lockURL: lockURL(home: home)).withLock(timeout: 5) {
            guard FileManager.default.fileExists(atPath: legacyPath) else { return .nothing }
            let text = StickyFile(url: legacy).read() ?? ""
            var result = Migration.renamedEmpty
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let modified = (try? FileManager.default.attributesOfItem(atPath: legacyPath))?[.modificationDate] as? Date ?? Date()
                let day = day(of: modified)
                let target = file(day: day, home: home)
                try FileManager.default.createDirectory(at: folder(home: home), withIntermediateDirectories: true)
                // The same rule as engine/core.py migrate_sticky: one newline between, never a blank line, and nothing added twice
                // when an earlier run put this text there and stopped before the rename.
                let existing = target.read() ?? ""
                let trimmedTail = { (words: String) in String(words.reversed().drop { $0 == "\n" }.reversed()) }
                if existing.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    try target.write(text)
                } else if !trimmedTail(existing).hasSuffix(trimmedTail(text)) {
                    try target.write(existing + (existing.hasSuffix("\n") ? "" : "\n") + text)
                }
                result = .moved(day: day)
            }
            var destination = home.appendingPathComponent(migratedName)
            var counter = 1
            while FileManager.default.fileExists(atPath: TodoPlatformPaths.nativePath(for: destination)) {
                destination = home.appendingPathComponent("\(migratedName).\(counter)")
                counter += 1
            }
            #if os(Windows)
            try FileManager.default.moveItem(at: legacy, to: destination)
            #else
            guard rename(legacy.path, destination.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
            #endif
            return result
        }
    }
}
