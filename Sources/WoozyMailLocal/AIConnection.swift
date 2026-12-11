// Multi-provider AI connection models, OS credential storage (macOS Keychain / Windows Credential Manager), and atomic local config persistence (Mac + Windows ready).
import Foundation
#if canImport(Security)
import Security
#elseif os(Windows)
import CWinSecurity
import WinSDK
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
        case .anthropic: "Direct Claude API · fast Haiku & Sonnet"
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

    /// Validates that remote endpoints use HTTPS (plaintext HTTP is only permitted for loopback localhost/127.0.0.1/::1),
    /// and rejects embedded credentials (`user:pass@`), query strings (`?api_key=...`), fragments, and wildcard bind hosts.
    public static func validatedBaseURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              let host = components.host?.lowercased(), !host.isEmpty else { return nil }
        guard components.user == nil,
              components.password == nil,
              components.query == nil,
              components.fragment == nil else {
            return nil
        }
        let cleanHost = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if cleanHost == "0.0.0.0" || cleanHost == "::" { return nil }
        guard let url = components.url else { return nil }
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

/// Secret storage for AI API keys (macOS Keychain, Windows Credential Manager, or in-memory in tests). Never logged or written to JSON.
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

/// Zero-file chunking protocol for Windows Credential Manager (`CRED_MAX_CREDENTIAL_BLOB_SIZE` = 2560 bytes),
/// supporting both short API keys (single entry) and longer proxy bearer JWTs (chunked safely without torn writes).
/// Kept platform-independent so unit tests can verify every edge case on macOS as well as Windows.
enum AICredentialChunking {
    static let singleEntryLimit = 2560
    static let chunkSize = 2048
    static let maxChunks = 16
    static let maxTrailingCleanup = 64
    static let manifestPrefix = Array("WZM1:".utf8)

    static func targetName(service: String, connectionID: String) -> String {
        "\(service):\(connectionID.lowercased())"
    }

    static func chunkTarget(base: String, index: Int) -> String {
        "\(base)#\(index)"
    }

    static func userName(for connectionID: String) -> String {
        String(connectionID.lowercased().prefix(512))
    }

    static func comment(service: String, connectionID: String) -> String {
        String("\(service) (\(connectionID.lowercased()))".prefix(255))
    }

