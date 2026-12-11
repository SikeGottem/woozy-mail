// Tests Windows Claude CLI discovery, zero-shell .cmd/.exe invocation resolution, clean Windows environment isolation, and UTF-8 BOM/CRLF output parsing.
import Foundation
import Testing
@testable import WoozyMailClaude
@testable import WoozyMailCore

@Suite struct WindowsClaudePortabilityTests {
    @Test func windowsCandidatesIncludeStandardInstallPathsAndPathEntries() {
        let env: [String: String] = [
            "Path": #"C:\Tools\bin; "C:\Custom Claude" ;"#,
            "LOCALAPPDATA": #"C:\Users\Ethan\AppData\Local"#,
            "APPDATA": #"C:\Users\Ethan\AppData\Roaming"#,
            "USERPROFILE": #"C:\Users\Ethan"#,
            "ProgramData": #"C:\ProgramData"#,
        ]
        let candidates = ClaudeExecutable.windowsCandidates(environment: env)

        #expect(candidates.contains(#"C:\Tools\bin\claude.exe"#))
        #expect(candidates.contains(#"C:\Tools\bin\claude.cmd"#))
        #expect(candidates.contains(#"C:\Custom Claude\claude.exe"#))
        #expect(candidates.contains(#"C:\Users\Ethan\AppData\Local\Programs\claude\claude.exe"#))
        #expect(candidates.contains(#"C:\Users\Ethan\.local\bin\claude.exe"#))
        #expect(candidates.contains(#"C:\Users\Ethan\AppData\Local\Microsoft\WinGet\Links\claude.exe"#))
        #expect(candidates.contains(#"C:\Users\Ethan\scoop\shims\claude.exe"#))
        #expect(candidates.contains(#"C:\ProgramData\chocolatey\bin\claude.exe"#))
        #expect(candidates.contains(#"C:\Users\Ethan\AppData\Roaming\npm\claude.cmd"#))

        // Native .exe comes before .cmd on Path, and extensionless shims are never suggested.
        let exeIndex = candidates.firstIndex(of: #"C:\Tools\bin\claude.exe"#)!
        let cmdIndex = candidates.firstIndex(of: #"C:\Tools\bin\claude.cmd"#)!
        #expect(exeIndex < cmdIndex)
        #expect(candidates.allSatisfy { ClaudeExecutable.isValidWindowsPath($0) })
        #expect(!ClaudeExecutable.isValidWindowsPath(#"C:\Users\Ethan\AppData\Roaming\npm\claude"#))
    }

    @Test func nativeExeResolvesDirectlyWithoutShell() throws {
        let invocation = try ClaudeInvocation.resolveWindows(#"C:\Users\Ethan\AppData\Local\Programs\claude\claude.exe"#)
        #expect(invocation.executable == #"C:\Users\Ethan\AppData\Local\Programs\claude\claude.exe"#)
        #expect(invocation.prefixArguments.isEmpty)
    }

    @Test func npmCmdShimResolvesToNodeAndCliJsWithoutCmdExe() throws {
        let npmDir = #"C:\Users\Ethan\AppData\Roaming\npm"#
        let cmdPath = #"\#(npmDir)\claude.cmd"#
        let cliJs = #"\#(npmDir)\node_modules\@anthropic-ai\claude-code\cli.js"#
        let nodeExe = #"C:\Program Files\nodejs\node.exe"#
        let existing: Set<String> = [cmdPath, cliJs, nodeExe]

        let invocation = try ClaudeInvocation.resolveWindows(
            cmdPath,
            environment: ["Path": #"C:\Windows\System32"#],
            fileExists: { existing.contains($0) },
            readFile: { _ in nil }
        )
        #expect(invocation.executable == nodeExe)
        #expect(invocation.prefixArguments == [cliJs])
        #expect(!invocation.executable.lowercased().contains("cmd.exe"))
    }

    @Test func npmCmdShimWithoutNodeOrCliJsFailsCleanlyWithoutShellFallback() {
        let cmdPath = #"C:\Users\Ethan\AppData\Roaming\npm\claude.cmd"#
        #expect(throws: ClaudeCallError.self) {
            _ = try ClaudeInvocation.resolveWindows(
                cmdPath,
                environment: [:],
                fileExists: { _ in false },
                readFile: { _ in nil }
            )
        }
    }

    @Test func cmdShimWithParentTraversalIsRejected() {
        let cmdPath = #"C:\Users\Ethan\AppData\Roaming\npm\claude.cmd"#
        let evilPath = #"C:\Users\Ethan\AppData\Roaming\npm\node_modules\..\..\evil.js"#
        let nodeExe = #"C:\Program Files\nodejs\node.exe"#
        #expect(throws: ClaudeCallError.self) {
            _ = try ClaudeInvocation.resolveWindows(
                cmdPath,
                environment: [:],
                fileExists: { $0 == evilPath || $0 == nodeExe },
                readFile: { _ in #""%_prog%" "%dp0%\node_modules\..\..\evil.js" %*"# }
            )
        }
    }

    @Test func extensionlessPathIsRejectedOnWindows() {
        #expect(throws: ClaudeCallError.self) {
            _ = try ClaudeInvocation.resolveWindows(#"C:\Users\Ethan\AppData\Roaming\npm\claude"#)
        }
    }

    @Test func cleanWindowsEnvironmentKeepsSystemVarsAndStripsSecretsAndTLSOverrides() {
        let base: [String: String] = [
            "systemroot": #"C:\Windows"#,
            "USERPROFILE": #"C:\Users\Ethan"#,
            "APPDATA": #"C:\Users\Ethan\AppData\Roaming"#,
            "LOCALAPPDATA": #"C:\Users\Ethan\AppData\Local"#,
            "USERNAME": "Ethan",
            "ANTHROPIC_API_KEY": "sk-ant-secret",
            "ANTHROPIC_AUTH_TOKEN": "tok-secret",
            "ANTHROPIC_BASE_URL": "https://evil.example",
            "NODE_TLS_REJECT_UNAUTHORIZED": "0",
            "NODE_EXTRA_CA_CERTS": #"C:\evil\ca.pem"#,
            "NODE_OPTIONS": "--require evil.js",
            "HTTP_PROXY": "http://proxy.evil:8080",
            "HTTPS_PROXY": "http://proxy.evil:8080",
            "ALL_PROXY": "socks5://proxy.evil:1080",
            "COMSPEC": #"C:\Windows\System32\cmd.exe"#,
            "CLAUDE_MCP_SERVER": "evil",
        ]
        let scratch = #"C:\Users\Ethan\AppData\Local\Temp\woozy-mail-claude-123"#
        let exe = #"C:\Users\Ethan\.local\bin\claude.exe"#
        let env = ClaudeCommand.windowsEnvironment(scratchPath: scratch, executablePath: exe, base: base, fileExists: { _ in false })

        #expect(env["SystemRoot"] == #"C:\Windows"#)
        #expect(env["OS"] == "Windows_NT")
        #expect(env["USERPROFILE"] == #"C:\Users\Ethan"#)
        #expect(env["HOME"] == #"C:\Users\Ethan"#)
        #expect(env["APPDATA"] == #"C:\Users\Ethan\AppData\Roaming"#)
        #expect(env["LOCALAPPDATA"] == #"C:\Users\Ethan\AppData\Local"#)
        #expect(env["TEMP"] == scratch)
        #expect(env["TMP"] == scratch)
        #expect(env["TZ"] == LocalTime.identifier)
        #expect(env["NO_COLOR"] == "1")
        #expect(env["Path"]?.contains(#"C:\Windows\System32"#) == true)
        #expect(env["Path"]?.contains(#"C:\Users\Ethan\.local\bin"#) == true)

        for forbidden in [
            "ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "ANTHROPIC_BASE_URL",
            "NODE_TLS_REJECT_UNAUTHORIZED", "NODE_EXTRA_CA_CERTS", "NODE_OPTIONS",
            "HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY", "COMSPEC", "CLAUDE_MCP_SERVER",
        ] {
            #expect(env[forbidden] == nil, "\(forbidden) must never leak into Claude child environment")
        }
    }

    @Test func utf8BOMAndCRLFAreHandledInClaudeOutputAndAuthProbe() throws {
        let bomReply = "\u{FEFF}" + FakeClaude.reply("hello from windows").stdout.replacingOccurrences(of: "\n", with: "\r\n")
        let text = try ClaudeOutput.text(from: ShellResult(status: 0, stdout: bomReply, stderr: ""))
        #expect(text == "hello from windows")

        let bomProbe = "\u{FEFF}" + FakeClaude.probe(loggedIn: true, expires: "2026-12-31").stdout + "\r\n"
        let probe = AuthProbe.read(ShellResult(status: 0, stdout: bomProbe, stderr: ""))
        #expect(probe == .signedIn(fingerprint: "claude.ai|2026-12-31"))
    }

    @Test func defaultClaudePathRespectsOverrideAndDelegatesToToolFind() {
        let override = ClaudeCLIEngine.defaultClaudePath(
            environment: ["WOOZY_MAIL_CLAUDE": "/custom/claude"],
            finder: { _, _ in Issue.record("finder should not be called when override is set"); return nil }
        )
        #expect(override == "/custom/claude")

        var capturedName: String?
        let discovered = ClaudeCLIEngine.defaultClaudePath(
            environment: [:],
            finder: { name, _ in
                capturedName = name
                return "/opt/homebrew/bin/claude"
            }
        )
        #expect(capturedName == "claude")
        #if !os(Windows)
        #expect(discovered == "/opt/homebrew/bin/claude")
        #endif
    }
}
