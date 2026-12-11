// Builds the tool-less, isolated claude CLI command and reads its stream-json output, refusing any run that shows a tool, MCP server or hook.
import Foundation
import WoozyMailCore

/// Why one CLI call gave no usable text.
enum ClaudeCallError: Error, Equatable {
    /// The login is missing or expired. Carries the CLI's own words.
    case signedOut(String)
    /// The account has Claude subscription access switched off. Logging in again would not fix it.
    case disabled(String)
    /// The CLI showed a tool, an MCP server or a hook, so its output was thrown away.
    case toolViolation(String)
    /// The CLI exceeded its timeout. Not retried.
    case timedOut(String)
    /// Anything else: a crash, an API error, no result.
    case failed(String)

    var message: String {
        switch self {
        case .signedOut: return "Claude is signed out. Run claude auth login."
        case .disabled: return "Claude access is switched off for this account."
        case .toolViolation(let why): return "Claude's answer was thrown away: \(why)."
        case .timedOut(let why), .failed(let why): return why
        }
    }
}

/// Cross-platform JSON boolean helper avoiding the Windows `swift-corelibs-foundation` trap where `NSNumber(value: 0/1)` bridges as `Bool`.
enum JSONValues {
    static func bool(_ value: Any?) -> Bool? {
        guard let value else { return nil }
        #if canImport(ObjectiveC)
        if let number = value as? NSNumber {
            guard CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
            return number.boolValue
        }
        return nil
        #else
        if type(of: value) == Bool.self, let flag = value as? Bool {
            return flag
        }
        if let number = value as? NSNumber {
            let typeCode = String(cString: number.objCType)
            if typeCode == "B" || typeCode == "c" {
                return number.boolValue
            }
        }
        return nil
        #endif
    }
}

/// Case-insensitive environment lookup helper (Windows environment keys such as `Path` vary in casing).
enum WindowsEnvironmentLookup {
    static func value(for key: String, in environment: [String: String]) -> String? {
        if let exact = environment[key], !exact.isEmpty { return exact }
        for (existingKey, value) in environment where existingKey.caseInsensitiveCompare(key) == .orderedSame {
            if !value.isEmpty { return value }
        }
        return nil
    }
}

/// Windows executable discovery for subscription CLIs (`claude`, `codex`, `gemini`): prefers native `.exe` installs
/// and resolves `.cmd` shims safely without a shell.
enum ClaudeExecutable {
    /// Ordered candidate paths for `Tool.find("claude", extra: ...)` on Windows.
    static func windowsCandidates(environment: [String: String] = ProcessInfo.processInfo.environment) -> [String] {
        windowsCandidates(for: "claude", environment: environment)
    }

