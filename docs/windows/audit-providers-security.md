<!-- Engineering and security audit of Woozy Mail's 6 provider targets (Gmail, Outlook, IMAP/SMTP, Calendar, Events, Todo) for the Windows port. -->
# Windows Port Audit: Providers & Security

**Scope:** All 45 source files (and associated test suites) across `WoozyMailGmail`, `WoozyMailOutlook`, `WoozyMailIMAP`, `WoozyMailCalendar`, `WoozyMailEvents`, and `WoozyMailTodo`, audited against `CONTRACT.md` and `SECURITY.md`.
**Target Platform:** Windows 10 (1809+) / Windows 11 (x64 & ARM64), Swift 6.2 toolchain (`swiftLanguageModes: [.v5]`), zero third-party packages added, 100% macOS parity preserved via `#if os(Windows)` / `#if canImport(...)`.

---

## Executive Summary & Target Readiness Matrix

| Target | Files | Direct Windows Blockers | Severity | Required Windows Libraries (`Package.swift`) |
|---|---:|---|---|---|
| `WoozyMailGmail` | 6 | Hardcoded `/opt/homebrew/bin/gog` fallback, `URL.path` in `--out=`/`--attach=`, `Quarantine.mark` Core dependency, Go/Windows network error strings, macOS UI strings | Medium | None (uses `WoozyMailCore`) |
| `WoozyMailOutlook` | 8 | `import Security` (`TokenStore.swift`), `FoundationNetworking` import + missing `URLSession.data(for:)` async API (`HTTP.swift`), `CRED_MAX_CREDENTIAL_BLOB_SIZE` (2560 B) limit for Entra refresh tokens, `NSNumber` JSON cast | **High** | `Advapi32` (Credential Manager) |
| `WoozyMailIMAP` | 13 | `import Security` + `URLSessionStreamTask` (`SecureConnection.swift`), `import Security` (`PasswordStore.swift`), `import UniformTypeIdentifiers` (`OutgoingMessage.swift`), CoreFoundation `CFStringConvertIANACharSetNameToEncoding` (`MIME.swift`), POSIX `open(2)`/`0o600`/`replaceItemAt` (`IMAPAccounts.swift`), `Quarantine.mark` ordering | **Critical** | `Advapi32`, `Ws2_32`, `Secur32`, `Crypt32` |
| `WoozyMailCalendar` | 7 | `CalendarCacheFile.save` uses `.posixPermissions: 0o600` + `replaceItemAt` (`CalendarModels.swift`), `Tool.find("gog")`, `NSNumber` JSON cast | Low–Medium | `Advapi32` (if owner-only DACL helper is shared in `WoozyMailCore`) |
| `WoozyMailEvents` | 6 | Missing `FoundationNetworking` import (`PageFetching.swift`, `EventPageReader.swift`), unavailable `waitsForConnectivity` / `tlsMinimumSupportedProtocolVersion`, missing `inet_aton` (`AddressPolicy.swift`), `getaddrinfo` without `WSAStartup` (`PageFetching.swift`), CoreFoundation `CFStringConvertIANACharSetNameToEncoding` (`EventPageReader.swift`), `.json5Allowed` parity (`StructuredEvent.swift`) | **High** | `Ws2_32` |
| `WoozyMailTodo` | 5 | CoreFoundation `CFGetTypeID`/`CFBooleanGetTypeID` (`WoozyProjects.swift`), hardcoded `/usr/bin/python3` + Windows Store `python3.exe` alias trap (`WoozyTodoBridge.swift`), `NSNumber` JSON casts, `~` / `NSHomeDirectory` path joining, `.systemFileNumber` nil, `WoozyTodoCore` `sqlite3` linkage for `DatabaseProjects` fallback | Medium–High | None directly (relies on `WoozyTodoCore` SQLite linkage) |

### Required `Package.swift` Linker Additions (Windows-only)
```swift
.target(
    name: "WoozyMailOutlook",
    dependencies: ["WoozyMailCore"],
    linkerSettings: [.linkedLibrary("Advapi32", .when(platforms: [.windows]))]
),
.target(
    name: "WoozyMailIMAP",
    dependencies: ["WoozyMailCore", "WoozyMailGmail"],
    linkerSettings: [
        .linkedLibrary("Advapi32", .when(platforms: [.windows])),
        .linkedLibrary("Ws2_32", .when(platforms: [.windows])),
        .linkedLibrary("Secur32", .when(platforms: [.windows])),
        .linkedLibrary("Crypt32", .when(platforms: [.windows])),
    ]
),
.target(
    name: "WoozyMailEvents",
    dependencies: ["WoozyMailCore"],
    linkerSettings: [.linkedLibrary("Ws2_32", .when(platforms: [.windows]))]
),
```
*(Note: `WoozyMailTodo` depends on `WoozyTodoCore`, which currently declares `.linkedLibrary("sqlite3")` — Core/Service must provide vendored `CSQLite3` or `sqlite3.lib` on Windows.)*

---

## 1. Complete `URLSession` & `FoundationNetworking` Audit (All 6 Targets)

### 1.1 Target-Level Inventory
- **`WoozyMailGmail` (6 files):** Zero `URLSession` / `FoundationNetworking` usage. All network I/O goes through `gog` via `CommandRunning`.
- **`WoozyMailCalendar` (7 files):** Zero `URLSession` / `FoundationNetworking` usage. All network I/O goes through `gog` via `CommandRunning`.
- **`WoozyMailTodo` (5 files):** Zero `URLSession` / `FoundationNetworking` usage. Uses `woozyctl` subprocess or local SQLite (`WoozyTodoCore`).
- **`WoozyMailOutlook` (1 file with direct usage):** `Sources/WoozyMailOutlook/HTTP.swift` (instantiated by `OutlookAuth.swift:111`, `OutlookGraphProvider.swift:121`).
- **`WoozyMailIMAP` (1 file with direct usage):** `Sources/WoozyMailIMAP/SecureConnection.swift` (`URLSessionStreamTask` — unsupported on Windows; must be replaced by WinSock2 + SChannel in Section 3).
- **`WoozyMailEvents` (2 files with direct usage):** `Sources/WoozyMailEvents/PageFetching.swift` and `Sources/WoozyMailEvents/EventPageReader.swift` (`URLError`), plus `Tests/WoozyMailEventsTests/EventPageReaderTests.swift` (`URLProtocol` / `URLError`).

### 1.2 `Sources/WoozyMailOutlook/HTTP.swift`
| Lines | Symbol / Pattern | Windows Issue | Required Fix |
|---|---|---|---|
| L2 | `import Foundation` | `URLSession`, `URLSessionConfiguration`, `URLRequest`, `URLResponse`, `HTTPURLResponse`, `URLError` live in `FoundationNetworking` on Windows. | Add `#if canImport(FoundationNetworking)` / `import FoundationNetworking` / `#endif`. |
| L48–53 | `URLSessionConfiguration.ephemeral`, `timeoutIntervalForRequest`, `timeoutIntervalForResource`, `httpCookieStorage = nil`, `urlCache = nil` | Compiles on `FoundationNetworking`, but add explicit `httpCookieAcceptPolicy = .never`, `httpShouldSetCookies = false`, `urlCredentialStorage = nil` so `libcurl` never attaches ambient credentials/cookies. | Keep ephemeral config; add the 3 explicit nil/disable settings on all platforms or `#if os(Windows)`. |
| **L64** | `(data, response) = try await session.data(for: urlRequest)` | **COMPILE FAILURE on Windows:** `swift-corelibs-foundation` (`FoundationNetworking`) does **not** provide the `async` `URLSession.data(for:delegate:)` method; only completion-handler `dataTask(with:completionHandler:)` exists. | Guard `#if canImport(FoundationNetworking)` and bridge `session.dataTask(with: urlRequest, completionHandler:)` with `withTaskCancellationHandler` + `withCheckedThrowingContinuation` + an `NSLock`-guarded one-shot state (exact pattern used in `PageFetching.swift:155–217`). |
| L67 | `(error as? URLError).map { [.timedOut, .networkConnectionLost].contains($0.code) }` | `FoundationNetworking` throws `URLError` mapped from `libcurl` (`CURLE_OPERATION_TIMEDOUT` → `.timedOut`, `CURLE_RECV_ERROR`/`CURLE_GOT_NOTHING` → `.networkConnectionLost` or `.cannotLoadFromNetwork`). | Keep `URLError` check; verify `.timedOut` and `.networkConnectionLost` (and `(error as NSError).domain == NSURLErrorDomain`) on Windows `FoundationNetworking` tests. |
| L70–75 | `response as? HTTPURLResponse`, `http.allHeaderFields`, `http.statusCode` | Supported in `FoundationNetworking`. | No API change required. |

**Exact Windows `data(for:)` Continuation Bridge for `HTTP.swift`:**
```swift
#if canImport(FoundationNetworking)
private func sendTask(_ urlRequest: URLRequest) async throws -> (Data, URLResponse) {
    final class State: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<(Data, URLResponse), Error>?
        private var task: URLSessionDataTask?
        private var finished = false
        private var early: Result<(Data, URLResponse), Error>?

        func start(task: URLSessionDataTask, continuation: CheckedContinuation<(Data, URLResponse), Error>) {
            let immediate: Result<(Data, URLResponse), Error>? = lock.withLock {
                if let early { return early }
                if Task.isCancelled { finished = true; return .failure(CancellationError()) }
                self.task = task
                self.continuation = continuation
                return nil
            }
            if let immediate { task.cancel(); continuation.resume(with: immediate) }
            else { task.resume() }
        }

        func finish(_ result: Result<(Data, URLResponse), Error>) {
            let cont: CheckedContinuation<(Data, URLResponse), Error>? = lock.withLock {
                guard !finished else { return nil }
                finished = true
                let c = continuation; continuation = nil; task = nil
                if c == nil { early = result }
                return c
            }
            cont?.resume(with: result)
        }

        func cancel() {
            let (cont, active): (CheckedContinuation<(Data, URLResponse), Error>?, URLSessionDataTask?) = lock.withLock {
                guard !finished else { return (nil, nil) }
                finished = true
                let c = continuation, t = task; continuation = nil; task = nil
                if c == nil { early = .failure(CancellationError()) }
                return (c, t)
            }
            active?.cancel()
            cont?.resume(throwing: CancellationError())
        }
    }

    let state = State()
    let task = session.dataTask(with: urlRequest) { data, response, error in
        if let error { state.finish(.failure(error)); return }
        guard let response else { state.finish(.failure(URLError(.badServerResponse))); return }
        state.finish(.success((data ?? Data(), response)))
    }
    return try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { continuation in
            state.start(task: task, continuation: continuation)
        }
    } onCancel: {
        state.cancel()
    }
}
#endif
```

**TLS & Security Audit for `HTTP.swift` on Windows:**
- Swift's Windows `FoundationNetworking` links `libcurl` compiled against Windows **SChannel**, so HTTPS requests to `login.microsoftonline.com` and `graph.microsoft.com` validate server certificates against the Windows system root store (`CURLOPT_SSL_VERIFYPEER = 1`, `CURLOPT_SSL_VERIFYHOST = 2`) and inherit OS SChannel TLS 1.2+/1.3 policy.
- **Verification Gate (Phase 2/5):** Confirm in a Windows test against a localhost self-signed HTTPS server that `URLSessionHTTP` rejects untrusted certificates with no "accept anyway" path, and confirm no cookies/tokens persist to disk.

