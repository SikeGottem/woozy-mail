// Tests the mail store's decoded copies: they always say what a freshly opened store says, whatever wrote the file, and a slow account never holds back the others.
import Foundation
import Testing
import WoozyMailCore
@testable import WoozyMailService

/// Repeatable random choices, so a failure can be run again.
private struct Dice: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state ^ (state >> 29)
    }
}

/// Everything a snapshot reads, in a form two stores can be compared by.
private struct Picture: Equatable {
    var inbox: [MailThread]
    var archived: [MailThread]
    var briefs: [String: Brief]
    var links: [String: TaskLink]
    var snoozes: [String: Snooze]
    var followUps: [String: FollowUp]
    var rules: [String: SenderRule]
    var labels: [MailLabel]
    var counts: [String: Int]
    var unread: [String: Int]

    init(_ store: MailStore, keys: [String]) throws {
        inbox = try store.inboxThreadsThrowing()
        archived = store.archivedThreads(limit: 500)
        briefs = try store.briefsThrowing(for: keys)
        links = try store.linksThrowing(for: keys)
        snoozes = try store.snoozesThrowing()
        followUps = try store.followUpsThrowing()
        rules = try store.senderRulesThrowing()
        labels = try store.labelsThrowing()
        counts = try store.labelCountsThrowing()
        unread = try store.labelUnreadCountsThrowing()
    }
}

private func labelled(_ id: String, account: MailAccount = personal, at minutes: Double, unread: Bool, labels: [String], body: String = "Hello") -> MailThread {
    var made = thread(id, account: account, [message("\(id)-1", thread: id, at: minutes, body: body)], unread: unread)
    made.labelIDs = labels
    return made
}

@Suite("Decoded copies in the mail store")
struct StoreCopiesTests {
    @Test("After any mix of changes the store says what a freshly opened one says", arguments: [1, 2, 3, 4] as [UInt64])
    func copiesMatchAFreshStore(seed: UInt64) throws {
        var dice = Dice(state: seed)
        let path = tempStore().path
        let store = try MailStore(path: path)
        let ids = (0..<40).map { "t\($0)" }
        let keys = ids.map { labelled($0, at: 0, unread: false, labels: []).key }
        let names = ["work", "home", "bills"]
        try store.replaceRemoteLabels(accountID: personal.id, with: names.map { MailLabel(id: $0, accountID: personal.id, name: $0) }, now: base)
        func random(_ id: String) -> MailThread {
            labelled(id, at: Double(Int.random(in: 0..<500, using: &dice)), unread: Bool.random(using: &dice),
                     labels: names.filter { _ in Bool.random(using: &dice) }, body: "Body \(Int.random(in: 0..<9, using: &dice))")
        }
        for step in 0..<160 {
            let id = ids.randomElement(using: &dice)!, key = labelled(id, at: 0, unread: false, labels: []).key
            let known = store.thread(key: key) != nil
            switch Int.random(in: 0..<13, using: &dice) {
            case 0: try store.replaceInbox(accountID: personal.id, with: ids.shuffled(using: &dice).prefix(12).map(random))
            case 1, 2: try store.upsert(random(id), inInbox: Bool.random(using: &dice))
            case 3: _ = try store.upsertPreservingInbox(random(id), defaultInInbox: false)
            case 4: try store.setInInbox(key: key, Bool.random(using: &dice))
            case 5 where known:
                try store.setThreadLabels(threadKey: key, accountID: personal.id, labelIDs: names.filter { _ in Bool.random(using: &dice) }, localOnlyIDs: [])
            case 6: try store.save(Brief(threadKey: key, messageID: "\(id)-1", kind: .fyi, ask: "Ask \(step)", want: "", deadline: nil, directions: [],
                                         task: SuggestedTask(title: id, project: nil, priority: .low), generatedAt: base))
            case 7: try store.save(TaskLink(threadKey: key, taskID: step, title: id, project: nil, dueDate: nil, done: false, createdAt: base))
            case 8: try store.deleteLink(threadKey: key)
            case 9: try store.save(Snooze(threadKey: key, until: base.addingTimeInterval(Double(step)), snoozedAt: base))
            case 10: try store.deleteSnooze(threadKey: key)
            case 11: try store.save(FollowUp(threadKey: key, due: base.addingTimeInterval(Double(step)), since: base))
            case 12: try store.setSenderRule(Bool.random(using: &dice) ? .show : nil, for: "\(id)@example.com")
            default: try store.clearInboxBriefs()
            }
            if step % 8 == 0 {
                let kept = try Picture(store, keys: keys), fresh = try Picture(MailStore(path: path), keys: keys)
                #expect(kept == fresh, "seed \(seed), step \(step)")
            }
        }
        #expect(try Picture(store, keys: keys) == Picture(MailStore(path: path), keys: keys))
    }

