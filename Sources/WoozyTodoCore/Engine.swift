// Runs engine/woozyctl for the panel's click actions (approvals, Start in Claude, calendar moves and blocks, deadline answers) and checks what comes back.
import Darwin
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

    /// Grace period between SIGTERM and SIGKILL escalation on timeout.
    static func killGraceSeconds(for timeout: TimeInterval) -> TimeInterval {
        min(2.0, max(0.25, timeout))
    }

    private static func runBlocking(python: String, script: String, arguments: [String], timeout: TimeInterval, extra: [String: String]) -> EngineOutcome<Data> {
        guard FileManager.default.fileExists(atPath: script) else { return .failure("Woozy Todo’s background helper wasn’t found at \(script).") }

        var pipeFDs: [Int32] = [-1, -1]
        guard pipe(&pipeFDs) == 0 else { return .failure("Woozy Todo’s background helper couldn’t start.") }
        var readFD = pipeFDs[0]
        var writeFD = pipeFDs[1]
        _ = fcntl(readFD, F_SETFD, FD_CLOEXEC)
        _ = fcntl(writeFD, F_SETFD, FD_CLOEXEC)
        defer {
            if readFD >= 0 { close(readFD) }
            if writeFD >= 0 { close(writeFD) }
        }

        var fileActions: posix_spawn_file_actions_t?
        guard posix_spawn_file_actions_init(&fileActions) == 0 else {
            return .failure("Woozy Todo’s background helper couldn’t start.")
        }
        defer { posix_spawn_file_actions_destroy(&fileActions) }
        _ = posix_spawn_file_actions_addopen(&fileActions, STDIN_FILENO, "/dev/null", O_RDONLY, 0)
        _ = posix_spawn_file_actions_addopen(&fileActions, STDERR_FILENO, "/dev/null", O_WRONLY, 0)
        _ = posix_spawn_file_actions_adddup2(&fileActions, writeFD, STDOUT_FILENO)
        _ = posix_spawn_file_actions_addclose(&fileActions, readFD)
        _ = posix_spawn_file_actions_addclose(&fileActions, writeFD)

        var spawnAttr: posix_spawnattr_t?
        guard posix_spawnattr_init(&spawnAttr) == 0 else {
            return .failure("Woozy Todo’s background helper couldn’t start.")
        }
        defer { posix_spawnattr_destroy(&spawnAttr) }
        // Place the child in its own process group (pgid == child pid) so timeout termination reaches all grandchildren.
        _ = posix_spawnattr_setflags(&spawnAttr, Int16(POSIX_SPAWN_SETPGROUP))
        _ = posix_spawnattr_setpgroup(&spawnAttr, 0)

        var environment = ProcessInfo.processInfo.environment
        environment.merge(extra) { _, new in new }
        environment["WOOZY_TODO_ACTOR"] = "panel"
        let fullArgs = [python, script] + arguments + ["--json"]
        let envStrings = environment.map { "\($0.key)=\($0.value)" }

        var argv: [UnsafeMutablePointer<CChar>?] = fullArgs.map { strdup($0) } + [nil]
        var envp: [UnsafeMutablePointer<CChar>?] = envStrings.map { strdup($0) } + [nil]
        defer {
            for ptr in argv { free(ptr) }
            for ptr in envp { free(ptr) }
        }

        var pid: pid_t = 0
        let spawnCode = posix_spawn(&pid, python, &fileActions, &spawnAttr, &argv, &envp)
        guard spawnCode == 0, pid > 0 else {
            return .failure("Woozy Todo’s background helper couldn’t start.")
        }
        close(writeFD)
        writeFD = -1

        let readFlags = fcntl(readFD, F_GETFL, 0)
        if readFlags >= 0 {
            _ = fcntl(readFD, F_SETFL, readFlags | O_NONBLOCK)
        }

        let grace = killGraceSeconds(for: timeout)
        let deadline = ProcessInfo.processInfo.systemUptime + max(0, timeout)
        var timedOut = false
        var termSentAt: TimeInterval?
        var killSent = false
        var eof = false
        var exited = false
        var status: Int32 = 0
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 16_384)

        while !eof || !exited {
            let now = ProcessInfo.processInfo.systemUptime
            if !timedOut && now >= deadline {
                timedOut = true
                termSentAt = now
                _ = kill(-pid, SIGTERM)
                _ = kill(pid, SIGTERM)
            } else if let sent = termSentAt, !killSent, now >= sent + grace {
                killSent = true
                _ = kill(-pid, SIGKILL)
                _ = kill(pid, SIGKILL)
                if readFD >= 0 {
                    close(readFD)
                    readFD = -1
                }
                eof = true
            }

            if !exited {
                var rawStatus: Int32 = 0
                let reaped = waitpid(pid, &rawStatus, WNOHANG)
                if reaped == pid {
                    exited = true
                    status = rawStatus
                    if timedOut {
                        if readFD >= 0 {
                            close(readFD)
                            readFD = -1
                        }
                        eof = true
                        break
                    }
                } else if reaped < 0 && errno != EINTR {
                    exited = true
                }
            }

            if eof && exited { break }

            let untilNext: TimeInterval
            if !timedOut {
                untilNext = max(0, deadline - ProcessInfo.processInfo.systemUptime)
            } else if !killSent, let sent = termSentAt {
                untilNext = max(0, (sent + grace) - ProcessInfo.processInfo.systemUptime)
            } else {
                untilNext = 0.05
            }
            let waitMs = Int32(min(50.0, max(1.0, untilNext * 1000.0)))

            if !eof && readFD >= 0 {
                var pfd = pollfd(fd: readFD, events: Int16(POLLIN | POLLHUP), revents: 0)
                let ready = poll(&pfd, 1, waitMs)
                if ready > 0 {
                    while true {
                        let count = Darwin.read(readFD, &buffer, buffer.count)
                        if count > 0 {
                            data.append(buffer, count: count)
                        } else if count == 0 {
                            eof = true
                            close(readFD)
                            readFD = -1
                            break
                        } else {
                            if errno == EAGAIN || errno == EWOULDBLOCK { break }
                            if errno == EINTR { continue }
                            eof = true
                            close(readFD)
                            readFD = -1
                            break
                        }
                    }
                }
            } else if !exited {
                if killSent, let sent = termSentAt, ProcessInfo.processInfo.systemUptime >= sent + grace + 1.0 {
                    break
                }
                usleep(10_000)
            }
        }

        let signaled = (status & 0x7f) != 0 && (status & 0x7f) != 0x7f
        if timedOut || signaled {
            return .failure("Woozy Todo’s background helper took too long. Nothing was confirmed.")
        }
        let exitCode = (status >> 8) & 0xff
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if exitCode == 0, object?["ok"] as? Bool != false { return .success(data) }
        let reason = (object?["refused"] as? String) ?? (object?["error"] as? String) ?? "Woozy Todo’s background helper failed, with no reason given."
        return .failure(String(reason.prefix(240)))
    }
}
