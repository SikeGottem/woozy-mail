// Multi-provider AI connection models, Keychain API key storage, and atomic local config persistence (Mac + Windows ready).
import Foundation
#if canImport(Security)
import Security
#endif
import WoozyMailCore

/// Any direct HTTP or local-server AI provider Woozy Mail can connect to (works on both macOS and Windows).
public enum AIProviderKind: String, Codable, CaseIterable, Hashable, Identifiable, Sendable {
    case gemini
    case groq
    case jev
    case openAI
    case anthropic
    case openRouter
    case ollama
    case customOpenAI

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .gemini: "Google Gemini"
        case .groq: "Groq (Fast Free)"
        case .jev: "Jev (TypeSafe AI)"
        case .openAI: "OpenAI"
        case .anthropic: "Anthropic API"
        case .openRouter: "OpenRouter"
        case .ollama: "Ollama (Local)"
        case .customOpenAI: "Custom / Proxy"
        }
    }

    public var tagline: String {
        switch self {
        case .gemini: "Continue with Google · 1M context · fast scanner"
        case .groq: "Free tier · ~150ms Jev-like speed"
        case .jev: "System 1 sorter · $0.042/1M · calibrated"
        case .openAI: "Fast nano/mini scanning & crisp replies"
        case .anthropic: "Direct Claude API · works on Windows"
        case .openRouter: "One key for 100+ free & top models"
        case .ollama: "100% private local models · $0 forever"
        case .customOpenAI: "Antigravity proxy, LM Studio, LiteLLM"
        }
    }

    public var costBadge: String {
        switch self {
        case .gemini: "Google login"
        case .groq: "Free tier"
        case .ollama: "$0 Local"
        case .jev: "$0.04/1M"
        case .openRouter: "Free + paid"
        case .openAI, .anthropic: "API key"
        case .customOpenAI: "Custom"
        }
    }

    public var supportsWriting: Bool {
        self != .jev
    }

    public var privacyBadge: String {
        switch self {
        case .ollama: "Localhost"
        case .customOpenAI: "Your endpoint"
        case .jev: "Sorter only"
        default: "Your API key"
        }
    }

    public var symbolName: String {
        switch self {
        case .gemini: "sparkles"
        case .groq: "hare"
        case .jev: "slider.horizontal.3"
        case .openAI: "bolt.circle"
        case .anthropic: "wand.and.stars"
        case .openRouter: "arrow.triangle.branch"
        case .ollama: "desktopcomputer"
        case .customOpenAI: "network"
        }
    }

    public var requiresAPIKey: Bool {
        switch self {
        case .ollama, .customOpenAI: false
        case .gemini, .groq, .jev, .openAI, .anthropic, .openRouter: true
        }
    }

    public var defaultBaseURL: String {
        switch self {
        case .gemini: "https://generativelanguage.googleapis.com/v1beta"
        case .groq: "https://api.groq.com/openai/v1"
        case .jev: "https://api.typesafe.ai/v1/systemone"
        case .openAI: "https://api.openai.com/v1"
        case .anthropic: "https://api.anthropic.com/v1"
        case .openRouter: "https://openrouter.ai/api/v1"
        case .ollama: "http://127.0.0.1:11434/v1"
        case .customOpenAI: "http://127.0.0.1:8080/v1"
        }
    }

    /// Recommended ultra-cheap/free fast model for inbox scanning, smart labeling, and auto-sorting.
    public var defaultScannerModel: String {
        switch self {
        case .gemini: "gemini-2.5-flash-lite"
        case .groq: "llama-3.1-8b-instant"
        case .jev: "jev-latest"
        case .openAI: "gpt-4.1-nano"
        case .anthropic: "claude-haiku-4-5"
        case .openRouter: "google/gemini-2.5-flash-lite"
        case .ollama: "qwen3:4b"
        case .customOpenAI: "gemini-2.5-flash-lite"
        }
    }

    /// Recommended model for drafting nuanced replies with full cross-thread context.
    public var defaultWriterModel: String {
        switch self {
        case .gemini: "gemini-2.5-flash"
        case .groq: "llama-3.3-70b-versatile"
        case .jev: "jev-latest"
        case .openAI: "gpt-4.1-mini"
        case .anthropic: "claude-sonnet-4-6"
        case .openRouter: "anthropic/claude-sonnet-4.6"
        case .ollama: "qwen3:8b"
        case .customOpenAI: "gemini-2.5-flash"
        }
    }

    /// Suggested model presets shown as quick-pick chips in Settings.
    public var suggestedModels: [(id: String, label: String, hint: String)] {
        switch self {
        case .gemini:
            [
                ("gemini-2.5-flash-lite", "2.5 Flash-Lite", "Free tier scanner"),
                ("gemini-2.5-flash", "2.5 Flash", "Fast + sharp"),
                ("gemini-2.5-pro", "2.5 Pro", "Deep reasoning"),
            ]
        case .groq:
            [
                ("llama-3.1-8b-instant", "Llama 3.1 8B", "Free · ~150ms"),
                ("llama-3.3-70b-versatile", "Llama 3.3 70B", "Free · sharp writer"),
                ("qwen/qwen3-32b", "Qwen 3 32B", "Balanced"),
            ]
        case .jev:
            [
                ("jev-latest", "Jev Latest", "$0.04/1M · calibrated"),
            ]
        case .openAI:
            [
                ("gpt-4.1-nano", "GPT-4.1 nano", "Cheapest scanner"),
                ("gpt-4.1-mini", "GPT-4.1 mini", "Balanced"),
                ("gpt-4.1", "GPT-4.1", "Top writing"),
            ]
        case .anthropic:
            [
                ("claude-haiku-4-5", "Haiku 4.5", "Fast scanner"),
                ("claude-sonnet-4-6", "Sonnet 4.6", "Best writing"),
            ]
        case .openRouter:
            [
                ("google/gemini-2.5-flash-lite", "Gemini Flash-Lite", "Cheapest"),
                ("openai/gpt-4.1-mini", "GPT-4.1 mini", "Balanced"),
                ("anthropic/claude-sonnet-4.6", "Claude Sonnet", "Best writing"),
            ]
        case .ollama:
            [
                ("qwen3:4b", "Qwen 3 4B", "$0 local fast"),
                ("gemma3:4b", "Gemma 3 4B", "$0 local light"),
                ("llama3.2", "Llama 3.2", "$0 classic"),
            ]
        case .customOpenAI:
            [
                ("gemini-2.5-flash-lite", "Flash-Lite", "Fast scanner"),
                ("gpt-4.1-mini", "GPT-4.1 mini", "Balanced"),
                ("claude-sonnet-4-6", "Sonnet 4.6", "Top writing"),
            ]
        }
    }

    public var isLocalLoopbackDefault: Bool { self == .ollama }
}

