// Reads and writes the "outlook" part of accounts.json in the Woozy Mail home: the app's client id, tenant and Outlook mailboxes.
import Foundation
#if os(Windows)
import WinSDK
#endif
import WoozyMailCore

/// The "outlook" object in accounts.json:
/// `{"outlook": {"clientID": "...", "tenant": "organizations", "accounts": [{"email": "...", "label": "Work"}]}}`
public struct OutlookSettings: Hashable, Sendable {
    public struct Account: Hashable, Sendable {
        public var email: String
        public var label: String
        public var colorIndex: Int?
        public init(email: String, label: String = "Work", colorIndex: Int? = nil) {
            self.email = email; self.label = label; self.colorIndex = colorIndex
        }
    }

    public var clientID: String
    public var tenant: String
    public var accounts: [Account]

    public init(clientID: String, tenant: String = "organizations", accounts: [Account] = []) {
        self.clientID = clientID; self.tenant = tenant; self.accounts = accounts
    }

    /// False until an app registration's client id is filled in.
    public var hasClientID: Bool { !clientID.trimmingCharacters(in: .whitespaces).isEmpty }
}

public enum OutlookAccounts {
    /// `$WOOZY_MAIL_HOME`, else `~/.woozy-mail` (or `%USERPROFILE%\.woozy-mail` on Windows).
    public static func home(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let custom = envValue("WOOZY_MAIL_HOME", in: environment), !custom.isEmpty {
            return URL(fileURLWithPath: custom, isDirectory: true)
        }
        #if os(Windows)
        if let profile = envValue("USERPROFILE", in: environment), !profile.isEmpty {
            return URL(fileURLWithPath: profile, isDirectory: true).appendingPathComponent(".woozy-mail", isDirectory: true)
        }
        #endif
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".woozy-mail", isDirectory: true)
    }

    static func envValue(_ name: String, in environment: [String: String]) -> String? {
        PlatformPaths.environmentValue(name, in: environment)
    }

    public static func file(home: URL) -> URL { home.appendingPathComponent("accounts.json") }

    /// The Outlook mailboxes listed in accounts.json, or none when the file or key is missing or unreadable.
    public static func configured() -> [MailAccount] { configured(home: home()) }

    public static func configured(home: URL) -> [MailAccount] {
        guard let settings = try? load(home: home) else { return [] }
        return settings.accounts.compactMap { entry in
            let email = entry.email.trimmingCharacters(in: .whitespaces)
            guard email.contains("@") else { return nil }
            return MailAccount(email: email, kind: .outlook, label: entry.label.isEmpty ? "Outlook" : entry.label, colorIndex: entry.colorIndex ?? 0)
        }
    }

    /// A sign-in helper for the configured app registration, or nil when no client id is set yet.
    public static func makeAuth(home: URL = home()) -> OutlookAuth? {
        guard let settings = try? load(home: home), settings.hasClientID else { return nil }
        return OutlookAuth(clientID: settings.clientID, tenant: settings.tenant)
    }

    /// The "outlook" key, or nil when the file or the key is not there.
    public static func load(home: URL = home()) throws -> OutlookSettings? {
        let root = try readRoot(file(home: home))
        guard let outlook = root["outlook"] as? [String: Any] else { return nil }
        let accounts = (outlook["accounts"] as? [[String: Any]] ?? []).compactMap { entry -> OutlookSettings.Account? in
            guard let email = entry["email"] as? String else { return nil }
            return OutlookSettings.Account(email: email, label: entry["label"] as? String ?? "Outlook",
                                           colorIndex: jsonInt(entry["colorIndex"]))
        }
        return OutlookSettings(clientID: outlook["clientID"] as? String ?? "",
                               tenant: (outlook["tenant"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "organizations",
                               accounts: accounts)
    }

    /// Writes only the "outlook" key. Other top-level keys, unknown keys inside "outlook", and unknown keys on an account
    /// entry (matched by email) are kept as they were.
    public static func save(_ settings: OutlookSettings, home: URL = home()) throws {
        let url = file(home: home)
        var root = try readRoot(url)
        var outlook = root["outlook"] as? [String: Any] ?? [:]
        let oldEntries = outlook["accounts"] as? [[String: Any]] ?? []
        outlook["clientID"] = settings.clientID
        outlook["tenant"] = settings.tenant
        outlook["accounts"] = settings.accounts.map { account -> [String: Any] in
            var entry = oldEntries.first { ($0["email"] as? String)?.lowercased() == account.email.lowercased() } ?? [:]
            entry["email"] = account.email
            entry["label"] = account.label
            if let colorIndex = account.colorIndex { entry["colorIndex"] = colorIndex } else { entry["colorIndex"] = nil }
            return entry
        }
        root["outlook"] = outlook
        let manager = FileManager.default
        #if os(Windows)
        try manager.createDirectory(at: home, withIntermediateDirectories: true)
        #else
        try manager.createDirectory(at: home, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        #endif
        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        #if os(Windows)
        try writeAtomicallyWindows(data, to: url)
        #else
        let temp = home.appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        guard manager.createFile(atPath: temp.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw MailError("Could not write accounts.json privately.")
        }
        defer { try? manager.removeItem(at: temp) }
        if manager.fileExists(atPath: url.path) {
            _ = try manager.replaceItemAt(url, withItemAt: temp)
        } else {
            try manager.moveItem(at: temp, to: url)
        }
        #endif
    }

    // MARK: Changes made from the Mail Accounts window and --outlook-signin

    /// An "Application (client) ID" as Entra shows it: a GUID. Anything else is refused before it is saved or sent.
    public static func isClientID(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespaces)
            .range(of: #"\A[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}\z"#, options: .regularExpression) != nil
    }

    /// "organizations", "common", "consumers", a domain like "uni.example.edu", or a tenant GUID. Nothing that could change the
    /// sign-in URL's path.
    public static func isTenant(_ text: String) -> Bool {
        let value = text.trimmingCharacters(in: .whitespaces)
        return !value.isEmpty && value.count <= 253 && value.range(of: #"\A[A-Za-z0-9][A-Za-z0-9.\-]*\z"#, options: .regularExpression) != nil
    }

    /// Saves the app registration's client id and tenant, keeping the mailboxes already listed.
    public static func setClient(id: String, tenant: String, home: URL) throws {
        guard isClientID(id) else { throw MailError("That isn't an Application (client) ID. It looks like 0a1b2c3d-1111-2222-3333-444455556666.") }
        guard isTenant(tenant) else { throw MailError("That isn't a tenant: use organizations, common, or your organisation's domain.") }
        var settings = try load(home: home) ?? OutlookSettings(clientID: "")
        settings.clientID = id.trimmingCharacters(in: .whitespaces)
        settings.tenant = tenant.trimmingCharacters(in: .whitespaces)
        try save(settings, home: home)
    }

    /// Lists a mailbox that has just signed in. Returns false when it was already listed (nothing changes then).
    @discardableResult
    public static func addSignedIn(_ email: String, label: String, colorIndex: Int? = nil, home: URL) throws -> Bool {
        guard var settings = try load(home: home) else { throw MailError("accounts.json has no Outlook settings.") }
        guard !settings.accounts.contains(where: { $0.email.lowercased() == email.lowercased() }) else { return false }
        settings.accounts.append(OutlookSettings.Account(email: email, label: label, colorIndex: colorIndex))
        try save(settings, home: home)
        return true
    }

    /// Takes the mailbox out of the list. Its tokens are the caller's to forget.
    public static func remove(email: String, home: URL) throws {
        guard var settings = try load(home: home) else { return }
        settings.accounts.removeAll { $0.email.lowercased() == email.lowercased() }
        try save(settings, home: home)
    }

    /// A new label or dot colour for a listed mailbox.
    public static func update(email: String, label: String?, colorIndex: Int?, home: URL) throws {
        guard var settings = try load(home: home),
              let index = settings.accounts.firstIndex(where: { $0.email.lowercased() == email.lowercased() }) else { return }
        if let label { settings.accounts[index].label = label }
        if let colorIndex { settings.accounts[index].colorIndex = colorIndex }
        try save(settings, home: home)
    }

    private static func jsonInt(_ value: Any?) -> Int? {
        guard let value else { return nil }
        #if canImport(CoreFoundation) && !os(Windows)
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() { return number.intValue }
        return nil
        #else
        if type(of: value) == Bool.self { return nil }
        if type(of: value) == Int.self, let i = value as? Int { return i }
        if type(of: value) == Double.self, let d = value as? Double, d.isFinite { return Int(d) }
        if let number = value as? NSNumber {
            let typeCode = String(cString: number.objCType)
            if typeCode != "B" && typeCode != "c" { return number.intValue }
        }
        return nil
        #endif
    }

    private static func nativePath(of url: URL) -> String {
        #if os(Windows)
        return url.withUnsafeFileSystemRepresentation { ptr in
            if let ptr { return String(cString: ptr) }
            let raw = url.path
            if raw.count >= 3, raw.first == "/", raw.dropFirst().first?.isASCII == true,
               raw.dropFirst().first?.isLetter == true, raw.dropFirst(2).first == ":" {
                return String(raw.dropFirst())
            }
            return raw
        }
        #else
        return url.path
        #endif
    }

    private static func readRoot(_ url: URL) throws -> [String: Any] {
        guard FileManager.default.fileExists(atPath: nativePath(of: url)) else { return [:] }
        let data = try Data(contentsOf: url)
        if data.isEmpty { return [:] }
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw MailError("accounts.json is not a JSON object.")
        }
        return root
    }

    #if os(Windows)
    /// Writes to a sibling temporary file and atomically replaces `destination` via `MoveFileExW`, retrying briefly on
    /// `ERROR_SHARING_VIOLATION` / `ERROR_ACCESS_DENIED` (e.g. transient Defender scans) without leaving `.dat.nosync*` files.
    private static func writeAtomicallyWindows(_ data: Data, to destination: URL) throws {
        let temp = destination.deletingLastPathComponent().appendingPathComponent(".\(destination.lastPathComponent).\(UUID().uuidString).tmp")
        let tempW: [WCHAR] = Array(nativePath(of: temp).replacingOccurrences(of: "/", with: "\\").utf16) + [0]
        let destW: [WCHAR] = Array(nativePath(of: destination).replacingOccurrences(of: "/", with: "\\").utf16) + [0]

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
            throw MailError("Couldn't write \(destination.lastPathComponent) (Win32 error \(GetLastError())).")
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
            throw MailError("Couldn't write \(destination.lastPathComponent).")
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
        throw MailError("Couldn't save \(destination.lastPathComponent) (Win32 error \(lastError)).")
    }
    #endif
}
