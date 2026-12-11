<!-- Windows port v0.14.3 parity verdict, architecture, target-by-target & feature-by-feature status matrix, Mac-to-Windows continuous sync infrastructure, local/CI Windows build guide, and first-boot Windows 11 runtime smoke-test checklist. -->
# Woozy Mail for Windows — Port Status & Build Guide

> **Branch:** `feat/windows-port` (synced to macOS **`v0.14.3`**, build **`30`**)  
> **Target Platforms:** Windows 10 (1809+) & Windows 11 (x64) — with 100% macOS 26 build & runtime compatibility preserved  
> **Contract & Security Compliance:** Strictly adheres to [`CONTRACT.md`](../../CONTRACT.md) and [`SECURITY.md`](../../SECURITY.md)

---

## 1. Feasibility Verdict & Architecture

### Verdict: **GO — v0.14.3 Full Feature Parity Complete, Audited & Verified; Ready for Live Windows x64 CI Release Build**

Woozy Mail and the floating Woozy To-Do Bar for Windows are at **full `v0.14.3` parity with macOS** on `feat/windows-port`, backed by a permanent Mac-to-Windows continuous sync and parity engine:

- **Shared Swift 6.2 Backend Core (12 Library Targets + 2 C Shims):** Every domain target (`WoozyGeometry`, `WoozyMailCore`, `WoozyMailGmail`, `WoozyMailOutlook`, `WoozyMailIMAP`, `WoozyMailClaude`, `WoozyMailLocal`, `WoozyMailCalendar`, `WoozyMailEvents`, `WoozyMailTodo`, `WoozyMailService`, `WoozyTodoCore`) isolates Apple-only frameworks (`CoreGraphics`, `CoreServices`, `Security`, `CryptoKit`, `UniformTypeIdentifiers`, `FoundationModels`, Darwin/POSIX syscalls) behind `#if os(Windows)` / `#if canImport(...)` guards with native Win32/WinSDK implementations (`Advapi32`, `Ws2_32`, `Secur32`, `Crypt32`), a consolidated `WoozyGeometry` target re-exported by both `WoozyMailCore` and `WoozyTodoCore` (one canonical `CG*` identity when `CoreGraphics` is absent), Win32 atomic file writers (`CreateFileW` + `FlushFileBuffers` + `MoveFileExW` with `ERROR_SHARING_VIOLATION` / `ERROR_ACCESS_DENIED` retry), native Win32 `CreateProcessW` with `CREATE_NO_WINDOW` in `Shell.swift`, a thin `CWinSecurity` umbrella header (`<subauth.h>` before `<schannel.h>`, SSPI/SChannel, CryptoAPI, WinCred, SDDL, WinSock2), and a vendored `CSQLite` amalgamation compiled with `-DSQLITE_ENABLE_FTS5` and `-DSQLITE_THREADSAFE=1` on Windows/Linux (zero external SwiftPM packages on Windows; Sparkle `2.10.1` remains macOS-only).
- **v0.14.3 Native Google OAuth & Multi-Provider AI Engine:**
  - **One-Click "Continue with Google" (`WoozyMailGmail` & `WoozyMailCalendar`):** Direct Gmail REST API v1 (`GmailAPIProvider`) and Google Calendar REST API v3 (`GoogleCalendarSource` / `GoogleCalendarBridge` / `HybridCalendarBridge`) with RFC 8252 PKCE + pure-Swift FIPS 180-4 SHA-256 (`GooglePortableSHA256`), IPv4 loopback-only WinSock2/POSIX callback server (`GoogleLoopbackServer`) blocking non-loopback `Host` headers (DNS rebinding), and zero-file chunked Windows Credential Manager storage (`WindowsCredentialGoogleTokenStore`) — zero `gog.exe` requirement while preserving legacy `gog` migration fallback.
  - **Multi-Provider AI Connections & Two-Role Routing (`WoozyMailLocal` & `WoozyMailClaude`):** Unified `RoutingEngine` + `HTTPBriefEngine` supporting **Google Gemini** (Google OAuth or API key), **Groq**, **Jev (TypeSafe AI System 1 calibrated sorter)**, **OpenAI**, **Anthropic API**, **OpenRouter**, **Ollama (Local)**, **LM Studio / Custom OpenAI-compatible**, and subscription CLIs (**Claude**, **ChatGPT / Codex**, **Gemini CLI**) with independent Scanner & Writer routing, `AIConnectionHealth` live failure/fallback alerts (never silent downgrades), chunked Windows Credential Manager API key storage (`WindowsCredentialAIKeyStore`), cross-thread history & sent-mail voice sample enrichment, and Smart Auto-Sort (8 semantic labels + deterministic low-importance promo auto-fold guardrail).
