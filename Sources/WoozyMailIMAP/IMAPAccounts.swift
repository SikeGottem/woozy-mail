// Reads and writes the "imap" part of accounts.json (server settings only, never a password) and turns it into mail accounts.
import Foundation
#if os(Windows)
import CWinSecurity
import WinSDK
#endif
import WoozyMailCore

/// How a connection is secured. There is deliberately no plain-text case: a server that will not do TLS is refused.
public enum ServerSecurity: String, Codable, Hashable, Sendable, CaseIterable {
    /// TLS from the first byte (IMAP 993, SMTP 465).
    case tls
    /// A plain connection upgraded with STARTTLS before anything else is said (IMAP 143, SMTP 587). The upgrade is required.
    case startTLS = "starttls"

    public var words: String {
        switch self {
        case .tls: "SSL/TLS"
        case .startTLS: "STARTTLS"
        }
    }
}

/// One server: where it is and how it is secured.
public struct ServerSettings: Codable, Hashable, Sendable {
    public var host: String
    public var port: Int
    public var security: ServerSecurity
    /// The name to sign in with. Often the full address; iCloud's IMAP wants only the part before the @.
    public var username: String

    public init(host: String, port: Int, security: ServerSecurity, username: String) {
        self.host = host; self.port = port; self.security = security; self.username = username
    }

    /// A host name with no spaces, slashes or control characters, and a port in range.
    public var isUsable: Bool {
        let h = host.trimmingCharacters(in: .whitespaces)
        return !h.isEmpty && h.range(of: #"^[A-Za-z0-9.\-]+$"#, options: .regularExpression) != nil && (1...65535).contains(port)
            && !username.trimmingCharacters(in: .whitespaces).isEmpty && !username.contains(where: { $0.isNewline || $0 == "\0" })
    }
}

/// One IMAP mailbox as accounts.json keeps it. There is no password here on purpose: it lives only in the Keychain.
public struct IMAPAccountSettings: Codable, Hashable, Sendable {
    public var email: String
    public var label: String
    public var colorIndex: Int?
    public var imap: ServerSettings
    public var smtp: ServerSettings

    public init(email: String, label: String, colorIndex: Int? = nil, imap: ServerSettings, smtp: ServerSettings) {
        self.email = email; self.label = label; self.colorIndex = colorIndex; self.imap = imap; self.smtp = smtp
    }

    public var account: MailAccount {
        MailAccount(email: email, kind: .imap, label: label.trimmingCharacters(in: .whitespaces).isEmpty ? "Mail" : label, colorIndex: colorIndex ?? 0)
    }
}

/// The "imap" object in accounts.json: `{"imap": {"accounts": [{"email": "...", "label": "...", "imap": {...}, "smtp": {...}}]}}`.
public enum IMAPAccounts {
    public static func file(home: URL) -> URL { home.appendingPathComponent("accounts.json") }

    /// Every IMAP mailbox in accounts.json that can be read. An entry that does not decode (a security value that is neither
    /// "tls" nor "starttls", a missing server) is left out rather than guessed at.
    public static func load(home: URL) -> [IMAPAccountSettings] {
        guard let root = try? readRoot(file(home: home)), let imap = root["imap"] as? [String: Any],
              let entries = imap["accounts"] as? [[String: Any]] else { return [] }
        return entries.compactMap { entry in
            var clean = entry
            // Even if a hand-edited file holds one, a password is never read from here.
            clean["password"] = nil
            guard let data = try? JSONSerialization.data(withJSONObject: clean),
                  let settings = try? JSONDecoder().decode(IMAPAccountSettings.self, from: data),
                  settings.email.contains("@"), settings.imap.isUsable, settings.smtp.isUsable else { return nil }
            return settings
        }
    }

    /// Adds or replaces the entry for `settings.email`, keeping every other key in the file as it was, and every other entry,
    /// even one this version can't read.
    public static func upsert(_ settings: IMAPAccountSettings, home: URL) throws {
        try edit(home: home) { entries in
            entries.removeAll { matches($0, settings.email) }
            entries.append(try encode(settings))
        }
    }

    /// Takes the entry for `email` out of the file. Other keys and entries stay.
    public static func remove(email: String, home: URL) throws {
        try edit(home: home) { entries in entries.removeAll { matches($0, email) } }
    }

    /// Writes exactly these accounts as the "imap" list. Other top-level keys stay.
    public static func save(_ accounts: [IMAPAccountSettings], home: URL) throws {
        try edit(home: home) { entries in entries = try accounts.map(encode) }
    }

    private static func matches(_ entry: [String: Any], _ email: String) -> Bool {
        (entry["email"] as? String)?.lowercased() == email.lowercased()
    }

