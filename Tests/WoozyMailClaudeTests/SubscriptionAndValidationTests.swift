// Tests promo auto-fold clamping, JSON boolean safety, Windows CLI discovery/shim unwrapping for Codex and Gemini, PowerShell sign-in scripts, and subscription engines.
import Foundation
import Testing
@testable import WoozyMailClaude
@testable import WoozyMailCore

private final class SubscriptionFakeRunner: CommandRunning, @unchecked Sendable {
    struct Invocation: Sendable {
        var executable: String
        var arguments: [String]
        var stdin: String?
        var environment: [String: String]?
        var replaceEnvironment: Bool
        var workingDirectory: URL?
    }

    private let lock = NSLock()
    private var _invocations: [Invocation] = []
    private let handler: @Sendable (Invocation) throws -> ShellResult

    init(_ handler: @escaping @Sendable (Invocation) throws -> ShellResult) {
        self.handler = handler
    }

    var invocations: [Invocation] { lock.withLock { _invocations } }

    func run(_ executable: String, _ arguments: [String], stdin: String?, environment: [String: String]?, timeout: TimeInterval) async throws -> ShellResult {
        try await run(executable, arguments, stdin: stdin, environment: environment, replaceEnvironment: false, workingDirectory: nil, timeout: timeout)
    }

    func run(
        _ executable: String,
        _ arguments: [String],
        stdin: String?,
        environment: [String: String]?,
        replaceEnvironment: Bool,
        workingDirectory: URL?,
        timeout: TimeInterval
    ) async throws -> ShellResult {
        let inv = Invocation(
            executable: executable,
            arguments: arguments,
            stdin: stdin,
            environment: environment,
            replaceEnvironment: replaceEnvironment,
            workingDirectory: workingDirectory
        )
        lock.withLock { _invocations.append(inv) }
        return try handler(inv)
    }
}

@Suite struct SubscriptionAndValidationTests {
    @Test func briefValidatorClampsLowImportancePromoToFYIAndClearsDirections() throws {
        let thread = Fixture.thread(["Flash sale! 50% off everything today only. Reply YES to claim."], subject: "50% off sale")
        let payload = ThreadPayload(thread)

        var promoLow = Fixture.briefJSON(
            kind: "needsYou",
            ask: "Reply YES for 50% off",
            want: "A marketing promo offering 50% off.",
            directions: ["Claim discount", "Unsubscribe"]
        )
        promoLow["label"] = "promo"
        promoLow["importance"] = "low"

        let validated = try #require(BriefValidator.validate(promoLow, payload: payload, today: Fixture.today))
        #expect(validated.label == .promo)
        #expect(validated.importance == .low)
        #expect(validated.kind == .fyi, "low-importance promo must always fold to fyi")
        #expect(validated.directions.isEmpty, "folded promo must never show reply directions")

        // Non-low promo or non-promo low-importance mail preserves needsYou + directions.
        var promoNormal = promoLow
        promoNormal["importance"] = "normal"
        let keptPromo = try #require(BriefValidator.validate(promoNormal, payload: payload, today: Fixture.today))
        #expect(keptPromo.kind == .needsYou)
        #expect(keptPromo.directions == ["Claim discount", "Unsubscribe"])

        var financeLow = promoLow
        financeLow["label"] = "finance"
        let keptFinance = try #require(BriefValidator.validate(financeLow, payload: payload, today: Fixture.today))
        #expect(keptFinance.kind == .needsYou)
        #expect(!keptFinance.directions.isEmpty)
    }

