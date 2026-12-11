// Chooses between the two engines: the on-device model reads and sorts mail, Claude writes reply drafts when it is signed in (unless Settings says only the model on this Mac writes), and each stands in for the other when one is unavailable.
import Foundation
import WoozyMailCore

/// The engine the app runs. Reading mail (briefs, events) is the on-device model's job: it is always there, needs no sign-in
/// and keeps mail on the Mac. Writing a reply is Claude's, because it writes better, and falls to the on-device model when
/// Claude is not signed in or when Claude's try fails (a login that lapsed a minute ago still reads as ready).
public struct PreferredEngine: BriefEngine {
    let local: BriefEngine
    let claude: BriefEngine
    /// Settings' "Written by: Only the model on this Mac". On, Claude never writes, changes or composes a reply; reading mail
    /// is unchanged. Read at the moment of each job, so a change applies to the next one.
    let writer: WriterChoice

    public init(local: BriefEngine, claude: BriefEngine, writer: WriterChoice = WriterChoice()) {
        self.local = local
        self.claude = claude
        self.writer = writer
    }

    /// Claude may write this job: it is signed in and Settings lets it.
    private func claudeWrites() async -> Bool {
        guard !writer.onDeviceOnly else { return false }
        return await claude.status() == .ready
    }

    /// Ready when either can read mail. On macOS, falls back to the on-device model's reason when neither is ready.
    /// On Windows, surfaces Claude's signed-out or failing state when no local server is running, or `.missing` for plain-mail mode.
    public func status() async -> EngineStatus {
        let own = await local.status()
        if own == .ready { return .ready }
        let claudeStatus = await claude.status()
        #if os(Windows)
        return Self.resolveWindowsStatus(local: own, claude: claudeStatus)
        #else
        return claudeStatus == .ready ? .ready : own
        #endif
    }

    /// Windows status routing: ready if either engine is ready, else surface Claude's actionable signed-out/failing state
    /// rather than masking it behind an unconfigured local server, else fall back to the local status (`.failing` or `.missing`).
    static func resolveWindowsStatus(local: EngineStatus, claude: EngineStatus) -> EngineStatus {
        if local == .ready { return .ready }
        switch claude {
        case .ready: return .ready
        case .signedOut, .failing: return claude
        case .missing: return local
        }
    }

    public func brief(for thread: MailThread, account: MailAccount, today: Date) async throws -> Brief {
        try Task.checkCancellation()
        guard await local.status() == .ready else { return try await claude.brief(for: thread, account: account, today: today) }
        do {
            return try await local.brief(for: thread, account: account, today: today)
        } catch {
            if error is CancellationError || Task.isCancelled { throw error }
            // If the local engine itself tripped unhealthy (e.g. repeated timeouts or missing assets), don't cascade every
            // inbox thread onto Claude. Only fall back for per-email limitations while local remains healthy.
            guard await local.status() == .ready else { throw error }
            guard await claude.status() == .ready else { throw error }
            return try await claude.brief(for: thread, account: account, today: today)
        }
    }

    public func draft(for thread: MailThread, brief: Brief?, direction: String, voice: VoiceProfile) async throws -> String {
        try await draft(for: thread, brief: brief, direction: direction, voice: voice, context: .none)
    }

    public func draft(for thread: MailThread, brief: Brief?, direction: String, voice: VoiceProfile, context: DraftContext) async throws -> String {
        try Task.checkCancellation()
        if await claudeWrites() {
            do {
                return try await claude.draft(for: thread, brief: brief, direction: direction, voice: voice, context: context)
            } catch {
                try await fallBack(after: error, doing: "a reply draft")
            }
        }
        guard await local.status() == .ready else {
            #if os(Windows)
            throw MailError(writer.onDeviceOnly
                ? "The local AI model on this PC can't draft a reply right now, and Settings keeps Claude from writing."
                : "Nothing on this PC can draft a reply right now. Write it yourself, or sign in to Claude.")
            #else
            throw MailError(writer.onDeviceOnly
                ? "The model on this Mac can't draft a reply right now, and Settings keeps Claude from writing."
                : "Nothing on this Mac can draft a reply right now. Write it yourself, or sign in to Claude.")
            #endif
        }
        return try await local.draft(for: thread, brief: brief, direction: direction, voice: voice, context: context)
    }

    public func adjust(draft: String, instruction: String, for thread: MailThread, voice: VoiceProfile) async throws -> String {
        try Task.checkCancellation()
        if await claudeWrites() {
            do {
                return try await claude.adjust(draft: draft, instruction: instruction, for: thread, voice: voice)
            } catch {
                try await fallBack(after: error, doing: "a change to a reply")
            }
        }
        guard await local.status() == .ready else {
            #if os(Windows)
            throw MailError("Nothing on this PC can change the reply right now. You can still edit it yourself.")
            #else
            throw MailError("Nothing on this Mac can change the reply right now. You can still edit it yourself.")
            #endif
        }
        return try await local.adjust(draft: draft, instruction: instruction, for: thread, voice: voice)
    }

    public func compose(to name: String, subject: String, direction: String, known: Bool, voice: VoiceProfile) async throws -> String {
        try Task.checkCancellation()
        if await claudeWrites() {
            do {
                return try await claude.compose(to: name, subject: subject, direction: direction, known: known, voice: voice)
            } catch {
                try await fallBack(after: error, doing: "a new email")
            }
        }
        return try await local.compose(to: name, subject: subject, direction: direction, known: known, voice: voice)
    }

    /// Claude's try failed. Returns when the on-device model can take the job, so the caller goes on to it; otherwise throws
    /// Claude's own error, which says more than "nothing can write". A cancelled job is never handed on.
    private func fallBack(after error: Error, doing what: String) async throws {
        if error is CancellationError || Task.isCancelled { throw error }
        guard await local.status() == .ready else { throw error }
        Log.failure("claude", "\(what) failed, so the on-device model wrote it", error)
    }

    public func event(in page: EventPage, today: Date) async throws -> BriefEvent? {
        try await local.event(in: page, today: today)
    }

    public func event(for thread: MailThread, account: MailAccount, today: Date) async throws -> BriefEvent? {
        guard await local.status() == .ready else { return try await claude.event(for: thread, account: account, today: today) }
        return try await local.event(for: thread, account: account, today: today)
    }
}

/// Who may write replies, shared between the app (which sets it from Settings) and the engine (which reads it per job).
public final class WriterChoice: @unchecked Sendable {
    private let lock = NSLock()
    private var onDevice: Bool

    public init(onDeviceOnly: Bool = false) { onDevice = onDeviceOnly }

    /// Only the model on this Mac writes: Claude is never asked for a draft, a change to one, or a new email.
    public var onDeviceOnly: Bool {
        get { lock.withLock { onDevice } }
        set { lock.withLock { onDevice = newValue } }
    }
}
