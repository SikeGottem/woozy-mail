// Chooses between the two engines: the on-device model reads and sorts mail, Claude writes reply drafts when it is signed in (unless Settings says only the model on this Mac writes), and each stands in for the other when one is unavailable.
import Foundation
import WoozyMailClaude
import WoozyMailCore

/// The engine the app runs. Reading mail (briefs, events) is the on-device model's job: it is always there, needs no sign-in
/// and keeps mail on the Mac. Writing a reply uses whichever subscription AI provider the user picked (Claude Sonnet, ChatGPT
/// mini, or Gemini Flash) when signed in, and falls back to the on-device model when unavailable or when Settings keeps writing local.
public struct PreferredEngine: BriefEngine {
    let local: BriefEngine
    let claude: BriefEngine
    let codex: BriefEngine?
    let gemini: BriefEngine?
    /// Settings' chosen writer provider. Read at the moment of each job, so a change applies to the next one.
    let writer: WriterChoice
    let health: AIConnectionHealth

    public init(
        local: BriefEngine,
        claude: BriefEngine,
        codex: BriefEngine? = nil,
        gemini: BriefEngine? = nil,
        writer: WriterChoice = WriterChoice(),
        health: AIConnectionHealth = .shared
    ) {
        self.local = local
        self.claude = claude
        self.codex = codex
        self.gemini = gemini
        self.writer = writer
        self.health = health
    }

    /// The cloud subscription engine selected by Settings, or nil when local-only.
    private func selectedCloudEngine() -> BriefEngine? {
        switch writer.provider {
        case .claude: return claude
        case .codex: return codex ?? claude
        case .gemini: return gemini ?? claude
        case .onDeviceOnly: return nil
        }
    }

    /// The active subscription engine if it is allowed and signed in.
    /// If the user explicitly selected a cloud subscription writer that is signed out or failing, records a visible health
    /// failure instead of silently downgrading to the small on-device model.
    private func readyCloudWriter() async -> BriefEngine? {
        guard let engine = selectedCloudEngine() else { return nil }
        let cloudStatus = await engine.status()
        if cloudStatus == .ready { return engine }
        switch cloudStatus {
        case .signedOut(let fix):
            let localReady = await local.status() == .ready
            health.recordFailure(
                id: selectedCloudHealthID(),
                providerName: selectedCloudName(),
                message: "Signed out — run \(fix) or reconnect in \(AISettingsPath.label).",
                fellBackToOnDevice: localReady
            )
        case .failing(let msg):
            let localReady = await local.status() == .ready
            health.recordFailure(
                id: selectedCloudHealthID(),
                providerName: selectedCloudName(),
                message: msg,
                fellBackToOnDevice: localReady
            )
        case .missing, .ready:
            break
        }
        return nil
    }

    /// The subscription engine to fall back to for briefs if the on-device model is unavailable (always uses fast scanning tier).
    /// When the user explicitly chose `.onDeviceOnly`, NEVER transmits email text to any cloud CLI.
    private func fallbackBriefEngine() async -> BriefEngine? {
        let candidates: [BriefEngine] = {
            switch writer.provider {
            case .claude: return [claude]
            case .codex: return [codex, claude].compactMap { $0 }
            case .gemini: return [gemini, claude].compactMap { $0 }
            case .onDeviceOnly: return []
            }
        }()
        for candidate in candidates {
            if await candidate.status() == .ready { return candidate }
        }
        return nil
    }

    /// Ready when either can read mail. On macOS, falls back to the on-device model's reason when neither is ready.
    /// On Windows, surfaces the chosen cloud CLI's signed-out or failing state when no local server is running, or `.missing` for plain-mail mode.
    public func status() async -> EngineStatus {
        let own = await local.status()
        if own == .ready { return .ready }
        if writer.provider == .onDeviceOnly { return own }
        if await fallbackBriefEngine() != nil { return .ready }
        #if os(Windows)
        let chosen = selectedCloudEngine() ?? claude
        var cloudStatus = await chosen.status()
        if cloudStatus == .missing && writer.provider != .claude {
            cloudStatus = await claude.status()
        }
        return Self.resolveWindowsStatus(local: own, claude: cloudStatus)
        #else
        return own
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
        let localStatus = await local.status()
        if localStatus != .ready {
            // If the local engine tripped its transient circuit breaker, fail fast instead of cascading an entire
            // inbox batch onto a cloud CLI. Only fall back when local is permanently unavailable and a fast cloud engine is ready.
            if let localModel = local as? LocalModelEngine, await localModel.isCircuitTripped() {
                if case .failing(let msg) = localStatus { throw MailError(msg) }
                throw MailError("The on-device model is temporarily cooling down.")
            }
            guard let cloud = await fallbackBriefEngine() else {
                if case .failing(let msg) = localStatus { throw MailError(msg) }
                throw MailError("No model is available to read mail right now.")
            }
            return try await cloud.brief(for: thread, account: account, today: today)
        }
        do {
            return try await local.brief(for: thread, account: account, today: today)
        } catch {
            if error is CancellationError || Task.isCancelled { throw error }
            // If the local engine itself tripped unhealthy (e.g. repeated timeouts or missing assets), don't cascade every
            // inbox thread onto cloud. Only fall back for per-email limitations while local remains healthy.
            guard await local.status() == .ready else { throw error }
            guard let cloud = await fallbackBriefEngine() else { throw error }
            return try await cloud.brief(for: thread, account: account, today: today)
        }
    }

    public func draft(for thread: MailThread, brief: Brief?, direction: String, voice: VoiceProfile) async throws -> String {
        try await draft(for: thread, brief: brief, direction: direction, voice: voice, context: .none)
    }

