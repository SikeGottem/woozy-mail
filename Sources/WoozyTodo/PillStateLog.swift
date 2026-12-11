// Append-only local log of what the pill showed, one JSON line per change of state, at ~/.woozy-todo/pill-states.jsonl. Never sent anywhere; failures are ignored.
import Foundation
import WoozyTodoCore

/// What one state line records. Built on the main actor, written on the log's own queue.
struct PillLogEntry: Equatable {
    var line: PillLine
    var previousKind: PillKind?
    var previousMilliseconds: Int?
    var cause: PillCause
    var trace: PillTrace
    var liveFloor: Date?
    var draftLength: Int?
    var plan: String
    var calendarStale: Bool
    var intakeStale: Bool
    var form: String
    var reduceMotion: Bool
}

final class PillStateLog: @unchecked Sendable {
    static let fileName = "pill-states.jsonl"
    static let defaultMaxBytes = 5 * 1024 * 1024

    let url: URL
    let maxBytes: Int
    private let queue = DispatchQueue(label: "woozy-todo.pill-state-log", qos: .utility)
    private let writer: AppendLogFile

    init(url: URL, maxBytes: Int = PillStateLog.defaultMaxBytes) {
        self.url = url
        self.maxBytes = maxBytes
        self.writer = AppendLogFile(url: url, maxBytes: maxBytes)
    }

    /// Next to state.json, by the same rule: WOOZY_TODO_HOME, a database copy's own home, or ~/.woozy-todo.
    static func defaultURL(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        FilePlanSource.defaultURL(environment: environment).deletingLastPathComponent().appendingPathComponent(fileName)
    }

    func state(_ entry: PillLogEntry, at date: Date = Date()) {
        append(Self.stateRecord(entry, at: date))
    }

    func marker(_ event: String, at date: Date = Date()) {
        append(["ts": Self.localStamp(date), "type": "marker", "event": event])
    }

    /// Waits for every queued write. Tests only.
    func flush() { queue.sync {} }

    private func append(_ record: [String: Any]) {
        guard JSONSerialization.isValidJSONObject(record),
              var data = try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys, .withoutEscapingSlashes]) else { return }
        data.append(0x0A)
        let writer = writer
        queue.async {
            writer.write(data)
        }
    }

    static func stateRecord(_ entry: PillLogEntry, at date: Date) -> [String: Any] {
        let line = entry.line
        var record: [String: Any] = [
            "ts": localStamp(date),
            "type": "state",
            "kind": line.kind.rawValue,
            "cause": entry.cause.rawValue,
            "tone": tone(line.tone),
            "live": line.live,
            "in_progress_ids": entry.trace.inProgressIDs,
            "suppressed": entry.trace.suppressed,
            "sources": ["plan": entry.plan, "calendar_stale": entry.calendarStale, "intake_stale": entry.intakeStale] as [String: Any],
            "form": entry.form,
            "reduce_motion": entry.reduceMotion,
        ]
        if let previous = entry.previousKind { record["prev"] = previous.rawValue }
        if let milliseconds = entry.previousMilliseconds { record["prev_ms"] = milliseconds }
        if let id = line.taskID { record["task_id"] = id }
        if line.kind == .draft {
            // What he's typing stays in the field. Only its length is kept.
            record["draft_len"] = entry.draftLength ?? 0
        } else {
            record["title"] = line.title
            if let trailing = line.trailing { record["trailing"] = trailing }
        }
        if let progress = line.progress { record["progress"] = ["done": progress.done, "total": progress.total] }
        if let started = line.workingSince ?? entry.trace.startedAt { record["started_at"] = utcStamp(started) }
        if let floor = entry.liveFloor { record["live_floor"] = utcStamp(floor) }
        return record
    }

    private static func tone(_ tone: PillTrailingTone) -> String {
        switch tone {
        case .secondary: "secondary"
        case .amber: "amber"
        case .undo: "undo"
        }
    }

    private static let formatterLock = NSLock()
    private nonisolated(unsafe) static let localFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TodoDatabase.timeZone
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    /// "2026-11-07T21:31:04+11:00".
    static func localStamp(_ date: Date) -> String {
        formatterLock.lock()
        defer { formatterLock.unlock() }
        return localFormatter.string(from: date)
    }

    /// "2026-11-07T10:17:00Z".
    static func utcStamp(_ date: Date) -> String {
        formatterLock.lock()
        defer { formatterLock.unlock() }
        return Formatters.iso8601(fractional: false).string(from: date)
    }
}

/// Keeps a persistent append `FileHandle` per serial log queue, reopening only on size rotation or if the file was removed or replaced.
final class AppendLogFile: @unchecked Sendable {
    let url: URL
    let maxBytes: Int
    private var handle: FileHandle?
    private var currentSize = 0
    private var currentInode: UInt64?

    init(url: URL, maxBytes: Int) {
        self.url = url
        self.maxBytes = maxBytes
    }

    deinit {
        try? handle?.close()
    }

    func write(_ data: Data) {
        let manager = FileManager.default
        let path = url.path
        do {
            var st = stat()
            let exists = stat(path, &st) == 0
            if let handle, let inode = currentInode, exists, st.st_ino == inode {
                let size = max(currentSize, Int(st.st_size))
                if size + data.count <= maxBytes {
                    try handle.write(contentsOf: data)
                    currentSize = size + data.count
                    return
                }
                closeHandle()
                try rotate(manager: manager)
            } else {
                closeHandle()
                try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                if exists, Int(st.st_size) + data.count > maxBytes {
                    try rotate(manager: manager)
                }
            }
            if !manager.fileExists(atPath: path) {
                guard manager.createFile(atPath: path, contents: nil) else { return }
            }
            let opened = try FileHandle(forWritingTo: url)
            let end = try opened.seekToEnd()
            try opened.write(contentsOf: data)
            var openedStat = stat()
            if fstat(opened.fileDescriptor, &openedStat) == 0 {
                currentInode = openedStat.st_ino
            } else {
                currentInode = nil
            }
            currentSize = Int(end) + data.count
            handle = opened
        } catch {
            closeHandle()
            // The log is for looking back on. It never gets in the way of the pill.
        }
    }

    private func rotate(manager: FileManager) throws {
        let rolled = URL(fileURLWithPath: url.path + ".1")
        try? manager.removeItem(at: rolled)
        try manager.moveItem(at: url, to: rolled)
    }

    private func closeHandle() {
        try? handle?.close()
        handle = nil
        currentInode = nil
        currentSize = 0
    }
}
