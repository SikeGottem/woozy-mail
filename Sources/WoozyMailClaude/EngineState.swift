// Holds the Claude engine's cached status, login-failure memory and failure count, and the gate that allows two CLI calls at a time.
import Foundation
import WoozyMailCore

/// Priority for queued AI engine calls: interactive user actions jump ahead of background inbox briefs.
public enum CallPriority: Sendable {
    case interactive
    case background
}

/// At most `limit` calls run at once; interactive callers jump ahead of background briefs, and cancelled waiters dequeue immediately.
public actor CallGate {
    private struct Waiter {
        let id: UInt64
        let continuation: CheckedContinuation<Void, Error>
    }

    private var available: Int
    private var nextID: UInt64 = 0
    private var interactiveWaiting: [Waiter] = []
    private var backgroundWaiting: [Waiter] = []

    public init(limit: Int) { available = max(1, limit) }

    public func acquire(priority: CallPriority = .background) async throws {
        try Task.checkCancellation()
        if available > 0 {
            available -= 1
            return
        }
        nextID &+= 1
        let id = nextID
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                let waiter = Waiter(id: id, continuation: continuation)
                switch priority {
                case .interactive: interactiveWaiting.append(waiter)
                case .background: backgroundWaiting.append(waiter)
                }
            }
        } onCancel: {
            Task { await self.cancelWaiter(id: id) }
        }
    }

    private func cancelWaiter(id: UInt64) {
        if let index = interactiveWaiting.firstIndex(where: { $0.id == id }) {
            interactiveWaiting.remove(at: index).continuation.resume(throwing: CancellationError())
        } else if let index = backgroundWaiting.firstIndex(where: { $0.id == id }) {
            backgroundWaiting.remove(at: index).continuation.resume(throwing: CancellationError())
        }
    }

    public func release() {
        if !interactiveWaiting.isEmpty {
            interactiveWaiting.removeFirst().continuation.resume()
        } else if !backgroundWaiting.isEmpty {
            backgroundWaiting.removeFirst().continuation.resume()
        } else {
            available += 1
        }
    }

    public func run<Value: Sendable>(priority: CallPriority = .background, _ work: @escaping @Sendable () async throws -> Value) async throws -> Value {
        try await acquire(priority: priority)
        defer { release() }
        try Task.checkCancellation()
        return try await work()
    }
}

