// A lock held for the life of the process, one per database and settings domain, so a second panel on the same data can tell and leave.
import Foundation

public final class InstanceLock: @unchecked Sendable {
    public let path: String
    private var descriptor: Int32 = -1

    public init(database: URL, domain: String, directory: URL = FileManager.default.temporaryDirectory) {
        let key = Self.fingerprint("\(database.standardizedFileURL.path)|\(domain)")
        path = directory.appendingPathComponent("woozy-todo-\(key).lock").path
    }

    /// True when this process now holds it. The kernel lets go when the process ends, however it ends, so a crash leaves nothing to clean up.
    /// A lock file that can't be opened at all counts as held: a panel that runs twice beats one that won't run.
    public func acquire() -> Bool {
        if descriptor >= 0 { return true }
        let opened = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard opened >= 0 else { return true }
        guard flock(opened, LOCK_EX | LOCK_NB) == 0 else {
            close(opened)
            return false
        }
        descriptor = opened
        return true
    }

    public func release() {
        guard descriptor >= 0 else { return }
        close(descriptor)
        descriptor = -1
    }

    deinit { release() }

    /// FNV-1a, enough to give each pair its own short file name.
    private static func fingerprint(_ text: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100_0000_01b3
        }
        return String(hash, radix: 16)
    }
}
