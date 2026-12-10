// The app's failure log: one plain line for each thing that went wrong, with email addresses taken out and never any mail content, appended to a private file the app names at launch. It writes nothing until then, so tests and pictures leave no trace.
import Foundation

public enum Log {
    /// Something failed. `area` is the part of the app ("gmail Personal", "store", "send"), `what` is what was being done in a
    /// few plain words, and the error's own words follow. Addresses are taken out and the line is kept short.
    public static func failure(_ area: String, _ what: String, _ error: (any Error)? = nil) {
        let reason = error.map { ": " + scrub($0.localizedDescription) } ?? ""
        state.write("[\(area)] \(scrub(what))\(reason)")
    }

    /// Something worth knowing when reading the failures around it: the app started, a source was switched.
    public static func note(_ area: String, _ what: String) {
        state.write("[\(area)] \(scrub(what))")
    }

    /// Runs `work`, and writes a line if it throws instead of dropping the error. For writes whose failure the user is not
    /// told about (a cache row, a saved brief): the app carries on, and the log says what did not get kept.
    public static func attempt(_ area: String, _ what: String, _ work: () throws -> Void) {
        do { try work() } catch { failure(area, what, error) }
    }

    /// One line, at most 300 characters, with anything shaped like an email address replaced by "<address>".
    public static func scrub(_ text: String) -> String {
        let oneLine = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
        let plain = oneLine.replacingOccurrences(of: #"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#, with: "<address>", options: .regularExpression)
        return plain.count > 300 ? String(plain.prefix(300)) + "…" : plain
    }

    /// The words of a command that say what it does, without what it was done to: "gmail thread get" from
    /// `["gmail", "thread", "get", "18c2…", "--json"]`. It stops at the first argument that is not a plain lowercase word, so an
    /// id, a search or a flag's value is never in the log.
    public static func verb(_ arguments: [String]) -> String {
        arguments.prefix { $0.range(of: "^[a-z]+$", options: .regularExpression) != nil }.prefix(3).joined(separator: " ")
    }

    /// Where lines go from now on. The app calls this once at launch; nil turns the log off again.
    public static func start(writingTo file: LogFile?) {
        state.set(file.map { file in { @Sendable line in file.append(line) } })
    }

    /// For tests: take the lines instead of writing them.
    public static func use(_ sink: (@Sendable (String) -> Void)?) { state.set(sink) }

    private static let state = LogWriter()
}

/// Holds where lines go, stamps each with the Sydney time, and folds a line repeated straight after itself (a sync that fails
/// the same way every thirty seconds) into a count, so one fault does not push everything else out of the file.
final class LogWriter: @unchecked Sendable {
    private let lock = NSLock()
    private var sink: (@Sendable (String) -> Void)?
    private var last: (line: String, at: Date)?
    private var repeats = 0
    private let clock: @Sendable () -> Date
    /// How long the same line is folded for before it is written again.
    static let fold: TimeInterval = 600

    init(clock: @escaping @Sendable () -> Date = { Date() }) { self.clock = clock }

    func set(_ sink: (@Sendable (String) -> Void)?) {
        lock.withLock { self.sink = sink; last = nil; repeats = 0 }
    }

    func write(_ line: String) {
        let now = clock()
        let lines: [String] = lock.withLock {
            guard sink != nil else { return [] }
            if let last, last.line == line, now.timeIntervalSince(last.at) < Self.fold {
                repeats += 1
                return []
            }
            var out: [String] = []
            if repeats > 0 { out.append("\(Self.stamp(now))   the line above came \(repeats) more time\(repeats == 1 ? "" : "s")") }
            repeats = 0
            last = (line, now)
            out.append("\(Self.stamp(now)) \(line)")
            return out
        }
        guard !lines.isEmpty, let sink = lock.withLock({ self.sink }) else { return }
        lines.forEach(sink)
    }

    private static func stamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_AU_POSIX")
        formatter.timeZone = LocalTime.timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.string(from: date)
    }
}

/// The log's file: private to this user, appended a line at a time, and started afresh once it passes a megabyte with the old
/// one kept beside it as ".1". Failing to write is silent, because there is nowhere left to say so.
public final class LogFile: Sendable {
    public let url: URL
    private let maxBytes: Int
    private let lock = NSLock()

    public init(url: URL, maxBytes: Int = 1_000_000) {
        self.url = url
        self.maxBytes = maxBytes
    }

    public func append(_ line: String) {
        lock.withLock {
            let manager = FileManager.default
            try? manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let size = (try? manager.attributesOfItem(atPath: url.path))?[.size] as? Int, size > maxBytes {
                let old = url.appendingPathExtension("1")
                try? manager.removeItem(at: old)
                try? manager.moveItem(at: url, to: old)
            }
            if !manager.fileExists(atPath: url.path) {
                manager.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
            }
            guard let handle = try? FileHandle(forWritingTo: url) else { return }
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data((line + "\n").utf8))
        }
    }
}
