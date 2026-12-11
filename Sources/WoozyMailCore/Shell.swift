// Runs a command-line tool (gog, claude, woozyctl) with arguments passed as an array, never through a shell, with a timeout.
import Foundation
import Synchronization

public struct ShellResult: Sendable {
    public var status: Int32
    public var stdout: String
    public var stderr: String
    public var succeeded: Bool { status == 0 }
    public init(status: Int32, stdout: String, stderr: String) { self.status = status; self.stdout = stdout; self.stderr = stderr }
}

/// A tool was stopped for taking too long. Kept apart from other failures because a command that changes something (a send)
/// may have done it before it was stopped.
public struct CommandTimedOut: Error, LocalizedError, Hashable, Sendable {
    public var tool: String
    public var seconds: Int
    public init(tool: String, seconds: Int) { self.tool = tool; self.seconds = seconds }
    public var errorDescription: String? { "\(tool) took longer than \(seconds) seconds." }
}

public protocol CommandRunning: Sendable {
    /// Arguments are passed as-is; nothing is interpreted by a shell, so email text can never become a command.
    func run(_ executable: String, _ arguments: [String], stdin: String?, environment: [String: String]?, timeout: TimeInterval) async throws -> ShellResult
}

public extension CommandRunning {
    func run(_ executable: String, _ arguments: [String], stdin: String? = nil, timeout: TimeInterval = 90) async throws -> ShellResult {
        try await run(executable, arguments, stdin: stdin, environment: nil, timeout: timeout)
    }
}

public struct ProcessRunner: CommandRunning {
    /// How long a timed-out child gets after SIGTERM before SIGKILL.
    static let killGrace: TimeInterval = 5
    /// How long we keep draining pipes after a child exits (bounds grandchild-held pipes).
    static let drainGrace: TimeInterval = 2
    /// Cap per output stream (stdout / stderr) so runaway output cannot exhaust memory.
    static let maxOutputBytes = 32 * 1024 * 1024

    let killGrace: TimeInterval
    let drainGrace: TimeInterval
    let maxOutputBytes: Int

    public init() {
        self.killGrace = Self.killGrace
        self.drainGrace = Self.drainGrace
        self.maxOutputBytes = Self.maxOutputBytes
    }

    init(killGrace: TimeInterval = Self.killGrace, drainGrace: TimeInterval = Self.drainGrace, maxOutputBytes: Int = Self.maxOutputBytes) {
        self.killGrace = killGrace
        self.drainGrace = drainGrace
        self.maxOutputBytes = maxOutputBytes
    }

    public func run(_ executable: String, _ arguments: [String], stdin: String?, environment: [String: String]?, timeout: TimeInterval) async throws -> ShellResult {
        let session = ProcessSession(
            executable: executable,
            arguments: arguments,
            stdinData: stdin.flatMap { $0.isEmpty ? nil : Data($0.utf8) },
            environment: environment,
            timeout: timeout,
            killGrace: killGrace,
            drainGrace: drainGrace,
            maxOutputBytes: maxOutputBytes,
            onOutput: nil
        )
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                session.start(continuation: continuation)
            }
        } onCancel: {
            session.cancel()
        }
    }
}

/// Event-driven child-process session serialized on a private GCD queue: zero blocking threads, bounded output capture,
/// incremental UTF-8 streaming, non-blocking stdin delivery, and bounded post-exit pipe drain.
final class ProcessSession: @unchecked Sendable {
    private let queue = DispatchQueue(label: "woozy-mail.process", qos: .userInitiated)
    private let executable: String
    private let arguments: [String]
    private let stdinData: Data?
    private let environment: [String: String]?
    private let timeout: TimeInterval
    private let killGrace: TimeInterval
    private let drainGrace: TimeInterval
    private let maxOutputBytes: Int
    private let onOutput: (@Sendable (String) -> Void)?

    private var continuation: CheckedContinuation<ShellResult, Error>?
    private var process: Process?
    private var outSource: DispatchSourceRead?
    private var errSource: DispatchSourceRead?
    private var writeSource: DispatchSourceWrite?
    private var outReadHandle: FileHandle?
    private var errReadHandle: FileHandle?
    private var timeoutTimer: DispatchSourceTimer?
    private var killTimer: DispatchSourceTimer?
    private var drainTimer: DispatchSourceTimer?

