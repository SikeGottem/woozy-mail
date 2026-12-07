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

    init(url: URL, maxBytes: Int = PillStateLog.defaultMaxBytes) {
        self.url = url
        self.maxBytes = maxBytes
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
        let url = url
        let maxBytes = maxBytes
        queue.async {
            Self.write(data, to: url, maxBytes: maxBytes)
        }
    }

    private static func write(_ data: Data, to url: URL, maxBytes: Int) {
        let manager = FileManager.default
        do {
            try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let size = (try? manager.attributesOfItem(atPath: url.path))?[.size] as? NSNumber, size.intValue + data.count > maxBytes {
                let rolled = URL(fileURLWithPath: url.path + ".1")
                try? manager.removeItem(at: rolled)
                try manager.moveItem(at: url, to: rolled)
            }
            if !manager.fileExists(atPath: url.path) {
                guard manager.createFile(atPath: url.path, contents: nil) else { return }
            }
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: data)
        } catch {
            // The log is for looking back on. It never gets in the way of the pill.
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

    /// "2026-11-07T21:31:04+11:00".
    static func localStamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TodoDatabase.timeZone
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    /// "2026-11-07T10:17:00Z".
    static func utcStamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }
}
