// Cross-platform filesystem path and environment helpers avoiding Swift Windows URL.path leading-slash bugs and case-sensitive environment lookups.
import Foundation
#if os(Windows)
import WinSDK
#endif

public extension URL {
    /// The native OS filesystem path (e.g. `"C:\Users\...\mail.db"` on Windows, `"/Users/.../mail.db"` on macOS),
    /// avoiding Swift 6's `"/C:/..."` `URL.path` quirk on Windows.
    var nativeFilePath: String {
        #if os(Windows)
        return withUnsafeFileSystemRepresentation { pointer in
            if let pointer {
                return String(cString: pointer)
            }
            return PlatformPaths.normalizeWindowsFilePath(self.path)
        }
        #else
        return self.path
        #endif
    }
}

public enum PlatformPaths {
    #if os(Windows)
    private static let isWindows = true
    #else
    private static let isWindows = false
    #endif

    /// Strips the RFC 8089 leading slash before a Windows drive letter (`"/C:/foo"` -> `"C:/foo"`),
    /// while leaving UNC paths (`"//server/share"`) and POSIX paths unchanged.
    static func normalizeWindowsFilePath(_ raw: String) -> String {
        guard raw.count >= 3 else { return raw }
        let start = raw.startIndex
        let second = raw.index(after: start)
        let third = raw.index(after: second)
        if raw[start] == "/", raw[second].isASCII, raw[second].isLetter, raw[third] == ":" {
            return String(raw[second...])
        }
        return raw
    }

    /// Canonical home directory for the current user.
    /// Prefers `%USERPROFILE%` on Windows (avoiding MSYS2/Git Bash POSIX `HOME`) and `homeDirectoryForCurrentUser` elsewhere.
    public static func homeDirectory(environment: [String: String] = ProcessInfo.processInfo.environment) -> String {
        #if os(Windows)
        return windowsHomeDirectory(
            environment: environment,
            fallback: FileManager.default.homeDirectoryForCurrentUser.nativeFilePath
        )
        #else
        return FileManager.default.homeDirectoryForCurrentUser.path
        #endif
    }

    static func windowsHomeDirectory(environment: [String: String], fallback: String) -> String {
        if let profile = environmentValue("USERPROFILE", in: environment, caseInsensitive: true),
           !profile.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return profile
        }
        return fallback
    }

    /// Looks up an environment variable, falling back to case-insensitive key matching on Windows (or when requested).
    public static func environmentValue(
        _ name: String,
        in environment: [String: String] = ProcessInfo.processInfo.environment,
        caseInsensitive: Bool? = nil
    ) -> String? {
        if let exact = environment[name] { return exact }
        guard caseInsensitive ?? isWindows else { return nil }
        return environment.keys.sorted()
            .first { $0.caseInsensitiveCompare(name) == .orderedSame }
            .flatMap { environment[$0] }
    }

    /// Reads a file's byte size portably regardless of whether Foundation returns `Int`, `UInt64`, `Int64`, or `NSNumber`.
    public static func fileSize(atPath path: String, using manager: FileManager = .default) -> Int? {
        guard let raw = (try? manager.attributesOfItem(atPath: path))?[.size] else { return nil }
        if let value = raw as? Int { return value }
        if let value = raw as? Int64 { return Int(exactly: value) }
        if let value = raw as? UInt64 { return Int(exactly: value) }
        if let number = raw as? NSNumber { return number.intValue }
        return nil
    }

    /// Atomically writes `data` to `destination` without relying on `Data.write(to:options:.atomic)` on Windows
    /// (which can leave `.dat.nosync*` files or hit Win32 sharing violations). When `privatePermissions` is true on POSIX,
    /// the temp file is created with `0600` permissions before swapping into place.
    public static func writeAtomically(_ data: Data, to destination: URL, privatePermissions: Bool = false) throws {
        let manager = FileManager.default
        let directory = destination.deletingLastPathComponent()
        #if os(Windows)
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        let temp = directory.appendingPathComponent(".\(destination.lastPathComponent).\(UUID().uuidString).tmp")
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
        #else
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        if privatePermissions {
            let temp = directory.appendingPathComponent(".\(destination.lastPathComponent).\(UUID().uuidString).tmp")
            guard manager.createFile(atPath: temp.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
                throw MailError("Couldn't write \(destination.lastPathComponent) privately.")
            }
            defer { try? manager.removeItem(at: temp) }
            if manager.fileExists(atPath: destination.path) {
                _ = try manager.replaceItemAt(destination, withItemAt: temp)
            } else {
                try manager.moveItem(at: temp, to: destination)
            }
        } else {
            try data.write(to: destination, options: [.atomic])
        }
        #endif
    }
}
