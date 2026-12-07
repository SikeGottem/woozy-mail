// Where IMAP/SMTP app passwords live: a generic-password item in the macOS Keychain in the app, an in-memory store in tests. Never a file, a log or an error.
import Foundation
import Security
import WoozyMailCore

/// One password per mailbox, keyed by the lowercased email address.
public protocol PasswordStore: Sendable {
    func password(for email: String) throws -> String?
    func setPassword(_ password: String, for email: String) throws
    func removePassword(for email: String) throws
}

/// Generic-password items in the login keychain: service "Woozy Mail IMAP", account = the lowercased address.
/// Like the Outlook token store it uses the file-based login keychain, since an ad-hoc-signed SwiftPM build has no
/// keychain-access-groups entitlement; macOS may ask to allow access again after a rebuild changes the signature.
public struct KeychainPasswordStore: PasswordStore {
    public static let defaultService = "Woozy Mail IMAP"
    public let service: String

    public init(service: String = KeychainPasswordStore.defaultService) { self.service = service }

    private func query(_ email: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: email.lowercased()]
    }

    public func password(for email: String) throws -> String? {
        var q = query(email)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw keychainError(status, "read") }
        return String(decoding: data, as: UTF8.self)
    }

    public func setPassword(_ password: String, for email: String) throws {
        let data = Data(password.utf8)
        var add = query(email)
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        add[kSecAttrLabel as String] = "\(service) (\(email.lowercased()))"
        var status = SecItemAdd(add as CFDictionary, nil)
        if status == errSecDuplicateItem {
            status = SecItemUpdate(query(email) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        }
        guard status == errSecSuccess else { throw keychainError(status, "save") }
    }

    public func removePassword(for email: String) throws {
        let status = SecItemDelete(query(email) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw keychainError(status, "remove") }
    }

    /// The Keychain's own words for the status. Never anything about the password itself.
    private func keychainError(_ status: OSStatus, _ verb: String) -> MailError {
        let text = SecCopyErrorMessageString(status, nil) as String? ?? "error \(status)"
        return MailError("Could not \(verb) the mail password in the Keychain: \(text)")
    }
}

/// For tests and previews. Lives only as long as the process.
public final class InMemoryPasswordStore: PasswordStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: String]

    public init(_ values: [String: String] = [:]) {
        self.values = Dictionary(values.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { a, _ in a })
    }

    public func password(for email: String) throws -> String? { lock.withLock { values[email.lowercased()] } }
    public func setPassword(_ password: String, for email: String) throws { lock.withLock { values[email.lowercased()] = password } }
    public func removePassword(for email: String) throws { lock.withLock { values[email.lowercased()] = nil } }
}

/// A secret that cannot be printed, dumped or encoded by accident. Only the auth code asks for its value.
struct Secret: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable, Sendable {
    fileprivate let value: String
    init(_ value: String) { self.value = value }
    func reveal() -> String { value }
    var description: String { "<hidden>" }
    var debugDescription: String { "<hidden>" }
    var customMirror: Mirror { Mirror(self, children: []) }
}
