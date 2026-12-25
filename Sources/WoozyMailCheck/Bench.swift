// Speed benchmark for the mail service on a made-up mailbox (--bench): launch, open, star, archive, search, sync and idle polls. Never touches real mail.
import Foundation
#if canImport(Darwin)
import Darwin
#endif
import WoozyMailCore
import WoozyMailService

/// How big the made-up mailbox is. `typical` has the shape of a real cache a few months in; `large` is a heavy one.
struct BenchShape {
    var name: String
    var accounts: Int
    /// Threads kept on this Mac per account, the inbox included.
    var keptPerAccount: Int
    var inboxPerAccount: Int
    /// One thread in this many carries a user label.
    var labelEvery: Int

    static let typical = BenchShape(name: "typical", accounts: 2, keptPerAccount: 660, inboxPerAccount: 49, labelEvery: 20)
    static let large = BenchShape(name: "large", accounts: 4, keptPerAccount: 5000, inboxPerAccount: 49, labelEvery: 10)
}

/// Deterministic numbers, so every run and every build measures the same mailbox.
private struct SplitMix {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func below(_ bound: Int) -> Int { Int(next() % UInt64(bound)) }
}

private enum BenchMail {
    static let words = """
    invoice schedule meeting review deck proposal budget site studio client render timeline shoot deposit contract kitchen floor \
    render sample order delivery ticket train booking lecture tutorial assignment society sponsor venue poster logo brand colour \
    layout print proof approve confirm Friday Monday tomorrow please thanks update version file attached folder quote revise send
    """.split(separator: " ").map(String.init)
    static let start = Date(timeIntervalSince1970: 1_780_000_000)

    static func text(_ rng: inout SplitMix, words count: Int) -> String {
        var out: [String] = []
        out.reserveCapacity(count)
        for index in 0..<count {
            out.append(words[rng.below(words.count)])
            if index % 14 == 13 { out.append("\n") }
        }
        return out.joined(separator: " ")
    }

    /// About 6.5 KB of stored text per thread on average, as in a real cache, with a few long ones.
    static func thread(account: MailAccount, number: Int, labelEvery: Int) -> MailThread {
        var rng = SplitMix(state: UInt64(truncatingIfNeeded: account.colorIndex &* 1_000_003 &+ number))
        let id = "bench-\(number)"
        let bulk = rng.below(3) == 0
        let count = 1 + rng.below(4)
        let subject = "\(text(&rng, words: 5)) \(number)"
        let sender = rng.below(400)
        var messages: [MailMessage] = []
        for index in 0..<count {
            let mine = index > 0 && index % 2 == 1
            let body = text(&rng, words: number % 40 == 0 ? 3000 : 180 + rng.below(320))
            messages.append(MailMessage(
                id: "\(id)-m\(index)", threadID: id,
                from: MailAddress(name: mine ? "Alex" : "Sender \(sender)", email: mine ? account.email : "sender\(sender)@example.com"),
                to: [MailAddress(email: mine ? "sender\(sender)@example.com" : account.email)],
                subject: subject, date: start.addingTimeInterval(Double(number) * 600 + Double(index) * 60),
                bodyText: body, snippet: String(body.prefix(140)), isFromMe: mine, bodyHTML: mine ? nil : html(body)))
        }
        return MailThread(id: id, accountID: account.id, subject: subject, messages: messages, isUnread: rng.below(3) == 0, isBulk: bulk,
                          labelIDs: number % labelEvery == 0 ? ["Label_\(number % 5)"] : [])
    }

    static func html(_ body: String) -> String {
        let rows = body.split(separator: "\n").map { "<tr><td style=\"padding:12px;font-size:14px\"><p>\($0)</p></td></tr>" }.joined()
        return "<html><head><style>.a{color:#111}.b{margin:0 auto}</style></head><body><table width=\"600\" class=\"b\">\(rows)</table>"
            + "<img src=\"https://example.com/hero.png\" width=\"600\"><img src=\"https://example.com/open.gif\" width=\"1\" height=\"1\"></body></html>"
    }
}

