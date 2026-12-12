<!-- Permanent contributor and AI-agent rules for keeping Woozy Mail macOS and Windows in 100% parity without breaking safety, security, or cross-platform builds. -->
# Woozy Mail — Agent & Contributor Guide

Woozy Mail ships **macOS** (native SwiftUI `WoozyMail` + `WoozyTodo`) and **Windows** (Electron + React desktop shell `windows/` talking over NDJSON JSON-RPC 2.0 to the compiled Swift daemon `WoozyMailBridge.exe`) from **one repository**.

Before editing code, read:
1. [`CONTRACT.md`](CONTRACT.md) — non-negotiable product & safety rules
2. [`SECURITY.md`](SECURITY.md) — credential storage, TLS, quarantine, and zero-secret rules
3. [`parity/manifest.json`](parity/manifest.json) — authoritative Mac → Windows file map, shared targets, 20 themes, and safety invariants
4. [`docs/windows/MAC-TO-WINDOWS-SYNC.md`](docs/windows/MAC-TO-WINDOWS-SYNC.md) — permanent sync architecture, parity gates, and release workflow

---

## 1. Hard Safety, Security & Parity Rules (Zero Exceptions)

- **HARD RULE — Mandatory Mac-to-Windows Equivalent (Zero Exceptions).** Every change, feature, screen, setting, shortcut, theme, or behavior added or modified in the macOS app (`Sources/WoozyMail/**` or `Sources/WoozyTodo/**`) **MUST ship with its Windows equivalent in `windows/` in the same commit/PR** (and any new macOS UI file MUST be registered in `parity/manifest.json` with its Windows counterpart). **Never defer Windows parity to a follow-up.** Only files explicitly marked `"kind": "macos-only"` in `parity/manifest.json` (e.g. Sparkle/AppKit internals) are exempt. Enforced automatically by `node Scripts/check-parity.mjs --strict-drift`, `.githooks/pre-commit`, `.githooks/pre-push`, CI (`mac-windows-parity.yml`), and the `main` branch ruleset.
- **Never delete or trash mail.** `mail.delete` and `mail.trash` MUST stay explicitly refused with JSON-RPC error `-32022` (`SAFETY_VIOLATION`) in both `Sources/WoozyMailBridge/BridgeServer.swift` and `windows/src/bridge/client.ts`. Archive only removes the inbox label / moves to Archive.
- **Explicit user action only.** No timer, background sync, or AI output may send, archive, mark read, create/complete a task, or create/edit/delete a calendar event. The sole timed external action is a user-created Scheduled Send, which persists `.sending` before calling the provider.
- **Argument arrays only — zero shell strings.** Always spawn external tools (`gog`, `claude`, `codex`, `gemini`, `woozyctl`, `reg.exe`, `WoozyMailBridge`) with explicit argv arrays (`ProcessRunner` using Win32 `CreateProcessW` + `CREATE_NO_WINDOW` on Windows, `execFile` / `spawn` with `shell: false` in Node/Electron). Never invoke `cmd.exe /c` or `/bin/sh -c` with interpolated strings.
- **No plaintext secrets.** IMAP passwords, OAuth refresh tokens, and AI API keys live ONLY in the macOS Keychain or Windows Credential Manager / DPAPI — never in `accounts.json`, `settings.json`, logs, or error strings.
- **Strict TLS 1.2+ & attachment quarantine.** Never weaken OS trust-store certificate verification (`Network.framework` on macOS, SChannel + CryptoAPI on Windows; no "accept anyway"). Every downloaded email attachment must receive `com.apple.quarantine` (macOS) or NTFS `:Zone.Identifier` (`ZoneId=3`, Windows).
- **Untrusted email data.** AI calls reading email run with zero tools and strict JSON validation; designed HTML emails render in a sandboxed view with scripts disabled.
- **File convention.** Line 1 of every new source/doc file is a concise one-line comment explaining what the file does (shebang on line 1 + summary comment on line 2 for executable scripts).

---

## 2. How Mac Changes Flow to Windows

### A. Shared Swift Backend (Auto-Synced to Windows)
All 12 cross-platform library targets plus the two cross-platform executables compile natively on **both macOS and Windows** (`Swift 6.2`, zero third-party packages on Windows):
- Libraries: `WoozyGeometry`, `WoozyMailCore`, `WoozyMailGmail`, `WoozyMailOutlook`, `WoozyMailIMAP`, `WoozyMailClaude`, `WoozyMailLocal`, `WoozyMailCalendar`, `WoozyMailEvents`, `WoozyMailTodo`, `WoozyMailService`, `WoozyTodoCore`
- C shims: `CWinSecurity` (Windows SSPI/SChannel/WinCred/CryptoAPI/WinSock2), `CSQLite` (vendored SQLite3 + FTS5 on Windows/Linux)
- Executables: `WoozyMailBridge` (JSON-RPC 2.0 stdio daemon), `WoozyMailCheck` (end-to-end verification binary)