### 1.3 `Sources/WoozyMailIMAP/SecureConnection.swift`
| Lines | Symbol / Pattern | Windows Issue |
|---|---|---|
| L3, L8–18 | `import Security`, `SecTrust`, `SecPolicyCreateSSL`, `SecTrustSetPolicies`, `SecTrustEvaluateWithError` | Apple Security.framework only — does not exist on Windows. |
| L27–29, L50–64, L66, L81–84, L101–113, L215–224, L240–245, L269–340, L433–461 | `URLSession`, `URLSessionStreamTask`, `tlsMinimumSupportedProtocolVersion`, `streamTask(withHostName:port:)`, `startSecureConnection()`, `readData(ofMinLength:maxLength:timeout:)`, `write(_:timeout:)`, `URLSessionTaskDelegate`, `URLAuthenticationChallenge`, `URLCredential(trust:)` | **`URLSessionStreamTask` is NOT implemented in `FoundationNetworking` on Windows.** Attempting to use it fails at compile or runtime (`NSUnimplemented`). Must be replaced under `#if os(Windows)` with the native WinSock2 + SChannel + CryptoAPI implementation specified in Section 3. |

### 1.4 `Sources/WoozyMailEvents/PageFetching.swift` & `EventPageReader.swift`
| File & Lines | Symbol / Pattern | Windows Issue | Required Fix |
|---|---|---|---|
| `EventPageReader.swift:2, 107` | `URLError` (`.timedOut`) | Missing `import FoundationNetworking` on Windows. | Add `#if canImport(FoundationNetworking)` / `import FoundationNetworking` / `#endif`. |
| `PageFetching.swift:2` | `URLSession*`, `URLRequest`, `URLResponse`, `HTTPURLResponse`, `URLAuthenticationChallenge`, `URLCredential`, `NSURLAuthenticationMethodServerTrust` | Missing `import FoundationNetworking` on Windows. | Add `#if canImport(FoundationNetworking)` / `import FoundationNetworking` / `#endif`. |
| **`PageFetching.swift:121`** | `configuration.waitsForConnectivity = false` | **COMPILE FAILURE on Windows:** property does not exist in `FoundationNetworking`. | Wrap in `#if !canImport(FoundationNetworking)`. |
| **`PageFetching.swift:125`** | `configuration.tlsMinimumSupportedProtocolVersion = .TLSv12` | **COMPILE FAILURE on Windows:** `tls_protocol_version_t` and this property do not exist in `FoundationNetworking`. | Wrap in `#if !canImport(FoundationNetworking)` (and see WinHTTP fallback note below). |
| `PageFetching.swift:219–225` | `willPerformHTTPRedirection` returning `completionHandler(nil)` + `finish(..., cancelTask: true)` | Supported in `FoundationNetworking`, **but must be tested on Windows**: verify `libcurl` does NOT auto-follow 3xx before invoking delegate and populates `response.url` matching target origin (required by fail-closed check `EventPageReader.swift:63`). | Run `EventPageReaderTests.urlSessionPageFetcherStreamsChunksRespectsByteLimitAndRefusesRedirects` plus a live localhost Windows redirect test. |
| `PageFetching.swift:227–234` | `didReceive challenge` (`NSURLAuthenticationMethodServerTrust`) | In `FoundationNetworking`, `libcurl` validates TLS directly via SChannel and does not fire a server-trust delegate challenge; for HTTP auth challenges (401 Basic/Digest/NTLM/Negotiate), `completionHandler(.cancelAuthenticationChallenge, nil)` rejects them. | Keep delegate method (guards against HTTP auth); ensure `urlCredentialStorage = nil`. **Security test on Windows:** verify a 401 `WWW-Authenticate: Negotiate` / `NTLM` response NEVER sends Windows SSPI domain credentials! |
| `PageFetching.swift:236–285` | `didReceive response` (`.cancel` on non-HTML) & `didReceive data` (decompressed `byteLimit` cap) | Supported in `FoundationNetworking`. Confirm `libcurl` stops downloading promptly after `task.cancel()` so hostile multi-GB responses cannot exhaust RAM/bandwidth. | Keep as-is; add Windows integration test with oversized stream. |
| `Tests/WoozyMailEventsTests/EventPageReaderTests.swift:2, 185–256` | `URLProtocol`, `URLError`, `HTTPURLResponse`, `URLRequest` | Missing `#if canImport(FoundationNetworking) import FoundationNetworking #endif` in test file. | Add conditional import in `EventPageReaderTests.swift`. |

> **Architecture Note (WinHTTP Fallback for `PageFetching.swift`):** If Phase 2/5 Windows integration testing reveals any `FoundationNetworking` (`libcurl`) defect with (a) enforcing TLS 1.2+ independent of legacy Windows registry overrides, (b) stopping 3xx redirects before following, or (c) `URLProtocol` / `didReceive response` cancellation, swap `URLSessionPageFetcher`'s live path (when `protocolClasses == nil`) on `#if os(Windows)` to **WinHTTP** (`WinHttpOpen` → `WINHTTP_OPTION_SECURE_PROTOCOLS = WINHTTP_FLAG_SECURE_PROTOCOL_TLS1_2 | WINHTTP_FLAG_SECURE_PROTOCOL_TLS1_3` → `WINHTTP_OPTION_REDIRECT_POLICY = WINHTTP_OPTION_REDIRECT_POLICY_NEVER` → `WINHTTP_OPTION_DISABLE_FEATURE = WINHTTP_DISABLE_COOKIES | WINHTTP_DISABLE_AUTHENTICATION` → `WINHTTP_OPTION_AUTOLOGON_POLICY = WINHTTP_AUTOLOGON_SECURITY_LEVEL_HIGH`). This guarantees strict TLS 1.2+, zero redirects, zero cookies, and zero NTLM auto-logon directly at the OS HTTP layer while keeping `URLProtocol` tests working.

---

## 2. Windows Credential Manager Design (`WinSDK` / `Advapi32`)

Applies to:
- `Sources/WoozyMailOutlook/TokenStore.swift` (L1–64; currently `import Security`)
- `Sources/WoozyMailIMAP/PasswordStore.swift` (L1–62; currently `import Security`)

`InMemoryTokenStore` (`TokenStore.swift:67–89`), `InMemoryPasswordStore` (`PasswordStore.swift:65–76`), and `Secret` (`PasswordStore.swift:79–86`) are 100% pure Swift and require **zero changes**.

### 2.1 Public API & `SECURITY.md` Parity
- Keep the exact public struct names `KeychainTokenStore` (`TokenStore.swift:18`, default `service = "com.woozy.mail.outlook"`) and `KeychainPasswordStore` (`PasswordStore.swift:16`, default `service = "Woozy Mail IMAP"`) using `#if os(Windows)` inside the struct implementation so every call site (`OutlookAuth.swift:111`, `AccountsList.swift:65`, `IMAPProvider.swift:36`, `MailAccounts.swift:47`, `OutlookAuthTests.swift:165`, `UnitTests.swift:311`) compiles unchanged on both macOS and Windows.
- Guard `import Security` with `#if canImport(Security)` and add `#elseif os(Windows)` / `import WinSDK` / `#endif`.
- **Parity guarantees (`SECURITY.md`):**
  - Secrets are stored **only** in Windows Credential Manager (`CRED_TYPE_GENERIC`), encrypted under the current Windows user's DPAPI master key.
  - **Local-machine-only persistence:** Use `DWORD(CRED_PERSIST_LOCAL_MACHINE)` (`2`) — **NEVER** `CRED_PERSIST_ENTERPRISE` (`3`, which roams across Active Directory domain profiles). This matches macOS `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`.
  - Removing an account deletes the credential (and any chunks) cleanly; deleting a missing credential (`ERROR_NOT_FOUND == 1168`) succeeds idempotently (matching `errSecItemNotFound`).
  - Passwords and refresh tokens are **never** written to JSON files, caches, logs, or error messages.
  - Tests continue to use `InMemoryTokenStore` / `InMemoryPasswordStore` and never touch real user credentials.

### 2.2 Credential Schema (`CREDENTIALW`)
| `CREDENTIALW` Field | `TokenStore.swift` (Outlook) | `PasswordStore.swift` (IMAP/SMTP) | Notes |
|---|---|---|---|
| `Flags` | `0` | `0` | — |
| `Type` | `DWORD(CRED_TYPE_GENERIC)` (`1`) | `DWORD(CRED_TYPE_GENERIC)` (`1`) | Visible in Control Panel → Credential Manager → Generic Credentials |
| `TargetName` | `"\(service):\(email.lowercased())"` (e.g., `com.woozy.mail.outlook:user@uni.edu`) | `"\(service):\(email.lowercased())"` (e.g., `Woozy Mail IMAP:user@fastmail.com`) | Windows target lookup is case-insensitive; lowercasing guarantees macOS parity. Max 32,767 UTF-16 chars. |
| `UserName` | `email.lowercased()` | `email.lowercased()` | Max 513 UTF-16 chars (`CRED_MAX_USERNAME_LENGTH`). |
| `Comment` | `"Woozy Mail Outlook sign-in (\(email.lowercased()))"` | `"\(service) (\(email.lowercased()))"` | Max 256 UTF-16 chars (`CRED_MAX_STRING_LENGTH`); truncate safely to 255 chars if long email. |
| `Persist` | `DWORD(CRED_PERSIST_LOCAL_MACHINE)` (`2`) | `DWORD(CRED_PERSIST_LOCAL_MACHINE)` (`2`) | Non-roaming, DPAPI user-scoped, survives reboot. |
| `CredentialBlob` | Raw **UTF-8** bytes (`Data(secret.utf8)`) | Raw **UTF-8** bytes (`Data(secret.utf8)`) | **MUST be UTF-8, NOT UTF-16LE** (UTF-16 doubles byte size and halves capacity). If byte count is 0, pass `nil` and `CredentialBlobSize = 0`. |
| `CredentialBlobSize` | `DWORD(bytes.count)` (≤ 2560 per entry) | `DWORD(bytes.count)` (≤ 2560 per entry) | Enforced by `wincred.h` `CRED_MAX_CREDENTIAL_BLOB_SIZE = 5 * 512 = 2560`. |