    @Test("What another connection writes shows at once")
    func anotherConnectionsWritesShow() throws {
        let path = tempStore().path
        let store = try MailStore(path: path), other = try MailStore(path: path)
        let before = labelled("a", at: 1, unread: true, labels: ["work"])
        try store.upsert(before, inInbox: true)
        try store.replaceRemoteLabels(accountID: personal.id, with: [MailLabel(id: "work", accountID: personal.id, name: "Work")], now: base)
        #expect(try store.labelUnreadCountsThrowing().values.reduce(0, +) == 1)
        #expect(store.thread(key: before.key)?.isUnread == true)

        try other.upsert(labelled("a", at: 1, unread: false, labels: ["work"]), inInbox: true)
        try other.setSenderRule(.show, for: "nadia@example.com")
        #expect(store.thread(key: before.key)?.isUnread == false)
        #expect(try store.labelUnreadCountsThrowing().isEmpty)
        #expect(try store.senderRulesThrowing() == ["nadia@example.com": .show])
    }

    @Test("A row that can't be read is left out of the counts and stops nothing")
    func unreadableRowsAreLeftOut() throws {
        let path = tempStore().path
        let store = try MailStore(path: path)
        let broken = labelled("broken", at: 2, unread: true, labels: ["work"]), good = labelled("good", at: 1, unread: true, labels: ["work"])
        try store.upsert(broken, inInbox: true)
        try store.upsert(good, inInbox: true)
        let raw = try SQLiteConnection(path: path)
        try raw.run("UPDATE threads SET json = '{not json' WHERE key = ?", [.text(broken.key)])
        #expect(try store.inboxThreadsThrowing().map(\.id) == ["good"])
        #expect(try store.labelUnreadCountsThrowing().values.reduce(0, +) == 1)
        #expect(try store.labelCountsThrowing().values.reduce(0, +) == 2)
    }

    @Test("A search that stops early finds the same mail as one that reads everything")
    func searchStopsEarlyWithTheSameAnswer() throws {
        let store = try MailStore(path: tempStore().path)
        for number in 0..<300 {
            try store.upsert(labelled("t\(number)", at: Double(number), unread: number % 3 == 0, labels: [], body: "Invoice \(number)"), inInbox: number % 2 == 0)
        }
        let all = store.candidateThreads(containing: ["invoice"], since: nil, limit: 400)
        #expect(all.count == 300)
        #expect(all.map(\.thread.lastDate) == all.map(\.thread.lastDate).sorted(by: >))
        let some = store.candidateThreads(containing: ["invoice"], since: nil, limit: 400, wanted: 30) { thread, inInbox in thread.isUnread && inInbox == true }
        #expect(some.map(\.thread.id) == Array(all.filter { $0.thread.isUnread && $0.inInbox == true }.map(\.thread.id).prefix(30)))
        let capped = store.candidateThreads(containing: ["invoice"], since: nil, limit: 50, wanted: 50) { thread, _ in thread.isUnread }
        #expect(capped.map(\.thread.id) == all.prefix(50).filter(\.thread.isUnread).map(\.thread.id), "only the newest 50 are looked at")
    }

    @Test("New mail in one account shows while another has not answered, and the sync is not called done until it has")
    func aSlowAccountHoldsBackOnlyItself() async throws {
        let clock = TestClock()
        let quick = FakeProvider(personal, [thread("quick", [message("q1", thread: "quick", at: 1)])])
        let slow = FakeProvider(freelance, [thread("slow", account: freelance, [message("s1", thread: "slow", at: 2)])])
        await slow.setFetchGated(true)
        let service = LiveMailService(providers: [quick, slow], engine: FakeEngine(clock: clock), todo: FakeTodo(), storePath: tempStore(),
                                      pollInterval: 30, now: { [clock] in clock.now })
        let pass = Task { await service.refreshNow() }
        #expect(await eventually { await service.currentSnapshot.rows.map(\.thread.id) == ["quick"] })
        #expect(await slow.fetchesWaiting == 1)
        #expect(await service.currentSnapshot.lastSync == nil)
        await slow.releaseFetches()
        await pass.value
        #expect(Set(await service.currentSnapshot.rows.map(\.thread.id)) == ["quick", "slow"])
        #expect(await service.currentSnapshot.lastSync != nil)
    }
}
