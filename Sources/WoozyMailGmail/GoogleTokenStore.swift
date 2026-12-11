// Where Google OAuth refresh tokens live: macOS login Keychain or Windows Credential Manager in the app, an in-memory store in tests. Tokens never touch disk files or logs.
import Foundation
#if canImport(Security)
import Security
#elseif os(Windows)
import CWinSecurity
import WinSDK
#endif
import WoozyMailCore

/// Holds one Google refresh token per mailbox, keyed by the lowercased email address.
public protocol GoogleTokenStore: Sendable {
    func refreshToken(for email: String) throws -> String?
    func setRefreshToken(_ token: String, for email: String) throws
    func removeRefreshToken(for email: String) throws
    /// Every lowercased email address that currently has a stored Google refresh token.
    func signedInEmails() -> [String]
}

#if canImport(Security)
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
            if status != errSecSuccess {
                // Ad-hoc / rebuilt binaries have a new CDHash whose ACL can reject SecItemUpdate on an older item.
                // Replacing the item refreshes its ACL and accessibility attributes under the current binary.
                _ = SecItemDelete(query(email) as CFDictionary)
                status = SecItemAdd(add as CFDictionary, nil)
            }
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
        let emails = items.compactMap { ($0[kSecAttrAccount as String] as? String)?.lowercased() }.filter { $0.contains("@") }
        return Array(Set(emails)).sorted()
    }

    private func keychainError(_ status: OSStatus, _ verb: String) -> MailError {
        let text = SecCopyErrorMessageString(status, nil) as String? ?? "error \(status)"
        return MailError("Could not \(verb) the Google sign-in in the Keychain: \(text)")
    }
}
#endif

/// Zero-file chunking protocol for Windows Credential Manager (`CRED_MAX_CREDENTIAL_BLOB_SIZE` = 2560 bytes),
/// supporting arbitrarily large Google OAuth refresh token / JSON payloads safely without touching disk.
/// Kept platform-independent so unit tests can verify every edge case on macOS as well as Windows.
enum GoogleCredentialChunking {
    static let singleEntryLimit = 2560
    static let chunkSize = 2048
    static let maxChunks = 16
    static let maxTrailingCleanup = 64
    static let manifestPrefix = Array("WZM1:".utf8)

    static func targetName(service: String, email: String) -> String {
        "\(service):\(email.lowercased())"
    }

    static func chunkTarget(base: String, index: Int) -> String {
        "\(base)#\(index)"
    }

    static func userName(for email: String) -> String {
        String(email.lowercased().prefix(512))
    }

    static func comment(for email: String) -> String {
        String("Woozy Mail Google sign-in (\(email.lowercased()))".prefix(255))
    }

    /// Extracts sorted, deduplicated lowercased emails from Credential Manager target names matching `"\(service):*"`,
    /// ignoring chunk entries (`...#1`, `...#2`, etc.) and unrelated services.
    static func extractSignedInEmails(service: String, targetNames: [String]) -> [String] {
        let prefix = "\(service):"
        var seen = Set<String>()
        var emails: [String] = []
        for target in targetNames {
            guard target.hasPrefix(prefix) else { continue }
            let remainder = String(target.dropFirst(prefix.count))
            guard let atIndex = remainder.lastIndex(of: "@") else { continue }
            let domain = remainder[remainder.index(after: atIndex)...]
            // Chunk targets append "#<index>" after the domain; skip them so only base entries are reported.
            guard !domain.isEmpty, !domain.contains("#") else { continue }
            let normalized = remainder.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !normalized.isEmpty, seen.insert(normalized).inserted else { continue }
            emails.append(normalized)
        }
        return emails.sorted()
    }

    static func read(baseTarget: String, readEntry: (String) throws -> [UInt8]?) throws -> String? {
        guard var base = try readEntry(baseTarget) else { return nil }
        defer { wipeBytes(&base) }
        guard base.starts(with: manifestPrefix) else {
            guard let decoded = String(bytes: base, encoding: .utf8) else {
                throw MailError("Could not read the Google sign-in in Windows Credential Manager: stored credential is damaged.")
            }
            return decoded
        }
        let countText = String(decoding: base.dropFirst(manifestPrefix.count), as: UTF8.self)
        guard let count = Int(countText), (1...maxChunks).contains(count) else {
            throw MailError("Could not read the Google sign-in in Windows Credential Manager: stored credential is damaged.")
        }
        var combined: [UInt8] = []
        combined.reserveCapacity(count * chunkSize)
        defer { wipeBytes(&combined) }
        for index in 1...count {
            guard var chunk = try readEntry(chunkTarget(base: baseTarget, index: index)) else {
                throw MailError("Could not read the Google sign-in in Windows Credential Manager: incomplete credential.")
            }
            defer { wipeBytes(&chunk) }
            combined.append(contentsOf: chunk)
        }
        guard let decoded = String(bytes: combined, encoding: .utf8) else {
            throw MailError("Could not read the Google sign-in in Windows Credential Manager: stored credential is damaged.")
        }
        return decoded
    }