    private static func encode(_ settings: IMAPAccountSettings) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(settings)) as? [String: Any] ?? [:]
    }

    /// Reads the "imap" entries, lets `change` edit them, drops any stray password key, and writes the file back: as a new
    /// file created private (0600) from the start, then moved over the old one in one step.
    private static func edit(home: URL, _ change: (inout [[String: Any]]) throws -> Void) throws {
        let url = file(home: home)
        var root = try readRoot(url)
        var imap = root["imap"] as? [String: Any] ?? [:]
        var entries = imap["accounts"] as? [[String: Any]] ?? []
        try change(&entries)
        imap["accounts"] = entries.map { entry -> [String: Any] in var e = entry; e["password"] = nil; return e }
        root["imap"] = imap
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try writePrivately(data, to: url)
    }

    /// Writes `data` to a new private file beside `url` and swaps it in, so the contents are never readable by others, even briefly.
    static func writePrivately(_ data: Data, to url: URL) throws {
        let temp = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        #if os(Windows)
        try writePrivatelyWindows(data, temp: temp, destination: url)
        #else
        // open(2) with the mode given at creation: no moment where the file exists with wider permissions.
        let fd = open(temp.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard fd >= 0 else { throw MailError("Couldn't write accounts.json.") }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        do { try handle.write(contentsOf: data); try handle.close() } catch {
            try? FileManager.default.removeItem(at: temp)
            throw error
        }
        do {
            if FileManager.default.fileExists(atPath: url.path) {
                // The old file is made private first, and the swap keeps the new file's own (private) permissions.
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
                _ = try FileManager.default.replaceItemAt(url, withItemAt: temp, options: [.usingNewMetadataOnly])
            } else {
                try FileManager.default.moveItem(at: temp, to: url)
            }
        } catch {
            try? FileManager.default.removeItem(at: temp)
            throw error
        }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        #endif
    }

    #if os(Windows)
    private static func nativePath(_ url: URL) -> String {
        url.withUnsafeFileSystemRepresentation { ptr in
            guard let ptr else { return url.path }
            var s = String(cString: ptr)
            if s.count >= 3, s.first == "/" {
                let second = s[s.index(after: s.startIndex)]
                let third = s[s.index(s.startIndex, offsetBy: 2)]
                if second.isLetter && third == ":" { s.removeFirst() }
            }
            return s.replacingOccurrences(of: "/", with: "\\")
        }
    }

    private static func currentUserSIDString() -> String? {
        var token: HANDLE? = nil
        guard OpenProcessToken(GetCurrentProcess(), DWORD(TOKEN_QUERY), &token), let token else { return nil }
        defer { CloseHandle(token) }
        var needed: DWORD = 0
        _ = GetTokenInformation(token, TokenUser, nil, 0, &needed)
        guard needed > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: Int(needed))
        let ok: Bool = buffer.withUnsafeMutableBytes { raw in
            GetTokenInformation(token, TokenUser, raw.baseAddress, needed, &needed)
        }
        guard ok else { return nil }
        return buffer.withUnsafeBytes { raw -> String? in
            guard raw.count >= MemoryLayout<TOKEN_USER>.size else { return nil }
            let tokenUser = raw.loadUnaligned(as: TOKEN_USER.self)
            guard let sid = tokenUser.User.Sid else { return nil }
            var sidStrPtr: UnsafeMutablePointer<WCHAR>? = nil
            guard ConvertSidToStringSidW(sid, &sidStrPtr), let sidStrPtr else { return nil }
            defer { LocalFree(sidStrPtr) }
            return String(decodingCString: sidStrPtr, as: UTF16.self)
        }
    }

    private static func writePrivatelyWindows(_ data: Data, temp: URL, destination: URL) throws {
        let sddl: String
        if let userSID = currentUserSIDString() {
            // Protected DACL: Full Access for current user and SYSTEM only; no inherited ACEs from parent directory.
            sddl = "D:P(A;;FA;;;\(userSID))(A;;FA;;;SY)"
        } else {
            sddl = "D:P(A;;FA;;;OW)(A;;FA;;;SY)"
        }
        var sd: UnsafeMutableRawPointer? = nil
        let sdOK: Bool = sddl.withCString(encodedAs: UTF16.self) { sddlPtr in
            ConvertStringSecurityDescriptorToSecurityDescriptorW(sddlPtr, DWORD(SDDL_REVISION_1), &sd, nil)
        }
        guard sdOK, let sd else { throw MailError("Couldn't write accounts.json.") }
        defer { LocalFree(sd) }

        var sa = SECURITY_ATTRIBUTES()
        sa.nLength = DWORD(MemoryLayout<SECURITY_ATTRIBUTES>.size)
        sa.lpSecurityDescriptor = sd
        sa.bInheritHandle = false

        let tempW: [WCHAR] = Array(nativePath(temp).utf16) + [0]
        let destW: [WCHAR] = Array(nativePath(destination).utf16) + [0]

        let created: HANDLE? = tempW.withUnsafeBufferPointer { ptr in
            CreateFileW(
                ptr.baseAddress,
                DWORD(GENERIC_WRITE),
                0,
                &sa,
                DWORD(CREATE_NEW),
                DWORD(FILE_ATTRIBUTE_NORMAL),
                nil
            )
        }
        guard let handle = created, handle != INVALID_HANDLE_VALUE else { throw MailError("Couldn't write accounts.json.") }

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
            throw MailError("Couldn't write accounts.json.")
        }

        let moveFlags = DWORD(MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)
        var moved = false
        for attempt in 0..<6 {
            moved = tempW.withUnsafeBufferPointer { srcPtr in
                destW.withUnsafeBufferPointer { dstPtr in
                    MoveFileExW(srcPtr.baseAddress, dstPtr.baseAddress, moveFlags)
                }
            }
            if moved { break }
            let lastError = GetLastError()
            if (lastError == DWORD(ERROR_SHARING_VIOLATION) || lastError == DWORD(ERROR_ACCESS_DENIED)) && attempt < 5 {
                Thread.sleep(forTimeInterval: 0.025 * Double(attempt + 1))
                continue
            }
            break
        }
        guard moved else {
            tempW.withUnsafeBufferPointer { _ = DeleteFileW($0.baseAddress) }
            throw MailError("Couldn't write accounts.json.")
        }
    }
    #endif

    private static func readRoot(_ url: URL) throws -> [String: Any] {
        guard FileManager.default.fileExists(atPath: url.nativeFilePath) else { return [:] }
        let data = try Data(contentsOf: url)
        if data.isEmpty { return [:] }
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw MailError("accounts.json is not a JSON object.")
        }
        return root
    }
}

