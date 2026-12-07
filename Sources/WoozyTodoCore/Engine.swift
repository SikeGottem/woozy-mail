// Runs engine/woozyctl for the panel's click actions (approvals, Start in Claude, calendar moves and blocks, deadline answers) and checks what comes back.
import Foundation

/// What a Start in Claude click is about. Only ever built from row data, never from text.
public struct StartTarget: Equatable, Hashable, Sendable {
    public enum Kind: String, Sendable { case task, deadline, suggestion }
    public let kind: Kind
    public let id: Int64

    public init(kind: Kind, id: Int64) {
        self.kind = kind
        self.id = id
    }

    /// Reads a row key such as "task:12". Provisional rows have negative ids and no target yet.
    public init?(key: String) {
        let parts = key.split(separator: ":")
        guard parts.count == 2, let kind = Kind(rawValue: String(parts[0])), let id = Int64(parts[1]), id > 0 else { return nil }
        self.init(kind: kind, id: id)
    }
}

/// How to open one brief, as `woozyctl start-brief` reports it.
public struct StartPlan: Equatable, Sendable {
    public let title: String
    public let url: URL
    public let folder: String?
    public let briefPath: String
    public let terminalScript: URL

    /// Refuses anything but a new Code thread link and a .command file in a briefs folder, so nothing else can be opened through this path.
    public static func decode(_ data: Data) -> StartPlan? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["ok"] as? Bool == true,
              let rawURL = object["url"] as? String, let url = URL(string: rawURL),
              url.scheme == "claude", url.host == "code", url.path == "/new",
              let script = object["terminal_script"] as? String, script.hasPrefix("/"), script.hasSuffix(".command"),
              (script as NSString).deletingLastPathComponent.hasSuffix("/briefs"),
              let brief = object["brief_path"] as? String else { return nil }
        return StartPlan(title: object["title"] as? String ?? "", url: url, folder: object["folder"] as? String, briefPath: brief,
                         terminalScript: URL(fileURLWithPath: script))
    }
}

/// Asks launchd to start the installed background helper. Without -k this leaves a running one alone, and it loads nothing: with no agent installed it only fails.
public func helperStartArguments(uid: uid_t) -> [String] { ["kickstart", "gui/\(uid)/com.woozy.todo-engine"] }

public enum EngineOutcome<Value: Equatable & Sendable>: Equatable, Sendable {
    case success(Value)
    /// A sentence fit to show on the row.
    case failure(String)
}

/// The real engine, run as a child process with the panel's environment, so a test instance's temp database and home carry through.
public struct EngineCommands: PlanActions {
    public let woozyctl: String

    public let python: String
    public let timeoutSeconds: TimeInterval
    /// Added to the panel's own environment. Tests use it to point the engine at a temp database and a fake gog.
    public let extraEnvironment: [String: String]

    public init(woozyctl: String = EngineCommands.defaultWoozyctl(), python: String = "/usr/bin/python3", timeoutSeconds: TimeInterval = 60,
                extraEnvironment: [String: String] = [:]) {
        self.woozyctl = woozyctl
        self.python = python
        self.timeoutSeconds = timeoutSeconds
        self.extraEnvironment = extraEnvironment
    }

    /// WOOZY_TODO_ENGINE names the engine folder; otherwise the repo's place, which the engine's install steps also assume.
    public static func defaultWoozyctl() -> String {
        let environment = ProcessInfo.processInfo.environment
        if let folder = environment["WOOZY_TODO_ENGINE"], !folder.isEmpty {
            return ((folder as NSString).expandingTildeInPath as NSString).appendingPathComponent("woozyctl")
        }
        return NSHomeDirectory() + "/Developer/woozy-todo/engine/woozyctl"
    }

    public var canReschedule: Bool { true }

    /// Whether woozyctl is here to run. The to-do bar works without it; only the engine’s own actions need it.
    public var isInstalled: Bool { FileManager.default.isExecutableFile(atPath: woozyctl) }

    /// Only ever offered for tagged blocks. The engine re-reads the calendar and refuses a slot that has since filled.
    public func reschedule(calendarID: String, eventID: String, slot: PlanSlot) async -> RescheduleResult {
        calendarResult(await run(["move-event", calendarID, eventID, "--start", Self.iso(slot.start), "--end", Self.iso(slot.end)]), slot: slot)
    }

    /// A new tagged block for this task, with no guests. The size comes from the task's own estimate, so none is ever invented.
    public func blockTime(taskID: Int64, slot: PlanSlot) async -> RescheduleResult {
        calendarResult(await run(["block-time", "--start", Self.iso(slot.start), "--end", Self.iso(slot.end), "--task-id", String(taskID)]), slot: slot)
    }