### 2.3 Critical Finding: `CRED_MAX_CREDENTIAL_BLOB_SIZE` (2560 Bytes) & Zero-File Chunking for Outlook Refresh Tokens
- **The Hazard:** Windows `CredWriteW` enforces a hard maximum of **`CRED_MAX_CREDENTIAL_BLOB_SIZE = 2560` bytes** (`5 * 512`). Exceeding 2560 bytes fails immediately with `ERROR_INVALID_PARAMETER` (`87`).
- Microsoft Entra ID / Azure AD OAuth2 refresh tokens are opaque encrypted blobs that commonly reach **1,200–3,500+ bytes** (especially with Continuous Access Evaluation or multi-scope grants). Writing an Outlook refresh token directly to a single `CRED_TYPE_GENERIC` entry **will silently fail in production** on affected Microsoft tenants.
- **Solution (Zero Disk Files, 100% Credential Manager):**
  Implement a deterministic chunking protocol inside the Windows Credential Manager helper (used by `TokenStore.swift`, and harmlessly usable by `PasswordStore.swift` as well):
  - `private static let singleEntryLimit = 2560`
  - `private static let chunkSize = 2048`
  - `private static let maxChunks = 16` (32 KiB cap)
  - `private static let chunkMagic = Data("WZM1:".utf8)` (5-byte prefix)
  - **Write (`setRefreshToken` / `setPassword`):**
    1. Convert `secret` to mutable `var utf8 = Array(secret.utf8)`; `defer { wipe(&utf8) }`.
    2. **Fast path** (`utf8.count <= singleEntryLimit` and `!utf8.starts(with: chunkMagic)`):
       - Call `writeSingle(target: baseTarget, user: account, comment: comment, bytes: utf8)`.
       - Call `deleteChunks(baseTarget: baseTarget, startingAt: 1)` so any stale chunks from a previously longer rotated token are removed immediately.
    3. **Chunked path** (`utf8.count > singleEntryLimit` or starts with `chunkMagic`):
       - Slice into `chunks` of `chunkSize` bytes; reject if `chunks.count > maxChunks` (`MailError("The credential is too large to save in Windows Credential Manager.")`).
       - Write chunks `1...chunks.count` **first** under targets `"\(baseTarget)#1"` ... `"\(baseTarget)#\(chunks.count)"`.
       - Write manifest `Array("WZM1:\(chunks.count)".utf8)` to `baseTarget` **last** (crash-safe commit point).
       - Call `deleteChunks(baseTarget: baseTarget, startingAt: chunks.count + 1)` to remove any leftover trailing chunks from an even longer prior token.
  - **Read (`refreshToken` / `password`):**
    1. Call `readSingle(target: baseTarget)`. If `nil` (`ERROR_NOT_FOUND`), return `nil`.
    2. If bytes do **not** start with `chunkMagic`, decode UTF-8 and wipe local byte buffer before returning.
    3. If bytes start with `chunkMagic`: parse chunk count `n` (`1...maxChunks`). Read `"\(baseTarget)#1"` ... `"\(baseTarget)#\(n)"` in order, concatenating into `var combined: [UInt8]` (`defer { wipe(&combined) }`). If any chunk is missing (`nil`), throw `MailError("Could not read the Outlook sign-in in Windows Credential Manager: incomplete credential.")` so the app surfaces a clean re-sign-in prompt rather than passing a truncated token.
  - **Delete (`removeRefreshToken` / `removePassword`):**
    1. Call `deleteSingle(target: baseTarget)` (ignoring `ERROR_NOT_FOUND`).
    2. Call `deleteChunks(baseTarget: baseTarget, startingAt: 1)` looping `CredDeleteW("\(baseTarget)#\(i)", DWORD(CRED_TYPE_GENERIC), 0)` until `ERROR_NOT_FOUND` (bounded by `maxChunks` + safety ceiling `64`).

### 2.4 Exact Win32 API Sequence, Lifetime Safety & Memory Hygiene
```swift
// Required WinSDK calls (Advapi32.lib):
// CredReadW(LPCWSTR TargetName, DWORD Type, DWORD Flags, PCREDENTIALW *Credential) -> WindowsBool
// CredWriteW(PCREDENTIALW Credential, DWORD Flags) -> WindowsBool
// CredDeleteW(LPCWSTR TargetName, DWORD Type, DWORD Flags) -> WindowsBool
// CredFree(PVOID Buffer) -> Void
```
1. **UTF-16 Pointer Lifetime Safety:** Never use `.withCString` on temporary strings whose pointers escape into a `CREDENTIALW` struct. Always nest `withUnsafeMutableBufferPointer` over null-terminated `[WCHAR]` arrays (`var targetW = Array(target.utf16) + [0]`):
   ```swift
   var targetW = Array(target.utf16) + [0]
   var userW = Array(user.utf16) + [0]
   var commentW = Array(String(comment.prefix(255)).utf16) + [0]
   var payload = bytes
   defer { wipe(&payload) }
   let ok: Bool = targetW.withUnsafeMutableBufferPointer { tPtr in
       userW.withUnsafeMutableBufferPointer { uPtr in
           commentW.withUnsafeMutableBufferPointer { cPtr in
               payload.withUnsafeMutableBufferPointer { bPtr in
                   var cred = CREDENTIALW()
                   cred.Type = DWORD(CRED_TYPE_GENERIC)
                   cred.TargetName = tPtr.baseAddress
                   cred.UserName = uPtr.baseAddress
                   cred.Comment = cPtr.baseAddress
                   cred.Persist = DWORD(CRED_PERSIST_LOCAL_MACHINE)
                   cred.CredentialBlobSize = DWORD(bPtr.count)
                   cred.CredentialBlob = bPtr.count > 0 ? bPtr.baseAddress : nil
                   return CredWriteW(&cred, 0)
               }
           }
       }
   }
   if !ok { throw winCredError(GetLastError(), verb: "save") }
   ```
2. **Immediate `GetLastError()` Capture:** Capture `let code = GetLastError()` on the exact line after `CredReadW`/`CredWriteW`/`CredDeleteW` returns `false`, before any Swift allocation or Foundation call can overwrite the thread's last error.
   - `ERROR_NOT_FOUND` (`DWORD(1168)`): return `nil` on read; treat as success on delete.
   - `CredWriteW` upserts natively (no separate `SecItemAdd` / `SecItemUpdate` dance required).
3. **`CredFree` & Secret Zeroing (`SecureZeroMemory` Swift Caveat):**
   - `SecureZeroMemory` is an inline macro in `winnt.h` and is **not** imported as a callable symbol by Swift `WinSDK`.
   - Implement `private func wipe(_ bytes: inout [UInt8])` using a non-optimizable volatile write (e.g., `bytes.withUnsafeMutableBytes { raw in for i in 0..<raw.count { _ = InterlockedExchange8(raw.baseAddress!.assumingMemoryBound(to: CChar.self).advanced(by: i), 0) } }` or Swift `Synchronization.Atomic` / a 3-line C shim calling `SecureZeroMemory`), and call it on every local secret buffer in `defer`!
   - On `CredReadW`: immediately `defer { CredFree(credPtr) }` when `credPtr != nil`, copy `CredentialBlob[0..<CredentialBlobSize]` into a local `[UInt8]`, decode to `String`, and wipe the local `[UInt8]` in `defer`.
4. **Redacted Error Formatting:**
   - Format `code: DWORD` via `FormatMessageW(DWORD(FORMAT_MESSAGE_ALLOCATE_BUFFER | FORMAT_MESSAGE_FROM_SYSTEM | FORMAT_MESSAGE_IGNORE_INSERTS), nil, code, 0, ...)` (remembering `LocalFree`), trimmed to one line, falling back to `"error \(code)"`.
   - Never include `target`, `email` secrets, or blob data in the error:
     - `TokenStore`: `"Could not \(verb) the Outlook sign-in in Windows Credential Manager: \(text)"`
     - `PasswordStore`: `"Could not \(verb) the mail password in Windows Credential Manager: \(text)"`

---

## 3. Windows TLS 1.2+ TCP Stream Design (`WoozyMailIMAP/SecureConnection.swift`)

### 3.1 Preserving the Existing `SecureConnection` Contract
All callers (`IMAPClient.swift`, `SMTPClient.swift`, `IMAPSession.swift`, `IMAPProvider.swift`) expect the exact existing interface:
- `init(host: String, port: Int, security: ServerSecurity, timeout: TimeInterval, trust: TrustPolicy, resourceTimeout: TimeInterval = 0)` (**synchronous**)
- `var isSecure: Bool` (true **only** after TLS handshake completes **and** `TrustPolicy` passes)
- `var closed: Bool`, `var hasBufferedBytes: Bool`
- `func upgradeToTLS() throws` (**synchronous**; refuses if `available > 0` or unsolicited bytes already arrived)
- `func write(_ data: Data, beforeTLS: Bool = false) async throws`
- `func readLine(maxLength: Int = 100_000) async throws -> Data`
- `func readLine(maxLength: Int, skipLimit: Int) async throws -> (line: Data, truncated: Bool, skipped: Int)`
- `func read(count: Int) async throws -> Data`
- `func skip(count: Int) async throws`
- `func within<T>(_ seconds: TimeInterval, _ body: () async throws -> T) async throws -> T`
- `func patient<T>(_ seconds: TimeInterval, _ body: () async throws -> T) async throws -> T`
- `func close()`

**Key Design Insight (Zero Caller Churn):**
Keep `OverlongLine` (`L346–387`), `readLine`, `read(count:)`, `skip(count:)`, `within`, `patient`, `compactIfNeeded`, and the `buffer`/`readOffset` plaintext ring shared across both platforms! Isolate ONLY the platform transport (`SecureTransport` or `#if os(Windows)` backend inside `SecureConnection.swift` or a companion `Sources/WoozyMailIMAP/SecureConnectionWindows.swift` file).
Because `init` and `upgradeToTLS()` are synchronous (just like macOS `URLSessionStreamTask.startSecureConnection()`), the Windows backend lazily executes TCP connect and SChannel TLS handshake + `TrustPolicy` verification at the entry of the first async `write(...)` or `fill()` after `init` / `upgradeToTLS()`:
- **`.tls` (IMAPS 993 / SMTPS 465):** `init` sets `_tlsRequested = true`. First `fill()` (reading `* OK` or `220`) performs: TCP connect → SChannel TLS 1.2+ handshake → protocol version assertion → `TrustPolicy` certificate + hostname verification → decrypt greeting. If the cert fails, zero IMAP/SMTP bytes are ever sent (`SecurityTests.swift:12–39`).
- **`.startTLS` (IMAP 143 / SMTP 587):** `init` sets `_tlsRequested = false`. First `fill()` connects TCP plainly and reads greeting. `write(..., beforeTLS: true)` sends `CAPABILITY`/`STARTTLS` or `EHLO`/`STARTTLS`. `upgradeToTLS()` validates zero buffered/queued plaintext bytes and sets `_tlsRequested = true`. Next `write("W3 CAPABILITY\r\n", beforeTLS: false)` (or `EHLO`) **first** runs the full SChannel handshake + TLS 1.2+ check + `TrustPolicy` verification **before** encrypting and transmitting a single byte of `"W3 CAPABILITY\r\n"` (`SecurityTests.swift:109–128`).

### 3.2 Unimported C Macros & Constants to Define in Swift (`WinSDK`)
Swift's `WinSDK` overlay does not import C pointer-cast or wide-string literal macros. Define these exact constants under `#if os(Windows)`:
```swift
private let UNISP_NAME_UTF16: [UInt16] = Array("Microsoft Unified Security Protocol Provider".utf16) + [0]
private let CERT_CHAIN_POLICY_SSL_PTR = UnsafePointer<CChar>(bitPattern: 4)!       // (LPCSTR)4
private let CERT_STORE_PROV_MEMORY_PTR = UnsafePointer<CChar>(bitPattern: 2)!      // (LPCSTR)2
private let OID_PKIX_KP_SERVER_AUTH = "1.3.6.1.5.5.7.3.1"                          // szOID_PKIX_KP_SERVER_AUTH
private let SCHANNEL_SHUTDOWN_TOKEN: DWORD = 1

// SSPI ISC_REQ flags (sspi.h)
private let kISCReqFlags: ULONG =
    ULONG(ISC_REQ_SEQUENCE_DETECT) |        // 0x00000008
    ULONG(ISC_REQ_REPLAY_DETECT) |          // 0x00000004
    ULONG(ISC_REQ_CONFIDENTIALITY) |        // 0x00000010
    ULONG(ISC_REQ_USE_SUPPLIED_CREDS) |     // 0x00000080 (NEVER auto-send client cert!)
    ULONG(ISC_REQ_ALLOCATE_MEMORY) |        // 0x00000100
    ULONG(ISC_REQ_STREAM) |                 // 0x00008000
    ULONG(ISC_REQ_MANUAL_CRED_VALIDATION)   // 0x00080000 (explicit CryptoAPI verification)

// SECURITY_STATUS codes (winerror.h)
private let kSecEOK: SECURITY_STATUS                  = 0
private let kSecIContinueNeeded: SECURITY_STATUS      = 0x00090312
private let kSecIContextExpired: SECURITY_STATUS      = 0x00090317
private let kSecIRenegotiate: SECURITY_STATUS         = 0x00090321
private let kSecEIncompleteMessage: SECURITY_STATUS   = Int32(bitPattern: 0x80090318)
private let kSecEAlgorithmMismatch: SECURITY_STATUS   = Int32(bitPattern: 0x80090331)
```

