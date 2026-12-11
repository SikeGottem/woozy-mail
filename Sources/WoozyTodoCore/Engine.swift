// Runs engine/woozyctl for the panel's click actions (approvals, Start in Claude, calendar moves and blocks, deadline answers) and checks what comes back.
#if canImport(Darwin)
import Darwin
#elseif os(Windows)
import WinSDK
#endif
import Dispatch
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

    /// Refuses anything but a new Code thread link and a launcher script in a briefs folder, so nothing else can be opened through this path.
    public static func decode(_ data: Data) -> StartPlan? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["ok"] as? Bool == true,
              let rawURL = object["url"] as? String, let url = URL(string: rawURL),
              url.scheme == "claude", url.host == "code", url.path == "/new",
              let script = object["terminal_script"] as? String,
              Self.isValidBriefScript(script),
              let brief = object["brief_path"] as? String else { return nil }
        return StartPlan(title: object["title"] as? String ?? "", url: url, folder: object["folder"] as? String, briefPath: brief,
                         terminalScript: URL(fileURLWithPath: script))
    }

    private static func isValidBriefScript(_ script: String) -> Bool {
        #if os(Windows)
        // Require a local drive-letter absolute path (reject UNC paths like \\server\share and relative paths) with no ".." traversal.
        guard script.count >= 4 else { return false }
        let idx1 = script.index(after: script.startIndex)
        let idx2 = script.index(after: idx1)
        let drive = script[script.startIndex]
        guard drive.isASCII, drive.isLetter, script[idx1] == ":", script[idx2] == "\\" || script[idx2] == "/" else { return false }
        let normalized = script.replacingOccurrences(of: "\\", with: "/")
        let components = normalized.split(separator: "/")
        guard !components.contains(".."), let fileName = components.last else { return false }
        let lowerFile = fileName.lowercased()
        let allowedExt = lowerFile.hasSuffix(".cmd") || lowerFile.hasSuffix(".bat") || lowerFile.hasSuffix(".ps1") || lowerFile.hasSuffix(".command")
        guard allowedExt else { return false }
        let parent = (normalized as NSString).deletingLastPathComponent.lowercased()
        return parent.hasSuffix("/briefs")
        #else
        return script.hasPrefix("/")
            && script.hasSuffix(".command")
            && (script as NSString).deletingLastPathComponent.hasSuffix("/briefs")
        #endif
    }
}

