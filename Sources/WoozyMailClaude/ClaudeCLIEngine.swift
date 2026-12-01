// The BriefEngine that runs the user's Claude subscription through the claude CLI with no tools: one brief per thread, one draft per click.
import Foundation
import WoozyMailCore

/// Claude through the `claude` CLI in print mode, with no tools, no MCP servers, no user customisations, a clean
/// environment and an empty working folder. Email text only ever reaches it on stdin, inside a block the prompt calls
/// untrusted, and everything it returns is validated here before anyone sees it.
public final class ClaudeCLIEngine: BriefEngine {
    /// Fast model for briefs, which run on every new email.
    public static let defaultBriefModel = "haiku"
    /// The model woozy-todo's triage uses; drafts are rare and read by people, so they get the stronger one.
    public static let defaultDraftModel = "sonnet"
    public static let signInCommand = "claude auth login"
    static let attempts = 2
    static let probeTimeout: TimeInterval = 20

    /// `WOOZY_MAIL_CLAUDE` if set, else the first `claude` on the usual paths (including ~/.local/bin).
    public static func defaultClaudePath() -> String? {
        if let override = ProcessInfo.processInfo.environment["WOOZY_MAIL_CLAUDE"], !override.isEmpty { return override }
        return Tool.find("claude")
    }

    private let runner: CommandRunning
    private let claudePath: String?
    private let briefModel: String
    private let draftModel: String
    private let callTimeout: TimeInterval
    private let now: @Sendable () -> Date
    private let gate = CallGate(limit: 2)
    private let state = EngineState()

    public init(
        runner: CommandRunning = ProcessRunner(),
        claudePath: String? = ClaudeCLIEngine.defaultClaudePath(),
        briefModel: String = ClaudeCLIEngine.defaultBriefModel,
        draftModel: String = ClaudeCLIEngine.defaultDraftModel,
        callTimeout: TimeInterval = 120,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.runner = runner
        self.claudePath = claudePath
        self.briefModel = briefModel
        self.draftModel = draftModel
        self.callTimeout = callTimeout
        self.now = now
    }

    // MARK: Status

    public func status() async -> EngineStatus {
        guard let path = installedPath() else { return .missing }
        if let cached = await state.cachedStatus(now: now()) { return cached }
        let probe = await probe(path)
        return await state.decide(probe: probe, now: now())
    }

    private func installedPath() -> String? {
        guard let claudePath, FileManager.default.isExecutableFile(atPath: claudePath) else { return nil }
        return claudePath
    }

    /// `claude auth status --json`: reads the local login, costs no tokens.
    private func probe(_ path: String) async -> AuthProbe {
        guard let scratch = try? ScratchDirectory.make() else { return .unknown }
        defer { scratch.remove() }
        let arguments = ClaudeCommand.wrapped(claudePath: path, claudeArguments: ["auth", "status", "--json"], workingDirectory: scratch.path)
        guard let result = try? await runner.run(ClaudeCommand.envPath, arguments, stdin: nil, environment: nil, timeout: Self.probeTimeout) else {
            return .unknown
        }
        return AuthProbe.read(result)
    }

    // MARK: Brief

    public func brief(for thread: MailThread, account: MailAccount, today: Date) async throws -> Brief {
        guard let newest = thread.lastIncoming ?? thread.lastMessage else { throw MailError("This thread has no messages.") }
        let payload = ThreadPayload(thread)
        let input = Prompts.briefInput(payload, account: account, today: today)

        var lastProblem = "Claude's brief could not be read."
        for _ in 0..<Self.attempts {
            let text: String
            do {
                text = try await call(model: briefModel, system: Prompts.briefSystem, input: input)
            } catch let error as RetryableCallError {
                lastProblem = error.message
                continue
            }
            if let valid = BriefValidator.validate(text, payload: payload, today: today) {
                return Brief(
                    threadKey: thread.key, messageID: newest.id, kind: valid.kind, ask: valid.ask, want: valid.want,
                    deadline: valid.deadline, directions: valid.directions, task: valid.task, event: valid.event, generatedAt: now()
                )
            }
            lastProblem = "Claude's brief was not in the expected shape."
        }
        throw MailError(lastProblem)
    }

    // MARK: Draft

    public func draft(for thread: MailThread, brief: Brief?, direction: String, voice: VoiceProfile) async throws -> String {
        try await draft(for: thread, brief: brief, direction: direction, voice: voice, context: .none)
    }

    public func draft(for thread: MailThread, brief: Brief?, direction: String, voice: VoiceProfile, context: DraftContext) async throws -> String {
        let direction = String(direction.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1_000))
        guard !direction.isEmpty else { throw MailError("Pick or type what the reply should say.") }
        guard !thread.messages.isEmpty else { throw MailError("This thread has no messages.") }
        let payload = ThreadPayload(thread)
        let input = Prompts.draftInput(payload, brief: brief, direction: direction, voice: voice, context: context)
        let sources = ([payload.haystack, direction] + context.facts).joined(separator: "\n")