/// Server settings for well-known mail services, from their own help pages, and a plain guess for any other domain.
/// Nothing here goes on the network: no autoconfig lookup is made with the user's domain.
public enum ProviderTable {
    public struct Entry: Hashable, Sendable {
        public var name: String
        public var imap: ServerSettings
        public var smtp: ServerSettings
        /// Where that service hands out app passwords, in words.
        public var appPasswordHint: String
        /// False for a guess, which the user should check.
        public var isKnown: Bool
    }

    /// The settings for an address, or nil when it is not an address.
    public static func lookup(email: String) -> Entry? {
        let address = email.trimmingCharacters(in: .whitespaces)
        let parts = address.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, parts[1].contains("."), !parts[1].hasSuffix(".") else { return nil }
        let local = String(parts[0]), domain = parts[1].lowercased()
        if ["icloud.com", "me.com", "mac.com"].contains(domain) {
            // Apple: IMAP usually takes just the name before the @; SMTP takes the full address.
            return Entry(name: "iCloud",
                         imap: ServerSettings(host: "imap.mail.me.com", port: 993, security: .tls, username: local),
                         smtp: ServerSettings(host: "smtp.mail.me.com", port: 587, security: .startTLS, username: address),
                         appPasswordHint: "Make an app-specific password at account.apple.com, under Sign-In and Security.", isKnown: true)
        }
        if ["fastmail.com", "fastmail.fm"].contains(domain) {
            return Entry(name: "Fastmail",
                         imap: ServerSettings(host: "imap.fastmail.com", port: 993, security: .tls, username: address),
                         smtp: ServerSettings(host: "smtp.fastmail.com", port: 465, security: .tls, username: address),
                         appPasswordHint: "Make an app password in Fastmail's Settings, under Privacy & Security.", isKnown: true)
        }
        if domain.hasPrefix("yahoo.") || ["ymail.com", "rocketmail.com"].contains(domain) {
            return Entry(name: "Yahoo",
                         imap: ServerSettings(host: "imap.mail.yahoo.com", port: 993, security: .tls, username: address),
                         smtp: ServerSettings(host: "smtp.mail.yahoo.com", port: 465, security: .tls, username: address),
                         appPasswordHint: "Make an app password in Yahoo's Account Security settings.", isKnown: true)
        }
        return Entry(name: domain,
                     imap: ServerSettings(host: "imap.\(domain)", port: 993, security: .tls, username: address),
                     smtp: ServerSettings(host: "smtp.\(domain)", port: 465, security: .tls, username: address),
                     appPasswordHint: "Your mail service's help pages say whether it needs an app password.", isKnown: false)
    }

    /// Gmail and Outlook are connected their own way; their IMAP needs OAuth, which this does not do.
    public static func isOAuthOnly(email: String) -> Bool {
        let domain = email.split(separator: "@").last.map { $0.lowercased() } ?? ""
        return ["gmail.com", "googlemail.com", "outlook.com", "hotmail.com", "live.com", "msn.com"].contains(domain)
    }
}