- **Headless JSON-RPC Daemon (`WoozyMailBridge`, v0.14.3):** 11 Swift files (~11,794 LOC) exposing **113 JSON-RPC 2.0 handlers** (111/111 client-invoked RPCs + explicit `-32022` `SAFETY_VIOLATION` refusals on `mail.delete` and `mail.trash`, `$/cancelRequest`, and push notifications including `mail.updated`, `calendar.updated`, `tasks.updated`, `status.changed`, `ai.configChanged`, `ai.healthChanged`, `accounts.gmailOAuthProgress`, and `ai.geminiOAuthProgress`), over non-accumulating binary stdio pipes (`ReadFile` + `_setmode(..., _O_BINARY)` on Windows), zero-disk-write `--demo` mode, and `%LOCALAPPDATA%\WoozyMail` live storage.
- **Windows Desktop Shell & Floating To-Do Bar (`windows/`, v0.14.3):** Hardened Electron 33 + React 18 + TypeScript 5.7 desktop shell (`contextIsolation: true`, `nodeIntegration: false`, `sandbox: true`, strict CSP without `data:` in `frame-src`, exact `file://` & origin navigation guards, `will-frame-navigate` enforcement, main-process attachment path containment, multi-size `windows/resources/icon.ico` + `tray-icon.png`, Windows update checker `updater.ts`, and hardened `EmailHtmlFrame` sanitization) implementing all 4 places (Home, Mail, Calendar, Tasks), all 20 themes with the exact 5-step `MailInk` WCAG ≥ 4.5:1 contrast pipeline, the v0.14.3 9-tab two-pane Settings redesign (`General`, `Accounts`, `Mail`, `Calendar`, `Tasks`, `AI & Connections`, `Writing`, `Appearance`, `Shortcuts`), 7-step FTUE Onboarding Wizard, Compose/Reply AI Writer Picker + Writing Tone Chips + live `writing.rewrite`, Second Time Zone dual gutter, Command Bar (`Ctrl+K`), and the separate frameless transparent Woozy To-Do Bar (`Alt+Space`).
- **Pre-CI Verification Summary (All Local Gates Passing — Zero Errors):**
  - `node Scripts/sync-version.mjs --check` → **PASS** (`Scripts/version.sh`, `windows/package.json`, `windows/package-lock.json` locked at `0.14.3` / build `30`)
  - `node Scripts/check-parity.mjs` → **PASS (6/6 passed, 0 warnings, 0 failures)** — 148 shared Swift files across 14 backend targets, 20/20 themes, 111/111 client RPCs (113 handlers) + `-32022` safety refusals, 88 Windows UI files with 0 macOS copy leaks, 241/241 mapped macOS UI surfaces
  - `bash -n Scripts/release.sh` & YAML validation (`.github/workflows/windows.yml`, `.github/workflows/mac-windows-parity.yml`) → **PASS**
  - `swift build` (all macOS apps `WoozyMail` + `WoozyTodo` AND `WoozyMailBridge` + `WoozyMailCheck`) → **PASS**
  - `swift test --no-parallel --enable-xctest --disable-swift-testing` → **924 tests executed, 0 failures** (9 skipped)
  - `swift test --no-parallel --disable-xctest --enable-swift-testing` → **2,038 tests across 255 suites passed, 0 failures** (6 skipped)
  - `WoozyMailCheck` against compiled `WoozyMailBridge --demo` → **18/18 checks passed** (including `v0.14.3 OAuth + AI + guardrails` and `mail.delete`/`mail.trash` `-32022` refusals)
  - `windows/` frontend & Electron main checks → `npm run typecheck` **0 errors**, Vitest **23/23 test files — 302/302 tests passed** (5 Electron main-process files / 51 tests + 18 renderer files / 251 tests, incl. 80 theme/WCAG tests), `npm run build` **PASS**, `npm run verify:icons` **OK**
  - Live Electron + compiled Swift `WoozyMailBridge --demo` E2E (`windows/scripts/e2e-electron-smoke.py`) → **15/15 assertions passed**, 17 screenshots captured, **0 console errors, 0 page errors, 0 RPC failures**, clean process teardown
  - Pre-CI Windows Swift 6.2 portability audit resolved 3 Windows CI hazards before release tagging: added missing `CWinSecurity` + `Ws2_32` linkage on `WoozyMailGmailTests` in `Package.swift`, and updated `GoogleSameOriginRedirectGuard` (`GoogleHTTP.swift`) and `SameOriginAIRedirectGuard` (`HTTPBriefEngine.swift`) from `NSObject, Sendable` to `@unchecked Sendable` for `swift-corelibs-foundation`.

### Architectural Diagram

```text
+---------------------------------------------------------------------------------------------------+
|                                   Windows 10 / 11 Desktop Host                                    |
|                                                                                                   |
|  +----------------------------------------------+   +------------------------------------------+  |
|  | Main Desktop Window (Electron BrowserWindow) |   | Floating Woozy To-Do Bar (BrowserWindow) |  |
|  | windows/index.html -> src/App.tsx (React 18) |   | windows/todobar.html -> TodoBarApp.tsx   |  |
|  | - Frameless 36px TitleBar + Win11 captions   |   | - Frameless, transparent, always-on-top  |  |
|  | - 20-Theme MailInk Engine (WCAG >= 4.5:1)    |   | - Compact pill (320x48) <-> Panel 440x580|  |
|  | - Home / Mail / Calendar / Tasks + 9-tab Set |   | - 5 display-clamped anchors + Alt+Space  |  |
|  | - FTUE Wizard, AI Connections, Tone Chips    |   | - Smart Capture + Daily Sticky Journal   |  |
|  | - Sandboxed EmailHtmlFrame + Link Inspector  |   |                                          |  |
|  +----------------------+-----------------------+   +--------------------+---------------------+  |
|                         |  contextBridge (window.woozy)                  |                        |
|                         +-----------------------+------------------------+                        |
|                                                 v                                                 |
|  +---------------------------------------------------------------------------------------------+  |
|  | Electron 33 Main Process (windows/electron/) — sandbox: true, strict CSP, single-instance   |  |
|  | - main.ts           : Window state, System Tray (hide-on-close), powerMonitor, 6s quit flush|  |
|  | - bridgeHost.ts     : Spawns WoozyMailBridge.exe (arg array, windowsHide: true, auto-restart|  |
|  | - todoBarWindow.ts  : Pill/panel bounds, Alt+Space globalShortcut + conflict detection      |  |
|  | - windowsPlatform.ts: reg.exe wallpaper, https/http/mailto guard, NTFS sanitize + MOTW ADS  |  |
|  | - updater.ts        : Signed-origin GitHub Releases update checker (non-Sparkle Windows)    |  |
|  +----------------------------------------------+----------------------------------------------+  |
|                                                 |                                                 |
|            stdin  (NDJSON JSON-RPC 2.0 requests, <= 16 MiB, $/cancelRequest)   |                  |
|            stdout (NDJSON JSON-RPC 2.0 responses + 8 push notifications)       v                  |
|            stderr (secret-scrubbed single-line diagnostics ring buffer)                           |
|  +---------------------------------------------------------------------------------------------+  |
|  | WoozyMailBridge.exe (Sources/WoozyMailBridge/, v0.14.3) — Headless Swift 6.2 Actor Daemon   |  |
|  | - BridgeServer actor: 113 RPC handlers (111 client + mail.delete/trash -> -32022)           |  |
|  | - Push events       : mail/calendar/tasks/status + ai.config/health + OAuth progress        |  |
|  | - SettingsStore     : Atomic owner-only DACL JSON under %LOCALAPPDATA%\WoozyMail (or --demo)|  |
|  +----------------------------------------------+----------------------------------------------+  |
|                                                 |                                                 |
|  +----------------------------------------------v----------------------------------------------+  |
|  | Shared Cross-Platform Swift Core (12 Library Targets + WoozyMailCheck.exe)                  |  |
|  |                                                                                             |  |
|  |  [Core & Storage]            [Mail / Calendar / Events]      [AI & Tasks]                   |  |
|  |  - WoozyGeometry             - WoozyMailGmail (Native OAuth  - WoozyMailClaude (Claude,     |  |
|  |  - WoozyMailCore               PKCE + REST v1 + legacy gog)    Codex & Gemini CLIs, 0 tools)|  |
|  |    ProcessRunner, Tool.find, - WoozyMailOutlook (Graph API + - WoozyMailLocal               |  |
|  |    PlatformPaths, FlowLayout   chunked Win32 CredManager)      (RoutingEngine, HTTPBrief,   |  |
|  |    Quarantine (NTFS MOTW)    - WoozyMailIMAP (WinSock2 +        Jev/Groq/Gemini/OpenAI/     |  |
|  |  - WoozyMailService            SChannel TLS 1.2+ & CryptoAPI    Anthropic/OpenRouter/Ollama/|  |
|  |    LiveMailService, SQLite,    + Win32 CredManager)             LM Studio + Health Alerts)  |  |
|  |    FTS5, PortableSHA256      - WoozyMailCalendar (Google     - WoozyMailTodo                |  |
|  |  - WoozyTodoCore               REST v3 + Hybrid + gog)         (woozyctl or direct SQLite)  |  |
|  |    TodoDatabase, ProjectStore- WoozyMailEvents (Winsock DNS                                 |  |
|  |    CreateMutexW, LockFileEx    SSRF policy + FoundationNet)                                 |  |
|  +----------------------------------------------+----------------------------------------------+  |
|                                                 |                                                 |
|       OS Services & Optional External Tools (invoked strictly via argument arrays, zero shell)    |
|  +---------------------------------------------------------------------------------------------+  |
|  | Win32 Credential Manager (Advapi32) | SChannel + CryptoAPI (Secur32/Crypt32) | WinSock2     |  |
|  | NTFS :Zone.Identifier ADS | Vendored SQLite3 w/ FTS5 (CSQLite) + CWinSecurity               |  |
|  | Native Google OAuth (0 CLI needed) | Optional: claude/codex/gemini/gog.exe | Ollama/LMStudio|  |
|  +---------------------------------------------------------------------------------------------+  |
+---------------------------------------------------------------------------------------------------+
```