/// Answers from memory at once, so what is timed is the app's own work. `delay` stands in for a mailbox that is slow to answer.
private actor BenchProvider: MailProvider {
    nonisolated let account: MailAccount
    private var inbox: [MailThread] = []
    private var delay: Duration = .zero

    init(account: MailAccount) { self.account = account }
    func setInbox(_ threads: [MailThread]) { inbox = threads.sorted { $0.lastDate > $1.lastDate } }
    func setDelay(_ value: Duration) { delay = value }

    nonisolated var labelSyncMode: MailLabelSyncMode { .remote }
    func fetchLabels() async throws -> [MailLabel] {
        (0..<5).map { MailLabel(id: "Label_\($0)", accountID: account.id, name: "Label \($0)") }
    }
    func fetchInbox(limit: Int) async throws -> [MailThread] {
        if delay > .zero { try await Task.sleep(for: delay) }
        return Array(inbox.prefix(limit))
    }
    func fetchThread(id: String) async throws -> MailThread {
        guard let found = inbox.first(where: { $0.id == id }) else { throw MailError("No such thread") }
        return found
    }
    func sendReply(threadID: String, body: String, replyAll: Bool, attachments: [URL], answering: String?) async throws -> String { throw MailError("The benchmark never sends.") }
    func sendNew(to: [String], cc: [String], bcc: [String], subject: String, body: String, attachments: [URL]) async throws -> String { throw MailError("The benchmark never sends.") }
    func archive(threadID: String) async throws {}
    func unarchive(threadID: String) async throws {}
    func markRead(threadID: String) async throws {}
    func markUnread(threadID: String) async throws {}
    func setStarred(threadID: String, _ on: Bool) async throws {}
    func search(_ query: String, limit: Int) async throws -> [MailThread] { [] }
    func attachment(messageID: String, attachmentID: String, name: String) async throws -> URL { throw MailError("No files in the benchmark.") }
}

/// Off while the mailbox is filled, so no brief work mixes with what is timed.
private struct BenchEngine: BriefEngine {
    func status() async -> EngineStatus { .missing }
    func brief(for thread: MailThread, account: MailAccount, today: Date) async throws -> Brief { throw MailError("Unused") }
    func draft(for thread: MailThread, brief: Brief?, direction: String, voice: VoiceProfile) async throws -> String { throw MailError("Unused") }
}

private struct BenchTodo: TodoBridge {
    func isAvailable() async -> Bool { false }
    func addTask(_ task: NewTask) async throws -> CreatedTask { throw MailError("Unused") }
    func completeTask(id: Int) async throws {}
    func projects() async -> [String] { [] }
    func undoChange(id: String) async throws {}
}

struct BenchResult: Codable {
    var shape: String
    var operation: String
    var medianMs: Double
    var p95Ms: Double
    /// The first run on its own: a real launch or a first search only happens once.
    var firstMs: Double
    var runs: Int
}

private func milliseconds(_ duration: Duration) -> Double {
    Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
}

private func measured(_ shape: BenchShape, _ operation: String, runs: Int, after: () async -> Void = {},
                      _ work: (Int) async throws -> Void) async rethrows -> BenchResult {
    var times: [Double] = []
    for run in 0..<runs {
        let began = ContinuousClock.now
        try await work(run)
        times.append(milliseconds(ContinuousClock.now - began))
        await after()
    }
    let first = times[0]
    times.sort()
    let result = BenchResult(shape: shape.name, operation: operation, medianMs: times[times.count / 2],
                             p95Ms: times[min(times.count - 1, Int(Double(times.count) * 0.95))], firstMs: first, runs: runs)
    func pad(_ text: String, _ width: Int) -> String { text + String(repeating: " ", count: max(1, width - text.count)) }
    print("\(pad(shape.name, 9))\(pad(operation, 44))median \(pad(String(format: "%.3f ms", result.medianMs), 14))p95 \(pad(String(format: "%.3f ms", result.p95Ms), 14))first \(String(format: "%.3f ms", first))")
    return result
}

/// Memory the process holds, in MB, where the platform says.
private func footprintMB() -> Double? {
    #if canImport(Darwin)
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let status = withUnsafeMutablePointer(to: &info) { pointer in
        pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
    }
    return status == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : nil
    #else
    return nil
    #endif
}