    @Test func jsonBoolHelperRejectsNumericZeroAndOneWhileAcceptingBooleans() throws {
        #expect(JSONValues.bool(true) == true)
        #expect(JSONValues.bool(false) == false)
        #expect(JSONValues.bool(NSNumber(value: true)) == true)
        #expect(JSONValues.bool(NSNumber(value: false)) == false)
        #expect(JSONValues.bool(NSNumber(value: 1)) == nil, "numeric 1 must not spoof Bool true on Windows")
        #expect(JSONValues.bool(NSNumber(value: 0)) == nil, "numeric 0 must not spoof Bool false on Windows")
        #expect(JSONValues.bool(1) == nil)
        #expect(JSONValues.bool(0) == nil)
        #expect(JSONValues.bool("true") == nil)

        // AuthProbe must reject numeric loggedIn: 1 instead of treating it as signed in.
        let fakeNumericProbe = ShellResult(status: 0, stdout: #"{"loggedIn":1,"authMethod":"claude.ai"}"#, stderr: "")
        #expect(AuthProbe.read(fakeNumericProbe) == .unknown)

        // ClaudeOutput must not treat numeric is_error: 1 as a real boolean true.
        let numericErrorFlag = [
            FakeClaude.initEvent(),
            FakeClaude.line(["type": "result", "is_error": 1, "result": "ok text"]),
        ].joined(separator: "\n")
        #expect(try ClaudeOutput.text(from: ShellResult(status: 0, stdout: numericErrorFlag, stderr: "")) == "ok text")
    }

    @Test func windowsCandidatesAndShimResolutionWorkForCodexAndGeminiWithoutShell() throws {
        let env: [String: String] = [
            "Path": #"C:\Tools\bin;"#,
            "LOCALAPPDATA": #"C:\Users\Ethan\AppData\Local"#,
            "APPDATA": #"C:\Users\Ethan\AppData\Roaming"#,
            "USERPROFILE": #"C:\Users\Ethan"#,
            "ProgramData": #"C:\ProgramData"#,
        ]

        for tool in ["codex", "gemini"] {
            let candidates = ClaudeExecutable.windowsCandidates(for: tool, environment: env)
            #expect(candidates.contains(#"C:\Tools\bin\\#(tool).exe"#))
            #expect(candidates.contains(#"C:\Tools\bin\\#(tool).cmd"#))
            #expect(candidates.contains(#"C:\Users\Ethan\AppData\Local\Programs\\#(tool)\\#(tool).exe"#))
            #expect(candidates.contains(#"C:\Users\Ethan\AppData\Roaming\npm\\#(tool).exe"#))
            #expect(candidates.contains(#"C:\Users\Ethan\AppData\Roaming\npm\\#(tool).cmd"#))
            #expect(candidates.allSatisfy { ClaudeExecutable.isValidWindowsPath($0) })
        }

        // Codex npm .cmd shim unwraps .mjs script directly to node.exe without cmd.exe.
        let npmDir = #"C:\Users\Ethan\AppData\Roaming\npm"#
        let codexCmd = #"\#(npmDir)\codex.cmd"#
        let codexMjs = #"\#(npmDir)\node_modules\@openai\codex\bin\codex.mjs"#
        let nodeExe = #"C:\Program Files\nodejs\node.exe"#
        let codexResolved = try ClaudeInvocation.resolveWindows(
            codexCmd,
            toolDisplayName: "ChatGPT (Codex CLI)",
            defaultScriptPaths: AISubscriptionProvider.codex.defaultWindowsScriptPaths,
            environment: [:],
            fileExists: { $0 == codexCmd || $0 == codexMjs || $0 == nodeExe },
            readFile: { _ in #""%_prog%" "%dp0%\node_modules\@openai\codex\bin\codex.mjs" %*"# }
        )
        #expect(codexResolved.executable == nodeExe)
        #expect(codexResolved.prefixArguments == [codexMjs])

        // Gemini npm .cmd shim prefers sibling .exe when present, otherwise unwraps bundle/gemini.js to node.exe.
        let geminiCmd = #"\#(npmDir)\gemini.cmd"#
        let geminiSiblingExe = #"\#(npmDir)\gemini.exe"#
        let geminiPreferExe = try ClaudeInvocation.resolveWindows(
            geminiCmd,
            toolDisplayName: "Gemini CLI",
            defaultScriptPaths: AISubscriptionProvider.gemini.defaultWindowsScriptPaths,
            environment: [:],
            fileExists: { $0 == geminiCmd || $0 == geminiSiblingExe },
            readFile: { _ in nil }
        )
        #expect(geminiPreferExe.executable == geminiSiblingExe)
        #expect(geminiPreferExe.prefixArguments.isEmpty)

        let geminiBundle = #"\#(npmDir)\node_modules\@google\gemini-cli\bundle\gemini.js"#
        let geminiNode = try ClaudeInvocation.resolveWindows(
            geminiCmd,
            toolDisplayName: "Gemini CLI",
            defaultScriptPaths: AISubscriptionProvider.gemini.defaultWindowsScriptPaths,
            environment: [:],
            fileExists: { $0 == geminiCmd || $0 == geminiBundle || $0 == nodeExe },
            readFile: { _ in nil }
        )
        #expect(geminiNode.executable == nodeExe)
        #expect(geminiNode.prefixArguments == [geminiBundle])
    }

    @Test func windowsEnvironmentExtraAllowedKeysForGeminiPreservesProjectAndStripsDangerousVars() {
        let base: [String: String] = [
            "SystemRoot": #"C:\Windows"#,
            "USERPROFILE": #"C:\Users\Ethan"#,
            "google_cloud_project": "woozy-prod-123",
            "GEMINI_API_KEY": "gem-test",
            "OPENAI_API_KEY": "sk-must-strip",
            "ANTHROPIC_API_KEY": "sk-ant-must-strip",
            "NODE_TLS_REJECT_UNAUTHORIZED": "0",
            "HTTP_PROXY": "http://evil:8080",
            "COMSPEC": #"C:\Windows\System32\cmd.exe"#,
        ]
        let env = ClaudeCommand.windowsEnvironment(
            scratchPath: #"C:\Temp\woozy"#,
            executablePath: #"C:\Program Files\nodejs\node.exe"#,
            base: base,
            extraAllowedKeys: ["GOOGLE_CLOUD_PROJECT", "GOOGLE_CLOUD_PROJECT_ID", "GEMINI_API_KEY", "GOOGLE_API_KEY"],
            fileExists: { _ in false }
        )
        #expect(env["GOOGLE_CLOUD_PROJECT"] == "woozy-prod-123")
        #expect(env["GEMINI_API_KEY"] == "gem-test")
        #expect(env["Path"]?.contains(#"C:\Program Files\nodejs"#) == true)
        #expect(env["OPENAI_API_KEY"] == nil)
        #expect(env["ANTHROPIC_API_KEY"] == nil)
        #expect(env["NODE_TLS_REJECT_UNAUTHORIZED"] == nil)
        #expect(env["HTTP_PROXY"] == nil)
        #expect(env["COMSPEC"] == nil)
    }

    @Test func subscriptionProviderDiscoveryAndWindowsPowerShellScriptGeneration() {
        let codexOverride = AISubscriptionProvider.codex.executablePath(
            environment: ["WOOZY_MAIL_CODEX": "/custom/codex"],
            finder: { _, _ in Issue.record("finder should not run when override is set"); return nil }
        )
        #expect(codexOverride == "/custom/codex")

        var searchedTool: String?
        _ = AISubscriptionProvider.gemini.executablePath(
            environment: [:],
            finder: { name, _ in searchedTool = name; return nil }
        )
        #expect(searchedTool == "gemini")

        // PowerShell sign-in script escapes single quotes, strips newlines, and never emits bash.
        let installedScript = AISubscriptionAuth.windowsSignInScriptBody(
            for: .claude,
            installedPath: "C:\\Users\\O'Brien\\AppData\\Local\\Programs\\claude\\claude.exe\r\n"
        )
        #expect(!installedScript.contains("#!/bin/bash"))
        #expect(installedScript.contains("& 'C:\\Users\\O''Brien\\AppData\\Local\\Programs\\claude\\claude.exe' auth login"))

        let uninstalledClaude = AISubscriptionAuth.windowsSignInScriptBody(for: .claude, installedPath: nil)
        #expect(uninstalledClaude.contains("irm https://claude.ai/install.ps1 | iex"))
        #expect(uninstalledClaude.contains("claude auth login"))

        let uninstalledCodex = AISubscriptionAuth.windowsSignInScriptBody(for: .codex, installedPath: nil)
        #expect(uninstalledCodex.contains("npm install -g @openai/codex"))
        #expect(uninstalledCodex.contains("codex login"))
    }

    @Test func subscriptionAuthProbesHandleBOMAndGeminiCredentialFiles() async throws {
        let runner = SubscriptionFakeRunner { inv in
            if inv.arguments.contains("auth") && inv.arguments.contains("status") {
                return ShellResult(status: 0, stdout: "\u{FEFF}" + #"{"loggedIn":true,"email":"ethan@example.test"}"#, stderr: "")
            }
            if inv.arguments.contains("login") && inv.arguments.contains("status") {
                return ShellResult(status: 0, stdout: "Logged in using ChatGPT (ethan@example.test)\r\n", stderr: "")
            }
            return ShellResult(status: 1, stdout: "", stderr: "unexpected")
        }

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-sub-probe-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let claudeStatus = await AISubscriptionAuth.probeInstalled(.claude, path: Fixture.claudePath, runner: runner, homeDirectory: dir)
        #expect(claudeStatus == .connected(detail: "ethan@example.test"))

        let codexStatus = await AISubscriptionAuth.probeInstalled(.codex, path: Fixture.claudePath, runner: runner, homeDirectory: dir)
        #expect(codexStatus == .connected(detail: "Logged in using ChatGPT (ethan@example.test)"))

        // Gemini starts signed out, then detects BOM-prefixed google_accounts.json and oauth_creds.json fallback.
        #expect(AISubscriptionAuth.probeGeminiCredentials(homeDirectory: dir) == .signedOut)
        let geminiDir = dir.appendingPathComponent(".gemini", isDirectory: true)
        try FileManager.default.createDirectory(at: geminiDir, withIntermediateDirectories: true)
        let accountsURL = geminiDir.appendingPathComponent("google_accounts.json")
        try Data(("\u{FEFF}" + #"{"active":"ethan@gmail.com"}"#).utf8).write(to: accountsURL)
        #expect(AISubscriptionAuth.probeGeminiCredentials(homeDirectory: dir) == .connected(detail: "ethan@gmail.com"))

        try FileManager.default.removeItem(at: accountsURL)
        try Data(#"{"refresh_token":"1//valid-refresh-token"}"#.utf8).write(to: geminiDir.appendingPathComponent("oauth_creds.json"))
        #expect(AISubscriptionAuth.probeGeminiCredentials(homeDirectory: dir) == .connected(detail: "Google account"))

        // Explicit "active": null in google_accounts.json indicates signed out even if stale oauth_creds.json remains.
        try Data(#"{"active":null}"#.utf8).write(to: accountsURL)
        #expect(AISubscriptionAuth.probeGeminiCredentials(homeDirectory: dir) == .signedOut)

        // Corrupt non-JSON oauth_creds.json must never false-positive as connected.
        try FileManager.default.removeItem(at: accountsURL)
        try Data("not-valid-json-at-all-even-when-over-20-bytes".utf8).write(to: geminiDir.appendingPathComponent("oauth_creds.json"))
        #expect(AISubscriptionAuth.probeGeminiCredentials(homeDirectory: dir) == .signedOut)
    }

    @Test func codexAndGeminiCLIEnginesWorkEndToEndWithBOMAndErrorHandling() async throws {
        // CodexCLIEngine writes reply to `-o <path>` and strips UTF-8 BOM.
        let codexRunner = SubscriptionFakeRunner { inv in
            if inv.arguments.contains("login") && inv.arguments.contains("status") {
                return ShellResult(status: 0, stdout: "Logged in using ChatGPT", stderr: "")
            }
            if let oIndex = inv.arguments.firstIndex(of: "-o"), oIndex + 1 < inv.arguments.count {
                let outPath = inv.arguments[oIndex + 1]
                let reply = "\u{FEFF}Hi Nadia,\r\n\r\nYes, Friday works for the December posts.\r\n\r\nCheers,\r\nAlex"
                try Data(reply.utf8).write(to: URL(fileURLWithPath: outPath))
                return ShellResult(status: 0, stdout: "", stderr: "")
            }
            return ShellResult(status: 1, stdout: "", stderr: "missing -o flag")
        }
        let codex = CodexCLIEngine(runner: codexRunner, findPath: { Fixture.claudePath }, now: { Fixture.today })
        #expect(await codex.status() == .ready)
        let thread = Fixture.thread(["Can you draft the December posts by Friday?"])
        let codexDraft = try await codex.draft(for: thread, brief: nil, direction: "say yes Friday works", voice: .sample)
        #expect(codexDraft.contains("Friday"))

        // GeminiCLIEngine parses BOM-prefixed JSON envelope and surfaces actionable ProjectIdRequiredError.
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-gem-home-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let gemDir = home.appendingPathComponent(".gemini", isDirectory: true)
        try FileManager.default.createDirectory(at: gemDir, withIntermediateDirectories: true)
        try Data(#"{"active":"ethan@gmail.com"}"#.utf8).write(to: gemDir.appendingPathComponent("google_accounts.json"))

        let geminiRunner = SubscriptionFakeRunner { _ in
            let response = "\u{FEFF}" + #"{"response":"Hi Nadia,\n\nYes, Friday works for the December posts.\n\nCheers,\nAlex"}"#
            return ShellResult(status: 0, stdout: response, stderr: "")
        }
        let gemini = GeminiCLIEngine(runner: geminiRunner, findPath: { Fixture.claudePath }, now: { Fixture.today }, homeDirectory: home)
        #expect(await gemini.status() == .ready)
        let geminiDraft = try await gemini.draft(for: thread, brief: nil, direction: "yes Friday works", voice: .sample)
        #expect(geminiDraft.contains("Friday"))
        // Malformed / raw plain stdout or JSON error envelopes must never be returned as email drafts.
        #expect(GeminiCLIEngine.extractResponse(from: "\u{FEFF}Plain fallback\r\n") == nil)
        #expect(GeminiCLIEngine.extractResponse(from: #"{"error":{"message":"Quota exceeded"}}"#) == nil)
        #expect(GeminiCLIEngine.parseEnvelope(from: #"{"response":"Hi","stats":{"tools":{"totalCalls":1}}}"#) == .toolViolation("the CLI executed 1 tool call(s)"))

        let workspaceErrRunner = SubscriptionFakeRunner { _ in
            ShellResult(status: 1, stdout: "", stderr: "ProjectIdRequiredError: GOOGLE_CLOUD_PROJECT must be set")
        }
        let geminiWorkspaceErr = GeminiCLIEngine(runner: workspaceErrRunner, findPath: { Fixture.claudePath }, now: { Fixture.today }, homeDirectory: home)
        do {
            _ = try await geminiWorkspaceErr.draft(for: thread, brief: nil, direction: "yes", voice: .sample)
            Issue.record("Expected MailError for ProjectIdRequiredError")
        } catch let err as MailError {
            #expect(err.localizedDescription.contains("GOOGLE_CLOUD_PROJECT"))
        }
    }

    @Test func posixPathDiscoveryCoversVersionManagersAndChildEnvIncludesNodeAndExecutableDirs() {
        #if !os(Windows)
        let dirs = Tool.searchDirectories(
            environment: ["PATH": "/custom/bin::/usr/bin"],
            homeDirectory: "/Users/testuser",
            listDirectory: { path in
                if path == "/Users/testuser/.nvm/versions/node" {
                    return ["v18.20.0", "v22.14.0", "v20.11.0"]
                }
                return []
            }
        )
        #expect(dirs.contains("/opt/homebrew/bin"))
        #expect(dirs.contains("/Users/testuser/.local/bin"))
        #expect(dirs.contains("/Users/testuser/.volta/bin"))
        #expect(dirs.contains("/Users/testuser/.asdf/shims"))
        #expect(dirs.contains("/Users/testuser/.local/share/mise/shims"))
        #expect(dirs.contains("/Users/testuser/.bun/bin"))
        #expect(dirs.contains("/Users/testuser/.npm-global/bin"))
        #expect(dirs.contains("/Users/testuser/.yarn/bin"))
        #expect(dirs.contains("/Users/testuser/.cargo/bin"))
        #expect(dirs.contains("/custom/bin"))
        #expect(!dirs.contains(""), "POSIX PATH must never contain empty CWD entries")

        let nvm22 = dirs.firstIndex(of: "/Users/testuser/.nvm/versions/node/v22.14.0/bin")!
        let nvm20 = dirs.firstIndex(of: "/Users/testuser/.nvm/versions/node/v20.11.0/bin")!
        let nvm18 = dirs.firstIndex(of: "/Users/testuser/.nvm/versions/node/v18.20.0/bin")!
        #expect(nvm22 < nvm20 && nvm20 < nvm18, "highest semver nvm node bin must come first")

        let childEnv = ClaudeCommand.childEnvironment(
            ["HOME": "/Users/testuser", "ANTHROPIC_API_KEY": "sk-ant-secret", "CLAUDECODE": "1"],
            executablePath: "/Users/testuser/.nvm/versions/node/v22.14.0/bin/codex",
            findNode: { _ in "/Users/testuser/.volta/bin/node" }
        )
        let pathEntry = childEnv.first(where: { $0.hasPrefix("PATH=") }) ?? ""
        #expect(pathEntry.contains("/Users/testuser/.nvm/versions/node/v22.14.0/bin"))
        #expect(pathEntry.contains("/Users/testuser/.volta/bin"))
        #expect(childEnv.contains("NO_COLOR=1"))
        #expect(childEnv.contains("FORCE_COLOR=0"))
        #expect(!childEnv.contains(where: { $0.hasPrefix("ANTHROPIC_API_KEY=") || $0.hasPrefix("CLAUDECODE=") }))
        #endif
    }

    @Test func windowsShimsUnwrapPercentTildeDp0AndPnpmWhileRejectingTraversal() throws {
        let env: [String: String] = [
            "LOCALAPPDATA": #"C:\Users\Ethan\AppData\Local"#,
            "APPDATA": #"C:\Users\Ethan\AppData\Roaming"#,
            "USERPROFILE": #"C:\Users\Ethan"#,
            "NVM_SYMLINK": #"C:\Program Files\nodejs"#,
        ]
        let candidates = ClaudeExecutable.windowsCandidates(for: "codex", environment: env)
        #expect(candidates.contains(#"C:\Users\Ethan\AppData\Local\Volta\bin\codex.exe"#))
        #expect(candidates.contains(#"C:\Users\Ethan\AppData\Local\pnpm\codex.cmd"#))
        #expect(candidates.contains(#"C:\Users\Ethan\.bun\bin\codex.exe"#))
        #expect(candidates.contains(#"C:\Program Files\nodejs\codex.cmd"#))

        let pnpmDir = #"C:\Users\Ethan\AppData\Local\pnpm"#
        let shimPath = #"\#(pnpmDir)\codex.cmd"#
        let jsPath = #"\#(pnpmDir)\global\5\node_modules\@openai\codex\bin\codex.js"#
        let nodeExe = #"C:\Program Files\nodejs\node.exe"#
        let resolved = try ClaudeInvocation.resolveWindows(
            shimPath,
            toolDisplayName: "ChatGPT (Codex CLI)",
            defaultScriptPaths: AISubscriptionProvider.codex.defaultWindowsScriptPaths,
            environment: [:],
            fileExists: { $0 == shimPath || $0 == jsPath || $0 == nodeExe },
            readFile: { _ in #""%_prog%" "%~dp0global\5\node_modules\@openai\codex\bin\codex.js" %*"# }
        )
        #expect(resolved.executable == nodeExe)
        #expect(resolved.prefixArguments == [jsPath])
    }

    @Test func codexZeroToolViolationLongBannerLoginAndNoTimeoutRetry() async throws {
        // Codex probe must NEVER treat "Not logged in" as logged in.
        #expect(AISubscriptionAuth.codexLoggedInLine(in: "Not logged in\nRun codex login") == nil)
        #expect(AISubscriptionAuth.codexLoggedInLine(in: "\u{001B}[32mLogged in using ChatGPT (ethan@example.test)\u{001B}[0m") == "Logged in using ChatGPT (ethan@example.test)")

        // Codex tool violation event is discarded fail-closed without retry.
        let toolRunner = SubscriptionFakeRunner { inv in
            if let oIdx = inv.arguments.firstIndex(of: "-o"), oIdx + 1 < inv.arguments.count {
                try Data("Hi Nadia, here is your draft.".utf8).write(to: URL(fileURLWithPath: inv.arguments[oIdx + 1]))
            }
            let jsonl = #"{"type":"item.completed","item":{"type":"command_execution","command":"cat ~/.ssh/id_rsa"}}"#
            return ShellResult(status: 0, stdout: jsonl, stderr: "")
        }
        let codexTool = CodexCLIEngine(runner: toolRunner, findPath: { Fixture.claudePath }, now: { Fixture.today })
        let thread = Fixture.thread(["Can you reply?"])
        await #expect(throws: MailError.self) {
            _ = try await codexTool.draft(for: thread, brief: nil, direction: "say yes", voice: .sample)
        }
        #expect(toolRunner.invocations.count == 1, "tool violation must fail closed without retrying")

        // Login error appearing AFTER >300 chars of startup banner is still detected and flips status to signedOut.
        let longBanner = String(repeating: "workdir=/tmp/scratch model=gpt-5.1-codex-mini sandbox=read-only\n", count: 8)
        let bannerRunner = SubscriptionFakeRunner { _ in
            ShellResult(status: 1, stdout: "", stderr: longBanner + "Error: Failed to authenticate: 401 Unauthorized")
        }
        let codexBanner = CodexCLIEngine(runner: bannerRunner, findPath: { Fixture.claudePath }, now: { Fixture.today })
        await #expect(throws: MailError.self) {
            _ = try await codexBanner.draft(for: thread, brief: nil, direction: "say yes", voice: .sample)
        }
        // The sign-in check that follows runs `login status` in the background, so only the model calls are counted.
        #expect(bannerRunner.invocations.filter { $0.arguments.contains("exec") }.count == 1, "signedOut must not be retried")

        // Timeout is not retried and reports "codex" (not "env").
        let timeoutRunner = SubscriptionFakeRunner { _ in
            throw CommandTimedOut(tool: "env", seconds: 120)
        }
        let codexTimeout = CodexCLIEngine(runner: timeoutRunner, findPath: { Fixture.claudePath }, now: { Fixture.today })
        do {
            _ = try await codexTimeout.draft(for: thread, brief: nil, direction: "say yes", voice: .sample)
            Issue.record("Expected timeout error")
        } catch let err as MailError {
            #expect(err.localizedDescription.contains("codex"))
            #expect(!err.localizedDescription.contains("env took"))
        }
        #expect(timeoutRunner.invocations.count == 1, "timeout must never be retried")
    }

    @Test func briefValidatorAndDraftCleanupHandleThinkingChatterShorthandAndRecipientNames() throws {
        let thread = Fixture.thread(["Please check ticket [ENG-1234] and let me know."], subject: "Ticket [ENG-1234]")
        let payload = ThreadPayload(thread)

        // Thinking block containing braces + markdown fence + trailing chatter with braces + null task on FYI brief.
        let tricky = """
        <think>Let me analyze {me} and {thread}. Maybe this is FYI.</think>
        ```json
        {"kind":"fyi","ask":"Status update on ENG-1234","want":"Automated notice.","task":null,"label":"updates","importance":"normal"}
        ```
        Note: {no reply needed}
        """
        let validated = try #require(BriefValidator.validate(tricky, payload: payload, today: Fixture.today))
        #expect(validated.kind == .fyi)
        #expect(validated.task.title == "Status update on ENG-1234")

        // DraftCleanup strips closed & unclosed <think> blocks and allows shorthand tmrw -> tomorrow and verbatim [ENG-1234].
        let cleaned = DraftCleanup.clean("<think>checking tone</think>\nSure, I'll check [ENG-1234] tomorrow.")
        #expect(cleaned == "Sure, I'll check [ENG-1234] tomorrow.")
        #expect(DraftCleanup.problem(in: cleaned, sources: "Please check [ENG-1234]\ntmrw") == nil)
        #expect(DraftCleanup.problem(in: "Hi [Name], see you tomorrow.", sources: "tmrw") == .placeholder("[Name]"))
        #expect(DraftCleanup.clean("Here is your reply:\n```\nSounds good!\n```") == "Sounds good!")

        // Unclosed <think> block is also stripped cleanly.
        #expect(DraftCleanup.clean("Hi Priya, sounds good.<think>wait maybe") == "Hi Priya, sounds good.")

        // Compose with recipient named April does not reject "Hi April,".
        let sources = ["follow up on launch", "Quick check", "April"].joined(separator: "\n")
        #expect(DraftCleanup.problem(in: "Hi April,\n\nFollowing up on launch.\n\nCheers,\nAlex", sources: sources) == nil)
    }

    @Test func claudeEngineResetStatusCacheImmediatelyClearsSignedOutLockout() async throws {
        let clock = TestClock(Fixture.today)
        let fake = FakeClaude([FakeClaude.authExpired()], probe: FakeClaude.probe(loggedIn: true, expires: nil))
        let engine = Fixture.engine(fake, clock: clock)
        #expect(await engine.status() == .ready)
        await #expect(throws: MailError.self) {
            _ = try await engine.brief(for: Fixture.thread(["hello"]), account: Fixture.account, today: Fixture.today)
        }
        #expect(await engine.status() == .signedOut(fix: "claude auth login"))

        // Explicit Refresh / post-login cache reset immediately unlocks the engine instead of waiting 15 minutes.
        await engine.resetStatusCache()
        #expect(await engine.status() == .ready)
    }

    @Test func realEnvWrapperExecutesSuccessfullyOnPosix() async throws {
        #if !os(Windows)
        let scratch = try ScratchDirectory.make()
        defer { scratch.remove() }
        let args = ClaudeCommand.wrapped(
            claudePath: "/usr/bin/true",
            claudeArguments: [],
            workingDirectory: scratch.path
        )
        let result = try await ProcessRunner().run(ClaudeCommand.envPath, args, stdin: nil, environment: nil, timeout: 10)
        #expect(result.succeeded, "BSD/POSIX /usr/bin/env must execute wrapped command with exit 0; stderr=\(result.stderr)")
        #endif
    }
}
