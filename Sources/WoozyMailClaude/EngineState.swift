// Holds the Claude engine's cached status, login-failure memory and failure count, and the gate that allows two CLI calls at a time.
import Foundation
import WoozyMailCore

/// At most `limit` calls run at once; the rest wait their turn in order.
actor CallGate {
    private var available: Int
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(limit: Int) { available = max(1, limit) }

    func acquire() async {
        if available > 0 {
            available -= 1
            return
        }
        await withCheckedContinuation { waiting.append($0) }
    }

    func release() {
        if waiting.isEmpty {
            available += 1
        } else {
            waiting.removeFirst().resume()
        }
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

    private var cached: (status: EngineStatus, at: Date)?
    /// Set when a real call came back signed out. `fingerprint` is what `claude auth status` said then, so a later
    /// identical answer is not taken as proof that the login works again.
    private var loginFailure: (fingerprint: String?, at: Date)?
    private var failuresInARow = 0
    private var lastFailure: String?
    private var lastFailureAt: Date?
    private var switchedOff = false

    func cachedStatus(now: Date) -> EngineStatus? {
        guard let cached, now.timeIntervalSince(cached.at) < Self.cacheLife else { return nil }
        return cached.status
    }

    func store(_ status: EngineStatus, now: Date) { cached = (status, now) }

    func recordSuccess(now: Date) {
        failuresInARow = 0
        lastFailure = nil
        lastFailureAt = nil
        loginFailure = nil
        switchedOff = false
        if let cached, cached.status != .ready { self.cached = (.ready, now) }
    }

    func recordSignedOut(now: Date) {
        loginFailure = (nil, now)
        cached = (.signedOut(fix: ClaudeCLIEngine.signInCommand), now)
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
        if failuresInARow >= Self.failuresBeforeFailing {
            cached = (.failing(message: Self.failingMessage(message)), now)
        }
    }

    static func failingMessage(_ detail: String) -> String {
        "Claude calls keep failing. \(detail)"
    }

    /// Combines a fresh probe with what real calls showed.
    func decide(probe: AuthProbe, now: Date) -> EngineStatus {
        let signedOut = EngineStatus.signedOut(fix: ClaudeCLIEngine.signInCommand)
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
            return .failing(message: Self.failingMessage(lastFailure))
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
        if let start = result.stdout.firstIndex(of: "{"), let end = result.stdout.lastIndex(of: "}"), start < end,
           let object = (try? JSONSerialization.jsonObject(with: Data(result.stdout[start...end].utf8))) as? [String: Any],
           let loggedIn = object["loggedIn"] as? Bool {
            guard loggedIn else { return .signedOut }
            let method = object["authMethod"].map { "\($0)" } ?? ""
            let expires = object["loginExpiresAt"].map { "\($0)" } ?? ""
            return .signedIn(fingerprint: "\(method)|\(expires)")
        }
        if !result.succeeded, ClaudeOutput.matches(ClaudeOutput.loginError, result.stdout + " " + result.stderr) {
            return .signedOut
        }
        return .unknown
    }
}
