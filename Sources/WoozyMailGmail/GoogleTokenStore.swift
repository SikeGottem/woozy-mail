// Where Google OAuth refresh tokens live: the macOS login Keychain in the app, an in-memory store in tests. Tokens never touch disk files or logs.
import Foundation
import Security
import WoozyMailCore

/// Holds one Google refresh token per mailbox, keyed by the lowercased email address.
public protocol GoogleTokenStore: Sendable {
    func refreshToken(for email: String) throws -> String?
    func setRefreshToken(_ token: String, for email: String) throws
    func removeRefreshToken(for email: String) throws
    /// Every lowercased email address that currently has a stored Google refresh token.
    func signedInEmails() -> [String]
}

/// Generic-password items in the login keychain, service "com.woozy.mail.google", account = email.
public struct KeychainGoogleTokenStore: GoogleTokenStore {
    public static let defaultService = "com.woozy.mail.google"
    public let service: String

    public init(service: String = defaultService) {
        self.service = service
    }

    private func query(_ email: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: email.lowercased(),
        ]
    }

    public func refreshToken(for email: String) throws -> String? {
        var q = query(email)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw keychainError(status, "read") }
        return String(decoding: data, as: UTF8.self)
    }

    public func setRefreshToken(_ token: String, for email: String) throws {
        let data = Data(token.utf8)
        var add = query(email)
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        add[kSecAttrLabel as String] = "Woozy Mail Google sign-in (\(email.lowercased()))"
        var status = SecItemAdd(add as CFDictionary, nil)
        if status == errSecDuplicateItem {
            status = SecItemUpdate(query(email) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        }
        guard status == errSecSuccess else { throw keychainError(status, "save") }
    }

    public func removeRefreshToken(for email: String) throws {
        let status = SecItemDelete(query(email) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw keychainError(status, "remove") }
    }

    public func signedInEmails() -> [String] {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll,
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        guard status == errSecSuccess, let items = result as? [[String: Any]] else { return [] }
        return items.compactMap { ($0[kSecAttrAccount as String] as? String)?.lowercased() }.filter { $0.contains("@") }
    }

    private func keychainError(_ status: OSStatus, _ verb: String) -> MailError {
        let text = SecCopyErrorMessageString(status, nil) as String? ?? "error \(status)"
        return MailError("Could not \(verb) the Google sign-in in the Keychain: \(text)")
    }
}

/// For tests and previews. Lives only as long as the process.
public final class InMemoryGoogleTokenStore: GoogleTokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: [String: String]

    public init(_ tokens: [String: String] = [:]) {
        self.tokens = Dictionary(tokens.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { a, _ in a })
    }

    public func refreshToken(for email: String) throws -> String? {
        lock.withLock { tokens[email.lowercased()] }
    }

    public func setRefreshToken(_ token: String, for email: String) throws {
        lock.withLock { tokens[email.lowercased()] = token }
    }

    public func removeRefreshToken(for email: String) throws {
        lock.withLock { tokens[email.lowercased()] = nil }
    }

    public func signedInEmails() -> [String] {
        lock.withLock { Array(tokens.keys).sorted() }
    }
}
