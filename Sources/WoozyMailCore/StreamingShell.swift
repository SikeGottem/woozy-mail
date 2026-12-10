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
        let session = ProcessSession(
            executable: executable,
            arguments: arguments,
            stdinData: nil,
            environment: nil,
            timeout: timeout,
            killGrace: killGrace,
            drainGrace: drainGrace,
            maxOutputBytes: maxOutputBytes,
            onOutput: output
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
