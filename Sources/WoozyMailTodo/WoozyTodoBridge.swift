// Writes Make task results to Woozy Todo by running its engine (woozyctl add-task / complete-task) with an argument array, and reads its project names.
import Foundation
import WoozyMailCore
import WoozyTodoCore

/// Woozy Todo through `woozyctl`, the same engine its panel and every Claude session use. Never touches its database directly.
public struct WoozyTodoBridge: TodoBridge {
    /// Recorded by the engine in its change log as "via woozy-todo engine (woozy-mail)". Deliberately not "panel": that name lifts the
    /// engine's parking of cancel and deadline changes. A task dropped here waits for a yes in Woozy Todo, and nothing gets round that.
    public static let actor = "woozy-mail"

    let runner: CommandRunning
    let python: String
    let woozyctl: String
    /// Added to every call. Tests point WOOZY_TODO_DB and WOOZY_TODO_HOME at a temp copy here.
    let environment: [String: String]
    let now: @Sendable () -> Date
    let stateCache: StateFileCache
    let readLimiter: WoozyTodoConcurrencyLimiter

    public init(runner: CommandRunning = ProcessRunner(), environment: [String: String] = [:], woozyctlPath: String? = nil,
                python: String = EngineCommands.defaultPython(), now: @escaping @Sendable () -> Date = { Date() }) {
        self.runner = runner
        self.environment = environment
        self.woozyctl = woozyctlPath ?? Self.defaultWoozyctl()
        self.python = python
        self.now = now
        self.stateCache = StateFileCache()
        self.readLimiter = WoozyTodoConcurrencyLimiter(limit: 4)
    }

    /// WOOZY_TODO_ENGINE names the engine folder; otherwise the checkout Woozy Todo's own panel and launch agent use.
    public static func defaultWoozyctl(environment: [String: String] = ProcessInfo.processInfo.environment) -> String {
        if let folder = TodoPlatformPaths.environmentValue("WOOZY_TODO_ENGINE", in: environment), !folder.isEmpty {
            return TodoPlatformPaths.joining(TodoPlatformPaths.expandTilde(folder), "woozyctl")
        }
        return TodoPlatformPaths.joining(TodoPlatformPaths.homeDirectory(environment: environment), "Developer", "woozy-todo", "engine", "woozyctl")
    }

