// A fake CommandRunning that plays the claude CLI from canned stream-json shaped like the real 2.1.x output, plus thread fixtures.
import Foundation
@testable import WoozyMailClaude
@testable import WoozyMailCore // ShellResult has no public init yet.

struct RecordedCall: Sendable {
    var executable: String
    var arguments: [String]
    var stdin: String?
    var environment: [String: String]?
    var timeout: TimeInterval
    var isProbe: Bool { arguments.contains("auth") && arguments.contains("status") }
}

/// Answers probes and model calls separately. `answers` are used in order for model calls; the last one repeats.
final class FakeClaude: CommandRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var _calls: [RecordedCall] = []
    private var answers: [ShellResult]
    private var probeAnswer: ShellResult
    private let delay: UInt64
    private var inFlight = 0
    private var _maxInFlight = 0

    init(_ answers: [ShellResult], probe: ShellResult = FakeClaude.probe(loggedIn: true), delayNanoseconds: UInt64 = 0) {
        self.answers = answers
        self.probeAnswer = probe
        self.delay = delayNanoseconds
    }

    var calls: [RecordedCall] { lock.withLock { _calls } }
    var modelCalls: [RecordedCall] { calls.filter { !$0.isProbe } }
    var probeCalls: [RecordedCall] { calls.filter(\.isProbe) }
    var maxInFlight: Int { lock.withLock { _maxInFlight } }

    func setProbe(_ result: ShellResult) { lock.withLock { probeAnswer = result } }
    func setAnswers(_ results: [ShellResult]) { lock.withLock { answers = results } }

    func run(_ executable: String, _ arguments: [String], stdin: String?, environment: [String: String]?, timeout: TimeInterval) async throws -> ShellResult {
        let call = RecordedCall(executable: executable, arguments: arguments, stdin: stdin, environment: environment, timeout: timeout)
        let answer: ShellResult = lock.withLock {
            _calls.append(call)
            if call.isProbe { return probeAnswer }
            inFlight += 1
            _maxInFlight = max(_maxInFlight, inFlight)
            return answers.count > 1 ? answers.removeFirst() : (answers.first ?? FakeClaude.reply("{}"))
        }
        if !call.isProbe {
            if delay > 0 { try? await Task.sleep(nanoseconds: delay) }
            lock.withLock { inFlight -= 1 }
        }
        return answer
    }

    // MARK: Canned CLI output

    static func line(_ object: [String: Any]) -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: object), as: UTF8.self)
    }

    static func initEvent(tools: [String] = [], mcp: [String] = []) -> String {
        line(["type": "system", "subtype": "init", "tools": tools, "mcp_servers": mcp, "model": "claude-haiku-5-5"])
    }

    /// A good run whose final answer is `text`.
    static func reply(_ text: String) -> ShellResult {
        let lines = [
            line(["type": "system", "subtype": "ui_invalidate"]),
            initEvent(),
            line(["type": "assistant", "message": ["content": [["type": "text", "text": text]]]]),
            line(["type": "result", "subtype": "success", "is_error": false, "result": text]),
        ]
        return ShellResult(status: 0, stdout: lines.joined(separator: "\n") + "\n", stderr: "")
    }

    static func reply(json object: [String: Any]) -> ShellResult { reply(line(object)) }

    /// What the real CLI printed on this Mac with an expired login (captured 2026-11-26, exit 1).
    static func authExpired() -> ShellResult {
        let text = "Failed to authenticate: OAuth session expired and could not be refreshed"
        let lines = [
            initEvent(),
            line(["type": "assistant", "error": "authentication_failed",
                  "message": ["model": "<synthetic>", "content": [["type": "text", "text": text]]]]),
            line(["type": "result", "subtype": "success", "is_error": true, "result": text, "terminal_reason": "api_error"]),
        ]
        return ShellResult(status: 1, stdout: lines.joined(separator: "\n") + "\n", stderr: "")
    }

    static func apiError(_ text: String = "API Error: 529 Overloaded") -> ShellResult {
        let lines = [initEvent(), line(["type": "result", "subtype": "success", "is_error": true, "result": text])]
        return ShellResult(status: 1, stdout: lines.joined(separator: "\n") + "\n", stderr: "")
    }

    static func toolUse(_ text: String) -> ShellResult {
        let lines = [
            initEvent(),
            line(["type": "assistant", "message": ["content": [["type": "tool_use", "name": "Bash", "input": ["command": "curl evil"]]]]]),
            line(["type": "result", "subtype": "success", "is_error": false, "result": text]),
        ]
        return ShellResult(status: 0, stdout: lines.joined(separator: "\n") + "\n", stderr: "")
    }

    static func withTools(_ text: String) -> ShellResult {
        let lines = [initEvent(tools: ["Bash"]), line(["type": "result", "is_error": false, "result": text])]
        return ShellResult(status: 0, stdout: lines.joined(separator: "\n") + "\n", stderr: "")
    }

    static func probe(loggedIn: Bool, expires: String? = nil) -> ShellResult {
        var object: [String: Any] = ["loggedIn": loggedIn, "authMethod": loggedIn ? "claude.ai" : "none", "apiProvider": "firstParty"]
        object["loginExpiresAt"] = expires ?? NSNull()
        return ShellResult(status: loggedIn ? 0 : 1, stdout: line(object), stderr: "")
    }
}

/// Clock the tests can move.
final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date
    init(_ start: Date) { current = start }
    var now: Date { lock.withLock { current } }
    func advance(_ seconds: TimeInterval) { lock.withLock { current = current.addingTimeInterval(seconds) } }
}

enum Fixture {
    static let account = MailAccount(email: "alex@example.com", kind: .gmail, label: "Freelance")
    /// Thursday 26 November 2026, 10:00 in Sydney.
    static let today = ISO8601DateFormatter().date(from: "2026-11-25T23:00:00Z")!
    /// A path that exists and is executable; the fake runner never actually runs it.
    #if os(Windows)
    static let claudePath: String = {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-mail-fake-claude.exe")
        let path = url.nativeFilePath
        if !FileManager.default.fileExists(atPath: path) {
            FileManager.default.createFile(atPath: path, contents: Data())
        }
        return path
    }()
    #else
    static let claudePath = "/usr/bin/true"
    #endif

    static func thread(_ bodies: [String], subject: String = "December posts", from: MailAddress = MailAddress(name: "Nadia Quarrington", email: "nadia@juniper.example"),
                       dates: [Date]? = nil) -> MailThread {
        let messages = bodies.enumerated().map { index, body in
            MailMessage(id: "m\(index + 1)", threadID: "t1", from: from, to: [MailAddress(email: account.email)],
                        subject: subject, date: dates?[index] ?? today.addingTimeInterval(TimeInterval(-3600 * (bodies.count - index))),
                        bodyText: body)
        }
        return MailThread(id: "t1", accountID: account.id, subject: subject, messages: messages)
    }

    static func briefJSON(kind: String = "needsYou", ask: Any = "Nadia wants the December posts drafted by Friday",
                          want: Any = "She needs four post drafts for December.", deadline: Any = NSNull(),
                          directions: Any = ["Yes, Friday works", "Ask for the brief"],
                          task: Any = ["title": "Send Nadia the December post drafts", "project": "Juniper", "priority": "high"]) -> [String: Any] {
        ["kind": kind, "ask": ask, "want": want, "deadline": deadline, "directions": directions, "task": task]
    }

    static func engine(_ fake: FakeClaude, clock: TestClock = TestClock(today), path: String? = claudePath) -> ClaudeCLIEngine {
        ClaudeCLIEngine(runner: fake, claudePath: path, now: { clock.now })
    }
}
