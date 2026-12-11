// Where IMAP/SMTP app passwords live: a generic-password item in the macOS Keychain or Windows Credential Manager in the app, an in-memory store in tests. Never a file, a log or an error.
import Foundation
#if canImport(Security)
import Security
#elseif os(Windows)
import CWinSecurity
import WinSDK
#endif
import WoozyMailCore

/// One password per mailbox, keyed by the lowercased email address.
public protocol PasswordStore: Sendable {
    func password(for email: String) throws -> String?
    func setPassword(_ password: String, for email: String) throws
    func removePassword(for email: String) throws
}

#if canImport(Security)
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

public typealias PlatformPasswordStore = KeychainPasswordStore
#elseif os(Windows)
/// Generic credentials in Windows Credential Manager (DPAPI-encrypted, local-machine only):
/// target name "\(service):\(email.lowercased())", never written to disk, logs, or errors.
public struct WindowsCredentialPasswordStore: PasswordStore {
    public static let defaultService = "Woozy Mail IMAP"
    /// Hard Win32 limit from wincred.h (`CRED_MAX_CREDENTIAL_BLOB_SIZE = 5 * 512`).
    private static let maxBlobBytes = 2_560
    public let service: String

    public init(service: String = WindowsCredentialPasswordStore.defaultService) { self.service = service }

    private func targetName(for email: String) -> String {
        "\(service):\(email.lowercased())"
    }

    public func password(for email: String) throws -> String? {
        let targetW: [WCHAR] = Array(targetName(for: email).utf16) + [0]
        var credPtr: UnsafeMutablePointer<CREDENTIALW>? = nil
        let ok: Bool = targetW.withUnsafeBufferPointer { ptr in
            CredReadW(ptr.baseAddress, DWORD(CRED_TYPE_GENERIC), 0, &credPtr)
        }
        if !ok {
            let code = GetLastError()
            if code == DWORD(ERROR_NOT_FOUND) { return nil }
            throw credentialError(code, "read")
        }
        guard let cred = credPtr else { return nil }
        defer { CredFree(cred) }
        let size = Int(cred.pointee.CredentialBlobSize)
        guard size > 0, let blob = cred.pointee.CredentialBlob else { return "" }
        var bytes = [UInt8](repeating: 0, count: size)
        defer { Self.wipe(&bytes) }
        bytes.withUnsafeMutableBufferPointer { dst in
            guard let dstBase = dst.baseAddress else { return }
            dstBase.update(from: blob, count: size)
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    public func setPassword(_ password: String, for email: String) throws {
        let account = email.lowercased()
        var bytes = Array(password.utf8)
        defer { Self.wipe(&bytes) }
        guard bytes.count <= Self.maxBlobBytes else {
            throw MailError("Could not save the mail password in Windows Credential Manager: the password is too long.")
        }
        var targetW: [WCHAR] = Array(targetName(for: email).utf16) + [0]
        var userW: [WCHAR] = Array(account.utf16) + [0]
        var commentW: [WCHAR] = Array(String("\(service) (\(account))".prefix(255)).utf16) + [0]
        let ok: Bool = targetW.withUnsafeMutableBufferPointer { tPtr in
            userW.withUnsafeMutableBufferPointer { uPtr in
                commentW.withUnsafeMutableBufferPointer { cPtr in
                    bytes.withUnsafeMutableBufferPointer { bPtr in
                        var cred = CREDENTIALW()
                        cred.Flags = 0
                        cred.Type = DWORD(CRED_TYPE_GENERIC)
                        cred.TargetName = tPtr.baseAddress
                        cred.Comment = cPtr.baseAddress
                        cred.CredentialBlobSize = DWORD(bPtr.count)
                        cred.CredentialBlob = bPtr.count > 0 ? bPtr.baseAddress : nil
                        // Local-machine DPAPI persistence only (never roaming enterprise credentials).
                        cred.Persist = DWORD(CRED_PERSIST_LOCAL_MACHINE)
                        cred.UserName = uPtr.baseAddress
                        return CredWriteW(&cred, 0)
                    }
                }
            }
        }
        if !ok {
            let code = GetLastError()
            throw credentialError(code, "save")
        }
    }

    public func removePassword(for email: String) throws {
        let targetW: [WCHAR] = Array(targetName(for: email).utf16) + [0]
        let ok: Bool = targetW.withUnsafeBufferPointer { ptr in
            CredDeleteW(ptr.baseAddress, DWORD(CRED_TYPE_GENERIC), 0)
        }
        if !ok {
            let code = GetLastError()
            guard code == DWORD(ERROR_NOT_FOUND) else { throw credentialError(code, "remove") }
        }
    }

    /// Redacted Windows error text. Never includes the target, account, or password.
    private func credentialError(_ code: DWORD, _ verb: String) -> MailError {
        var buffer = [WCHAR](repeating: 0, count: 512)
        let length = buffer.withUnsafeMutableBufferPointer { ptr in
            FormatMessageW(
                DWORD(FORMAT_MESSAGE_FROM_SYSTEM | FORMAT_MESSAGE_IGNORE_INSERTS),
                nil,
                code,
                0,
                ptr.baseAddress,
                DWORD(ptr.count),
                nil
            )
        }
        let text: String
        if length > 0 {
            let raw = String(decoding: buffer.prefix(Int(length)), as: UTF16.self)
                .replacingOccurrences(of: "\r\n", with: " ")
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            text = raw.isEmpty ? "error \(code)" : raw
        } else {
            text = "error \(code)"
        }
        return MailError("Could not \(verb) the mail password in Windows Credential Manager: \(text)")
    }

    @inline(never)
    private static func wipe(_ bytes: inout [UInt8]) {
        guard !bytes.isEmpty else { return }
        bytes.withUnsafeMutableBytes { raw in
            _ = raw.initializeMemory(as: UInt8.self, repeating: 0)
        }
        FlushProcessWriteBuffers()
    }
}

public typealias PlatformPasswordStore = WindowsCredentialPasswordStore
#endif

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
