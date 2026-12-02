// Runs a command-line tool (gog, claude, woozyctl) with arguments passed as an array, never through a shell, with a timeout.
import Foundation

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
                #if os(Windows)
                // Windows keeps its own PATH (spelled "Path"), with ';' between folders; it is passed on as it is.
                #else
                // A GUI app gets a bare PATH; these are where gog, claude and python live.
                let extra = ["/opt/homebrew/bin", "/usr/local/bin", NSHomeDirectory() + "/.local/bin", "/usr/bin", "/bin"]
                env["PATH"] = (extra + [env["PATH"] ?? ""]).joined(separator: ":")
                #endif
                env["TZ"] = "Australia/Sydney"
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
                    #if canImport(Darwin)
                    // A child that exits before reading all of stdin must give EPIPE, not a SIGPIPE that kills the whole app.
                    // (Windows has no SIGPIPE: a write to a closed pipe just fails.)
                    _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
                    #endif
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
                    #if os(Windows)
                    // On Windows terminate() already ends the process outright; there is no softer signal to escalate from.
                    _ = pid
                    #else
                    // A child that ignores SIGTERM is killed outright, so waitUntilExit can never block for good.
                    DispatchQueue.global().asyncAfter(deadline: .now() + Self.killGrace) {
                        if process.isRunning { kill(pid, SIGKILL) }
                    }
                    #endif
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
        #if os(Windows)
        // On Windows a tool is "<name>.exe" in one of the folders on the Path, which are separated by ';'.
        let environment = ProcessInfo.processInfo.environment
        let path = environment["Path"] ?? environment["PATH"] ?? ""
        let folders = path.split(separator: ";").map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: "\" ")) }.filter { !$0.isEmpty }
        let file = name.lowercased().hasSuffix(".exe") ? name : name + ".exe"
        let candidates = extra + folders.map { $0 + "\\" + file }
        return candidates.first { FileManager.default.fileExists(atPath: $0) }
        #else
        let candidates = extra + ["/opt/homebrew/bin/\(name)", "/usr/local/bin/\(name)", NSHomeDirectory() + "/.local/bin/\(name)", "/usr/bin/\(name)"]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
        #endif
    }
}

public enum Sydney {
    public static let timeZone = TimeZone(identifier: "Australia/Sydney")!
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