### 3.3 Non-Blocking WinSock2 Socket Layer (Zero Cooperative-Thread Blocking, Instant Cancellation)
1. **One-Time WinSock2 Initialization:**
   ```swift
   private enum WinSockRuntime {
       static let initResult: Int32 = {
           var wsa = WSADATA()
           return WSAStartup(WORD(0x0202), &wsa) // Winsock 2.2
       }()
   }
   ```
   Check `WinSockRuntime.initResult == 0` before any socket call.
2. **Dedicated Serial I/O Queue + Dual-Event Wait (`WSAEventSelect` + `WSAWaitForMultipleEvents`):**
   - Run all socket + SChannel operations off Swift Concurrency's cooperative thread pool on a per-connection serial `DispatchQueue(label: "woozy-mail.imap.io", qos: .userInitiated)`.
   - Maintain two Win32 handles per connection:
     - `socketEvent = WSACreateEvent()` bound via `WSAEventSelect(sock, socketEvent, FD_CONNECT | FD_READ | FD_WRITE | FD_CLOSE)`.
     - `cancelEvent = CreateEventW(nil, true, false, nil)` (manual-reset event).
   - **Cancellation / `close()` wakeup:** Calling `close()` or Swift `Task` cancellation (`onCancel`) calls `SetEvent(cancelEvent)`. Any blocked `WSAWaitForMultipleEvents(2, [socketEvent, cancelEvent], false, waitMs, false)` wakes up immediately (`WSA_WAIT_EVENT_0 + 1`), aborts I/O, closes handles, and resumes the Swift continuation strictly once (guarded by `BoundState<T>` / `NSLock`).
   - **Non-blocking Connect + Happy-Eyeballs / Multi-Record Resolution:**
     - Resolve `host` + `String(port)` using `getaddrinfo` (`AF_UNSPEC`, `SOCK_STREAM`, `IPPROTO_TCP`) on the I/O queue (check `cancelEvent` and overall deadline before and after!).
     - Iterate returned `addrinfo` entries; for each:
       - `socket(ai_family, ai_socktype, ai_protocol)`
       - Set `TCP_NODELAY = 1` via `setsockopt(sock, IPPROTO_TCP, TCP_NODELAY, ...)` (critical for IMAP/SMTP latency and TLS handshakes).
       - `WSAEventSelect(sock, socketEvent, FD_CONNECT | FD_READ | FD_WRITE | FD_CLOSE)` (automatically puts socket in non-blocking mode!).
       - Call `connect(sock, ai_addr, Int32(ai_addrlen))`. If `SOCKET_ERROR` and `WSAGetLastError() == WSAEWOULDBLOCK`, wait via `WSAWaitForMultipleEvents` for remaining connect timeout, then call `WSAEnumNetworkEvents(sock, socketEvent, &netEvents)` and check `netEvents.iErrorCode[FD_CONNECT_BIT] == 0`.
       - Enforce optional `resourceTimeout` (for short-lived SMTP connections, `SMTPClient.swift:26`) as an overall `connectionDeadline = Date().addingTimeInterval(resourceTimeout)` whenever `resourceTimeout > 0`.
   - **Bounded Read/Write Primitives (`rawRecv` / `rawSendAll`):**
     - Compute remaining timeout `ms = min(readWait ?? timeout, deadline?.timeIntervalSinceNow ?? .infinity, connectionDeadline?.timeIntervalSinceNow ?? .infinity)`. If `ms <= 0`, close and throw `MailError("\(host) took too long to answer.", noAnswer: true)` (or `"\(host) didn't answer in time."`).
     - In `rawSendAll`, loop `send(...)` until all bytes are written; on `WSAEWOULDBLOCK`, wait on `[socketEvent, cancelEvent]` for `FD_WRITE | FD_CLOSE`.
     - In `rawRecv`, call `recv(...)`; on `WSAEWOULDBLOCK`, wait on `[socketEvent, cancelEvent]` for `FD_READ | FD_CLOSE`. `recv == 0` signals EOF.

### 3.4 SChannel Credentials Acquisition (Strict TLS 1.2+ / TLS 1.3)
Use modern **`SCH_CREDENTIALS` (v5)** with `TLS_PARAMETERS` so **both TLS 1.2 and TLS 1.3** work while **SSL 2.0, SSL 3.0, TLS 1.0, and TLS 1.1 are unconditionally disabled**, with automatic fallback to `SCHANNEL_CRED` (v4, `SP_PROT_TLS1_2_CLIENT`) if an older Windows 10 build rejects v5:
```swift
var tlsParams = TLS_PARAMETERS()
// Explicitly disable everything older than TLS 1.2 (leaves TLS 1.2 and TLS 1.3 enabled):
tlsParams.grbitDisabledProtocols =
    DWORD(SP_PROT_SSL2_CLIENT) |
    DWORD(SP_PROT_SSL3_CLIENT) |
    DWORD(SP_PROT_TLS1_0_CLIENT) |
    DWORD(SP_PROT_TLS1_1_CLIENT)

var schCred = SCH_CREDENTIALS()
schCred.dwVersion = DWORD(SCH_CREDENTIALS_VERSION) // 5
schCred.dwFlags =
    DWORD(SCH_CRED_NO_DEFAULT_CREDS) |             // never send user client certs
    DWORD(SCH_CRED_MANUAL_CRED_VALIDATION) |       // we validate via CryptoAPI + TrustPolicy
    DWORD(SCH_USE_STRONG_CRYPTO)                   // disable weak ciphers/hashes (RC4, MD5, EXPORT)
schCred.cTlsParameters = 1
// Bind &tlsParams inside withUnsafeMutablePointer(&tlsParams) around AcquireCredentialsHandleW!
```
- Call `AcquireCredentialsHandleW(nil, UNISP_NAME_UTF16_PTR, DWORD(SECPKG_CRED_OUTBOUND), nil, &schCred, nil, nil, &credHandle, &expiry)`.
- If status is `SEC_E_INVALID_TOKEN` or `SEC_E_UNSUPPORTED_FUNCTION`, retry with legacy `SCHANNEL_CRED`:
  - `dwVersion = DWORD(SCHANNEL_CRED_VERSION)` (`4`)
  - `grbitEnabledProtocols = DWORD(SP_PROT_TLS1_2_CLIENT)` (`0x00000800`)
  - `dwFlags = DWORD(SCH_CRED_NO_DEFAULT_CREDS | SCH_CRED_MANUAL_CRED_VALIDATION | SCH_USE_STRONG_CRYPTO)`
- **Per-connection credentials handle:** Matches macOS (`SecureConnection.swift:59` — one session per connection, no cross-host TLS session cache pollution).

### 3.5 SChannel Handshake Loop (`InitializeSecurityContextW`) & SNI
Maintain a dedicated `encryptedReadBuffer = Data()` separate from plaintext `buffer` (`SecureConnection.swift:31`). Cap `encryptedReadBuffer` during handshake at **`262_144` bytes (256 KiB)** so a hostile server cannot exhaust memory during handshake.

1. **Initial ClientHello (`phContext == nil`):**
   - `var targetW = Array(host.utf16) + [0]` — passed as `pszTargetName` so SChannel emits the **RFC 6066 SNI** extension for the exact host dialled.
   - Output descriptor: 1 buffer (`SECBUFFER_TOKEN`, `pvBuffer = nil`, `cbBuffer = 0`; SChannel allocates via `ISC_REQ_ALLOCATE_MEMORY`).
   - Call `InitializeSecurityContextW(&credHandle, nil, targetWPtr, kISCReqFlags, 0, 0, nil, 0, &ctxtHandle, &outDesc, &outAttrs, nil)`.
   - Must return `SEC_I_CONTINUE_NEEDED`. Send `outBuf[0]` bytes via `rawSendAll` (bounded by handshake timeout), then `FreeContextBuffer(outBuf[0].pvBuffer)`.
2. **Handshake Continuation Loop:**
   While `status == kSecIContinueNeeded || status == kSecEIncompleteMessage`:
   - If `status == kSecEIncompleteMessage || encryptedReadBuffer.isEmpty`:
     - Enforce `encryptedReadBuffer.count < 262_144`.
     - Read ciphertext chunk via `rawRecv` (respecting timeout + `deadline`) and append to `encryptedReadBuffer`. If EOF (`0` bytes), fail handshake.
   - Build input `SecBuffer[2]`:
     - `[0]`: `SECBUFFER_TOKEN`, pointing to `encryptedReadBuffer` bytes.
     - `[1]`: `SECBUFFER_EMPTY`, `nil`, `0`.
   - Build output `SecBuffer[2]`:
     - `[0]`: `SECBUFFER_TOKEN`, `nil`, `0`.
     - `[1]`: `SECBUFFER_ALERT`, `nil`, `0`.
   - Call `InitializeSecurityContextW(&credHandle, &ctxtHandle, targetWPtr, kISCReqFlags, 0, 0, &inDesc, 0, nil, &outDesc, &outAttrs, nil)`.
   - Always `defer { free outBuf[0].pvBuffer and outBuf[1].pvBuffer if non-nil }` via `FreeContextBuffer`.
   - If `status == kSecEOK || status == kSecIContinueNeeded || (status < 0 && (outAttrs & ISC_RET_EXTENDED_ERROR) != 0)`:
     - If `outBuf[0].cbBuffer > 0 && outBuf[0].pvBuffer != nil`: send output token bytes (including TLS error alerts on failure!).
   - **Buffer Advancement (`SECBUFFER_EXTRA` — CRITICAL):**
     - If `status == kSecEIncompleteMessage`: keep all of `encryptedReadBuffer` and loop to `rawRecv` more bytes.
     - Else if `inBuf[1].BufferType == DWORD(SECBUFFER_EXTRA)` and `inBuf[1].cbBuffer > 0`:
       - Slice `encryptedReadBuffer = Data(encryptedReadBuffer.suffix(Int(inBuf[1].cbBuffer)))`!
       - **Why this matters:** Servers on IMAPS/SMTPS frequently coalesce `* OK` / `220` encrypted application records right after the TLS `Finished` record in the same TCP packet. Discarding `SECBUFFER_EXTRA` drops the greeting and hangs the connection!
     - Else: `encryptedReadBuffer.removeAll(keepingCapacity: true)`.
   - If `status == kSecEOK`: exit loop.
   - If `status != kSecIContinueNeeded && status != kSecEIncompleteMessage`: close socket, delete context, and throw mapped TLS failure.

### 3.6 Post-Handshake Verification (Before ANY Application Data Is Sent or Decrypted)
Immediately upon `status == kSecEOK`, BEFORE marking `isSecure = true` or encrypting/decrypting any IMAP/SMTP bytes:

1. **Belt-and-Suspenders Protocol Floor Check (`SECPKG_ATTR_CONNECTION_INFO`):**
   ```swift
   var connInfo = SecPkgContext_ConnectionInfo()
   let ciStatus = QueryContextAttributesW(&ctxtHandle, DWORD(SECPKG_ATTR_CONNECTION_INFO), &connInfo)
   let minTLS12 = DWORD(SP_PROT_TLS1_2_CLIENT) | DWORD(SP_PROT_TLS1_3_CLIENT)
   guard ciStatus == kSecEOK, (connInfo.dwProtocol & minTLS12) != 0 else {
       close()
       throw MailError("Couldn't connect securely to \(host). It may not support TLS on port \(port).")
   }
   ```
   Guarantees TLS 1.1 and older can **never** pass even if a host machine has weakened Schannel registry keys (`TLSVersionTests.swift:9`).

