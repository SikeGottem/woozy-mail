// Cross-platform filesystem path and metadata helpers for WoozyTodoCore and WoozyMailTodo, avoiding POSIX/Darwin-only assumptions on Windows.
import Foundation
#if os(Windows)
import WinSDK
#endif

public enum TodoPlatformPaths {
    /// Returns the native OS filesystem path for a file URL (avoiding Swift 6 Windows URL.path leading-slash bugs).
    public static func nativePath(for url: URL) -> String {
        #if os(Windows)
        return url.withUnsafeFileSystemRepresentation { ptr in
            if let ptr { return String(cString: ptr) }
            let raw = url.path
            if raw.count >= 3, raw.first == "/",
               raw[raw.index(after: raw.startIndex)].isLetter,
               raw[raw.index(raw.startIndex, offsetBy: 2)] == ":" {
                return String(raw.dropFirst())
            }
            return raw
        }
        #else
        return url.path
        #endif
    }

    /// Canonical user home directory: prefers %USERPROFILE% on Windows (avoiding MSYS2/Git Bash POSIX HOME), falling back to FileManager.default.homeDirectoryForCurrentUser.
    public static func homeDirectory(environment: [String: String] = ProcessInfo.processInfo.environment) -> String {
        #if os(Windows)
        if let profile = environmentValue("USERPROFILE", in: environment), !profile.isEmpty {
            return profile
        }
        return nativePath(for: FileManager.default.homeDirectoryForCurrentUser)
        #else
        return FileManager.default.homeDirectoryForCurrentUser.path
        #endif
    }

    /// Case-insensitive environment lookup on Windows (deterministic sorted key order); exact lookup on POSIX.
    public static func environmentValue(_ name: String, in environment: [String: String]) -> String? {
        if let exact = environment[name] { return exact }
        #if os(Windows)
        return environment.keys.sorted()
            .first { $0.caseInsensitiveCompare(name) == .orderedSame }
            .flatMap { environment[$0] }
        #else
        return nil
        #endif
    }

    /// Expands a leading "~", "~/", or "~\" against `homeDirectory`.
    public static func expandTilde(_ raw: String, homeDirectory: String? = nil) -> String {
        #if os(Windows)
        guard raw == "~" || raw.hasPrefix("~/") || raw.hasPrefix("~\\") else { return raw }
        let home = homeDirectory ?? Self.homeDirectory()
        if raw == "~" { return home }
        let tail = String(raw.dropFirst(2))
        return nativePath(for: URL(fileURLWithPath: home).appendingPathComponent(tail))
        #else
        if let homeDirectory {
            guard raw == "~" || raw.hasPrefix("~/") else { return raw }
            if raw == "~" { return homeDirectory }
            return URL(fileURLWithPath: homeDirectory).appendingPathComponent(String(raw.dropFirst(2))).path
        }
        return (raw as NSString).expandingTildeInPath
        #endif
    }

    /// Joins path components cleanly using URL semantics and returns the native OS path.
    public static func joining(_ base: String, _ components: String...) -> String {
        var url = URL(fileURLWithPath: base)
        for component in components {
            url.appendPathComponent(component)
        }
        return nativePath(for: url)
    }

    /// Case-insensitive, separator-normalized path equality on Windows; symlink-resolved equality on POSIX.
    public static func samePath(_ a: String, _ b: String) -> Bool {
        let lhs = nativePath(for: URL(fileURLWithPath: a).resolvingSymlinksInPath().standardizedFileURL)
        let rhs = nativePath(for: URL(fileURLWithPath: b).resolvingSymlinksInPath().standardizedFileURL)
        #if os(Windows)
        return lhs.replacingOccurrences(of: "/", with: "\\")
            .caseInsensitiveCompare(rhs.replacingOccurrences(of: "/", with: "\\")) == .orderedSame
        #else
        return lhs == rhs
        #endif
    }

    /// Stable 64-bit filesystem file identifier (inode on POSIX, NTFS 64-bit file index on Windows) for cache invalidation across atomic replacements.
    public static func fileIndex(atPath path: String) -> UInt64? {
        #if os(Windows)
        let created: HANDLE? = path.withCString(encodedAs: UTF16.self) { wide in
            CreateFileW(
                wide,
                DWORD(FILE_READ_ATTRIBUTES),
                DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE),
                nil,
                DWORD(OPEN_EXISTING),
                DWORD(FILE_FLAG_BACKUP_SEMANTICS),
                nil
            )
        }
        guard let handle = created, handle != INVALID_HANDLE_VALUE else { return nil }
        defer { _ = CloseHandle(handle) }
        var info = BY_HANDLE_FILE_INFORMATION()
        guard GetFileInformationByHandle(handle, &info) else { return nil }
        return (UInt64(info.nFileIndexHigh) << 32) | UInt64(info.nFileIndexLow)
        #else
        let attrs = try? FileManager.default.attributesOfItem(atPath: path)
        return (attrs?[.systemFileNumber] as? NSNumber)?.uint64Value
        #endif
    }

    /// High-resolution change fingerprint (`volume:fileIndex:size@100nsTicks` on Windows via `GetFileInformationByHandle`),
    /// avoiding 1-second `FileManager` mtime collisions when SQLite writes rapidly.
    public static func fileFingerprint(atPath path: String) -> String? {
        #if os(Windows)
        let created: HANDLE? = path.withCString(encodedAs: UTF16.self) { wide in
            CreateFileW(
                wide,
                DWORD(FILE_READ_ATTRIBUTES),
                DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE),
                nil,
                DWORD(OPEN_EXISTING),
                DWORD(FILE_FLAG_BACKUP_SEMANTICS),
                nil
            )
        }
        guard let handle = created, handle != INVALID_HANDLE_VALUE else { return nil }
        defer { _ = CloseHandle(handle) }
        var info = BY_HANDLE_FILE_INFORMATION()
        guard GetFileInformationByHandle(handle, &info) else { return nil }
        let index = (UInt64(info.nFileIndexHigh) << 32) | UInt64(info.nFileIndexLow)
        let size = (UInt64(info.nFileSizeHigh) << 32) | UInt64(info.nFileSizeLow)
        let mtime = (UInt64(info.ftLastWriteTime.dwHighDateTime) << 32) | UInt64(info.ftLastWriteTime.dwLowDateTime)
        return "\(info.dwVolumeSerialNumber):\(index):\(size)@\(mtime)"
        #else
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path) else { return nil }
        let size = fileSize(in: attrs) ?? 0
        let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return "\(size)@\(mtime)"
        #endif
    }

    /// Reads a file's byte size portably regardless of whether Foundation returns `UInt64`, `Int64`, `Int`, or `NSNumber`.
    public static func fileSize(atPath path: String, using manager: FileManager = .default) -> Int64? {
        guard let attrs = try? manager.attributesOfItem(atPath: path) else { return nil }
        return fileSize(in: attrs)
    }

    /// Extracts `.size` from a `FileManager.attributesOfItem` dictionary portably across Darwin and Windows.
    public static func fileSize(in attributes: [FileAttributeKey: Any]) -> Int64? {
        guard let raw = attributes[.size] else { return nil }
        if let value = raw as? Int64 { return value }
        if let value = raw as? UInt64 { return Int64(exactly: value) }
        if let value = raw as? Int { return Int64(value) }
        if let number = raw as? NSNumber { return number.int64Value }
        return nil
    }
}
