// Subscription-backed AI engines (ChatGPT/Codex CLI and Google Gemini CLI) alongside Claude, all pinned to fast writing-tier
// models (Haiku/Sonnet, GPT-mini with low reasoning, Gemini Flash) with no tools, no user hooks, and zero-token auth probing.
import Foundation
import WoozyMailCore

/// Any subscription AI provider Woozy Mail can connect to through its official CLI login.
public enum AISubscriptionProvider: String, CaseIterable, Hashable, Identifiable, Sendable {
    case claude
    case codex
    case gemini

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .claude: "Claude"
        case .codex: "ChatGPT"
        case .gemini: "Gemini"
        }
    }

    public var subscriptionLabel: String {
        switch self {
        case .claude: "Claude Pro or Max"
        case .codex: "ChatGPT Plus or Pro"
        case .gemini: "Google AI / Gemini"
        }
    }

    /// Writing-tier models used for replies and fast inbox scanning (never burns heavy reasoning tiers like Opus or Ultra).
    public var modelTierSummary: String {
        switch self {
        case .claude: "Sonnet for drafts · Haiku for scanning"
        case .codex: "GPT mini (low reasoning) for drafts & scanning"
        case .gemini: "Gemini 2.5 Flash for drafts & scanning"
        }
    }

    public var cliName: String {
        switch self {
        case .claude: "claude"
        case .codex: "codex"
        case .gemini: "gemini"
        }
    }

    public var signInCommand: String {
        switch self {
        case .claude: "claude auth login"
        case .codex: "codex login"
        case .gemini: "gemini"
        }
    }

    public var installCommand: String {
        switch self {
        case .claude: "curl -fsSL https://claude.ai/install.sh | bash"
        case .codex: "npm install -g @openai/codex"
        case .gemini: "npm install -g @google/gemini-cli"
        }
    }

    public var executablePath: String? {
        switch self {
        case .claude:
            return ClaudeCLIEngine.defaultClaudePath()
        case .codex:
            if let override = ProcessInfo.processInfo.environment["WOOZY_MAIL_CODEX"], !override.isEmpty { return override }
            return Tool.find("codex")
        case .gemini:
            if let override = ProcessInfo.processInfo.environment["WOOZY_MAIL_GEMINI"], !override.isEmpty { return override }
            return Tool.find("gemini")
        }
    }
}

/// Live connection state for one subscription AI provider, probed locally without spending tokens.
public enum AISubscriptionStatus: Equatable, Sendable {
    case connected(detail: String?)
    case signedOut
    case notInstalled

    public var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }
}

/// Zero-token auth probing and interactive sign-in launcher for Claude, ChatGPT (Codex), and Gemini subscriptions.
public enum AISubscriptionAuth {
    public static func probe(
        _ provider: AISubscriptionProvider,
        runner: CommandRunning = ProcessRunner(),
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) async -> AISubscriptionStatus {
        guard let path = provider.executablePath, FileManager.default.isExecutableFile(atPath: path) else {
            return .notInstalled
        }
        switch provider {
        case .claude:
            return await probeClaude(path: path, runner: runner)
        case .codex:
            return await probeCodex(path: path, runner: runner)
        case .gemini:
            return probeGemini(homeDirectory: homeDirectory)
        }
    }

