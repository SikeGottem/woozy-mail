// Runs a long command-line step (a sign-in that waits on the browser) with arguments as an array, handing its output over as it arrives and stopping it when the task is cancelled or its time is up.
import Foundation

/// A `CommandRunning` that can also hand over output while the tool is still running, and stops the tool when the calling task
/// is cancelled. Only for steps the user started and is watching (adding an account); everything else keeps `run`, which waits
/// for the end and is never stopped part-way.
public protocol CommandStreaming: CommandRunning {
    /// Runs the tool with nothing on stdin. Each piece of stdout or stderr text goes to `output` as it comes. Cancelling the task
    /// stops the tool (SIGTERM, then SIGKILL) and throws `CancellationError`; running past `timeout` throws `CommandTimedOut`.
    func stream(_ executable: String, _ arguments: [String], timeout: TimeInterval,
                output: @escaping @Sendable (String) -> Void) async throws -> ShellResult
}

extension ProcessRunner: CommandStreaming {
    public func stream(_ executable: String, _ arguments: [String], timeout: TimeInterval,
                       output: @escaping @Sendable (String) -> Void) async throws -> ShellResult {
        let running = RunningChild()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    let process = Process()
                    process.executableURL = URL(fileURLWithPath: executable)
                    process.arguments = arguments
                    var env = ProcessInfo.processInfo.environment
                    let extra = ["/opt/homebrew/bin", "/usr/local/bin", NSHomeDirectory() + "/.local/bin", "/usr/bin", "/bin"]
                    env["PATH"] = (extra + [env["PATH"] ?? ""]).joined(separator: ":")
                    env["TZ"] = LocalTime.identifier
                    process.environment = env
                    // Nothing to read: a tool that asks a question gets end-of-file and fails, rather than waiting for good.
                    process.standardInput = FileHandle.nullDevice
                    let out = Pipe(), err = Pipe()
                    process.standardOutput = out
                    process.standardError = err

                    let collected = Collected()
                    let group = DispatchGroup()
                    for (pipe, isOut) in [(out, true), (err, false)] {
                        group.enter()
                        pipe.fileHandleForReading.readabilityHandler = { handle in
                            let data = handle.availableData
                            if data.isEmpty {
                                handle.readabilityHandler = nil
                                group.leave()
                                return
                            }
                            collected.append(data, toOut: isOut)
                            output(String(decoding: data, as: UTF8.self))
                        }
                    }
                    do {
                        try process.run()
                    } catch {
                        out.fileHandleForReading.readabilityHandler = nil
                        err.fileHandleForReading.readabilityHandler = nil
                        continuation.resume(throwing: MailError("Could not start \(executable): \(error.localizedDescription)"))
                        return
                    }
                    running.started(process)

                    let timedOut = DispatchWorkItem { running.stop(timedOut: true) }
                    DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timedOut)
                    process.waitUntilExit()
                    timedOut.cancel()
                    // Something the tool started (a browser opener) can keep the pipe open; its output is not waited on for long.
                    _ = group.wait(timeout: .now() + 2)
                    out.fileHandleForReading.readabilityHandler = nil
                    err.fileHandleForReading.readabilityHandler = nil

                    if running.wasCancelled {
                        continuation.resume(throwing: CancellationError())
                    } else if running.didTimeOut {
                        continuation.resume(throwing: CommandTimedOut(tool: URL(fileURLWithPath: executable).lastPathComponent, seconds: Int(timeout)))
                    } else {
                        continuation.resume(returning: ShellResult(status: process.terminationStatus, stdout: collected.text(out: true),
                                                                   stderr: collected.text(out: false)))
                    }
                }
            }
        } onCancel: {
            running.stop(timedOut: false)
        }
    }
}

/// The child once it has started, so a cancel from another thread can stop it. A cancel that comes first stops it as it starts.
private final class RunningChild: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var cancelled = false
    private var timedOut = false

    var wasCancelled: Bool { lock.withLock { cancelled } }
    var didTimeOut: Bool { lock.withLock { timedOut } }

    func started(_ process: Process) {
        let stopNow = lock.withLock { () -> Bool in
            self.process = process
            return cancelled || timedOut
        }
        if stopNow { Self.terminate(process) }
    }

    func stop(timedOut byClock: Bool) {
        let process = lock.withLock { () -> Process? in
            // A stop that lands after the tool already finished changes nothing: its own result stands.
            if let process = self.process, !process.isRunning { return nil }
            if byClock { timedOut = true } else { cancelled = true }
            return self.process
        }
        if let process { Self.terminate(process) }
    }

    private static func terminate(_ process: Process) {
        guard process.isRunning else { return }
        let pid = process.processIdentifier
        process.terminate()
        DispatchQueue.global().asyncAfter(deadline: .now() + ProcessRunner.killGrace) {
            if process.isRunning { kill(pid, SIGKILL) }
        }
    }
}

private final class Collected: @unchecked Sendable {
    private let lock = NSLock()
    private var out = Data()
    private var err = Data()

    func append(_ data: Data, toOut: Bool) {
        lock.withLock { if toOut { out.append(data) } else { err.append(data) } }
    }

    func text(out wanted: Bool) -> String {
        lock.withLock { String(decoding: wanted ? out : err, as: UTF8.self) }
    }
}
