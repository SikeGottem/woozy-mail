// Cross-platform filesystem path and environment helpers avoiding Swift Windows URL.path leading-slash bugs and case-sensitive environment lookups.
import Foundation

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
}
