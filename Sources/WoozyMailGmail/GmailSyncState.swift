// Remembers each Gmail thread's last downloaded copy and Gmail's rate-limit cooldown, so a sync only downloads what changed and backs off when Gmail says slow down.
import Foundation
import WoozyMailCore

/// Shared by one account's provider across every sync pass. A class behind a lock, because the provider is a Sendable struct.
final class GmailSyncState: @unchecked Sendable {
    /// First wait after Gmail rate limits; each further limit in a row doubles it, up to `maxCooldown`.
    static let firstCooldown: TimeInterval = 60
    static let maxCooldown: TimeInterval = 15 * 60
    /// In-memory thread cache caps per account (mail.db holds the persistent copy on disk).
    static let defaultEntryLimit = 100
    static let defaultByteLimit = 24 * 1024 * 1024

    private struct Entry {
        var fingerprint: String
        var thread: MailThread
        var bytes: Int
        var lastUsed: UInt64
    }

    private let lock = NSLock()
    private let entryLimit: Int
    private let byteLimit: Int
    private var threads: [String: Entry] = [:]
    private var totalBytes = 0
    private var tick: UInt64 = 0
    private var cooldownUntil: Date?
    private var strikes = 0

    init(entryLimit: Int = GmailSyncState.defaultEntryLimit, byteLimit: Int = GmailSyncState.defaultByteLimit) {
        self.entryLimit = max(1, entryLimit)
        self.byteLimit = max(1, byteLimit)
    }

    var cachedCount: Int { lock.withLock { threads.count } }
    var cachedBytes: Int { lock.withLock { totalBytes } }

    // MARK: Thread cache

    /// The cached copy, only when Gmail still describes the thread exactly as it did when it was downloaded.
    func cached(id: String, fingerprint: String) -> MailThread? {
        guard !fingerprint.isEmpty else { return nil }
        return lock.withLock {
            guard var entry = threads[id], entry.fingerprint == fingerprint else { return nil }
            tick += 1
            entry.lastUsed = tick
            threads[id] = entry
            return entry.thread
        }
    }

    func remember(_ thread: MailThread, fingerprint: String) {
        guard !fingerprint.isEmpty else { return }
        let bytes = Self.estimatedBytes(of: thread)
        lock.withLock {
            if let existing = threads.removeValue(forKey: thread.id) {
                totalBytes = max(0, totalBytes - existing.bytes)
            }
            guard bytes <= byteLimit else { return }
            tick += 1
            threads[thread.id] = Entry(fingerprint: fingerprint, thread: thread, bytes: bytes, lastUsed: tick)
            totalBytes += bytes
            evictLocked(entryCap: entryLimit, byteCap: byteLimit, protecting: thread.id)
        }
    }

    func forget(id: String) {
        lock.withLock {
            if let existing = threads.removeValue(forKey: id) {
                totalBytes = max(0, totalBytes - existing.bytes)
            }
        }
    }

    /// Forgets threads that have left the inbox when over budget, keeping RAM bounded per account.
    func forgetAll(except keep: Set<String>, limit: Int = GmailSyncState.defaultEntryLimit) {
        lock.withLock {
            let effectiveLimit = min(limit, entryLimit)
            guard threads.count > effectiveLimit || totalBytes > byteLimit else { return }
            // Drop threads outside the current inbox first (oldest used first).
            let outside = threads.filter { !keep.contains($0.key) }.sorted { $0.value.lastUsed < $1.value.lastUsed }
            for (id, entry) in outside {
                guard threads.count > effectiveLimit || totalBytes > byteLimit else { break }
                threads.removeValue(forKey: id)
                totalBytes = max(0, totalBytes - entry.bytes)
            }
            // If the inbox itself still exceeds the byte or entry cap, evict least-recently-used entries.
            evictLocked(entryCap: effectiveLimit, byteCap: byteLimit, protecting: nil)
        }
    }

    private func evictLocked(entryCap: Int, byteCap: Int, protecting protectedID: String?) {
        while threads.count > entryCap || totalBytes > byteCap {
            let victim = threads
                .filter { $0.key != protectedID || threads.count == 1 }
                .min { $0.value.lastUsed < $1.value.lastUsed }
            guard let (id, entry) = victim else { break }
            threads.removeValue(forKey: id)
            totalBytes = max(0, totalBytes - entry.bytes)
        }
    }

    static func estimatedBytes(of thread: MailThread) -> Int {
        var total = thread.subject.utf8.count + 256
        for message in thread.messages {
            total += message.bodyText.utf8.count
            total += message.bodyHTML?.utf8.count ?? 0
            total += message.quotedText?.utf8.count ?? 0
            total += message.snippet.utf8.count
            total += message.subject.utf8.count
            total += 256
        }
        return total
    }

    // MARK: Cooldown

    /// Seconds left to wait before Gmail should be asked again, or nil when it is fine to ask.
    func cooldownLeft(now: Date) -> TimeInterval? {
        lock.withLock {
            guard let until = cooldownUntil, until > now else { return nil }
            return until.timeIntervalSince(now)
        }
    }

    /// `retryAfter` is the time Gmail itself named, if it named one; the wait is never shorter than that (up to a day).
    func noteRateLimit(now: Date, retryAfter: Date? = nil) {
        lock.withLock {
            let named = retryAfter.map { min($0, now.addingTimeInterval(24 * 3600)) }
            // Several calls already out can fail together; that is one strike, not several.
            if let until = cooldownUntil, until > now {
                if let named, named > until { cooldownUntil = named }
                return
            }
            strikes += 1
            let ours = now.addingTimeInterval(Self.cooldown(strikes: strikes))
            cooldownUntil = max(ours, named ?? ours)
        }
    }

    /// A call worked. A call that was already out when Gmail started limiting can still come back fine, so it never cuts a
    /// running cooldown short; the strikes reset only once a cooldown has run out and Gmail answers again.
    func noteSuccess(now: Date) {
        lock.withLock {
            if let until = cooldownUntil, until > now { return }
            strikes = 0
            cooldownUntil = nil
        }
    }

    static func cooldown(strikes: Int) -> TimeInterval {
        min(firstCooldown * Double(1 << min(max(strikes, 1) - 1, 30)), maxCooldown)
    }
}
