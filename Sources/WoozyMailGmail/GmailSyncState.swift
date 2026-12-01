// Remembers each Gmail thread's last downloaded copy and Gmail's rate-limit cooldown, so a sync only downloads what changed and backs off when Gmail says slow down.
import Foundation
import WoozyMailCore

/// Shared by one account's provider across every sync pass. A class behind a lock, because the provider is a Sendable struct.
final class GmailSyncState: @unchecked Sendable {
    /// First wait after Gmail rate limits; each further limit in a row doubles it, up to `maxCooldown`.
    static let firstCooldown: TimeInterval = 60
    static let maxCooldown: TimeInterval = 15 * 60

    private let lock = NSLock()
    private var threads: [String: (fingerprint: String, thread: MailThread)] = [:]
    private var cooldownUntil: Date?
    private var strikes = 0

    // MARK: Thread cache

    /// The cached copy, only when Gmail still describes the thread exactly as it did when it was downloaded.
    func cached(id: String, fingerprint: String) -> MailThread? {
        guard !fingerprint.isEmpty else { return nil }
        return lock.withLock {
            guard let entry = threads[id], entry.fingerprint == fingerprint else { return nil }
            return entry.thread
        }
    }

    func remember(_ thread: MailThread, fingerprint: String) {
        guard !fingerprint.isEmpty else { return }
        lock.withLock { threads[thread.id] = (fingerprint, thread) }
    }

    /// Forgets threads that have left the inbox, so the cache never grows past one inbox's worth plus recent searches.
    func forgetAll(except keep: Set<String>, limit: Int = 500) {
        lock.withLock {
            guard threads.count > limit else { return }
            threads = threads.filter { keep.contains($0.key) }
        }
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
        min(firstCooldown * pow(2, Double(max(strikes, 1) - 1)), maxCooldown)
    }
}