    /// His click is the explicit request for this event that CONTRACT asks for. The engine reads the event again, and refuses one with other people on it.
    public func removeBlock(calendarID: String, eventID: String) async -> EngineOutcome<String> {
        switch await run(["delete-event", calendarID, eventID, "--confirmed-by-owner", "--note", "Remove block, clicked in the panel"]) {
        case .failure(let message): return .failure(message)
        case .success(let data):
            guard let change = Self.changeID(data) else { return .failure("That saved, but nothing came back to undo it with.") }
            return .success(change)
        }
    }

    public func undoChange(id: String) async -> EngineOutcome<String> {
        switch await run(["undo-change", id]) {
        case .failure(let message): return .failure(message)
        case .success: return .success("Undone")
        }
    }

    /// One word on a click, recorded in changes.jsonl by the engine, so Undo can hand it back.
    public func updateDeadline(id: Int64, status: String) async -> EngineOutcome<String> {
        switch await run(["update-deadline", String(id), "--status", status]) {
        case .failure(let message): return .failure(message)
        case .success(let data):
            guard let change = Self.changeID(data) else { return .failure("That saved, but nothing came back to undo it with.") }
            return .success(change)
        }
    }

    private func calendarResult(_ outcome: EngineOutcome<Data>, slot: PlanSlot) -> RescheduleResult {
        switch outcome {
        // The plan on screen was a moment old, and the engine's fresh read found that out. Nothing changed.
        case .failure(let message) where message.contains("overlaps busy"): return .refused("That time has just filled. Try again in a moment.")
        case .failure(let message): return .refused(message)
        case .success(let data):
            guard let change = Self.changeID(data) else { return .refused("Woozy Todo’s background helper gave an answer that couldn’t be read. Check the calendar.") }
            return .moved(start: slot.start, end: slot.end, changeID: change)
        }
    }

    private static func changeID(_ data: Data) -> String? {
        (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["change_id"] as? String
    }

    /// With the Sydney offset, which is how the engine writes every time.
    static func iso(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TodoDatabase.timeZone
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    /// The engine's rule: a click runs `woozyctl confirm <id> --panel-click`, or adds `--reject`. Nothing else in the panel passes that flag.
    public func resolveConfirmation(id: String, approve: Bool) async -> EngineOutcome<String> {
        var arguments = ["confirm", id, "--panel-click"]
        if !approve { arguments.append("--reject") }
        switch await run(arguments) {
        case .failure(let message): return .failure(message)
        case .success: return .success(approve ? "Approved" : "Rejected")
        }
    }

    public func startBrief(_ target: StartTarget) async -> EngineOutcome<StartPlan> {
        switch await run(["start-brief", target.kind.rawValue, String(target.id)]) {
        case .failure(let message): return .failure(message)
        case .success(let data):
            guard let plan = StartPlan.decode(data) else { return .failure("Woozy Todo’s background helper gave an answer that couldn’t be used, so nothing was opened.") }
            return .success(plan)
        }
    }

    private func run(_ arguments: [String]) async -> EngineOutcome<Data> {
        let script = woozyctl
        let python = python
        let timeout = timeoutSeconds
        let extra = extraEnvironment
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: Self.runBlocking(python: python, script: script, arguments: arguments, timeout: timeout, extra: extra))
            }
        }
    }

    private static func runBlocking(python: String, script: String, arguments: [String], timeout: TimeInterval, extra: [String: String]) -> EngineOutcome<Data> {
        guard FileManager.default.fileExists(atPath: script) else { return .failure("Woozy Todo’s background helper wasn’t found at \(script).") }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: python)
        process.arguments = [script] + arguments + ["--json"]
        var environment = ProcessInfo.processInfo.environment
        environment.merge(extra) { _, new in new }
        environment["WOOZY_TODO_ACTOR"] = "panel"
        process.environment = environment
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return .failure("Woozy Todo’s background helper couldn’t start.")
        }
        let timer = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        timer.cancel()
        if process.terminationReason == .uncaughtSignal { return .failure("Woozy Todo’s background helper took too long. Nothing was confirmed.") }
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if process.terminationStatus == 0, object?["ok"] as? Bool != false { return .success(data) }
        let reason = (object?["refused"] as? String) ?? (object?["error"] as? String) ?? "Woozy Todo’s background helper failed, with no reason given."
        return .failure(String(reason.prefix(240)))
    }
}