2. **System Root Certificate Chain + SNI Hostname Verification (`Crypt32`):**
   ```swift
   var certContext: PCCERT_CONTEXT?
   let certStatus = QueryContextAttributesW(&ctxtHandle, DWORD(SECPKG_ATTR_REMOTE_CERT_CONTEXT), &certContext)
   guard certStatus == kSecEOK, let cert = certContext else {
       close()
       throw MailError("Couldn't connect securely to \(host): the server didn't present a certificate.")
   }
   defer { CertFreeCertificateContext(cert) }
   if let reason = trust.evaluate(cert, host) {
       recordTrustFailure(reason)
       close()
       throw MailError("Couldn't connect securely to \(host): \(reason).")
   }
   ```
   **Exact `TrustPolicy.system` implementation on Windows:**
   - Construct `CERT_CHAIN_PARA`:
     - `cbSize = DWORD(MemoryLayout<CERT_CHAIN_PARA>.size)`
     - `RequestedUsage.dwType = DWORD(USAGE_MATCH_TYPE_AND)`
     - `RequestedUsage.Usage.cUsageIdentifier = 1`
     - `RequestedUsage.Usage.rgpszUsageIdentifier` → pointer to `"1.3.6.1.5.5.7.3.1"` (`szOID_PKIX_KP_SERVER_AUTH` — rejects non-TLS/client/code-signing certs!)
   - Call `CertGetCertificateChain`:
     - `hChainEngine = nil` (`HCCE_CURRENT_USER` — uses the Windows system & current-user Trusted Root Certification Authorities store)
     - `pCertContext = cert`
     - `pTime = nil` (current system clock — enforces notBefore / notAfter)
     - `hAdditionalStore = cert.pointee.hCertStore` (intermediates presented by the mail server in the TLS handshake!)
     - `dwFlags = DWORD(CERT_CHAIN_REVOCATION_CHECK_CHAIN_EXCLUDE_ROOT | CERT_CHAIN_REVOCATION_ACCUMULATIVE_TIMEOUT)`
   - `defer { CertFreeCertificateChain(chainContext) }`
   - Construct `HTTPSPolicyCallbackData` (`SSL_EXTRA_CERT_CHAIN_POLICY_PARA`):
     - `cbStruct = DWORD(MemoryLayout<HTTPSPolicyCallbackData>.size)`
     - `dwAuthType = DWORD(AUTHTYPE_SERVER)` (`2`) — **MUST be `AUTHTYPE_SERVER`**
     - **`fdwChecks = 0`** — **ZERO ignore flags!** Never set `SECURITY_FLAG_IGNORE_UNKNOWN_CA`, `SECURITY_FLAG_IGNORE_CERT_CN_INVALID`, `SECURITY_FLAG_IGNORE_CERT_DATE_INVALID`, or `SECURITY_FLAG_IGNORE_WRONG_USAGE` (`SECURITY.md`: no "accept anyway").
     - `pwszServerName = hostUTF16Ptr` — validates SAN DNSName/IPAddress (and legacy CN fallback per Windows SSL policy) against the exact `self.host` dialled!
   - Construct `CERT_CHAIN_POLICY_PARA`:
     - `cbSize = DWORD(MemoryLayout<CERT_CHAIN_POLICY_PARA>.size)`
     - `dwFlags = 0`
     - `pvExtraPolicyPara = &httpsPolicy`
   - Call `CertVerifyCertificateChainPolicy(CERT_CHAIN_POLICY_SSL_PTR, chainContext, &policyPara, &policyStatus)`.
   - **Evaluation rule (exact parity with macOS `SecTrustEvaluateWithError`):**
     - If `ok && policyStatus.dwError == 0`: return `nil` (trusted).
     - **Offline-revocation soft-fail check (only when revocation server is unreachable, NEVER when revoked):** If `ok && (policyStatus.dwError == DWORD(bitPattern: CRYPT_E_REVOCATION_OFFLINE) || policyStatus.dwError == DWORD(bitPattern: CRYPT_E_NO_REVOCATION_CHECK))`: inspect `chainContext.pointee.TrustStatus.dwErrorStatus`. Mask out ONLY `CERT_TRUST_REVOCATION_STATUS_UNKNOWN | CERT_TRUST_IS_OFFLINE_REVOCATION`. If the remaining error bits are `0` (meaning root trust, expiration, EKU, hostname, signature, and non-revocation all passed cleanly), allow soft-fail; if ANY other bit is set (including `CERT_TRUST_IS_REVOKED`, `CERT_TRUST_IS_UNTRUSTED_ROOT`, `CERT_TRUST_IS_NOT_TIME_VALID`, `CERT_TRUST_IS_NOT_VALID_FOR_USAGE`), fail!
     - On any failure, return `"the certificate for \(host) isn't trusted by Windows"` (contains `"isn't trusted"`, preserving `SecurityTests.swift:17, 228`!).

3. **Query Stream Buffer Sizes (`SECPKG_ATTR_STREAM_SIZES`):**
   - Call `QueryContextAttributesW(&ctxtHandle, DWORD(SECPKG_ATTR_STREAM_SIZES), &streamSizes)` to obtain `cbHeader`, `cbTrailer`, and `cbMaximumMessage`.
   - Set `tlsHandshakeComplete = true` and `checkerPassed = true`. Now `isSecure == true`.

### 3.7 Strict STARTTLS Upgrade Refusal on Injected Bytes
Matches `SECURITY.md:24–26`, `SecurityTests.swift:74–83`, and `HardeningTests.swift:349–356`:
1. **Buffered injection (same TCP segment as `OK Begin TLS\r\n`):** `upgradeToTLS()` checks `guard available == 0` — if any unread plaintext bytes remain in `buffer`, immediately call `close()` and throw `MailError("The mail server sent unexpected data before the secure connection started, so Woozy Mail stopped.")`.
2. **Kernel-queued injection (arrived in a second packet before `upgradeToTLS()` ran):** Before starting `InitializeSecurityContextW`, perform a non-blocking peek on the connected socket (`var probe: UInt8 = 0; let n = recv(sock, &probe, 1, MSG_PEEK)`). If `n > 0`, immediately `close()` and throw the same `"unexpected data before the secure connection started"` `MailError` before sending `ClientHello`!
3. **In-flight injection (arrives right after `ClientHello` is sent, e.g., `HardeningTests.swift:349`):** SChannel reads the injected plaintext bytes in `InitializeSecurityContextW`, fails immediately with `SEC_E_INVALID_TOKEN` / `SEC_E_UNSUPPORTED_FUNCTION`, tears down the socket, and **never** transitions to `isSecure = true` or sends any IMAP/SMTP command or password.
4. **Pre-TLS write guard:** Identical to `SecureConnection.swift:90–99`: `write(..., beforeTLS: true)` refuses once `tlsRequested == true`; `write(..., beforeTLS: false)` refuses unless `tlsRequested == true && trustFailure == nil` (and runs handshake + cert check before transmitting).

### 3.8 `EncryptMessage` & `DecryptMessage` Application Data Framing
1. **`writeEncrypted(_ data: Data)` (`EncryptMessage`):**
   - Chunk `data` by `let maxChunk = min(Int(streamSizes.cbMaximumMessage), Self.writePiece)` (typically 16,384 bytes per TLS record).
   - Allocate contiguous `var frame = [UInt8](repeating: 0, count: Int(streamSizes.cbHeader) + chunk.count + Int(streamSizes.cbTrailer))`.
   - `defer { wipe(&frame) }` — ensures SASL PLAIN / LOGIN credential payloads are zeroed from heap scratch immediately after send!
   - Copy `chunk` into `frame[cbHeader ..< cbHeader + chunk.count]`.
   - Build 4 `SecBuffer`s: `[SECBUFFER_STREAM_HEADER, SECBUFFER_DATA, SECBUFFER_STREAM_TRAILER, SECBUFFER_EMPTY]` wrapped in `SecBufferDesc(ulVersion: SECBUFFER_VERSION, cBuffers: 4, pBuffers: ...)`.
   - Call `EncryptMessage(&ctxtHandle, 0, &desc, 0)`. Require `status == kSecEOK`.
   - Compute exact wire length `Int(bufs[0].cbBuffer + bufs[1].cbBuffer + bufs[2].cbBuffer)` and send via `rawSendAll`.
2. **`readDecrypted()` (`DecryptMessage`):**
   - **CRITICAL:** Check `encryptedReadBuffer` **BEFORE** calling `rawRecv`! Any `SECBUFFER_EXTRA` bytes left from the TLS handshake or a prior multi-record TCP read must be decrypted first to avoid deadlocking on a server greeting!
   - Loop until ≥ 1 plaintext byte is appended to `buffer`:
     - If `encryptedReadBuffer.isEmpty` or `needMoreData`:
       - Enforce `encryptedReadBuffer.count < 128 * 1024` (hard cap on a single malformed TLS record; max RFC TLS record is ~16.5 KiB).
       - `let got = try rawRecv(...)`. If `got == 0` (EOF): close and throw `MailError("\(host) closed the connection.", noAnswer: true)`.
       - `needMoreData = false`.
     - Decrypt in-place over `encryptedReadBuffer` with 4 `SecBuffer`s: `[SECBUFFER_DATA(encryptedReadBuffer), SECBUFFER_EMPTY, SECBUFFER_EMPTY, SECBUFFER_EMPTY]`.
     - Switch on `DecryptMessage(&ctxtHandle, &desc, 0, nil)`:
       - `kSecEOK`:
         - Find `SECBUFFER_DATA`: if `cbBuffer > 0`, append decrypted bytes to plaintext `buffer`.
         - Find `SECBUFFER_EXTRA`: if `cbBuffer > 0`, retain ONLY trailing `cbBuffer` bytes in `encryptedReadBuffer`; else `encryptedReadBuffer.removeAll(keepingCapacity: true)`.
         - If plaintext bytes were appended, return! (Otherwise loop — handles zero-length TLS records cleanly without spinning or returning fake EOF.)
       - `kSecEIncompleteMessage`: set `needMoreData = true` and loop to `rawRecv`.
       - `kSecIContextExpired`: peer sent TLS `close_notify` → close cleanly and throw `MailError("\(host) closed the connection.", noAnswer: true)`.
       - `kSecIRenegotiate`: **REQUIRED for TLS 1.3 on Windows 11 SChannel** (SChannel signals `NewSessionTicket` and `KeyUpdate` via `SEC_I_RENEGOTIATE`!). Retain any `SECBUFFER_EXTRA` bytes in `encryptedReadBuffer`, re-run the `InitializeSecurityContextW` continuation loop on the existing `ctxtHandle`, re-verify `SECPKG_ATTR_CONNECTION_INFO` + `TrustPolicy` + `SECPKG_ATTR_STREAM_SIZES`, and continue the decrypt loop!
       - Any other status: close and throw mapped `MailError`.

### 3.9 Graceful TLS Shutdown (`close()`) & Error Mapping
- **Shutdown:** Guard with `stateLock` so cleanup runs strictly once:
  1. Set `_closed = true`; `SetEvent(cancelEvent)` to wake any blocked wait immediately.
  2. Best-effort `ApplyControlToken(&ctxtHandle, &shutdownDesc)` (`SCHANNEL_SHUTDOWN_TOKEN`) + `InitializeSecurityContextW` to emit `close_notify` when handshake completed and socket is writable (non-blocking, never throws).
  3. Free handles strictly once: `DeleteSecurityContext(&ctxtHandle)`, `FreeCredentialsHandle(&credHandle)`, `closesocket(sock)`, `WSACloseEvent(socketEvent)`, `CloseHandle(cancelEvent)`.