### Non-Negotiable Contract & Security Invariants Preserved

| Invariant (`CONTRACT.md` / `SECURITY.md`) | Windows Port Implementation |
|---|---|
| **Explicit user action only** | No timer, sync, or AI call ever sends, archives, deletes, creates, or completes a task; only explicit user-created Scheduled Sends dispatch on schedule (saving `"sending"` state before calling the provider). |
| **Never delete mail** | No delete mail UI button or shortcut exists anywhere; `WoozyMailBridge` explicitly refuses `mail.delete` and `mail.trash` with JSON-RPC error `-32022` (`SAFETY_VIOLATION`) and `windows/src/bridge/client.ts` enforces defense-in-depth client refusal (verified by `check-parity.mjs` Check 4, `WoozyMailCheck`, and E2E). |
| **Untrusted email data & zero-tool AI** | Subscription CLIs (`claude`, `codex`, `gemini`) run isolated with zero tools and no user hooks/MCPs; `HTTPBriefEngine` and `OpenAICompatibleLocalModel` send zero tools, enforce strict HTTPS (or loopback `127.0.0.1`/`localhost`/`::1`), block cross-origin redirects (`SameOriginAIRedirectGuard`), validate JSON schemas & promo guardrails (`label == .promo && importance == .low` always clamps to `.fyi`), and strip nested obfuscated HTML tags to a fixed point (`BodyHTML`). |
| **Argument arrays only (zero shell strings)** | Swift `ProcessRunner` (`CreateProcessW` + `CREATE_NO_WINDOW`), Electron `BridgeHost` (`spawn`), and `windowsPlatform.ts` (`execFile('reg.exe', ...)`) strictly pass argument arrays. On Windows, npm `.cmd` shims (`claude.cmd`, `codex.cmd`, `gemini.cmd`) resolve directly to `node.exe <cli.js>` — never `cmd.exe /c` (mitigating BatBadBut / CVE-2024-24576). |
| **No plaintext secrets** | Google OAuth refresh tokens (`com.woozy.mail.google` / `com.woozy.mail.google-gemini`), Outlook refresh tokens (`com.woozy.mail.outlook`), IMAP app passwords (`Woozy Mail IMAP`), and AI API keys (`Woozy Mail AI`) live exclusively in Windows Credential Manager (DPAPI, `CRED_PERSIST_LOCAL_MACHINE`) with crash-safe `WZM1:<count>` + `#1..#N` chunking above 2,560 bytes. Private JSON files use owner-only Windows SDDL DACLs (`D:P(A;;FA;;;<SID>)(A;;FA;;;SY)`), and logs/errors scrub Bearer tokens, OAuth tokens, and provider API keys. |
| **Strict TLS 1.2+ & OS trust store** | `SecureConnection+Windows.swift` disables SSLv2/SSLv3/TLS 1.0/TLS 1.1 via SChannel `SCH_CREDENTIALS` (with Windows 10 `SCHANNEL_CRED` fallback) and verifies chains against the Windows root store + non-empty server hostname via `CertGetCertificateChain` / `CertVerifyCertificateChainPolicy(CERT_CHAIN_POLICY_SSL)` with `fdwChecks = 0`; Google/Microsoft/AI HTTP transports block cross-origin and non-HTTPS redirects. |
| **Attachment quarantine** | Every downloaded/saved email attachment receives Windows NTFS Mark-of-the-Web (`:Zone.Identifier` ADS with `[ZoneTransfer]\r\nZoneId=3`, rejecting embedded ADS colons), filenames neutralize bidi format chars, Windows forbidden chars, `. ..`, and DOS device names (`CON`, `NUL`, `PRN`, `AUX`, `COM1–9`, `LPT1–9`), and Electron enforces main-process path containment while blocking dangerous executable extensions (`.exe`, `.bat`, `.cmd`, `.ps1`, `.msi`, etc.) from renderer IPC. |

---

## 2. Target-by-Target & Feature-by-Feature Status Matrix (`v0.14.3`)