private func runShape(_ shape: BenchShape, folder: URL) async throws -> [BenchResult] {
    let accounts = (0..<shape.accounts).map { MailAccount(email: "bench\($0)@example.com", kind: .gmail, label: "Bench \($0)", colorIndex: $0) }
    let providers = accounts.map(BenchProvider.init)
    let store = folder.appendingPathComponent("\(shape.name).db")
    func makeService() -> LiveMailService {
        LiveMailService(providers: providers, engine: BenchEngine(), todo: BenchTodo(), storePath: store, pollInterval: 3600)
    }

    // A kept mailbox from an earlier run: time one launch in this fresh process, which is what opening the app is, and stop.
    if FileManager.default.fileExists(atPath: store.path) {
        return [await measured(shape, "launch in a fresh process", runs: 1) { _ in
            for await snapshot in makeService().snapshots() { precondition(!snapshot.rows.isEmpty); break }
        }]
    }

    // Fill the cache the way months of syncs do: each round is a whole (not full) inbox, so the round before it is archived.
    let filling = makeService()
    var first = 0
    while first < shape.keptPerAccount {
        let last = min(first + shape.inboxPerAccount, shape.keptPerAccount)
        for (index, provider) in providers.enumerated() {
            await provider.setInbox((first..<last).map { BenchMail.thread(account: accounts[index], number: $0, labelEvery: shape.labelEvery) })
        }
        await filling.refreshNow()
        first = last
    }
    // A full last window, so the inbox has a steady size whatever the round size left over.
    let newest = (shape.keptPerAccount - shape.inboxPerAccount)..<shape.keptPerAccount
    var inboxes: [[MailThread]] = []
    for (index, provider) in providers.enumerated() {
        let threads = newest.map { BenchMail.thread(account: accounts[index], number: $0, labelEvery: shape.labelEvery) }
        inboxes.append(threads)
        await provider.setInbox(threads)
    }
    await filling.refreshNow()
    _ = try await filling.search("warm", limit: 1)
    await filling.stop()

    var results: [BenchResult] = []
    results.append(await measured(shape, "launch: open cache to first inbox", runs: 15) { _ in
        let service = makeService()
        for await snapshot in service.snapshots() { precondition(!snapshot.rows.isEmpty); break }
    })

    let service = makeService()
    await service.refreshNow()
    let keys = inboxes.flatMap { $0 }.map(\.key)
    results.append(try await measured(shape, "star or unstar an email", runs: 60) { run in
        try await service.setStarred(threadKey: keys[run % 30], run < 30)
    })
    let unread = inboxes.flatMap { $0 }.filter(\.isUnread).map(\.key)
    results.append(await measured(shape, "open an unread email (marked read)", runs: min(unread.count, 30)) { run in
        await service.markRead(threadKey: unread[run])
    })
    results.append(try await measured(shape, "archive, then move back", runs: 30) { run in
        try await service.archive(threadKey: keys[run])
        try await service.unarchive(threadKey: keys[run])
    })
    results.append(await measured(shape, "read an email's layout from the cache", runs: 60) { run in
        let thread = inboxes[0][run % inboxes[0].count]
        _ = await service.bodyHTML(threadKey: thread.key, messageID: thread.messages[0].id)
    })
    results.append(await measured(shape, "build an email's page (clean its HTML)", runs: 60) { run in
        _ = BodyHTML.render(for: BenchMail.html(inboxes[0][run % inboxes[0].count].messages[0].bodyText), loadRemoteImages: false)
    })
    let queries = ["invoice", "deposit contract", "kitchen render", "sender42", "society sponsor venue"]
    results.append(try await measured(shape, "search: first results from this Mac", runs: 25) { run in
        for try await rows in service.searchProgressively(queries[run % queries.count], limit: 50) { precondition(!rows.isEmpty); break }
    })
    results.append(await measured(shape, "open the Archived list", runs: 10) { _ in _ = await service.archived() })
    results.append(await measured(shape, "sync with nothing new", runs: 40) { _ in await service.refreshNow() })
    results.append(await measured(shape, "sync with one new email", runs: 20) { run in
        let fresh = BenchMail.thread(account: accounts[0], number: shape.keptPerAccount + run, labelEvery: shape.labelEvery)
        await providers[0].setInbox(Array(([fresh] + inboxes[0]).prefix(shape.inboxPerAccount)))
        await service.refreshNow()
    })

    // One mailbox answers at once and has new mail; another takes a second. How long until the new mail shows?
    if providers.count > 1 {
        await providers[1].setDelay(.seconds(1))
        // The rest of a pass is waited for outside the timing, so the next run starts its own.
        var rest: Task<Void, Never>?
        results.append(await measured(shape, "new mail while another account hangs 1 s", runs: 3, after: { await rest?.value }) { run in
            let fresh = BenchMail.thread(account: accounts[0], number: shape.keptPerAccount + 100 + run, labelEvery: shape.labelEvery)
            await providers[0].setInbox(Array(([fresh] + inboxes[0]).prefix(shape.inboxPerAccount)))
            let stream = service.snapshots()
            rest = Task { await service.refreshNow() }
            for await snapshot in stream where snapshot.rows.contains(where: { $0.id == fresh.key }) { break }
        })
        await service.refreshNow()
        await providers[1].setDelay(.zero)
    }
    await service.stop()
    if let memory = footprintMB() { print("\(shape.name): \(String(format: "%.0f", memory)) MB held at the end") }
    return results
}

/// `--bench [--json <file>] [--shape typical|large] [--keep <folder>]`. Returns the exit status.
/// `--keep` leaves the made-up mailbox in that folder; run again with the same folder, it times a launch in a fresh process.
func runBench(arguments: [String]) async -> Int32 {
    func value(_ flag: String) -> String? {
        arguments.firstIndex(of: flag).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
    }
    let kept = value("--keep").map { URL(fileURLWithPath: $0, isDirectory: true) }
    let folder = kept ?? FileManager.default.temporaryDirectory.appendingPathComponent("woozy-mail-bench-\(UUID().uuidString)", isDirectory: true)
    defer { if kept == nil { try? FileManager.default.removeItem(at: folder) } }
    let only = value("--shape")
    let shapes = [BenchShape.typical, .large].filter { only == nil || $0.name == only }
    do {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var all: [BenchResult] = []
        for shape in shapes { all += try await runShape(shape, folder: folder) }
        if let json = value("--json") {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(all).write(to: URL(fileURLWithPath: json))
        }
        return 0
    } catch {
        print("The benchmark stopped: \(error.localizedDescription)")
        return 1
    }
}