    /// Ordered candidate paths for `Tool.find(toolName, extra: ...)` on Windows.
    /// Prefers native `<tool>.exe` on `Path` and well-known install directories over npm's `<tool>.cmd`,
    /// and never includes extensionless POSIX shims (which fail `CreateProcessW` with `ERROR_BAD_EXE_FORMAT`).
    static func windowsCandidates(
        for toolName: String,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> [String] {
        let stem = toolName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !stem.isEmpty else { return [] }
        let exeName = "\(stem).exe"
        let cmdName = "\(stem).cmd"
        var candidates: [String] = []
        var seen = Set<String>()

        func append(_ path: String) {
            let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            let key = trimmed.lowercased()
            if seen.insert(key).inserted {
                candidates.append(trimmed)
            }
        }

        func join(_ dir: String, _ relative: String) -> String {
            let cleaned = dir.trimmingCharacters(in: CharacterSet(charactersIn: "\" \t\r\n"))
            guard !cleaned.isEmpty else { return "" }
            if cleaned.hasSuffix("\\") || cleaned.hasSuffix("/") {
                return cleaned + relative
            }
            let sep = cleaned.contains("\\") ? "\\" : (cleaned.contains("/") ? "/" : "\\")
            return cleaned + sep + relative
        }

        if let pathVar = WindowsEnvironmentLookup.value(for: "Path", in: environment) {
            for rawDir in pathVar.split(separator: ";") {
                let dir = String(rawDir).trimmingCharacters(in: CharacterSet(charactersIn: "\" \t\r\n"))
                guard !dir.isEmpty else { continue }
                append(join(dir, exeName))
                append(join(dir, cmdName))
            }
        }

        if let localAppData = WindowsEnvironmentLookup.value(for: "LOCALAPPDATA", in: environment) {
            append(join(localAppData, #"Programs\\#(stem)\\#(exeName)"#))
            append(join(localAppData, #"Microsoft\WinGet\Links\\#(exeName)"#))
        }
        if let userProfile = WindowsEnvironmentLookup.value(for: "USERPROFILE", in: environment) {
            append(join(userProfile, #".local\bin\\#(exeName)"#))
            append(join(userProfile, #"scoop\shims\\#(exeName)"#))
        }
        let programData = WindowsEnvironmentLookup.value(for: "ProgramData", in: environment) ?? #"C:\ProgramData"#
        append(join(programData, #"chocolatey\bin\\#(exeName)"#))
        if let appData = WindowsEnvironmentLookup.value(for: "APPDATA", in: environment) {
            append(join(appData, #"npm\\#(exeName)"#))
            append(join(appData, #"npm\\#(cmdName)"#))
        }
        return candidates
    }

    /// True when `path` is a Windows-launchable `.exe` or `.cmd` file (never an extensionless POSIX shim).
    static func isValidWindowsPath(_ path: String) -> Bool {
        let lower = path.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lower.hasSuffix(".exe") || lower.hasSuffix(".cmd")
    }
}

/// Native executable + prefix arguments for launching subscription CLIs on Windows directly via argument array (zero shell strings).
struct ClaudeInvocation: Equatable, Sendable {
    let executable: String
    let prefixArguments: [String]

    private static let cmdCliJsPattern = try! NSRegularExpression(
        pattern: #"(?:%~?dp0[\\/]|%dp0%[\\/])(node_modules[\\/][^"'\r\n]+?\.(?:c|m)?js)"#,
        options: [.caseInsensitive]
    )

    /// Resolves a Windows `claude.exe` directly or an npm `claude.cmd` shim into `node.exe` + `[cli.js]`.
    /// Never falls back to `cmd.exe /c` or any shell interpreter.
    static func resolveWindows(
        _ rawPath: String,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
        readFile: (String) -> String? = { try? String(contentsOfFile: $0, encoding: .utf8) }
    ) throws -> ClaudeInvocation {
        try resolveWindows(
            rawPath,
            toolDisplayName: "Claude",
            defaultScriptPaths: [["node_modules", "@anthropic-ai", "claude-code", "cli.js"]],
            environment: environment,
            fileExists: fileExists,
            readFile: readFile
        )
    }

    /// Resolves a Windows `.exe` directly or an npm `.cmd` shim into a sibling `.exe` or `node.exe` + `[script.js/.cjs/.mjs]`.
    /// Never falls back to `cmd.exe /c` or any shell interpreter.
    static func resolveWindows(
        _ rawPath: String,
        toolDisplayName: String,
        defaultScriptPaths: [[String]],
        environment: [String: String] = ProcessInfo.processInfo.environment,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
        readFile: (String) -> String? = { try? String(contentsOfFile: $0, encoding: .utf8) }
    ) throws -> ClaudeInvocation {
        let path = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = path.lowercased()
        if lower.hasSuffix(".exe") {
            return ClaudeInvocation(executable: path, prefixArguments: [])
        }
        guard lower.hasSuffix(".cmd") else {
            throw ClaudeCallError.failed("\(toolDisplayName) path on Windows must point to an .exe or .cmd file.")
        }

        // Prefer a native sibling .exe if present alongside the .cmd wrapper.
        let siblingExe = String(path.dropLast(4)) + ".exe"
        if fileExists(siblingExe) {
            return ClaudeInvocation(executable: siblingExe, prefixArguments: [])
        }

        let (dir, sep) = splitParent(of: path)
        guard !dir.isEmpty else {
            throw ClaudeCallError.failed("\(toolDisplayName) was installed as a .cmd shim without Node. Install the native Windows .exe or Node.js.")
        }

        var cliCandidates: [String] = defaultScriptPaths.map { join(dir, $0, sep: sep) }
        if let shimText = readFile(path) {
            let range = NSRange(shimText.startIndex..., in: shimText)
            for match in cmdCliJsPattern.matches(in: shimText, range: range) {
                guard match.numberOfRanges > 1,
                      let relRange = Range(match.range(at: 1), in: shimText) else { continue }
                let rel = String(shimText[relRange])
                let parts = rel.split(whereSeparator: { $0 == "\\" || $0 == "/" }).map(String.init)
                guard !parts.isEmpty, !parts.contains(".."), !parts.contains(".") else { continue }
                let candidate = join(dir, parts, sep: sep)
                if !cliCandidates.contains(candidate) { cliCandidates.append(candidate) }
            }
        }

        guard let cliJs = cliCandidates.first(where: fileExists),
              let nodeExe = findWindowsNode(near: dir, sep: sep, environment: environment, fileExists: fileExists) else {
            throw ClaudeCallError.failed("\(toolDisplayName) was installed as a .cmd shim without Node. Install the native Windows .exe or Node.js.")
        }
        return ClaudeInvocation(executable: nodeExe, prefixArguments: [cliJs])
    }

    private static func findWindowsNode(
        near dir: String,
        sep: String,
        environment: [String: String],
        fileExists: (String) -> Bool
    ) -> String? {
        var candidates: [String] = [join(dir, ["node.exe"], sep: sep)]
        if let pathVar = WindowsEnvironmentLookup.value(for: "Path", in: environment) {
            for rawDir in pathVar.split(separator: ";") {
                let entry = String(rawDir).trimmingCharacters(in: CharacterSet(charactersIn: "\" \t\r\n"))
                guard !entry.isEmpty else { continue }
                let entrySep = entry.contains("\\") ? "\\" : (entry.contains("/") ? "/" : sep)
                candidates.append(join(entry, ["node.exe"], sep: entrySep))
            }
        }
        candidates.append(#"C:\Program Files\nodejs\node.exe"#)
        candidates.append(#"C:\Program Files (x86)\nodejs\node.exe"#)
        if let localAppData = WindowsEnvironmentLookup.value(for: "LOCALAPPDATA", in: environment) {
            let localSep = localAppData.contains("\\") ? "\\" : (localAppData.contains("/") ? "/" : sep)
            candidates.append(join(localAppData, ["Programs", "nodejs", "node.exe"], sep: localSep))
        }
        return candidates.first(where: fileExists)
    }

    static func splitParent(of path: String) -> (dir: String, sep: String) {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let idx = trimmed.lastIndex(where: { $0 == "\\" || $0 == "/" }) else {
            return ("", "\\")
        }
        let sep = String(trimmed[idx])
        let parent = String(trimmed[..<idx])
        return (parent, sep)
    }

    private static func join(_ dir: String, _ parts: [String], sep: String) -> String {
        let base = dir.hasSuffix("\\") || dir.hasSuffix("/") ? String(dir.dropLast()) : dir
        return ([base] + parts).joined(separator: sep)
    }
}

/// The command line. Email text never goes in here; it only ever reaches the CLI on stdin.
enum ClaudeCommand {
    #if !os(Windows)
    /// `env -i -C <dir>` gives the CLI a clean, launchd-style environment and a neutral working directory,
    /// since `CommandRunning` has no working-directory parameter of its own.
    static let envPath = "/usr/bin/env"
    #endif

    /// The flags from woozy-todo's `triage/model_step.py`. `--json-schema` is left out on purpose: the CLI implements it
    /// with a StructuredOutput tool, so using it would give the call one tool. `--safe-mode` keeps the user's CLAUDE.md,
    /// hooks, plugins and MCP servers away from the mail.
    static func cliFlags(model: String, systemPrompt: String) -> [String] {
        [
            "--print", "--model", model,
            "--tools", "", "--strict-mcp-config", "--safe-mode", "--disable-slash-commands",
            "--no-session-persistence", "--output-format", "stream-json", "--verbose",
            "--system-prompt", systemPrompt,
        ]
    }

    #if !os(Windows)
    /// The only variables the CLI sees, the same set model_step.py passes.
    static func childEnvironment(_ base: [String: String] = ProcessInfo.processInfo.environment) -> [String] {
        var pairs = ["PATH=/usr/bin:/bin:/usr/sbin:/sbin", "LANG=en_AU.UTF-8", "TZ=\(LocalTime.identifier)"]
        let home = base["HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory()
        pairs.append("HOME=\(home)")
        for key in ["USER", "LOGNAME", "TMPDIR"] {
            if let value = base[key], !value.isEmpty { pairs.append("\(key)=\(value)") }
        }
        return pairs
    }

    /// Arguments for `/usr/bin/env`: clean environment, neutral directory, then the claude binary and its own arguments.
    static func wrapped(claudePath: String, claudeArguments: [String], workingDirectory: String) -> [String] {
        ["-i", "-C", workingDirectory] + childEnvironment() + [claudePath] + claudeArguments
    }
    #endif

    /// Clean allow-listed Windows environment for subscription CLIs: preserves WinSock/Schannel/DPAPI/user-profile variables while
    /// stripping secrets (`ANTHROPIC_API_KEY`, `ANTHROPIC_AUTH_TOKEN`, `OPENAI_API_KEY`), TLS overrides (`NODE_TLS_REJECT_UNAUTHORIZED`),
    /// proxy overrides, `NODE_OPTIONS`, `COMSPEC`, and `CLAUDE_MCP_*`. Optional `extraAllowedKeys` forwards explicitly approved keys (e.g. `GOOGLE_CLOUD_PROJECT` for Gemini CLI).
    static func windowsEnvironment(
        scratchPath: String,
        executablePath: String,
        base: [String: String] = ProcessInfo.processInfo.environment,
        extraAllowedKeys: [String] = [],
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> [String: String] {
        let systemRoot = WindowsEnvironmentLookup.value(for: "SystemRoot", in: base) ?? #"C:\Windows"#
        let systemDrive = WindowsEnvironmentLookup.value(for: "SystemDrive", in: base) ?? "C:"
        let windir = WindowsEnvironmentLookup.value(for: "WINDIR", in: base) ?? systemRoot
        let userProfile = WindowsEnvironmentLookup.value(for: "USERPROFILE", in: base)
            ?? PlatformPaths.homeDirectory(environment: base)

        var env: [String: String] = [
            "SystemRoot": systemRoot,
            "SystemDrive": systemDrive,
            "WINDIR": windir,
            "OS": "Windows_NT",
            "USERPROFILE": userProfile,
            "HOME": userProfile,
            "TEMP": scratchPath,
            "TMP": scratchPath,
            "TZ": LocalTime.identifier,
            "LANG": "en_AU.UTF-8",
            "LC_ALL": "en_AU.UTF-8",
            "NO_COLOR": "1",
            "FORCE_COLOR": "0",
        ]

        for key in ["PROCESSOR_ARCHITECTURE", "ProgramData", "ALLUSERSPROFILE", "HOMEDRIVE", "HOMEPATH", "APPDATA", "LOCALAPPDATA", "USERNAME"] {
            if let value = WindowsEnvironmentLookup.value(for: key, in: base) {
                env[key] = value
            }
        }

        for key in extraAllowedKeys {
            if let value = WindowsEnvironmentLookup.value(for: key, in: base) {
                env[key] = value
            }
        }

        if let gitBash = WindowsEnvironmentLookup.value(for: "CLAUDE_CODE_GIT_BASH_PATH", in: base),
           gitBash.lowercased().hasSuffix("bash.exe"),
           fileExists(gitBash) {
            env["CLAUDE_CODE_GIT_BASH_PATH"] = gitBash
        }

        var pathEntries = [
            "\(systemRoot)\\System32",
            systemRoot,
            "\(systemRoot)\\System32\\Wbem",
        ]
        let execDir = ClaudeInvocation.splitParent(of: executablePath).dir
        if !execDir.isEmpty && !pathEntries.contains(where: { $0.caseInsensitiveCompare(execDir) == .orderedSame }) {
            pathEntries.append(execDir)
        }
        env["Path"] = pathEntries.joined(separator: ";")
        return env
    }
}

/// A fresh empty folder for one call, removed afterwards. Only ever holds nothing; the CLI is told not to save a session.
struct ScratchDirectory {
    let url: URL
    let path: String

    static func make() throws -> ScratchDirectory {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("woozy-mail-claude-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        } catch {
            throw ClaudeCallError.failed("Could not make a working folder for Claude: \(error.localizedDescription)")
        }
        return ScratchDirectory(url: url, path: url.nativeFilePath)
    }

    func remove() { try? FileManager.default.removeItem(at: url) }
}

enum ClaudeOutput {
    // The real CLI, logged out, says: "Failed to authenticate: OAuth session expired and could not be refreshed".
    // Same pattern as woozy-todo's triage/intake_status.py. Only ever applied to error output, never to a good answer,
    // so an email that mentions OAuth cannot flip the status.
    static let loginError = try! NSRegularExpression(
        pattern: #"failed to authenticate|not logged in|please run /login|authentication_error|authentication_failed|oauth|invalid api key|\b401\b"#,
        options: [.caseInsensitive])
    static let disabledError = try! NSRegularExpression(
        pattern: #"has disabled claude subscription access|ask your admin to enable"#, options: [.caseInsensitive])

    static func matches(_ regex: NSRegularExpression, _ text: String) -> Bool {
        regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    /// Sorts error output into signed out, switched off, or a plain failure.
    static func classify(_ text: String, fallback: String) -> ClaudeCallError {
        if matches(disabledError, text) { return .disabled(short(text)) }
        if matches(loginError, text) { return .signedOut(short(text)) }
        let detail = short(text)
        return .failed(detail.isEmpty ? fallback : "\(fallback): \(detail)")
    }

    static func short(_ text: String) -> String {
        let flat = text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return flat.count > 200 ? String(flat.prefix(200)) + "…" : flat
    }

    /// Why an event breaks the no-tools guarantee, or nil when it is clean. Port of model_step.py's `tool_violation`.
    static func violation(_ event: [String: Any]) -> String? {
        let type = event["type"] as? String
        if type == "system" {
            let subtype = event["subtype"] as? String ?? ""
            if subtype == "init" {
                guard let tools = event["tools"] as? [Any], tools.isEmpty else {
                    return "the CLI reports tools \(String(describing: event["tools"] ?? "none listed"))"
                }
                guard let servers = event["mcp_servers"] as? [Any], servers.isEmpty else {
                    return "the CLI reports MCP servers \(String(describing: event["mcp_servers"] ?? "none listed"))"
                }
            } else if subtype.hasPrefix("hook") {
                return "the CLI ran a hook \(event["hook_name"] as? String ?? "")"
            }
        }
        if type == "assistant",
           let message = event["message"] as? [String: Any],
           let content = message["content"] as? [Any] {
            for case let block as [String: Any] in content {
                if let blockType = block["type"] as? String, blockType.contains("tool_use") {
                    return "the model tried to use a tool \(block["name"] as? String ?? "")"
                }
            }
        }
        return nil
    }

    /// The model's text from one finished run. Throws when the run is unsafe, signed out or failed.
    static func text(from result: ShellResult) throws -> String {
        var sawInit = false
        var final: [String: Any]?
        var assistantErrors: [String] = []
        var noise: [String] = []

        let stdout = result.stdout.hasPrefix("\u{FEFF}") ? String(result.stdout.dropFirst()) : result.stdout
        for line in stdout.split(whereSeparator: \.isNewline) {
            guard let data = line.data(using: .utf8),
                  let event = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if !trimmed.isEmpty { noise.append(trimmed) }
                continue
            }
            if let why = violation(event) { throw ClaudeCallError.toolViolation(why) }
            switch event["type"] as? String {
            case "system" where event["subtype"] as? String == "init":
                sawInit = true
            case "assistant":
                if let error = event["error"] as? String { assistantErrors.append(error) }
                if event["error"] != nil, let message = event["message"] as? [String: Any],
                   let content = message["content"] as? [Any] {
                    for case let block as [String: Any] in content {
                        if let text = block["text"] as? String { assistantErrors.append(text) }
                    }
                }
            case "result":
                final = event
            default:
                break
            }
        }

        let errorText = { (extra: String) in
            ([extra] + assistantErrors + noise + [result.stderr]).filter { !$0.isEmpty }.joined(separator: " ")
        }
        if let final, JSONValues.bool(final["is_error"]) == true {
            throw classify(errorText(final["result"] as? String ?? ""), fallback: "Claude returned an error")
        }
        guard sawInit else {
            throw classify(errorText(""), fallback: "Claude gave no start event, so it could not be shown to have no tools")
        }
        guard let final else {
            throw classify(errorText(""), fallback: "Claude exited \(result.status) with no answer")
        }
        return final["result"] as? String ?? ""
    }
}