    static func read(baseTarget: String, readEntry: (String) throws -> [UInt8]?) throws -> String? {
        guard var base = try readEntry(baseTarget) else { return nil }
        defer { wipeBytes(&base) }
        guard base.starts(with: manifestPrefix) else {
            let value = String(decoding: base, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty ? nil : value
        }
        let countText = String(decoding: base.dropFirst(manifestPrefix.count), as: UTF8.self)
        guard let count = Int(countText), (1...maxChunks).contains(count) else {
            throw MailError("Could not read the AI API key in Windows Credential Manager: stored credential is damaged.")
        }
        var combined: [UInt8] = []
        combined.reserveCapacity(count * chunkSize)
        defer { wipeBytes(&combined) }
        for index in 1...count {
            guard var chunk = try readEntry(chunkTarget(base: baseTarget, index: index)) else {
                throw MailError("Could not read the AI API key in Windows Credential Manager: incomplete credential.")
            }
            defer { wipeBytes(&chunk) }
            combined.append(contentsOf: chunk)
        }
        let value = String(decoding: combined, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    static func write(key: String, baseTarget: String,
                      writeEntry: (String, [UInt8]) throws -> Void,
                      deleteEntry: (String) throws -> Bool) throws {
        let clean = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty {
            try remove(baseTarget: baseTarget, deleteEntry: deleteEntry)
            return
        }
        var utf8 = Array(clean.utf8)
        defer { wipeBytes(&utf8) }
        if utf8.count <= singleEntryLimit && !utf8.starts(with: manifestPrefix) {
            try writeEntry(baseTarget, utf8)
            try deleteTrailingChunks(baseTarget: baseTarget, startingAt: 1, deleteEntry: deleteEntry)
            return
        }
        let chunkCount = max(1, (utf8.count + chunkSize - 1) / chunkSize)
        guard chunkCount <= maxChunks else {
            throw MailError("Could not save the AI API key in Windows Credential Manager: credential is too large.")
        }
        // Write every chunk before updating the manifest at `baseTarget` so a crash mid-write never leaves a torn commit.
        for index in 0..<chunkCount {
            let start = index * chunkSize
            let end = min(start + chunkSize, utf8.count)
            var slice = Array(utf8[start..<end])
            defer { wipeBytes(&slice) }
            try writeEntry(chunkTarget(base: baseTarget, index: index + 1), slice)
        }
        let manifest = Array("WZM1:\(chunkCount)".utf8)
        try writeEntry(baseTarget, manifest)
        try deleteTrailingChunks(baseTarget: baseTarget, startingAt: chunkCount + 1, deleteEntry: deleteEntry)
    }

    static func remove(baseTarget: String, deleteEntry: (String) throws -> Bool) throws {
        _ = try deleteEntry(baseTarget)
        try deleteTrailingChunks(baseTarget: baseTarget, startingAt: 1, deleteEntry: deleteEntry)
    }

    private static func deleteTrailingChunks(baseTarget: String, startingAt start: Int,
                                             deleteEntry: (String) throws -> Bool) throws {
        guard start <= maxTrailingCleanup else { return }
        for index in start...maxTrailingCleanup {
            if try !deleteEntry(chunkTarget(base: baseTarget, index: index)) {
                break
            }
        }
    }

    /// Best-effort volatile zeroing of in-memory API key bytes before deallocation.
    @inline(never)
    static func wipeBytes(_ bytes: inout [UInt8]) {
        guard !bytes.isEmpty else { return }
        #if os(Windows)
        bytes.withUnsafeMutableBytes { raw in
            _ = raw.initializeMemory(as: UInt8.self, repeating: 0)
        }
        FlushProcessWriteBuffers()
        #elseif canImport(Darwin)
        bytes.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            _ = memset_s(base, raw.count, 0, raw.count)
        }
        #else
        for i in bytes.indices { bytes[i] = 0 }
        #endif
    }
}

#if os(Windows)
/// Stores AI API keys as DPAPI-protected generic credentials in Windows Credential Manager (local-machine only),
/// under target `"\(service):\(connectionID.lowercased())"`, with automatic chunking above 2560 bytes.
public struct WindowsCredentialAIKeyStore: AIKeyStore {
    public static let defaultService = "Woozy Mail AI"
    public let service: String

    public init(service: String = WindowsCredentialAIKeyStore.defaultService) {
        self.service = service
    }

    public func apiKey(for connectionID: String) throws -> String? {
        let base = AICredentialChunking.targetName(service: service, connectionID: connectionID)
        return try AICredentialChunking.read(baseTarget: base) { target in
            try readSingle(target: target)
        }
    }

    public func setAPIKey(_ key: String, for connectionID: String) throws {
        let base = AICredentialChunking.targetName(service: service, connectionID: connectionID)
        let user = AICredentialChunking.userName(for: connectionID)
        let comment = AICredentialChunking.comment(service: service, connectionID: connectionID)
        try AICredentialChunking.write(
            key: key,
            baseTarget: base,
            writeEntry: { target, bytes in
                try writeSingle(target: target, user: user, comment: comment, bytes: bytes)
            },
            deleteEntry: { target in
                try deleteSingle(target: target)
            }
        )
    }

    public func removeAPIKey(for connectionID: String) throws {
        let base = AICredentialChunking.targetName(service: service, connectionID: connectionID)
        try AICredentialChunking.remove(baseTarget: base) { target in
            try deleteSingle(target: target)
        }
    }

    private func readSingle(target: String) throws -> [UInt8]? {
        let targetW: [WCHAR] = Array(target.utf16) + [0]
        var credPtr: PCREDENTIALW?
        let ok: Bool = targetW.withUnsafeBufferPointer { ptr in
            CredReadW(ptr.baseAddress, DWORD(CRED_TYPE_GENERIC), 0, &credPtr)
        }
        if !ok {
            let code = GetLastError()
            if code == DWORD(ERROR_NOT_FOUND) { return nil }
            throw winCredError(code, verb: "read")
        }
        guard let cred = credPtr else { return nil }
        defer { CredFree(cred) }
        let size = Int(cred.pointee.CredentialBlobSize)
        guard size > 0, let blob = cred.pointee.CredentialBlob else { return [] }
        return Array(UnsafeBufferPointer(start: blob, count: size))
    }

    private func writeSingle(target: String, user: String, comment: String, bytes: [UInt8]) throws {
        var targetW: [WCHAR] = Array(target.utf16) + [0]
        var userW: [WCHAR] = Array(user.utf16) + [0]
        var commentW: [WCHAR] = Array(comment.utf16) + [0]
        var payload = bytes
        defer { AICredentialChunking.wipeBytes(&payload) }
        let ok: Bool = targetW.withUnsafeMutableBufferPointer { tPtr in
            userW.withUnsafeMutableBufferPointer { uPtr in
                commentW.withUnsafeMutableBufferPointer { cPtr in
                    payload.withUnsafeMutableBufferPointer { bPtr in
                        var cred = CREDENTIALW()
                        cred.Flags = 0
                        cred.Type = DWORD(CRED_TYPE_GENERIC)
                        cred.TargetName = tPtr.baseAddress
                        cred.UserName = uPtr.baseAddress
                        cred.Comment = cPtr.baseAddress
                        // Local-machine DPAPI persistence only (never roams across domain profiles, matching macOS ThisDeviceOnly).
                        cred.Persist = DWORD(CRED_PERSIST_LOCAL_MACHINE)
                        cred.CredentialBlobSize = DWORD(bPtr.count)
                        cred.CredentialBlob = bPtr.count > 0 ? bPtr.baseAddress : nil
                        return CredWriteW(&cred, 0)
                    }
                }
            }
        }
        if !ok {
            let code = GetLastError()
            throw winCredError(code, verb: "save")
        }
    }

    /// Returns true if an entry existed and was deleted, false if it was not found.
    private func deleteSingle(target: String) throws -> Bool {
        let targetW: [WCHAR] = Array(target.utf16) + [0]
        let ok: Bool = targetW.withUnsafeBufferPointer { ptr in
            CredDeleteW(ptr.baseAddress, DWORD(CRED_TYPE_GENERIC), 0)
        }
        if ok { return true }
        let code = GetLastError()
        if code == DWORD(ERROR_NOT_FOUND) { return false }
        throw winCredError(code, verb: "remove")
    }

    private func winCredError(_ code: DWORD, verb: String) -> MailError {
        var rawBuffer: LPWSTR?
        let flags = DWORD(FORMAT_MESSAGE_ALLOCATE_BUFFER | FORMAT_MESSAGE_FROM_SYSTEM | FORMAT_MESSAGE_IGNORE_INSERTS)
        let length = withUnsafeMutablePointer(to: &rawBuffer) { ptr -> DWORD in
            ptr.withMemoryRebound(to: WCHAR.self, capacity: 1) { wptr in
                FormatMessageW(flags, nil, code, 0, wptr, 0, nil)
            }
        }
        let text: String
        if length > 0, let buffer = rawBuffer {
            defer { LocalFree(buffer) }
            let decoded = String(decoding: UnsafeBufferPointer(start: buffer, count: Int(length)), as: UTF16.self)
                .split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            text = decoded.isEmpty ? "error \(code)" : decoded
        } else {
            text = "error \(code)"
        }
        // Never include target name, connection ID, or API key bytes in error messages.
        return MailError("Could not \(verb) the AI API key in Windows Credential Manager: \(text)")
    }
}
#endif

/// The platform-native OS AI API key store (`KeychainAIKeyStore` on macOS, `WindowsCredentialAIKeyStore` on Windows).
#if canImport(Security)
public typealias PlatformAIKeyStore = KeychainAIKeyStore
#elseif os(Windows)
public typealias PlatformAIKeyStore = WindowsCredentialAIKeyStore
#else
public typealias PlatformAIKeyStore = InMemoryAIKeyStore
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
        guard FileManager.default.fileExists(atPath: url.nativeFilePath),
              let data = try? Data(contentsOf: url), !data.isEmpty else { return nil }
        return try? JSONDecoder().decode(AIRoutingConfig.self, from: data)
    }