    private var outData = Data()
    private var errData = Data()
    private var outDecoder = UTF8StreamDecoder()
    private var errDecoder = UTF8StreamDecoder()
    private var stdinOffset = 0

    private var started = false
    private var processExited = false
    private var terminationStatus: Int32 = 0
    private var openPipes = 0
    private var didTimeOut = false
    private var wasCancelled = false
    private var finished = false

    init(executable: String, arguments: [String], stdinData: Data?, environment: [String: String]?,
         timeout: TimeInterval, killGrace: TimeInterval, drainGrace: TimeInterval, maxOutputBytes: Int,
         onOutput: (@Sendable (String) -> Void)?) {
        self.executable = executable
        self.arguments = arguments
        self.stdinData = stdinData
        self.environment = environment
        self.timeout = timeout
        self.killGrace = killGrace
        self.drainGrace = drainGrace
        self.maxOutputBytes = maxOutputBytes
        self.onOutput = onOutput
    }

    func start(continuation: CheckedContinuation<ShellResult, Error>) {
        queue.async { self.handleStart(continuation) }
    }

    func cancel() {
        queue.async { self.handleCancel() }
    }

    private func handleStart(_ continuation: CheckedContinuation<ShellResult, Error>) {
        self.continuation = continuation
        if wasCancelled {
            finish()
            return
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        var env = ProcessInfo.processInfo.environment
        // A GUI app gets a bare PATH; these are where gog, claude and python live.
        let extra = ["/opt/homebrew/bin", "/usr/local/bin", NSHomeDirectory() + "/.local/bin", "/usr/bin", "/bin"]
        env["PATH"] = (extra + [env["PATH"] ?? ""]).joined(separator: ":")
        env["TZ"] = LocalTime.identifier
        for (key, value) in environment ?? [:] { env[key] = value }
        process.environment = env

        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        let inputPipe: Pipe?
        if stdinData != nil {
            let pipe = Pipe()
            process.standardInput = pipe
            inputPipe = pipe
        } else {
            // Nothing to read: a tool that asks a question gets end-of-file and fails, rather than waiting for good.
            process.standardInput = FileHandle.nullDevice
            inputPipe = nil
        }

        process.terminationHandler = { [self] proc in
            let status = proc.terminationStatus
            self.queue.async { self.handleTermination(status: status) }
        }

        do {
            try process.run()
        } catch {
            process.terminationHandler = nil
            try? out.fileHandleForReading.close()
            try? out.fileHandleForWriting.close()
            try? err.fileHandleForReading.close()
            try? err.fileHandleForWriting.close()
            if let inputPipe {
                try? inputPipe.fileHandleForReading.close()
                try? inputPipe.fileHandleForWriting.close()
            }
            finished = true
            let cont = self.continuation
            self.continuation = nil
            cont?.resume(throwing: MailError("Could not start \(executable): \(error.localizedDescription)"))
            return
        }

        self.process = process
        self.started = true
        self.openPipes = 2

        installReadSource(pipe: out, isStdout: true)
        installReadSource(pipe: err, isStdout: false)
        if let inputPipe, let stdinData {
            installWriteSource(pipe: inputPipe, data: stdinData)
        }
        installTimeoutTimer()
    }

    private func installReadSource(pipe: Pipe, isStdout: Bool) {
        let handle = pipe.fileHandleForReading
        let fd = handle.fileDescriptor
        let flags = fcntl(fd, F_GETFL)
        if flags >= 0 { _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK) }

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        if isStdout {
            outSource = source
            outReadHandle = handle
        } else {
            errSource = source
            errReadHandle = handle
        }
        source.setEventHandler { [self] in
            self.drainReadFD(fd, isStdout: isStdout, closeOnEOF: true)
        }
        source.setCancelHandler {
            // Keep `pipe` alive until the handle closes so FileHandle.deinit never races or double-closes.
            _ = pipe
            try? handle.close()
        }
        source.resume()
    }