/// One configured direct-API or local-HTTP AI connection. Secrets are NEVER stored here (always in `AIKeyStore`).
public struct AIConnection: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var kind: AIProviderKind
    public var name: String
    /// Empty string uses `kind.defaultBaseURL`.
    public var baseURL: String
    /// Fast/cheap model used when this connection scans & auto-sorts emails.
    public var scannerModel: String
    /// Model used when this connection drafts, adjusts, or composes emails.
    public var writerModel: String
    public var enabled: Bool

    public init(
        id: String? = nil,
        kind: AIProviderKind,
        name: String? = nil,
        baseURL: String = "",
        scannerModel: String? = nil,
        writerModel: String? = nil,
        enabled: Bool = false
    ) {
        self.id = id ?? kind.rawValue
        self.kind = kind
        self.name = name ?? kind.displayName
        self.baseURL = baseURL
        self.scannerModel = scannerModel ?? kind.defaultScannerModel
        self.writerModel = writerModel ?? kind.defaultWriterModel
        self.enabled = enabled
    }

    public var effectiveBaseURL: String {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let raw = trimmed.isEmpty ? kind.defaultBaseURL : trimmed
        return raw.hasSuffix("/") ? String(raw.dropLast()) : raw
    }

    /// Validates that remote endpoints use HTTPS (plaintext HTTP is only permitted for loopback localhost/127.0.0.1/::1).
    public static func validatedBaseURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              let host = url.host?.lowercased(), !host.isEmpty else { return nil }
        if scheme == "https" { return url }
        if scheme == "http", isLoopbackHost(host) { return url }
        return nil
    }

    public static func isLoopbackHost(_ host: String) -> Bool {
        let clean = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        return clean == "localhost" || clean == "127.0.0.1" || clean == "::1"
    }
}