- **Error Mapping (Parity with `SecureConnection.swift:312–340`):**
  - Trust checker failure always wins: `"Couldn't connect securely to \(host): \(reason)."`
  - `WSAHOST_NOT_FOUND` (11001) / `WSANO_DATA` (11004) → `"Couldn't find the mail server \(host). Check its name."`
  - `WSAECONNREFUSED` (10061) / `WSAENETUNREACH` (10051) / `WSAEHOSTUNREACH` (10065) → `"Couldn't connect to \(host) on port \(port). Check the server and port."`
  - `WSAETIMEDOUT` (10060) / deadline expiry → `"\(host) didn't answer in time."` (`noAnswer: true`)
  - `WSAECONNRESET` (10054) / `WSAECONNABORTED` (10053) / `WSAENETRESET` (10052) → `"Lost the connection to \(host). Check the internet connection."` (`noAnswer: true`)
  - Any SChannel handshake error (`SEC_E_ALGORITHM_MISMATCH`, `SEC_E_INVALID_TOKEN`, `SEC_E_UNSUPPORTED_FUNCTION`, `SEC_E_ILLEGAL_MESSAGE`, etc.) → `"Couldn't connect securely to \(host). It may not support TLS on port \(port)."`

### 3.10 Windows `TrustPolicy` Test Hook & IMAP Test Harness (`Phase 5`)
- **Platform-neutral `TrustPolicy`:** Keep `TrustPolicy` internal (`struct TrustPolicy: Sendable`) with `#if os(Windows)` closure `(PCCERT_CONTEXT, String) -> String?` vs macOS `(SecTrust, String) -> String?`. All production callers pass `.system` unchanged!
- **In-memory test trust anchor (`TestTLS.swift` on Windows):** `TrustPolicy.onlyTesting(derCertificate: Data)` creates a process-private memory store (`CertOpenStore(CERT_STORE_PROV_MEMORY_PTR, 0, 0, 0, nil)`), adds the throwaway DER cert via `CertAddEncodedCertificateToStore`, builds a custom `HCERTCHAINENGINE` with `CERT_CHAIN_ENGINE_CONFIG.hExclusiveRoot = memStore` (`CertCreateCertificateChainEngine`), and runs `CertGetCertificateChain` + `CertVerifyCertificateChainPolicy(CERT_CHAIN_POLICY_SSL_PTR)` with `pwszServerName = host` and `fdwChecks = 0` — exact equivalent of `SecTrustSetAnchorCertificatesOnly(trust, true)`!
- **Test server (`FakeServer.swift` & `TLSVersionTests.swift`):** Currently depend on Apple `Network.framework` (`NWListener`/`NWConnection`/`NWProtocolTLS`) and `/usr/bin/openssl`. For Phase 5 Windows CI, port `FakeServer` under `#if os(Windows)` to WinSock2 listening sockets + server-side SChannel (`AcceptSecurityContext` with an ephemeral self-signed key generated via `BCrypt`/`NCrypt` + `CertCreateSelfSignCertificate` or bundled test `openssl.exe`) so every test in `SecurityTests.swift`, `HardeningTests.swift`, and `TLSVersionTests.swift` executes natively on Windows!

---

## 4. MIME Type Lookup Replacement (`WoozyMailIMAP/OutgoingMessage.swift`)

**Touchpoints:**
- `Sources/WoozyMailIMAP/OutgoingMessage.swift:3`: `import UniformTypeIdentifiers` (Apple-only!)
- `Sources/WoozyMailIMAP/OutgoingMessage.swift:15`: `let type = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"`

### Exact Replacement Design
1. Guard line 3:
   ```swift
   #if canImport(UniformTypeIdentifiers)
   import UniformTypeIdentifiers
   #elseif os(Windows)
   import WinSDK
   #endif
   ```
