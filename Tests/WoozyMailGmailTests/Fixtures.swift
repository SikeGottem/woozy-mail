// Made-up Gmail JSON fixtures and a fake CommandRunning that records every call, for the Gmail provider tests.
import Foundation
// ShellResult has no public initializer in WoozyMailCore, so tests reach it with @testable.
@testable import WoozyMailCore

struct RecordedCall: Equatable {
    var executable: String
    var arguments: [String]
    var stdin: String?
}

final class FakeRunner: CommandRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var _calls: [RecordedCall] = []
    private let handler: @Sendable ([String]) -> ShellResult

    init(_ handler: @escaping @Sendable ([String]) -> ShellResult) { self.handler = handler }

    var calls: [RecordedCall] { lock.withLock { _calls } }

    func run(_ executable: String, _ arguments: [String], stdin: String?, environment: [String: String]?, timeout: TimeInterval) async throws -> ShellResult {
        lock.withLock { _calls.append(RecordedCall(executable: executable, arguments: arguments, stdin: stdin)) }
        return handler(arguments)
    }
}

func ok(_ stdout: String) -> ShellResult { ShellResult(status: 0, stdout: stdout, stderr: "") }
func fail(_ stderr: String, status: Int32 = 1) -> ShellResult { ShellResult(status: status, stdout: "", stderr: stderr) }

enum Fixture {
    static func b64(_ text: String) -> String {
        Data(text.utf8).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    static func json(_ object: Any) -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]), as: UTF8.self)
    }

    static func header(_ name: String, _ value: String) -> [String: String] { ["name": name, "value": value] }

    /// One Gmail API message. `parts` makes it multipart/alternative; otherwise a single body of `mime`.
    static func message(id: String, thread: String, from: String, to: String = "owner@example.test", subject: String = "Lunch plans",
                        ms: Int, labels: [String] = ["INBOX"], plain: String? = nil, html: String? = nil,
                        extraHeaders: [[String: String]] = []) -> [String: Any] {
        var headers = [header("From", from), header("To", to), header("Subject", subject), header("Date", "Thu, 26 Nov 2026 10:00:00 +1100")] + extraHeaders
        headers.append(header("Message-Id", "<\(id)@example.test>"))
        var payload: [String: Any] = ["headers": headers]
        switch (plain, html) {
        case let (p?, h?):
            payload["mimeType"] = "multipart/alternative"
            payload["body"] = ["size": 0]
            payload["parts"] = [
                ["mimeType": "text/plain", "body": ["size": p.count, "data": b64(p)]],
                ["mimeType": "text/html", "body": ["size": h.count, "data": b64(h)]],
            ]
        case let (p?, nil):
            payload["mimeType"] = "text/plain"; payload["body"] = ["size": p.count, "data": b64(p)]
        case let (nil, h?):
            payload["mimeType"] = "text/html"; payload["body"] = ["size": h.count, "data": b64(h)]
        default:
            payload["mimeType"] = "text/plain"; payload["body"] = ["size": 0]
        }
        return ["id": id, "threadId": thread, "labelIds": labels, "snippet": "A &amp; B snippet", "internalDate": String(ms), "payload": payload]
    }

    static func thread(id: String, messages: [[String: Any]]) -> String {
        json(["thread": ["id": id, "historyId": "1", "messages": messages], "downloaded": NSNull()])
    }

    static func search(_ ids: [String]) -> String {
        json(["nextPageToken": "tok", "threads": ids.map { ["id": $0, "date": "2026-11-26 10:00", "from": "x", "subject": "x", "labels": ["INBOX"], "messageCount": 1] as [String: Any] }])
    }
}

let testAccount = MailAccount(email: "Owner@Example.test", kind: .gmail, label: "Personal", colorIndex: 0)
