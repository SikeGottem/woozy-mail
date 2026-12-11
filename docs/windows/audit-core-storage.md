<!-- Engineering audit of WoozyMailCore, WoozyMailService, and WoozyTodoCore for the Windows port: every macOS/POSIX dependency, exact Win32/cross-platform replacement designs, security constraints, and Phase 2 file-by-file porting checklist. -->
# Windows Port Audit: Core & Storage (`WoozyMailCore`, `WoozyMailService`, `WoozyTodoCore`)

**Scope:** All 57 Swift source files across `Sources/WoozyMailCore/` (22), `Sources/WoozyMailService/` (5), and `Sources/WoozyTodoCore/` (30), plus their `Package.swift` target declarations and corresponding unit test contracts.  
**Constraints:** 100% macOS build & test parity (`#if os(Windows)` / `#if canImport(...)`), Swift 5 language mode under Swift 6.2 toolchain, strict adherence to `CONTRACT.md` and `SECURITY.md`.

---

## 1. Executive Summary

| Target | Total Files | Compile Blockers | Behavioral / Path / Security Fixes | Minor Polish (Copy / Keys) | Clean (0 Changes) |
|---|---:|---:|---:|---:|---:|
| `WoozyMailCore` | 22 | 3 | 4 | 4 | 11 |
| `WoozyMailService` | 5 | 2 | 1 | 0 | 2 |
| `WoozyTodoCore` | 30 | 14 | 3 | 2 | 11 |
| **Total** | **57** | **19** | **8** | **6** | **24** |