    private func installWriteSource(pipe: Pipe, data: Data) {
        let handle = pipe.fileHandleForWriting
        let fd = handle.fileDescriptor
        // A child that exits before reading all of stdin must give EPIPE, not a SIGPIPE that kills the whole app.
        _ = fcntl(fd, F_SETNOSIGPIPE, 1)
        let flags = fcntl(fd, F_GETFL)
        if flags >= 0 { _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK) }

        let source = DispatchSource.makeWriteSource(fileDescriptor: fd, queue: queue)
        writeSource = source
        source.setEventHandler { [self] in
            guard self.writeSource != nil else { return }
            while self.stdinOffset < data.count {
                let written = data.withUnsafeBytes { raw -> Int in
                    guard let base = raw.baseAddress else { return 0 }
                    return Darwin.write(fd, base.advanced(by: self.stdinOffset), data.count - self.stdinOffset)
                }
                if written > 0 {
                    self.stdinOffset += written
                } else if written < 0 {
                    if errno == EINTR { continue }
                    if errno == EAGAIN || errno == EWOULDBLOCK { return }
                    // EPIPE or other fatal write error: child closed stdin.
                    self.cancelWriteSource()
                    return
                } else {
                    self.cancelWriteSource()
                    return
                }
            }
            self.cancelWriteSource()
        }
        source.setCancelHandler {
            _ = pipe
            try? handle.close()
        }
        source.resume()
    }

    private func installTimeoutTimer() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + max(0, timeout))
        timer.setEventHandler { [self] in
            self.handleTimeout()
        }
        timeoutTimer = timer
        timer.resume()
    }

    private func drainReadFD(_ fd: Int32, isStdout: Bool, closeOnEOF: Bool) {
        guard (isStdout ? outSource : errSource) != nil else { return }
        var buffer = [UInt8](repeating: 0, count: 16_384)
        while true {
            let count = Darwin.read(fd, &buffer, buffer.count)
            if count > 0 {
                let chunk = Data(buffer[0..<count])
                appendCaptured(chunk, isStdout: isStdout)
                if let onOutput {
                    let piece = isStdout ? outDecoder.decode(chunk) : errDecoder.decode(chunk)
                    if !piece.isEmpty { onOutput(piece) }
                }
            } else if count == 0 {
                if closeOnEOF { closeReadSource(isStdout: isStdout) }
                return
            } else {
                if errno == EINTR { continue }
                if errno == EAGAIN || errno == EWOULDBLOCK { return }
                if closeOnEOF { closeReadSource(isStdout: isStdout) }
                return
            }
        }
    }

    private func appendCaptured(_ chunk: Data, isStdout: Bool) {
        if isStdout {
            let remaining = maxOutputBytes - outData.count
            if remaining > 0 {
                outData.append(chunk.count <= remaining ? chunk : chunk.prefix(remaining))
            }
        } else {
            let remaining = maxOutputBytes - errData.count
            if remaining > 0 {
                errData.append(chunk.count <= remaining ? chunk : chunk.prefix(remaining))
            }
        }
    }

    private func closeReadSource(isStdout: Bool) {
        if isStdout {
            guard let source = outSource else { return }
            outSource = nil
            outReadHandle = nil
            if let onOutput {
                let tail = outDecoder.flush()
                if !tail.isEmpty { onOutput(tail) }
            }
            source.cancel()
        } else {
            guard let source = errSource else { return }
            errSource = nil
            errReadHandle = nil
            if let onOutput {
                let tail = errDecoder.flush()
                if !tail.isEmpty { onOutput(tail) }
            }
            source.cancel()
        }
        openPipes -= 1
        maybeFinish()
    }

    private func cancelWriteSource() {
        guard let source = writeSource else { return }
        writeSource = nil
        source.cancel()
    }

    private func handleTimeout() {
        timeoutTimer?.cancel()
        timeoutTimer = nil
        // Only this flag says the timeout fired: a child that crashes on its own signal is not a timeout, and one that
        // traps SIGTERM and exits with a code still is.
        guard !finished, !processExited, let process, process.isRunning else { return }
        didTimeOut = true
        terminate(process)
    }

    private func handleCancel() {
        guard !finished else { return }
        // A stop that lands after the tool already finished changes nothing: its own result stands.
        if processExited { return }
        wasCancelled = true
        guard started, let process, process.isRunning else { return }
        terminate(process)
    }

    private func terminate(_ process: Process) {
        let pid = process.processIdentifier
        process.terminate()
        guard killTimer == nil else { return }
        // A child that ignores SIGTERM is killed outright, so we can never wait for good.
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + max(0, killGrace))
        timer.setEventHandler { [self] in
            self.killTimer?.cancel()
            self.killTimer = nil
            if !self.finished, !self.processExited, process.isRunning {
                kill(pid, SIGKILL)
            }
        }
        killTimer = timer
        timer.resume()
    }

    private func handleTermination(status: Int32) {
        guard !finished, !processExited else { return }
        processExited = true
        terminationStatus = status
        timeoutTimer?.cancel()
        timeoutTimer = nil
        killTimer?.cancel()
        killTimer = nil
        cancelWriteSource()

        if openPipes <= 0 {
            finish()
        } else {
            // Something the tool started (e.g., a grandchild or browser opener) can keep a pipe open; wait only briefly.
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + max(0, drainGrace))
            timer.setEventHandler { [self] in
                self.drainTimer?.cancel()
                self.drainTimer = nil
                self.forceCloseOpenPipes()
            }
            drainTimer = timer
            timer.resume()
        }
    }

    private func forceCloseOpenPipes() {
        guard !finished else { return }
        if let handle = outReadHandle, outSource != nil {
            drainReadFD(handle.fileDescriptor, isStdout: true, closeOnEOF: false)
            closeReadSource(isStdout: true)
        }
        if let handle = errReadHandle, errSource != nil {
            drainReadFD(handle.fileDescriptor, isStdout: false, closeOnEOF: false)
            closeReadSource(isStdout: false)
        }
        if !finished { finish() }
    }

    private func maybeFinish() {
        guard processExited, openPipes <= 0 else { return }
        finish()
    }

    private func finish() {
        guard !finished else { return }
        finished = true

        timeoutTimer?.cancel(); timeoutTimer = nil
        killTimer?.cancel(); killTimer = nil
        drainTimer?.cancel(); drainTimer = nil
        cancelWriteSource()
        if let source = outSource {
            outSource = nil
            outReadHandle = nil
            source.cancel()
        }
        if let source = errSource {
            errSource = nil
            errReadHandle = nil
            source.cancel()
        }
        process?.terminationHandler = nil
        process = nil

        let cont = continuation
        continuation = nil

        if wasCancelled {
            cont?.resume(throwing: CancellationError())
        } else if didTimeOut {
            cont?.resume(throwing: CommandTimedOut(tool: URL(fileURLWithPath: executable).lastPathComponent, seconds: Int(timeout)))
        } else {
            cont?.resume(returning: ShellResult(
                status: terminationStatus,
                stdout: String(decoding: outData, as: UTF8.self),
                stderr: String(decoding: errData, as: UTF8.self)
            ))
        }
    }
}

