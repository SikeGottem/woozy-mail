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

/// The command line. Email text never goes in here; it only ever reaches the CLI on stdin.
enum ClaudeCommand {
    /// `env -i -C <dir>` gives the CLI a clean, launchd-style environment and a neutral working directory,
    /// since `CommandRunning` has no working-directory parameter of its own.
    static let envPath = "/usr/bin/env"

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
}

/// A fresh empty folder for one call, removed afterwards. Only ever holds nothing; the CLI is told not to save a session.
struct ScratchDirectory {
    let path: String

    static func make() throws -> ScratchDirectory {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("woozy-mail-claude-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        } catch {
            throw ClaudeCallError.failed("Could not make a working folder for Claude: \(error.localizedDescription)")
        }
        return ScratchDirectory(path: url.path)
    }

    func remove() { try? FileManager.default.removeItem(atPath: path) }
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

        for line in result.stdout.split(whereSeparator: \.isNewline) {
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
        if let final, (final["is_error"] as? Bool) == true {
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