/// What the engine remembers between calls. Every change goes through here, so status and calls agree.
actor EngineState {
    /// How long a status answer is reused before probing again.
    static let cacheLife: TimeInterval = 60
    /// Non-login call failures in a row before the status says failing.
    static let failuresBeforeFailing = 2
    /// How long repeated failures keep the status at failing. After that the probe decides again, because the service only
    /// asks for briefs while the status is ready, so no new call would ever come to clear it.
    static let failingWindow: TimeInterval = 5 * 60
    /// How long a signed-out call outweighs a probe that still claims a login and has not changed. After that the probe wins
    /// and the next real call settles it, so a fresh login that looks the same to the probe cannot stay locked out.
    static let loginFailureWindow: TimeInterval = 15 * 60

    private let providerName: String
    private let signInCommand: String
    private var cached: (status: EngineStatus, at: Date)?
    /// Set when a real call came back signed out. `fingerprint` is what `claude auth status` said then, so a later
    /// identical answer is not taken as proof that the login works again.
    private var loginFailure: (fingerprint: String?, at: Date)?
    private var failuresInARow = 0
    private var lastFailure: String?
    private var lastFailureAt: Date?
    private var switchedOff = false
    private var probeSequence: UInt64 = 0
    private var inFlightProbe: (id: UInt64, task: Task<AuthProbe, Never>)?
    private var fingerprintTask: Task<Void, Never>?

    init(providerName: String = "Claude", signInCommand: String = ClaudeCLIEngine.signInCommand) {
        self.providerName = providerName
        self.signInCommand = signInCommand
    }

    func cachedStatus(now: Date) -> EngineStatus? {
        guard let cached, now.timeIntervalSince(cached.at) < Self.cacheLife else { return nil }
        return cached.status
    }

    /// Returns an error message when the circuit is already open (signed out, switched off, or failing), so callers reject fast
    /// without spawning another subprocess.
    func openCircuitMessage(now: Date) -> String? {
        if switchedOff {
            if let lastFailureAt, now.timeIntervalSince(lastFailureAt) < Self.failingWindow {
                return lastFailure ?? ClaudeCallError.disabled("").message
            }
            switchedOff = false
            lastFailure = nil
            lastFailureAt = nil
        }
        if let failure = loginFailure, now.timeIntervalSince(failure.at) < Self.cacheLife {
            return signedOutMessage
        }
        if let cached, case .signedOut = cached.status, now.timeIntervalSince(cached.at) < Self.cacheLife {
            return signedOutMessage
        }
        if failuresInARow >= Self.failuresBeforeFailing, let lastFailureAt {
            if now.timeIntervalSince(lastFailureAt) < Self.failingWindow {
                return failingMessage(lastFailure ?? "Unknown error.")
            }
            failuresInARow = 0
            lastFailure = nil
            self.lastFailureAt = nil
        }
        return nil
    }

    func store(_ status: EngineStatus, now: Date) { cached = (status, now) }

    /// Clears all cached status, login-failure lockout, and circuit-breaker failure state so a manual Refresh
    /// or fresh sign-in immediately unlocks the engine instead of waiting up to 15 minutes.
    func resetStatusCache() {
        cached = nil
        loginFailure = nil
        failuresInARow = 0
        lastFailure = nil
        lastFailureAt = nil
        switchedOff = false
        fingerprintTask?.cancel()
        fingerprintTask = nil
    }

    func recordSuccess(now: Date) {
        failuresInARow = 0
        lastFailure = nil
        lastFailureAt = nil
        loginFailure = nil
        switchedOff = false
        cached = (.ready, now)
    }

    func recordSignedOut(now: Date) {
        loginFailure = (nil, now)
        cached = (.signedOut(fix: signInCommand), now)
    }

    func recordLoginFingerprint(_ fingerprint: String?) {
        guard loginFailure != nil else { return }
        loginFailure?.fingerprint = fingerprint
    }

    func recordSwitchedOff(now: Date) {
        switchedOff = true
        lastFailure = ClaudeCallError.disabled("").message
        lastFailureAt = now
        cached = (.failing(message: lastFailure!), now)
    }

    func recordFailure(_ message: String, now: Date) {
        failuresInARow += 1
        lastFailure = message
        lastFailureAt = now
        // Never overwrite active signed-out or switched-off status with a generic failing state.
        if loginFailure != nil || switchedOff { return }
        if failuresInARow >= Self.failuresBeforeFailing {
            cached = (.failing(message: failingMessage(message)), now)
        }
    }

    /// Coalesces concurrent `claude auth status` probes and populates `cached` before clearing `inFlightProbe`,
    /// closing the actor re-entrancy window where a late arrival could start a duplicate probe.
    func resolveStatus(now: @escaping @Sendable () -> Date, probe work: @escaping @Sendable () async -> AuthProbe) async -> EngineStatus {
        if let cached = cachedStatus(now: now()) { return cached }
        await awaitPendingFingerprint()
        if let cached = cachedStatus(now: now()) { return cached }
        if let existing = inFlightProbe {
            let result = await existing.task.value
            if let cached = cachedStatus(now: now()) { return cached }
            return decide(probe: result, now: now())
        }
        probeSequence &+= 1
        let id = probeSequence
        let task = Task { await work() }
        inFlightProbe = (id, task)
        let result = await task.value
        let status = decide(probe: result, now: now())
        if inFlightProbe?.id == id {
            inFlightProbe = nil
        }
        return status
    }

    /// Coalesces concurrent `claude auth status` probes so simultaneous callers share one subprocess.
    func runCoalescedProbe(_ work: @escaping @Sendable () async -> AuthProbe) async -> AuthProbe {
        if let existing = inFlightProbe {
            return await existing.task.value
        }
        probeSequence &+= 1
        let id = probeSequence
        let task = Task { await work() }
        inFlightProbe = (id, task)
        let result = await task.value
        if inFlightProbe?.id == id {
            inFlightProbe = nil
        }
        return result
    }

    /// Refreshes the signed-out login fingerprint in the background without blocking the failed call or fallback.
    func startFingerprintRefresh(_ work: @escaping @Sendable () async -> AuthProbe) {
        guard fingerprintTask == nil else { return }
        fingerprintTask = Task {
            let probe = await self.runCoalescedProbe(work)
            switch probe {
            case .signedIn(let fingerprint): self.recordLoginFingerprint(fingerprint)
            case .signedOut: self.recordLoginFingerprint("signed-out")
            case .unknown: break
            }
            self.fingerprintTask = nil
        }
    }

    /// Waits for any in-flight background fingerprint capture before deciding after cache expiry.
    func awaitPendingFingerprint() async {
        if let task = fingerprintTask {
            await task.value
        }
    }

    private var signedOutMessage: String {
        "\(providerName) is signed out. Run \(signInCommand)."
    }

    private func failingMessage(_ detail: String) -> String {
        "\(providerName) calls keep failing. \(detail)"
    }

    static func failingMessage(_ detail: String) -> String {
        "Claude calls keep failing. \(detail)"
    }

    /// Combines a fresh probe with what real calls showed.
    func decide(probe: AuthProbe, now: Date) -> EngineStatus {
        let signedOut = EngineStatus.signedOut(fix: signInCommand)
        let status: EngineStatus
        switch probe {
        case .signedOut:
            status = signedOut
        case .signedIn(let fingerprint):
            if let failure = loginFailure {
                if let old = failure.fingerprint, old != fingerprint {
                    loginFailure = nil  // The login changed since the failed call: signed in again.
                    status = otherwise(now: now)
                } else if failure.fingerprint == nil && now.timeIntervalSince(failure.at) >= Self.cacheLife {
                    loginFailure = nil  // Nothing to compare against; trust the probe once the failure is a minute old.
                    status = otherwise(now: now)
                } else if now.timeIntervalSince(failure.at) >= Self.loginFailureWindow {
                    loginFailure = nil  // Same answer for a quarter of an hour: let the next real call show whether it works.
                    status = otherwise(now: now)
                } else {
                    status = signedOut
                }
            } else {
                status = otherwise(now: now)
            }
        case .unknown:
            status = loginFailure != nil ? signedOut : otherwise(now: now)
        }
        cached = (status, now)
        return status
    }

    /// Ready unless calls failed recently. Old failures expire so the service tries again.
    private func otherwise(now: Date) -> EngineStatus {
        guard let lastFailureAt, now.timeIntervalSince(lastFailureAt) < Self.failingWindow else {
            failuresInARow = 0
            switchedOff = false
            lastFailure = nil
            self.lastFailureAt = nil
            return .ready
        }
        if switchedOff, let lastFailure { return .failing(message: lastFailure) }
        if failuresInARow >= Self.failuresBeforeFailing, let lastFailure {
            return .failing(message: failingMessage(lastFailure))
        }
        return .ready
    }
}

/// What `claude auth status --json` said.
enum AuthProbe: Equatable {
    case signedIn(fingerprint: String)
    case signedOut
    /// The probe failed or its output could not be read. Never taken as signed out on its own.
    case unknown

    static func read(_ result: ShellResult) -> AuthProbe {
        let stdout = ANSI.strip(result.stdout.hasPrefix("\u{FEFF}") ? String(result.stdout.dropFirst()) : result.stdout)
        for object in JSONObjectExtractor.extractAll(from: stdout).reversed() {
            if let loggedIn = JSONValues.bool(object["loggedIn"]) {
                guard loggedIn else { return .signedOut }
                let method = object["authMethod"].map { "\($0)" } ?? ""
                let expires = object["loginExpiresAt"].map { "\($0)" } ?? ""
                let email = (object["email"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                let account = (object["accountUuid"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                let extras = [email, account].compactMap { $0 }
                let fingerprint = ([method, expires] + extras).joined(separator: "|")
                return .signedIn(fingerprint: fingerprint)
            }
        }
        if !result.succeeded, ClaudeOutput.matches(ClaudeOutput.loginError, stdout + " " + result.stderr) {
            return .signedOut
        }
        return .unknown
    }
}
