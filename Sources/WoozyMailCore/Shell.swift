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

    public init() {}

    public func run(_ executable: String, _ arguments: [String], stdin: String?, environment: [String: String]?, timeout: TimeInterval) async throws -> ShellResult {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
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

                let out = Pipe(), err = Pipe(), input = Pipe()
                process.standardOutput = out
                process.standardError = err
                process.standardInput = input

                var outData = Data(), errData = Data()
                let group = DispatchGroup()
                do {
                    try process.run()
                } catch {
                    continuation.resume(throwing: MailError("Could not start \(executable): \(error.localizedDescription)"))
                    return
                }
                group.enter()
                DispatchQueue.global().async { outData = out.fileHandleForReading.readDataToEndOfFile(); group.leave() }
                group.enter()
                DispatchQueue.global().async { errData = err.fileHandleForReading.readDataToEndOfFile(); group.leave() }
                if let stdin, let data = stdin.data(using: .utf8) {
                    // A child that exits before reading all of stdin must give EPIPE, not a SIGPIPE that kills the whole app.
                    _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
                    DispatchQueue.global().async {
                        try? input.fileHandleForWriting.write(contentsOf: data)
                        try? input.fileHandleForWriting.close()
                    }
                } else {
                    try? input.fileHandleForWriting.close()
                }

                // Only this flag says the timeout fired: a child that crashes on its own signal is not a timeout, and one that
                // traps SIGTERM and exits with a code still is.
                let fired = TimeoutFlag()
                let pid = process.processIdentifier
                let timedOut = DispatchWorkItem {
                    guard process.isRunning else { return }
                    fired.set()
                    process.terminate()
                    // A child that ignores SIGTERM is killed outright, so waitUntilExit can never block for good.
                    DispatchQueue.global().asyncAfter(deadline: .now() + Self.killGrace) {
                        if process.isRunning { kill(pid, SIGKILL) }
                    }
                }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timedOut)
                process.waitUntilExit()
                timedOut.cancel()
                let didTimeOut = fired.isSet
                group.wait()

                if didTimeOut {
                    continuation.resume(throwing: CommandTimedOut(tool: URL(fileURLWithPath: executable).lastPathComponent, seconds: Int(timeout)))
                    return
                }
                continuation.resume(returning: ShellResult(
                    status: process.terminationStatus,
                    stdout: String(decoding: outData, as: UTF8.self),
                    stderr: String(decoding: errData, as: UTF8.self)
                ))
            }
        }
    }
}

/// Set once by the timeout work item, read after the child exits.
private final class TimeoutFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func set() { lock.withLock { value = true } }
    var isSet: Bool { lock.withLock { value } }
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

    private static let state = Mutex<State>(State())
    private struct State: Sendable {
        var followsMac = false
        var pinned: TimeZone?
    }

    /// The installed app, at launch: from now on, the Mac's own zone.
    public static func followMac() { state.withLock { $0.followsMac = true } }

    /// A zone to use instead, until set back to nil. For tests.
    public static var pinned: TimeZone? {
        get { state.withLock { $0.pinned } }
        set { state.withLock { $0.pinned = newValue } }
    }

    public static var timeZone: TimeZone {
        let now = state.withLock { $0 }
        if let pinned = now.pinned { return pinned }
        if let named = ProcessInfo.processInfo.environment["WOOZY_MAIL_TZ"], let zone = TimeZone(identifier: named) { return zone }
        return now.followsMac ? TimeZone.current : sampleZone
    }

    /// The zone's Olson name, handed to gog and claude as TZ so they read days the way the app does.
    public static var identifier: String { timeZone.identifier }

    public static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.locale = Locale(identifier: "en_AU")
        return calendar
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