### 2.1 Target-by-Target Matrix (`Package.swift` & `windows/`)

| Target / Module | Role | Windows Implementation Highlights | Local Verification | Windows x64 CI Status |
|---|---|---|---|---|
| `WoozyGeometry` + `WoozyMailCore` | Shared models (incl. v0.14.3 `BriefLabel`, `BriefImportance`, `DraftContext` history/voiceSamples), `ProcessRunner`, `Tool.find`, `FlowLayout`, `BodyHTML`, `Quarantine`, `PlatformPaths` | `@_exported import WoozyGeometry`; `PlatformPaths.writeAtomically` (Win32 `CreateFileW` + `FlushFileBuffers` + `MoveFileExW` retry); `nativeFilePath`; Win32 `CreateProcessW` + `CREATE_NO_WINDOW`; `:Zone.Identifier` ADS; fixed-point nested HTML stripping; bidi/DOS filename neutralization | Verified (`WoozyMailCheck` Core 5/5 PASS; `WoozyMailCoreTests` PASS) | Ready for live Windows x64 CI |
| `WoozyMailService` | `LiveMailService`, `MailStore` (SQLite + FTS5 + SHA-256 HTML dedup), `rebriefInbox`, cross-thread history & sent-mail voice sampling | Vendored `CSQLite` with `SQLITE_ENABLE_FTS5`; transaction-rollback cache invalidation; CRLF-safe history/voice sampling; `PortableSHA256` | Verified (`WoozyMailCheck` Service 2/2 PASS; `WoozyMailServiceTests` PASS) | Ready for live Windows x64 CI |
| `WoozyTodoCore` | SQLite task/project DB, `ProjectStore`, `SmartCapture`, `StickyNote`, `StickyJournal`, `InstanceLock`, `Engine` | Win32 100ns `GetFileInformationByHandle` DB/WAL fingerprinting; `BEGIN DEFERRED` + `retryingBusy` clean WAL reads; per-project rollover deduplication preserving `sort_order`; `CreateMutexW` + `LockFileEx` + Win32 atomic `StickyFile` writes | Verified (`WoozyMailCheck` TodoCore 3/3 PASS; XCTest 924 tests PASS) | Ready for live Windows x64 CI |
| `WoozyMailGmail` | Native Google OAuth PKCE + direct Gmail REST API v1 (`GmailAPIProvider`, `GmailMIMEBuilder`) + legacy `gog` fallback | Links `Ws2_32`, `Advapi32`, `Crypt32`; WinSock2 loopback callback server (`GoogleLoopbackServer`) with strict loopback IP & `Host` validation; `WindowsCredentialGoogleTokenStore` (chunked DPAPI); `GooglePortableSHA256`; `GmailAtomicFile` (Win32 DACL + retry); `GmailJSON` Bool/NSNumber guard; `GoogleSameOriginRedirectGuard` (`@unchecked Sendable`) | Verified (`GoogleOAuthAndAPITests` + `WindowsPortabilityTests` PASS; `WoozyMailGmailTests` now explicitly links `CWinSecurity` + `Ws2_32`) | Ready for live Windows x64 CI |
| `WoozyMailOutlook` | Outlook Graph API + OAuth2 Device Code + Starred/Folder search views | Links `Advapi32`; `WindowsCredentialTokenStore` (`WZM1:` chunking); `SameOriginRedirectGuard` (`@unchecked Sendable`); `validatedGraphURL` nextLink origin guard; Graph `flag` starring & Sent/Archive/Starred folder queries; Win32 atomic `accounts.json` writes | Verified (`OutlookGraphProviderTests` + `WindowsPortabilityTests` PASS) | Ready for live Windows x64 CI |
| `WoozyMailIMAP` | Direct IMAP/SMTP mail provider | Links `Advapi32`, `Ws2_32`, `Secur32`, `Crypt32`; `SecureConnection+Windows.swift` (WinSock2 + SChannel TLS 1.2/1.3 + CryptoAPI trust); `WindowsCredentialPasswordStore`; `IMAPAccounts` owner-only DACL + retry; `IMAPClient` untagged `EXISTS`/`EXPUNGE` sync; quarantined attachment retry publish | Verified (`WoozyMailCheck` IMAP 3/3 PASS; `WoozyMailIMAPTests` PASS) | Ready for live Windows x64 CI |
| `WoozyMailCalendar` | Direct Google Calendar REST API v3 (`GoogleCalendarSource`, `GoogleCalendarBridge`, `HybridCalendarBridge`) + legacy `gog` source | Links `Advapi32`, `Crypt32`, `Ws2_32`, `Secur32`; `GoogleCalendarAPI.swift` with `FoundationNetworking` + `sendUpdates=none`; Bool/NSNumber-safe `GogCalendarSource.jsonBool`; owner-only DACL `CalendarCacheFile` | Verified (`GoogleCalendarAPITests` + `WindowsPortabilityTests` PASS) | Ready for live Windows x64 CI |
| `WoozyMailEvents` | Safe HTTPS event page reader (SSRF protection) | Links `Ws2_32`; `FoundationNetworking`; Winsock `WSAStartup` + `getaddrinfo` + `inet_pton` (`IN_ADDR`/`IN6_ADDR`) | Verified (`WoozyMailEventsTests` PASS) | Ready for live Windows x64 CI |
| `WoozyMailTodo` | `WoozyTodoBridge` (`woozyctl`) & `DatabaseProjects` (direct SQLite) | `PlatformPaths.writeAtomically` for read-only export; portable JSON bool/int casts; Windows `python.exe` lookup | Verified (`WoozyMailTodoTests` PASS) | Ready for live Windows x64 CI |
| `WoozyMailClaude` | Subscription AI CLI engines (`ClaudeCLIEngine`, `CodexCLIEngine`, `GeminiCLIEngine`) + `BriefValidator` | Direct `node.exe <cli.js/.mjs>` shim resolution for `claude.cmd`, `codex.cmd`, `gemini.cmd` (zero `cmd.exe`); PowerShell sign-in script generator; clean Windows env allow-list; `JSONValues.bool` NSNumber guard; promo auto-fold clamping | Verified (`SubscriptionAndValidationTests` + `WindowsClaudeTests` PASS) | Ready for live Windows x64 CI |
| `WoozyMailLocal` | Multi-provider `RoutingEngine`, `HTTPBriefEngine`, `AIConnectionHealth`, `OpenAICompatibleLocalModel`, `PreferredEngine` | Links `Advapi32`, `Crypt32`; 8 direct/local providers (`Gemini` OAuth/key, `Groq`, `Jev`, `OpenAI`, `Anthropic`, `OpenRouter`, `Ollama`, `Custom/LM Studio`); `WindowsCredentialAIKeyStore` (chunked DPAPI); `SameOriginAIRedirectGuard` (`@unchecked Sendable`); `jsonNumber` Bool/NSNumber guard; Win32 atomic `ai-connections.json` writes | Verified (`AIConnectionsTests` + `LocalModelEngineTests` + `OpenAICompatibleLocalModelTests` PASS) | Ready for live Windows x64 CI |
| `WoozyMailBridge` | Cross-platform JSON-RPC 2.0 stdio daemon (`WoozyMailBridge.exe`, v0.14.3) | Links `Advapi32`, `Crypt32`, `Ws2_32`, `Secur32`; 11 files (~11,794 LOC): **113 RPC handlers** (111 client + `mail.delete`/`mail.trash` `-32022` refusals), 8 push notifications, `BridgeAIKeyStore`, `BridgeHybridGeminiEngine`, `GoogleOAuthBridgeSession`, `SettingsStore` owner-only DACL | Verified (`WoozyMailCheck` Bridge 5/5 PASS; `WoozyMailBridgeTests` PASS; Live E2E PASS) | Ready for live Windows x64 CI |
| `WoozyMailCheck` | Standalone cross-platform backend verification binary | Exercises Core (5), Service SQLite/FTS5/SHA256 (2), TodoCore (3), IMAP (3), and live subprocess `WoozyMailBridge --demo` JSON-RPC round-trip (5, incl. v0.14.3 OAuth/AI/promo guardrail) | **Verified: 18/18 PASS** | Runs in Debug & Release in Windows CI |
| `WoozyMail` & `WoozyTodo` | Native macOS SwiftUI Mail app & Floating To-Do Bar | Strictly `#if os(macOS)` in `Package.swift`; Sparkle `2.10.1` & Carbon kept macOS-only | **Verified:** `swift build` + `WoozyMailAppTests` + `WoozyTodoAppTests` PASS | N/A (macOS-only targets) |
| `windows/electron/` | Electron 33 Main Process & Preload (8 TS modules) | `main.ts`, `bridgeHost.ts`, `todoBarWindow.ts`, `windowsPlatform.ts`, `updater.ts`, `appIcons.ts`, `preload.ts`, `ipcTypes.ts`; strict CSP, `will-frame-navigate`, System Tray + multi-size `icon.ico`/`tray-icon.png`, `Alt+Space`, `reg.exe` wallpaper, NTFS MOTW ADS, NSIS + Portable ZIP | **Verified:** `tsc --noEmit` 0 errors; Vitest **5/5 files (51 tests) PASS**; `esbuild` bundle PASS; `verify:icons` OK | Ready for live Windows x64 CI + NSIS packaging |
| `windows/src/` | React 18 + TS Desktop UI & Floating To-Do Bar (115 source files) | Full 4-place UI, 20-theme `ThemeProvider` (80 contrast/token tests), 9-tab two-pane `SettingsModal`, `SettingsAIConnectionsCard`, 7-step `FTUEModal`, `MailAccountsPanel` (Native Google OAuth + Outlook + IMAP), `ComposeModal`/`ReplyPane` (`AIWriterPicker` + `WritingToneChips` + `SendLaterPopover`), `CalendarScreen` (Second Time Zone), `CommandBar`, `TodoBarApp` | **Verified:** `tsc --noEmit` 0 errors; Vitest **18/18 files (251 tests) PASS** (**23/23 files — 302/302 total**); `vite build` PASS; Live Electron E2E **15/15 assertions + 0 console/page/RPC errors** | Ready for live Windows x64 CI |

