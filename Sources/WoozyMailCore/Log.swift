// The app's failure log: one plain line for each thing that went wrong, with email addresses taken out and never any mail content, appended to a private file the app names at launch. It writes nothing until then, so tests and pictures leave no trace.
import Foundation
import Synchronization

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

    private static let emailRegex = try! NSRegularExpression(pattern: #"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#)
    private static let secretPatterns: [(NSRegularExpression, String)] = [
        (try! NSRegularExpression(pattern: #"(?i)\bBearer\s+[A-Za-z0-9._~+/=\-]{8,}"#), "Bearer <redacted>"),
        (try! NSRegularExpression(pattern: #"\b(?:sk-ant-[A-Za-z0-9_\-]{8,}|sk-proj-[A-Za-z0-9_\-]{8,}|sk-or-v1-[A-Za-z0-9_\-]{8,}|sk-[A-Za-z0-9_\-]{16,}|gsk_[A-Za-z0-9_\-]{12,}|AIza[0-9A-Za-z_\-]{20,}|jv_[A-Za-z0-9_\-]{10,}|ghp_[A-Za-z0-9]{20,})\b"#), "<redacted-key>"),
        (try! NSRegularExpression(pattern: #"(?i)([?&](?:api_?key|key|access_token|refresh_token|token)=)[^&\s"'<>]+"#), "$1<redacted>"),
        (try! NSRegularExpression(pattern: #"(?i)((?:x-api-key|x-goog-api-key|authorization)\s*[:=]\s*)[^\s,;\"']+"#), "$1<redacted>"),
    ]

    /// One line, at most 300 characters, with email addresses and API keys/tokens redacted.
    public static func scrub(_ text: String) -> String {
        var cleaned = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
        for (regex, replacement) in secretPatterns {
            let ns = cleaned as NSString
            cleaned = regex.stringByReplacingMatches(in: cleaned, range: NSRange(location: 0, length: ns.length), withTemplate: replacement)
        }
        let ns = cleaned as NSString
        let plain = emailRegex.stringByReplacingMatches(in: cleaned, range: NSRange(location: 0, length: ns.length), withTemplate: "<address>")
        return plain.count > 300 ? String(plain.prefix(300)) + "…" : plain
    }

    /// The words of a command that say what it does, without what it was done to: "gmail thread get" from
    /// `["gmail", "thread", "get", "18c2…", "--json"]`. It stops at the first argument that is not a plain lowercase word, so an
    /// id, a search or a flag's value is never in the log.
    public static func verb(_ arguments: [String]) -> String {
        arguments.prefix { !$0.isEmpty && $0.utf8.allSatisfy { $0 >= 97 && $0 <= 122 } }.prefix(3).joined(separator: " ")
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
        let parts = LocalTime.calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return String(
            format: "%04d-%02d-%02d %02d:%02d:%02d",
            parts.year ?? 0, parts.month ?? 0, parts.day ?? 0,
            parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0
        )
    }
}

/// The log's file: private to this user, appended a line at a time, and started afresh once it passes a megabyte with the old
/// one kept beside it as ".1". Failing to write is silent, because there is nowhere left to say so.
public final class LogFile: Sendable {
    public let url: URL
    private let maxBytes: Int
    private let state = Mutex<FileState>(FileState())

    private struct FileState: @unchecked Sendable {
        var directoryReady = false
        var handle: FileHandle?
        var currentBytes = 0
    }

    public init(url: URL, maxBytes: Int = 1_000_000) {
        self.url = url
        self.maxBytes = maxBytes
    }

    deinit {
        state.withLock { state in
            try? state.handle?.close()
            state.handle = nil
        }
    }

    public func append(_ line: String) {
        let payload = Data((line + "\n").utf8)
        state.withLock { state in
            let manager = FileManager.default
            let filePath = url.nativeFilePath
            if !state.directoryReady {
                try? manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                state.directoryReady = true
            }
            if state.handle == nil {
                if let size = PlatformPaths.fileSize(atPath: filePath, using: manager) {
                    if size > maxBytes {
                        rotate(using: manager)
                        state.currentBytes = 0
                    } else {
                        state.currentBytes = size
                    }
                } else {
                    state.currentBytes = 0
                }
                if !manager.fileExists(atPath: filePath) {
                    #if os(Windows)
                    manager.createFile(atPath: filePath, contents: nil, attributes: nil)
                    #else
                    manager.createFile(atPath: filePath, contents: nil, attributes: [.posixPermissions: 0o600])
                    #endif
                }
                guard let opened = try? FileHandle(forWritingTo: url) else { return }
                _ = try? opened.seekToEnd()
                state.handle = opened
            } else if state.currentBytes > maxBytes {
                try? state.handle?.close()
                state.handle = nil
                rotate(using: manager)
                #if os(Windows)
                manager.createFile(atPath: filePath, contents: nil, attributes: nil)
                #else
                manager.createFile(atPath: filePath, contents: nil, attributes: [.posixPermissions: 0o600])
                #endif
                state.currentBytes = 0
                guard let opened = try? FileHandle(forWritingTo: url) else { return }
                state.handle = opened
            }
            guard let handle = state.handle else { return }
            do {
                try handle.write(contentsOf: payload)
                state.currentBytes += payload.count
            } catch {
                try? handle.close()
                state.handle = nil
                state.directoryReady = false
            }
        }
    }

    private func rotate(using manager: FileManager) {
        let old = url.appendingPathExtension("1")
        try? manager.removeItem(at: old)
        try? manager.moveItem(at: url, to: old)
    }
}