2. Replace line 15 with `let type = Self.mimeType(forExtension: url.pathExtension)` where:
   - **`#if canImport(UniformTypeIdentifiers)` (macOS):** unchanged `UTType(filenameExtension: ext)?.preferredMIMEType ?? "application/octet-stream"`.
   - **`#else` (Windows):** Two-tier lookup, sanitized through existing `OutgoingMessage.safeMIME(_:)` (`L141–143`):
     - **Tier 1 — Curated Static Table (deterministic, zero registry latency, immune to broken user file associations):**
       - Normalize `let key = ext.trimmingCharacters(in: CharacterSet(charactersIn: ". ")).lowercased()`. Return `"application/octet-stream"` if empty.
       - Map common email attachment extensions:
         - **Documents & Text:** `pdf` → `application/pdf`, `txt` → `text/plain`, `csv` → `text/csv`, `tsv` → `text/tab-separated-values`, `rtf` → `application/rtf`, `md`/`markdown` → `text/markdown`, `html`/`htm` → `text/html`, `xml` → `application/xml`, `json` → `application/json`, `yaml`/`yml` → `application/yaml`, `ics` → `text/calendar`, `vcf` → `text/vcard`, `eml` → `message/rfc822`
         - **Office & OpenDocument:** `doc` → `application/msword`, `docx` → `application/vnd.openxmlformats-officedocument.wordprocessingml.document`, `xls` → `application/vnd.ms-excel`, `xlsx` → `application/vnd.openxmlformats-officedocument.spreadsheetml.sheet`, `ppt` → `application/vnd.ms-powerpoint`, `pptx` → `application/vnd.openxmlformats-officedocument.presentationml.presentation`, `odt` → `application/vnd.oasis.opendocument.text`, `ods` → `application/vnd.oasis.opendocument.spreadsheet`, `odp` → `application/vnd.oasis.opendocument.presentation`, `pages` → `application/vnd.apple.pages`, `numbers` → `application/vnd.apple.numbers`, `key` → `application/vnd.apple.keynote`
         - **Images:** `png` → `image/png`, `jpg`/`jpeg` → `image/jpeg`, `gif` → `image/gif`, `webp` → `image/webp`, `svg` → `image/svg+xml`, `bmp` → `image/bmp`, `ico` → `image/vnd.microsoft.icon`, `tif`/`tiff` → `image/tiff`, `heic` → `image/heic`, `heif` → `image/heif`, `avif` → `image/avif`
         - **Audio & Video:** `mp3` → `audio/mpeg`, `wav` → `audio/wav`, `m4a` → `audio/mp4`, `aac` → `audio/aac`, `ogg` → `audio/ogg`, `flac` → `audio/flac`, `opus` → `audio/opus`, `mp4` → `video/mp4`, `mov` → `video/quicktime`, `m4v` → `video/x-m4v`, `webm` → `video/webm`, `mkv` → `video/x-matroska`, `avi` → `video/x-msvideo`
         - **Archives & Binaries:** `zip` → `application/zip`, `gz` → `application/gzip`, `tgz` → `application/gzip`, `tar` → `application/x-tar`, `7z` → `application/x-7z-compressed`, `rar` → `application/vnd.rar`, `bz2` → `application/x-bzip2`, `xz` → `application/x-xz`, `epub` → `application/epub+zip`
         - **Code & Fonts:** `css` → `text/css`, `js`/`mjs` → `text/javascript`, `ts` → `text/typescript`, `swift` → `text/x-swift`, `py` → `text/x-python`, `sql` → `application/sql`, `wasm` → `application/wasm`, `woff` → `font/woff`, `woff2` → `font/woff2`, `ttf` → `font/ttf`, `otf` → `font/otf`
     - **Tier 2 — Windows Registry Fallback (`Advapi32` `RegGetValueW`):**
       - Only if `key` is strictly alphanumeric (`^[a-z0-9]{1,16}$`, preventing registry path injection with `\` or `..`):
       - Query `HKEY_CLASSES_ROOT\.\(key)` value `"Content Type"` via `RegGetValueW(HKEY_CLASSES_ROOT, wideSubkey, wideValueName, DWORD(RRF_RT_REG_SZ), nil, &buffer, &byteCount)` (bounded buffer, e.g., 256 UTF-16 chars).
       - Decode UTF-16 result and pass through `OutgoingMessage.safeMIME(_:)` (which enforces `^[A-Za-z0-9.+\-]+/[A-Za-z0-9.+\-]+$` and strips any header-injection characters), falling back to `"application/octet-stream"`.
     - **Security:** Never reads file bytes for magic sniffing, never invokes COM/Shell handlers, and guarantees RFC 2045 safe `Content-Type` output.

---

## 5. `gog.exe` Discovery & Path Handling + `woozyctl` / SQLite Fallback

### 5.1 `gog.exe` Discovery Across `WoozyMailGmail` & `WoozyMailCalendar`

#### Call-Site Inventory
| File & Line | Current Code | Windows Issue & Required Fix |
|---|---|---|
| `Sources/WoozyMailGmail/GmailAccounts.swift:16` | `let gog = Tool.find("gog") ?? "/opt/homebrew/bin/gog"` | Hardcoded macOS Homebrew path! **Important test constraint:** `ProviderTests.discoverKeepsGmailAccountsAndLabelsThem` (`ProviderTests.swift:206–214`) injects a `FakeRunner` without installing `gog`, so `GmailAccounts.list` must still call `runner.run(...)` with a fallback executable name rather than short-circuiting on `nil`. Fix: `let gog = Tool.find("gog") ?? Self.defaultGogPath` where `defaultGogPath` is `"gog.exe"` on `#if os(Windows)` and `"/opt/homebrew/bin/gog"` on macOS. |
| `Sources/WoozyMailGmail/GmailGogProvider.swift:19` | `gogPath: Tool.find("gog") ?? "/opt/homebrew/bin/gog"` | Same: use `#if os(Windows)` fallback `"gog.exe"` (or `GmailAccounts.defaultGogPath`). |
| `Sources/WoozyMailGmail/GmailSignIn.swift:51` | `gogPath: String? = Tool.find("gog")` | Already optional (`nil` → `.gogMissing`). Works automatically once `Tool.find` supports Windows. |
| `Sources/WoozyMailCalendar/AccountsCalendarSource.swift:25` | `let gogPath = Tool.find("gog")` | Already optional. Works automatically once `Tool.find` supports Windows. |
| `Sources/WoozyMailCalendar/GogCalendarBridge.swift:14` | `gogPath: String? = Tool.find("gog")` | Already optional (`nil` → clear `MailError` at L89). |
| `Sources/WoozyMailCalendar/GogCalendarSource.swift:18, 23` | `gogPath: String? = Tool.find("gog")` | Already optional (`nil` → clear `MailError` at L601). |

#### Windows `Tool.find(_:extra:)` Resolution Contract (Coordinate with `WoozyMailCore/Shell.swift:521–527`)
1. **Optional env override:** Check `WOOZY_<UPPERCASE_NAME>_PATH` (e.g., `WOOZY_GOG_PATH`) if non-empty and pointing to an existing `.exe` file.
2. **`extra` paths** passed by caller.
3. **App bundle directory:** Directory containing `WoozyMail.exe` (`Bundle.main.executableURL?.deletingLastPathComponent()` or Win32 `GetModuleFileNameW`) → `<appDir>\gog.exe` (supports future side-by-side bundling).
4. **System `PATH` scan (Windows-safe):**
   - Look up `PATH` **case-insensitively** in `ProcessInfo.processInfo.environment` (Windows routinely exposes `"Path"` rather than `"PATH"`!).
   - Split on `";"` (NOT `":"`), trim whitespace and surrounding `"` characters from each directory entry.
   - Probe `<dir>\<name>.exe` (or `<dir>\<name>` if `name` already ends in `.exe`).
   - **SECURITY RULE (`CONTRACT.md`):** **NEVER** resolve `.bat`, `.cmd`, `.ps1`, or `.vbs` files! Launching `.bat`/`.cmd` implicitly invokes `cmd.exe`, enabling shell metacharacter (`&`, `|`, `%VAR%`) and newline command injection from untrusted email/calendar/task arguments (note `GogCalendarBridge.swift:62`, `GogCalendarSource.swift:373`, and `WoozyTodoBridge.swift:110` pass multiline text in `--description=`). Only real PE binaries (`.exe`) may be returned!
   - **Exclude Windows Store reparse stubs:** Skip any hit inside `\\Microsoft\\WindowsApps\\` (0-byte `IO_REPARSE_TAG_APPEXECLINK` aliases that pass `fileExists` and pop up Microsoft Store).
5. **Well-known Windows install directories** (in case GUI app launched with stale user `PATH`):
   - `%LOCALAPPDATA%\Programs\gog\gog.exe`
   - `%LOCALAPPDATA%\Microsoft\WinGet\Links\gog.exe` (WinGet)
   - `%USERPROFILE%\scoop\shims\gog.exe` (Scoop)
   - `%USERPROFILE%\go\bin\gog.exe` (`go install`)
   - `%ProgramData%\chocolatey\bin\gog.exe` (Chocolatey)
   - `%ProgramFiles%\gog\gog.exe`
   - `%USERPROFILE%\.local\bin\gog.exe`

#### Windows File Path, Attachment & Error Handling in `WoozyMailGmail`
- **`URL.path` leading-slash / separator hazard (`GmailGogProvider.swift:300, 330`):**
  - `--out=\(temp.path)` (L300) and `--attach=\($0.path)` (L330): on Windows `Foundation`, `URL.path` can produce forward slashes or a leading `/` before drive letters (`"/C:/Users/..."`) depending on URL construction, which Go's `os.Create`/`os.Open` in `gog.exe` rejects.
  - **Fix:** Introduce a `URL.nativeFilePath` helper in `WoozyMailCore` using `withUnsafeFileSystemRepresentation { String(cString: $0!) }` (normalized to native Windows path without leading `/` before `X:\`) and use it at `GmailGogProvider.swift:300, 330` and all file paths passed to external executables or Win32 APIs.
- **Attachment quarantine & atomic publish (`GmailGogProvider.swift:288–322`, `IMAPProvider.swift:411–454`):**
  - Both targets call `Quarantine.mark(...)` (`WoozyMailCore/Quarantine.swift`), which on Windows must write the NTFS Alternate Data Stream `"\(nativePath):Zone.Identifier"` containing `[ZoneTransfer]\r\nZoneId=3\r\n` (Mark-of-the-Web Internet Zone, checked by Windows SmartScreen & Explorer; copied automatically by `FileManager.copyItem` / `CopyFileW` on NTFS, preserving `HardeningTests.swift:200–204` & `MailByHandTests.swift:59, 128`).
  - **Hardening fix in `IMAPProvider.swift:446–448`:** Currently writes directly to `file` and calls `Quarantine.mark(file)` *afterward*. Change to match `GmailGogProvider.swift:297–320` (write to `.part` temp → `Quarantine.mark(temp)` → move to `file`) so no un-quarantined file ever exists at `file`, eliminating any SmartScreen/Defender race.
  - `GmailGogProvider.swift:307–319`: `FileManager.default.linkItem` works on NTFS same-volume and already falls back cleanly to `moveItem` on non-NTFS volumes.
- **Windows Go network error matching (`GmailGogProvider.swift:453`):**
  - Add `"wsarecv"`, `"wsasend"`, `"connectex"`, `"dial tcp"` alongside `"no such host"`, `"network is unreachable"`, `"timeout"`, `"connection"` so Windows Go socket errors surface `"Could not reach Gmail. Check the internet connection."` cleanly.
- **Platform copy (`GmailSignIn.swift:20, 129`):**
  - L20: `"gog isn't installed on this Mac, so Gmail can't be added yet."` → `"on this computer"` (or `#if os(Windows)` `"on this PC"`).
  - L129: `"which it can only ask for in Terminal"` → `#if os(Windows)` `"in PowerShell or Command Prompt"`.

---

### 5.2 `woozyctl` Discovery & SQLite Fallback (`WoozyMailTodo`)

#### Primary Windows Architecture: `DatabaseProjects` (Direct SQLite via `WoozyTodoCore`)
On Windows, Ethan's macOS Python `woozy-todo` engine (`~/Developer/woozy-todo/engine/woozyctl`) is not installed by default.
- **`DatabaseProjects`** (`Sources/WoozyMailTodo/DatabaseProjects.swift`) already implements **all three protocols** (`ProjectSource`, `TaskListSource`, `TodoBridge`) directly against `WoozyTodoCore.ProjectStore` / `TodoDatabase` (SQLite WAL, 3000 ms busy timeout, transactional `task_logs`, 50-entry Undo ledger, recurrence, fingerprint caching, one-time `tasks.json` migration, and debounced `tasks-export.json`).
- **`TasksBackend`** (`Sources/WoozyMail/AppEnvironment.swift:66–103`) automatically checks `FileManager.default.fileExists(atPath: WoozyTodoBridge.defaultWoozyctl(...))` and selects `DatabaseProjects` whenever `woozyctl` is absent!
- **App wiring gap to flag for App/UI phase:** `Sources/WoozyMail/CommandModes.swift:48, 68` hardcodes `WoozyTodoBridge()` instead of `TasksBackend.todoBridge()` — update during App/UI port so CLI diagnostic modes also fall back to `DatabaseProjects` on Windows.
- **SQLite linkage gap (coordinate with Core/Service phase):** `DatabaseProjects` calls `WoozyTodoCore`, which currently uses `import SQLite3` and `.linkedLibrary("sqlite3")` (`Package.swift:36`). Windows ships no system `sqlite3.lib`; Core/Service must provide a vendored C SQLite amalgamation target (`CSQLite3`) or bundled static `sqlite3.lib`, and pass `url.nativeFilePath` (UTF-8 without leading `/`) into `sqlite3_open_v2` (`WoozyTodoCore/DatabaseCreation.swift:22` & `SQLite.swift`).
- **`DatabaseProjects.swift:342–345` (`shortPath(_:)`):** Currently checks `file.path.hasPrefix(home + "/")`, which mismatches Windows backslash/case paths (`C:\Users\ethan` vs `C:/Users/ethan`). Normalize separators (or compare standardized `URL.pathComponents` case-insensitively on `#if os(Windows)`) before shortening.

#### Optional Windows `woozyctl` Path (`WoozyTodoBridge`, when `WOOZY_TODO_ENGINE` Is Set)
| File & Line | Current Code | Windows Issue & Required Fix |
|---|---|---|
| **`WoozyTodoBridge.swift:21`** | `python: String = "/usr/bin/python3"` | Hardcoded Unix path! Replace default with `Self.defaultPython()`: on macOS return `"/usr/bin/python3"` (preserves `WoozyTodoBridgeTests.swift:41`!); on `#if os(Windows)` resolve real `python.exe` / `python3.exe` via `Tool.find` + `%LOCALAPPDATA%\Programs\Python\Python3*\python.exe` + `C:\Python3*\python.exe`, **strictly skipping `%LOCALAPPDATA%\Microsoft\WindowsApps\` Store stubs**! |
| `WoozyTodoBridge.swift:32–37` | `expandingTildeInPath` + `NSHomeDirectory() + "/Developer/woozy-todo/engine/woozyctl"` | On Windows, `NSString.expandingTildeInPath` may not expand `~` reliably and string-concatenating `"/"` produces mixed separators. Write a cross-platform `expandTilde(_:home:)` helper using `FileManager.default.homeDirectoryForCurrentUser` (`%USERPROFILE%`) and `URL(fileURLWithPath:).appendingPathComponent(...)`. When `WOOZY_TODO_ENGINE` is set on Windows, probe `woozyctl` then `woozyctl.py`. |
| `WoozyTodoBridge.swift:41` | `isExecutableFile(atPath: python)` | Valid for `.exe` once `WindowsApps` stubs are excluded; also guard `!python.isEmpty`. |
| `WoozyTodoBridge.swift:174` | `attrs[.systemFileNumber]` (`StateFileCache`) | Often `nil` (defaults to `0`) on Windows `Foundation`. Size + NTFS 100 ns `mtime` still invalidate reliably; optionally query `GetFileInformationByHandle` (`nFileIndexHigh`/`nFileIndexLow`) if true file-ID parity is desired. |
| `WoozyTodoList.swift:9–10` | `expandingTildeInPath` / `NSHomeDirectory() + "/.woozy-todo"` | Use `FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".woozy-todo")` + `expandTilde` helper. |

---

## 6. Additional Cross-Target Windows Compilation & Security Blockers Discovered

These blockers were discovered by auditing all 45 files beyond the 5 headline areas — **each one will fail compilation or break security invariants on Windows if unaddressed**:

### 6.1 CoreFoundation IANA Charset Conversion (Compile Failure — 2 Files)
- `Sources/WoozyMailIMAP/MIME.swift:147–149`: `CFStringConvertIANACharSetNameToEncoding`, `kCFStringEncodingInvalidId`, `CFStringConvertEncodingToNSStringEncoding`
- `Sources/WoozyMailEvents/EventPageReader.swift:118–122`: identical 3 CoreFoundation calls!
- **Fix:** Guard `#if canImport(CoreFoundation) && !os(Windows)` for the existing CoreFoundation fallback; on `#if os(Windows)` map common IANA charset names to Windows code pages (`windows-1250`..`1258` → `1250`..`1258`, `iso-8859-1`..`9`/`15` → `28591`..`28599`/`28605`, `koi8-r` → `20866`, `koi8-u` → `21866`, `shift_jis`/`cp932` → `932`, `gb2312`/`gbk` → `936`, `gb18030` → `54936`, `euc-kr` → `51949`, `big5` → `950`, `iso-2022-jp` → `50220`, `euc-jp` → `51932`, `macintosh` → `10000`, `utf-16le`/`utf-16be` via `String.Encoding`) and decode with `WinSDK.MultiByteToWideChar(codePage, 0, ...)`, keeping the existing UTF-8 → Windows-1252/Latin-1 fallbacks!

### 6.2 CoreFoundation `CFGetTypeID`/`CFBooleanGetTypeID` & `NSNumber` JSON Casts (Compile Failure + Runtime Bug — 5 Files)
- **`Sources/WoozyMailTodo/WoozyProjects.swift:161`** (Compile failure on Windows):
  ```swift
  if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() { return number.intValue }
  ```
  On Windows `swift-foundation`, `JSONSerialization` returns native Swift `Bool`, `Int`, `Double` (not ObjC `__NSCFBoolean`), and `CFGetTypeID`/`CFBooleanGetTypeID` do not exist.
  **Fix:**
  ```swift
  static func int(_ value: Any?) -> Int? {
      #if canImport(CoreFoundation) && !os(Windows)
      if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() { return number.intValue }
      #else
      if value is Bool { return nil }
      if let i = value as? Int { return i }
      if let d = value as? Double, d.isFinite { return Int(d) }
      if let number = value as? NSNumber { return number.intValue }
      #endif
      return (value as? String).flatMap { Int($0) }
  }
  ```
- **Related `NSNumber` JSON casts to audit/harden for Swift-on-Windows `JSONSerialization`:**
  - `Sources/WoozyMailOutlook/OutlookAccounts.swift:63` (`colorIndex`)
  - `Sources/WoozyMailCalendar/GogCalendarSource.swift:464` (`alertMinutes`)
  - `Sources/WoozyMailTodo/WoozyTodoBridge.swift:47` (`row["id"]`)
  - `Sources/WoozyMailTodo/WoozyProjects.swift:191` (`is_idea` → check `row["is_idea"] as? Bool ?? (int(row["is_idea"]).map { $0 != 0 }) ?? false`)
  - `Sources/WoozyMailTodo/WoozyTodoList.swift:31, 36, 38, 61` (`id`, `minutes_late`, `estimated_minutes`)

### 6.3 POSIX Networking in `WoozyMailEvents` (Compile Failure + Runtime Failure — 2 Files)
- **`Sources/WoozyMailEvents/AddressPolicy.swift`:**
  - L15–24: `in_addr`, `in6_addr`, `inet_pton`, `AF_INET`, `AF_INET6` → add `#if os(Windows)` `import WinSDK` (`IN_ADDR`, `IN6_ADDR`, `inet_pton` in `Ws2_32.lib`).
  - **L130–131: `inet_aton(host, &v4)` DOES NOT EXIST ON WINDOWS!** And `AddressPolicyTests.swift:46–48` explicitly tests decimal (`2130706433`, `3232235777`), hex (`0x7f000001`, `0x7F.0.0.1`), octal (`0177.0.0.1`), and shortened (`127.1`, `10.1`) IPv4 literals!
  - **Fix:** Replace `inet_aton` on Windows (or on all platforms for determinism) with a 25-line pure-Swift BSD `inet_aton` validator: split `host` on `"."` (1–4 non-empty parts), parse each part as hex (`0x`/`0X`), octal (`0`-prefixed), or decimal into `UInt64`, check range (`<= 0xFFFFFFFF` for 1-part; `<= 0xFF` for leading octets and `<= 0xFFFFFF`/`0xFFFF`/`0xFF` for the trailing part of 2/3/4-part addresses). Also catches `255.255.255.255` cleanly without `inet_addr`'s `INADDR_NONE` bug.
  - L110 (`URLComponents.encodedHost`) & `EventPageReader.swift:85` (`target.host(percentEncoded: true)`): verify both compile in Swift 6.2 Windows `Foundation`; both are part of `FoundationEssentials`, and `AddressPolicy.checked` already enforces ASCII-only lowercase hosts.
- **`Sources/WoozyMailEvents/PageFetching.swift:62–101` (`SystemResolver`):**
  - `getaddrinfo`, `freeaddrinfo`, `addrinfo` (`ADDRINFOA`), `sockaddr_in`, `sockaddr_in6`, `AF_UNSPEC`, `AF_INET`, `AF_INET6`, `SOCK_STREAM` require `import WinSDK` AND **`WSAStartup(0x0202, &wsaData)`** before calling `getaddrinfo` (otherwise `getaddrinfo` fails with `WSANOTINITIALISED` = `10093` on Windows!).

### 6.4 Private Atomic File Writes (`0o600` & `replaceItemAt`) (Compile Failure + Privacy Parity — 2 Files)
- **`Sources/WoozyMailIMAP/IMAPAccounts.swift:120–143` (`writePrivately(_:to:)`):**
  - Calls POSIX `open(temp.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)` (compile failure on Windows), `FileHandle(fileDescriptor:closeOnDealloc:)`, `setAttributes([.posixPermissions: 0o600], ...)` (ignored/fails on Windows), and `FileManager.replaceItemAt(..., options: [.usingNewMetadataOnly])` (unsupported/different semantics on Windows).
- **`Sources/WoozyMailCalendar/CalendarModels.swift:241–264` (`CalendarCacheFile.save(_:)`):**
  - Uses `createFile(..., attributes: [.posixPermissions: 0o600])`, `setAttributes([.posixPermissions: 0o600], ...)`, and `replaceItemAt` (plus `"Couldn't save the calendar to this Mac."` at L251).
- **Exact Windows Replacement (Shareable Private Atomic Write Helper):**
  1. Build an owner-only protected DACL via `ConvertStringSecurityDescriptorToSecurityDescriptorW("D:P(A;;FA;;;OW)(A;;FA;;;SY)"` — or query current process token user SID via `OpenProcessToken` + `GetTokenInformation(TokenUser)` and build `"D:P(A;;FA;;;\(userSidString))"` — `D:P` disables inherited permissions so no other local user on a shared PC can read `accounts.json` or `calendar.json`, matching POSIX `0o600`!).
  2. Create temp file next to target with `CreateFileW(tempNativePathW, GENERIC_WRITE, 0 /* exclusive */, &secAttrs, CREATE_NEW, FILE_ATTRIBUTE_NORMAL, nil)`.
  3. Write all bytes via `WriteFile`, flush via `FlushFileBuffers`, close via `CloseHandle`. On any error, `DeleteFileW(tempNativePathW)` and throw.
  4. Atomically swap into place via `MoveFileExW(tempNativePathW, destNativePathW, DWORD(MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH))`.
  5. Update test assertions in `Tests/WoozyMailIMAPTests/HardeningTests.swift:327, 331`, `UnitTests.swift:223`, and `Tests/WoozyMailCalendarTests/GogCalendarSourceTests.swift:406, 413` with `#if os(Windows)` DACL checks (verifying via `GetNamedSecurityInfoW` that DACL has `SE_DACL_PROTECTED` and contains no `Everyone` / `BUILTIN\Users` ACEs).