    /// Read-only: the engine is there and `list-tasks` answers.
    public func isAvailable() async -> Bool {
        #if os(Windows)
        var woozyIsDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: woozyctl, isDirectory: &woozyIsDir), !woozyIsDir.boolValue else { return false }
        if python.contains("\\") || python.contains("/") {
            var pyIsDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: python, isDirectory: &pyIsDir), !pyIsDir.boolValue else { return false }
        }
        #else
        guard FileManager.default.fileExists(atPath: woozyctl), FileManager.default.isExecutableFile(atPath: python) else { return false }
        #endif
        return (try? await call(["list-tasks"], timeout: 20)) != nil
    }

    public func addTask(_ task: NewTask) async throws -> CreatedTask {
        let result = try await call(Self.addTaskArguments(task, today: LocalTime.dayString(now())), timeout: 60)
        guard let row = result["task"] as? [String: Any], let id = Self.int(row["id"]) else {
            throw MailError("Woozy Todo saved nothing it could report back. Check the panel before trying again.")
        }
        return CreatedTask(id: id, title: row["title"] as? String ?? task.title, changeID: result["change_id"] as? String)
    }

    /// Runs only from the user's Undo click straight after Make task. The engine refuses if the task has changed since.
    public func undoChange(id: String) async throws {
        _ = try await call(["undo-change", "--", id], timeout: 60)
    }

    /// Runs only from the user's "Mark done" click after a reply, which is the explicit confirmation the engine asks for, the same way
    /// Woozy Todo's panel passes it for a click. Nothing else in Woozy Mail calls this.
    public func completeTask(id: Int) async throws {
        _ = try await call(Self.completeTaskArguments(id: id), timeout: 60)
    }

    /// Active and on-hold project names. `get-state --no-network` reads the cache only; the engine rewrites its derived state.json as
    /// it does after every write.
    public func projects() async -> [String] {
        guard let state = try? await call(["get-state", "--no-network"], timeout: 30) else { return [] }
        return (state["projects"] as? [String] ?? []).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    // MARK: - Arguments

    /// Values go as `--flag=value` and the title after `--`, so text starting with a dash can never become a flag.
    static func addTaskArguments(_ task: NewTask, today: String) -> [String] {
        var arguments = ["add-task", "--section=\(section(for: task.deadline, today: today))", "--priority=\(task.priority.rawValue)"]
        if let deadline = task.deadline {
            arguments.append("--due-date=\(deadline.date)")
            if let time = deadline.time, !time.isEmpty { arguments.append("--due-time=\(time)") }
            arguments.append("--due-source=\(dueSource(deadline, senderLine: task.senderLine))")
        }
        let description = description(for: task)
        if !description.isEmpty { arguments.append("--description=\(description)") }
        if let project = task.project?.trimmingCharacters(in: .whitespaces), !project.isEmpty { arguments.append("--project=\(project)") }
        arguments.append("--note=Made from an email in Woozy Mail.")
        arguments += ["--", oneLine(task.title, limit: 200)]
        return arguments
    }

    static func completeTaskArguments(id: Int) -> [String] {
        ["complete-task", String(id), "--confirmed-by-ethan", "--note=Clicked Mark done in Woozy Mail after replying to the email."]
    }

    /// Due today or earlier goes in Today; anything else in This week, Woozy Todo's own default.
    static func section(for deadline: BriefDeadline?, today: String) -> String {
        guard let deadline else { return "this_week" }
        return deadline.date <= today ? "today" : "this_week"
    }

    static func dueSource(_ deadline: BriefDeadline, senderLine: String) -> String {
        let quote = oneLine(deadline.quote, limit: 160)
        let who = oneLine(senderLine, limit: 60)
        return who.isEmpty ? "Email: \"\(quote)\"" : "Email from \(who): \"\(quote)\""
    }

    static func description(for task: NewTask) -> String {
        var lines: [String] = []
        let who = oneLine(task.senderLine, limit: 120)
        if !who.isEmpty { lines.append("Source: email from \(who)") }
        if let url = task.threadURL { lines.append("Email: \(url.absoluteString)") }
        return lines.joined(separator: "\n")
    }

    static func oneLine(_ text: String, limit: Int) -> String {
        let flat = text.split(whereSeparator: { $0.isNewline || $0 == "\t" }).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return flat.count > limit ? String(flat.prefix(limit)) : flat
    }

    // MARK: - Running

    func call(_ arguments: [String], stdin: String? = nil, timeout: TimeInterval) async throws -> [String: Any] {
        try Self.read(try await run(arguments, stdin: stdin, timeout: timeout))
    }

    func run(_ arguments: [String], stdin: String? = nil, timeout: TimeInterval) async throws -> ShellResult {
        guard FileManager.default.fileExists(atPath: woozyctl) else { throw MailError("Woozy Todo wasn't found at \(woozyctl).") }
        var env = environment
        env["WOOZY_TODO_ACTOR"] = Self.actor
        return try await runner.run(python, [woozyctl, "--json"] + arguments, stdin: stdin, environment: env, timeout: timeout)
    }

    private static func object(_ result: ShellResult) -> [String: Any]? {
        let text = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.data(using: .utf8).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
    }

    /// The engine kept the change for a yes in Woozy Todo and changed nothing.
    static func isParked(_ result: ShellResult) -> Bool {
        guard let object = object(result) else { return false }
        return object["needs_ethan"] != nil || object["confirmation_id"] != nil
    }

    static func read(_ result: ShellResult) throws -> [String: Any] {
        let object = object(result)
        if isParked(result) {
            throw MailError("Woozy Todo parked this for your approval in its panel. Nothing changed yet.")
        }
        if result.succeeded, let object, object["ok"] as? Bool != false { return object }
        if let reason = (object?["refused"] as? String) ?? (object?["error"] as? String), !reason.isEmpty {
            throw MailError("Woozy Todo said: \(oneLine(reason, limit: 240))")
        }
        // An engine from before a command existed: argparse names the command it does not know.
        if result.stderr.contains("invalid choice:") {
            throw MailError("Woozy Todo's engine is older than Woozy Mail. Update Woozy Todo, then try again.")
        }
        let line = result.stderr.split(whereSeparator: \.isNewline).last.map(String.init) ?? ""
        throw MailError(line.isEmpty ? "Woozy Todo failed with no reason given." : "Woozy Todo failed: \(oneLine(line, limit: 200))")
    }
}