/// Which backend handles a role (email scanning/auto-sorting vs reply writing).
public enum AIRoleTarget: Codable, Hashable, Sendable {
    /// Uses the built-in default: Apple Intelligence (or subscription CLI fallback) on Mac; first enabled API connection on non-Apple platforms.
    case automatic
    /// Uses a specific configured direct-API or local-HTTP connection by its `AIConnection.id`.
    case connection(String)
}

/// Full persisted AI routing & feature settings (saved to `~/.woozy-mail/ai-connections.json` with `0600` permissions, zero secrets).
public struct AIRoutingConfig: Codable, Hashable, Sendable {
    public var connections: [AIConnection]
    public var scanner: AIRoleTarget
    public var writer: AIRoleTarget
    /// Automatically applies semantic labels and folds low-importance promo/noise mail when scanned.
    public var smartAutoSort: Bool
    /// Injects compact summaries of recent prior threads with the sender into reply drafting for greater context.
    public var includeCrossThreadContext: Bool

    public init(
        connections: [AIConnection] = AIRoutingConfig.defaultConnections,
        scanner: AIRoleTarget = .automatic,
        writer: AIRoleTarget = .automatic,
        smartAutoSort: Bool = true,
        includeCrossThreadContext: Bool = true
    ) {
        self.connections = connections
        self.scanner = scanner
        self.writer = writer
        self.smartAutoSort = smartAutoSort
        self.includeCrossThreadContext = includeCrossThreadContext
    }

    public static var defaultConnections: [AIConnection] {
        AIProviderKind.allCases.map { AIConnection(kind: $0) }
    }

    public func connection(id: String) -> AIConnection? {
        connections.first { $0.id == id }
    }

    public func enabledConnections() -> [AIConnection] {
        connections.filter(\.enabled)
    }

    /// Ensures every built-in provider kind has a slot so Settings always shows all presets without losing custom entries.
    public func normalized() -> AIRoutingConfig {
        var copy = self
        for kind in AIProviderKind.allCases where !copy.connections.contains(where: { $0.kind == kind }) {
            copy.connections.append(AIConnection(kind: kind))
        }
        return copy
    }
}

/// Secret storage for AI API keys (Keychain on macOS, in-memory in tests). Never logged or written to JSON.
public protocol AIKeyStore: Sendable {
    func apiKey(for connectionID: String) throws -> String?
    func setAPIKey(_ key: String, for connectionID: String) throws
    func removeAPIKey(for connectionID: String) throws
}

#if canImport(Security)
/// Stores AI API keys as generic-password items in the macOS login Keychain under service "Woozy Mail AI".
public struct KeychainAIKeyStore: AIKeyStore {
    public static let defaultService = "Woozy Mail AI"
    public let service: String

    public init(service: String = KeychainAIKeyStore.defaultService) {
        self.service = service
    }