### 2.2 Feature-by-Feature Parity Matrix (`v0.14.3`)

| Feature Area | Implemented | Verified Locally | Needs Live Windows 11 Verification |
|---|---|---|---|
| **Home Dashboard** (Today summary, Next event, up to 6 Needs-You cards, Calendar/Projects/To-Do columns, AI Health Alert banner, Wallpaper/Picture backdrop) | Yes (`HomeScreen.tsx`, `home.snapshot`, `service.state`) | Yes (Vitest + Live Electron E2E) | `reg.exe` / `TranscodedWallpaper` read & `WM_ACTIVATE` reload |
| **Mail Inbox, Smart Auto-Sort & Promo Auto-Fold** (8 semantic labels, deterministic promo fold into `Everything else`, 3-pane/2-pane/compact layouts, 5 resizable dividers, Today strip, progressive remote search, Undo-send hold, Snooze, Follow-ups, Sender rules, Archive-only) | Yes (`MailScreen.tsx`, `InboxPane.tsx`, `ReadingPane.tsx`, `TodayStrip.tsx`) | Yes (Vitest + `WoozyMailCheck` 18/18 + Live Electron E2E) | Live Gmail REST, Outlook Graph, and SChannel IMAP/SMTP sync & send |
| **Sandboxed HTML Email Viewer** (fixed-point nested tag stripping, strict CSP iframe, white card invariant, remote images blocked by default, 1×1 tracking pixel removal, plain-text toggle, safe link inspector) | Yes (`EmailHtmlFrame.tsx`, `htmlSanitizer.ts`, `BodyHTML.swift`) | Yes (Vitest + `WoozyMailCheck` + Live Electron E2E) | External `https:`/`http:`/`mailto:` launch into default Windows browser |
| **Compose, Inline Reply, AI Writer Picker & Tone Chips** (Per-reply provider/model override excluding sorter-only Jev, 4 Writing Tone starter chips + live `writing.rewrite` + Undo rewrite, cross-thread history + sent-mail voice matching, Send Later popover, Scheduled list, Reply Snippets) | Yes (`ComposeModal.tsx`, `ReplyPane.tsx`, `AIWriterPicker.tsx`, `WritingToneChips.tsx`, `SendLaterPopover.tsx`) | Yes (Vitest + Live Electron E2E) | Native Windows file dialogs & scheduled dispatch across sleep/wake |
| **Accounts Setup (Native Google OAuth / Outlook / IMAP)** (One-click "Continue with Google" PKCE + loopback + optional JSON client import, Outlook Device-Code OAuth, IMAP/SMTP auto-detect + OAuth-only guard + Test Connection + Add) | Yes (`MailAccountsPanel.tsx`, `AIAndOAuthHandlers.swift`, `GoogleAuth.swift`) | Yes (`GoogleOAuthAndAPITests` + Vitest + Live E2E) | Win32 Credential Manager (`cmdkey /list`), WinSock2 loopback browser callback, SChannel TLS |
| **Multi-Provider AI Connections, Two-Role Routing & Subscriptions** (9 provider presets incl. Jev/Groq/Gemini OAuth/OpenAI/Anthropic/OpenRouter/Ollama/LM Studio, separate Scanner & Writer roles, live Test Connection + health alerts, Claude/Codex/Gemini CLI detection) | Yes (`SettingsAIConnectionsCard.tsx`, `RoutingEngine.swift`, `HTTPBriefEngine.swift`, `SubscriptionAIEngines.swift`) | Yes (`AIConnectionsTests` + `SubscriptionAndValidationTests` + Vitest + Live E2E) | Live Windows Credential Manager API key persistence & `claude.exe`/`codex.cmd`/`gemini.cmd` |
| **7-Step FTUE Onboarding Wizard** (Welcome → Connect Mail → AI & Voice → Look → Workspace → Focus → Ready, plus Settings Replay Setup Wizard) | Yes (`FTUEModal.tsx`, `FTUESteps.tsx`, `FTUEVoiceAIStep.tsx`, `ftue.*`) | Yes (`FTUEModal.test.tsx` + Live Electron E2E) | First-launch experience on fresh Windows profile |
| **Attachments & Quarantine** (Fetch, Save As, Save All, Reveal in Explorer, Safe Open) | Yes (`Quarantine.swift`, `MailTools.swift`, `windowsPlatform.ts`) | Yes (`WoozyMailCheck` + `MailToolsTests` + Vitest) | NTFS `:Zone.Identifier` (`ZoneId=3`) stream check & executable gate |
| **Calendar & Second Time Zone** (Week 7-day / narrow 3-day TimeGrid with dual-timezone gutter, MonthGrid, Mini Month, Calendar Sets, beside-block EventFormCard, Free Times finder, Invite RSVP) | Yes (`CalendarScreen.tsx`, `TimeGridView.tsx`, `MonthGridView.tsx`, `EventFormCard.tsx`, `FreeTimesModal.tsx`) | Yes (`GoogleCalendarAPITests` + Vitest + Live E2E) | Live Google Calendar REST v3 sync & writes |
| **Tasks & Projects** (Horizontal & Vertical Tree DAG via `FlowLayout`/`FlowGeometry`, Board, Table, ProjectsColumn, StepPopover, ProjectSheetModal, Smart Capture, Undo, SQLite + optional `woozyctl`) | Yes (`TasksScreen.tsx`, `ProjectTreeView.tsx`, `ProjectBoardView.tsx`, `ProjectTableView.tsx`, `WoozyTodoCore`) | Yes (`WoozyMailCheck` + XCTest 924 + Vitest + Live E2E) | Standalone SQLite (`%LOCALAPPDATA%\WoozyMail\woozy.db`) & Win32 locks |
| **Floating Woozy To-Do Bar** (Transparent always-on-top pill ↔ panel, `Alt+Space` global shortcut, 5 anchors, Smart Capture, Today/Later lanes, 1-level subtask nesting, Daily Sticky Journal) | Yes (`todoBarWindow.ts`, `todobar.html`, `TodoBarApp.tsx`) | Yes (Vitest + Live Electron E2E) | Windows DWM transparency, `Alt+Space` conflict handling, multi-monitor DPI |
| **Design System, 9-Tab Settings & All 20 Themes** (10 Core/Colour + 10 Style/Signature themes, 5-step `MailInk` WCAG ≥ 4.5:1, Visual Look & Craft pickers, Increase Contrast, live Settings search, Windows Update Checker) | Yes (`windows/src/theme/*`, `SettingsModal.tsx`, `AppearanceTab.tsx`, `updater.ts`) | **Yes: 80/80 contrast & token tests + Live Electron E2E** | ClearType / Segoe UI Variable & Windows High Contrast / Dark Mode sync |
| **Windows Shell Integration** (Frameless 36px TitleBar, Win11 captions, multi-size `icon.ico` + `tray-icon.png`, System Tray hide-on-close, `powerMonitor`, Launch at Login, Print/PDF, NSIS + Portable ZIP) | Yes (`main.ts`, `TitleBar.tsx`, `windows/resources/icon.ico`, `electron-builder.yml`) | Verified (`appIcons.test.ts`, `updater.test.ts`, `verify:icons`, Live E2E) | Snap Layouts, tray behavior, sleep/resume flush, clean-PC NSIS install |