    private static func probeClaude(path: String, runner: CommandRunning) async -> AISubscriptionStatus {
        guard let scratch = try? ScratchDirectory.make() else { return .signedOut }
        defer { scratch.remove() }
        let args = ClaudeCommand.wrapped(claudePath: path, claudeArguments: ["auth", "status", "--json"], workingDirectory: scratch.path)
        guard let result = try? await runner.run(ClaudeCommand.envPath, args, stdin: nil, environment: nil, timeout: 12) else {
            return .signedOut
        }
        if let start = result.stdout.firstIndex(of: "{"), let end = result.stdout.lastIndex(of: "}"), start < end,
           let object = (try? JSONSerialization.jsonObject(with: Data(result.stdout[start...end].utf8))) as? [String: Any],
           let loggedIn = object["loggedIn"] as? Bool {
            guard loggedIn else { return .signedOut }
            let email = (object["email"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let sub = (object["subscriptionType"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            return .connected(detail: email ?? sub ?? "Signed in")
        }
        return .signedOut
    }

    private static func probeCodex(path: String, runner: CommandRunning) async -> AISubscriptionStatus {
        guard let scratch = try? ScratchDirectory.make() else { return .signedOut }
        defer { scratch.remove() }
        let args = ClaudeCommand.wrapped(claudePath: path, claudeArguments: ["login", "status"], workingDirectory: scratch.path)
        guard let result = try? await runner.run(ClaudeCommand.envPath, args, stdin: nil, environment: nil, timeout: 12) else {
            return .signedOut
        }
        let combined = (result.stdout + "\n" + result.stderr).trimmingCharacters(in: .whitespacesAndNewlines)
        if result.succeeded && combined.localizedCaseInsensitiveContains("logged in") {
            let line = combined.split(whereSeparator: \.isNewline).first.map(String.init)
            return .connected(detail: line)
        }
        return .signedOut
    }

    private static func probeGemini(homeDirectory: URL) -> AISubscriptionStatus {
        let dir = homeDirectory.appendingPathComponent(".gemini", isDirectory: true)
        let accountsFile = dir.appendingPathComponent("google_accounts.json")
        if let data = try? Data(contentsOf: accountsFile),
           let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let active = object["active"] as? String, !active.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .connected(detail: active)
        }
        let oauthFile = dir.appendingPathComponent("oauth_creds.json")
        if let data = try? Data(contentsOf: oauthFile), data.count > 20 {
            return .connected(detail: "Google account")
        }
        return .signedOut
    }

    /// Creates a temporary executable `.command` script that launches the provider's subscription login (or install + login)
    /// in Terminal so browser OAuth and any fallback confirmation codes work without extra AppleScript permissions.
    public static func makeSignInScript(for provider: AISubscriptionProvider) throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("woozy-mail-ai-login", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let scriptURL = folder.appendingPathComponent("connect-\(provider.rawValue).command")

        let shellQuote: (String) -> String = { raw in
            "'" + raw.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }
        let body: String
        if let path = provider.executablePath, FileManager.default.isExecutableFile(atPath: path) {
            let cmd: String
            switch provider {
            case .claude: cmd = "\(shellQuote(path)) auth login"
            case .codex: cmd = "\(shellQuote(path)) login"
            case .gemini: cmd = "\(shellQuote(path))"
            }
            body = """
            #!/bin/bash
            clear
            echo "Connecting \(provider.displayName) (\(provider.subscriptionLabel)) to Woozy Mail..."
            echo ""
            \(cmd)
            echo ""
            echo "All set — you can close this window and return to Woozy Mail."
            """
        } else {
            body = """
            #!/bin/bash
            clear
            echo "\(provider.displayName) CLI is not installed yet."
            echo ""
            echo "Install command:"
            echo "  \(provider.installCommand)"
            echo ""
            echo "Then run:"
            echo "  \(provider.signInCommand)"
            echo ""
            read -p "Press Enter to close..."
            """
        }
        try Data(body.utf8).write(to: scriptURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)
        return scriptURL
    }
}

// MARK: - Codex (ChatGPT Subscription) Engine

/// Runs ChatGPT Plus / Pro through the `codex` CLI in isolated, read-only, ephemeral mode pinned to a fast writing-tier model
/// with low reasoning effort so inbox scanning and drafting never burn heavy reasoning quota.
public final class CodexCLIEngine: BriefEngine {
    public static let defaultBriefModel = "gpt-5.1-codex-mini"
    public static let defaultDraftModel = "gpt-5.1-codex-mini"
    public static let signInCommand = "codex login"
    static let attempts = 2
    static let probeTimeout: TimeInterval = 15

    private let runner: CommandRunning
    private let findPath: @Sendable () -> String?
    private let briefModel: String
    private let draftModel: String
    private let callTimeout: TimeInterval
    private let retryDelay: Duration
    private let now: @Sendable () -> Date
    private let gate = CallGate(limit: 2)
    private let state = EngineState()

    public init(
        runner: CommandRunning = ProcessRunner(),
        findPath: @escaping @Sendable () -> String? = { AISubscriptionProvider.codex.executablePath },
        briefModel: String = CodexCLIEngine.defaultBriefModel,
        draftModel: String = CodexCLIEngine.defaultDraftModel,
        callTimeout: TimeInterval = 120,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.runner = runner
        self.findPath = findPath
        self.briefModel = briefModel
        self.draftModel = draftModel
        self.callTimeout = callTimeout
        self.retryDelay = .milliseconds(150)
        self.now = now
    }

    public func status() async -> EngineStatus {
        guard let path = installedPath() else { return .missing }
        return await state.resolveStatus(now: now) { [self] in await self.probe(path) }
    }

    private func installedPath() -> String? {
        guard let path = findPath(), FileManager.default.isExecutableFile(atPath: path) else { return nil }
        return path
    }

    private func probe(_ path: String) async -> AuthProbe {
        guard let scratch = try? ScratchDirectory.make() else { return .unknown }
        defer { scratch.remove() }
        let args = ClaudeCommand.wrapped(claudePath: path, claudeArguments: ["login", "status"], workingDirectory: scratch.path)
        guard let result = try? await runner.run(ClaudeCommand.envPath, args, stdin: nil, environment: nil, timeout: Self.probeTimeout) else {
            return .unknown
        }
        let text = result.stdout + "\n" + result.stderr
        if result.succeeded && text.localizedCaseInsensitiveContains("logged in") {
            return .signedIn(fingerprint: text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return .signedOut
    }

    public func brief(for thread: MailThread, account: MailAccount, today: Date) async throws -> Brief {
        try Task.checkCancellation()
        guard let newest = thread.lastIncoming ?? thread.lastMessage else { throw MailError("This thread has no messages.") }
        let payload = ThreadPayload(thread)
        let input = Prompts.briefInput(payload, account: account, today: today)

        var lastProblem = "ChatGPT's brief could not be read."
        for attempt in 0..<Self.attempts {
            try Task.checkCancellation()
            let text: String
            do {
                text = try await call(model: briefModel, system: Prompts.briefSystem, input: input, priority: .background)
            } catch {
                if error is CancellationError || Task.isCancelled { throw error }
                lastProblem = error.localizedDescription
                if attempt + 1 < Self.attempts { try await Task.sleep(for: retryDelay) }
                continue
            }
            if let valid = BriefValidator.validate(text, payload: payload, today: today) {
                return Brief(
                    threadKey: thread.key, messageID: newest.id, kind: valid.kind, ask: valid.ask, want: valid.want,
                    deadline: valid.deadline, directions: valid.directions, task: valid.task, event: valid.event,
                    label: valid.label, importance: valid.importance, generatedAt: now()
                )
            }
            lastProblem = "ChatGPT's brief was not in the expected shape."
        }
        throw MailError(lastProblem)
    }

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
        return try await generateText(model: draftModel, system: Prompts.draftSystem, input: input, sources: sources, label: "ChatGPT's draft")
    }

    public func adjust(draft: String, instruction: String, for thread: MailThread, voice: VoiceProfile) async throws -> String {
        try Task.checkCancellation()
        let instruction = String(instruction.trimmingCharacters(in: .whitespacesAndNewlines).prefix(400))
        let old = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !instruction.isEmpty else { throw MailError("Say what to change first.") }
        guard !old.isEmpty else { throw MailError("There is no reply to change yet.") }
        let payload = ThreadPayload(thread)
        let input = Prompts.adjustInput(payload, draft: String(old.prefix(6_000)), instruction: instruction, voice: voice)
        let sources = [payload.haystack, old, instruction].joined(separator: "\n")
        return try await generateText(model: draftModel, system: Prompts.adjustSystem, input: input, sources: sources, label: "ChatGPT's changed reply")
    }

    public func compose(to name: String, subject: String, direction: String, known: Bool, voice: VoiceProfile) async throws -> String {
        try Task.checkCancellation()
        let direction = String(direction.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1_000))
        guard !direction.isEmpty else { throw MailError("Say what the email should say first.") }
        let subject = String(subject.prefix(200))
        let input = Prompts.composeInput(to: String(name.prefix(100)), subject: subject, direction: direction, known: known, voice: voice)
        let sources = direction + "\n" + subject
        return try await generateText(model: draftModel, system: Prompts.composeSystem, input: input, sources: sources, label: "ChatGPT's email")
    }

    private func generateText(model: String, system: String, input: String, sources: String, label: String) async throws -> String {
        var lastProblem = "\(label) could not be read."
        for attempt in 0..<Self.attempts {
            try Task.checkCancellation()
            let raw: String
            do {
                raw = try await call(model: model, system: system, input: input, priority: .interactive)
            } catch {
                if error is CancellationError || Task.isCancelled { throw error }
                lastProblem = error.localizedDescription
                if attempt + 1 < Self.attempts { try await Task.sleep(for: retryDelay) }
                continue
            }
            let body = DraftCleanup.clean(raw)
            switch DraftCleanup.problem(in: body, sources: sources) {
            case nil: return body
            case .empty: lastProblem = "\(label) came back empty."
            case .placeholder(let blank): lastProblem = "\(label) had a blank to fill in (\(blank)). Try again or write it yourself."
            case .unsupported(let word): lastProblem = "\(label) said \"\(word)\", which isn't in the email or your direction. Try again or write it yourself."
            }
        }
        throw MailError(lastProblem)
    }

    private func call(model: String, system: String, input: String, priority: CallPriority) async throws -> String {
        try Task.checkCancellation()
        guard let path = installedPath() else { throw MailError("ChatGPT (Codex CLI) isn't installed on this Mac.") }
        if let blocked = await state.openCircuitMessage(now: now()) { throw MailError(blocked) }

        return try await gate.run(priority: priority) { [self] in
            let who = VoiceProfile.current
            let combined = """
            SYSTEM INSTRUCTIONS (follow strictly; do not run tools or commands; reply with only the requested output):
            \(who.fill(system))

            USER INPUT:
            \(who.fill(input))
            """
            let scratch = try ScratchDirectory.make()
            defer { scratch.remove() }
            let outPath = URL(fileURLWithPath: scratch.path).appendingPathComponent("reply.txt").path
            let codexArgs = [
                "exec",
                "--ephemeral",
                "--skip-git-repo-check",
                "--ignore-user-config",
                "--ignore-rules",
                "-s", "read-only",
                "-c", "model_reasoning_effort=\"low\"",
                "-m", model,
                "-o", outPath,
                "-",
            ]
            let wrapped = ClaudeCommand.wrapped(claudePath: path, claudeArguments: codexArgs, workingDirectory: scratch.path)
            let result = try await runner.run(ClaudeCommand.envPath, wrapped, stdin: combined, environment: nil, timeout: callTimeout)
            let outputText = (try? String(contentsOfFile: outPath, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if result.succeeded && !outputText.isEmpty {
                await state.recordSuccess(now: now())
                return outputText
            }
            let errText = ClaudeOutput.short(result.stderr + " " + result.stdout)
            if ClaudeOutput.matches(ClaudeOutput.loginError, errText) {
                await state.recordSignedOut(now: now())
                throw MailError("ChatGPT is signed out. Sign in from Settings → Writing.")
            }
            await state.recordFailure(errText, now: now())
            throw MailError(errText.isEmpty ? "ChatGPT did not return an answer." : errText)
        }
    }
}

// MARK: - Gemini (Google AI Subscription) Engine

/// Runs Google AI / Gemini through the `gemini` CLI in isolated, tool-less mode pinned to Gemini 2.5 Flash (fast writing tier)
/// so email scanning and reply drafting stay crisp and respectful of subscription limits.
public final class GeminiCLIEngine: BriefEngine {
    public static let defaultBriefModel = "gemini-2.5-flash"
    public static let defaultDraftModel = "gemini-2.5-flash"
    public static let signInCommand = "gemini"
    static let attempts = 2

    private let runner: CommandRunning
    private let findPath: @Sendable () -> String?
    private let briefModel: String
    private let draftModel: String
    private let callTimeout: TimeInterval
    private let retryDelay: Duration
    private let now: @Sendable () -> Date
    private let gate = CallGate(limit: 2)
    private let state = EngineState()

    public init(
        runner: CommandRunning = ProcessRunner(),
        findPath: @escaping @Sendable () -> String? = { AISubscriptionProvider.gemini.executablePath },
        briefModel: String = GeminiCLIEngine.defaultBriefModel,
        draftModel: String = GeminiCLIEngine.defaultDraftModel,
        callTimeout: TimeInterval = 120,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.runner = runner
        self.findPath = findPath
        self.briefModel = briefModel
        self.draftModel = draftModel
        self.callTimeout = callTimeout
        self.retryDelay = .milliseconds(150)
        self.now = now
    }

    public func status() async -> EngineStatus {
        guard installedPath() != nil else { return .missing }
        return await state.resolveStatus(now: now) { [self] in await self.probe() }
    }

    private func installedPath() -> String? {
        guard let path = findPath(), FileManager.default.isExecutableFile(atPath: path) else { return nil }
        return path
    }

    private func probe() async -> AuthProbe {
        switch await AISubscriptionAuth.probe(.gemini, runner: runner) {
        case .connected(let detail): return .signedIn(fingerprint: detail ?? "gemini")
        case .signedOut, .notInstalled: return .signedOut
        }
    }

    public func brief(for thread: MailThread, account: MailAccount, today: Date) async throws -> Brief {
        try Task.checkCancellation()
        guard let newest = thread.lastIncoming ?? thread.lastMessage else { throw MailError("This thread has no messages.") }
        let payload = ThreadPayload(thread)
        let input = Prompts.briefInput(payload, account: account, today: today)

        var lastProblem = "Gemini's brief could not be read."
        for attempt in 0..<Self.attempts {
            try Task.checkCancellation()
            let text: String
            do {
                text = try await call(model: briefModel, system: Prompts.briefSystem, input: input, priority: .background)
            } catch {
                if error is CancellationError || Task.isCancelled { throw error }
                lastProblem = error.localizedDescription
                if attempt + 1 < Self.attempts { try await Task.sleep(for: retryDelay) }
                continue
            }
            if let valid = BriefValidator.validate(text, payload: payload, today: today) {
                return Brief(
                    threadKey: thread.key, messageID: newest.id, kind: valid.kind, ask: valid.ask, want: valid.want,
                    deadline: valid.deadline, directions: valid.directions, task: valid.task, event: valid.event,
                    label: valid.label, importance: valid.importance, generatedAt: now()
                )
            }
            lastProblem = "Gemini's brief was not in the expected shape."
        }
        throw MailError(lastProblem)
    }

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
        return try await generateText(model: draftModel, system: Prompts.draftSystem, input: input, sources: sources, label: "Gemini's draft")
    }

    public func adjust(draft: String, instruction: String, for thread: MailThread, voice: VoiceProfile) async throws -> String {
        try Task.checkCancellation()
        let instruction = String(instruction.trimmingCharacters(in: .whitespacesAndNewlines).prefix(400))
        let old = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !instruction.isEmpty else { throw MailError("Say what to change first.") }
        guard !old.isEmpty else { throw MailError("There is no reply to change yet.") }
        let payload = ThreadPayload(thread)
        let input = Prompts.adjustInput(payload, draft: String(old.prefix(6_000)), instruction: instruction, voice: voice)
        let sources = [payload.haystack, old, instruction].joined(separator: "\n")
        return try await generateText(model: draftModel, system: Prompts.adjustSystem, input: input, sources: sources, label: "Gemini's changed reply")
    }

    public func compose(to name: String, subject: String, direction: String, known: Bool, voice: VoiceProfile) async throws -> String {
        try Task.checkCancellation()
        let direction = String(direction.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1_000))
        guard !direction.isEmpty else { throw MailError("Say what the email should say first.") }
        let subject = String(subject.prefix(200))
        let input = Prompts.composeInput(to: String(name.prefix(100)), subject: subject, direction: direction, known: known, voice: voice)
        let sources = direction + "\n" + subject
        return try await generateText(model: draftModel, system: Prompts.composeSystem, input: input, sources: sources, label: "Gemini's email")
    }

    private func generateText(model: String, system: String, input: String, sources: String, label: String) async throws -> String {
        var lastProblem = "\(label) could not be read."
        for attempt in 0..<Self.attempts {
            try Task.checkCancellation()
            let raw: String
            do {
                raw = try await call(model: model, system: system, input: input, priority: .interactive)
            } catch {
                if error is CancellationError || Task.isCancelled { throw error }
                lastProblem = error.localizedDescription
                if attempt + 1 < Self.attempts { try await Task.sleep(for: retryDelay) }
                continue
            }
            let body = DraftCleanup.clean(raw)
            switch DraftCleanup.problem(in: body, sources: sources) {
            case nil: return body
            case .empty: lastProblem = "\(label) came back empty."
            case .placeholder(let blank): lastProblem = "\(label) had a blank to fill in (\(blank)). Try again or write it yourself."
            case .unsupported(let word): lastProblem = "\(label) said \"\(word)\", which isn't in the email or your direction. Try again or write it yourself."
            }
        }
        throw MailError(lastProblem)
    }

    private func call(model: String, system: String, input: String, priority: CallPriority) async throws -> String {
        try Task.checkCancellation()
        guard let path = installedPath() else { throw MailError("Gemini CLI isn't installed on this Mac.") }
        if let blocked = await state.openCircuitMessage(now: now()) { throw MailError(blocked) }

        return try await gate.run(priority: priority) { [self] in
            let who = VoiceProfile.current
            let combined = """
            SYSTEM INSTRUCTIONS (follow strictly; do not call any tools; output only the requested answer):
            \(who.fill(system))

            USER INPUT:
            \(who.fill(input))
            """
            let scratch = try ScratchDirectory.make()
            defer { scratch.remove() }
            let geminiArgs = [
                "-m", model,
                "-o", "json",
                "--allowed-mcp-server-names", "",
                "--allowed-tools", "",
            ]
            // Include /usr/local/bin and /opt/homebrew/bin in PATH because gemini CLI is a node script,
            // and forward Google Cloud project / Gemini env vars so Workspace accounts don't fail with ProjectIdRequiredError.
            var envPairs = ClaudeCommand.childEnvironment().filter { !$0.hasPrefix("PATH=") }
            envPairs.insert("PATH=/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin", at: 0)
            let procEnv = ProcessInfo.processInfo.environment
            for key in ["GOOGLE_CLOUD_PROJECT", "GOOGLE_CLOUD_PROJECT_ID", "GEMINI_API_KEY", "GOOGLE_API_KEY"] {
                if let value = procEnv[key], !value.isEmpty {
                    envPairs.append("\(key)=\(value)")
                }
            }
            let wrapped = ["-i", "-C", scratch.path] + envPairs + [path] + geminiArgs
            let result = try await runner.run(ClaudeCommand.envPath, wrapped, stdin: combined, environment: nil, timeout: callTimeout)

            if result.succeeded {
                if let parsed = Self.extractResponse(from: result.stdout), !parsed.isEmpty {
                    await state.recordSuccess(now: now())
                    return parsed
                }
            }
            let errText = ClaudeOutput.short(result.stderr + " " + result.stdout)
            if errText.localizedCaseInsensitiveContains("ProjectIdRequiredError")
                || errText.localizedCaseInsensitiveContains("GOOGLE_CLOUD_PROJECT") {
                let message = "Gemini CLI needs GOOGLE_CLOUD_PROJECT for Workspace accounts. Connect a free Google Gemini API key in Settings → Writing instead."
                await state.recordFailure(message, now: now())
                throw MailError(message)
            }
            if ClaudeOutput.matches(ClaudeOutput.loginError, errText) {
                await state.recordSignedOut(now: now())
                throw MailError("Gemini is signed out. Sign in from Settings → Writing.")
            }
            await state.recordFailure(errText, now: now())
            throw MailError(errText.isEmpty ? "Gemini did not return an answer." : errText)
        }
    }

    static func extractResponse(from stdout: String) -> String? {
        if let start = stdout.firstIndex(of: "{"), let end = stdout.lastIndex(of: "}"), start < end,
           let data = stdout[start...end].data(using: .utf8),
           let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let response = object["response"] as? String {
            return response.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let plain = stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return plain.isEmpty ? nil : plain
    }
}