    static func write(
        token: String,
        baseTarget: String,
        writeEntry: (String, [UInt8]) throws -> Void,
        deleteEntry: (String) throws -> Bool
    ) throws {
        var utf8 = Array(token.utf8)
        defer { wipeBytes(&utf8) }
        if utf8.count <= singleEntryLimit && !utf8.starts(with: manifestPrefix) {
            try writeEntry(baseTarget, utf8)
            try deleteTrailingChunks(baseTarget: baseTarget, startingAt: 1, deleteEntry: deleteEntry)
            return
        }
        let chunkCount = max(1, (utf8.count + chunkSize - 1) / chunkSize)
        guard chunkCount <= maxChunks else {
            throw MailError("Could not save the Google sign-in in Windows Credential Manager: credential is too large.")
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

    private static func deleteTrailingChunks(
        baseTarget: String,
        startingAt start: Int,
        deleteEntry: (String) throws -> Bool
    ) throws {
        guard start <= maxTrailingCleanup else { return }
        for index in start...maxTrailingCleanup {
            if try !deleteEntry(chunkTarget(base: baseTarget, index: index)) {
                break
            }
        }
    }

    /// Best-effort volatile zeroing of in-memory token bytes before deallocation.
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
/// Generic credentials in Windows Credential Manager (DPAPI user-scoped, local-machine persistence),
/// target name `"\(service):\(email.lowercased())"`, storing UTF-8 token bytes with automatic chunking above 2560 bytes.
public struct WindowsCredentialGoogleTokenStore: GoogleTokenStore {
    public static let defaultService = "com.woozy.mail.google"
    public let service: String

    public init(service: String = defaultService) {
        self.service = service
    }

    public func refreshToken(for email: String) throws -> String? {
        let base = GoogleCredentialChunking.targetName(service: service, email: email)
        return try GoogleCredentialChunking.read(baseTarget: base) { target in
            try readSingle(target: target)
        }
    }

    public func setRefreshToken(_ token: String, for email: String) throws {
        let base = GoogleCredentialChunking.targetName(service: service, email: email)
        let user = GoogleCredentialChunking.userName(for: email)
        let comment = GoogleCredentialChunking.comment(for: email)
        try GoogleCredentialChunking.write(
            token: token,
            baseTarget: base,
            writeEntry: { target, bytes in
                try writeSingle(target: target, user: user, comment: comment, bytes: bytes)
            },
            deleteEntry: { target in
                try deleteSingle(target: target)
            }
        )
    }

    public func removeRefreshToken(for email: String) throws {
        let base = GoogleCredentialChunking.targetName(service: service, email: email)
        try GoogleCredentialChunking.remove(baseTarget: base) { target in
            try deleteSingle(target: target)
        }
    }

    public func signedInEmails() -> [String] {
        let filterW: [WCHAR] = Array("\(service):*".utf16) + [0]
        var count: DWORD = 0
        var credsPtr: UnsafeMutablePointer<PCREDENTIALW?>?
        let ok: Bool = filterW.withUnsafeBufferPointer { ptr in
            CredEnumerateW(ptr.baseAddress, 0, &count, &credsPtr)
        }
        guard ok, let creds = credsPtr else { return [] }
        defer { CredFree(creds) }
        var targets: [String] = []
        targets.reserveCapacity(Int(count))
        for i in 0..<Int(count) {
            if let entry = creds[i], let namePtr = entry.pointee.TargetName {
                targets.append(String(decodingCString: namePtr, as: UTF16.self))
            }
        }
        return GoogleCredentialChunking.extractSignedInEmails(service: service, targetNames: targets)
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
        defer { GoogleCredentialChunking.wipeBytes(&payload) }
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
        // Never include target name, account, or token bytes in error messages.
        return MailError("Could not \(verb) the Google sign-in in Windows Credential Manager: \(text)")
    }
}
#endif

/// The platform-native OS credential store (`KeychainGoogleTokenStore` on macOS, `WindowsCredentialGoogleTokenStore` on Windows).
#if canImport(Security)
public typealias PlatformGoogleTokenStore = KeychainGoogleTokenStore
#elseif os(Windows)
public typealias PlatformGoogleTokenStore = WindowsCredentialGoogleTokenStore
#else
public typealias PlatformGoogleTokenStore = InMemoryGoogleTokenStore
#endif

/// For tests and previews. Lives only as long as the process.
public final class InMemoryGoogleTokenStore: GoogleTokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: [String: String]

    public init(_ tokens: [String: String] = [:]) {
        self.tokens = Dictionary(tokens.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { a, _ in a })
    }

    public convenience init(service _: String) {
        self.init([:])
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