---

## 3. Mac-to-Windows Continuous Sync & Release Infrastructure

To guarantee macOS and Windows never drift apart again, this branch introduces a permanent zero-dependency **Mac-to-Windows Parity Engine** and unified GitHub Release pipeline (full reference in [`docs/windows/MAC-TO-WINDOWS-SYNC.md`](MAC-TO-WINDOWS-SYNC.md)):

| Component | Path | Responsibility |
|---|---|---|
| **Version Lockstep CLI** | [`Scripts/sync-version.mjs`](../../Scripts/sync-version.mjs) | Keeps `windows/package.json` and `windows/package-lock.json` (`version` + `packages[""].version`) atomically locked to `Scripts/version.sh`. Wired directly into [`Scripts/release.sh`](../../Scripts/release.sh) with rollback safety. |
| **6-Check Parity Engine** | [`Scripts/check-parity.mjs`](../../Scripts/check-parity.mjs) + [`parity/manifest.json`](../../parity/manifest.json) | Runs in `<1s` locally and in CI: (1) Version Lockstep, (2) Shared Swift Backend Portability across 14 targets / 148 files, (3) 20-Theme Parity, (4) Bridge RPC Parity (111/111 client RPCs + `-32022` `mail.delete`/`mail.trash` refusals), (5) Windows UI macOS-copy leak check, and (6) Mac → Windows UI Drift Mapper (241 mapped macOS UI surfaces). |
| **Fast Parity CI Gate** | [`.github/workflows/mac-windows-parity.yml`](../../.github/workflows/mac-windows-parity.yml) | Runs on `ubuntu-latest` (`<30s`) on every push/PR to `main`, posts the Markdown parity report to `$GITHUB_STEP_SUMMARY`, and posts/updates a PR drift notice whenever macOS UI files change without matching `windows/` updates. |
| **Windows Build, Test & Unified Release CI** | [`.github/workflows/windows.yml`](../../.github/workflows/windows.yml) | Runs `check-parity.mjs` preflight, compiles all 14 Swift backend targets + `WoozyMailBridge.exe` + `WoozyMailCheck.exe` (Debug & Release) on `windows-latest` (MSVC + Swift 6.2), runs all 12 Swift backend test targets + `WoozyMailCheck.exe`, bundles Swift/ICU runtime DLLs with `dumpbin /dependents` audit, runs Electron typecheck/Vitest/build + `electron-builder` NSIS & Portable ZIP packaging, and publishes to `windows-v*` pre-releases OR automatically attaches Windows `.exe` + `.zip` assets onto published Mac `v*` GitHub Releases (`release: [published]`) without touching macOS `.dmg`/`.zip`/`appcast.xml`. |
| **Contributor & Agent Guardrails** | [`AGENTS.md`](../../AGENTS.md), [`.github/pull_request_template.md`](../../.github/pull_request_template.md), [`RELEASING.md`](../../RELEASING.md) | Documents dual-platform parity checklists, PR review items, and the unified Mac + Windows release workflow. |