### Top Hidden Risks Discovered Beyond the Obvious Imports
1. **Nominal type collision if `CoreGraphics` shims are duplicated:** Both `WoozyMailCore` (`FlowGeometry.swift`) and `WoozyTodoCore` (5 explicit + **2 implicit** files: `DisplayText.swift`, `PanelContent.swift`) expose `public` APIs using `CGFloat`/`CGPoint`/`CGSize`/`CGRect`/`CGVector`. Downstream targets (`WoozyMailTodo`, `WoozyMail`) import **both** modules. Duplicating `public struct CGRect` in both modules causes compile-time ambiguity and incompatible types. **Solution:** one tiny shared target (`WoozyGeometry`, empty on macOS) re-exported via `@_exported` under `#if !canImport(CoreGraphics)`.
2. **Swift 6 `swift-foundation` `URL.path` leading-slash bug on Windows:** `URL(fileURLWithPath: "C:\\a\\b").path` returns `"/C:/a/b"` in Swift 6 `swift-foundation` (Issue #857). Passing `.path` to `sqlite3_open_v2`, Win32 `CreateFileW`, or external tools fails. Every C/Win32/SQLite call site must use `url.withUnsafeFileSystemRepresentation` via a shared `URL.nativeFilePath` helper.
3. **`SQLITE_ENABLE_FTS5` verification on `SwiftToolchainCSQLite`:** `MailStore.swift:61` executes `CREATE VIRTUAL TABLE IF NOT EXISTS threads_fts USING fts5(content, tokenize = 'unicode61 remove_diacritics 2')`. Upstream `swiftlang/swift-toolchain-sqlite` uses fixed compile flags and is built for SwiftPM/llbuild (which do not require FTS5). Phase 2 **must** verify `SELECT sqlite_compileoption_used('ENABLE_FTS5')` on Windows; if `0`, fall back to a local C target `CWoozySQLite` compiling the SQLite amalgamation with `.define("SQLITE_ENABLE_FTS5")`.
4. **`StickyNote.swift` & `StickyJournal.swift` have hidden POSIX/Darwin syscalls:** Beyond `InstanceLock.swift` and `Engine.swift`, `StickyNote.swift` calls Darwin-only `stat().st_mtimespec` (L35), POSIX `rename()`/`unlink()` (L52–53 — CRT `rename` fails with `EEXIST` on Windows when overwriting!), and POSIX `open(..., O_CLOEXEC, 0o600)` + `flock` + `usleep` (L66–74). `WoozyTodoCore/SQLite.swift` also calls POSIX `stat()` with `dev_t`/`ino_t` (L60–64, L171–175 — `st_ino` is always `0` on Windows UCRT!).
5. **`.cmd`/`.bat` argument injection ("BatBadBut", CVE-2024-24576):** Running `.cmd`/`.bat` wrappers via `cmd.exe /c` violates `CONTRACT.md`'s no-shell guarantee whenever untrusted data reaches arguments. `Tool.find` must prefer native `.exe` binaries (`gog.exe`, native `claude.exe`) and resolve npm `claude.cmd` directly to `node.exe <cli.js>` rather than invoking `cmd.exe`.
6. **Windows console-window flashing & pipe `CloseHandle` deadlock:** `Foundation.Process` on Windows spawns console children with a visible black window flash every 30s poll unless `CREATE_NO_WINDOW` is used, and closing a synchronous pipe `HANDLE` while a reader thread is blocked in `ReadFile` deadlocks on Windows unless `CancelSynchronousIo` or overlapped I/O is used.
7. **Windows reserved filenames in `AttachmentNames.safe`:** `MailTools.swift:115-127` allows `< > " | ? *`, trailing dots/spaces, and DOS device names (`CON`, `NUL`, `AUX`, `PRN`, `COM1`–`COM9`, `LPT1`–`LPT9`), which fail to write or open device handles on Windows.

---

## 2. Exhaustive Inventory of macOS / POSIX Dependencies

### 2.1 `Package.swift` (Relevant to These 3 Targets)
| Lines | Symbol / Setting | Platform Issue |
|---|---|---|
| L28 | `WoozyMailService`: `linkerSettings: [.linkedLibrary("sqlite3")]` | Windows has no system `sqlite3.lib`; must be `.when(platforms: [.macOS, .linux])` with conditional Windows SQLite dependency. |
| L36 | `WoozyTodoCore`: `linkerSettings: [.linkedLibrary("sqlite3")]` | Same as L28. |

### 2.2 `Sources/WoozyMailCore/`

| File | Lines | Category | Exact API / Assumption | Windows Impact |
|---|---|---|---|---|
| `FlowGeometry.swift` | L2, L14–34, L68–74, L82–122, L141–352, L411–510 | Apple SDK import | `import CoreGraphics`; `CGFloat`, `CGPoint`, `CGSize`, `CGRect` (`.minX`, `.midX`, `.maxX`, `.minY`, `.midY`, `.maxY`, `.width`, `.height`, `.origin`, `.size`, `.intersection(_:)`, `.isNull`, `.intersects(_:)`, `.insetBy` in tests, `.contains(_ rect:)` in tests). | Compile failure (`No such module 'CoreGraphics'`). |
| `Quarantine.swift` | L2, L8–13, L18 | Apple SDK + Darwin xattr | `import CoreServices`; `kLSQuarantineAgentNameKey`, `kLSQuarantineTypeKey`, `kLSQuarantineTypeOtherDownload`, `kLSQuarantineTimeStampKey`, `(url as NSURL).setResourceValue(properties, forKey: .quarantinePropertiesKey)`; Darwin 6-arg `getxattr(url.path, "com.apple.quarantine", nil, 0, 0, 0)`. | Compile failure (`No such module 'CoreServices'`, undeclared `getxattr`). |
| `Shell.swift` | L148, L458 | Path / URL | `URL(fileURLWithPath: executable)` | Works for Windows paths, ensure `Tool.find` returns native Windows paths. |
| `Shell.swift` | L150–156 | POSIX env / PATH | `let extra = ["/opt/homebrew/bin", "/usr/local/bin", NSHomeDirectory() + "/.local/bin", "/usr/bin", "/bin"]`; `env["PATH"] = ...joined(separator: ":")`. | Wrong separator (`:` vs `;`), Unix dirs, misses case-insensitive `"Path"` key in Win32 env block (creates duplicate `PATH`/`Path` entries). |
| `Shell.swift` | L168 | Null device | `FileHandle.nullDevice` | Portable (`NUL` on Windows Foundation), verify under Swift 6.2 Windows; if using Win32 `CreateProcessW`, open `NUL` handle explicitly. |
| `Shell.swift` | L208–231 | POSIX pipe / GCD | `handle.fileDescriptor`, `fcntl(fd, F_GETFL)`, `fcntl(fd, F_SETFL, flags \| O_NONBLOCK)`, `DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)`. | Compile & runtime failure: `fcntl`/`O_NONBLOCK` absent on Windows; `libdispatch` read sources only accept Winsock sockets, not pipe `HANDLE`s. |
| `Shell.swift` | L233–270 | Darwin pipe / write | `fcntl(fd, F_SETNOSIGPIPE, 1)` (Darwin-only), `fcntl(F_GETFL/F_SETFL, O_NONBLOCK)`, `DispatchSource.makeWriteSource(fileDescriptor: fd, queue: queue)`, `Darwin.write(fd, ...)`, `errno`, `EINTR`, `EAGAIN`, `EWOULDBLOCK`. | Compile failure (`F_SETNOSIGPIPE`, `Darwin.write`, `DispatchSource.makeWriteSource`). Windows has no `SIGPIPE`; broken pipe returns `ERROR_BROKEN_PIPE`. |
| `Shell.swift` | L282–304 | Darwin read | `Darwin.read(fd, &buffer, buffer.count)`, `errno`, `EINTR`, `EAGAIN`, `EWOULDBLOCK`. | Compile failure (`Darwin` module unavailable). |
| `Shell.swift` | L370–385 | POSIX signal | `kill(pid, SIGKILL)` after `killGrace`. | Compile failure (`kill`, `SIGKILL` unavailable). On Windows `Process.terminate()` / `TerminateProcess` / `TerminateJobObject` kills immediately. |
| `Shell.swift` | L413–424 | POSIX fd drain | `handle.fileDescriptor` passed to `drainReadFD`. | Compile failure; must cancel/drain Windows pipe reader safely without `CloseHandle` deadlock. |
| `Shell.swift` | L521–527 | POSIX tool lookup | `Tool.find`: hardcoded `/opt/homebrew/bin`, `/usr/local/bin`, `NSHomeDirectory() + "/.local/bin"`, `/usr/bin`; `FileManager.default.isExecutableFile(atPath:)`. | Never finds tools on Windows; ignores `Path` env var and `.exe`/`.cmd`/`.bat` extensions. |
| `Shell.swift` | L576–581 | C env lookup | `getenv("WOOZY_MAIL_TZ")` | MSVC deprecates `getenv` and uses ANSI codepage; replace with `ProcessInfo.processInfo.environment["WOOZY_MAIL_TZ"]`. |
| `Log.swift` | L132, L142–143, L152 | Permissions / `URL.path` | `attributes: [.posixPermissions: 0o600]`; `url.path`; `attributes[.size] as? Int`. | `.posixPermissions` is ignored/no-op on Windows (NTFS user profile ACLs already isolate `%LOCALAPPDATA%`/`%USERPROFILE%`). `url.path` may start with `/C:/` in Swift 6 Windows; cast `(attrs[.size] as? NSNumber)?.intValue` for `UInt64`/`NSNumber` safety. |
| `Models.swift` | L514 | Permissions / `URL.path` | `FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)` | No-op on Windows; use `url.nativeFilePath` and guard `.posixPermissions` with `#if !os(Windows)`. |
| `MailTools.swift` | L115–127 | Filename safety | `AttachmentNames.safe(_:)` only splits on `/\:` and strips control chars & leading `.`. | Security/reliability bug on Windows: allows `< > " \| ? *`, trailing dots/spaces, and reserved DOS device names (`CON`, `NUL`, `AUX`, `PRN`, `COM1`–`9`, `LPT1`–`9`). |
| `BodyHTML.swift` | L67 | CSS polish | `font: 15px/1.5 -apple-system, "SF Pro Text", "Helvetica Neue", sans-serif;` | Compiles & runs; add `"Segoe UI", system-ui` fallback before `sans-serif` for clean WebView2 typography. |
| `Protocols.swift` | L141, L148, L266 | Copy | `"Nothing on this Mac..."` | Minor macOS copy; optionally generalize or keep for macOS tests. |
| `TaskList.swift` | L64 | Copy | `"...on this Mac."` | Minor macOS copy. |
| `TasksFile.swift` | L198 | Error userInfo | `(error as NSError).userInfo[NSDebugDescriptionErrorKey]` | Works on Windows Foundation; `DecodingError` branch on L199 already captures line info in `swift-foundation`. |

### 2.3 `Sources/WoozyMailService/`

| File | Lines | Category | Exact API / Assumption | Windows Impact |
|---|---|---|---|---|
| `MailStore.swift` | L2, L25, L146–147, L153 | Apple SDK import | `import CryptoKit`; `SHA256.Digest`, `SHA256.hash(data: Data(html.utf8))`. | Compile failure (`No such module 'CryptoKit'`). |
| `MailStore.swift` | L61 | SQLite FTS5 | `CREATE VIRTUAL TABLE IF NOT EXISTS threads_fts USING fts5(content, tokenize = 'unicode61 remove_diacritics 2');` | **Runtime failure** (`no such module: fts5`) if Windows SQLite is not compiled with `-DSQLITE_ENABLE_FTS5`. |
| `SQLite.swift` | L3, L18–25, L43–51, L60, L69–70, L74, L77, L84–85, L93–96, L127–134, L139, L144–150, L158–167, L175, L182–183 | Apple SDK import | `import SQLite3`; C SQLite APIs; `unsafeBitCast(-1, to: sqlite3_destructor_type.self)`. | Compile failure (`No such module 'SQLite3'`); switch to `SwiftToolchainCSQLite` (or `CWoozySQLite` with FTS5) when `!canImport(SQLite3)`. |
| `LiveMailService.swift` | L99, L766 | `URL.path` | `MailStore(path: storePath.path)`; `fileExists(atPath: known.path)`. | `storePath.path` may return `"/C:/..."` on Swift 6 Windows, causing `SQLITE_CANTOPEN`; use `nativeFilePath`. |
| `LiveMailService.swift` | L1031 | C math | `pow(2, Double(max(attempts, 1) - 1))` | Ensure math import (`#if canImport(ucrt) import ucrt #endif`) or replace with `Double(1 << min(max(attempts, 1) - 1, 30))` (pure Swift, exact for integer exponents). |
| `LiveMailService.swift` | L357, L397, L408 | Copy | `"...on this Mac."` | Minor macOS copy. |

### 2.4 `Sources/WoozyTodoCore/`

| File | Lines | Category | Exact API / Assumption | Windows Impact |
|---|---|---|---|---|
| `CursorIntent.swift` | L2, L8, L19–130, L164, L201–369, L397, L405, L413, L440–552 | Apple SDK + math | `import CoreGraphics`; `CGFloat`, `CGPoint`, `CGRect` (`.contains(_:)`, `.insetBy`, `.offsetBy`, `.minX/maxX/minY/maxY`), **`CGVector`**; `hypot` (L249, 250, 471, 502). | Compile failure (`CoreGraphics`). |
| `RowChips.swift` | L2, L174–191 | Apple SDK import | `import CoreGraphics`; `CGFloat`. | Compile failure (`CoreGraphics`). |
| `StageGeometry.swift` | L2, L14–134, L137–242 | Apple SDK + math | `import CoreGraphics`; `CGFloat`, `CGPoint`, `CGSize`, `CGRect`, `CGVector`; `ceil` (L134); L229 `appsWithTheList = ["com.woozy.mail"]`. | Compile failure (`CoreGraphics`); note Windows frontmost-app ID (exe name / AUMID). |
| `StepAsideSignals.swift` | L2, L54–95, L104–180 | Apple SDK + math | `import CoreGraphics`; `CGFloat`, `CGPoint`, `CGRect`, `CGVector`; `hypot` (L94, 130, 157). | Compile failure (`CoreGraphics`). |
| `Subtasks.swift` | L2, L162–164 | Apple SDK import | `import CoreGraphics`; `CGPoint`, `CGRect.contains(_:)`. | Compile failure (`CoreGraphics`). |
| `DisplayText.swift` | L75, L79 | **Implicit `CGFloat`** | Uses `CGFloat` **without** `import CoreGraphics` (relies on Darwin `Foundation` re-export). | Compile failure on Windows unless `CGFloat` is re-exported in module scope! |
| `PanelContent.swift` | L247, L383–448, L867, L1019, L1113, L1205, L1686–1711 | **Implicit `CGFloat`** + math + copy | Uses `CGFloat` **without** `import CoreGraphics`; `ceil` (L867, 1113); copy L713 (`Applications`), L750/1077 (`this Mac`), L906 (`in Terminal`). | Compile failure on Windows without module-level `CGFloat` shim! |
| `DatabaseCreation.swift` | L3, L10, L13, L21–51 | SQLite3 + paths | `import SQLite3`; `NSHomeDirectory()`; `url.path` to `sqlite3_open_v2`. | Compile failure (`SQLite3`); `url.path` leading-slash hazard on Windows. |
| `ProjectStore.swift` | L3, L865–871 | SQLite3 | `import SQLite3`; `sqlite3_column_count/name/type/double`, `SQLITE_NULL/INTEGER/FLOAT`. | Compile failure (`SQLite3`). |
| `SQLite.swift` | L3, L60–64, L120–131, L138–168, L171–179, L184–379 | SQLite3 + **POSIX `stat`** + paths | `import SQLite3`; **`dev_t`, `ino_t`, `stat(path, &info)`, `info.st_dev`, `info.st_ino`** (L60–64, L171–175); `url.path` (L120, 122, 124, 178). | Compile failure (`SQLite3`, `dev_t`/`ino_t` mismatch); UCRT `stat().st_ino` is ALWAYS `0` on Windows (breaks `MetaCache` invalidation on DB replacement!). |
| `Engine.swift` | L2, L38–42, L47, L64, L73–84, L182–342 | Darwin + POSIX spawn/poll/kill/launchd | `import Darwin`; `StartPlan.decode` checks `script.hasPrefix("/")`, `.command`, `/briefs` (L38–40); `helperStartArguments(uid: uid_t)` (L47); `python = "/usr/bin/python3"` (L64); `defaultWoozyctl` tilde/`NSHomeDirectory()` (L76–78); `isExecutableFile` on Python script (L84); `pipe`, `fcntl(FD_CLOEXEC/O_NONBLOCK)`, `posix_spawn*`, `/dev/null`, `POSIX_SPAWN_SETPGROUP`, `strdup`/`free`, `kill`, `waitpid`, `pollfd`/`poll`, `Darwin.read`, `usleep`, wait status bitmask (L182–342). | Complete compile failure on Windows (`Darwin`, `uid_t`, `posix_spawn`, `poll`, `kill`, `waitpid`, `usleep`); wrong Python/script/extension rules. |
| `InstanceLock.swift` | L6, L9–10, L17–31 | POSIX file lock | `open(path, O_RDWR \| O_CREAT \| O_CLOEXEC, 0o600)`, `flock(opened, LOCK_EX \| LOCK_NB)`, `close(opened)`; case-sensitive DB path hash. | Compile failure (`O_CLOEXEC`, `flock`, `LOCK_EX`, `LOCK_NB`). |
| `StickyNote.swift` | L20, L32–37, L41, L52–55, L64–76 | **Darwin `stat` + POSIX `rename`/`unlink`/`open`/`flock`/`usleep`** | `NSHomeDirectory()` (L20); `stat()` + `info.st_mtimespec` + `info.st_ino` (L33–36); `rename(temp.path, url.path)` + `unlink(temp.path)` (L52–53); `open(lockURL.path, O_WRONLY \| O_APPEND \| O_CREAT \| O_CLOEXEC, 0o600)` + `flock(LOCK_EX \| LOCK_NB / LOCK_UN)` + `usleep(10_000)` + `close` (L66–74). | Compile failure (`st_mtimespec`, `O_CLOEXEC`, `flock`, `usleep`); **runtime failure**: CRT `rename()` fails with `EEXIST` if target file already exists on Windows, and uses ANSI codepage! |
| `StickyJournal.swift` | L60, L67, L99–105, L122, L126 | POSIX `rename` + paths | `NSHomeDirectory()` (L60); `rename(legacy.path, destination.path)` (L126); `url.path` (L67, 99, 101, 105, 122). | CRT `rename` uses ANSI codepage on Windows (breaks non-ASCII user profiles); replace with `FileManager.default.moveItem` or Win32 `MoveFileExW`. |
| `Plan.swift` | L652–654, L677–698, L711, L716 | Paths / case-sensitivity | `NSHomeDirectory()`; `(override as NSString).expandingTildeInPath`; `samePath` case-sensitive `==` (L691); `url.path`. | `samePath` false-negatives on differing drive-letter case (`C:` vs `c:`) or `/` vs `\`; `url.path` leading `/` issue. |
| `TodoDatabase.swift` | L29–38 | Paths | `NSHomeDirectory()`; `(override as NSString).expandingTildeInPath`; `url.path` + `"-wal"` (L38). | `url.path` leading `/` issue; MSYS2 `HOME` pitfall if `USERPROFILE` not preferred. |
| `TodoBarRules.swift` | L8, L18–20, L38, L138–140 | macOS bundle / launchd / paths | `executableName = "WoozyTodo"` (vs `.exe` on Windows); `standaloneAgentURL` hardcoded `Library/LaunchAgents/*.plist`; `samePlace` case-sensitive path comparison. | `samePlace` case-sensitivity mismatch; LaunchAgents concept does not exist on Windows. |
| `KeyRouting.swift` | L4–22, L182, L190–198 | macOS keycodes / copy | Carbon virtual key codes (`returnKey = 36`, etc., plain `UInt16`); `⌘⏎`, `⌘[`, `⌘]`, `Option-Space` in hints. | Compiles cleanly; Windows UI maps `VK_*` -> `KeyCode` and may adapt hint wording (`Ctrl+Enter`, `Alt+Space`). |
| `Tutorial.swift` | L20, L23 | Copy | `"Return"`, `"Option-Space"`. | Compiles cleanly; optional Windows hint copy (`Enter`, `Alt+Space`). |

---

## 3. Exact Windows Replacement Designs

### 3.1 Cross-Cutting Platform Path Utilities (Shared Foundation Helpers)

Because Swift 6's `swift-foundation` returns `"/C:/..."` from `URL.path` on Windows and NTFS paths are case-insensitive, add a tiny internal/public helper (in a new shared `WoozyCompat` / `WoozyGeometry` target, or duplicated only if no shared target is added — **shared target strongly recommended**):

```swift
// Cross-platform filesystem path helpers avoiding Swift 6 Windows URL.path leading-slash bugs and POSIX tilde assumptions.
import Foundation

public extension URL {
    /// Native OS filesystem path (e.g. "C:\Users\...\mail.db" on Windows, "/Users/.../mail.db" on macOS).
    /// Safe to pass to sqlite3_open_v2, Win32 CreateFileW, FileManager, and child process arguments.
    var nativeFilePath: String {
        #if os(Windows)
        return withUnsafeFileSystemRepresentation { ptr in
            if let ptr { return String(cString: ptr) }
            // Fallback strip of RFC 8089 leading slash before drive letter: "/C:/..." -> "C:/..."
            let raw = self.path
            if raw.count >= 3, raw.first == "/", raw[raw.index(after: raw.startIndex)].isLetter,
               raw[raw.index(raw.startIndex, offsetBy: 2)] == ":" {
                return String(raw.dropFirst())
            }
            return raw
        }
        #else
        return self.path
        #endif
    }
}

public enum PlatformPaths {
    /// Canonical user home directory: prefers %USERPROFILE% on Windows (avoiding MSYS2/Git Bash POSIX HOME=/c/...), NSHomeDirectory() on macOS.
    public static func homeDirectory(environment: [String: String] = ProcessInfo.processInfo.environment) -> String {
        #if os(Windows)
        if let profile = environmentCaseInsensitive("USERPROFILE", in: environment), !profile.isEmpty {
            return profile
        }
        return FileManager.default.homeDirectoryForCurrentUser.nativeFilePath
        #else
        return NSHomeDirectory()
        #endif
    }

    /// Expands leading "~", "~/", or "~\" against `homeDirectory`.
    public static func expandTilde(_ raw: String, homeDirectory: String? = nil) -> String {
        #if os(Windows)
        guard raw == "~" || raw.hasPrefix("~/") || raw.hasPrefix("~\\") else { return raw }
        let home = homeDirectory ?? Self.homeDirectory()
        if raw == "~" { return home }
        let tail = String(raw.dropFirst(2))
        return URL(fileURLWithPath: home).appendingPathComponent(tail).nativeFilePath
        #else
        return (raw as NSString).expandingTildeInPath
        #endif
    }

    /// Case-insensitive, separator-normalized equality on Windows; resolvingSymlinksInPath equality on POSIX.
    public static func samePath(_ a: String, _ b: String) -> Bool {
        let lhs = URL(fileURLWithPath: a).resolvingSymlinksInPath().standardizedFileURL.nativeFilePath
        let rhs = URL(fileURLWithPath: b).resolvingSymlinksInPath().standardizedFileURL.nativeFilePath
        #if os(Windows)
        return lhs.replacingOccurrences(of: "/", with: "\\")
            .caseInsensitiveCompare(rhs.replacingOccurrences(of: "/", with: "\\")) == .orderedSame
        #else
        return lhs == rhs
        #endif
    }

    /// Case-insensitive environment lookup (Windows env keys like "Path" vs "PATH" vary in casing).
    public static func environmentCaseInsensitive(_ name: String, in env: [String: String]) -> String? {
        if let exact = env[name] { return exact }
        #if os(Windows)
        return env.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
        #else
        return nil
        #endif
    }
}
```

---

### 3.2 `CoreGraphics` (`CGFloat` / `CGPoint` / `CGSize` / `CGRect` / `CGVector`) -> Portable Geometry Shims

#### Architecture (Avoiding Cross-Module Type Collisions)
- **Add target `WoozyGeometry`** in `Package.swift` (zero dependencies; empty when `canImport(CoreGraphics)` so macOS has zero binary/ABI delta).
- Both `WoozyMailCore` and `WoozyTodoCore` depend on `WoozyGeometry` and each contain a 6-line `GeometryCompat.swift`:
  ```swift
  // Re-exports CoreGraphics on Apple platforms or the portable geometry shims when CoreGraphics is unavailable.
  #if canImport(CoreGraphics)
  @_exported import CoreGraphics
  #else
  @_exported import WoozyGeometry
  #endif
  ```
- Guard existing `import CoreGraphics` statements in the **6 explicit files** (`WoozyMailCore/FlowGeometry.swift`, `WoozyTodoCore/{CursorIntent,RowChips,StageGeometry,StepAsideSignals,Subtasks}.swift`) with `#if canImport(CoreGraphics) import CoreGraphics #endif` (or remove since `GeometryCompat.swift` re-exports it — guarding keeps explicit per-file intent clear).
- **Implicit-`CGFloat` files (`DisplayText.swift`, `PanelContent.swift`)** automatically resolve `CGFloat` via `GeometryCompat.swift` with zero edits to those files!
- **Why `public typealias CGFloat = Double` (NOT `struct CGFloat`):** Swift's implicit `CGFloat <-> Double` conversion (SE-0307) is compiler magic restricted to Apple's `CoreGraphics.CGFloat`. Files like `CursorIntent.swift:247` (`(now.point.x - middle.x) / recentSpan` where `recentSpan: TimeInterval`) and `StepAsideSignalTests.swift:14` (`velocity.dx * $0`) mix `CGFloat` and `Double` directly. `typealias CGFloat = Double` makes all mixed arithmetic compile with zero call-site casts.

#### Exact Required Shim (`Sources/WoozyGeometry/Geometry.swift`)
```swift
// Portable CoreGraphics geometry types (CGFloat, CGPoint, CGSize, CGVector, CGRect) for platforms without CoreGraphics.
#if !canImport(CoreGraphics)
import Foundation

public typealias CGFloat = Double

public struct CGPoint: Hashable, Sendable, Codable {
    public var x: CGFloat
    public var y: CGFloat

    public static let zero = CGPoint(x: 0, y: 0)

    public init(x: CGFloat = 0, y: CGFloat = 0) {
        self.x = x
        self.y = y
    }

    public init(x: Int, y: Int) {
        self.x = CGFloat(x)
        self.y = CGFloat(y)
    }
}

public struct CGSize: Hashable, Sendable, Codable {
    public var width: CGFloat
    public var height: CGFloat

    public static let zero = CGSize(width: 0, height: 0)

    public init(width: CGFloat = 0, height: CGFloat = 0) {
        self.width = width
        self.height = height
    }

    public init(width: Int, height: Int) {
        self.width = CGFloat(width)
        self.height = CGFloat(height)
    }
}

public struct CGVector: Hashable, Sendable, Codable {
    public var dx: CGFloat
    public var dy: CGFloat

    public static let zero = CGVector(dx: 0, dy: 0)

    public init(dx: CGFloat = 0, dy: CGFloat = 0) {
        self.dx = dx
        self.dy = dy
    }

    public init(dx: Int, dy: Int) {
        self.dx = CGFloat(dx)
        self.dy = CGFloat(dy)
    }
}

public struct CGRect: Hashable, Sendable, Codable {
    public var origin: CGPoint
    public var size: CGSize

    public static let zero = CGRect(origin: .zero, size: .zero)
    public static let null = CGRect(x: .infinity, y: .infinity, width: 0, height: 0)

    public init(origin: CGPoint = .zero, size: CGSize = .zero) {
        self.origin = origin
        self.size = size
    }

    public init(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) {
        self.origin = CGPoint(x: x, y: y)
        self.size = CGSize(width: width, height: height)
    }

    public init(x: Int, y: Int, width: Int, height: Int) {
        self.origin = CGPoint(x: CGFloat(x), y: CGFloat(y))
        self.size = CGSize(width: CGFloat(width), height: CGFloat(height))
    }

    public var isNull: Bool { origin.x.isInfinite || origin.y.isInfinite }
    public var isEmpty: Bool { isNull || size.width == 0 || size.height == 0 }

    public var standardized: CGRect {
        guard !isNull else { return .null }
        let x = size.width < 0 ? origin.x + size.width : origin.x
        let y = size.height < 0 ? origin.y + size.height : origin.y
        return CGRect(x: x, y: y, width: abs(size.width), height: abs(size.height))
    }

    public var width: CGFloat { isNull ? 0 : abs(size.width) }
    public var height: CGFloat { isNull ? 0 : abs(size.height) }
    public var minX: CGFloat { isNull ? .infinity : standardized.origin.x }
    public var maxX: CGFloat { isNull ? .infinity : standardized.origin.x + standardized.size.width }
    public var midX: CGFloat { isNull ? .infinity : (minX + maxX) / 2 }
    public var minY: CGFloat { isNull ? .infinity : standardized.origin.y }
    public var maxY: CGFloat { isNull ? .infinity : standardized.origin.y + standardized.size.height }
    public var midY: CGFloat { isNull ? .infinity : (minY + maxY) / 2 }

    public func offsetBy(dx: CGFloat, dy: CGFloat) -> CGRect {
        guard !isNull else { return .null }
        return CGRect(origin: CGPoint(x: origin.x + dx, y: origin.y + dy), size: size)
    }

    public func insetBy(dx: CGFloat, dy: CGFloat) -> CGRect {
        guard !isNull else { return .null }
        let s = standardized
        let w = s.size.width - 2 * dx
        let h = s.size.height - 2 * dy
        guard w >= 0, h >= 0 else { return .null }
        return CGRect(x: s.origin.x + dx, y: s.origin.y + dy, width: w, height: h)
    }

    /// Half-open [minX, maxX) x [minY, maxY), matching CoreGraphics CGRectContainsPoint.
    public func contains(_ point: CGPoint) -> Bool {
        guard !isNull, !isEmpty else { return false }
        return point.x >= minX && point.x < maxX && point.y >= minY && point.y < maxY
    }

    /// Matching CoreGraphics CGRectContainsRect.
    public func contains(_ rect: CGRect) -> Bool {
        guard !isNull, !rect.isNull, !rect.isEmpty else { return false }
        return rect.minX >= minX && rect.maxX <= maxX && rect.minY >= minY && rect.maxY <= maxY
    }

    /// Matching CoreGraphics CGRectIntersection (returns .null if disjoint; 0-area rect if edges touch).
    public func intersection(_ other: CGRect) -> CGRect {
        guard !isNull, !other.isNull else { return .null }
        let x1 = max(minX, other.minX)
        let y1 = max(minY, other.minY)
        let x2 = min(maxX, other.maxX)
        let y2 = min(maxY, other.maxY)
        guard x2 >= x1, y2 >= y1 else { return .null }
        return CGRect(x: x1, y: y1, width: x2 - x1, height: y2 - y1)
    }

    /// Matching CoreGraphics CGRectIntersectsRect: touching edges with zero overlap return false.
    public func intersects(_ other: CGRect) -> Bool {
        guard !isNull, !other.isNull, !isEmpty, !other.isEmpty else { return false }
        return minX < other.maxX && maxX > other.minX && minY < other.maxY && maxY > other.minY
    }
}
#endif
```

**C Math Functions (`hypot`, `ceil`, `pow`):** On Windows, verify `Foundation` re-exports `ucrt` math (`hypot`, `ceil`, `pow`); add `#if canImport(ucrt) import ucrt #endif` in `CursorIntent.swift`, `StepAsideSignals.swift`, `StageGeometry.swift`, `PanelContent.swift`, and `LiveMailService.swift` (or use `x.rounded(.up)` for `ceil`).

---

### 3.3 `CoreServices` `Quarantine` -> NTFS Alternate Data Stream `:Zone.Identifier`

**File:** `Sources/WoozyMailCore/Quarantine.swift`  
**Security Rule (`SECURITY.md`):** Every fetched email attachment must be quarantined; `mark(_:)` throws if quarantine cannot be applied. Never write sender emails or private URLs into the ADS payload.

```swift
// Marks a file fetched from an email as downloaded from the internet (com.apple.quarantine on macOS, NTFS :Zone.Identifier on Windows), so the OS checks it before opening.
import Foundation
#if canImport(CoreServices)
import CoreServices
#elseif os(Windows)
import WinSDK
#endif

public enum Quarantine {
    #if os(Windows)
    private static let zoneStreamSuffix = ":Zone.Identifier"
    private static let zonePayload = "[ZoneTransfer]\r\nZoneId=3\r\n"

    private static func streamPath(for url: URL) throws -> String {
        let base = url.nativeFilePath
        // Reject paths that already name an alternate stream after the drive colon (e.g. "C:\foo:bar").
        let afterDrive = base.count >= 2 && base[base.index(after: base.startIndex)] == ":"
            ? base.dropFirst(2) : Substring(base)
        guard !afterDrive.contains(":") else {
            throw MailError("Attachment path contains an invalid stream separator.")
        }
        return base + zoneStreamSuffix
    }
    #endif

    public static func mark(_ url: URL) throws {
        #if canImport(CoreServices)
        let properties: [String: Any] = [
            kLSQuarantineAgentNameKey as String: "Woozy Mail",
            kLSQuarantineTypeKey as String: kLSQuarantineTypeOtherDownload as String,
            kLSQuarantineTimeStampKey as String: Date(),
        ]
        try (url as NSURL).setResourceValue(properties, forKey: .quarantinePropertiesKey)
        #elseif os(Windows)
        let adsPath = try streamPath(for: url)
        let handle: HANDLE = adsPath.withCString(encodedAs: UTF16.self) { wide in
            CreateFileW(
                wide,
                DWORD(GENERIC_WRITE),
                DWORD(FILE_SHARE_READ),
                nil,
                DWORD(CREATE_ALWAYS),
                DWORD(FILE_ATTRIBUTE_NORMAL),
                nil
            )
        }
        guard handle != INVALID_HANDLE_VALUE else {
            throw MailError("Could not quarantine attachment (Win32 error \(GetLastError())).")
        }
        defer { CloseHandle(handle) }
        let bytes = Array(zonePayload.utf8)
        var written: DWORD = 0
        let ok = bytes.withUnsafeBytes { raw -> Bool in
            guard let ptr = raw.baseAddress else { return false }
            return WriteFile(handle, ptr, DWORD(bytes.count), &written, nil)
        }
        guard ok, Int(written) == bytes.count else {
            throw MailError("Could not write attachment quarantine data (Win32 error \(GetLastError())).")
        }
        #endif
    }

    public static func isMarked(_ url: URL) -> Bool {
        #if canImport(CoreServices)
        return getxattr(url.path, "com.apple.quarantine", nil, 0, 0, 0) > 0
        #elseif os(Windows)
        guard let adsPath = try? streamPath(for: url) else { return false }
        let handle: HANDLE = adsPath.withCString(encodedAs: UTF16.self) { wide in
            CreateFileW(
                wide,
                DWORD(GENERIC_READ),
                DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE),
                nil,
                DWORD(OPEN_EXISTING),
                DWORD(FILE_ATTRIBUTE_NORMAL),
                nil
            )
        }
        guard handle != INVALID_HANDLE_VALUE else { return false }
        defer { CloseHandle(handle) }
        var buffer = [UInt8](repeating: 0, count: 4096)
        var readCount: DWORD = 0
        let ok = ReadFile(handle, &buffer, DWORD(buffer.count), &readCount, nil)
        guard ok, readCount > 0 else { return false }
        let text = String(decoding: buffer[0..<Int(readCount)], as: UTF8.self)
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        return lines.contains("[zonetransfer]") && lines.contains { line in
            guard line.hasPrefix("zoneid="), let id = Int(line.dropFirst(7)) else { return false }
            return id >= 3
        }
        #else
        return false
        #endif
    }
}
```

**Companion Security Fix in `Sources/WoozyMailCore/MailTools.swift` (`AttachmentNames.safe`, L115–127):**
Sanitize Windows-hostile characters unconditionally (or under `#if os(Windows)` — doing it cross-platform is strictly safer and preserves all existing safe filenames):
- Strip `< > " | ? *` in addition to splitting on `/\:` and stripping control characters.
- Strip trailing dots `.` and trailing spaces (Windows NTFS silently strips trailing dots/spaces, which breaks exact path matching and ADS attachment!).
- If the stem (uppercased, before first `.`) matches a reserved Windows DOS device name (`CON`, `PRN`, `AUX`, `NUL`, `COM1`–`COM9`, `LPT1`–`LPT9`), prefix with `"_"` (e.g., `CON.pdf` -> `_CON.pdf`).

**FAT32 / exFAT Note:** Non-NTFS filesystems do not support ADS and return `ERROR_INVALID_NAME` (123) / `ERROR_INVALID_FUNCTION` (1). `mark(_:)` **must** still throw (matching `SECURITY.md` and macOS behavior). Woozy Mail always downloads attachments to `%LOCALAPPDATA%` / `%TEMP%` on the NTFS OS volume.

---

### 3.4 `Shell.swift` (`ProcessSession`, `Tool.find`, `LocalTime`) & `StreamingShell.swift`

**Files:** `Sources/WoozyMailCore/Shell.swift`, `Sources/WoozyMailCore/StreamingShell.swift`

#### A. `ProcessSession` on Windows
Keep the macOS GCD `DispatchSourceRead`/`DispatchSourceWrite` implementation intact inside `#if !os(Windows)`. Add a dedicated `#if os(Windows)` execution path inside `ProcessSession` using the same state machine (`queue`, `outData`, `errData`, `outDecoder`, `errDecoder`, `maxOutputBytes`, `timeoutTimer`, `drainTimer`, `didTimeOut`, `wasCancelled`, `finished`, `onOutput`):

1. **Environment merging (case-insensitive `Path`):**
   - Start from `ProcessInfo.processInfo.environment`.
   - Find the existing PATH key case-insensitively (`let pathKey = env.keys.first { $0.caseInsensitiveCompare("PATH") == .orderedSame } ?? "Path"`).
   - Remove any differently-cased duplicate PATH keys.
   - Prepend Windows extra tool directories (joining with `";"`):
     - App binary directory (`Bundle.main.executableURL?.deletingLastPathComponent().nativeFilePath`)
     - `%USERPROFILE%\.local\bin`
     - `%LOCALAPPDATA%\Microsoft\WinGet\Links`
     - `%USERPROFILE%\scoop\shims`
     - `%APPDATA%\npm`
     - `C:\ProgramData\chocolatey\bin`
   - Set `env["TZ"] = LocalTime.identifier`.
   - Merge caller `environment ?? [:]` case-insensitively so an override replaces any differently-cased inherited key.

2. **Spawning & Process Tree Termination (Recommended: Win32 `CreateProcessW` + Job Object + `CREATE_NO_WINDOW`; Alternative: `Foundation.Process`):**
   - **Why Win32 `CreateProcessW` + Job Object is strongly preferred over `Foundation.Process` on Windows:**
     - `CREATE_NO_WINDOW` (`0x08000000`) suppresses black console window flashes when background polling runs `gog.exe` or `claude.exe` from a WinUI/Win32 GUI process.
     - Creating the child `CREATE_SUSPENDED`, assigning it to an anonymous Job Object (`CreateJobObjectW` + `SetInformationJobObject` with `JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE`), then `ResumeThread`, ensures:
       - `terminate()` calls `TerminateJobObject(job, 1)` (terminating the child **and** all grandchildren immediately — no POSIX `kill(pid, SIGKILL)` or `killTimer` needed!).
       - Even if Woozy Mail crashes, closing the Job handle cleans up all running children.
     - Passing `lpApplicationName = wideExecutable` and `lpCommandLine = wideQuotedArgs` (quoted via standard MSVCRT `CommandLineToArgvW` quoting rules: double `\` before `"` and trailing `\`, wrap in `"` if space/tab/empty) guarantees **zero shell interpretation** (`CONTRACT.md` hard rule).
   - **If Phase 2 initially uses `Foundation.Process` for velocity:**
     - `process.executableURL = URL(fileURLWithPath: executable)`
     - `process.arguments = arguments`
     - `process.standardInput = inputPipe ?? FileHandle.nullDevice`
     - `terminate(_:)`: simply call `process.terminate()` (which invokes Win32 `TerminateProcess` immediately — omit `killTimer` and `kill(pid, SIGKILL)` under `#if os(Windows)`).
     - **Known caveat to address before Phase 4 GUI ship:** `Foundation.Process` does not pass `CREATE_NO_WINDOW` or attach a Job Object, causing console flashes in GUI mode and leaving grandchild processes alive on timeout.

3. **Pipe Reading & Stdin Writing Without `DispatchSource` / `Darwin.read` / `Darwin.write`:**
   - **Stdout & Stderr:** Do **not** use `DispatchSource.makeReadSource` (unsupported for Win32 anonymous pipes) or `FileHandle.readabilityHandler` (deadlock-prone in `swift-corelibs-foundation` on Windows). Instead, spawn two lightweight reader `Thread`s (recording each thread's `HANDLE` via `DuplicateHandle` / `GetCurrentThread()` or using Win32 `ReadFile` on the pipe read `HANDLE`):
     - Loop `ReadFile(pipeReadHandle, &buffer, 16_384, &bytesRead, nil)` (or `FileHandle.read(upToCount: 16_384)`).
     - On `bytesRead > 0`: dispatch chunk onto `self.queue` -> `appendCaptured` (respecting `maxOutputBytes`) + `outDecoder`/`errDecoder.decode` + `onOutput(piece)`.
     - On `bytesRead == 0` or `ERROR_BROKEN_PIPE` (109) or `ERROR_OPERATION_ABORTED` (995): dispatch `closeReadSource(isStdout:)` onto `self.queue` and exit thread cleanly.
   - **Stdin (when `stdinData != nil`):** Spawn a lightweight writer `Thread` that writes `stdinData` in 16 KB slices using `WriteFile` (or `FileHandle.write(contentsOf:)`), catching `ERROR_BROKEN_PIPE` / `ERROR_NO_DATA` cleanly (no `SIGPIPE` on Windows!), then immediately closes the write `HANDLE` so the child receives EOF.
   - **Avoiding `CloseHandle` Deadlock on `drainGrace` / Timeout / Cancel:**
     - On Windows, calling `CloseHandle` on a pipe while another thread is blocked in synchronous `ReadFile` can deadlock!
     - In `forceCloseOpenPipes()` / `finish()`: call `CancelSynchronousIo(readerThreadHandle)` (Win32 Vista+) on any active reader/writer thread handle **before** waiting/closing handles! `ReadFile` / `WriteFile` immediately unwinds with `ERROR_OPERATION_ABORTED` (995), guaranteeing bounded exit within `drainGrace` (passes `runnerDoesNotHangWhenGrandchildHoldsPipeOpen` & `grandchildHoldingPipeOpenDrainsWithinBoundWithoutCrashing`!) and zero leaked threads.

4. **`.cmd` / `.bat` Security Handling (CVE-2024-24576 "BatBadBut" Compliance):**
   - `CreateProcessW` cannot execute `.cmd`/`.bat` files directly without `cmd.exe`, and `cmd.exe` interprets `& | < > ^ % !` in arguments — violating `CONTRACT.md` ("never through a shell").
   - **Rules for Windows:**
     1. Prefer `.exe` over `.cmd`/`.bat` in `Tool.find` (`.exe` first!).
     2. For npm-installed `claude.cmd`: detect `.cmd` shim pointing to `node_modules\@anthropic-ai\claude-code\cli.js` and rewrite invocation to `[nodeExe, cliJs] + arguments` directly via `CreateProcessW` (zero `cmd.exe`).
     3. If a `.cmd`/`.bat` cannot be unwrapped to a native `.exe`, reject any argument containing `\r`, `\n`, `\0`, or unsafe `cmd.exe` metacharacters (`&|<>^%"!`) — or refuse `.cmd`/`.bat` execution altogether and surface a clear installation message directing the user to the native `.exe`.

#### B. `Tool.find(_ name: String, extra: [String] = [])` on Windows (L521–527)
```swift
public enum Tool {
    public static func find(_ name: String, extra: [String] = []) -> String? {
        #if os(Windows)
        let env = ProcessInfo.processInfo.environment
        let fm = FileManager.default
        let userProfile = PlatformPaths.homeDirectory(environment: env)
        let localAppData = PlatformPaths.environmentCaseInsensitive("LOCALAPPDATA", in: env) ?? ""
        let appData = PlatformPaths.environmentCaseInsensitive("APPDATA", in: env) ?? ""
        let pathValue = PlatformPaths.environmentCaseInsensitive("PATH", in: env) ?? ""

        // 1. Direct caller overrides (may be full file paths or directories)
        let hasExt = !(name as NSString).pathExtension.isEmpty
        // Prefer native .exe first; .cmd/.bat last (and unwrap npm shims in ProcessSession).
        let exts = hasExt ? [""] : [".exe", ".com", ".cmd", ".bat"]

        func matchFile(_ candidate: String) -> String? {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: candidate, isDirectory: &isDir), !isDir.boolValue else { return nil }
            // Skip 0-byte Microsoft Store App Execution Aliases (e.g., WindowsApps\python3.exe stub).
            if candidate.lowercased().contains("\\microsoft\\windowsapps\\"),
               let size = (try? fm.attributesOfItem(atPath: candidate))?[.size] as? NSNumber,
               size.int64Value == 0 { return nil }
            return candidate
        }

        for entry in extra where !entry.isEmpty {
            if let hit = matchFile(entry) { return hit }
            for ext in exts {
                if let hit = matchFile(entry + ext) { return hit }
            }
        }

        // 2. Search directories: app dir, standard user tool dirs, then %Path%
        var dirs: [String] = []
        if let appDir = Bundle.main.executableURL?.deletingLastPathComponent().nativeFilePath {
            dirs.append(appDir)
        }
        dirs.append(userProfile + "\\.local\\bin")
        if !localAppData.isEmpty {
            dirs.append(localAppData + "\\Microsoft\\WinGet\\Links")
            dirs.append(localAppData + "\\Programs\\gog")
            dirs.append(localAppData + "\\Programs\\claude")
        }
        dirs.append(userProfile + "\\scoop\\shims")
        if !appData.isEmpty { dirs.append(appData + "\\npm") }
        dirs.append("C:\\ProgramData\\chocolatey\\bin")
        dirs += pathValue
            .split(separator: ";")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }
            .filter { !$0.isEmpty }

        var seen = Set<String>()
        for dir in dirs {
            let norm = dir.lowercased()
            guard seen.insert(norm).inserted else { continue }
            for ext in exts {
                let candidate = URL(fileURLWithPath: dir).appendingPathComponent(name + ext).nativeFilePath
                if let hit = matchFile(candidate) { return hit }
            }
        }
        return nil
        #else
        let candidates = extra + ["/opt/homebrew/bin/\(name)", "/usr/local/bin/\(name)", NSHomeDirectory() + "/.local/bin/\(name)", "/usr/bin/\(name)"]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
        #endif
    }
}
```

#### C. `LocalTime.envTimeZone()` (L576–581)
Replace `getenv("WOOZY_MAIL_TZ")` with `ProcessInfo.processInfo.environment["WOOZY_MAIL_TZ"]` (works identically on macOS and Windows, UTF-8 safe, zero C warnings).

#### D. `StreamingShell.swift`
Requires **zero code edits** once `ProcessSession` supports Windows; update `StreamingShellTests.swift` and `CoreTests.swift` to use portable/Windows test commands (e.g., `cmd.exe` / `powershell` / `python.exe` helpers under `#if os(Windows)`) in Phase 5 testing.

---

### 3.5 `CryptoKit.SHA256` -> Pure-Swift RFC 6234 SHA256 (`!canImport(CryptoKit)`)

**Call site:** `Sources/WoozyMailService/MailStore.swift` (L2, L25, L146–147, L153).  
**Placement:** Put `SHA256Compat.swift` in `Sources/WoozyMailService/` (or in `Sources/WoozyMailCore/` / `WoozyGeometry` if Outlook PKCE S256 in `WoozyMailOutlook` also wants it!).

```swift
// Pure-Swift RFC 6234 / FIPS 180-4 SHA-256 fallback used when Apple CryptoKit is unavailable.
#if !canImport(CryptoKit)
import Foundation

public enum SHA256 {
    /// 256-bit digest stored as 8 big-endian 32-bit words; zero-allocation Equatable/Hashable for MailStore HTML deduplication.
    public struct Digest: Hashable, Sendable, Sequence {
        public let h0, h1, h2, h3, h4, h5, h6, h7: UInt32

        public var bytes: [UInt8] {
            var out = [UInt8]()
            out.reserveCapacity(32)
            for w in [h0, h1, h2, h3, h4, h5, h6, h7] {
                out.append(UInt8((w >> 24) & 0xff))
                out.append(UInt8((w >> 16) & 0xff))
                out.append(UInt8((w >> 8) & 0xff))
                out.append(UInt8(w & 0xff))
            }
            return out
        }

        public func makeIterator() -> IndexingIterator<[UInt8]> { bytes.makeIterator() }

        public func withUnsafeBytes<R>(_ body: (UnsafeRawBufferPointer) throws -> R) rethrows -> R {
            try bytes.withUnsafeBytes(body)
        }
    }

    private static let k: [UInt32] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
        0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
        0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
        0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
    ]

    public static func hash<D: DataProtocol>(data: D) -> Digest {
        var h0: UInt32 = 0x6a09e667, h1: UInt32 = 0xbb67ae85, h2: UInt32 = 0x3c6ef372, h3: UInt32 = 0xa54ff53a
        var h4: UInt32 = 0x510e527f, h5: UInt32 = 0x9b05688c, h6: UInt32 = 0x1f83d9ab, h7: UInt32 = 0x5be0cd19

        @inline(__always) func rotr(_ x: UInt32, _ n: UInt32) -> UInt32 { (x >> n) | (x << (32 - n)) }

        var w = [UInt32](repeating: 0, count: 64)
        func compress(_ block: UnsafeBufferPointer<UInt8>) {
            for i in 0..<16 {
                let j = i * 4
                w[i] = (UInt32(block[j]) << 24) | (UInt32(block[j + 1]) << 16) | (UInt32(block[j + 2]) << 8) | UInt32(block[j + 3])
            }
            for i in 16..<64 {
                let s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >> 3)
                let s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >> 10)
                w[i] = w[i - 16] &+ s0 &+ w[i - 7] &+ s1
            }
            var a = h0, b = h1, c = h2, d = h3, e = h4, f = h5, g = h6, h = h7
            for i in 0..<64 {
                let S1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25)
                let ch = (e & f) ^ ((~e) & g)
                let temp1 = h &+ S1 &+ ch &+ k[i] &+ w[i]
                let S0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22)
                let maj = (a & b) ^ (a & c) ^ (b & c)
                let temp2 = S0 &+ maj
                h = g; g = f; f = e; e = d &+ temp1
                d = c; c = b; b = a; a = temp1 &+ temp2
            }
            h0 &+= a; h1 &+= b; h2 &+= c; h3 &+= d
            h4 &+= e; h5 &+= f; h6 &+= g; h7 &+= h
        }

        // Stream 64-byte chunks directly to avoid copying 1.5 MB HTML bodies twice.
        var tail = [UInt8]()
        tail.reserveCapacity(128)
        var totalBytes: UInt64 = 0
        for region in data.regions {
            region.withUnsafeBytes { raw in
                let bytes = raw.bindMemory(to: UInt8.self)
                totalBytes += UInt64(bytes.count)
                var offset = 0
                if !tail.isEmpty {
                    let take = min(64 - tail.count, bytes.count)
                    tail.append(contentsOf: bytes[0..<take])
                    offset += take
                    if tail.count == 64 {
                        tail.withUnsafeBufferPointer(compress)
                        tail.removeAll(keepingCapacity: true)
                    }
                }
                while offset + 64 <= bytes.count {
                    compress(UnsafeBufferPointer(rebasing: bytes[offset..<(offset + 64)]))
                    offset += 64
                }
                if offset < bytes.count {
                    tail.append(contentsOf: bytes[offset..<bytes.count])
                }
            }
        }
        // RFC 6234 padding: 0x80, zeros to 56 mod 64, 64-bit big-endian bit length.
        let bitLength = totalBytes &* 8
        tail.append(0x80)
        while (tail.count % 64) != 56 { tail.append(0) }
        for shift in stride(from: 56, through: 0, by: -8) {
            tail.append(UInt8((bitLength >> shift) & 0xff))
        }
        tail.withUnsafeBufferPointer { buf in
            for offset in stride(from: 0, to: buf.count, by: 64) {
                compress(UnsafeBufferPointer(rebasing: buf[offset..<(offset + 64)]))
            }
        }
        return Digest(h0: h0, h1: h1, h2: h2, h3: h3, h4: h4, h5: h5, h6: h6, h7: h7)
    }
}
#endif
```

**Verification:** Add unit test against official NIST FIPS 180-4 test vectors (`""` -> `e3b0c442...`, `"abc"` -> `ba7816bf...`, 448-bit `"abcdbcde..."` -> `248d6a61...`).

---

### 3.6 `SQLite3` -> `SwiftToolchainCSQLite` (`!canImport(SQLite3)`) & `FileIdentity`

#### A. `Package.swift` Wiring
```swift
dependencies: [
    // Pinned Swift toolchain SQLite amalgamation for Windows (macOS uses system libsqlite3).
    .package(url: "https://github.com/swiftlang/swift-toolchain-sqlite", exact: "1.0.4"), // verify latest release tag in Phase 2
    ...
]

// On WoozyMailService and WoozyTodoCore targets:
dependencies: [
    // ...existing deps...
    .product(name: "SwiftToolchainCSQLite", package: "swift-toolchain-sqlite", condition: .when(platforms: [.windows])),
],
linkerSettings: [
    .linkedLibrary("sqlite3", .when(platforms: [.macOS, .linux])),
]
```

#### B. Conditional Import Pattern (4 files)
Apply in:
1. `Sources/WoozyMailService/SQLite.swift:3`
2. `Sources/WoozyTodoCore/SQLite.swift:3`
3. `Sources/WoozyTodoCore/DatabaseCreation.swift:3`
4. `Sources/WoozyTodoCore/ProjectStore.swift:3`

```swift
#if canImport(SQLite3)
import SQLite3
#else
import SwiftToolchainCSQLite
#endif
```

#### C. CRITICAL FTS5 Verification & Contingency (`MailStore.swift:61`)
- `MailStore.swift:61` executes:
  ```sql
  CREATE VIRTUAL TABLE IF NOT EXISTS threads_fts USING fts5(content, tokenize = 'unicode61 remove_diacritics 2');
  ```
- **Phase 2 Gate #1:** Immediately run a Windows test executing `SELECT sqlite_compileoption_used('ENABLE_FTS5')` against `SwiftToolchainCSQLite`.
- **If it returns `0` (or `CREATE VIRTUAL TABLE ... USING fts5` throws `no such module: fts5`):**
  - Note: Adding `cSettings: [.define("SQLITE_ENABLE_FTS5")]` on `WoozyMailService` does **not** affect `SwiftToolchainCSQLite`'s C compilation.
  - **Contingency:** Replace the Windows `SwiftToolchainCSQLite` dependency with a vendored local C target `Sources/CWoozySQLite/` containing the public-domain SQLite amalgamation (`sqlite3.c`, `sqlite3.h`) compiled only on Windows with:
    ```swift
    .target(
        name: "CWoozySQLite",
        cSettings: [
            .define("SQLITE_ENABLE_FTS5"),
            .define("SQLITE_THREADSAFE", to: "1"),
            .define("SQLITE_DEFAULT_MEMSTATUS", to: "0"),
            .define("SQLITE_DQS", to: "0"),
            .define("SQLITE_ENABLE_COLUMN_METADATA"),
        ]
    )
    ```
    Zero external dependencies, guaranteed FTS5 + `unicode61 remove_diacritics 2` + `pragma_table_info(?)` + `UPSERT`.

#### D. `WoozyTodoCore/SQLite.swift` `FileIdentity` on Windows (L60–64, L171–175)
Replace POSIX `dev_t`/`ino_t`/`stat()` with Win32 `GetFileInformationByHandle`:
```swift
#if os(Windows)
private struct FileIdentity: Hashable {
    let path: String
    let volumeSerial: UInt32
    let fileIndex: UInt64
}

private static func fileIdentity(for path: String) -> FileIdentity? {
    let handle: HANDLE = path.withCString(encodedAs: UTF16.self) { wide in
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
    guard handle != INVALID_HANDLE_VALUE else { return nil }
    defer { CloseHandle(handle) }
    var info = BY_HANDLE_FILE_INFORMATION()
    guard GetFileInformationByHandle(handle, &info) else { return nil }
    let index = (UInt64(info.nFileIndexHigh) << 32) | UInt64(info.nFileIndexLow)
    return FileIdentity(path: path.lowercased(), volumeSerial: info.dwVolumeSerialNumber, fileIndex: index)
}
#else
// Existing POSIX dev_t / ino_t / stat implementation unchanged
#endif
```

#### E. `URL.nativeFilePath` & Windows File-Locking Cleanup Notes
- Pass `url.nativeFilePath` (not `url.path`) into `sqlite3_open_v2`, `FileManager.default.fileExists`, `fileIdentity(for:)`, and `url.nativeFilePath + "-wal"` in `LiveMailService.swift:99`, `WoozyTodoCore/SQLite.swift:120,122,124,178`, `DatabaseCreation.swift:22`, and `TodoDatabase.swift:38`.
- `SQLite.swift:129`: `let uri = "\(url.absoluteString)?mode=ro&immutable=1"` already emits valid RFC 8089 `file:///C:/...?mode=ro&immutable=1` accepted by SQLite `SQLITE_OPEN_URI`.
- `SQLITE_TRANSIENT` cast (`unsafeBitCast(-1, to: sqlite3_destructor_type.self)` in both `SQLite.swift` files): verify optionality of `sqlite3_destructor_type` in `SwiftToolchainCSQLite`; `unsafeBitCast(OpaquePointer(bitPattern: -1), to: sqlite3_destructor_type.self)` is identical across 64-bit Darwin and Windows.
- **Test teardown warning:** On Windows, open `.db`/`.db-wal`/`.db-shm` handles cannot be unlinked while open. Ensure `SQLiteConnection` / `MailStore` instances go out of scope before `FileManager.default.removeItem(at: tempDir)`.

---

### 3.7 `InstanceLock` -> Win32 `CreateMutexW` (`Local\woozy-todo-...`)

**File:** `Sources/WoozyTodoCore/InstanceLock.swift` (L1–44)  
**Test Contract (`RoundThreeTests.swift:178–209`):**
1. `first.acquire()` -> `true`
2. Second `InstanceLock` with same `(database, domain, directory)` in the **same process** -> `false`
3. Re-calling `first.acquire()` while held -> `true`
4. `first.release()` -> `second.acquire()` -> `true`
5. Different `database` OR different `domain` -> `true`
6. Nonexistent `directory` -> `true` (fail-open; panel must still launch)

```swift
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
        let dbNorm = database.standardizedFileURL.nativeFilePath.lowercased()
        let dirNorm = directory.standardizedFileURL.nativeFilePath.lowercased()
        let defaultDir = FileManager.default.temporaryDirectory.standardizedFileURL.nativeFilePath.lowercased()
        // Include directory only when non-default (isolates parallel unit tests using temp folders while keeping production session-wide).
        let seed = dirNorm == defaultDir ? "\(dbNorm)|\(domain)" : "\(dbNorm)|\(domain)|\(dirNorm)"
        let key = Self.fingerprint(seed)
        path = "Local\\woozy-todo-\(key)"
        #else
        let key = Self.fingerprint("\(database.standardizedFileURL.path)|\(domain)")
        path = directory.appendingPathComponent("woozy-todo-\(key).lock").path
        #endif
    }

    public func acquire() -> Bool {
        lock.withLock {
            #if os(Windows)
            if handle != nil { return true }
            let created: HANDLE? = path.withCString(encodedAs: UTF16.self) { wide in
                CreateMutexW(nil, true, wide)
            }
            let error = GetLastError()
            guard let created else {
                // ERROR_ACCESS_DENIED means another process owns the mutex with a stricter ACL.
                // Otherwise match macOS fail-open rule: a second panel beats a panel that won't launch.
                return error != DWORD(ERROR_ACCESS_DENIED)
            }
            if error == DWORD(ERROR_ALREADY_EXISTS) {
                // Another InstanceLock (same or other process) already holds the named mutex; bInitialOwner was ignored.
                CloseHandle(created)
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
            ReleaseMutex(current)
            CloseHandle(current)
            #else
            guard descriptor >= 0 else { return }
            close(descriptor)
            descriptor = -1
            #endif
        }
    }

    deinit { release() }
    // fingerprint(_:) unchanged
}
```
- **Crash recovery:** Windows kernel closes all handles upon process termination; once handle count drops to 0, the `Local\woozy-todo-...` kernel object is destroyed immediately with zero stale lock files.
- **Session scope:** `Local\` scopes to the interactive user session without requiring admin privileges.

---

### 3.8 `WoozyTodoCore/Engine.swift` -> Portable Pipe Read Without `Darwin.poll` / `Darwin.read`

**File:** `Sources/WoozyTodoCore/Engine.swift` (L1–343)  
**Dependency note:** `WoozyTodoCore` does **not** depend on `WoozyMailCore`, so `Engine.swift` must be self-contained.

1. **Conditional imports (L2):**
   ```swift
   #if canImport(Darwin)
   import Darwin
   #elseif os(Windows)
   import WinSDK
   #endif
   ```
2. **`StartPlan.decode(_:)` (L33–43):**
   - Keep existing macOS validation (`script.hasPrefix("/")`, `.command`, parent folder suffix `/briefs`) under `#if !os(Windows)`.
   - Under `#if os(Windows)`:
     - Require local drive-letter absolute path (`^[A-Za-z]:[\\/]`) — explicitly **reject** UNC paths (`\\server\share`) to prevent NTLM credential leak via untrusted JSON, and **reject** `..` path components!
     - Normalize `\` -> `/`, verify parent folder ends with `/briefs`, and allow `.cmd`, `.bat`, or `.ps1` (matching whatever Windows brief launcher format `woozyctl` emits).
3. **`helperStartArguments(uid: uid_t)` (L47):**
   - Wrap in `#if !os(Windows)` (macOS `launchctl kickstart gui/<uid>/com.woozy.todo-engine` is strictly `launchd`; `RoundFiveTests.swift:228` tests it on macOS).
4. **Default `python` & `woozyctl` discovery (L64–85):**
   - `public static func defaultPython() -> String`: returns `"/usr/bin/python3"` on macOS; on Windows searches `PATH` for `python.exe` / `python3.exe` (skipping 0-byte `Microsoft\WindowsApps` stubs) then `C:\Windows\py.exe`, fallback `"python.exe"`.
   - `defaultWoozyctl()`: use `PlatformPaths.expandTilde` & `PlatformPaths.homeDirectory()`.
   - `isInstalled`: on macOS keep `FileManager.default.isExecutableFile(atPath: woozyctl)`; on Windows check regular file existence (`fileExists(atPath: woozyctl, isDirectory: &isDir) && !isDir.boolValue`) because `woozyctl` is an extensionless Python script invoked via `[python, woozyctl, ...]`.
5. **Portable `runBlocking` on Windows (L182–342, zero `Darwin.poll` / `Darwin.read` / `posix_spawn`):**
   - Keep the existing `posix_spawn` + `poll` + `Darwin.read` implementation under `#if !os(Windows)`.
   - Under `#if os(Windows)`:
     - Verify `script` exists (matching L183 error message verbatim!).
     - Merge `ProcessInfo.processInfo.environment` + `extra` (case-insensitively) + `["WOOZY_TODO_ACTOR": "panel"]`.
     - **Recommended implementation (Win32 `CreateProcessW` + Job Object + `CREATE_NO_WINDOW` + `ReadFile`):**
       1. Create anonymous pipe (`CreatePipe` with `bInheritHandle = true` on write end, `SetHandleInformation(readHandle, HANDLE_FLAG_INHERIT, 0)` on read end) and open `NUL` (`CreateFileW("NUL", ...)` inheritable) for stdin and stderr.
       2. Create a Job Object (`JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE`), launch `python` with `[python, script] + arguments + ["--json"]` via `CreateProcessW` (`CREATE_NO_WINDOW | CREATE_SUSPENDED`), `AssignProcessToJobObject`, `ResumeThread`, and immediately close parent's copy of `writeHandle` and `nulHandle`.
       3. Spawn one reader `Thread` that loops `ReadFile(readHandle, &buffer, 16_384, &count, nil)` appending into `data` (capped at e.g. 16 MB) until EOF (`count == 0` or `ERROR_BROKEN_PIPE` / `ERROR_OPERATION_ABORTED`), signaling `readDone: DispatchSemaphore`.
       4. Wait on `WaitForSingleObject(processHandle, DWORD(max(0, timeout) * 1000))`:
          - If `WAIT_TIMEOUT`: call `TerminateJobObject(job, 1)` (kills Python **and** any grandchildren, matching macOS `kill(-pid, SIGKILL)`!), call `CancelSynchronousIo(readerThreadHandle)`, wait briefly for reader thread to unwind, close handles, and return `.failure("Woozy Todo’s background helper took too long. Nothing was confirmed.")`.
          - If `WAIT_OBJECT_0`: read exit code via `GetExitCodeProcess`, wait up to `2s` on `readDone` (calling `CancelSynchronousIo` if a grandchild held stdout open), close handles, and apply the exact JSON parsing & error handling of L338–341!
     - **Simpler portable alternative (`Foundation.Process` + `Pipe` + `FileHandle.read(upToCount:)`):**
       - Launch `Process()` with `executableURL = URL(fileURLWithPath: python)`, `arguments = [script] + arguments + ["--json"]`, `standardInput = FileHandle.nullDevice`, `standardError = FileHandle.nullDevice`, `standardOutput = outPipe`.
       - Drain `outPipe.fileHandleForReading.read(upToCount: 16_384)` on a dedicated background `Thread` into a locked `Data` buffer, wait via `DispatchSemaphore` signaled by `process.terminationHandler` with `.now() + timeout`; on timeout call `process.terminate()`.
       - Note the same two caveats as `Shell.swift`: no `CREATE_NO_WINDOW` and no grandchild job termination, so upgrading to `CreateProcessW` + Job Object is recommended before GUI release.

---

### 3.9 `StickyNote.swift` & `StickyJournal.swift` (Discovered During Audit — Must Port!)

These two files in `WoozyTodoCore` were **not** on the short callout list, yet **will fail to compile and fail at runtime on Windows** without porting:

1. **`StickyNote.swift` L32–37 (`stamp()`):**
   - Uses Darwin `stat().st_mtimespec` and `st_ino` (and `StickyNoteTests.swift:98` asserts `inode` changes after atomic `write()`!).
   - **Windows replacement (`WinSDK`):** Open `url.nativeFilePath` with `CreateFileW(..., FILE_READ_ATTRIBUTES, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nil, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nil)` -> `GetFileInformationByHandle`:
     - `inode = (UInt64(info.nFileIndexHigh) << 32) | UInt64(info.nFileIndexLow)` (true 64-bit NTFS File ID; changes when replaced via `MoveFileExW`!).
     - `size = (Int64(info.nFileSizeHigh) << 32) | Int64(info.nFileSizeLow)`.
     - `modified`: convert `FILETIME` (`ftLastWriteTime`) 100-ns ticks since 1601-01-01 to Unix `TimeInterval`:
       ```swift
       let ticks = (UInt64(info.ftLastWriteTime.dwHighDateTime) << 32) | UInt64(info.ftLastWriteTime.dwLowDateTime)
       let unix100ns = Int64(bitPattern: ticks) - 116_444_736_000_000_000
       let modified = TimeInterval(unix100ns) / 10_000_000.0
       ```
2. **`StickyNote.swift` L47–56 (`write(_:)`):**
   - Uses POSIX `rename(temp.path, url.path)` + `unlink(temp.path)`. On Windows, CRT `rename()` **fails with `EEXIST`** whenever `url` already exists!
   - **Windows replacement:** `MoveFileExW(tempWide, targetWide, DWORD(MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH))`; on failure `try? FileManager.default.removeItem(at: temp)` and throw `CocoaError(.fileWriteUnknown)`. Creates a fresh NTFS File ID (`inode` changes!) and replaces atomically!
3. **`StickyNote.swift` L64–76 (`withLock(timeout:_:)`):**
   - Uses POSIX `open(..., O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0o600)`, `flock(..., LOCK_EX | LOCK_NB)`, `usleep(10_000)`, `flock(..., LOCK_UN)`, `close`.
   - **Windows replacement:**
     ```swift
     let handle: HANDLE = lockURL.nativeFilePath.withCString(encodedAs: UTF16.self) { wide in
         CreateFileW(wide, DWORD(GENERIC_READ | GENERIC_WRITE),
                     DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE),
                     nil, DWORD(OPEN_ALWAYS), DWORD(FILE_ATTRIBUTE_NORMAL), nil)
     }
     guard handle != INVALID_HANDLE_VALUE else { throw CocoaError(.fileWriteNoPermission) }
     defer { CloseHandle(handle) }
     var overlapped = OVERLAPPED()
     let giveUp = Date().addingTimeInterval(timeout)
     while !LockFileEx(handle, DWORD(LOCKFILE_EXCLUSIVE_LOCK | LOCKFILE_FAIL_IMMEDIATELY), 0, 1, 0, &overlapped) {
         guard Date() < giveUp else { throw LockBusy() }
         Thread.sleep(forTimeInterval: 0.01)
     }
     defer { UnlockFileEx(handle, 0, 1, 0, &overlapped) }
     return try body()
     ```
     *(Note: `StickyNoteTests.swift:284-312` runs a Python test using `fcntl.flock` — on Windows that test should use `msvcrt.locking` or Win32 `LockFileEx` to verify cross-process mutual exclusion.)*
4. **`StickyJournal.swift` L126 (`migrate(home:)`):**
   - Uses C `rename(legacy.path, destination.path)` (ANSI codepage on Windows).
   - **Replacement (all platforms):** `try FileManager.default.moveItem(at: legacy, to: destination)` (or `MoveFileExW` on Windows; destination is already verified not to exist on L122).

---

## 4. Phase 2 File-by-File Porting Checklist

Execute in dependency order so each target compiles and passes tests incrementally on Windows without breaking macOS (`swift build` + `swift test` must stay 100% green on macOS after every PR).

### Step 0: Shared Compatibility & `Package.swift`
- [ ] **Create `Sources/WoozyGeometry/Geometry.swift`** — Portable `CGFloat = Double`, `CGPoint`, `CGSize`, `CGVector`, `CGRect` (wrapped in `#if !canImport(CoreGraphics)`), plus `URL.nativeFilePath` and `PlatformPaths` helpers (or split into `Sources/WoozyGeometry/PlatformPaths.swift`). Line 1 comment required.
- [ ] **Edit `Package.swift`**:
  - [ ] Add `.target(name: "WoozyGeometry")` (zero dependencies).
  - [ ] Add `WoozyGeometry` to `WoozyMailCore` and `WoozyTodoCore` dependencies.
  - [ ] Add `swift-toolchain-sqlite` package dependency (or local `CWoozySQLite` if FTS5 smoke test fails — see Step 2 gate!).
  - [ ] On `WoozyMailService` (L28) and `WoozyTodoCore` (L36): change `linkerSettings` to `[.linkedLibrary("sqlite3", .when(platforms: [.macOS, .linux]))]` and add conditional `.product(name: "SwiftToolchainCSQLite", package: "swift-toolchain-sqlite", condition: .when(platforms: [.windows]))`.

### Step 1: `Sources/WoozyMailCore/` (22 files)
- [ ] **Create `Sources/WoozyMailCore/GeometryCompat.swift`** — `#if canImport(CoreGraphics) @_exported import CoreGraphics #else @_exported import WoozyGeometry #endif`.
- [ ] **`FlowGeometry.swift`** — Guard L2 `import CoreGraphics` with `#if canImport(CoreGraphics)`.
- [ ] **`Quarantine.swift`** — Guard `CoreServices`/`getxattr` with `#if canImport(CoreServices)`; add `#elseif os(Windows)` NTFS `:Zone.Identifier` (`[ZoneTransfer]\r\nZoneId=3\r\n`) using `CreateFileW`/`WriteFile`/`ReadFile`/`CloseHandle` and `url.nativeFilePath`.
- [ ] **`Shell.swift`** —
  - [ ] `#if os(Windows) import WinSDK #endif`.
  - [ ] Port `ProcessSession` (`handleStart`, pipe read/write threads + `CancelSynchronousIo`, `terminate`, `forceCloseOpenPipes`, case-insensitive `Path` merging with `;` separator and Windows extra dirs).
  - [ ] Port `Tool.find` for Windows (`Path`, `.exe` > `.com` > `.cmd` > `.bat`, skip 0-byte `WindowsApps` stubs, `%USERPROFILE%\.local\bin`, WinGet/Scoop/npm/Chocolatey, app dir).
  - [ ] Enforce CVE-2024-24576 `.cmd`/`.bat` defense (prefer `.exe`, unwrap npm `claude.cmd` to `node.exe <cli.js>`, never pass untrusted args through `cmd.exe`).
  - [ ] Replace `getenv("WOOZY_MAIL_TZ")` (L577) with `ProcessInfo.processInfo.environment["WOOZY_MAIL_TZ"]`.
- [ ] **`StreamingShell.swift`** — Verify builds cleanly against ported `ProcessSession`; run streaming tests on Windows.
- [ ] **`MailTools.swift`** — Harden `AttachmentNames.safe` (L115–127) against Windows forbidden chars (`< > " | ? *`), trailing dots/spaces, and reserved DOS device names (`CON`, `PRN`, `AUX`, `NUL`, `COM1`–`9`, `LPT1`–`9`).
- [ ] **`Log.swift`** — Guard `.posixPermissions: 0o600` (L143, L152) with `#if !os(Windows)`; use `url.nativeFilePath` (L132, L142–143, L152); cast `(attrs[.size] as? NSNumber)?.intValue` on L132.
- [ ] **`Models.swift`** — Guard `.posixPermissions: 0o600` (L514) with `#if !os(Windows)` and use `url.nativeFilePath`.
- [ ] **`BodyHTML.swift`** *(optional polish)* — Add `"Segoe UI", system-ui` fallback in L67 CSS font stack.
- [ ] **Untouched (14 files — verify compile only):** `AutomatedMail.swift`, `BodyText.swift`, `EventLinks.swift`, `FlowLayout.swift`, `FollowUps.swift`, `MailQuery.swift`, `MonthGrid.swift`, `Projects.swift`, `Protocols.swift` (optional copy), `StepLabels.swift`, `StepMove.swift`, `StepWords.swift`, `TaskList.swift` (optional copy), `TasksFile.swift`.

### Step 2: `Sources/WoozyMailService/` (5 files)
- [ ] **Create `Sources/WoozyMailService/SHA256Compat.swift`** (or place in `WoozyMailCore` if `WoozyMailOutlook` needs SHA-256 too) — Pure-Swift RFC 6234 `SHA256` under `#if !canImport(CryptoKit)`.
- [ ] **`MailStore.swift`** — Guard L2 `import CryptoKit` with `#if canImport(CryptoKit)`. **Run Windows FTS5 gate test (`SELECT sqlite_compileoption_used('ENABLE_FTS5')` + `MailStore(path: ":memory:")`)**; switch to vendored `CWoozySQLite` if FTS5 is missing!
- [ ] **`SQLite.swift`** — Guard L3 `import SQLite3` -> `#else import SwiftToolchainCSQLite #endif`; verify `sqlite3_destructor_type` cast (L139).
- [ ] **`LiveMailService.swift`** — Use `storePath.nativeFilePath` (L99) and `known.nativeFilePath` (L766); guard `pow` math import or replace L1031 with integer shift `Double(1 << min(max(attempts, 1) - 1, 30))`.
- [ ] **Untouched (2 files — verify compile only):** `LocalSearch.swift`, `SnapshotHub.swift`.

### Step 3: `Sources/WoozyTodoCore/` (30 files)
- [ ] **Create `Sources/WoozyTodoCore/GeometryCompat.swift`** — `#if canImport(CoreGraphics) @_exported import CoreGraphics #else @_exported import WoozyGeometry #endif`. (Automatically fixes both the 5 explicit CoreGraphics files AND implicit-`CGFloat` `DisplayText.swift` & `PanelContent.swift`!)
- [ ] **5 explicit CoreGraphics files** — Guard `import CoreGraphics` with `#if canImport(CoreGraphics)` (and `#if canImport(ucrt) import ucrt #endif` where `hypot`/`ceil` are used):
  - [ ] `CursorIntent.swift` (L2 + `hypot`)
  - [ ] `RowChips.swift` (L2)
  - [ ] `StageGeometry.swift` (L2 + `ceil`; note L229 Windows app ID)
  - [ ] `StepAsideSignals.swift` (L2 + `hypot`)
  - [ ] `Subtasks.swift` (L2)
- [ ] **2 implicit `CGFloat` files** — Verify compile via `GeometryCompat.swift`; add `#if canImport(ucrt) import ucrt #endif` (or `.rounded(.up)`) for `ceil` in `PanelContent.swift` (L867, L1113):
  - [ ] `DisplayText.swift`
  - [ ] `PanelContent.swift`
- [ ] **4 SQLite files** — Conditionalize `import SQLite3` -> `SwiftToolchainCSQLite` and use `url.nativeFilePath`:
  - [ ] `SQLite.swift` — Replace POSIX `FileIdentity` (`dev_t`/`ino_t`/`stat()`, L60–64, L171–175) with Win32 `CreateFileW` + `GetFileInformationByHandle` (`volumeSerial` + 64-bit `fileIndex`); update L120, L122, L124, L178 to `nativeFilePath`.
  - [ ] `DatabaseCreation.swift` — Conditional `SQLite3` import (L3); use `PlatformPaths.homeDirectory()` (L10) and `url.nativeFilePath` (L13, L22).
  - [ ] `ProjectStore.swift` — Conditional `SQLite3` import (L3).
  - [ ] `TodoDatabase.swift` — Use `PlatformPaths.homeDirectory()` (L29), `PlatformPaths.expandTilde` (L31), and `url.nativeFilePath` (L38).
- [ ] **`InstanceLock.swift`** — `#if os(Windows)` Win32 `CreateMutexW("Local\\woozy-todo-\(key)")`, `ERROR_ALREADY_EXISTS` check, `ReleaseMutex`/`CloseHandle`, case-insensitive DB path normalization, `NSLock` around handle/descriptor.
- [ ] **`Engine.swift`** — Guard `import Darwin` (L2); guard `helperStartArguments(uid: uid_t)` (L47) with `#if !os(Windows)`; Windows `defaultPython()` & `defaultWoozyctl()` & `isInstalled` (L64–84); Windows `StartPlan.decode` validation rejecting UNC paths and `..` (L33–43); Windows `runBlocking` via `CreateProcessW` + Job Object + `CREATE_NO_WINDOW` + `ReadFile` + `CancelSynchronousIo` (zero `Darwin.poll`/`Darwin.read`, L182–342).
- [ ] **`StickyNote.swift`** — `#if os(Windows)`: `stamp()` via `GetFileInformationByHandle` (64-bit NTFS File ID + `FILETIME`), `write(_:)` via `MoveFileExW(..., MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)`, `withLock` via `CreateFileW` + `LockFileEx`/`UnlockFileEx` + `Thread.sleep(forTimeInterval: 0.01)`; `url.nativeFilePath` & `PlatformPaths.homeDirectory()`.
- [ ] **`StickyJournal.swift`** — Replace C `rename` (L126) with `FileManager.default.moveItem` / `MoveFileExW`; use `PlatformPaths.homeDirectory()` and `nativeFilePath`.
- [ ] **`Plan.swift`** — Use `PlatformPaths.homeDirectory()` (L677), `PlatformPaths.expandTilde` (L680–683), `PlatformPaths.samePath` (L690–692), and `url.nativeFilePath` (L652–654, L696, L698, L711, L716).
- [ ] **`TodoBarRules.swift`** — Use `PlatformPaths.samePath` in `samePlace` (L138–140); `#if os(Windows)` executable name `"WoozyTodo.exe"` (or case-insensitive stem match) and Windows startup registration check for `standaloneAgentURL` consumers.
- [ ] **Untouched (13 files — verify compile only):** `DatabaseSchema.swift`, `DueDates.swift`, `Formatters.swift`, `KeyRouting.swift` (optional UI-layer keycode/hint mapping), `Models.swift`, `Recurrence.swift`, `SamplePlan.swift`, `SmartCapture.swift`, `TasksImport.swift`, `TextMatching.swift`, `TodoWrites.swift`, `Tutorial.swift` (optional copy), `UndoLedger.swift`.

### Step 4: Verification Tests to Run on Both macOS & Windows
1. **macOS regression gate:** `swift test --filter "WoozyMailCoreTests|WoozyMailServiceTests|WoozyTodoCoreTests"` — 100% pass, zero warnings.
2. **Windows core unit tests:**
   - `FlowLayoutTests` + `CursorIntentTests` + `StepAsideSignalTests` + `SubtaskTests` + `RowChipsTests` (verifies `WoozyGeometry` parity, including `CGRect.intersects` edge-touching & `CGRect.contains(CGRect)`).
   - `Quarantine` round-trip test on NTFS temp file: `mark(url)` -> `isMarked(url) == true`, raw `:Zone.Identifier` stream equals `"[ZoneTransfer]\r\nZoneId=3\r\n"`.
   - `AttachmentNames.safe` test: `"CON.pdf"`, `"foo?bar*<baz>.txt"`, `"report.pdf."` produce valid Windows filenames.
   - `SHA256` NIST FIPS 180-4 vector tests + `MailStore` FTS5 search (`LocalSearchTests`) verifying `unicode61 remove_diacritics 2` ("cafe" matches "Café") and HTML digest dedup.
   - `InstanceLockTests` (same-process exclusion, re-entrancy, release/reacquire, case-variant DB path collision `C:\Tmp\a.db` vs `c:\tmp\a.db`, nonexistent directory).
   - `StickyFileTests` (atomic write changes NTFS `inode`, concurrent `LockFileEx` mutual exclusion, `StickyJournal.migrate` with non-ASCII path).
   - `ProcessRunner` / `StreamingShellTests` & `EngineCommandsTests` (argument array with spaces/quotes/`& | %PATH%` passes verbatim with zero shell interpretation, large stdin/stdout, incremental multi-byte UTF-8 streaming, timeout kills child + grandchild within `drainGrace` without deadlock, `CREATE_NO_WINDOW`).