/// Caches parsed `state.json` keyed by file path, size, modification time, and inode so unchanged 4-second polls skip file reads and JSON parsing.
final class StateFileCache: @unchecked Sendable {
    private struct Entry {
        let path: String
        let size: Int64
        let mtime: TimeInterval
        let inode: UInt64
        let day: TodoDay
    }

    private let lock = NSLock()
    private var cached: Entry?
    private var _readCount = 0

    var readCount: Int { lock.withLock { _readCount } }

    func invalidate() {
        lock.withLock { cached = nil }
    }

    func load(path: String, parse: (Data) throws -> TodoDay) throws -> TodoDay {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path) else {
            lock.withLock { cached = nil }
            throw MailError("Woozy Todo's list wasn't found. Open Woozy Todo once so it writes it.")
        }
        let size = TodoPlatformPaths.fileSize(in: attrs) ?? -1
        let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? -1
        let inode = TodoPlatformPaths.fileIndex(atPath: path) ?? (attrs[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
        if let hit: TodoDay = lock.withLock({
            guard let entry = cached,
                  entry.path == path,
                  entry.size == size,
                  entry.mtime == mtime,
                  entry.inode == inode else { return nil }
            return entry.day
        }) {
            return hit
        }
        guard let data = FileManager.default.contents(atPath: path) else {
            lock.withLock { cached = nil }
            throw MailError("Woozy Todo's list wasn't found. Open Woozy Todo once so it writes it.")
        }
        let day = try parse(data)
        lock.withLock {
            _readCount += 1
            cached = Entry(path: path, size: size, mtime: mtime, inode: inode, day: day)
        }
        return day
    }
}

/// Cancellation-aware async concurrency limiter that bounds simultaneous `woozyctl` read subprocesses.
final class WoozyTodoConcurrencyLimiter: @unchecked Sendable {
    private struct Waiter {
        let id: UUID
        let continuation: CheckedContinuation<Void, Error>
    }

    private let lock = NSLock()
    private var available: Int
    private var waiters: [Waiter] = []

    init(limit: Int) {
        self.available = max(1, limit)
    }

    func withPermit<T>(_ operation: () async throws -> T) async throws -> T {
        try await acquire()
        defer { release() }
        try Task.checkCancellation()
        return try await operation()
    }

    private func acquire() async throws {
        try Task.checkCancellation()
        let waiterID = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                var immediate: Result<Void, Error>?
                lock.withLock {
                    if Task.isCancelled {
                        immediate = .failure(CancellationError())
                    } else if available > 0 {
                        available -= 1
                        immediate = .success(())
                    } else {
                        waiters.append(Waiter(id: waiterID, continuation: continuation))
                    }
                }
                if let immediate {
                    continuation.resume(with: immediate)
                }
            }
        } onCancel: {
            let cancelled: CheckedContinuation<Void, Error>? = lock.withLock {
                if let index = waiters.firstIndex(where: { $0.id == waiterID }) {
                    return waiters.remove(at: index).continuation
                }
                return nil
            }
            cancelled?.resume(throwing: CancellationError())
        }
    }

    private func release() {
        let next: CheckedContinuation<Void, Error>? = lock.withLock {
            if !waiters.isEmpty {
                return waiters.removeFirst().continuation
            }
            available += 1
            return nil
        }
        next?.resume(returning: ())
    }
}