    public func draft(for thread: MailThread, brief: Brief?, direction: String, voice: VoiceProfile, context: DraftContext) async throws -> String {
        try Task.checkCancellation()
        if let cloud = await readyCloudWriter() {
            let name = selectedCloudName()
            let id = selectedCloudHealthID()
            do {
                let result = try await cloud.draft(for: thread, brief: brief, direction: direction, voice: voice, context: context)
                health.recordSuccess(id: id, providerName: name)
                return result
            } catch {
                try await fallBack(after: error, doing: "a reply draft", id: id, providerName: name)
            }
        }
        guard await local.status() == .ready else {
            #if os(Windows)
            throw MailError(writer.onDeviceOnly
                ? "The local AI model on this PC can't draft a reply right now, and Settings keeps drafting on this PC."
                : "Nothing on this PC can draft a reply right now. Write it yourself, or connect an AI provider in \(AISettingsPath.label).")
            #else
            throw MailError(writer.onDeviceOnly
                ? "The model on this Mac can't draft a reply right now, and Settings keeps drafting on this Mac."
                : "Nothing on this Mac can draft a reply right now. Write it yourself, or connect an AI provider in \(AISettingsPath.label).")
            #endif
        }
        return try await local.draft(for: thread, brief: brief, direction: direction, voice: voice, context: context)
    }

    public func adjust(draft: String, instruction: String, for thread: MailThread, voice: VoiceProfile) async throws -> String {
        try Task.checkCancellation()
        if let cloud = await readyCloudWriter() {
            let name = selectedCloudName()
            let id = selectedCloudHealthID()
            do {
                let result = try await cloud.adjust(draft: draft, instruction: instruction, for: thread, voice: voice)
                health.recordSuccess(id: id, providerName: name)
                return result
            } catch {
                try await fallBack(after: error, doing: "a change to a reply", id: id, providerName: name)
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
        if let cloud = await readyCloudWriter() {
            let providerName = selectedCloudName()
            let id = selectedCloudHealthID()
            do {
                let result = try await cloud.compose(to: name, subject: subject, direction: direction, known: known, voice: voice)
                health.recordSuccess(id: id, providerName: providerName)
                return result
            } catch {
                try await fallBack(after: error, doing: "a new email", id: id, providerName: providerName)
            }
        }
        guard await local.status() == .ready else {
            #if os(Windows)
            throw MailError(writer.onDeviceOnly
                ? "The local AI model on this PC can't write an email right now, and Settings keeps drafting on this PC."
                : "Nothing on this PC can write an email right now. Write it yourself, or connect an AI provider in \(AISettingsPath.label).")
            #else
            throw MailError(writer.onDeviceOnly
                ? "The model on this Mac can't write an email right now, and Settings keeps drafting on this Mac."
                : "Nothing on this Mac can write an email right now. Write it yourself, or connect an AI provider in \(AISettingsPath.label).")
            #endif
        }
        return try await local.compose(to: name, subject: subject, direction: direction, known: known, voice: voice)
    }

    /// Namespaced health ID (`cli:claude`, `cli:codex`, `cli:gemini`) so CLI health never collides with HTTP `"gemini"`.
    private func selectedCloudHealthID() -> String {
        "cli:\(writer.provider.rawValue)"
    }

    private func selectedCloudName() -> String {
        switch writer.provider {
        case .claude: "Claude"
        case .codex: "ChatGPT"
        case .gemini: "Gemini CLI"
        case .onDeviceOnly: "On-device"
        }
    }

    /// Cloud provider's try failed. Always records the exact failure in `AIConnectionHealth` so the user sees why their
    /// chosen provider broke instead of getting a silent fallback. Returns when the on-device model can still stand in.
    private func fallBack(after error: Error, doing what: String, id: String, providerName: String) async throws {
        if error is CancellationError || Task.isCancelled { throw error }
        let localReady = await local.status() == .ready
        health.recordFailure(
            id: id,
            providerName: providerName,
            message: error.localizedDescription,
            fellBackToOnDevice: localReady
        )
        guard localReady else { throw error }
        Log.failure("ai", "\(what) failed, so the on-device model wrote it", error)
    }

    public func event(in page: EventPage, today: Date) async throws -> BriefEvent? {
        try await local.event(in: page, today: today)
    }

    public func event(for thread: MailThread, account: MailAccount, today: Date) async throws -> BriefEvent? {
        guard await local.status() == .ready else {
            if let cloud = await fallbackBriefEngine() { return try await cloud.event(for: thread, account: account, today: today) }
            return nil
        }
        return try await local.event(for: thread, account: account, today: today)
    }
}

/// Which AI provider is chosen to write drafts.
public enum WriterProvider: String, Sendable, Equatable {
    case claude
    case codex
    case gemini
    case onDeviceOnly
}

/// Who may write replies, shared between the app (which sets it from Settings) and the engine (which reads it per job).
public final class WriterChoice: @unchecked Sendable {
    private let lock = NSLock()
    private var chosen: WriterProvider

    public init(onDeviceOnly: Bool = false) {
        chosen = onDeviceOnly ? .onDeviceOnly : .claude
    }

    public init(provider: WriterProvider) {
        chosen = provider
    }

    public var provider: WriterProvider {
        get { lock.withLock { chosen } }
        set { lock.withLock { chosen = newValue } }
    }

    /// Only the model on this Mac writes: cloud providers are never asked for a draft, a change to one, or a new email.
    public var onDeviceOnly: Bool {
        get { lock.withLock { chosen == .onDeviceOnly } }
        set {
            lock.withLock {
                if newValue {
                    chosen = .onDeviceOnly
                } else if chosen == .onDeviceOnly {
                    chosen = .claude
                }
            }
        }
    }
}