### 6.5 JSON5 Parsing Availability (`WoozyMailEvents/StructuredEvent.swift:33, 47`)
- `StructuredEvent.swift:33, 47` uses `JSONSerialization.ReadingOptions.json5Allowed` and `Tests/WoozyMailEventsTests/StructuredEventTests.swift:76` tests `"{ /* comment */ '@type': 'Event', 'name': 'Five', }"`.
- **Action:** Verify in Phase 2 Windows build whether Swift 6.2 `Foundation` on Windows exposes `JSONSerialization.ReadingOptions.json5Allowed`. If absent, guard with `#if !os(Windows)` and add a lightweight single-pass JSON5 normalizer (strip `/* ... */` & `// ...` outside strings, convert single-quoted strings to double-quoted with proper escaping, strip trailing commas before `}`/`]`) before passing to `JSONSerialization`.

### 6.6 Minor Cross-Platform Items
- **`NSHomeDirectory()`:** Used in `OutlookAccounts.swift:33`, `WoozyTodoBridge.swift:36`, `WoozyTodoList.swift:9`, `DatabaseProjects.swift:343`. Verify `FileManager.default.homeDirectoryForCurrentUser` / `NSHomeDirectory()` returns `%USERPROFILE%` on Windows (and avoid raw `+ "/..."` string concatenation in favor of `URL.appendingPathComponent`).
- **`pow(...)` Math Function:** Used in `GmailSyncState.swift:144`, `OutlookGraphProvider.swift:496`, `IMAPSession.swift:221`. Verify `Foundation` re-exports `ucrt.pow` on Windows; if not, `#if os(Windows) import ucrt #endif` or use integer bit shifts (`Double(1 << min(n, 30))`).
- **Platform-specific user-facing strings ("this Mac", "Keychain", "Terminal"):**
  - `GmailSignIn.swift:20, 129`, `OutlookAuth.swift:80`, `TokenStore.swift:62`, `PasswordStore.swift:60`, `IMAPSession.swift:202`, `IMAPProvider.swift:643`, `SecureConnection.swift:16`, `CalendarModels.swift:251`. Use platform-appropriate wording under `#if os(Windows)` while keeping `"isn't trusted"` in `SecureConnection.swift` so existing tests pass unchanged.

---

## 7. Security Invariant Parity & Verification Checklist (Phases 2–5)

Every rule from `SECURITY.md` and `CONTRACT.md` maps directly to a Windows implementation and verification gate:

| Invariant (`SECURITY.md` / `CONTRACT.md`) | Windows Implementation | Phase 5 Verification Gate |
|---|---|---|
| Secrets only in OS credential vault; never in JSON, cache, logs, or errors | Windows Credential Manager (`CredReadW`/`CredWriteW`/`CredDeleteW`/`CredFree`), `CRED_PERSIST_LOCAL_MACHINE`, zero-file chunking for > 2560 B Outlook tokens, volatile buffer wipe, redacted `FormatMessageW` | Unit tests for round-trip (< 2560 B & > 2560 B e.g. 4096 B refresh token), overwrite shrink cleanup, idempotent delete, and sentinel-leak checks across errors/logs/`accounts.json` |
| IMAP/SMTP TLS 1.2+ only; system root trust + SNI hostname check; no "accept anyway" | WinSock2 + SChannel (`SCH_CREDENTIALS` disabling SSL2/3/TLS1.0/1.1 + post-handshake `SECPKG_ATTR_CONNECTION_INFO` check) + `CertGetCertificateChain` (`szOID_PKIX_KP_SERVER_AUTH`) + `CertVerifyCertificateChainPolicy(CERT_CHAIN_POLICY_SSL)` with `AUTHTYPE_SERVER`, `fdwChecks = 0`, `pwszServerName = host` | Ported `TLSVersionTests` (TLS 1.1 refused), `SecurityTests` (production `.system` refuses test cert on IMAP/SMTP & STARTTLS), `HardeningTests` (trusted cert for wrong host refused) |
| Strict STARTTLS upgrade refusal on injected bytes | `available == 0` check + `recv(MSG_PEEK)` check + SChannel handshake rejection before any command/credential is sent | Ported `plainTextSlippedInAfterTheSTARTTLSYesIsRefused` and `plainTextInItsOwnPacketAfterTheSTARTTLSYesIsRefused` |
| Bounded reading & overall exchange deadlines | Preserved `OverlongLine` / `plainLimits` / `secureLimits` + `WSAWaitForMultipleEvents` exact millisecond timeout + 256 KiB handshake buffer cap + 128 KiB TLS record cap | Ported `HardeningTests` (`aFloodBeforeTLSIsCutOff`, `aHugeLiteralInTheGreetingIsNeverRead`, `aServerDribblingBytesCannotHoldTheConnectionForEver`, `anEndlessSMTPReplyIsCutOff`) |
| External tools (`gog.exe`, `python.exe`) via argument arrays only, never shell | `ProcessRunner` via `CreateProcessW` (no `cmd.exe`), `Tool.find` restricts strictly to `.exe` (rejects `.bat`/`.cmd`/`.ps1` and `WindowsApps` aliases), `--flag=value` + `--` preserved | Windows test confirming `.bat`/`.cmd` in `PATH` is ignored and multiline `--description=` arguments arrive intact without shell execution |
| Attachments quarantined on disk before opening | `Quarantine.mark` writes NTFS `:Zone.Identifier` (`ZoneId=3`) BEFORE publish in both `GmailGogProvider` and `IMAPProvider` | `Quarantine.isMarked(url)` true for Gmail & IMAP attachments AND preserved after `FileManager.default.copyItem` |
| Event page reader SSRF / no-redirect / no-auth / TLS 1.2+ | Pure-Swift BSD `inet_aton` + `WSAStartup`/`getaddrinfo` public-IP check + `FoundationNetworking` (or WinHTTP fallback) with `urlCredentialStorage = nil`, `.cancelAuthenticationChallenge`, `willPerformHTTPRedirection` blocked | Full `AddressPolicyTests`, `EventPageReaderTests`, plus live Windows test verifying 401 `WWW-Authenticate: NTLM/Negotiate` sends zero credentials |
| Private `accounts.json` & `calendar.json` permissions | Owner-only protected DACL (`CreateFileW` + `MoveFileExW`) | Windows DACL unit tests verifying `SE_DACL_PROTECTED` and no `Users`/`Everyone` read access |
| No auto-send, no delete, zero-tool AI, explicit-action writes | Unchanged across all 6 provider targets; `DatabaseProjects` preserves transactional `task_logs` + Undo on Windows SQLite | Full test suites for all 6 provider targets passing on both macOS and Windows |