#if !os(Windows)
/// Asks launchd to start the installed background helper. Without -k this leaves a running one alone, and it loads nothing: with no agent installed it only fails.
public func helperStartArguments(uid: uid_t) -> [String] { ["kickstart", "gui/\(uid)/com.woozy.todo-engine"] }
#endif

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

    public init(woozyctl: String = EngineCommands.defaultWoozyctl(), python: String = EngineCommands.defaultPython(), timeoutSeconds: TimeInterval = 60,
                extraEnvironment: [String: String] = [:]) {
        self.woozyctl = woozyctl
        self.python = python
        self.timeoutSeconds = timeoutSeconds
        self.extraEnvironment = extraEnvironment
    }

    /// The default Python executable: `/usr/bin/python3` on macOS, or the first real `python.exe`/`python3.exe`/`py.exe` on Windows.
    public static func defaultPython(environment: [String: String] = ProcessInfo.processInfo.environment) -> String {
        #if os(Windows)
        let fm = FileManager.default
        let pathValue = TodoPlatformPaths.environmentValue("PATH", in: environment) ?? ""
        let dirs = pathValue
            .split(separator: ";")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }
            .filter { !$0.isEmpty }
        func validExecutable(_ candidate: String) -> Bool {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: candidate, isDirectory: &isDir), !isDir.boolValue else { return false }
            // Skip 0-byte Microsoft Store App Execution Alias stubs under WindowsApps.
            if candidate.lowercased().contains("\\microsoft\\windowsapps\\"),
               let size = TodoPlatformPaths.fileSize(atPath: candidate, using: fm),
               size == 0 { return false }
            return true
        }
        for name in ["python.exe", "python3.exe"] {
            for dir in dirs {
                let candidate = TodoPlatformPaths.joining(dir, name)
                if validExecutable(candidate) { return candidate }
            }
        }
        let systemRoot = TodoPlatformPaths.environmentValue("SystemRoot", in: environment) ?? "C:\\Windows"
        let pyLauncher = TodoPlatformPaths.joining(systemRoot, "py.exe")
        if validExecutable(pyLauncher) { return pyLauncher }
        return "python.exe"
        #else
        return "/usr/bin/python3"
        #endif
    }

    /// WOOZY_TODO_ENGINE names the engine folder; otherwise the repo's place, which the engine's install steps also assume.
    public static func defaultWoozyctl(environment: [String: String] = ProcessInfo.processInfo.environment) -> String {
        if let folder = TodoPlatformPaths.environmentValue("WOOZY_TODO_ENGINE", in: environment), !folder.isEmpty {
            return TodoPlatformPaths.joining(TodoPlatformPaths.expandTilde(folder), "woozyctl")
        }
        return TodoPlatformPaths.joining(TodoPlatformPaths.homeDirectory(environment: environment), "Developer", "woozy-todo", "engine", "woozyctl")
    }

    public var canReschedule: Bool { true }

    /// Whether woozyctl is here to run. The to-do bar works without it; only the engine’s own actions need it.
    public var isInstalled: Bool {
        #if os(Windows)
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: woozyctl, isDirectory: &isDir) && !isDir.boolValue
        #else
        return FileManager.default.isExecutableFile(atPath: woozyctl)
        #endif
    }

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

        #if os(Windows)
        return runBlockingWindows(python: python, script: script, arguments: arguments, timeout: timeout, extra: extra)
        #else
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
        return parseEngineOutcome(data: data, exitCode: exitCode)
        #endif
    }

    private static func parseEngineOutcome(data: Data, exitCode: Int32) -> EngineOutcome<Data> {
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if exitCode == 0, object?["ok"] as? Bool != false { return .success(data) }
        let reason = (object?["refused"] as? String) ?? (object?["error"] as? String) ?? "Woozy Todo’s background helper failed, with no reason given."
        return .failure(String(reason.prefix(240)))
    }

    #if os(Windows)
    /// Thread-safe accumulator and cancellation hook for the synchronous Win32 pipe reader thread.
    private final class WindowsPipeReaderState: @unchecked Sendable {
        let lock = NSLock()
        let done = DispatchSemaphore(value: 0)
        private var data = Data()
        private var threadHandle: HANDLE?
        private var cancelled = false
        private let maxBytes = 16 * 1024 * 1024

        /// Registers the reader thread's duplicated Win32 handle. Returns false if cancellation already occurred.
        func registerThreadHandle(_ handle: HANDLE?) -> Bool {
            lock.withLock {
                if cancelled {
                    if let handle { _ = CloseHandle(handle) }
                    return false
                }
                threadHandle = handle
                return true
            }
        }

        func append(_ buffer: [UInt8], count: Int) {
            guard count > 0 else { return }
            lock.withLock {
                let remaining = maxBytes - data.count
                guard remaining > 0 else { return }
                data.append(buffer, count: min(count, remaining))
            }
        }

        func cancel() {
            let handle: HANDLE? = lock.withLock {
                cancelled = true
                return threadHandle
            }
            if let handle {
                _ = CancelSynchronousIo(handle)
            }
        }

        func finishCleanup() {
            let handle: HANDLE? = lock.withLock {
                let current = threadHandle
                threadHandle = nil
                return current
            }
            if let handle {
                _ = CloseHandle(handle)
            }
        }

        func snapshotData() -> Data {
            lock.withLock { data }
        }

        deinit { finishCleanup() }
    }

    /// Quotes one argument using standard MSVCRT CommandLineToArgvW rules (zero shell invocation).
    private static func quoteWindowsArgument(_ arg: String) -> String {
        let needsQuotes = arg.isEmpty || arg.contains(where: { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\u{0B}" || $0 == "\"" })
        guard needsQuotes else { return arg }
        var out = "\""
        var backslashes = 0
        for ch in arg {
            if ch == "\\" {
                backslashes += 1
            } else if ch == "\"" {
                out.append(String(repeating: "\\", count: backslashes * 2 + 1))
                out.append("\"")
                backslashes = 0
            } else {
                if backslashes > 0 {
                    out.append(String(repeating: "\\", count: backslashes))
                    backslashes = 0
                }
                out.append(ch)
            }
        }
        if backslashes > 0 {
            out.append(String(repeating: "\\", count: backslashes * 2))
        }
        out.append("\"")
        return out
    }

    private static func buildWindowsEnvironmentBlock(extra: [String: String]) -> [WCHAR] {
        var merged = ProcessInfo.processInfo.environment
        func setCaseInsensitive(_ key: String, _ value: String) {
            for existing in Array(merged.keys) where existing.caseInsensitiveCompare(key) == .orderedSame {
                merged.removeValue(forKey: existing)
            }
            merged[key] = value
        }
        for (key, value) in extra {
            setCaseInsensitive(key, value)
        }
        setCaseInsensitive("WOOZY_TODO_ACTOR", "panel")

        let sortedEntries = merged.sorted {
            $0.key.compare($1.key, options: [.caseInsensitive, .literal]) == .orderedAscending
        }
        var block: [WCHAR] = []
        for (key, value) in sortedEntries {
            guard !key.isEmpty, !key.contains("="), !key.contains("\0"), !value.contains("\0") else { continue }
            block.append(contentsOf: "\(key)=\(value)".utf16)
            block.append(0)
        }
        if block.isEmpty { block.append(0) }
        block.append(0)
        return block
    }

    private static func runBlockingWindows(python: String, script: String, arguments: [String], timeout: TimeInterval, extra: [String: String]) -> EngineOutcome<Data> {
        // Refuse batch wrappers so cmd.exe is never invoked implicitly.
        let lowerPython = python.lowercased()
        guard !lowerPython.hasSuffix(".cmd"), !lowerPython.hasSuffix(".bat") else {
            return .failure("Woozy Todo’s background helper couldn’t start.")
        }
        // Resolve bare executable names without letting CreateProcessW(nil, ...) search the current working directory.
        let resolvedPython: String
        if python.contains("\\") || python.contains("/") || FileManager.default.fileExists(atPath: python) {
            resolvedPython = python
        } else {
            let discovered = Self.defaultPython()
            guard discovered.contains("\\") || discovered.contains("/") || FileManager.default.fileExists(atPath: discovered) else {
                return .failure("Woozy Todo’s background helper couldn’t start.")
            }
            resolvedPython = discovered
        }

        var sa = SECURITY_ATTRIBUTES()
        sa.nLength = DWORD(MemoryLayout<SECURITY_ATTRIBUTES>.size)
        sa.lpSecurityDescriptor = nil
        sa.bInheritHandle = true

        var readPipe: HANDLE?
        var writePipe: HANDLE?
        guard CreatePipe(&readPipe, &writePipe, &sa, 0), let outRead = readPipe, let outWrite = writePipe else {
            return .failure("Woozy Todo’s background helper couldn’t start.")
        }
        var activeRead: HANDLE? = outRead
        var activeWrite: HANDLE? = outWrite
        defer {
            if let h = activeWrite { _ = CloseHandle(h) }
            if let h = activeRead { _ = CloseHandle(h) }
        }
        // Parent's read end must not be inherited by the child, or EOF will never arrive.
        guard SetHandleInformation(outRead, DWORD(HANDLE_FLAG_INHERIT), 0) else {
            return .failure("Woozy Todo’s background helper couldn’t start.")
        }

        let nulCreated: HANDLE? = "NUL".withCString(encodedAs: UTF16.self) { wide in
            CreateFileW(
                wide,
                DWORD(GENERIC_READ) | DWORD(GENERIC_WRITE),
                DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE),
                &sa,
                DWORD(OPEN_EXISTING),
                DWORD(FILE_ATTRIBUTE_NORMAL),
                nil
            )
        }
        guard let nulHandle = nulCreated, nulHandle != INVALID_HANDLE_VALUE else {
            return .failure("Woozy Todo’s background helper couldn’t start.")
        }
        var activeNul: HANDLE? = nulHandle
        defer {
            if let h = activeNul { _ = CloseHandle(h) }
        }

        // Anonymous job object ensures both the child and any grandchildren terminate cleanly on timeout or crash.
        let jobHandle = CreateJobObjectW(nil, nil)
        if let jobHandle {
            var limitInfo = JOBOBJECT_EXTENDED_LIMIT_INFORMATION()
            limitInfo.BasicLimitInformation.LimitFlags = DWORD(JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE)
            _ = SetInformationJobObject(
                jobHandle,
                JobObjectExtendedLimitInformation,
                &limitInfo,
                DWORD(MemoryLayout<JOBOBJECT_EXTENDED_LIMIT_INFORMATION>.size)
            )
        }
        defer {
            if let jobHandle { _ = CloseHandle(jobHandle) }
        }

        let fullArgs = [resolvedPython, script] + arguments + ["--json"]
        let commandLine = fullArgs.map(quoteWindowsArgument).joined(separator: " ")
        var commandLineBuffer: [WCHAR] = Array(commandLine.utf16) + [0]
        var envBlock = buildWindowsEnvironmentBlock(extra: extra)

        var startupInfo = STARTUPINFOW()
        startupInfo.cb = DWORD(MemoryLayout<STARTUPINFOW>.size)
        startupInfo.dwFlags = DWORD(STARTF_USESTDHANDLES)
        startupInfo.hStdInput = nulHandle
        startupInfo.hStdOutput = outWrite
        startupInfo.hStdError = nulHandle

        var processInfo = PROCESS_INFORMATION()
        let creationFlags = DWORD(CREATE_NO_WINDOW | CREATE_SUSPENDED | CREATE_UNICODE_ENVIRONMENT)
        let spawned: Bool = envBlock.withUnsafeMutableBytes { envRaw in
            resolvedPython.withCString(encodedAs: UTF16.self) { appWide in
                commandLineBuffer.withUnsafeMutableBufferPointer { cmdBuf in
                    CreateProcessW(
                        appWide,
                        cmdBuf.baseAddress,
                        nil,
                        nil,
                        true,
                        creationFlags,
                        envRaw.baseAddress,
                        nil,
                        &startupInfo,
                        &processInfo
                    )
                }
            }
        }
        guard spawned, let childProcess = processInfo.hProcess, let childThread = processInfo.hThread else {
            return .failure("Woozy Todo’s background helper couldn’t start.")
        }
        defer { _ = CloseHandle(childProcess) }

        if let jobHandle {
            _ = AssignProcessToJobObject(jobHandle, childProcess)
        }
        _ = ResumeThread(childThread)
        _ = CloseHandle(childThread)

        // Close parent's copies of child-side handles immediately so stdout reaches EOF when child exits.
        _ = CloseHandle(outWrite)
        activeWrite = nil
        _ = CloseHandle(nulHandle)
        activeNul = nil

        // Drain stdout on a dedicated thread that owns and closes outRead so CloseHandle never deadlocks if drain times out.
        let readerState = WindowsPipeReaderState()
        let readHandleForThread = outRead
        activeRead = nil
        let readerThread = Thread {
            defer {
                _ = CloseHandle(readHandleForThread)
                readerState.done.signal()
            }
            var dupThread: HANDLE?
            _ = DuplicateHandle(
                GetCurrentProcess(),
                GetCurrentThread(),
                GetCurrentProcess(),
                &dupThread,
                0,
                false,
                DWORD(DUPLICATE_SAME_ACCESS)
            )
            guard readerState.registerThreadHandle(dupThread) else { return }
            var buffer = [UInt8](repeating: 0, count: 16_384)
            while true {
                var bytesRead: DWORD = 0
                let ok = ReadFile(readHandleForThread, &buffer, DWORD(buffer.count), &bytesRead, nil)
                if ok && bytesRead > 0 {
                    readerState.append(buffer, count: Int(bytesRead))
                } else {
                    break
                }
            }
        }
        readerThread.start()

        let waitMs: DWORD = timeout.isFinite
            ? DWORD(min(Double(UInt32.max - 1), max(0.0, timeout * 1000.0)))
            : WinSDK.INFINITE
        let waitResult = WaitForSingleObject(childProcess, waitMs)

        if waitResult == DWORD(WAIT_TIMEOUT) {
            if let jobHandle {
                _ = TerminateJobObject(jobHandle, 1)
            }
            _ = TerminateProcess(childProcess, 1)
            _ = WaitForSingleObject(childProcess, 1000)
            // Unblock reader thread safely before closing the pipe handle to avoid Win32 CloseHandle deadlock.
            readerState.cancel()
            if readerState.done.wait(timeout: .now() + 0.5) == .timedOut {
                readerState.cancel()
                _ = readerState.done.wait(timeout: .now() + 0.5)
            }
            readerState.finishCleanup()
            return .failure("Woozy Todo’s background helper took too long. Nothing was confirmed.")
        }

        var rawExit: DWORD = 1
        _ = GetExitCodeProcess(childProcess, &rawExit)
        if readerState.done.wait(timeout: .now() + 2.0) == .timedOut {
            readerState.cancel()
            if readerState.done.wait(timeout: .now() + 0.5) == .timedOut {
                readerState.cancel()
                _ = readerState.done.wait(timeout: .now() + 0.5)
            }
        }
        readerState.finishCleanup()
        return parseEngineOutcome(data: readerState.snapshotData(), exitCode: Int32(bitPattern: rawExit))
    }
    #endif
}
