<!-- Windows port feasibility verdict, architecture, target-by-target & feature-by-feature status matrix, local Windows build guide, known caveats, and first-boot Windows 11 runtime smoke-test checklist. -->
# Woozy Mail for Windows — Port Status & Build Guide

> **Branch:** `feat/windows-port` (baseline `0.10.0`)  
> **Target Platforms:** Windows 10 (1809+) & Windows 11 (x64) — with 100% macOS 26 build & runtime compatibility preserved  
> **Contract & Security Compliance:** Strictly adheres to [`CONTRACT.md`](../../CONTRACT.md) and [`SECURITY.md`](../../SECURITY.md)

---

## 1. Feasibility Verdict & Architecture

### Verdict: **GO — Implementation Complete & Cross-Platform Verified on macOS; Pending Live Windows 11 Build & Smoke Pass**

Porting Woozy Mail and the floating Woozy To-Do Bar to Windows is **fully feasible and architecturally complete** on `feat/windows-port`:

- **Shared Swift 6.2 Backend Core (12 Library Targets + 2 C Shims):** Every domain target (`WoozyGeometry`, `WoozyMailCore` through `WoozyTodoCore`) now isolates Apple-only frameworks (`CoreGraphics`, `CoreServices`, `Security`, `CryptoKit`, `UniformTypeIdentifiers`, `FoundationModels`, Darwin/POSIX syscalls) behind `#if os(Windows)` / `#if canImport(...)` guards with native Win32/WinSDK implementations (`Advapi32`, `Ws2_32`, `Secur32`, `Crypt32`), a consolidated `WoozyGeometry` target re-exported by both `WoozyMailCore` and `WoozyTodoCore` (one canonical `CG*` identity when `CoreGraphics` is absent), native Win32 `CreateProcessW` with `CREATE_NO_WINDOW` in `Shell.swift` (eliminating background console-window flashes), a thin `CWinSecurity` umbrella header target exposing Windows SSPI/SChannel (`SECURITY_WIN32`), CryptoAPI, WinCred, SDDL, and WinSock2 headers cleanly to Swift, and a vendored public-domain `CSQLite` amalgamation target compiled with `-DSQLITE_ENABLE_FTS5` and `-DSQLITE_THREADSAFE=1` on Windows/Linux (zero external SwiftPM packages on Windows or macOS beyond macOS-only Sparkle).
- **Headless JSON-RPC Daemon (`WoozyMailBridge`):** Exposes all mail, calendar, task, project, flow-layout, account, settings, and voice-profile operations over newline-delimited JSON-RPC 2.0 on `stdin`/`stdout` (73 active RPC methods, 2 explicit safety-refusal methods, `$/cancelRequest`, and 4 push notifications), using non-accumulating OS pipe reads (`ReadFile` + `_setmode(..., _O_BINARY)` on Windows, POSIX `read()` on macOS/Unix) for immediate interactive RPC dispatch while `stdin` stays open, unified `LocalModelEngine.supportsLocalAI` detection (`WOOZY_LOCAL_AI_URL` / `local-ai.json` / loopback Ollama), zero-disk-write `--demo` mode, and live `%LOCALAPPDATA%\WoozyMail` storage.
- **Windows Desktop Shell & Floating To-Do Bar (`windows/`):** A hardened Electron 33 + React 18 + TypeScript 5.7 desktop shell (`contextIsolation: true`, `nodeIntegration: false`, `sandbox: true`, strict CSP without `data:` in `frame-src`, exact `file://` & origin navigation guards, `will-frame-navigate` enforcement, main-process attachment path containment, multi-size `windows/resources/icon.ico` + `tray-icon.png`, and hardened `EmailHtmlFrame` sanitization) implements all 4 places (Home, Mail, Calendar, Tasks), all 20 themes with the exact 5-step `MailInk` WCAG ≥ 4.5:1 contrast pipeline, 8-tab Settings, Mail Accounts, Compose/Reply, Command Bar, sandboxed email HTML viewing, and the separate frameless transparent Woozy To-Do Bar (`Alt+Space`).
- **What Is Verified vs. Remaining:** Cross-platform Swift backend logic, all 12 backend Swift test targets, `clang` CSQLite FTS5 compilation, `WoozyMailBridge` live interactive JSON-RPC round-trips (`WoozyMailCheck`: **17/17 checks passed** + live 73-RPC Electron ↔ Swift Bridge parity), the full Electron/React frontend (`npm run typecheck`, Vitest **19/19 test files — 246/246 tests passed**, `npm run build` with zero chunk warnings), and a repeatable live Electron + compiled Swift `WoozyMailBridge --demo` E2E suite (`windows/scripts/e2e-electron-smoke.py`: **16/16 assertions passed**, zero console/page/RPC errors, 15 full-resolution screenshots visually inspected and polished across Home, Mail, Reply, Compose, Calendar, EventFormCard, Tasks Tree Horizontal/Vertical, Tasks Board, Settings Appearance, Noir, Bento, Neubrutal, Command Bar, and Floating To-Do Bar) are all verified green on macOS. All Round 1 & Round 2 audit, WinSDK/Swift-Windows, security, and visual-design review findings have been resolved. Live MSVC/Swift-on-Windows compilation, Win32 API runtime paths (Credential Manager, SChannel, NTFS `:Zone.Identifier`, `Alt+Space`, `reg.exe` wallpaper, NSIS packaging) have **not yet executed on a live Windows 10/11 host** because GitHub Actions is currently billing-locked on `SikeGottem/woozy-mail` (see [Section 3](#3-github-actions-billing-lock--local-windows-build-guide)).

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
|  | - Home / Mail / Calendar / Tasks + 8-tab Set |   | - 5 display-clamped anchors + Alt+Space  |  |
|  | - Sandboxed EmailHtmlFrame + Link Inspector  |   | - Smart Capture + Daily Sticky Journal   |  |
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
|  +----------------------------------------------+----------------------------------------------+  |
|                                                 |                                                 |
|            stdin  (NDJSON JSON-RPC 2.0 requests, <= 16 MiB, $/cancelRequest)   |                  |
|            stdout (NDJSON JSON-RPC 2.0 responses + 4 push notifications)       v                  |
|            stderr (secret-scrubbed single-line diagnostics ring buffer)                           |
|  +---------------------------------------------------------------------------------------------+  |
|  | WoozyMailBridge.exe (Sources/WoozyMailBridge/) — Headless Swift 6.2 Actor Daemon            |  |
|  | - BridgeServer actor: 73 RPC methods + 2 safety refusals (mail.delete/trash -> -32022)      |  |
|  | - Push events       : mail.updated, calendar.updated, tasks.updated, status.changed         |  |
|  | - SettingsStore     : Atomic owner-only DACL JSON under %LOCALAPPDATA%\WoozyMail (or --demo)|  |
|  +----------------------------------------------+----------------------------------------------+  |
|                                                 |                                                 |
|  +----------------------------------------------v----------------------------------------------+  |
|  | Shared Cross-Platform Swift Core (11 Library Targets + WoozyMailCheck.exe)                  |  |
|  |                                                                                             |  |
|  |  [Core & Storage]            [Mail / Calendar / Events]      [AI & Tasks]                   |  |
|  |  - WoozyMailCore             - WoozyMailGmail (gog.exe)      - WoozyMailClaude (zero-tools) |  |
|  |    ProcessRunner, Tool.find, - WoozyMailOutlook (Graph API + - WoozyMailLocal               |  |
|  |    PlatformPaths, FlowLayout   chunked Win32 CredManager)      (127.0.0.1 OpenAI-compatible:|  |
|  |    Quarantine (NTFS MOTW)    - WoozyMailIMAP (WinSock2 +       Ollama / Foundry Local /     |  |
|  |  - WoozyMailService            SChannel TLS 1.2+ & CryptoAPI   LM Studio; or offline plain) |  |
|  |    LiveMailService, SQLite,    + Win32 CredManager)          - WoozyMailTodo                |  |
|  |    FTS5, PortableSHA256      - WoozyMailCalendar (gog.exe)     (woozyctl or direct SQLite)  |  |
|  |  - WoozyTodoCore             - WoozyMailEvents (Winsock DNS                                 |  |
|  |    TodoDatabase, ProjectStore  SSRF policy + FoundationNet)                                 |  |
|  |    CreateMutexW, LockFileEx                                                                 |  |
|  +----------------------------------------------+----------------------------------------------+  |
|                                                 |                                                 |
|       OS Services & Optional External Tools (invoked strictly via argument arrays, zero shell)    |
|  +---------------------------------------------------------------------------------------------+  |
|  | Win32 Credential Manager (Advapi32) | SChannel + CryptoAPI (Secur32/Crypt32) | WinSock2     |  |
|  | NTFS :Zone.Identifier ADS | Vendored SQLite3 w/ FTS5 (CSQLite) + CWinSecurity               |  |
|  | gog.exe (Gmail & Calendar) | Optional: claude.exe / node.exe+cli.js | Optional: Ollama/Local|  |
|  +---------------------------------------------------------------------------------------------+  |
+---------------------------------------------------------------------------------------------------+
```

### Non-Negotiable Contract & Security Invariants Preserved

| Invariant (`CONTRACT.md` / `SECURITY.md`) | Windows Port Implementation |
|---|---|
| **Explicit user action only** | No timer, sync, or AI call ever sends, archives, deletes, creates, or completes a task; only explicit user-created Scheduled Sends dispatch on schedule (saving `"sending"` state before calling the provider). |
| **Never delete mail** | No delete mail UI button or shortcut exists anywhere; `WoozyMailBridge` explicitly refuses `mail.delete` and `mail.trash` with JSON-RPC error `-32022` (`SAFETY_VIOLATION`). Archive uses Gmail label removal, Graph Move, or IMAP `UID MOVE` / `UIDPLUS`. |
| **Untrusted email data & zero-tool AI** | Claude CLI enforces `--tools "" --strict-mcp-config --safe-mode --disable-slash-commands --no-session-persistence` and validates `system:init` (`tools == []`, `mcp_servers == []`); `OpenAICompatibleLocalModel` sends zero tools, validates strict JSON schemas, and restricts endpoints to loopback `127.0.0.1`/`::1` unless remote HTTPS is explicitly opted in. |
| **Argument arrays only (zero shell strings)** | Swift `ProcessRunner`, Electron `BridgeHost` (`spawn`), and `windowsPlatform.ts` (`execFile('reg.exe', ...)`) strictly pass argument arrays. On Windows, npm `claude.cmd` shims are parsed and launched directly as `node.exe <cli.js>` — never `cmd.exe /c` (mitigating BatBadBut / CVE-2024-24576). |
| **No plaintext secrets** | IMAP app passwords and Outlook refresh tokens live exclusively in Windows Credential Manager (DPAPI, `CRED_PERSIST_LOCAL_MACHINE`); Outlook chunks Entra tokens > 2,560 bytes across `WZM1:<count>` + `#1..#N` entries. `accounts.json` strips any stray `"password"` key, private files use owner-only Windows SDDL DACLs (`D:P(A;;FA;;;<SID>)(A;;FA;;;SY)`), and logs/errors pass through secret scrubbers in both Swift and Electron. |
| **Strict TLS 1.2+ & OS trust store** | `SecureConnection+Windows.swift` disables SSLv2/SSLv3/TLS 1.0/TLS 1.1 via SChannel `SCH_CREDENTIALS` (with Windows 10 `SCHANNEL_CRED` fallback) and verifies chains against the Windows root store + non-empty server hostname via `CertGetCertificateChain` / `CertVerifyCertificateChainPolicy(CERT_CHAIN_POLICY_SSL)` with `fdwChecks = 0` (re-invoking SSL policy with `CERT_CHAIN_POLICY_IGNORE_ALL_REV_UNKNOWN_FLAGS` on offline revocation so hostname/EKU/expiry/root checks always execute; no "accept anyway"). |
| **Attachment quarantine** | Every downloaded/saved email attachment receives Windows NTFS Mark-of-the-Web (`:Zone.Identifier` ADS with `[ZoneTransfer]\r\nZoneId=3`, rejecting embedded ADS colons), filenames neutralize Windows forbidden chars and DOS device names (`CON`, `NUL`, `PRN`, `AUX`, `COM1–9`, `LPT1–9`), and Electron enforces main-process path containment (only paths approved via `mail.attachment` or inside `woozy-mail-attachments`) while strictly blocking dangerous executable extensions (`.exe`, `.bat`, `.cmd`, `.ps1`, `.msi`, etc.) from renderer IPC. |

---

## 2. Target-by-Target & Feature-by-Feature Status Matrix

### 2.1 Target-by-Target Matrix (`Package.swift` & `windows/`)

| Target / Module | Role | Windows Implementation Highlights | macOS Verification | Windows 11 Status |
|---|---|---|---|---|
| `WoozyMailCore` | Shared models, `ProcessRunner`, `Tool.find`, `FlowLayout`/`FlowGeometry`, `BodyHTML`, `Quarantine`, `Log` | `PlatformPaths.swift` (`nativeFilePath` fixing Swift 6 `/C:/` quirk, `%USERPROFILE%`, case-insensitive env); `@_exported import WoozyGeometry` (unified `CG*` shims); `Quarantine.swift` (Win32 `CreateFileW` `:Zone.Identifier` ADS); `MailTools.swift` (DOS reserved filename neutralization); `Shell.swift` (Windows `Path`/`;` merge, `.exe` preference, `WindowsBatchShim` → `node.exe`, native Win32 `CreateProcessW` with `CREATE_NO_WINDOW` + `CancelSynchronousIo` pipe threads); `BodyHTML.swift` (`Segoe UI` fallback) | Verified (`WoozyMailCheck` Core 5/5 PASS; macOS build intact) | **Needs Windows compile & runtime check** (verify `:Zone.Identifier` on NTFS & `CreateProcessW` silent polling) |
| `WoozyMailService` | `LiveMailService`, `MailStore` (SQLite + FTS5 + SHA-256 HTML dedup), local search | Vendored `CSQLite` target compiled with `SQLITE_ENABLE_FTS5` + defensive `supportsFTS5` guard in `MailStore`; `PortablePath.fileSystemPath`; pure-Swift RFC 6234 `PortableSHA256.swift` (used when `CryptoKit` unavailable, tested bit-for-bit against CryptoKit on macOS) | Verified (`WoozyMailCheck` Service 2/2 PASS; `PortableSHA256Tests` + `clang` FTS5 compile check PASS) | **Needs Windows compile & runtime check** |
| `WoozyTodoCore` | SQLite task/project DB, `ProjectStore`, `SmartCapture`, `StickyNote`, `StickyJournal`, `InstanceLock`, `Engine` | `PlatformPaths.swift` (portable `fileSize` avoiding `NSNumber` bridging traps) + `@_exported import WoozyGeometry`; `CSQLite` linkage; `InstanceLock.swift` (`CreateMutexW` `Local\woozy-todo-<hash>`); `StickyNote.swift` (`GetFileInformationByHandle` stamp, `MoveFileExW(MOVEFILE_REPLACE_EXISTING)`, `LockFileEx`); `Engine.swift` (Win32 Python lookup skipping 0-byte `WindowsApps` Store stubs, local drive-letter brief script validation) | Verified (`WoozyMailCheck` TodoCore 3/3 PASS; `PlatformPortabilityTests` added) | **Needs Windows compile & runtime check** (`CreateMutexW`, `LockFileEx`, `MoveFileExW`) |
| `WoozyMailGmail` | Gmail provider via `gog` CLI | Resolves `gog.exe` via Windows `Tool.find` (no hardcoded Homebrew path), `nativeFilePath` for `--out=`/`--attach=`, Windows network error matching | Verified (`WindowsPortabilityTests` added) | **Needs live Windows `gog.exe` test** |
| `WoozyMailOutlook` | Outlook Graph API + OAuth2 Device Code | `Advapi32` linked; `TokenStore.swift` implements `WindowsCredentialTokenStore` with zero-file `CredentialChunking` (`WZM1:` + 2048B chunks for Entra tokens > 2560B); `HTTP.swift` imports `FoundationNetworking` + async `dataTask` continuation bridge | Verified (`WindowsPortabilityTests` added, chunking logic verified cross-platform) | **Needs live Windows CredManager & Graph test** |
| `WoozyMailIMAP` | Direct IMAP/SMTP mail provider | Links `Advapi32`, `Ws2_32`, `Secur32`, `Crypt32`; `SecureConnection+Windows.swift` (1,236 lines: WinSock2 + SChannel TLS 1.2/1.3 + CryptoAPI `CertVerifyCertificateChainPolicy`); `PasswordStore.swift` (`WindowsCredentialPasswordStore`); `IMAPAccounts.swift` (owner-only SDDL DACL + `MoveFileExW`); `OutgoingMessage.swift` (`PortableMIME` extension table replacing `UniformTypeIdentifiers`); `MIME.swift` (Win32 charset fallback) | Verified (`WoozyMailCheck` IMAP 3/3 PASS; `PortableMIMETests` added) | **Needs live Windows SChannel & CredManager test** |
| `WoozyMailCalendar` | Google Calendar via `gog` + cache | Links `Advapi32`; Windows `gog.exe` resolution; owner-only DACL atomic `CalendarCacheFile` writes; portable JSON number casts | Verified (`WindowsPortabilityTests` added) | **Needs live Windows `gog.exe` calendar test** |
| `WoozyMailEvents` | Safe HTTPS event page reader (SSRF protection) | Links `Ws2_32`; `FoundationNetworking` import; `WSAStartup` + Winsock `getaddrinfo` + `inet_pton` (`IN_ADDR`/`IN6_ADDR`) in `AddressPolicy.swift` / `PageFetching.swift`; portable charset decoding | Verified (`WindowsPortabilityTests` added) | **Needs Windows Winsock DNS/HTTPS test** |
| `WoozyMailTodo` | `WoozyTodoBridge` (`woozyctl`) & `DatabaseProjects` (direct SQLite) | Portable JSON booleans/numbers (no `CFGetTypeID`), Windows `python.exe` discovery skipping Store alias stubs, `TodoPlatformPaths` | Verified (macOS tests green) | **Needs Windows SQLite & optional `woozyctl` test** |
| `WoozyMailClaude` | Zero-tool Claude CLI `BriefEngine` | `ClaudeCall.swift` / `ClaudeCLIEngine.swift`: Windows `claude.exe` discovery (`Path`, `%USERPROFILE%\.local\bin`, WinGet, Scoop, Chocolatey, npm), direct `node.exe <cli.js>` resolution for `claude.cmd` (zero `cmd.exe`), clean Windows env allow-list, UTF-8 BOM stripping | Verified (`WindowsClaudeTests` added) | **Needs live Windows `claude.exe` / `claude.cmd` test** |
| `WoozyMailLocal` | On-device / local AI `BriefEngine` & `ProjectPlanner` | `#if canImport(FoundationModels)` guards Apple Intelligence; new `OpenAICompatibleLocalModel.swift` (1,354 lines: validated loopback `127.0.0.1` HTTP for Ollama / Foundry Local / LM Studio / `llama.cpp`, non-blocking TTL availability cache, strict JSON schema + fallback, zero tools); `UnavailableLocalModel`; `PreferredEngine` Windows status routing & plain-mail fallback | Verified (`OpenAICompatibleLocalModelTests` added) | **Needs live Windows Ollama / Foundry Local test** |
| `WoozyMailBridge` | Cross-platform JSON-RPC 2.0 stdio daemon (`WoozyMailBridge.exe`) | Links `Advapi32`; 9 files (~6,771 LOC): 73 active RPC methods + 2 safety refusals + 4 push events, unified `LocalModelEngine.supportsLocalAI` capability detection in `system.hello`, `SettingsStore` with owner-only Windows DACLs, `--demo` + live mode (`%LOCALAPPDATA%\WoozyMail`), graceful 5s send-drain shutdown | Verified (`WoozyMailCheck` Bridge 4/4 PASS; `WoozyMailBridgeTests` + live Electron ↔ Swift 73-RPC E2E PASS) | **Needs Windows compile & Electron spawn test** |
| `WoozyMailCheck` | Standalone cross-platform backend verification binary | Exercises Core (5), Service SQLite/FTS5/SHA256 (2), TodoCore (3), IMAP (3), and live subprocess `WoozyMailBridge --demo` JSON-RPC round-trip (4) | **Verified: 17/17 PASS** on macOS | **Run first on Windows** (`WoozyMailCheck.exe`) |
| `WoozyMail` & `WoozyTodo` | Native macOS SwiftUI Mail app & Floating To-Do Bar | Strictly `#if os(macOS)` in `Package.swift`; Sparkle `2.10.1` & Carbon kept macOS-only | Unchanged & preserved on macOS | N/A (macOS-only targets) |
| `windows/electron/` | Electron 33 Main Process & Preload (6 TS modules) | `main.ts`, `bridgeHost.ts` (startup race queuing, client cancel, clean handshake teardown), `todoBarWindow.ts`, `windowsPlatform.ts` (exact navigation guard, attachment containment, ADS validation), `preload.ts`, `ipcTypes.ts`; strict CSP (`frame-src 'self'`), `will-frame-navigate`, System Tray + multi-size `windows/resources/icon.ico` & `tray-icon.png`, `Alt+Space` global shortcut, `reg.exe` wallpaper, NTFS MOTW ADS, Mica/Acrylic helper, `electron-builder.yml` (NSIS + ZIP) | **Verified:** `tsc --noEmit` 0 errors; Vitest **4/4 Electron test files (37 tests) PASS** (incl. `appIcons.test.ts` + live interactive `WoozyMailBridge` stdio tests); `esbuild` bundle PASS | **Needs live Windows 11 Electron + NSIS test** |
| `windows/src/` | React 18 + TS Desktop UI & Floating To-Do Bar (93 source files) | Full 4-place UI (`Home`, `Mail`, `Calendar`, `Tasks`), 20-theme `ThemeProvider`, 8-tab `SettingsModal`, `MailAccountsPanel`, `ComposeModal`/`ReplyPane`, `CommandBar`, `ShortcutsSheet`, hardened `EmailHtmlFrame`, `TodoBarApp` (`todobar.html`), `BridgeClient` + demo fallback | **Verified:** `tsc --noEmit` 0 errors; Vitest **15/15 renderer test files (209 tests) PASS** (**19/19 files — 246/246 total**); `vite build` PASS (0 chunk warnings); live Electron E2E **16/16 assertions + 15 screenshots visually verified** | **Needs live Windows 11 visual, DPI & hotkey QA** |
| `.github/workflows/windows.yml` & `Scripts/build-windows.ps1` | Windows CI & Local 1-command build/test/package pipeline | Builds all 11 libs + `WoozyMailBridge.exe` + `WoozyMailCheck.exe`, runs `swift test` + `WoozyMailCheck.exe`, bundles Swift runtime DLLs into `windows\resources\bin\`, runs `npm ci`/typecheck/test/build + `electron-builder --win --publish never` | Reviewed & syntax-checked | **GitHub Actions blocked by billing lock; run `build-windows.ps1` locally on Windows** |

### 2.2 Feature-by-Feature Parity Matrix

| Feature Area | Implemented | Verified on macOS | Needs Live Windows 11 Verification |
|---|---|---|---|
| **Home Dashboard** (Today summary, Next event, up to 6 Needs-You cards, Calendar/Projects/To-Do columns, Wallpaper/Picture backdrop) | Yes (`HomeScreen.tsx`, `home.snapshot`) | Yes (Vitest + Live Electron ↔ Swift E2E + visual screenshot QA) | `reg.exe` / `TranscodedWallpaper` read & `WM_ACTIVATE` reload |
| **Mail Inbox & Reading Pane** (3-pane wide + 2-pane + compact `<760px`, 5 resizable pane dividers, Today strip, 8 filter tabs, progressive remote search, Undo-send hold, Snooze, Follow-ups, Sender rules, Archive-only) | Yes (`MailScreen.tsx`, `InboxPane.tsx`, `ReadingPane.tsx`, `TodayStrip.tsx`) | Yes (Vitest + `WoozyMailCheck` + Live Electron ↔ Swift E2E Archive/Undo round-trip + screenshot QA) | Live Gmail (`gog.exe`), Outlook Graph, and SChannel IMAP/SMTP sync & send |
| **Sandboxed HTML Email Viewer** (strict CSP iframe, white card invariant, remote images blocked by default with zero broken-image glyphs, 1×1 tracking pixel removal, plain-text toggle, safe link inspection banner) | Yes (`EmailHtmlFrame.tsx`, `htmlSanitizer.ts`, `BodyHTML.swift`) | Yes (Vitest + `WoozyMailCheck` + Live Electron E2E + screenshot QA) | External link launch (`https:`/`http:`/`mailto:` only) into default Windows browser |
| **Compose, Inline Reply & Scheduled Sends** (AI draft reply + quick adjust, attachment picker, Send Later popover, Scheduled list with edit/cancel/retry, local draft persistence) | Yes (`ComposeModal.tsx`, `ReplyPane.tsx`, `ScheduledListView.tsx`, `SendLaterPopover.tsx`) | Yes (Vitest + Live Electron ↔ Swift E2E direction-chip draft & Compose modal QA) | Native Windows file open/save dialogs & scheduled dispatch across sleep/wake |
| **Accounts Setup (Gmail / Outlook / IMAP)** (Gmail `gog` onboarding, Outlook Device-Code OAuth flow, IMAP/SMTP provider auto-detect + OAuth-only domain guard + Test Connection + Add) | Yes (`MailAccountsPanel.tsx`, `BridgeServer` account RPCs) | Yes (Vitest + unit tests) | Win32 Credential Manager persistence (`cmdkey /list`), Outlook >2560B chunked token, SChannel TLS |
| **Attachments & Quarantine** (Fetch, Save As, Save All, Reveal in Explorer, Safe Open) | Yes (`Quarantine.swift`, `MailTools.swift`, `windowsPlatform.ts`) | Yes (`WoozyMailCheck` + Vitest) | NTFS `:Zone.Identifier` (`ZoneId=3`) stream check & executable warning gate |
| **AI Briefs, Drafts & Plain-Mail Fallback** (Claude CLI zero-tools, Ollama/Foundry Local/LM Studio over `127.0.0.1`, graceful plain-mail mode when neither is configured) | Yes (`WoozyMailClaude`, `WoozyMailLocal`, `PreferredEngine`) | Yes (Unit tests + `OpenAICompatibleLocalModelTests` + unified `system.hello` `localAi` detection) | Live `claude.exe` / `claude.cmd` (`node.exe`) & local Ollama / Foundry Local inference |
| **Calendar** (Week 7-day / narrow 3-day TimeGrid with clean hour-snap & cascading overlap layout, MonthGrid, Mini Month, Calendar Sets, beside-block EventFormCard 3-group create/edit/delete, Free Times finder, Invite RSVP) | Yes (`CalendarScreen.tsx`, `TimeGridView.tsx`, `MonthGridView.tsx`, `EventFormCard.tsx`, `FreeTimesModal.tsx`) | Yes (Vitest + `WoozyMailCheck` + Live Electron ↔ Swift E2E create/delete round-trip + screenshot QA) | Live Google Calendar refresh & write via `gog.exe` |
| **Tasks & Projects** (Horizontal & Vertical Tree DAG via `FlowLayout`/`FlowGeometry` with clipped edge fades & pan cues, Board, Table, ProjectsColumn, StepPopover, ProjectSheetModal, Smart Capture date parsing, Undo, SQLite + optional `woozyctl`) | Yes (`TasksScreen.tsx`, `ProjectTreeView.tsx`, `ProjectBoardView.tsx`, `ProjectTableView.tsx`, `WoozyTodoCore`) | Yes (Vitest + `WoozyMailCheck` + Live Electron ↔ Swift E2E Tree/Vertical/Board + screenshot QA) | Standalone SQLite (`%LOCALAPPDATA%\WoozyMail\woozy.db`) & Windows file locks |
| **Floating Woozy To-Do Bar** (Transparent always-on-top pill ↔ panel, `Alt+Space` global shortcut, 5 anchors, Smart Capture, Today/Later lanes, 1-level subtask nesting, collapsible Daily Sticky Journal) | Yes (`todoBarWindow.ts`, `todobar.html`, `TodoBarApp.tsx`) | Yes (Vitest + Live Electron ↔ Swift E2E shared-bridge Smart Capture/Tick/Undo/Sticky Journal + screenshot QA) | Windows transparency, DWM rendering, `Alt+Space` conflict handling, multi-monitor DPI |
| **Design System & All 20 Themes** (10 Core/Colour + 10 Style/Signature themes, 5-step `MailInk` resolution, Visual Look & Craft pickers, Increase Contrast, WCAG ≥ 4.5:1) | Yes (`windows/src/theme/*`, `AppearanceTab.tsx`) | **Yes: 76/76 contrast & token tests + Live Electron theme switching & visual QA (Classic, Noir, Bento, Neubrutal, Settings 20-tile picker)** | Live ClearType / Segoe UI Variable rendering & Windows High Contrast / Dark Mode sync |
| **Windows Shell Integration** (Frameless 36px TitleBar, Win11 caption controls, multi-size `icon.ico` + `tray-icon.png`, System Tray hide-on-close, `powerMonitor`, Launch at Login, Print/PDF, NSIS + ZIP packaging) | Yes (`main.ts`, `TitleBar.tsx`, `windows/resources/icon.ico`, `electron-builder.yml`) | Verified (Vitest `appIcons.test.ts` + Live Electron E2E + bundle build) | Snap Layouts, tray behavior, sleep/resume flush, NSIS clean-PC install |

### 2.3 Known Caveats & Round 2 Resolved Watch Items (Honest Engineering Notes)

**Resolved in Round 2 (Verified Green on macOS):**
1. **`system.hello` `localAi` Env-Var Alignment (Resolved):** `BridgeServer.handleSystemHello` now delegates directly to `LocalModelEngine.supportsLocalAI(environment:homeDir:)`, aligning capability reporting with `WOOZY_LOCAL_AI_URL`, `local-ai.json`, and loopback Ollama auto-probing.
2. **Unified Cross-Platform Geometry Target (Resolved):** Consolidated the duplicate `PlatformGeometry` shims into a single `WoozyGeometry` target (`@_exported import WoozyGeometry` in `WoozyMailCore` and `WoozyTodoCore`) so there is zero `CG*` symbol ambiguity when importing both modules on Windows/Linux.
3. **Zero Console-Window Flash on Background Subprocesses (Resolved):** `Sources/WoozyMailCore/Shell.swift` now launches Windows child processes via native Win32 `CreateProcessW` with `CREATE_NO_WINDOW | CREATE_SUSPENDED | CREATE_UNICODE_ENVIRONMENT`.
4. **Multi-Size Windows App & Tray Icons (Resolved):** Added multi-size `windows/resources/icon.ico` (16/32/48/64/128/256px) and `windows/resources/tray-icon.png`, wired into `windows/electron-builder.yml` (app, installer, uninstaller, header, and extraResources) and `windows/electron/main.ts`, covered by `electron/__tests__/appIcons.test.ts`.
5. **73-RPC Live Electron ↔ Swift Bridge & Visual Polish QA (Resolved):** Verified full 73-RPC parity (`mail.delete`/`mail.trash` refused with `-32022`), fixed all 23 visual/craft issues identified across the 15 live Electron screenshots (Flow Tree SVG clipping & scroll cues, vertical `+` port layering, To-Do Bar sticky scroll-into-view & `Tick` in-progress rings, Calendar exact hour-snap, cascade threshold & beside-block `EventFormCard`, HTML email broken-image hiding & framing, Reply/Compose deduplication & blurred backdrops, Noir hairlines/monochrome dots/uppercase labels, NavRail single active Place hierarchy, Board elevation & alignment, Settings tile padding, and CommandBar human dates).

**Remaining Non-Blocking Shipping Items:**
1. **Live Windows 10/11 Host Run:** Execute `Scripts/build-windows.ps1` and the Section 4 smoke checklist on a physical/VM Windows 10/11 machine (currently blocked in CI only by the GitHub Actions billing lock on `SikeGottem/woozy-mail`).
2. **Code Signing & Windows Auto-Updates:** `build-windows.ps1` produces unsigned NSIS/ZIP artifacts (`--publish never`), so Windows SmartScreen will prompt on downloaded builds until Authenticode signing is configured. Sparkle (`2.10.1`) is macOS-only; Windows auto-updates (`electron-updater`) are not yet wired.

---

## 3. GitHub Actions Billing Lock & Local Windows Build Guide

### GitHub Actions Status on `SikeGottem/woozy-mail`

> **Important:** The repository includes a complete Windows CI workflow at [`.github/workflows/windows.yml`](../../.github/workflows/windows.yml) (`runs-on: windows-latest`, MSVC setup, Swift 6.2, Node 22, all 11 Swift library builds, all 12 Swift backend test targets, `WoozyMailCheck.exe`, Swift runtime DLL bundling, Electron typecheck/test/build, `electron-builder` NSIS/ZIP packaging, and artifact uploads).
>
> However, **GitHub Actions is currently blocked by an account billing lock on `SikeGottem/woozy-mail`**, preventing hosted `windows-latest` runners from executing until GitHub billing / Actions spending limits are cleared on the account.
>
> **You do not need GitHub Actions to build, test, or package Woozy Mail on Windows.** [`Scripts/build-windows.ps1`](../../Scripts/build-windows.ps1) runs the exact same end-to-end pipeline locally on any Windows 10/11 PC.

### Prerequisites (Windows 10 1809+ or Windows 11 x64)

#### Required for Building
1. **Visual Studio 2022 Build Tools** (or Visual Studio Community 2022) with the **Desktop development with C++** workload and **Windows 10/11 SDK** (required by the Swift Windows toolchain for linking and WinSDK headers).
2. **Swift 6.2+ for Windows:**
   ```powershell
   winget install --id Swift.Toolchain -e
   ```
   *(Or install from [swift.org/install/windows](https://www.swift.org/install/windows/). Open a **new** PowerShell terminal after installing so `swift` and `swiftc` are on `Path`, and verify with `swift --version`.)*
3. **Node.js 22 LTS (includes `npm`):**
   ```powershell
   winget install OpenJS.NodeJS.LTS
   ```
4. **Git for Windows:**
   ```powershell
   winget install Git.Git
   ```

#### Required / Optional at Runtime
- **`gog.exe` (required for Gmail & Google Calendar; not needed for `--demo`, Outlook, or IMAP/SMTP):** Place `gog.exe` on `Path` (or in `%USERPROFILE%\.local\bin\`, `%LOCALAPPDATA%\Microsoft\WinGet\Links\`, or Scoop/Chocolatey shims) and authenticate with `gog auth add <your-email>`.
- **Optional — Claude CLI (for AI briefs, reply drafts, & compose):**
  - Recommended native `.exe`: `winget install Anthropic.ClaudeCode` (or Anthropic's Windows `install.ps1` → `%USERPROFILE%\.local\bin\claude.exe`), then run `claude auth login`.
  - Global npm install (`npm install -g @anthropic-ai/claude-code` → `%APPDATA%\npm\claude.cmd`) is also supported safely: Woozy Mail resolves `claude.cmd` directly to `node.exe <cli.js>` without invoking `cmd.exe`.
- **Optional — Local OpenAI-Compatible AI (Ollama, Microsoft Foundry Local, LM Studio, or `llama.cpp`):**
  - **Ollama:** Start Ollama locally (`http://127.0.0.1:11434/v1`) and pull a model; Woozy Mail auto-probes loopback Ollama when no custom URL is set.
  - **Foundry Local / LM Studio / custom loopback server:** Set environment variables `WOOZY_LOCAL_AI_URL` (e.g. `http://127.0.0.1:5272/v1`) and `WOOZY_LOCAL_AI_MODEL`, **or** write non-secret config to `%USERPROFILE%\.woozy-mail\local-ai.json` (or `%WOOZY_MAIL_HOME%\local-ai.json`):
    ```json
    {
      "enabled": true,
      "url": "http://127.0.0.1:11434/v1",
      "model": "qwen2.5:7b"
    }
    ```
    *(Never put API keys in JSON files; if an endpoint requires a bearer token, pass it via `WOOZY_LOCAL_AI_API_KEY` in the environment. Non-loopback URLs are rejected unless `allowRemote: true` and `https://` are both set.)*
  - **No AI installed:** Completely supported — Woozy Mail automatically runs as a fast, calm plain mail/calendar/tasks client.

### Exact Local 3-Command Build Instructions

Open **PowerShell** on Windows 10/11 (inside a Visual Studio Developer PowerShell if `swift build` cannot locate MSVC/Windows SDK automatically) and run:

```powershell
git clone -b feat/windows-port https://github.com/SikeGottem/woozy-mail.git
cd woozy-mail
powershell -ExecutionPolicy Bypass -File .\Scripts\build-windows.ps1
```

#### What `Scripts/build-windows.ps1` Does Automatically
1. Verifies `swift`, `node`, and `npm` are on `Path`.
2. Compiles all **11 Swift backend libraries**, **`WoozyMailBridge.exe`**, and **`WoozyMailCheck.exe`** in Release configuration.
3. Runs all **12 Swift backend test targets** (`swift test`) and executes **`WoozyMailCheck.exe`** end-to-end.
4. Copies `WoozyMailBridge.exe` and all required Swift/ICU/Foundation/libcurl/zlib runtime DLLs into `windows\resources\bin\`.
5. Installs Electron/React dependencies (`npm ci`), runs `npm run typecheck`, `npm run test` (Vitest), and `npm run build` (Vite + esbuild).
6. Packages the Windows installer and portable archive via `npx electron-builder --win --publish never`.

#### Useful Script Flags & Launching

| Command | Purpose |
|---|---|
| `.\Scripts\build-windows.ps1 -Configuration Debug -SkipPackage` | Fast local dev loop (Debug Swift + tests + Electron build, no NSIS installer) |
| `.\Scripts\build-windows.ps1 -SkipElectron` | Build and verify only the Swift backend + `WoozyMailBridge.exe` + `WoozyMailCheck.exe` |
| `.\Scripts\build-windows.ps1 -SkipTests` | Build and package without re-running unit tests |
| `.\Scripts\build-windows.ps1 -Clean` | Wipe `.build` and `windows\resources\bin` before rebuilding |
| `cd windows; npx electron . --demo` | Launch immediately in offline `--demo` mode (zero disk writes, full sample inbox/calendar/tasks) |
| `cd windows; npx electron .` | Launch in live mode (`%LOCALAPPDATA%\WoozyMail`) |

#### Build Outputs
- **Bundled Bridge + Runtime DLLs:** `windows\resources\bin\WoozyMailBridge.exe` + `*.dll`
- **NSIS Installer (per-user, x64):** `windows\release\WoozyMail-Setup-0.10.0-x64.exe`
- **Portable ZIP (x64):** `windows\release\*.zip`

---

## 4. First-Boot Windows 11 Runtime Smoke-Test Checklist

Run this checklist in order on the first live Windows 10/11 machine after `Scripts/build-windows.ps1` completes:

- [ ] **1. Automated Swift Backend & FTS5 Verification**
  - Confirm `swift test` exits `0` across all 12 cross-platform backend targets.
  - Run `WoozyMailCheck.exe` and confirm **17/17 checks PASS** — specifically verify `[PASS] Service LiveMailService FTS5 search` (confirms vendored `CSQLite` has `ENABLE_FTS5`), `[PASS] Core Quarantine.mark + isMarked` (confirms Win32 `:Zone.Identifier` round-trip), `[PASS] TodoCore InstanceLock` (`CreateMutexW`), and all 4 `[PASS] Bridge` NDJSON checks including `mail.delete` refusal (`-32022`).

- [ ] **2. Demo Launch, Custom Titlebar & 20-Theme Visual QA**
  - Run `cd windows; npx electron . --demo`.
  - Verify frameless 36px custom titlebar drags smoothly, double-click maximizes/restores, Windows 11 Snap Layouts appear on Maximize hover, and all 4 places (`Home`, `Mail`, `Calendar`, `Tasks`) + 5 resizable pane dividers + compact `<760px` mode work.
  - Open Settings (`Ctrl+,`) → **Appearance**, switch across Light/Dark/Increase Contrast and signature themes (`Classic`, `Noir`, `Neubrutal`, `Blueprint`, `Swiss`, `Amber CRT`), confirm Segoe UI typography, clean contrast, and zero console errors.
  - Verify `--demo` created **zero** files in `%LOCALAPPDATA%\WoozyMail`.

- [ ] **3. Win32 Credential Manager Round-Trip (IMAP & Outlook)**
  - Launch live mode (`npx electron .`), open **Mail Accounts**, add an IMAP/SMTP account and (if available) complete an **Outlook Device-Code** sign-in.
  - Run `cmdkey /list` in PowerShell and verify generic credentials exist for:
    - `Woozy Mail IMAP:<email>` (IMAP app password)
    - `com.woozy.mail.outlook:<email>` (and `#1`, `#2`, ... chunk entries if Entra refresh token > 2,560 bytes)
  - Inspect `%LOCALAPPDATA%\WoozyMail\accounts.json` and logs: confirm **zero** passwords, access tokens, refresh tokens, or `device_code` strings appear anywhere on disk.
  - Restart Woozy Mail and verify the account reconnects automatically from Windows Credential Manager.
  - Remove the test account in **Mail Accounts** and re-run `cmdkey /list` to confirm the Credential Manager entry (and any `#1..#N` chunks) were cleanly deleted.

- [ ] **4. SChannel IMAP/SMTP TLS 1.2+ Against a Real Mailbox**
  - Connect a real IMAP/SMTP mailbox (test both direct TLS `993`/`465` and STARTTLS `143`/`587`, e.g. Fastmail or iCloud Mail app password).
  - Verify inbox fetch, HTML body display (remote images blocked by default; "Load images" reveals them), sending a reply to yourself (verify Undo-send hold countdown + Cancel, then let a second send complete), and Archive → Unarchive (verify message moves to Archive and back without deletion).
  - Negative TLS test: point **Test Connection** at a self-signed or expired TLS endpoint (or TLS 1.1 test server) and verify SChannel/CryptoAPI **strictly refuses** the connection with a plain error message and **no** "accept anyway" button.

- [ ] **5. NTFS `:Zone.Identifier` Mark-of-the-Web (MOTW) Attachment Check**
  - Fetch and save an attachment from an email (via Reading Pane download and Save As dialog) to an NTFS folder (e.g. `Downloads`).
  - Run in PowerShell:
    ```powershell
    Get-Content -Path "$env:USERPROFILE\Downloads\<filename>" -Stream Zone.Identifier
    ```
    Confirm output contains `[ZoneTransfer]` and `ZoneId=3`.
  - Verify Windows Properties dialog on the saved file shows the security "Unblock" notice (confirming OS SmartScreen/MOTW recognition).
  - Test a dangerous extension (e.g., `.bat` / `.ps1` / `.exe`) and verify the UI warns before opening; verify reserved names like `CON.pdf` sanitize to `_CON.pdf`.

- [ ] **6. `Alt+Space` Global Hotkey & Transparent Floating Woozy To-Do Bar Pill**
  - Confirm the floating To-Do Bar renders as a frameless transparent always-on-top compact pill (`320×48`) without a taskbar button (`skipTaskbar: true`) and without opaque white/black backing boxes on Windows 11.
  - Focus another application (e.g. Edge or Notepad) and press **`Alt+Space`**: confirm the To-Do Bar expands (`440×580`) and focuses Smart Capture; press `Esc` or `Alt+Space` again to collapse back to the pill.
  - If PowerToys Run or another app already binds `Alt+Space`, verify conflict detection surfaces cleanly and custom shortcut rebinding persists across restarts.
  - Test Smart Capture (`Submit report tomorrow 2pm`), completing/undoing a task, moving between Today/Later lanes, 1-level subtask nesting, and writing/reloading the collapsible **Daily Sticky Journal**.
  - Test all 5 anchor positions (`top-center`, `top-right`, `top-left`, `bottom-right`, `bottom-left`) across multi-monitor and 125%/150% Windows DPI scaling.

- [ ] **7. Windows Desktop Wallpaper Read**
  - Open **Settings → Appearance** (or Home background control) and enable **Use desktop wallpaper**.
  - Verify Home Dashboard renders the current Windows desktop wallpaper (via `reg.exe query "HKCU\Control Panel\Desktop" /v WallPaper` or fallback `%APPDATA%\Microsoft\Windows\Themes\TranscodedWallpaper`) with proper blur/veil readability and zero console flash.
  - Change the Windows desktop wallpaper in Windows Settings, refocus Woozy Mail, and verify the backdrop updates cleanly.

- [ ] **8. External Tools (`gog.exe`, `claude`, Local AI) & Zero Console Flashing**
  - If using Gmail/Google Calendar: verify `gog.exe` discovers accounts, syncs inbox/calendar, and creates/edits/deletes a test calendar event without flashing a console window.
  - If using Claude CLI: test `claude auth login` detection, thread brief generation, and Draft Reply (both native `claude.exe` and, if tested, npm `claude.cmd` via `node.exe <cli.js>`).
  - If using Ollama or Foundry Local: verify `127.0.0.1` auto-detection or `WOOZY_LOCAL_AI_URL` brief/draft generation, and verify non-loopback `http://` URLs are rejected.
  - With neither Claude nor Ollama running: verify Woozy Mail surfaces status honestly and stays fully usable as a plain mail/calendar/tasks client.

- [ ] **9. System Tray, Sleep/Resume & Clean Teardown**
  - Click the main window's **Close (`×`)** button: verify the window hides to the Windows System Tray while background polling and any pending scheduled send stay active.
  - Right-click the System Tray icon and verify **Open Woozy Mail**, **New Email**, **New Event**, **Show/Hide To-Do Bar**, **Focus To-Do Bar (`Alt+Space`)**, **Settings…**, and **Quit Woozy Mail**.
  - Put the PC to sleep and wake it (`powerMonitor` suspend/resume): verify stale syncs and scheduled send clock recover cleanly.
  - Click **Quit Woozy Mail** in the tray menu and confirm in Task Manager that both `Woozy Mail.exe` and `WoozyMailBridge.exe` exit cleanly within 6 seconds with no orphaned processes.

- [ ] **10. NSIS Installer on a Clean Windows Machine (or Windows Sandbox)**
  - Copy `windows\release\WoozyMail-Setup-0.10.0-x64.exe` into **Windows Sandbox** (or a clean Windows 10/11 PC **without** Swift or Node.js installed).
  - Run the installer: verify directory picker, Desktop shortcut, Start Menu shortcut, and launch.
  - Confirm `WoozyMailBridge.exe` starts cleanly using only the bundled Swift runtime DLLs in `resources\bin\` (zero `VCRUNTIME`/`swiftCore.dll`/`icu*.dll` missing-DLL popups — note: install the Microsoft Visual C++ Redistributable if a clean machine lacks `vcruntime140.dll`).
  - Uninstall via Windows **Installed Apps** and confirm `%LOCALAPPDATA%\WoozyMail` user data is preserved (`deleteAppDataOnUninstall: false`).

---

## 5. Related Phase 1 Audit Specifications

Detailed file-by-file engineering audits that guided this port live alongside this document:

- [`docs/windows/audit-core-storage.md`](audit-core-storage.md) — `WoozyMailCore`, `WoozyMailService`, `WoozyTodoCore`
- [`docs/windows/audit-providers-security.md`](audit-providers-security.md) — Gmail, Outlook, IMAP/SMTP, Calendar, Events, Todo & Win32 security primitives
- [`docs/windows/audit-ai-engine.md`](audit-ai-engine.md) — `WoozyMailClaude`, `WoozyMailLocal`, loopback OpenAI-compatible local AI & plain-mail fallback
- [`docs/windows/audit-bridge-protocol.md`](audit-bridge-protocol.md) — `WoozyMailBridge` NDJSON JSON-RPC 2.0 protocol specification
- [`docs/windows/audit-ui-screens.md`](audit-ui-screens.md) — Main window shell, 4 places, modals, keyboard shortcuts & To-Do Bar UX
- [`docs/windows/audit-themes-design.md`](audit-themes-design.md) — `MailInk` 5-step pipeline, WCAG contrast invariants & all 20 themes
