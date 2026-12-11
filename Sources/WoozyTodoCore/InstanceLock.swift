// A lock held for the life of the process, one per database and settings domain, so a second panel on the same data can tell and leave.
import Foundation
#if os(Windows)
import WinSDK
#endif

public final class InstanceLock: @unchecked Sendable {
    public let path: String
    private let lock = NSLock()
    #if os(Windows)
    private var handle: HANDLE?
    #else
    private var descriptor: Int32 = -1
    #endif

    public init(database: URL, domain: String, directory: URL = FileManager.default.temporaryDirectory) {
        #if os(Windows)
        let dbNorm = TodoPlatformPaths.nativePath(for: database.standardizedFileURL).lowercased()
        let dirNorm = TodoPlatformPaths.nativePath(for: directory.standardizedFileURL).lowercased()
        let defaultDir = TodoPlatformPaths.nativePath(for: FileManager.default.temporaryDirectory.standardizedFileURL).lowercased()
        // Include directory only when non-default so unit tests using temp folders stay isolated while production uses a session-wide mutex.
        let seed = dirNorm == defaultDir ? "\(dbNorm)|\(domain)" : "\(dbNorm)|\(domain)|\(dirNorm)"
        let key = Self.fingerprint(seed)
        path = "Local\\woozy-todo-\(key)"
        #else
        let key = Self.fingerprint("\(database.standardizedFileURL.path)|\(domain)")
        path = directory.appendingPathComponent("woozy-todo-\(key).lock").path
        #endif
    }

    /// True when this process now holds it. The kernel lets go when the process ends, however it ends, so a crash leaves nothing to clean up.
    /// A lock that can't be opened at all counts as held: a panel that runs twice beats one that won't run.
    public func acquire() -> Bool {
        lock.withLock {
            #if os(Windows)
            if handle != nil { return true }
            let created: HANDLE? = path.withCString(encodedAs: UTF16.self) { wide in
                CreateMutexW(nil, false, wide)
            }
            let error = GetLastError()
            guard let created else {
                // ERROR_ACCESS_DENIED means another process already owns the mutex with a stricter ACL.
                // Any other failure fails open, matching POSIX behavior.
                return error != DWORD(ERROR_ACCESS_DENIED)
            }
            if error == DWORD(ERROR_ALREADY_EXISTS) {
                _ = CloseHandle(created)
                return false
            }
            handle = created
            return true
            #else
            if descriptor >= 0 { return true }
            let opened = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
            guard opened >= 0 else { return true }
            guard flock(opened, LOCK_EX | LOCK_NB) == 0 else {
                close(opened)
                return false
            }
            descriptor = opened
            return true
            #endif
        }
    }

    public func release() {
        lock.withLock {
            #if os(Windows)
            guard let current = handle else { return }
            handle = nil
            _ = CloseHandle(current)
            #else
            guard descriptor >= 0 else { return }
            close(descriptor)
            descriptor = -1
            #endif
        }
    }

    deinit { release() }

    /// FNV-1a, enough to give each pair its own short name.
    private static func fingerprint(_ text: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100_0000_01b3
        }
        return String(hash, radix: 16)
    }
}
