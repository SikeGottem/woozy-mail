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

    /// `WOOZY_MAIL_CLAUDE` if set, else the first `claude` on the usual paths (including Windows install locations and ~/.local/bin).
    public static func defaultClaudePath() -> String? {
        defaultClaudePath(environment: ProcessInfo.processInfo.environment)
    }

    public static func defaultClaudePath(environment: [String: String]) -> String? {
        defaultClaudePath(environment: environment, finder: { Tool.find($0, extra: $1, environment: environment) })
    }

    static func defaultClaudePath(
        environment: [String: String],
        finder: (String, [String]) -> String?
    ) -> String? {
        #if os(Windows)
        if let override = WindowsEnvironmentLookup.value(for: "WOOZY_MAIL_CLAUDE", in: environment)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !override.isEmpty {
            return override
        }
        if let found = finder("claude", ClaudeExecutable.windowsCandidates(environment: environment)),
           ClaudeExecutable.isValidWindowsPath(found) {
            return found
        }
        return nil
        #else
        if let override = environment["WOOZY_MAIL_CLAUDE"], !override.isEmpty { return override }
        return finder("claude", [])
        #endif
    }

    private let runner: CommandRunning
    private let findClaudePath: @Sendable () -> String?
    private let briefModel: String
    private let draftModel: String
    private let callTimeout: TimeInterval
    private let retryDelay: Duration
    private let now: @Sendable () -> Date
    private let gate = CallGate(limit: 2)
    private let state = EngineState()

    public init(
        runner: CommandRunning = ProcessRunner(),
        claudePath: String?,
        briefModel: String = ClaudeCLIEngine.defaultBriefModel,
        draftModel: String = ClaudeCLIEngine.defaultDraftModel,
        callTimeout: TimeInterval = 120,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.runner = runner
        self.findClaudePath = { claudePath }
        self.briefModel = briefModel
        self.draftModel = draftModel
        self.callTimeout = callTimeout
        self.retryDelay = .milliseconds(150)
        self.now = now
    }

    public init(
        runner: CommandRunning = ProcessRunner(),
        findClaudePath: @escaping @Sendable () -> String? = { ClaudeCLIEngine.defaultClaudePath() },
        briefModel: String = ClaudeCLIEngine.defaultBriefModel,
        draftModel: String = ClaudeCLIEngine.defaultDraftModel,
        callTimeout: TimeInterval = 120,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.runner = runner
        self.findClaudePath = findClaudePath
        self.briefModel = briefModel
        self.draftModel = draftModel
        self.callTimeout = callTimeout
        self.retryDelay = .milliseconds(150)
        self.now = now
    }

    // MARK: Status

    /// Clears cached auth/failure state so the next `status()` or call probes fresh after user sign-in or Refresh.
    public func resetStatusCache() async {
        await state.resetStatusCache()
    }

    public func status() async -> EngineStatus {
        guard let path = installedPath() else { return .missing }
        #if os(Windows)
        do {
            _ = try ClaudeInvocation.resolveWindows(path)
        } catch let error as ClaudeCallError {
            return .failing(message: error.message)
        } catch {
            return .failing(message: error.localizedDescription)
        }
        #endif
        return await state.resolveStatus(now: now) { [self] in await self.probe(path) }
    }

    private func installedPath() -> String? {
        guard let path = findClaudePath() else { return nil }
        #if os(Windows)
        guard ClaudeExecutable.isValidWindowsPath(path) else { return nil }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), !isDirectory.boolValue else { return nil }
        return path
        #else
        return FileManager.default.isExecutableFile(atPath: path) ? path : nil
        #endif
    }

    /// `claude auth status --json`: reads the local login, costs no tokens.
    private func probe(_ path: String) async -> AuthProbe {
        guard let scratch = try? ScratchDirectory.make() else { return .unknown }
        defer { scratch.remove() }
        #if os(Windows)
        guard let invocation = try? ClaudeInvocation.resolveWindows(path) else { return .unknown }
        let env = ClaudeCommand.windowsEnvironment(
            scratchPath: scratch.path,
            executablePath: invocation.executable,
            extraAllowedKeys: ["CLAUDE_CONFIG_DIR"]
        )
        let arguments = invocation.prefixArguments + ["auth", "status", "--json"]
        guard let result = try? await runner.run(
            invocation.executable,
            arguments,
            stdin: nil,
            environment: env,
            replaceEnvironment: true,
            workingDirectory: scratch.url,
            timeout: Self.probeTimeout
        ) else {
            return .unknown
        }
        #else
        let arguments = ClaudeCommand.wrapped(
            claudePath: path,
            claudeArguments: ["auth", "status", "--json"],
            workingDirectory: scratch.path,
            extraAllowedDirectoryKeys: ["CLAUDE_CONFIG_DIR"]
        )
        guard let result = try? await runner.run(ClaudeCommand.envPath, arguments, stdin: nil, environment: nil, timeout: Self.probeTimeout) else {
            return .unknown
        }
        #endif
        return AuthProbe.read(result)
    }

    // MARK: Brief

    public func brief(for thread: MailThread, account: MailAccount, today: Date) async throws -> Brief {
        try await brief(for: thread, account: account, today: today, userLabels: [])
    }

    public func brief(for thread: MailThread, account: MailAccount, today: Date, userLabels: [MailLabel]) async throws -> Brief {
        try Task.checkCancellation()
        guard let newest = thread.lastIncoming ?? thread.lastMessage else { throw MailError("This thread has no messages.") }
        let payload = ThreadPayload(thread)
        let candidates = MailLabelAI.candidateLabels(from: userLabels)
        let allowedLabelIDs = Set(candidates.map(\.id))
        let input = Prompts.briefInput(payload, account: account, today: today, userLabels: candidates)

        var lastProblem = "Claude's brief could not be read."
        var lastCallFailure: String?
        for attempt in 0..<Self.attempts {
            try Task.checkCancellation()
            let text: String
            do {
                text = try await call(model: briefModel, system: Prompts.briefSystem, input: input, priority: .background)
                lastCallFailure = nil
            } catch let error as RetryableCallError {
                lastProblem = error.message
                lastCallFailure = error.message
                if attempt + 1 < Self.attempts { try await Task.sleep(for: retryDelay) }
                continue
            }
            if let valid = BriefValidator.validate(text, payload: payload, today: today, allowedLabelIDs: allowedLabelIDs) {
                return Brief(
                    threadKey: thread.key, messageID: newest.id, kind: valid.kind, ask: valid.ask, want: valid.want,
                    deadline: valid.deadline, directions: valid.directions, task: valid.task, event: valid.event,
                    label: valid.label, importance: valid.importance,
                    suggestedLabels: valid.suggestedLabels.isEmpty ? nil : valid.suggestedLabels,
                    generatedAt: now()
                )
            }
            lastProblem = "Claude's brief was not in the expected shape."
        }
        if let lastCallFailure {
            await state.recordFailure(lastCallFailure, now: now())
        }
        throw MailError(lastProblem)
    }

    // MARK: Draft

    public func draft(for thread: MailThread, brief: Brief?, direction: String, voice: VoiceProfile) async throws -> String {
        try await draft(for: thread, brief: brief, direction: direction, voice: voice, context: .none)
    }

    public func draft(for thread: MailThread, brief: Brief?, direction: String, voice: VoiceProfile, context: DraftContext) async throws -> String {
        try Task.checkCancellation()
        let direction = String(direction.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1_000))
        guard !direction.isEmpty else { throw MailError("Pick or type what the reply should say.") }
        guard !thread.messages.isEmpty else { throw MailError("This thread has no messages.") }
        let payload = ThreadPayload(thread)
        let input = Prompts.draftInput(payload, brief: brief, direction: direction, voice: voice, context: context)
        let sources = ([payload.haystack, direction] + context.facts + context.history + context.voiceSamples).joined(separator: "\n")

        var lastProblem = "Claude's draft could not be read."
        var lastCallFailure: String?
        for attempt in 0..<Self.attempts {
            try Task.checkCancellation()
            let raw: String
            do {
                raw = try await call(model: draftModel, system: Prompts.draftSystem, input: input, priority: .interactive)
                lastCallFailure = nil
            } catch let error as RetryableCallError {
                lastProblem = error.message
                lastCallFailure = error.message
                if attempt + 1 < Self.attempts { try await Task.sleep(for: retryDelay) }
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
        if let lastCallFailure {
            await state.recordFailure(lastCallFailure, now: now())
        }
        throw MailError(lastProblem)
    }

    // MARK: Adjust

    public func adjust(draft: String, instruction: String, for thread: MailThread, voice: VoiceProfile) async throws -> String {
        try Task.checkCancellation()
        let instruction = String(instruction.trimmingCharacters(in: .whitespacesAndNewlines).prefix(400))
        let old = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !instruction.isEmpty else { throw MailError("Say what to change first.") }
        guard !old.isEmpty else { throw MailError("There is no reply to change yet.") }
        let payload = ThreadPayload(thread)
        let input = Prompts.adjustInput(payload, draft: String(old.prefix(6_000)), instruction: instruction, voice: voice)
        let sources = [payload.haystack, old, instruction].joined(separator: "\n")

        var lastProblem = "Claude's changed reply could not be read."
        var lastCallFailure: String?
        for attempt in 0..<Self.attempts {
            try Task.checkCancellation()
            let raw: String
            do {
                raw = try await call(model: draftModel, system: Prompts.adjustSystem, input: input, priority: .interactive)
                lastCallFailure = nil
            } catch let error as RetryableCallError {
                lastProblem = error.message
                lastCallFailure = error.message
                if attempt + 1 < Self.attempts { try await Task.sleep(for: retryDelay) }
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
        if let lastCallFailure {
            await state.recordFailure(lastCallFailure, now: now())
        }
        throw MailError(lastProblem)
    }

    // MARK: New email

    public func compose(to name: String, subject: String, direction: String, known: Bool, voice: VoiceProfile) async throws -> String {
        try Task.checkCancellation()
        let direction = String(direction.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1_000))
        guard !direction.isEmpty else { throw MailError("Say what the email should say first.") }
        let subject = String(subject.prefix(200))
        let input = Prompts.composeInput(to: String(name.prefix(100)), subject: subject, direction: direction, known: known, voice: voice)
        let sources = [direction, subject, name].joined(separator: "\n")

        var lastProblem = "Claude's email could not be read."
        var lastCallFailure: String?
        for attempt in 0..<Self.attempts {
            try Task.checkCancellation()
            let raw: String
            do {
                raw = try await call(model: draftModel, system: Prompts.composeSystem, input: input, priority: .interactive)
                lastCallFailure = nil
            } catch let error as RetryableCallError {
                lastProblem = error.message
                lastCallFailure = error.message
                if attempt + 1 < Self.attempts { try await Task.sleep(for: retryDelay) }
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
        if let lastCallFailure {
            await state.recordFailure(lastCallFailure, now: now())
        }
        throw MailError(lastProblem)
    }

    // MARK: One CLI call

    /// A transient failure worth one more try. Signed-out, switched-off, timed-out and tool-violation failures throw `MailError` immediately.
    private struct RetryableCallError: Error { let message: String }

    private func call(model: String, system: String, input: String, priority: CallPriority) async throws -> String {
        try Task.checkCancellation()
        #if os(Windows)
        guard let path = installedPath() else { throw MailError("Claude isn't installed on this PC.") }
        #else
        guard let path = installedPath() else { throw MailError("Claude isn't installed on this Mac.") }
        #endif
        if let blocked = await state.openCircuitMessage(now: now()) {
            throw MailError(blocked)
        }

        let outcome: Result<String, ClaudeCallError> = try await gate.run(priority: priority) { [self] in
            if let blocked = await self.state.openCircuitMessage(now: self.now()) {
                throw MailError(blocked)
            }
            // The prompts are written once with `{me}` where the person whose mail it is goes; their name goes in here.
            let who = VoiceProfile.current
            return try await self.runOnce(path: path, model: model, system: who.fill(system), input: who.fill(input))
        }

        switch outcome {
        case .success(let text):
            await state.recordSuccess(now: now())
            return text
        case .failure(.signedOut):
            await state.recordSignedOut(now: now())
            await state.startFingerprintRefresh { [self] in await self.probe(path) }
            throw MailError(ClaudeCallError.signedOut("").message)
        case .failure(.disabled):
            await state.recordSwitchedOff(now: now())
            throw MailError(ClaudeCallError.disabled("").message)
        case .failure(.toolViolation(let why)):
            let message = ClaudeCallError.toolViolation(why).message
            await state.recordFailure(message, now: now())
            throw MailError(message)
        case .failure(.timedOut(let why)):
            await state.recordFailure(why, now: now())
            throw MailError(why)
        case .failure(.failed(let why)):
            throw RetryableCallError(message: why)
        }
    }

    private func runOnce(path: String, model: String, system: String, input: String) async throws -> Result<String, ClaudeCallError> {
        try Task.checkCancellation()
        let scratch: ScratchDirectory
        do { scratch = try ScratchDirectory.make() } catch let error as ClaudeCallError { return .failure(error) }
        defer { scratch.remove() }
        let result: ShellResult
        #if os(Windows)
        let invocation: ClaudeInvocation
        do { invocation = try ClaudeInvocation.resolveWindows(path) } catch let error as ClaudeCallError { return .failure(error) }
        let env = ClaudeCommand.windowsEnvironment(
            scratchPath: scratch.path,
            executablePath: invocation.executable,
            extraAllowedKeys: ["CLAUDE_CONFIG_DIR"]
        )
        let arguments = invocation.prefixArguments + ClaudeCommand.cliFlags(model: model, systemPrompt: system)
        do {
            result = try await runner.run(
                invocation.executable,
                arguments,
                stdin: input,
                environment: env,
                replaceEnvironment: true,
                workingDirectory: scratch.url,
                timeout: callTimeout
            )
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as CommandTimedOut {
            return .failure(.timedOut("claude took longer than \(error.seconds) seconds."))
        } catch {
            if Task.isCancelled { throw CancellationError() }
            return .failure(.failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription))
        }
        #else
        let arguments = ClaudeCommand.wrapped(
            claudePath: path, claudeArguments: ClaudeCommand.cliFlags(model: model, systemPrompt: system),
            workingDirectory: scratch.path,
            extraAllowedDirectoryKeys: ["CLAUDE_CONFIG_DIR"]
        )
        do {
            result = try await runner.run(ClaudeCommand.envPath, arguments, stdin: input, environment: nil, timeout: callTimeout)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as CommandTimedOut {
            let toolName = error.tool == "env" ? "claude" : error.tool
            return .failure(.timedOut("\(toolName) took longer than \(error.seconds) seconds."))
        } catch {
            if Task.isCancelled { throw CancellationError() }
            return .failure(.failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription))
        }
        #endif
        do {
            return .success(try ClaudeOutput.text(from: result))
        } catch let error as ClaudeCallError {
            return .failure(error)
        }
    }
}
