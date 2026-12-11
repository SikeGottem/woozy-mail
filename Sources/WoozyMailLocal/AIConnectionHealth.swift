// Live AI connection health registry so broken providers or silent fallbacks are always surfaced clearly in the UI.
import Foundation
import WoozyMailCore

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
    public var connectionID: String?
    public var providerName: String
    public var detail: String
    public var fellBackToOnDevice: Bool
    public var timestamp: Date

    public init(
        connectionID: String? = nil,
        providerName: String,
        detail: String,
        fellBackToOnDevice: Bool,
        timestamp: Date = Date()
    ) {
        self.connectionID = connectionID?.lowercased()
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
        let key = id.lowercased()
        lock.withLock {
            states[key] = .healthy(latencyMs: latencyMs, at: date)
            if let existing = alert,
               existing.connectionID == key
                || (existing.connectionID == nil && existing.providerName.caseInsensitiveCompare(providerName) == .orderedSame) {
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
        let key = id.lowercased()
        let clean = Self.cleanMessage(message)
        lock.withLock {
            states[key] = .broken(message: clean, at: date)
            alert = AIHealthAlert(
                connectionID: key,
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
        let key = id.lowercased()
        lock.withLock {
            _ = states.removeValue(forKey: key)
            if let existing = alert, existing.connectionID == key {
                alert = nil
            }
        }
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

    private static let secretPatterns: [(NSRegularExpression, String)] = [
        (try! NSRegularExpression(pattern: #"(?i)\bBearer\s+[A-Za-z0-9._~+/=\-]{8,}"#), "Bearer <redacted>"),
        (try! NSRegularExpression(pattern: #"\b(?:sk-ant-[A-Za-z0-9_\-]{8,}|sk-proj-[A-Za-z0-9_\-]{8,}|sk-or-v1-[A-Za-z0-9_\-]{8,}|sk-[A-Za-z0-9_\-]{16,}|gsk_[A-Za-z0-9_\-]{12,}|AIza[0-9A-Za-z_\-]{20,}|jv_[A-Za-z0-9_\-]{10,})\b"#), "<redacted-key>"),
        (try! NSRegularExpression(pattern: #"(?i)([?&](?:api_?key|key|access_token|refresh_token|token)=)[^&\s"'<>]+"#), "$1<redacted>"),
    ]

    private static func cleanMessage(_ raw: String) -> String {
        var trimmed = raw
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        for (regex, replacement) in secretPatterns {
            let ns = trimmed as NSString
            trimmed = regex.stringByReplacingMatches(in: trimmed, range: NSRange(location: 0, length: ns.length), withTemplate: replacement)
        }
        if trimmed.count <= 180 { return trimmed }
        return String(trimmed.prefix(177)) + "…"
    }
}
