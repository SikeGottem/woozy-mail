// The sticky note's pure logic: a note file (atomic writes, the engine's lock), merging an outside change into his edit, which lines look like tasks, and a task's own sticky from task_logs.
import Foundation
#if os(Windows)
import WinSDK
#endif

// MARK: - The file

/// `sticky.md` in the woozy home, beside state.json. Plain text, one note. No database table.
public struct StickyFile: Sendable {
    public static let fileName = "sticky.md"
    public let url: URL
    /// The engine's `sticky` lock (`<home>/sticky.lock`). A journal day file in `sticky/` passes the home's lock explicitly.
    public let lockURL: URL

    public init(url: URL, lockURL: URL? = nil) {
        self.url = url
        self.lockURL = lockURL ?? url.deletingLastPathComponent().appendingPathComponent("sticky.lock")
    }

    /// Next to state.json, by the same rule: WOOZY_TODO_HOME, a database copy's own home, or ~/.woozy-todo.
    public static func defaultURL(environment: [String: String] = ProcessInfo.processInfo.environment,
                                  homeDirectory: String = TodoPlatformPaths.homeDirectory()) -> URL {
        FilePlanSource.defaultURL(environment: environment, homeDirectory: homeDirectory).deletingLastPathComponent().appendingPathComponent(fileName)
    }

    /// What identifies one version of the file without reading it: inode, size and modification time. A rename-into-place changes the inode.
    public struct Stamp: Equatable, Sendable {
        public let inode: UInt64
        public let size: Int64
        public let modified: TimeInterval
    }

