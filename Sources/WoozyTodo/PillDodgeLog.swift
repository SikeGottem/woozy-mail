// Append-only local log of the pill stepping aside, coming home, and probable false flees, one JSON line each, at ~/.woozy-todo/pill-dodge.jsonl. Never sent anywhere; failures are ignored.
import Foundation
import WoozyTodoCore

final class PillDodgeLog: @unchecked Sendable {
    static let fileName = "pill-dodge.jsonl"
    static let defaultMaxBytes = 2 * 1024 * 1024

    let url: URL
    let maxBytes: Int
    private let queue = DispatchQueue(label: "woozy-todo.pill-dodge-log", qos: .utility)

    init(url: URL, maxBytes: Int = PillDodgeLog.defaultMaxBytes) {
        self.url = url
        self.maxBytes = maxBytes
    }

    /// Next to pill-states.jsonl, by the same rule: WOOZY_TODO_HOME, a database copy's own home, or ~/.woozy-todo.
    static func defaultURL(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        FilePlanSource.defaultURL(environment: environment).deletingLastPathComponent().appendingPathComponent(fileName)
    }

    /// A step aside, with the reading that caused it, so the thresholds can be tuned against what happened next.
    func step(_ reading: CursorReading, offset: CGVector, pill: CGRect, cursor: CGPoint, kind: PillKind?, bias: Double = 0, at date: Date = Date()) {
        var record: [String: Any] = [
            "ts": PillStateLog.localStamp(date),
            "type": "step",
            "signal": reading.signal.rawValue,
            "bias": (bias * 100).rounded() / 100,
            "ballistic": reading.ballistic,
            "offset": [Self.round(offset.dx), Self.round(offset.dy)],
            "speed": Self.round(reading.speed),
            "earlier_speed": Self.round(reading.earlierSpeed),
            "decel": Self.round(reading.deceleration),
            "travelled": Self.round(reading.travelled),
            "pill": [Self.round(pill.minX), Self.round(pill.minY), Self.round(pill.width), Self.round(pill.height)],
            "cursor": [Self.round(cursor.x), Self.round(cursor.y)],
        ]
        if let time = reading.timeToEntry { record["time_to_entry_ms"] = Int((time * 1000).rounded()) }
        if let kind { record["pill_kind"] = kind.rawValue }
        append(record)
    }

    /// The pointer came right up to the pill and it stayed: why, with the numbers, so a pill that never moves can be explained and tuned.
    func stayed(_ look: DodgeLook, pill: CGRect, cursor: CGPoint, at date: Date = Date()) {
        var record: [String: Any] = [
            "ts": PillStateLog.localStamp(date),
            "type": "stayed",
            "pill": [Self.round(pill.minX), Self.round(pill.minY), Self.round(pill.width), Self.round(pill.height)],
            "cursor": [Self.round(cursor.x), Self.round(cursor.y)],
        ]
        if !look.holds.isEmpty { record["holds"] = look.holds }
        if look.locked { record["locked"] = true }
        if look.wasJustOnPill { record["was_just_on_pill"] = true }
        if let reading = look.reading {
            if case .stay(let reason) = reading.verdict { record["reason"] = reason.rawValue } else { record["reason"] = "passing_unconfirmed" }
            record["speed"] = Self.round(reading.speed)
            record["earlier_speed"] = Self.round(reading.earlierSpeed)
            record["decel"] = Self.round(reading.deceleration)
            record["travelled"] = Self.round(reading.travelled)
            if let time = reading.timeToEntry { record["time_to_entry_ms"] = Int((time * 1000).rounded()) }
        }
        append(record)
    }

    /// He reached the pill soon after it stepped aside: it probably fled from a real click.
    func falseFlee(via: String, afterSeconds: TimeInterval, signal: DodgeSignal? = nil, at date: Date = Date()) {
        var record: [String: Any] = ["ts": PillStateLog.localStamp(date), "type": "false_flee", "via": via, "after_ms": Int((afterSeconds * 1000).rounded())]
        if let signal { record["signal"] = signal.rawValue }
        append(record)
    }

    /// He opened the pill with a click and closed it straight away having done nothing: evidence the click was for what's under it.
    func misclick(bias: Double, at date: Date = Date()) {
        append(["ts": PillStateLog.localStamp(date), "type": "misclick", "bias": (bias * 100).rounded() / 100])
    }

    func returned(afterSeconds: TimeInterval, at date: Date = Date()) {
        append(["ts": PillStateLog.localStamp(date), "type": "return", "after_ms": Int((afterSeconds * 1000).rounded())])
    }

    /// Waits for every queued write. Tests only.
    func flush() { queue.sync {} }

    private static func round(_ value: CGFloat) -> Double { (Double(value) * 10).rounded() / 10 }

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
            // The log is for tuning later. It never gets in the way of the pill.
        }
    }
}