Any fix or feature added to these targets flows automatically to Windows **as long as you preserve cross-platform compilation**:
- Guard every Apple-only import (`Security`, `Network`, `AppKit`, `SwiftUI`, `CoreGraphics`, `Darwin`, `Carbon`, `CryptoKit`, `UniformTypeIdentifiers`, `CoreServices`, `FoundationModels`) inside `#if canImport(...)` / `#if os(macOS)` / `#if !os(Windows)`.
- Whenever using `URLSession`, `URLRequest`, `HTTPURLResponse`, or `URLProtocol` in shared code, add:
  ```swift
  #if canImport(FoundationNetworking)
  import FoundationNetworking
  #endif
  ```
- **Never redeclare `CGFloat`, `CGPoint`, `CGSize`, or `CGRect`** on Windows (`Foundation` already exports those 4 on Windows; `WoozyGeometry` shims only `CGVector`).
- **Avoid `Data.write(to:options:.atomic)` on Windows** (leaves `.dat.nosync*` files or throws Win32 sharing violation 32). Use `PlatformPaths.writeAtomically(_:to:privatePermissions:)` (Win32 `CreateFileW` + `FlushFileBuffers` + `MoveFileExW` with retry).
- **Guard `NSNumber` Bool bridging on Windows.** `NSNumber(value: 0)` / `NSNumber(value: 1)` match `is Bool` in `swift-corelibs-foundation` on Windows — check `type(of: value) == Bool.self` and `NSNumber.objCType` (`"B"` / `"c"`) when decoding untyped JSON dictionaries.
- **Never call `URLProtocol.client?.urlProtocol(self, wasRedirectedTo:)`** on Windows (`FoundationNetworking` hits `fatalError`).
- **Keep `#include <subauth.h>` before `#include <schannel.h>`** in `Sources/CWinSecurity/include/CWinSecurity.h` whenever `SCHANNEL_USE_BLACKLISTS` is defined.
- **Preserve 100% macOS compatibility.** Every `#if os(Windows)` or `#if canImport(...)` branch must keep macOS building and passing cleanly.

### B. macOS UI → Windows UI (`parity/manifest.json`)
`Sources/WoozyMail/*.swift` and `Sources/WoozyTodo/**/*.swift` are macOS-only SwiftUI/AppKit targets. Every file is explicitly mapped to its Windows React/Electron counterpart(s) in [`parity/manifest.json`](parity/manifest.json):
- When you modify a macOS UI file, look up its mapped `windows/` file(s) in `parity/manifest.json` (or run `node Scripts/check-parity.mjs --diff-base origin/main --strict-drift`) and build the Windows equivalent in the **same commit/PR** — CI and `.githooks` will hard-fail if you don't.
- When you add a new macOS UI file, register it in `parity/manifest.json` and build its Windows counterpart in the same commit/PR (unmapped macOS UI files fail `--strict-drift`).
- When you add or rename a theme, update BOTH macOS (`Sources/WoozyMail/*Theme.swift` + `Theme.swift`) and Windows (`windows/src/theme/*`) and `parity/manifest.json` so all themes stay 100% in parity.
- When you add a Bridge RPC in `Sources/WoozyMailBridge/BridgeServer.swift`, wire it in `windows/src/bridge/client.ts` (and `windows/src/bridge/demoFallback.ts` for offline `--demo`).
- Keep Windows UI copy 100% native Windows: use `Ctrl` / `Alt` / `Explorer` / `Windows Credential Manager` — **never** leak raw `⌘`, `⌥`, `Finder`, `Keychain Access`, or `Applications folder` into `windows/src/screens/` or `windows/src/components/`.

### C. Version Lockstep & Unified Releases
- `Scripts/version.sh` is the **single source of truth** for the app version.
- Whenever `Scripts/version.sh` changes, run `node Scripts/sync-version.mjs` to atomically update `windows/package.json` and `windows/package-lock.json` (`version` and `packages[""].version`) without breaking `npm ci`.
- Publishing a `v*` GitHub Release automatically triggers `.github/workflows/windows.yml` to build, test, and attach `WoozyMail-Setup-<ver>-x64.exe` and `WoozyMail-Portable-<ver>-x64.zip` right alongside the macOS DMG onto that same release (and updates the side-by-side download table in the release notes) without touching Sparkle's `appcast.xml`.

---

## 3. Mandatory Verification Before Finishing

First-time clone setup (enables local hard-parity pre-commit and pre-push hooks):

```sh
Scripts/install-hooks.sh
```

Run these gates before committing or opening a PR:

```sh
# 1. Permanent Mac-to-Windows Parity Engine (all 6 gates + STRICT UI drift enforcement)
node Scripts/check-parity.mjs --diff-base origin/main --strict-drift

# 2. Version lockstep check
node Scripts/sync-version.mjs --check

# 3. Swift backend tests (macOS)
swift test

# 4. Windows Electron + React checks (whenever windows/ changes)
cd windows && npm run typecheck && npm run test && npm run build
```

All 6 parity checks with `--strict-drift` (plus `swift test` and `windows` tests) must pass cleanly before committing, pushing, or merging to `main`.