    private static func writePrivately(_ config: AIRoutingConfig, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(config)
        let folder = url.deletingLastPathComponent()
        #if os(Windows)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try writeAtomicallyWindows(data, to: url)
        #else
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
        #endif
    }

    #if os(Windows)
    /// Writes to a sibling temporary file via `CreateFileW` + `FlushFileBuffers` and atomically replaces `destination`
    /// via `MoveFileExW`, retrying briefly on `ERROR_SHARING_VIOLATION` / `ERROR_ACCESS_DENIED` without leaving `.dat.nosync*`.
    private static func writeAtomicallyWindows(_ data: Data, to destination: URL) throws {
        let temp = destination.deletingLastPathComponent().appendingPathComponent(".\(destination.lastPathComponent).\(UUID().uuidString).tmp")
        let tempW: [WCHAR] = Array(temp.nativeFilePath.replacingOccurrences(of: "/", with: "\\").utf16) + [0]
        let destW: [WCHAR] = Array(destination.nativeFilePath.replacingOccurrences(of: "/", with: "\\").utf16) + [0]

        let created: HANDLE? = tempW.withUnsafeBufferPointer { ptr in
            CreateFileW(
                ptr.baseAddress,
                DWORD(GENERIC_WRITE),
                0,
                nil,
                DWORD(CREATE_NEW),
                DWORD(FILE_ATTRIBUTE_NORMAL),
                nil
            )
        }
        guard let handle = created, handle != INVALID_HANDLE_VALUE else {
            throw MailError("Could not create \(destination.lastPathComponent) (Win32 error \(GetLastError())).")
        }

        var writeOK = true
        if !data.isEmpty {
            data.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { writeOK = false; return }
                var offset = 0
                while offset < raw.count {
                    let chunk = min(raw.count - offset, 64 * 1024)
                    var written: DWORD = 0
                    let ok = WriteFile(handle, base.advanced(by: offset), DWORD(chunk), &written, nil)
                    if !ok || written == 0 { writeOK = false; return }
                    offset += Int(written)
                }
            }
        }
        if writeOK { _ = FlushFileBuffers(handle) }
        CloseHandle(handle)

        guard writeOK else {
            tempW.withUnsafeBufferPointer { _ = DeleteFileW($0.baseAddress) }
            throw MailError("Could not write \(destination.lastPathComponent).")
        }

        let moveFlags = DWORD(MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)
        var lastError: DWORD = 0
        for attempt in 0..<6 {
            let moved: Bool = tempW.withUnsafeBufferPointer { src in
                destW.withUnsafeBufferPointer { dst in
                    MoveFileExW(src.baseAddress, dst.baseAddress, moveFlags)
                }
            }
            if moved { return }
            lastError = GetLastError()
            if (lastError == DWORD(ERROR_SHARING_VIOLATION) || lastError == DWORD(ERROR_ACCESS_DENIED)) && attempt < 5 {
                Thread.sleep(forTimeInterval: 0.025 * Double(attempt + 1))
                continue
            }
            break
        }
        tempW.withUnsafeBufferPointer { _ = DeleteFileW($0.baseAddress) }
        throw MailError("Could not save \(destination.lastPathComponent) (Win32 error \(lastError)).")
    }
    #endif
}