/// Incremental UTF-8 decoder that buffers incomplete trailing multi-byte sequences across chunk boundaries.
struct UTF8StreamDecoder {
    private var pending = Data()

    mutating func decode(_ chunk: Data) -> String {
        guard !chunk.isEmpty else { return "" }
        pending.append(chunk)
        let splitOffset = pending.withUnsafeBytes { raw -> Int in
            let count = raw.count
            guard count > 0 else { return 0 }
            var continuations = 0
            while continuations < 3 && continuations < count {
                let byte = raw[count - 1 - continuations]
                if (byte & 0xC0) == 0x80 {
                    continuations += 1
                } else {
                    break
                }
            }
            let leadIndex = count - 1 - continuations
            guard leadIndex >= 0 else { return count }
            let lead = raw[leadIndex]
            let expectedLength: Int
            switch lead {
            case 0xC2...0xDF: expectedLength = 2
            case 0xE0...0xEF: expectedLength = 3
            case 0xF0...0xF4: expectedLength = 4
            default: expectedLength = 1
            }
            let available = continuations + 1
            return available < expectedLength ? leadIndex : count
        }
        guard splitOffset > 0 else { return "" }
        let start = pending.startIndex
        let splitIndex = start + splitOffset
        let result = String(decoding: pending[start..<splitIndex], as: UTF8.self)
        if splitOffset == pending.count {
            pending.removeAll(keepingCapacity: true)
        } else {
            pending = Data(pending[splitIndex...])
        }
        return result
    }

