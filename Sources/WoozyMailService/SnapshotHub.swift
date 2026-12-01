// Holds the current inbox snapshot and fans every new one out to each subscriber's stream; a new subscriber gets the current one at once.
import Foundation
import WoozyMailCore

final class SnapshotHub: @unchecked Sendable {
    private let lock = NSLock()
    private var current: InboxSnapshot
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
        lock.lock()
        subscribers[id] = continuation
        continuation.yield(current)
        lock.unlock()
        continuation.onTermination = { [weak self] _ in self?.remove(id) }
        return stream
    }

    func publish(_ snapshot: InboxSnapshot) {
        lock.lock(); defer { lock.unlock() }
        current = snapshot
        for continuation in subscribers.values { continuation.yield(snapshot) }
    }

    func finishAll() {
        lock.lock()
        let all = subscribers.values
        subscribers.removeAll()
        lock.unlock()
        for continuation in all { continuation.finish() }
    }

    private func remove(_ id: UUID) {
        lock.lock(); defer { lock.unlock() }
        subscribers[id] = nil
    }
}