---

## 4. Local Windows Build Guide

You can also build, test, and package the exact same Windows release locally on any Windows 10 (1809+) or Windows 11 x64 PC via [`Scripts/build-windows.ps1`](../../Scripts/build-windows.ps1).

### Prerequisites (Windows 10/11 x64)
1. **Visual Studio 2022 Build Tools** (or Community 2022) with **Desktop development with C++** and **Windows 10/11 SDK**.
2. **Swift 6.2+ for Windows:** `winget install --id Swift.Toolchain -e` (or [swift.org/install/windows](https://www.swift.org/install/windows/)).
3. **Node.js 22 LTS:** `winget install OpenJS.NodeJS.LTS`.
4. **Git for Windows:** `winget install Git.Git`.

#### Optional Runtime Tools
- **Gmail & Google Calendar:** Works out of the box via native **"Continue with Google"** OAuth (zero external CLI tools required). Legacy `gog.exe` remains supported as an automatic migration fallback.
- **AI Providers:** Works out of the box with any configured direct API key (Groq, Gemini, Jev, OpenAI, Anthropic, OpenRouter), "Continue with Google" Gemini OAuth, local Ollama / LM Studio (`127.0.0.1`), optional subscription CLIs (`claude.exe`/`claude.cmd`, `codex.exe`/`codex.cmd`, `gemini.exe`/`gemini.cmd`), or plain-mail mode with zero AI configured.

### Exact Local 3-Command Build Instructions

```powershell
git clone -b feat/windows-port https://github.com/SikeGottem/woozy-mail.git
cd woozy-mail
powershell -ExecutionPolicy Bypass -File .\Scripts\build-windows.ps1
```

#### Useful Script Flags & Launching

| Command | Purpose |
|---|---|
| `.\Scripts\build-windows.ps1 -Configuration Debug -SkipPackage` | Fast local dev loop (Debug Swift + tests + Electron build, no NSIS installer) |
| `.\Scripts\build-windows.ps1 -SkipElectron` | Build and verify only the Swift backend + `WoozyMailBridge.exe` + `WoozyMailCheck.exe` |
| `.\Scripts\build-windows.ps1 -SkipTests` | Build and package without re-running unit tests |
| `.\Scripts\build-windows.ps1 -Clean` | Wipe `.build` and `windows\resources\bin` before rebuilding |
| `cd windows; npx electron . --demo` | Launch immediately in offline `--demo` mode (zero disk writes, full sample inbox/calendar/tasks) |
| `cd windows; npx electron .` | Launch in live mode (`%LOCALAPPDATA%\WoozyMail`) |

#### Build Outputs (`v0.14.3`)
- **Bundled Bridge + Runtime DLLs:** `windows\resources\bin\WoozyMailBridge.exe` + `*.dll`
- **NSIS Installer (per-user, x64):** `windows\release\WoozyMail-Setup-0.14.3-x64.exe`
- **Portable ZIP (x64):** `windows\release\WoozyMail-Portable-0.14.3-x64.zip`

---

## 5. First-Boot Windows 11 Runtime Smoke-Test Checklist

Run this checklist in order on the first live Windows 10/11 machine (or after downloading CI artifacts from `windows-v0.14.3-beta.1`):

- [ ] **1. Automated Swift Backend & FTS5 Verification**
  - Confirm `swift test` exits `0` across all 12 cross-platform backend targets (including `WoozyMailGmailTests` WinSock2 loopback tests and `WoozyMailLocalTests` multi-provider AI tests).
  - Run `WoozyMailCheck.exe` and confirm **18/18 checks PASS** — specifically verify `[PASS] Service LiveMailService FTS5 search`, `[PASS] Core Quarantine.mark + isMarked` (`:Zone.Identifier`), `[PASS] TodoCore InstanceLock` (`CreateMutexW`), `mail.delete` & `mail.trash` refusals (`-32022`), and `[PASS] Bridge v0.14.3 OAuth + AI + guardrails`.

- [ ] **2. Demo Launch, Custom Titlebar, FTUE & 20-Theme Visual QA**
  - Run `cd windows; npx electron . --demo`.
  - Verify frameless 36px custom titlebar drags smoothly, double-click maximizes/restores, Windows 11 Snap Layouts appear on Maximize hover, and all 4 places (`Home`, `Mail`, `Calendar`, `Tasks`) + 5 resizable dividers + compact `<760px` mode work.
  - Open Settings (`Ctrl+,`) → **Appearance**, switch across Light/Dark/Increase Contrast and signature themes (`Classic`, `Noir`, `Midnight`, `Neubrutal`, `Blueprint`, `Swiss`, `Amber CRT`), confirm Segoe UI Variable typography and zero console errors.
  - Click **Replay Setup Wizard** in Settings → **General** and step through all 7 FTUE screens cleanly.
  - Verify `--demo` created **zero** files in `%LOCALAPPDATA%\WoozyMail`.

- [ ] **3. Native Google OAuth, Outlook & IMAP Credential Manager Round-Trip**
  - Launch live mode (`npx electron .`), open **Settings → Accounts**, test **Continue with Google** (verifying WinSock2 loopback `127.0.0.1` callback opens `https://accounts.google.com`), IMAP/SMTP, and (if available) Outlook Device-Code sign-in.
  - Run `cmdkey /list` in PowerShell and verify generic credentials exist under:
    - `com.woozy.mail.google:<email>` (Google Gmail & Calendar refresh token)
    - `com.woozy.mail.google-gemini:<email>` (if Gemini Google OAuth connected)
    - `Woozy Mail IMAP:<email>` (IMAP app password)
    - `com.woozy.mail.outlook:<email>` (Outlook refresh token, chunked `#1..#N` if > 2,560 bytes)
    - `Woozy Mail AI:<providerId>` (AI API keys)
  - Inspect `%LOCALAPPDATA%\WoozyMail\accounts.json`, `ai-connections.json`, and logs: confirm **zero** passwords, API keys, refresh tokens, or `device_code` strings appear anywhere on disk.
  - Restart Woozy Mail, verify automatic reconnect, then remove a test account and confirm `cmdkey /list` removed its entry (and any `#1..#N` chunks).

- [ ] **4. SChannel IMAP/SMTP TLS 1.2+ Against a Real Mailbox**
  - Connect a real IMAP/SMTP mailbox (direct TLS `993`/`465` and/or STARTTLS `143`/`587`).
  - Verify inbox fetch, HTML body display (remote images blocked by default; "Load images" reveals them), sending a reply to yourself (Undo-send hold + Cancel, then let a second send complete), and Archive → Unarchive without deletion.
  - Negative TLS test: point **Test Connection** at a self-signed or expired TLS endpoint and confirm SChannel/CryptoAPI strictly refuses with **no** "accept anyway" button.

- [ ] **5. NTFS `:Zone.Identifier` Mark-of-the-Web (MOTW) Attachment Check**
  - Save an email attachment to an NTFS folder (`Downloads`) and verify:
    ```powershell
    Get-Content -Path "$env:USERPROFILE\Downloads\<filename>" -Stream Zone.Identifier
    ```
    outputs `[ZoneTransfer]` and `ZoneId=3`.
  - Verify Windows Properties shows the "Unblock" notice, dangerous extensions (`.exe`, `.bat`, `.ps1`) are blocked/warned, and reserved names (`CON.pdf`) sanitize to `_CON.pdf`.

- [ ] **6. Multi-Provider AI Connections, Two-Role Routing & Writing Tools**
  - Open **Settings → AI & Connections**, test at least one direct API or local Ollama/LM Studio connection via **Test Connection**, assign Scanner & Writer roles, and confirm `AIConnectionHealth` surfaces clear alerts on an invalid key without silently downgrading an explicit writer.
  - In Compose / Reply, test **AI Writer Picker** (confirming sorter-only Jev is excluded), **Writing Tone Chips**, and **Undo rewrite**.

- [ ] **7. `Alt+Space` Global Hotkey & Transparent Floating Woozy To-Do Bar Pill**
  - Confirm frameless transparent always-on-top compact pill (`320×48`, `skipTaskbar: true`) with zero opaque backing box on Windows 11.
  - Focus another app and press **`Alt+Space`** to toggle the expanded panel (`440×580`), test Smart Capture, Tick/Undo, Today/Later lanes, subtasks, Daily Sticky Journal, and 5 anchors across 125%/150% DPI scaling.

- [ ] **8. Windows Desktop Wallpaper, System Tray, Sleep/Resume & Clean Teardown**
  - Enable **Use desktop wallpaper** and verify `reg.exe` / `TranscodedWallpaper` loads with zero console flash.
  - Close (`×`) to System Tray, verify all tray menu items, test sleep/resume recovery, and click **Quit Woozy Mail** — confirm both `Woozy Mail.exe` and `WoozyMailBridge.exe` exit cleanly within 6 seconds in Task Manager.

- [ ] **9. NSIS Installer & Portable ZIP on a Clean Windows Machine (or Windows Sandbox)**
  - Run `WoozyMail-Setup-0.14.3-x64.exe` inside **Windows Sandbox** (no Swift or Node.js installed).
  - Verify `WoozyMailBridge.exe` launches cleanly using only the bundled Swift runtime DLLs in `resources\bin\` (zero missing-DLL popups; note clean machines may require standard Microsoft Visual C++ 2015–2022 Redistributable if `vcruntime140.dll` is absent).
  - Uninstall via Windows **Installed Apps** and confirm `%LOCALAPPDATA%\WoozyMail` user data is preserved (`deleteAppDataOnUninstall: false`).

---

## 6. Related Documentation & Audit Specifications

- [`docs/windows/MAC-TO-WINDOWS-SYNC.md`](MAC-TO-WINDOWS-SYNC.md) — Permanent Mac-to-Windows Parity Engine, version lockstep, CI & unified release guide
- [`docs/windows/audit-core-storage.md`](audit-core-storage.md) — `WoozyMailCore`, `WoozyMailService`, `WoozyTodoCore`
- [`docs/windows/audit-providers-security.md`](audit-providers-security.md) — Gmail, Outlook, IMAP/SMTP, Calendar, Events, Todo & Win32 security primitives
- [`docs/windows/audit-ai-engine.md`](audit-ai-engine.md) — `WoozyMailClaude`, `WoozyMailLocal`, loopback OpenAI-compatible local AI & plain-mail fallback
- [`docs/windows/audit-bridge-protocol.md`](audit-bridge-protocol.md) — `WoozyMailBridge` NDJSON JSON-RPC 2.0 protocol specification
- [`docs/windows/audit-ui-screens.md`](audit-ui-screens.md) — Main window shell, 4 places, modals, keyboard shortcuts & To-Do Bar UX
- [`docs/windows/audit-themes-design.md`](audit-themes-design.md) — `MailInk` 5-step pipeline, WCAG contrast invariants & all 20 themes