    mutating func flush() -> String {
        guard !pending.isEmpty else { return "" }
        let result = String(decoding: pending, as: UTF8.self)
        pending.removeAll(keepingCapacity: false)
        return result
    }
}

public enum Tool {
    /// The first of these paths that exists and is executable, or nil.
    public static func find(_ name: String, extra: [String] = []) -> String? {
        let candidates = extra + ["/opt/homebrew/bin/\(name)", "/usr/local/bin/\(name)", NSHomeDirectory() + "/.local/bin/\(name)", "/usr/bin/\(name)"]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }
}

/// The time zone every day, hour and "today" in the app is worked out in. The installed app follows the Mac's own zone, and
/// moves with it when the Mac changes zone. Tests, the demo and pictures stay on Australia/Sydney, the zone their sample mail,
/// events and expectations are written in, so they read the same on any Mac; `WOOZY_MAIL_TZ` (an Olson name) sets another
/// zone for a picture, and `pinned` sets one for a test.
public enum LocalTime {
    /// The zone tests, the demo and pictures use.
    public static let sampleZone = TimeZone(identifier: "Australia/Sydney")!
    private static let enAULocale = Locale(identifier: "en_AU")

    private static let state = Mutex<State>(State())
    struct State: Sendable {
        var followsMac = false
        var pinned: TimeZone?
        var cachedIdentifier: String?
        var cachedZone: TimeZone?
        var cachedCalendar: Calendar?

        func resolveTimeZone(envZone: TimeZone?, systemZone: @autoclosure () -> TimeZone) -> TimeZone {
            if let pinned { return pinned }
            if let envZone { return envZone }
            return followsMac ? systemZone() : LocalTime.sampleZone
        }

        mutating func calendar(envZone: TimeZone?, systemZone: @autoclosure () -> TimeZone) -> Calendar {
            let zone = resolveTimeZone(envZone: envZone, systemZone: systemZone())
            if cachedIdentifier == zone.identifier, cachedZone == zone, let cached = cachedCalendar {
                return cached
            }
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = zone
            calendar.locale = LocalTime.enAULocale
            cachedIdentifier = zone.identifier
            cachedZone = zone
            cachedCalendar = calendar
            return calendar
        }
    }

    /// The installed app, at launch: from now on, the Mac's own zone.
    public static func followMac() { state.withLock { $0.followsMac = true } }

    /// A zone to use instead, until set back to nil. For tests.
    public static var pinned: TimeZone? {
        get { state.withLock { $0.pinned } }
        set { state.withLock { $0.pinned = newValue } }
    }

    private static func envTimeZone() -> TimeZone? {
        guard let raw = getenv("WOOZY_MAIL_TZ") else { return nil }
        let named = String(cString: raw)
        guard !named.isEmpty else { return nil }
        return TimeZone(identifier: named)
    }

    public static var timeZone: TimeZone {
        let env = envTimeZone()
        return state.withLock { $0.resolveTimeZone(envZone: env, systemZone: TimeZone.current) }
    }

    /// The zone's Olson name, handed to gog and claude as TZ so they read days the way the app does.
    public static var identifier: String { timeZone.identifier }

    public static var calendar: Calendar {
        let env = envTimeZone()
        return state.withLock { $0.calendar(envZone: env, systemZone: TimeZone.current) }
    }
    /// "YYYY-MM-DD" for the Sydney calendar day of `date`.
    public static func dayString(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
    public static func date(fromDay day: String) -> Date? {
        let bits = day.split(separator: "-").compactMap { Int($0) }
        guard bits.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: bits[0], month: bits[1], day: bits[2]))
    }
}