    /// Nil when there is no file.
    public func stamp() -> Stamp? {
        let nativePath = TodoPlatformPaths.nativePath(for: url)
        #if os(Windows)
        let created: HANDLE? = nativePath.withCString(encodedAs: UTF16.self) { wide in
            CreateFileW(
                wide,
                DWORD(FILE_READ_ATTRIBUTES),
                DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE),
                nil,
                DWORD(OPEN_EXISTING),
                DWORD(FILE_ATTRIBUTE_NORMAL),
                nil
            )
        }
        guard let handle = created, handle != INVALID_HANDLE_VALUE else { return nil }
        defer { _ = CloseHandle(handle) }
        var info = BY_HANDLE_FILE_INFORMATION()
        guard GetFileInformationByHandle(handle, &info) else { return nil }
        let inode = (UInt64(info.nFileIndexHigh) << 32) | UInt64(info.nFileIndexLow)
        let size = (Int64(info.nFileSizeHigh) << 32) | Int64(info.nFileSizeLow)
        let ticks = (UInt64(info.ftLastWriteTime.dwHighDateTime) << 32) | UInt64(info.ftLastWriteTime.dwLowDateTime)
        let unix100ns = Int64(bitPattern: ticks) - 116_444_736_000_000_000
        let modified = TimeInterval(unix100ns) / 10_000_000.0
        return Stamp(inode: inode, size: size, modified: modified)
        #else
        var info = stat()
        guard stat(nativePath, &info) == 0 else { return nil }
        let modified = TimeInterval(info.st_mtimespec.tv_sec) + TimeInterval(info.st_mtimespec.tv_nsec) / 1_000_000_000
        return Stamp(inode: UInt64(info.st_ino), size: Int64(info.st_size), modified: modified)
        #endif
    }

    /// The note's text, or nil with no file. Bytes that aren't UTF-8 are read leniently rather than dropped.
    public func read() -> String? {
        guard let data = FileManager.default.contents(atPath: TodoPlatformPaths.nativePath(for: url)) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    /// Atomic: the words go to a temp file in the same directory, which is then renamed over sticky.md, so a reader never sees half a note.
    /// The home is created only here, the first time he writes something.
    public func write(_ text: String) throws {
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let temp = directory.appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        let data = Data(text.utf8)
        #if os(Windows)
        let tempPath = TodoPlatformPaths.nativePath(for: temp).replacingOccurrences(of: "/", with: "\\")
        let targetPath = TodoPlatformPaths.nativePath(for: url).replacingOccurrences(of: "/", with: "\\")
        let tempW: [WCHAR] = Array(tempPath.utf16) + [0]
        let targetW: [WCHAR] = Array(targetPath.utf16) + [0]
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
            throw CocoaError(.fileWriteUnknown)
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
            throw CocoaError(.fileWriteUnknown)
        }
        let moveFlags = DWORD(MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)
        var moved = false
        for attempt in 0..<6 {
            moved = tempW.withUnsafeBufferPointer { fromWide in
                targetW.withUnsafeBufferPointer { toWide in
                    MoveFileExW(fromWide.baseAddress, toWide.baseAddress, moveFlags)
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
            throw CocoaError(.fileWriteUnknown)
        }
        #else
        try data.write(to: temp)
        guard rename(temp.path, url.path) == 0 else {
            unlink(temp.path)
            throw CocoaError(.fileWriteUnknown)
        }
        #endif
    }

    /// The engine's own lock for this file: `flock` on `sticky.lock` in the same home (engine/core.py `_file_lock("sticky")`), which
    /// every agent append holds around its read-and-write.

    public struct LockBusy: Error {}

    /// Runs `body` holding the sticky lock, waiting up to `timeout` for it. Held only for a read-merge-write, never while he types.
    public func withLock<T>(timeout: TimeInterval = 2, _ body: () throws -> T) throws -> T {
        try FileManager.default.createDirectory(at: lockURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        #if os(Windows)
        let lockPath = TodoPlatformPaths.nativePath(for: lockURL)
        let created: HANDLE? = lockPath.withCString(encodedAs: UTF16.self) { wide in
            CreateFileW(
                wide,
                DWORD(GENERIC_READ) | DWORD(GENERIC_WRITE),
                DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE),
                nil,
                DWORD(OPEN_ALWAYS),
                DWORD(FILE_ATTRIBUTE_NORMAL),
                nil
            )
        }
        guard let handle = created, handle != INVALID_HANDLE_VALUE else { throw CocoaError(.fileWriteNoPermission) }
        defer { _ = CloseHandle(handle) }
        var overlapped = OVERLAPPED()
        let giveUp = Date().addingTimeInterval(timeout)
        while !LockFileEx(handle, DWORD(LOCKFILE_EXCLUSIVE_LOCK | LOCKFILE_FAIL_IMMEDIATELY), 0, 1, 0, &overlapped) {
            guard Date() < giveUp else { throw LockBusy() }
            Thread.sleep(forTimeInterval: 0.01)
        }
        defer { _ = UnlockFileEx(handle, 0, 1, 0, &overlapped) }
        return try body()
        #else
        let descriptor = open(lockURL.path, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        defer { close(descriptor) }
        let giveUp = Date().addingTimeInterval(timeout)
        while flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
            guard Date() < giveUp else { throw LockBusy() }
            usleep(10_000)
        }
        defer { flock(descriptor, LOCK_UN) }
        return try body()
        #endif
    }

    /// The panel's save. Inside the lock: read the file as it is now, merge his text into it (`StickyMerge.merge` against `base`, what
    /// the panel last saw on disk), and write the result atomically if it differs. An agent append in the same instant queues behind
    /// this, or this behind it, and neither overwrites the other. Returns what the file holds afterwards.
    public func commit(base: String, mine: String, timeout: TimeInterval = 0.5) throws -> String {
        try withLock(timeout: timeout) {
            let disk = read()
            let merged = StickyMerge.merge(base: base, mine: mine, theirs: disk ?? "")
            if merged != (disk ?? ""), !(disk == nil && merged.isEmpty) { try write(merged) }
            return merged
        }
    }
}

// MARK: - Merging an outside change

public enum StickyMerge {
    /// What the note says after an outside write lands while he may be editing.
    ///
    /// - `base`: the text last read from or written to the file.
    /// - `mine`: what the editor holds now.
    /// - `theirs`: what the file holds now.
    ///
    /// No outside change: his text. No edit of his: the file's text, whatever it did (Claude's own removals included). Both changed:
    /// his text wins, and every line the outside added (by count, against `base`) that his text doesn't already have is merged in: lines
    /// added after everything the file already had go at the end of his text, others go right after the line they followed in the file.
    /// Nothing he typed is ever removed, and no added line is silently dropped. Blank added lines are left out.
    public static func merge(base: String, mine: String, theirs: String) -> String {
        if theirs == base || theirs == mine { return mine }
        if mine == base { return theirs }

        let theirLines = lines(theirs)
        let baseCounts = counts(lines(base))
        var result = lines(mine)
        let mineCounts = counts(result)
        // Where the file's own (already known) lines end: anything new after this is an append.
        var seenForTail: [String: Int] = [:]
        var lastKnown = -1
        for (index, line) in theirLines.enumerated() {
            seenForTail[line, default: 0] += 1
            if seenForTail[line]! <= baseCounts[line, default: 0], !line.isEmpty { lastKnown = index }
        }

        var seen: [String: Int] = [:]
        var cursor = 0
        for (index, line) in theirLines.enumerated() {
            seen[line, default: 0] += 1
            let occurrence = seen[line]!
            let isNew = occurrence > baseCounts[line, default: 0]
            if !isNew || mineCounts[line, default: 0] >= occurrence {
                // A line he has too: what follows it in the file goes after it in his text.
                if let at = indexOfOccurrence(line, occurrence: min(occurrence, result.filter { $0 == line }.count), in: result) { cursor = at + 1 }
                continue
            }
            if line.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            if index > lastKnown {
                // Appended after everything the file had: the end of his note, before a final empty line.
                let end = result.last == "" && result.count > 1 ? result.count - 1 : result.count
                result.insert(line, at: end)
                cursor = end + 1
            } else {
                let at = min(cursor, result.count)
                result.insert(line, at: at)
                cursor = at + 1
            }
        }
        return result.joined(separator: "\n")
    }

    /// The one replacement that turns `old` into `new`: the common start and end kept, the middle swapped. In UTF-16 units of `old`, for
    /// NSTextView, so a caret before or after the change stays where it was.
    public static func replacement(from old: String, to new: String) -> (location: Int, length: Int, text: String)? {
        if old == new { return nil }
        let a = Array(old)
        let b = Array(new)
        var prefix = 0
        while prefix < a.count, prefix < b.count, a[prefix] == b[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < a.count - prefix, suffix < b.count - prefix, a[a.count - 1 - suffix] == b[b.count - 1 - suffix] { suffix += 1 }
        let location = String(a[0..<prefix]).utf16.count
        let length = String(a[prefix..<(a.count - suffix)]).utf16.count
        return (location, length, String(b[prefix..<(b.count - suffix)]))
    }

    static func lines(_ text: String) -> [String] { text.components(separatedBy: "\n") }

    private static func counts(_ lines: [String]) -> [String: Int] {
        lines.reduce(into: [:]) { $0[$1, default: 0] += 1 }
    }

    private static func indexOfOccurrence(_ line: String, occurrence: Int, in lines: [String]) -> Int? {
        guard occurrence > 0 else { return nil }
        var found = 0
        for (index, candidate) in lines.enumerated() where candidate == line {
            found += 1
            if found == occurrence { return index }
        }
        return nil
    }
}

// MARK: - Lines

public enum StickyLines {
    /// Shift-Return in the capture field: the line goes on the end of the note, exactly as typed.
    public static func appending(_ line: String, to text: String) -> String {
        let clean = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return text }
        if text.isEmpty { return clean }
        return text.hasSuffix("\n") ? text + clean : text + "\n" + clean
    }

    /// The note with one line taken out, the occurrence nearest `near` (a line index) when the same words appear twice. Nil when the
    /// line isn't there any more (he changed it), so nothing else is touched.
    public static func removing(_ line: String, near index: Int, from text: String) -> String? {
        var all = StickyMerge.lines(text)
        let matches = all.indices.filter { all[$0] == line }
        guard let at = matches.min(by: { abs($0 - index) < abs($1 - index) }) else { return nil }
        all.remove(at: at)
        return all.joined(separator: "\n")
    }

    /// A list marker at the start: "- ", "* ", "• ", "[ ] ", "- [ ] ", "1. ", "2) ". What's left is the task's words.
    public static func strippingMarker(_ line: String) -> String {
        var rest = line.trimmingCharacters(in: .whitespaces)
        for bullet in ["- ", "* ", "\u{2022} ", "+ "] where rest.hasPrefix(bullet) {
            rest = String(rest.dropFirst(bullet.count)).trimmingCharacters(in: .whitespaces)
            break
        }
        if rest.hasPrefix("[ ] ") || rest.hasPrefix("[] ") { rest = String(rest.drop(while: { $0 != "]" }).dropFirst()).trimmingCharacters(in: .whitespaces) }
        let digits = rest.prefix(while: \.isNumber)
        if !digits.isEmpty, digits.count <= 2 {
            let after = rest.dropFirst(digits.count)
            if after.hasPrefix(". ") || after.hasPrefix(") ") { rest = String(after.dropFirst(2)).trimmingCharacters(in: .whitespaces) }
        }
        return rest
    }

    /// Verbs a task line usually starts with. Kept short and plain on purpose: a miss only means no offer, and he can still type it in.
    static let verbs: Set<String> = [
        "add", "apply", "ask", "back", "book", "bring", "build", "buy", "call", "cancel", "change", "chase", "check", "clean", "clear", "collect",
        "confirm", "contact", "cook", "copy", "draft", "design", "do", "download", "draw", "edit", "email", "export", "file", "fill", "finish",
        "fix", "follow", "get", "go", "hand", "install", "invoice", "learn", "make", "meet", "merge", "message", "move", "order", "organise",
        "organize", "pack", "pay", "phone", "pick", "plan", "post", "practise", "practice", "prepare", "print", "publish", "push", "read",
        "record", "register", "remind", "remove", "renew", "reply", "research", "return", "review", "revise", "ring", "schedule", "send",
        "set", "ship", "sign", "sort", "start", "study", "submit", "take", "test", "text", "tidy", "update", "upload", "wash", "water",
        "watch", "write",
    ]

    /// Conservative on purpose: a line is offered as a task when it starts with a verb from the list, or carries a date or repeat the
    /// capture field's own parser understands. Never a blank line, a heading ("# ...", or ending in ":"), a ticked "[x]" item, a line
    /// too short to be a title, or a long sentence (prose, not a task).
    public static func looksLikeTask(_ line: String, now: Date) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("#"), !trimmed.hasSuffix(":") else { return false }
        let lowered = trimmed.lowercased()
        if lowered.hasPrefix("[x]") || lowered.hasPrefix("- [x]") || lowered.hasPrefix("* [x]") { return false }
        let words = strippingMarker(trimmed)
        guard words.count >= 2, words.count <= 140 else { return false }
        let wordList = words.split(whereSeparator: \.isWhitespace)
        guard wordList.count <= 16 else { return false }
        let first = wordList.first.map { String($0).lowercased().trimmingCharacters(in: .punctuationCharacters) } ?? ""
        if verbs.contains(first) { return true }
        let parsed = parseDueText(words, now: now)
        return (parsed.dueDate != nil || parsed.recurring != nil) && parsed.title.count >= 2
    }
}