    private func query(_ id: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: id.lowercased(),
        ]
    }

    public func apiKey(for connectionID: String) throws -> String? {
        var q = query(connectionID)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw keychainError(status, "read") }
        let value = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    public func setAPIKey(_ key: String, for connectionID: String) throws {
        let clean = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty {
            try removeAPIKey(for: connectionID)
            return
        }
        let data = Data(clean.utf8)
        var add = query(connectionID)
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        add[kSecAttrLabel as String] = "\(service) (\(connectionID.lowercased()))"
        var status = SecItemAdd(add as CFDictionary, nil)
        if status == errSecDuplicateItem {
            status = SecItemUpdate(query(connectionID) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        }
        guard status == errSecSuccess else { throw keychainError(status, "save") }
    }

    public func removeAPIKey(for connectionID: String) throws {
        let status = SecItemDelete(query(connectionID) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw keychainError(status, "remove") }
    }

    private func keychainError(_ status: OSStatus, _ verb: String) -> MailError {
        let text = SecCopyErrorMessageString(status, nil) as String? ?? "error \(status)"
        return MailError("Could not \(verb) the AI API key in the Keychain: \(text)")
    }
}
#endif

/// In-memory key store for unit tests and previews.
public final class InMemoryAIKeyStore: AIKeyStore, @unchecked Sendable {
    private let lock = NSLock()
    private var keys: [String: String]

    public init(_ keys: [String: String] = [:]) {
        self.keys = Dictionary(keys.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { a, _ in a })
    }

    public func apiKey(for connectionID: String) throws -> String? {
        lock.withLock {
            let v = keys[connectionID.lowercased()]?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (v?.isEmpty == false) ? v : nil
        }
    }

    public func setAPIKey(_ key: String, for connectionID: String) throws {
        let clean = key.trimmingCharacters(in: .whitespacesAndNewlines)
        lock.withLock {
            if clean.isEmpty {
                keys.removeValue(forKey: connectionID.lowercased())
            } else {
                keys[connectionID.lowercased()] = clean
            }
        }
    }

    public func removeAPIKey(for connectionID: String) throws {
        lock.withLock { _ = keys.removeValue(forKey: connectionID.lowercased()) }
    }
}

/// Thread-safe store for `AIRoutingConfig`, shared live between Settings and the running `RoutingEngine`.
public final class AIConfigStore: @unchecked Sendable {
    public static let didChangeNotification = Notification.Name("WoozyMailAIConfigChanged")

    private let lock = NSLock()
    private let url: URL?
    private var config: AIRoutingConfig

    public static func defaultURL(home: URL) -> URL {
        home.appendingPathComponent("ai-connections.json")
    }

    public init(url: URL? = nil, initial: AIRoutingConfig? = nil) {
        self.url = url
        if let initial {
            self.config = initial.normalized()
        } else if let url, let loaded = Self.load(from: url) {
            self.config = loaded.normalized()
        } else {
            self.config = AIRoutingConfig().normalized()
        }
    }

    public var current: AIRoutingConfig {
        lock.withLock { config }
    }

    @discardableResult
    public func save(_ updated: AIRoutingConfig) throws -> AIRoutingConfig {
        let normalized = updated.normalized()
        if let url {
            try Self.writePrivately(normalized, to: url)
        }
        lock.withLock { config = normalized }
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
        return normalized
    }

    private static func load(from url: URL) -> AIRoutingConfig? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(AIRoutingConfig.self, from: data)
    }

    private static func writePrivately(_ config: AIRoutingConfig, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(config)
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let temp = folder.appendingPathComponent(".ai-connections.\(UUID().uuidString).tmp")
        guard FileManager.default.createFile(atPath: temp.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
            throw MailError("Could not create AI configuration file.")
        }
        do {
            let handle = try FileHandle(forWritingTo: temp)
            try handle.write(contentsOf: data)
            try handle.close()
            _ = try FileManager.default.replaceItemAt(url, withItemAt: temp)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            try? FileManager.default.removeItem(at: temp)
            throw error
        }
    }
}
