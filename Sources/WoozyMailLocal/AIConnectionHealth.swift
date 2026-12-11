// Live AI connection health registry so broken providers or silent fallbacks are always surfaced clearly in the UI.
import Foundation

/// Live health state of one AI provider connection (direct API, local server, or subscription CLI).
public enum AIProviderHealthState: Equatable, Sendable {
    case healthy(latencyMs: Int?, at: Date)
    case broken(message: String, at: Date)

    public var isBroken: Bool {
        if case .broken = self { return true }
        return false
    }

    public var message: String? {
        if case .broken(let msg, _) = self { return msg }
        return nil
    }
}

/// User-visible warning surfaced when a chosen AI provider fails or falls back to the tiny on-device model.
public struct AIHealthAlert: Equatable, Sendable {
    public var providerName: String
    public var detail: String
    public var fellBackToOnDevice: Bool
    public var timestamp: Date

    public init(providerName: String, detail: String, fellBackToOnDevice: Bool, timestamp: Date = Date()) {
        self.providerName = providerName
        self.detail = detail
        self.fellBackToOnDevice = fellBackToOnDevice
        self.timestamp = timestamp
    }

    public var summary: String {
        if fellBackToOnDevice {
            return "\(providerName) failed (\(detail)) — used the smaller on-device model instead."
        }
        return "\(providerName) connection broken: \(detail)"
    }
}

/// Thread-safe singleton tracking real-time health for every AI provider and active failure/fallback alerts.
public final class AIConnectionHealth: @unchecked Sendable {
    public static let shared = AIConnectionHealth()
    public static let didChangeNotification = Notification.Name("WoozyMailAIHealthChanged")

    private let lock = NSLock()
    private var states: [String: AIProviderHealthState] = [:]
    private var alert: AIHealthAlert?

    public init() {}

    public func state(for id: String) -> AIProviderHealthState? {
        lock.withLock { states[id.lowercased()] }
    }

    public var allStates: [String: AIProviderHealthState] {
        lock.withLock { states }
    }

    public var activeAlert: AIHealthAlert? {
        lock.withLock { alert }
    }

    public func recordSuccess(id: String, providerName: String, latencyMs: Int? = nil, at date: Date = Date()) {
        lock.withLock {
            states[id.lowercased()] = .healthy(latencyMs: latencyMs, at: date)
            if let existing = alert, existing.providerName.caseInsensitiveCompare(providerName) == .orderedSame {
                alert = nil
            }
        }
        postChange()
    }

    public func recordFailure(
        id: String,
        providerName: String,
        message: String,
        fellBackToOnDevice: Bool = false,
        at date: Date = Date()
    ) {
        let clean = Self.cleanMessage(message)
        lock.withLock {
            states[id.lowercased()] = .broken(message: clean, at: date)
            alert = AIHealthAlert(
                providerName: providerName,
                detail: clean,
                fellBackToOnDevice: fellBackToOnDevice,
                timestamp: date
            )
        }
        postChange()
    }

    public func dismissAlert() {
        lock.withLock { alert = nil }
        postChange()
    }

    public func clear(id: String) {
        lock.withLock { _ = states.removeValue(forKey: id.lowercased()) }
        postChange()
    }

    public func resetForTests() {
        lock.withLock {
            states.removeAll()
            alert = nil
        }
    }

    private func postChange() {
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
    }

    private static func cleanMessage(_ raw: String) -> String {
        let trimmed = raw
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count <= 180 { return trimmed }
        return String(trimmed.prefix(177)) + "…"
    }
}
