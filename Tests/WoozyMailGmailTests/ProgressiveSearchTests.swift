// Tests that a progressive Gmail search hands over its first dozen threads before the slow ones are read, in order, with the same gog commands as a plain search.
import Foundation
import Testing
@testable import WoozyMailCore
@testable import WoozyMailGmail

/// A door that holds callers until it is opened.
private actor Gate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }
    func open() { isOpen = true; waiters.forEach { $0.resume() }; waiters = [] }
}

/// Answers a search with `count` ids, and each thread get once its gate is open: the ones past `slowFrom` wait for `gate`.
private final class SlowRunner: CommandRunning, @unchecked Sendable {
    let count: Int
    let slowFrom: Int
    let gate = Gate()
    private let lock = NSLock()
    private var _calls: [[String]] = []
    var calls: [[String]] { lock.withLock { _calls } }

    init(count: Int, slowFrom: Int) { self.count = count; self.slowFrom = slowFrom }

    func run(_ executable: String, _ arguments: [String], stdin: String?, environment: [String: String]?, timeout: TimeInterval) async throws -> ShellResult {
        lock.withLock { _calls.append(arguments) }
        if arguments.starts(with: ["gmail", "search"]) { return ok(Fixture.search((1...count).map { "t\($0)" })) }
        if arguments.starts(with: ["gmail", "thread", "get"]) {
            let id = arguments[3]
            let n = Int(id.dropFirst()) ?? 0
            if n > slowFrom { await gate.wait() }
            // Thread 1 is the newest: Gmail lists newest first.
            return ok(Fixture.thread(id: id, messages: [Fixture.message(id: "m\(n)", thread: id, from: "Sam <sam@example.test>", subject: "Subject \(n)",
                                                                       ms: 1_795_000_000_000 - n * 1000, labels: ["INBOX"], plain: "Body \(n)")]))
        }
        return fail("unexpected \(arguments)")
    }
}

struct ProgressiveSearchTests {
    func provider(_ runner: CommandRunning) -> GmailGogProvider {
        GmailGogProvider(account: testAccount, runner: runner, gogPath: ProviderTests.gogPath)
    }

    @Test func theFirstBatchArrivesBeforeTheSlowThreadsAreRead() async throws {
        let runner = SlowRunner(count: 30, slowFrom: 12)
        var iterator = provider(runner).searchProgressively("is:starred", limit: 30).makeAsyncIterator()
        let first = try await iterator.next()
        #expect(first?.count == 12, "the first dozen, while the other eighteen are still being read")
        #expect(first?.map(\.id) == (1...12).map { "t\($0)" }, "newest first")
        await runner.gate.open()
        var later: [MailThread] = []
        while let batch = try await iterator.next() { later += batch }
        #expect(later.map(\.id) == (13...30).map { "t\($0)" })
    }

    @Test func theCommandsAreTheOnesAPlainSearchRuns() async throws {
        let runner = SlowRunner(count: 3, slowFrom: 99)
        var all: [MailThread] = []
        for try await batch in provider(runner).searchProgressively("-in:inbox -in:sent -in:drafts -in:spam -in:trash", limit: 50) { all += batch }
        #expect(all.count == 3)
        #expect(runner.calls[0] == ["gmail", "search", "--max=50"] + ProviderTests.tail + ["--", "-in:inbox -in:sent -in:drafts -in:spam -in:trash"])
        #expect(runner.calls.dropFirst().allSatisfy { $0.starts(with: ["gmail", "thread", "get"]) })
    }

    @Test func aFewHitsComeAsOneBatchAndAnEmptyQueryAsNone() async throws {
        let runner = SlowRunner(count: 5, slowFrom: 99)
        var batches: [[MailThread]] = []
        for try await batch in provider(runner).searchProgressively("invoice", limit: 30) { batches.append(batch) }
        #expect(batches.map(\.count) == [5])
        var none = 0
        for try await _ in provider(runner).searchProgressively("   ", limit: 30) { none += 1 }
        #expect(none == 0)
    }

    @Test func ifNothingCanBeReadTheFirstReasonIsThrown() async {
        let runner = FakeRunner { args in args.starts(with: ["gmail", "search"]) ? ok(Fixture.search(["t1", "t2"])) : fail("boom") }
        do {
            for try await _ in provider(runner).searchProgressively("x", limit: 30) {}
            Issue.record("should have thrown")
        } catch {
            #expect(error.localizedDescription.contains("boom"))
        }
    }
}