        var lastProblem = "Claude's draft could not be read."
        for _ in 0..<Self.attempts {
            let raw: String
            do {
                raw = try await call(model: draftModel, system: Prompts.draftSystem, input: input)
            } catch let error as RetryableCallError {
                lastProblem = error.message
                continue
            }
            let body = DraftCleanup.clean(raw)
            switch DraftCleanup.problem(in: body, sources: sources) {
            case nil:
                return body
            case .empty:
                lastProblem = "Claude's draft came back empty."
            case .placeholder(let blank):
                lastProblem = "Claude's draft had a blank to fill in (\(blank)). Try again or write it yourself."
            case .unsupported(let word):
                lastProblem = "Claude's draft said \"\(word)\", which isn't in the email or your direction. Try again or write it yourself."
            }
        }
        throw MailError(lastProblem)
    }

    // MARK: Adjust

    public func adjust(draft: String, instruction: String, for thread: MailThread, voice: VoiceProfile) async throws -> String {
        let instruction = String(instruction.trimmingCharacters(in: .whitespacesAndNewlines).prefix(400))
        let old = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !instruction.isEmpty else { throw MailError("Say what to change first.") }
        guard !old.isEmpty else { throw MailError("There is no reply to change yet.") }
        let payload = ThreadPayload(thread)
        let input = Prompts.adjustInput(payload, draft: String(old.prefix(6_000)), instruction: instruction, voice: voice)
        let sources = [payload.haystack, old, instruction].joined(separator: "\n")

        var lastProblem = "Claude's changed reply could not be read."
        for _ in 0..<Self.attempts {
            let raw: String
            do {
                raw = try await call(model: draftModel, system: Prompts.adjustSystem, input: input)
            } catch let error as RetryableCallError {
                lastProblem = error.message
                continue
            }
            let body = DraftCleanup.clean(raw)
            switch DraftCleanup.problem(in: body, sources: sources) {
            case nil: return body
            case .empty: lastProblem = "Claude's changed reply came back empty."
            case .placeholder(let blank): lastProblem = "Claude's changed reply had a blank to fill in (\(blank)). Try again or edit it yourself."
            case .unsupported(let word): lastProblem = "Claude's changed reply said \"\(word)\", which isn't in the email, the reply or your change. Try again or edit it yourself."
            }
        }
        throw MailError(lastProblem)
    }

    // MARK: New email

    public func compose(to name: String, subject: String, direction: String, known: Bool, voice: VoiceProfile) async throws -> String {
        let direction = String(direction.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1_000))
        guard !direction.isEmpty else { throw MailError("Say what the email should say first.") }
        let subject = String(subject.prefix(200))
        let input = Prompts.composeInput(to: String(name.prefix(100)), subject: subject, direction: direction, known: known, voice: voice)
        let sources = direction + "\n" + subject

        var lastProblem = "Claude's email could not be read."
        for _ in 0..<Self.attempts {
            let raw: String
            do {
                raw = try await call(model: draftModel, system: Prompts.composeSystem, input: input)
            } catch let error as RetryableCallError {
                lastProblem = error.message
                continue
            }
            let body = DraftCleanup.clean(raw)
            switch DraftCleanup.problem(in: body, sources: sources) {
            case nil: return body
            case .empty: lastProblem = "The email came back empty."
            case .placeholder(let blank): lastProblem = "The email had a blank to fill in (\(blank)). Try again or write it yourself."
            case .unsupported(let word): lastProblem = "The email said \"\(word)\", which you didn't say. Try again or write it yourself."
            }
        }
        throw MailError(lastProblem)
    }

    // MARK: One CLI call

    /// A failure worth one more try. Signed-out and switched-off failures are thrown as `MailError` straight away instead.
    private struct RetryableCallError: Error { let message: String }

    private func call(model: String, system: String, input: String) async throws -> String {
        guard let path = installedPath() else { throw MailError("Claude isn't installed on this Mac.") }
        await gate.acquire()
        let outcome: Result<String, ClaudeCallError>
        do {
            // The prompts are written once with `{me}` where the person whose mail it is goes; their name goes in here.
            let who = VoiceProfile.current
            outcome = try await runOnce(path: path, model: model, system: who.fill(system), input: who.fill(input))
        } catch {
            await gate.release()
            throw error
        }
        await gate.release()

        switch outcome {
        case .success(let text):
            await state.recordSuccess(now: now())
            return text
        case .failure(.signedOut):
            await state.recordSignedOut(now: now())
            let probe = await probe(path)
            switch probe {
            case .signedIn(let fingerprint): await state.recordLoginFingerprint(fingerprint)
            case .signedOut: await state.recordLoginFingerprint("signed-out")
            case .unknown: break
            }
            throw MailError(ClaudeCallError.signedOut("").message)
        case .failure(.disabled):
            await state.recordSwitchedOff(now: now())
            throw MailError(ClaudeCallError.disabled("").message)
        case .failure(let error):
            await state.recordFailure(error.message, now: now())
            throw RetryableCallError(message: error.message)
        }
    }

    private func runOnce(path: String, model: String, system: String, input: String) async throws -> Result<String, ClaudeCallError> {
        let scratch: ScratchDirectory
        do { scratch = try ScratchDirectory.make() } catch let error as ClaudeCallError { return .failure(error) }
        defer { scratch.remove() }
        let arguments = ClaudeCommand.wrapped(
            claudePath: path, claudeArguments: ClaudeCommand.cliFlags(model: model, systemPrompt: system),
            workingDirectory: scratch.path)
        let result: ShellResult
        do {
            result = try await runner.run(ClaudeCommand.envPath, arguments, stdin: input, environment: nil, timeout: callTimeout)
        } catch {
            return .failure(.failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription))
        }
        do {
            return .success(try ClaudeOutput.text(from: result))
        } catch let error as ClaudeCallError {
            return .failure(error)
        }
    }
}
