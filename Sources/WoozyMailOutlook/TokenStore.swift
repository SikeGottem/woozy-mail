// Where Outlook refresh tokens live: the macOS Keychain in the app, an in-memory store in tests. Tokens never touch disk files or logs.
import Foundation
import Security
import WoozyMailCore

/// Holds one refresh token per mailbox, keyed by the lowercased email address.
public protocol TokenStore: Sendable {
    func refreshToken(for email: String) throws -> String?
    func setRefreshToken(_ token: String, for email: String) throws
    func removeRefreshToken(for email: String) throws
}

/// Generic-password items in the login keychain, service "com.woozy.mail.outlook", account = email.
///
/// It deliberately does not use the data-protection keychain: an ad-hoc-signed SwiftPM build has no keychain-access-groups
/// entitlement and would fail with -34018. Because each rebuild changes the code signature, macOS may ask to "allow access"
/// again after a rebuild. That is expected.
public struct KeychainTokenStore: TokenStore {
    public let service: String

    public init(service: String = "com.woozy.mail.outlook") { self.service = service }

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
        add[kSecAttrLabel as String] = "Woozy Mail Outlook sign-in (\(email.lowercased()))"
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

    private func keychainError(_ status: OSStatus, _ verb: String) -> MailError {
        let text = SecCopyErrorMessageString(status, nil) as String? ?? "error \(status)"
        return MailError("Could not \(verb) the Outlook sign-in in the Keychain: \(text)")
    }
}

/// For tests and previews. Lives only as long as the process.
public final class InMemoryTokenStore: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: [String: String]

    public init(_ tokens: [String: String] = [:]) {
        self.tokens = Dictionary(tokens.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { a, _ in a })
    }

    public func refreshToken(for email: String) throws -> String? {
        lock.lock(); defer { lock.unlock() }
        return tokens[email.lowercased()]
    }

    public func setRefreshToken(_ token: String, for email: String) throws {
        lock.lock(); defer { lock.unlock() }
        tokens[email.lowercased()] = token
    }

    public func removeRefreshToken(for email: String) throws {
        lock.lock(); defer { lock.unlock() }
        tokens[email.lowercased()] = nil
    }
}
