// A check that the shared core runs on this machine (written for Windows, where the Mac app cannot run): process launch, pipes and timeouts, the Gmail provider against a stand-in gog, the SQLite cache, and optionally a real gog binary's version. Copied as gog(.exe), it becomes that stand-in.
import Foundation
import WoozyMailCore
import WoozyMailGmail
import WoozyMailService

// MARK: - The stand-in gog

/// Made-up mail in the shape gog prints, so the provider can be run with no Google account and nothing private.
enum StandIn {
    static func b64(_ text: String) -> String {
        Data(text.utf8).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    static func json(_ object: Any) -> String {
        String(decoding: (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data(), as: UTF8.self)
    }

    static func message(id: String, thread: String, from: String, subject: String, ms: Int, text: String) -> [String: Any] {
        let headers: [[String: String]] = [
            ["name": "From", "value": from], ["name": "To", "value": "alex@example.test"], ["name": "Subject", "value": subject],
            ["name": "Date", "value": "Thu, 26 Nov 2026 10:00:00 +1100"], ["name": "Message-Id", "value": "<\(id)@example.test>"],
        ]
        return ["id": id, "threadId": thread, "labelIds": ["INBOX", "UNREAD"], "snippet": String(text.prefix(60)), "internalDate": String(ms),
                "payload": ["headers": headers, "mimeType": "text/plain", "body": ["size": text.utf8.count, "data": b64(text)]]]
    }

    static let threads: [String: [String: Any]] = [
        "t1": message(id: "m1", thread: "t1", from: "Nadia <nadia@juniper.example>", subject: "December posts", ms: 1_795_000_000_000,
                      text: "Hi Alex,\n\nCould I get the drafts by Friday?\n\nThanks,\nNadia"),
        "t2": message(id: "m2", thread: "t2", from: "Maren <maren@fernhill.example>", subject: "Signage proof v2", ms: 1_794_990_000_000,
                      text: "Hi Alex,\n\nThe printer sent back the proof. Good to approve?\n\nMaren"),
    ]

    /// Answers like gog for the two calls an inbox sync makes, plus three for checking the process runner.
    static func answer(_ arguments: [String]) -> Int32 {
        let words = arguments.filter { !$0.hasPrefix("--") }
        if words.starts(with: ["gmail", "search"]) {
            print(json(["threads": threads.keys.sorted().map { ["id": $0, "date": "2026-11-26 10:00", "messageCount": 1, "labels": ["INBOX", "UNREAD"]] as [String: Any] }]))
            return 0
        }
        if words.starts(with: ["gmail", "thread", "get"]), let id = words.dropFirst(3).first, let message = threads[id] {
            print(json(["thread": ["id": id, "historyId": "1", "messages": [message]], "downloaded": NSNull()]))
            return 0
        }
        if words == ["echo-stdin"] {
            let input = FileHandle.standardInput.readDataToEndOfFile()
            FileHandle.standardOutput.write(input)
            return 0
        }
        if words == ["sleep"] {
            Thread.sleep(forTimeInterval: 30)
            return 0
        }
        if words == ["fail"] {
            FileHandle.standardError.write(Data("Error 404: not found\n".utf8))
            return 3
        }
        FileHandle.standardError.write(Data("stand-in gog does not know: \(arguments.joined(separator: " "))\n".utf8))
        return 2
    }
}

let me = URL(fileURLWithPath: CommandLine.arguments[0]).deletingPathExtension().lastPathComponent.lowercased()
if me == "gog" { exit(StandIn.answer(Array(CommandLine.arguments.dropFirst()))) }

// MARK: - The checks

/// Mail reading stays off: this build has no model, so nothing is briefed.
struct NoEngine: BriefEngine {
    func status() async -> EngineStatus { .missing }
    func brief(for thread: MailThread, account: MailAccount, today: Date) async throws -> Brief { throw MailError("No model in this build.") }
    func draft(for thread: MailThread, brief: Brief?, direction: String, voice: VoiceProfile) async throws -> String { throw MailError("No model in this build.") }
}

struct NoTodo: TodoBridge {
    func isAvailable() async -> Bool { false }
    func addTask(_ task: NewTask) async throws -> CreatedTask { throw MailError("No to-do app in this build.") }
    func completeTask(id: Int) async throws {}
    func projects() async -> [String] { [] }
    func undoChange(id: String) async throws {}
}

/// The newest inbox the service has published.
func latest(_ service: LiveMailService) async -> InboxSnapshot {
    var iterator = service.snapshots().makeAsyncIterator()
    return await iterator.next() ?? InboxSnapshot()
}

var failures = 0
func check(_ name: String, _ passed: Bool, _ detail: String = "") {
    print("\(passed ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : ": \(detail)")")
    if !passed { failures += 1 }
}

let arguments = Array(CommandLine.arguments.dropFirst())
func value(after flag: String) -> String? { arguments.firstIndex(of: flag).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil } }

guard let standIn = value(after: "--stand-in") else {
    print("Usage: WoozyMailCheck --stand-in <path to a copy of this program named gog or gog.exe> [--real-gog <path>]")
    exit(2)
}
let runner = ProcessRunner()
print("Woozy Mail core check on \(ProcessInfo.processInfo.operatingSystemVersionString)")

// 1. A child process, its output, its failure and its exit code.
do {
    let ok = try await runner.run(standIn, ["gmail", "search", "--json"], timeout: 20)
    check("runs a program and reads what it prints", ok.succeeded && ok.stdout.contains("\"threads\""), "exit \(ok.status)")
    let failed = try await runner.run(standIn, ["fail"], timeout: 20)
    check("reads a failure's exit code and error output", failed.status == 3 && failed.stderr.contains("404"), "exit \(failed.status), stderr \(failed.stderr.trimmingCharacters(in: .whitespacesAndNewlines))")
} catch {
    check("runs a program", false, "\(error)")
}

// 2. Text sent on standard input comes back whole, including text bigger than a pipe's buffer.
do {
    let big = String(repeating: "Ünïcödé line for the pipe\n", count: 8_000)
    let echoed = try await runner.run(standIn, ["echo-stdin"], stdin: big, timeout: 30)
    check("sends standard input and reads it back", echoed.stdout == big, "\(echoed.stdout.utf8.count) of \(big.utf8.count) bytes")
} catch {
    check("sends standard input", false, "\(error)")
}

// 3. A program that hangs is stopped at its time limit, and that is reported as a timeout.
let started = Date()
do {
    _ = try await runner.run(standIn, ["sleep"], timeout: 2)
    check("stops a program at its time limit", false, "it returned instead of timing out")
} catch is CommandTimedOut {
    let took = Date().timeIntervalSince(started)
    check("stops a program at its time limit", took < 15, String(format: "stopped after %.1f s", took))
} catch {
    check("stops a program at its time limit", false, "\(error)")
}

// 4. The Gmail provider reads the inbox through the stand-in, and the mail service keeps it in the SQLite cache.
let folder = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-mail-check-\(UUID().uuidString)", isDirectory: true)
let account = MailAccount(email: "alex@example.test", kind: .gmail, label: "Personal", colorIndex: 0)
let gmail = GmailGogProvider(account: account, runner: runner, gogPath: standIn, files: folder.appendingPathComponent("files", isDirectory: true))
do {
    let inbox = try await gmail.fetchInbox(limit: 50)
    let subjects = inbox.map(\.subject).sorted()
    check("the Gmail provider reads the inbox", subjects == ["December posts", "Signage proof v2"], subjects.joined(separator: ", "))
    check("the Gmail provider reads a message's words", inbox.first { $0.id == "t1" }?.messages.first?.bodyText.contains("drafts by Friday") == true)
} catch {
    check("the Gmail provider reads the inbox", false, "\(error)")
}

let store = folder.appendingPathComponent("mail.db")
let service = LiveMailService(providers: [gmail], engine: NoEngine(), todo: NoTodo(), storePath: store, pollInterval: 3600)
check("the SQLite cache opens", service.storeProblem == nil, service.storeProblem ?? "")
await service.refreshNow()
let rows = await latest(service).rows
check("a sync writes the inbox to the cache", rows.count == 2, "\(rows.count) rows")
// The same account and the same cache file, before any sync: what shows is what the cache kept.
let again = LiveMailService(providers: [gmail], engine: NoEngine(), todo: NoTodo(), storePath: store, pollInterval: 3600)
let kept = await latest(again).rows
check("the cache is read back by a fresh start", kept.map { (row: InboxRow) in row.thread.subject }.sorted() == ["December posts", "Signage proof v2"], "\(kept.count) rows")

// 5. Optional: a real gog binary starts and answers (no account and no network needed for its version).
if let real = value(after: "--real-gog") {
    do {
        let version = try await runner.run(real, ["--version"], timeout: 30)
        check("a real gog starts", version.succeeded, version.stdout.trimmingCharacters(in: .whitespacesAndNewlines))
    } catch {
        check("a real gog starts", false, "\(error)")
    }
}

try? FileManager.default.removeItem(at: folder)
print(failures == 0 ? "All checks passed." : "\(failures) check(s) failed.")
exit(failures == 0 ? 0 : 1)
