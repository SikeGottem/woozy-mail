// Holds the current inbox snapshot and fans every new one out to each subscriber's stream; a new subscriber gets the current one at once.
import Foundation
import WoozyMailCore

final class SnapshotHub: @unchecked Sendable {
    private let lock = NSLock()
    private var current: InboxSnapshot
    private var generation: UInt64 = 0
    private var finished = false
    private var subscribers: [UUID: AsyncStream<InboxSnapshot>.Continuation] = [:]

    init(_ initial: InboxSnapshot) { current = initial }

    var snapshot: InboxSnapshot {
        lock.lock(); defer { lock.unlock() }
        return current
    }

    /// Snapshots are whole, so a slow reader only ever needs the newest one.
    func subscribe() -> AsyncStream<InboxSnapshot> {
        let (stream, continuation) = AsyncStream<InboxSnapshot>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let id = UUID()
        continuation.onTermination = { [weak self] _ in self?.remove(id) }
        var yieldedGeneration: UInt64?
        while true {
            lock.lock()
            if finished {
                lock.unlock()
                continuation.finish()
                return stream
            }
            if yieldedGeneration == generation {
                subscribers[id] = continuation
                lock.unlock()
                return stream
            }
            let next = current
            let nextGeneration = generation
            lock.unlock()
            continuation.yield(next)
            yieldedGeneration = nextGeneration
        }
    }

    func publish(_ snapshot: InboxSnapshot) {
        lock.lock()
        current = snapshot
        generation &+= 1
        let all = Array(subscribers.values)
        lock.unlock()
        for continuation in all { continuation.yield(snapshot) }
    }

    func finishAll() {
        lock.lock()
        finished = true
        let all = Array(subscribers.values)
        subscribers.removeAll()
        lock.unlock()
        for continuation in all { continuation.finish() }
    }

    private func remove(_ id: UUID) {
        lock.lock(); defer { lock.unlock() }
        subscribers[id] = nil
    }
}