// MARK: - A task's own sticky

/// The working card's sticky, stored with no new table: a `task_logs` row with `action = 'sticky'`, the words in `note`, from/to status
/// NULL. The newest row per task is its sticky; an empty note clears it. The engine reads the same rows.
public enum TaskSticky {
    public static let action = "sticky"

    /// Rows as (log id, task id, note), in any order. The highest log id per task decides; an empty or blank note means none.
    public static func newest(_ rows: [(id: Int64, taskID: Int64, note: String?)]) -> [Int64: String] {
        var newest: [Int64: (id: Int64, note: String)] = [:]
        for row in rows where (newest[row.taskID]?.id ?? .min) < row.id {
            newest[row.taskID] = (row.id, row.note ?? "")
        }
        return newest.compactMapValues { entry in
            let words = entry.note.trimmingCharacters(in: .whitespacesAndNewlines)
            return words.isEmpty ? nil : words
        }
    }

    /// What gets written: one line, trimmed. Newlines become spaces.
    public static func clean(_ text: String) -> String {
        text.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
    }
}

extension TodoDatabase {
    /// Every open task's sticky, newest row each. Constrained to open task IDs first so we never scan the entire task_logs table.
    func taskStickies(_ connection: SQLiteConnection) throws -> [Int64: String] {
        let rows = try connection.rows(
            """
            SELECT l.id, l.task_id, l.note FROM task_logs l
            WHERE l.id IN (
                SELECT MAX(l2.id) FROM task_logs l2
                WHERE l2.task_id IN (SELECT id FROM tasks WHERE status IN ('todo', 'in_progress'))
                  AND l2.action = ?
                GROUP BY l2.task_id
            )
            """,
            [.text(TaskSticky.action)]
        ) { (id: $0.int(0), taskID: $0.int(1), note: $0.text(2)) }
        return TaskSticky.newest(rows)
    }

    /// One explicit commit of a task's sticky: a `task_logs` row, nothing else. Writes nothing when the words are already its sticky (or
    /// it has none and the words are empty). Returns whether a row was written. Never changes the task.
    @discardableResult
    public func setTaskSticky(taskID: Int64, note raw: String) throws -> Bool {
        let note = TaskSticky.clean(raw)
        let connection = try connect(readOnly: false)
        return try connection.transaction {
            guard try connection.rows("SELECT 1 FROM tasks WHERE id = ?", [.int(taskID)], { $0.int(0) }).first != nil else { throw TodoError.taskNotFound }
            let current = try connection.rows(
                "SELECT note FROM task_logs WHERE task_id = ? AND action = ? ORDER BY id DESC LIMIT 1",
                [.int(taskID), .text(TaskSticky.action)]
            ) { $0.text(0) ?? "" }.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard current != note else { return false }
            try connection.run(
                "INSERT INTO task_logs (task_id, action, from_status, to_status, note) VALUES (?, ?, NULL, NULL, ?)",
                [.int(taskID), .text(TaskSticky.action), .text(note)]
            )
            return true
        }
    }
}
