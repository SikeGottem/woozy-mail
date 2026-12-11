// Subscription-backed AI engines (ChatGPT/Codex CLI and Google Gemini CLI) alongside Claude, all pinned to fast writing-tier
// models (Haiku/Sonnet, GPT-mini with low reasoning, Gemini Flash) with no tools, no user hooks, and zero-token auth probing.
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if os(Windows)
import WinSDK
#endif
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
        #if os(Windows)
        switch self {
        case .claude: "irm https://claude.ai/install.ps1 | iex"
        case .codex: "npm install -g @openai/codex"
        case .gemini: "npm install -g @google/gemini-cli"
        }
        #else
        switch self {
        case .claude: "curl -fsSL https://claude.ai/install.sh | bash"
        case .codex: "npm install -g @openai/codex"
        case .gemini: "npm install -g @google/gemini-cli"
        }
        #endif
    }

    public var executablePath: String? {
        executablePath(environment: ProcessInfo.processInfo.environment)
    }

    public func executablePath(environment: [String: String]) -> String? {
        executablePath(environment: environment, finder: { Tool.find($0, extra: $1, environment: environment) })
    }

    func executablePath(
        environment: [String: String],
        finder: (String, [String]) -> String?
    ) -> String? {
        switch self {
        case .claude:
            return ClaudeCLIEngine.defaultClaudePath(environment: environment, finder: finder)
        case .codex:
            return Self.resolveToolPath(name: "codex", envOverride: "WOOZY_MAIL_CODEX", environment: environment, finder: finder)
        case .gemini:
            return Self.resolveToolPath(name: "gemini", envOverride: "WOOZY_MAIL_GEMINI", environment: environment, finder: finder)
        }
    }

    var defaultWindowsScriptPaths: [[String]] {
        switch self {
        case .claude:
            [["node_modules", "@anthropic-ai", "claude-code", "cli.js"]]
        case .codex:
            [
                ["node_modules", "@openai", "codex", "bin", "codex.js"],
                ["node_modules", "@openai", "codex", "bin", "codex.mjs"],
            ]
        case .gemini:
            [
                ["node_modules", "@google", "gemini-cli", "dist", "index.js"],
                ["node_modules", "@google", "gemini-cli", "bundle", "gemini.js"],
            ]
        }
    }

    static func resolveToolPath(
        name: String,
        envOverride: String,
        environment: [String: String],
        finder: (String, [String]) -> String?
    ) -> String? {
        #if os(Windows)
        if let override = WindowsEnvironmentLookup.value(for: envOverride, in: environment)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !override.isEmpty {
            return override
        }
        if let found = finder(name, ClaudeExecutable.windowsCandidates(for: name, environment: environment)),
           ClaudeExecutable.isValidWindowsPath(found) {
            return found
        }
        return nil
        #else
        if let override = environment[envOverride], !override.isEmpty { return override }
        return finder(name, [])
        #endif
    }

    static func isInstalledExecutable(atPath path: String) -> Bool {
        #if os(Windows)
        guard ClaudeExecutable.isValidWindowsPath(path) else { return false }
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && !isDirectory.boolValue
        #else
        return FileManager.default.isExecutableFile(atPath: path)
        #endif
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
        homeDirectory: URL = URL(fileURLWithPath: PlatformPaths.homeDirectory(), isDirectory: true)
    ) async -> AISubscriptionStatus {
        guard let path = provider.executablePath, AISubscriptionProvider.isInstalledExecutable(atPath: path) else {
            return .notInstalled
        }
        return await probeInstalled(provider, path: path, runner: runner, homeDirectory: homeDirectory)
    }

    static func probeInstalled(
        _ provider: AISubscriptionProvider,
        path: String,
        runner: CommandRunning,
        homeDirectory: URL
    ) async -> AISubscriptionStatus {
        switch provider {
        case .claude:
            return await probeClaude(path: path, runner: runner)
        case .codex:
            return await probeCodex(path: path, runner: runner)
        case .gemini:
            return probeGeminiCredentials(homeDirectory: homeDirectory)
        }
    }

    private static func probeClaude(path: String, runner: CommandRunning) async -> AISubscriptionStatus {
        guard let scratch = try? ScratchDirectory.make() else { return .signedOut }
        defer { scratch.remove() }
        let result: ShellResult
        #if os(Windows)
        guard let invocation = try? ClaudeInvocation.resolveWindows(path) else { return .signedOut }
        let env = ClaudeCommand.windowsEnvironment(
            scratchPath: scratch.path,
            executablePath: invocation.executable,
            extraAllowedKeys: ["CLAUDE_CONFIG_DIR"]
        )
        let args = invocation.prefixArguments + ["auth", "status", "--json"]
        guard let ran = try? await runner.run(
            invocation.executable,
            args,
            stdin: nil,
            environment: env,
            replaceEnvironment: true,
            workingDirectory: scratch.url,
            timeout: 12
        ) else {
            return .signedOut
        }
        result = ran
        #else
        let args = ClaudeCommand.wrapped(
            claudePath: path,
            claudeArguments: ["auth", "status", "--json"],
            workingDirectory: scratch.path,
            extraAllowedDirectoryKeys: ["CLAUDE_CONFIG_DIR"]
        )
        guard let ran = try? await runner.run(ClaudeCommand.envPath, args, stdin: nil, environment: nil, timeout: 12) else {
            return .signedOut
        }
        result = ran
        #endif
        let stdout = ANSI.strip(result.stdout.hasPrefix("\u{FEFF}") ? String(result.stdout.dropFirst()) : result.stdout)
        for object in JSONObjectExtractor.extractAll(from: stdout).reversed() {
            if let loggedIn = JSONValues.bool(object["loggedIn"]) {
                guard loggedIn else { return .signedOut }
                let email = (object["email"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                let sub = (object["subscriptionType"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                return .connected(detail: email ?? sub ?? "Signed in")
            }
        }
        return .signedOut
    }

    static func codexLoggedInLine(in raw: String) -> String? {
        let cleaned = ANSI.strip(raw)
        let lines = cleaned.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        // Reject explicit signed-out phrases first ("Not logged in" contains "logged in"!).
        if lines.contains(where: {
            $0.localizedCaseInsensitiveContains("not logged in")
                || $0.localizedCaseInsensitiveContains("logged out")
                || $0.localizedCaseInsensitiveContains("signed out")
        }) {
            return nil
        }
        return lines.first(where: { $0.localizedCaseInsensitiveContains("logged in") })
    }

    private static func probeCodex(path: String, runner: CommandRunning) async -> AISubscriptionStatus {
        guard let scratch = try? ScratchDirectory.make() else { return .signedOut }
        defer { scratch.remove() }
        let result: ShellResult
        #if os(Windows)
        guard let invocation = try? ClaudeInvocation.resolveWindows(
            path,
            toolDisplayName: "ChatGPT (Codex CLI)",
            defaultScriptPaths: AISubscriptionProvider.codex.defaultWindowsScriptPaths
        ) else {
            return .signedOut
        }
        let env = ClaudeCommand.windowsEnvironment(
            scratchPath: scratch.path,
            executablePath: invocation.executable,
            extraAllowedKeys: ["CODEX_HOME"]
        )
        let args = invocation.prefixArguments + ["login", "status"]
        guard let ran = try? await runner.run(
            invocation.executable,
            args,
            stdin: nil,
            environment: env,
            replaceEnvironment: true,
            workingDirectory: scratch.url,
            timeout: 12
        ) else {
            return .signedOut
        }
        result = ran
        #else
        let args = ClaudeCommand.wrapped(
            claudePath: path,
            claudeArguments: ["login", "status"],
            workingDirectory: scratch.path,
            extraAllowedDirectoryKeys: ["CODEX_HOME"]
        )
        guard let ran = try? await runner.run(ClaudeCommand.envPath, args, stdin: nil, environment: nil, timeout: 12) else {
            return .signedOut
        }
        result = ran
        #endif
        let combined = result.stdout + "\n" + result.stderr
        if result.succeeded, let line = codexLoggedInLine(in: combined) {
            return .connected(detail: line)
        }
        return .signedOut
    }

    static func probeGeminiCredentials(
        homeDirectory: URL,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> AISubscriptionStatus {
        let baseHome: URL
        if let customHome = environment["GEMINI_CLI_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !customHome.isEmpty {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: customHome, isDirectory: &isDir), isDir.boolValue {
                baseHome = URL(fileURLWithPath: customHome, isDirectory: true)
            } else {
                baseHome = homeDirectory
            }
        } else {
            baseHome = homeDirectory
        }
        let dir = baseHome.appendingPathComponent(".gemini", isDirectory: true)
        let accountsFile = dir.appendingPathComponent("google_accounts.json")
        if let data = try? Data(contentsOf: accountsFile) {
            let text = String(decoding: data, as: UTF8.self)
            let cleaned = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
            if let object = (try? JSONSerialization.jsonObject(with: Data(cleaned.utf8))) as? [String: Any] {
                if let active = object["active"] as? String {
                    let trimmed = active.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        return .connected(detail: trimmed)
                    }
                    // Explicitly empty "active" means logged out; do not fall through to stale oauth_creds.json.
                    return .signedOut
                }
                if object.keys.contains("active") {
                    // Explicit "active": null means logged out.
                    return .signedOut
                }
            }
        }
        let oauthFile = dir.appendingPathComponent("oauth_creds.json")
        if let data = try? Data(contentsOf: oauthFile) {
            let text = String(decoding: data, as: UTF8.self)
            let cleaned = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
            if let object = (try? JSONSerialization.jsonObject(with: Data(cleaned.utf8))) as? [String: Any] {
                let hasToken = ["refresh_token", "access_token", "id_token"].contains { key in
                    guard let value = object[key] as? String else { return false }
                    return !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                }
                if hasToken {
                    return .connected(detail: "Google account")
                }
            }
        }
        return .signedOut
    }

    /// Creates a temporary executable script (`.command` on macOS, `.ps1` on Windows) that launches the provider's
    /// subscription login (or install + login) in a user terminal so browser OAuth works cleanly.
    public static func makeSignInScript(for provider: AISubscriptionProvider) throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("woozy-mail-ai-login", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #if os(Windows)
        let scriptURL = folder.appendingPathComponent("connect-\(provider.rawValue).ps1")
        let installed = provider.executablePath.flatMap { AISubscriptionProvider.isInstalledExecutable(atPath: $0) ? $0 : nil }
        let body = windowsSignInScriptBody(for: provider, installedPath: installed)
        try writeAtomicallyWindows(Data(body.utf8), to: scriptURL)
        return scriptURL
        #else
        let scriptURL = folder.appendingPathComponent("connect-\(provider.rawValue).command")

        let shellQuote: (String) -> String = { raw in
            "'" + raw.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }
        let body: String
        if let path = provider.executablePath, AISubscriptionProvider.isInstalledExecutable(atPath: path) {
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
        #endif
    }

    /// Generates a PowerShell sign-in helper script using single-quoted escaping (`'` -> `''`, zero interpolation).
    static func windowsSignInScriptBody(for provider: AISubscriptionProvider, installedPath: String?) -> String {
        let psQuote: (String) -> String = { raw in
            let safe = raw.replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: "").replacingOccurrences(of: "\0", with: "")
            return "'" + safe.replacingOccurrences(of: "'", with: "''") + "'"
        }
        if let path = installedPath, !path.isEmpty {
            let invocation: String
            switch provider {
            case .claude: invocation = "& \(psQuote(path)) auth login"
            case .codex: invocation = "& \(psQuote(path)) login"
            case .gemini: invocation = "& \(psQuote(path))"
            }
            return [
                "Clear-Host",
                "Write-Host \(psQuote("Connecting \(provider.displayName) (\(provider.subscriptionLabel)) to Woozy Mail..."))",
                "Write-Host ''",
                invocation,
                "Write-Host ''",
                "Write-Host 'All set - you can close this window and return to Woozy Mail.'",
            ].joined(separator: "\r\n") + "\r\n"
        }
        let installCmd: String = switch provider {
        case .claude: "irm https://claude.ai/install.ps1 | iex"
        case .codex: "npm install -g @openai/codex"
        case .gemini: "npm install -g @google/gemini-cli"
        }
        return [
            "Clear-Host",
            "Write-Host \(psQuote("\(provider.displayName) CLI is not installed yet."))",
            "Write-Host ''",
            "Write-Host 'Install command:'",
            "Write-Host \(psQuote("  \(installCmd)"))",
            "Write-Host ''",
            "Write-Host 'Then run:'",
            "Write-Host \(psQuote("  \(provider.signInCommand)"))",
            "Write-Host ''",
            "Read-Host 'Press Enter to close'",
        ].joined(separator: "\r\n") + "\r\n"
    }

    #if os(Windows)
    private static func writeAtomicallyWindows(_ data: Data, to destination: URL) throws {
        let temp = destination.deletingLastPathComponent().appendingPathComponent(".\(destination.lastPathComponent).\(UUID().uuidString).tmp")
        let tempW: [WCHAR] = Array(temp.nativeFilePath.replacingOccurrences(of: "/", with: "\\").utf16) + [0]
        let destW: [WCHAR] = Array(destination.nativeFilePath.replacingOccurrences(of: "/", with: "\\").utf16) + [0]

        let created: HANDLE? = tempW.withUnsafeBufferPointer { ptr in
            CreateFileW(ptr.baseAddress, DWORD(GENERIC_WRITE), 0, nil, DWORD(CREATE_NEW), DWORD(FILE_ATTRIBUTE_NORMAL), nil)
        }
        guard let handle = created, handle != INVALID_HANDLE_VALUE else {
            throw MailError("Could not create \(destination.lastPathComponent) (Win32 error \(GetLastError())).")
        }
        var writeOK = true
        if !data.isEmpty {
            data.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { writeOK = false; return }
                var offset = 0
                while offset < raw.count {
                    let chunk = min(raw.count - offset, 64 * 1024)
                    var written: DWORD = 0
                    let ok = WriteFile(handle, base.advanced(by: offset), DWORD(chunk), &written, nil)
                    if !ok || written == 0 { writeOK = false; return }
                    offset += Int(written)
                }
            }
        }
        if writeOK { _ = FlushFileBuffers(handle) }
        CloseHandle(handle)
        guard writeOK else {
            tempW.withUnsafeBufferPointer { _ = DeleteFileW($0.baseAddress) }
            throw MailError("Could not write \(destination.lastPathComponent).")
        }
        let moveFlags = DWORD(MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)
        var lastError: DWORD = 0
        for attempt in 0..<6 {
            let moved: Bool = tempW.withUnsafeBufferPointer { src in
                destW.withUnsafeBufferPointer { dst in
                    MoveFileExW(src.baseAddress, dst.baseAddress, moveFlags)
                }
            }
            if moved { return }
            lastError = GetLastError()
            if (lastError == DWORD(ERROR_SHARING_VIOLATION) || lastError == DWORD(ERROR_ACCESS_DENIED)) && attempt < 5 {
                Thread.sleep(forTimeInterval: 0.025 * Double(attempt + 1))
                continue
            }
            break
        }
        tempW.withUnsafeBufferPointer { _ = DeleteFileW($0.baseAddress) }
        throw MailError("Could not save \(destination.lastPathComponent) (Win32 error \(lastError)).")
    }
    #endif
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
    private let state = EngineState(providerName: "ChatGPT", signInCommand: CodexCLIEngine.signInCommand)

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

    /// Clears cached auth/failure state so Refresh or sign-in immediately unlocks Codex CLI.
    public func resetStatusCache() async {
        await state.resetStatusCache()
    }

    public func status() async -> EngineStatus {
        guard let path = installedPath() else { return .missing }
        #if os(Windows)
        do {
            _ = try ClaudeInvocation.resolveWindows(
                path,
                toolDisplayName: "ChatGPT (Codex CLI)",
                defaultScriptPaths: AISubscriptionProvider.codex.defaultWindowsScriptPaths
            )
        } catch let error as ClaudeCallError {
            return .failing(message: error.message)
        } catch {
            return .failing(message: error.localizedDescription)
        }
        #endif
        return await state.resolveStatus(now: now) { [self] in await self.probe(path) }
    }

    private func installedPath() -> String? {
        guard let path = findPath(), AISubscriptionProvider.isInstalledExecutable(atPath: path) else { return nil }
        return path
    }

    private func probe(_ path: String) async -> AuthProbe {
        guard let scratch = try? ScratchDirectory.make() else { return .unknown }
        defer { scratch.remove() }
        let result: ShellResult
        #if os(Windows)
        guard let invocation = try? ClaudeInvocation.resolveWindows(
            path,
            toolDisplayName: "ChatGPT (Codex CLI)",
            defaultScriptPaths: AISubscriptionProvider.codex.defaultWindowsScriptPaths
        ) else {
            return .unknown
        }
        let env = ClaudeCommand.windowsEnvironment(
            scratchPath: scratch.path,
            executablePath: invocation.executable,
            extraAllowedKeys: ["CODEX_HOME"]
        )
        let args = invocation.prefixArguments + ["login", "status"]
        guard let ran = try? await runner.run(
            invocation.executable,
            args,
            stdin: nil,
            environment: env,
            replaceEnvironment: true,
            workingDirectory: scratch.url,
            timeout: Self.probeTimeout
        ) else {
            return .unknown
        }
        result = ran
        #else
        let args = ClaudeCommand.wrapped(
            claudePath: path,
            claudeArguments: ["login", "status"],
            workingDirectory: scratch.path,
            extraAllowedDirectoryKeys: ["CODEX_HOME"]
        )
        guard let ran = try? await runner.run(ClaudeCommand.envPath, args, stdin: nil, environment: nil, timeout: Self.probeTimeout) else {
            return .unknown
        }
        result = ran
        #endif
        let text = ANSI.strip(result.stdout + "\n" + result.stderr)
        if result.succeeded, let line = AISubscriptionAuth.codexLoggedInLine(in: text) {
            return .signedIn(fingerprint: line)
        }
        if text.localizedCaseInsensitiveContains("not logged in")
            || text.localizedCaseInsensitiveContains("logged out")
            || text.localizedCaseInsensitiveContains("signed out")
            || ClaudeOutput.matches(ClaudeOutput.loginError, text) {
            return .signedOut
        }
        return .unknown
    }

    public func brief(for thread: MailThread, account: MailAccount, today: Date) async throws -> Brief {
        try Task.checkCancellation()
        guard let newest = thread.lastIncoming ?? thread.lastMessage else { throw MailError("This thread has no messages.") }
        let payload = ThreadPayload(thread)
        let input = Prompts.briefInput(payload, account: account, today: today)

        var lastProblem = "ChatGPT's brief could not be read."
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
            if let valid = BriefValidator.validate(text, payload: payload, today: today) {
                return Brief(
                    threadKey: thread.key, messageID: newest.id, kind: valid.kind, ask: valid.ask, want: valid.want,
                    deadline: valid.deadline, directions: valid.directions, task: valid.task, event: valid.event,
                    label: valid.label, importance: valid.importance, generatedAt: now()
                )
            }
            lastProblem = "ChatGPT's brief was not in the expected shape."
        }
        if let lastCallFailure {
            await state.recordFailure(lastCallFailure, now: now())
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
        let sources = [direction, subject, name].joined(separator: "\n")
        return try await generateText(model: draftModel, system: Prompts.composeSystem, input: input, sources: sources, label: "ChatGPT's email")
    }

    private struct RetryableCallError: Error { let message: String }

    private func generateText(model: String, system: String, input: String, sources: String, label: String) async throws -> String {
        var lastProblem = "\(label) could not be read."
        var lastCallFailure: String?
        for attempt in 0..<Self.attempts {
            try Task.checkCancellation()
            let raw: String
            do {
                raw = try await call(model: model, system: system, input: input, priority: .interactive)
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
            case .empty: lastProblem = "\(label) came back empty."
            case .placeholder(let blank): lastProblem = "\(label) had a blank to fill in (\(blank)). Try again or write it yourself."
            case .unsupported(let word): lastProblem = "\(label) said \"\(word)\", which isn't in the email or your direction. Try again or write it yourself."
            }
        }
        if let lastCallFailure {
            await state.recordFailure(lastCallFailure, now: now())
        }
        throw MailError(lastProblem)
    }

    /// Inspects Codex `--json` JSONL events and fails closed if any shell, MCP, web search, file, or tool event ran.
    static func toolViolation(in stdout: String) -> String? {
        let forbiddenTypes: Set<String> = [
            "command_execution", "mcp_tool_call", "web_search", "file_change",
            "tool_call", "function_call", "tool_use", "local_shell_call", "shell_call"
        ]
        let cleaned = ANSI.strip(stdout.hasPrefix("\u{FEFF}") ? String(stdout.dropFirst()) : stdout)
        for line in cleaned.split(whereSeparator: \.isNewline) {
            guard let data = line.data(using: .utf8),
                  let event = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { continue }
            if let eventType = (event["type"] as? String)?.lowercased(),
               forbiddenTypes.contains(eventType) || eventType.contains("tool_call") || eventType.contains("command_execution") {
                return "the CLI emitted a tool event (\(eventType))"
            }
            if let item = event["item"] as? [String: Any],
               let itemType = (item["type"] as? String)?.lowercased(),
               forbiddenTypes.contains(itemType) || itemType.contains("tool") || itemType.contains("command") || itemType.contains("shell") {
                return "the model invoked a tool (\(itemType))"
            }
        }
        return nil
    }

    private func call(model: String, system: String, input: String, priority: CallPriority) async throws -> String {
        try Task.checkCancellation()
        #if os(Windows)
        guard let path = installedPath() else { throw MailError("ChatGPT (Codex CLI) isn't installed on this PC.") }
        #else
        guard let path = installedPath() else { throw MailError("ChatGPT (Codex CLI) isn't installed on this Mac.") }
        #endif
        if let blocked = await state.openCircuitMessage(now: now()) { throw MailError(blocked) }

        return try await gate.run(priority: priority) { [self] in
            if let blocked = await self.state.openCircuitMessage(now: self.now()) {
                throw MailError(blocked)
            }
            let who = VoiceProfile.current
            let combined = """
            SYSTEM INSTRUCTIONS (follow strictly; do not run tools or commands; reply with only the requested output):
            \(who.fill(system))

            USER INPUT:
            \(who.fill(input))
            """
            let scratch = try ScratchDirectory.make()
            defer { scratch.remove() }
            let outURL = scratch.url.appendingPathComponent("reply.txt")
            let outPath = outURL.nativeFilePath
            let codexArgs = [
                "--no-daemon",
                "exec",
                "--color", "never",
                "--json",
                "--disable", "shell_tool",
                "--disable", "unified_exec",
                "--disable", "apps",
                "-c", "mcp_servers={}",
                "-c", "web_search=\"disabled\"",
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
            let result: ShellResult
            do {
                #if os(Windows)
                let invocation: ClaudeInvocation
                do {
                    invocation = try ClaudeInvocation.resolveWindows(
                        path,
                        toolDisplayName: "ChatGPT (Codex CLI)",
                        defaultScriptPaths: AISubscriptionProvider.codex.defaultWindowsScriptPaths
                    )
                } catch let error as ClaudeCallError {
                    throw MailError(error.message)
                }
                let env = ClaudeCommand.windowsEnvironment(
                    scratchPath: scratch.path,
                    executablePath: invocation.executable,
                    extraAllowedKeys: ["CODEX_HOME"]
                )
                result = try await runner.run(
                    invocation.executable,
                    invocation.prefixArguments + codexArgs,
                    stdin: combined,
                    environment: env,
                    replaceEnvironment: true,
                    workingDirectory: scratch.url,
                    timeout: callTimeout
                )
                #else
                let wrapped = ClaudeCommand.wrapped(
                    claudePath: path,
                    claudeArguments: codexArgs,
                    workingDirectory: scratch.path,
                    extraAllowedDirectoryKeys: ["CODEX_HOME"]
                )
                result = try await runner.run(ClaudeCommand.envPath, wrapped, stdin: combined, environment: nil, timeout: callTimeout)
                #endif
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as CommandTimedOut {
                let message = "codex took longer than \(error.seconds) seconds."
                await state.recordFailure(message, now: now())
                throw MailError(message)
            } catch let error as MailError {
                throw error
            } catch {
                if Task.isCancelled { throw CancellationError() }
                let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                throw RetryableCallError(message: msg)
            }

            if let violation = Self.toolViolation(in: result.stdout) {
                let message = "ChatGPT's answer was thrown away: \(violation)."
                await state.recordFailure(message, now: now())
                throw MailError(message)
            }

            let rawOutput = (try? String(contentsOf: outURL, encoding: .utf8)) ?? ""
            let cleanedOutput = ANSI.strip(rawOutput.hasPrefix("\u{FEFF}") ? String(rawOutput.dropFirst()) : rawOutput)
            let outputText = cleanedOutput.trimmingCharacters(in: .whitespacesAndNewlines)
            if result.succeeded && !outputText.isEmpty {
                await state.recordSuccess(now: now())
                return outputText
            }
            let fullErr = ANSI.strip(result.stderr + "\n" + result.stdout)
            if fullErr.localizedCaseInsensitiveContains("unexpected argument") {
                let message = "Your Codex CLI version is out of date. Run npm install -g @openai/codex@latest and try again."
                await state.recordFailure(message, now: now())
                throw MailError(message)
            }
            if ClaudeOutput.matches(ClaudeOutput.loginError, fullErr) {
                await state.recordSignedOut(now: now())
                await state.startFingerprintRefresh { [self] in await self.probe(path) }
                throw MailError("ChatGPT is signed out. Sign in from \(AISettingsPath.label).")
            }
            let errText = ClaudeOutput.conciseError(fullErr)
            throw RetryableCallError(message: errText.isEmpty ? "ChatGPT did not return an answer." : errText)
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

    private static let zeroToolSettingsJSON = #"""
    {
      "tools": {
        "core": [],
        "exclude": [
          "read_file", "write_file", "replace", "edit", "run_shell_command", "shell",
          "glob", "grep_search", "search_file_content", "list_directory", "ls",
          "web_fetch", "google_web_search", "save_memory", "write_todos", "read_many_files"
        ]
      },
      "mcpServers": {},
      "hooks": {},
      "approvalMode": "default",
      "autoAccept": false
    }
    """#

    private let runner: CommandRunning
    private let findPath: @Sendable () -> String?
    private let briefModel: String
    private let draftModel: String
    private let callTimeout: TimeInterval
    private let retryDelay: Duration
    private let now: @Sendable () -> Date
    private let homeDirectory: URL
    private let gate = CallGate(limit: 2)
    private let state = EngineState(providerName: "Gemini", signInCommand: GeminiCLIEngine.signInCommand)

    public init(
        runner: CommandRunning = ProcessRunner(),
        findPath: @escaping @Sendable () -> String? = { AISubscriptionProvider.gemini.executablePath },
        briefModel: String = GeminiCLIEngine.defaultBriefModel,
        draftModel: String = GeminiCLIEngine.defaultDraftModel,
        callTimeout: TimeInterval = 120,
        now: @escaping @Sendable () -> Date = { Date() },
        homeDirectory: URL = URL(fileURLWithPath: PlatformPaths.homeDirectory(), isDirectory: true)
    ) {
        self.runner = runner
        self.findPath = findPath
        self.briefModel = briefModel
        self.draftModel = draftModel
        self.callTimeout = callTimeout
        self.retryDelay = .milliseconds(150)
        self.now = now
        self.homeDirectory = homeDirectory
    }

    /// Clears cached auth/failure state so Refresh or sign-in immediately unlocks Gemini CLI.
    public func resetStatusCache() async {
        await state.resetStatusCache()
    }

    public func status() async -> EngineStatus {
        guard let path = installedPath() else { return .missing }
        #if os(Windows)
        do {
            _ = try ClaudeInvocation.resolveWindows(
                path,
                toolDisplayName: "Gemini CLI",
                defaultScriptPaths: AISubscriptionProvider.gemini.defaultWindowsScriptPaths
            )
        } catch let error as ClaudeCallError {
            return .failing(message: error.message)
        } catch {
            return .failing(message: error.localizedDescription)
        }
        #endif
        return await state.resolveStatus(now: now) { [self] in await self.probe() }
    }

    private func installedPath() -> String? {
        guard let path = findPath(), AISubscriptionProvider.isInstalledExecutable(atPath: path) else { return nil }
        return path
    }

    private func probe() async -> AuthProbe {
        switch AISubscriptionAuth.probeGeminiCredentials(homeDirectory: homeDirectory) {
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
            if let valid = BriefValidator.validate(text, payload: payload, today: today) {
                return Brief(
                    threadKey: thread.key, messageID: newest.id, kind: valid.kind, ask: valid.ask, want: valid.want,
                    deadline: valid.deadline, directions: valid.directions, task: valid.task, event: valid.event,
                    label: valid.label, importance: valid.importance, generatedAt: now()
                )
            }
            lastProblem = "Gemini's brief was not in the expected shape."
        }
        if let lastCallFailure {
            await state.recordFailure(lastCallFailure, now: now())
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
        let sources = [direction, subject, name].joined(separator: "\n")
        return try await generateText(model: draftModel, system: Prompts.composeSystem, input: input, sources: sources, label: "Gemini's email")
    }

    private struct RetryableCallError: Error { let message: String }

    enum EnvelopeResult: Equatable {
        case response(String)
        case toolViolation(String)
        case apiError(String)
        case invalid
    }

    private func generateText(model: String, system: String, input: String, sources: String, label: String) async throws -> String {
        var lastProblem = "\(label) could not be read."
        var lastCallFailure: String?
        for attempt in 0..<Self.attempts {
            try Task.checkCancellation()
            let raw: String
            do {
                raw = try await call(model: model, system: system, input: input, priority: .interactive)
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
            case .empty: lastProblem = "\(label) came back empty."
            case .placeholder(let blank): lastProblem = "\(label) had a blank to fill in (\(blank)). Try again or write it yourself."
            case .unsupported(let word): lastProblem = "\(label) said \"\(word)\", which isn't in the email or your direction. Try again or write it yourself."
            }
        }
        if let lastCallFailure {
            await state.recordFailure(lastCallFailure, now: now())
        }
        throw MailError(lastProblem)
    }

    private func call(model: String, system: String, input: String, priority: CallPriority) async throws -> String {
        try Task.checkCancellation()
        #if os(Windows)
        guard let path = installedPath() else { throw MailError("Gemini CLI isn't installed on this PC.") }
        #else
        guard let path = installedPath() else { throw MailError("Gemini CLI isn't installed on this Mac.") }
        #endif
        if let blocked = await state.openCircuitMessage(now: now()) { throw MailError(blocked) }

        return try await gate.run(priority: priority) { [self] in
            if let blocked = await self.state.openCircuitMessage(now: self.now()) {
                throw MailError(blocked)
            }
            let who = VoiceProfile.current
            let combined = """
            SYSTEM INSTRUCTIONS (follow strictly; do not call any tools; output only the requested answer):
            \(who.fill(system))

            USER INPUT:
            \(who.fill(input))
            """
            let scratch = try ScratchDirectory.make()
            defer { scratch.remove() }
            // Write strict zero-tool system and workspace settings inside the scratch folder (fail closed if writing fails)
            // so user YOLO mode, MCP servers, hooks, and built-in file/shell/web tools cannot run on untrusted email text.
            let projectGeminiDir = scratch.url.appendingPathComponent(".gemini", isDirectory: true)
            let projectSettingsURL = projectGeminiDir.appendingPathComponent("settings.json")
            let systemSettingsURL = scratch.url.appendingPathComponent("gemini-system-settings.json")
            let settingsData = Data(Self.zeroToolSettingsJSON.utf8)
            do {
                try FileManager.default.createDirectory(at: projectGeminiDir, withIntermediateDirectories: true)
                try PlatformPaths.writeAtomically(settingsData, to: projectSettingsURL, privatePermissions: true)
                try PlatformPaths.writeAtomically(settingsData, to: systemSettingsURL, privatePermissions: true)
            } catch {
                throw MailError("Could not create isolated zero-tool settings for Gemini CLI: \(error.localizedDescription)")
            }

            let geminiArgs = [
                "-m", model,
                "-o", "json",
                "--approval-mode", "default",
                "-e", "none",
                "--allowed-mcp-server-names", "",
                "--allowed-tools", "",
            ]
            let result: ShellResult
            do {
                #if os(Windows)
                let invocation: ClaudeInvocation
                do {
                    invocation = try ClaudeInvocation.resolveWindows(
                        path,
                        toolDisplayName: "Gemini CLI",
                        defaultScriptPaths: AISubscriptionProvider.gemini.defaultWindowsScriptPaths
                    )
                } catch let error as ClaudeCallError {
                    throw MailError(error.message)
                }
                // Subscription mode: allow Workspace project ID & custom CLI home, never forward API keys.
                var env = ClaudeCommand.windowsEnvironment(
                    scratchPath: scratch.path,
                    executablePath: invocation.executable,
                    extraAllowedKeys: ["GOOGLE_CLOUD_PROJECT", "GOOGLE_CLOUD_PROJECT_ID", "GEMINI_CLI_HOME"]
                )
                env["GEMINI_CLI_SYSTEM_SETTINGS_PATH"] = systemSettingsURL.nativeFilePath
                result = try await runner.run(
                    invocation.executable,
                    invocation.prefixArguments + geminiArgs,
                    stdin: combined,
                    environment: env,
                    replaceEnvironment: true,
                    workingDirectory: scratch.url,
                    timeout: callTimeout
                )
                #else
                let wrapped = ClaudeCommand.wrapped(
                    claudePath: path,
                    claudeArguments: geminiArgs,
                    workingDirectory: scratch.path,
                    extraAllowedDirectoryKeys: ["GEMINI_CLI_HOME"],
                    extraAllowedValueKeys: ["GOOGLE_CLOUD_PROJECT", "GOOGLE_CLOUD_PROJECT_ID"],
                    extraPairs: ["GEMINI_CLI_SYSTEM_SETTINGS_PATH=\(systemSettingsURL.path)"]
                )
                result = try await runner.run(ClaudeCommand.envPath, wrapped, stdin: combined, environment: nil, timeout: callTimeout)
                #endif
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as CommandTimedOut {
                let message = "gemini took longer than \(error.seconds) seconds."
                await state.recordFailure(message, now: now())
                throw MailError(message)
            } catch let error as MailError {
                throw error
            } catch {
                if Task.isCancelled { throw CancellationError() }
                let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                throw RetryableCallError(message: msg)
            }

            switch Self.parseEnvelope(from: result.stdout) {
            case .toolViolation(let why):
                let message = "Gemini's answer was thrown away: \(why)."
                await state.recordFailure(message, now: now())
                throw MailError(message)
            case .response(let text) where result.succeeded && !text.isEmpty:
                await state.recordSuccess(now: now())
                return text
            case .apiError(let detail):
                let fullErr = ANSI.strip(detail + "\n" + result.stderr)
                if fullErr.localizedCaseInsensitiveContains("ProjectIdRequiredError")
                    || fullErr.localizedCaseInsensitiveContains("GOOGLE_CLOUD_PROJECT") {
                    let message = "Gemini CLI needs GOOGLE_CLOUD_PROJECT for Workspace accounts. Connect Google Gemini directly in \(AISettingsPath.label) instead."
                    await state.recordFailure(message, now: now())
                    throw MailError(message)
                }
                if ClaudeOutput.matches(ClaudeOutput.loginError, fullErr) {
                    await state.recordSignedOut(now: now())
                    await state.startFingerprintRefresh { [self] in await self.probe() }
                    throw MailError("Gemini is signed out. Sign in from \(AISettingsPath.label).")
                }
                throw RetryableCallError(message: ClaudeOutput.conciseError(fullErr))
            default:
                break
            }

            let fullErr = ANSI.strip(result.stderr + "\n" + result.stdout)
            if fullErr.localizedCaseInsensitiveContains("ProjectIdRequiredError")
                || fullErr.localizedCaseInsensitiveContains("GOOGLE_CLOUD_PROJECT") {
                let message = "Gemini CLI needs GOOGLE_CLOUD_PROJECT for Workspace accounts. Connect Google Gemini directly in \(AISettingsPath.label) instead."
                await state.recordFailure(message, now: now())
                throw MailError(message)
            }
            if ClaudeOutput.matches(ClaudeOutput.loginError, fullErr) {
                await state.recordSignedOut(now: now())
                await state.startFingerprintRefresh { [self] in await self.probe() }
                throw MailError("Gemini is signed out. Sign in from \(AISettingsPath.label).")
            }
            let errText = ClaudeOutput.conciseError(fullErr)
            throw RetryableCallError(message: errText.isEmpty ? "Gemini did not return an answer." : errText)
        }
    }

    static func parseEnvelope(from stdout: String) -> EnvelopeResult {
        let objects = JSONObjectExtractor.extractAll(from: stdout)
        // Prefer the last envelope object that looks like Gemini `-o json` output.
        for object in objects.reversed() {
            if let stats = object["stats"] as? [String: Any],
               let tools = stats["tools"] as? [String: Any] {
                if let totalCalls = tools["totalCalls"] as? Int, totalCalls > 0 {
                    return .toolViolation("the CLI executed \(totalCalls) tool call(s)")
                }
                if let totalCalls = tools["totalCalls"] as? Double, totalCalls > 0 {
                    return .toolViolation("the CLI executed \(Int(totalCalls)) tool call(s)")
                }
                if let byName = tools["byName"] as? [String: Any], !byName.isEmpty {
                    return .toolViolation("the CLI invoked tools: \(byName.keys.sorted().joined(separator: ", "))")
                }
            }
            if let errorObj = object["error"] as? [String: Any] {
                let message = (errorObj["message"] as? String)
                    ?? (errorObj["type"] as? String)
                    ?? "Gemini CLI returned an error."
                return .apiError(message)
            }
            if let errorText = object["error"] as? String, !errorText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return .apiError(errorText)
            }
            if let response = object["response"] as? String {
                let trimmed = response.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? .invalid : .response(trimmed)
            }
        }
        return .invalid
    }

    static func extractResponse(from stdout: String) -> String? {
        if case .response(let text) = parseEnvelope(from: stdout) {
            return text
        }
        return nil
    }
}
