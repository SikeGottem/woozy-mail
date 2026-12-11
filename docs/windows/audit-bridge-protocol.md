# Woozy Mail Windows Port — State & JSON-RPC Bridge Specification (`WoozyMailBridge`)

> **Status:** Authoritative Phase 1 Audit & Protocol Specification  
> **Target Executable:** `Sources/WoozyMailBridge/` (`WoozyMailBridge` SwiftPM executable target)  
> **Contract Compliance:** Strictly enforces every invariant in [`CONTRACT.md`](../../CONTRACT.md) and [`SECURITY.md`](../../SECURITY.md)  
> **Audience:** Phase 2 (Windows Core Port & Bridge Implementation), Phase 3 (Windows UI Shell), Phase 4 (Integration & Polish), Phase 5 (Verification & Packaging)

---

## 1. Architecture & Platform Boundary

### 1.1 Process Model

On macOS, `WoozyMail` is a single SwiftUI/AppKit process (`Sources/WoozyMail/WoozyMailApp.swift`) that instantiates `@MainActor @Observable` models (`AppModel`, `CalendarModel`, `TasksModel`, `ProjectsModel`, `ComposeModel`, `Preferences`) backed by the headless SwiftPM library targets (`WoozyMailCore`, `WoozyMailService`, `WoozyMailGmail`, `WoozyMailOutlook`, `WoozyMailIMAP`, `WoozyMailClaude`, `WoozyMailCalendar`, `WoozyMailEvents`, `WoozyMailTodo`, `WoozyTodoCore`).

On Windows, the UI runs as a separate desktop frontend process (WinUI 3 / Tauri / WebView2 shell) that spawns **`WoozyMailBridge.exe`** as a long-lived child process communicating exclusively over **newline-delimited JSON-RPC 2.0 on `stdin`/`stdout`**, with diagnostics strictly on `stderr`:

```text
┌─────────────────────────────────────────┐       stdin  (JSON-RPC requests)        ┌─────────────────────────────────────────────┐
│        Windows UI Shell Process         │ ──────────────────────────────────────► │          WoozyMailBridge.exe (Swift)        │
│  (Presentation, WebView2 sanitized      │                                         │  - Headless AppStateCoordinator (actor)     │
│   HTML viewer, keyboard shortcuts,      │ ◄────────────────────────────────────── │  - MailService (Live / Sample)              │
│   toast/undo-send hold UX, OS toasts)   │       stdout (JSON-RPC responses +      │  - CalendarSource + CalendarCache           │
│                                         │               push notifications)       │  - TaskListSource + ProjectSource + Sticky  │
│                                         │ ◄─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ │  - ScheduledBook + DraftStore + HandledStore│
│                                         │       stderr (scrubbed diagnostics)     │  - SettingsStore (settings.json) + Profile  │
└─────────────────────────────────────────┘                                         └─────────────────────────────────────────────┘
```

### 1.2 Target Dependency & Headless Extraction Audit

**Rule:** `WoozyMailBridge` MUST NOT import `AppKit`, `SwiftUI`, `Observation`, `Network` (`NWPathMonitor`), `UserNotifications`, `Sparkle`, `CoreGraphics`, or `WoozyMailLocal` (macOS FoundationModels).

Audit of existing source files shows that several pure-logic stores and demo sources currently reside inside the macOS executable target `Sources/WoozyMail/` and mix pure Foundation logic with `AppKit`/`SwiftUI`/`Observation`/`UserDefaults`:

| Source File | Current Target | Platform Coupling Found | Phase 2 Action for `WoozyMailBridge` |
|---|---|---|---|
| `Sources/WoozyMailCore/FlowLayout.swift` | `WoozyMailCore` | Pure `Foundation` (`L1-2`) | Reuse directly for `projects.flowLayout` |
| `Sources/WoozyMailCore/FlowGeometry.swift` | `WoozyMailCore` | `import CoreGraphics` (`L2`) | Extract `Double`-based geometry struct or gate `CGPoint`/`CGRect` with `#if canImport(CoreGraphics)` |
| `Sources/WoozyMailCore/Shell.swift` | `WoozyMailCore` | `Darwin.read/write/fcntl/kill/SIGKILL`, `DispatchSource` (`L211-385`) | Add `#if os(Windows)` `ProcessRunner` / `StreamingShell` using `Foundation.Process` + Win32 pipes |
| `Sources/WoozyMailIMAP/IMAPAccounts.swift` | `WoozyMailIMAP` | POSIX `open(2)` + `0o600` (`L120-143`); macOS Keychain `PasswordStore` | Add `#if os(Windows)` current-user DACL file write + Windows Credential Manager (`CredWriteW`/`CredReadW`/`CredDeleteW`) |
| `Sources/WoozyMailOutlook/OutlookAuth.swift` | `WoozyMailOutlook` | `finishSignIn` loops internally (`L147-194`); Keychain `TokenStore` | Add single-step poll / cancellable session handle for `outlookDevicePoll`; add Windows Credential Manager token store |
| `Sources/WoozyTodoCore/StickyNote.swift` | `WoozyTodoCore` | POSIX `stat`, `open`, `flock`, `rename`, `usleep` (`L33-76`) | Add `#if os(Windows)` `LockFileEx` + `MoveFileExW(MOVEFILE_REPLACE_EXISTING)` |
| `Sources/WoozyMail/ScheduledSends.swift` | `WoozyMail` (app) | Pure `Foundation` + `WoozyMailCore` (references `ComposeFile` from `AppModel+Mail.swift:673`) | Extract `ScheduledEmail`, `ScheduledStore`, `ScheduledBook`, `ComposeFile` into shared headless target (e.g. `WoozyMailBridgeCore` or `WoozyMailCore`) |
| `Sources/WoozyMail/DraftStore.swift` | `WoozyMail` (app) | Pure `Foundation` + `WoozyMailCore` (uses `ComposeFile`) | Extract into shared headless target |
| `Sources/WoozyMail/AppModel+Handled.swift` | `WoozyMail` (app) | `HandledStore` (`L13-64`) is pure `Foundation` | Extract `HandledMark` + `HandledStore` into shared headless target |
| `Sources/WoozyMail/StepLabelStore.swift` | `WoozyMail` (app) | Pure `Foundation` | Extract into shared headless target |
| `Sources/WoozyMail/Signatures.swift`, `Snippets.swift`, `CalendarSets.swift`, `FreeTimes.swift`, `SecondTimeZone.swift`, `HomeContent.swift` | `WoozyMail` (app) | Pure `Foundation` + `WoozyMailCore`/`WoozyMailCalendar` | Extract into shared headless target so macOS & Windows share identical logic |
| `Sources/WoozyMail/SampleMailService.swift`, `SampleCalendarSource.swift`, `SampleProjects.swift`, `SampleTaskList.swift` | `WoozyMail` (app) | Pure `Foundation` + core targets (`SampleMailService` imports only `Foundation` & `WoozyMailCore`) | Extract into shared headless target so `--demo` produces identical sample data on Windows and macOS |
| `Sources/WoozyMail/Preferences.swift` | `WoozyMail` (app) | `@MainActor @Observable` + `UserDefaults` (`L3, L391-393, L552`) | Extract key/enum/default schema into headless `SettingsSchema`; persist via atomic `$WOOZY_MAIL_HOME/settings.json` in `WoozyMailBridge` |
| `Sources/WoozyMail/AppEnvironment.swift` | `WoozyMail` (app) | Imports `WoozyMailLocal` (`L6`), uses `UserDefaults.standard` (`L33`) | Gate `WoozyMailLocal` with `#if canImport(FoundationModels)` / `#if os(macOS)`; fallback `BriefEngine` on Windows is `ClaudeCLIEngine` (`Sources/WoozyMailClaude/`) |

> **macOS Compatibility Invariant:** Moving pure-Foundation types to a shared SwiftPM library target (or guarding platform code with `#if os(Windows)` / `#if canImport(...)`) must leave `swift build` and `swift test` on macOS 100% green with zero behavioral changes.

---

## 2. Transport, Framing & Lifecycle

### 2.1 Wire Format: Newline-Delimited JSON-RPC 2.0 (NDJSON)

- **Encoding:** UTF-8, no BOM.
- **Framing:** Exactly one complete JSON-RPC 2.0 object per line, terminated by a single LF (`0x0A`, `\n`). Producers MUST NOT emit pretty-printed multi-line JSON or unescaped `\n`/`\r` inside strings. Consumers MUST strip trailing `\r` (`\r\n`) defensively on Windows.
- **No HTTP/LSP headers:** `Content-Length:` framing is **NOT** used.
- **Max Frame Size:** `16 MiB` (`16_777_216` bytes) per line. Any inbound line exceeding this cap is rejected with `-32600` (`Invalid Request`) and the reader advances to the next `\n`.
- **Batch Requests:** Not supported in v1. Sending a JSON array returns `-32600` (`Invalid Request: batch requests are not supported`).
- **Concurrency & Ordering:**
  - The client MAY pipeline multiple requests with distinct `id` values (`Int` or `String`).
  - The bridge executes requests concurrently in Swift structured concurrency Tasks (read requests execute in parallel; mutating operations serialize per-domain actor to preserve store consistency).
  - Responses MAY return out of order; clients match on `id`.
  - Push notifications have **no `id` field** and may interleave between responses at any time.

### 2.2 Strict `stdout` vs `stderr` Discipline

1. **`stdout` is exclusively JSON-RPC frames.** Every write to `stdout` MUST go through a single serialized `FrameWriter` actor (`write(frameBytes + [0x0A])` + `fflush(stdout)` / unbuffered descriptor write).
2. No Swift code in `WoozyMailBridge` or its transitive dependencies may call `print(...)` to `stdout`. On startup, `WoozyMailBridge` redirects `Log` (`Sources/WoozyMailCore/Log.swift`) to write scrubbed single-line records to `stderr` (and, in live mode, also to `$WOOZY_MAIL_HOME/woozy-mail.log` with rotation matching `AppEnvironment.swift:20`).
3. Child processes spawned by the bridge (`gog`, `claude`, `woozyctl`) MUST always capture their own `stdout`/`stderr` pipes (`Shell.swift:222-223`) and NEVER inherit the bridge's `stdout` file descriptor.

### 2.3 Request, Response & Notification Envelopes

**Request (Client → Bridge):**
```json
{"jsonrpc":"2.0","id":42,"method":"mail.archive","params":{"threadKey":"alex@work.co/t-101"}}
```
*(If a method takes no parameters, `params` may be omitted or `{}`.)*

**Success Response (Bridge → Client):**
```json
{"jsonrpc":"2.0","id":42,"result":{"ok":true,"threadKey":"alex@work.co/t-101"}}
```

**Error Response (Bridge → Client):**
```json
{
  "jsonrpc": "2.0",
  "id": 42,
  "error": {
    "code": -32011,
    "message": "The mail provider did not confirm whether the email was sent. Check Sent before trying again.",
    "data": {
      "errorType": "SEND_UNKNOWN_MAY_HAVE_SENT",
      "mayHaveSent": true,
      "threadKey": "alex@work.co/t-101"
    }
  }
}
```

**Notification (Either Direction — no `id`):**
```json
{"jsonrpc":"2.0","method":"mail.updated","params":{"seq":17,"timestamp":"2026-04-12T04:12:00.000Z","reason":"sync","snapshot":{...}}}
```

**Client-Initiated Request Cancellation (Notification):**
```json
{"jsonrpc":"2.0","method":"$/cancelRequest","params":{"id":42}}
```
- Cancels the Swift `Task` running request `42` (critical for `mail.search`, `mail.draftReply`, `mail.adjustDraft`, `accounts.addGmail`, `accounts.testImap`).
- A cancelled request responds with error `-32800` (`REQUEST_CANCELLED`) unless it already completed.
- **Safety invariant:** Cancelling `mail.sendReply` or `mail.sendNew` AFTER the provider RPC has been dispatched MUST NOT swallow an uncertain outcome — if the provider task is interrupted mid-flight, report `-32011` (`SEND_UNKNOWN_MAY_HAVE_SENT`, `mayHaveSent: true`).

### 2.4 Canonical JSON Value Conventions

| Type | Wire Representation | Example | Source Reference |
|---|---|---|---|
| Instant (`Date`) | RFC 3339 / ISO-8601 UTC string with milliseconds | `"2026-04-12T04:30:00.000Z"` | `Foundation.ISO8601DateFormatter` |
| Civil Date | `"YYYY-MM-DD"` in local/configured timezone (`LocalTime.calendar`) | `"2026-04-12"` | `Models.swift:175`, `DueDates.swift:17` |
| Civil Time | 24-hour `"HH:mm"` | `"14:30"` | `Models.swift:177`, `TaskList.swift:12` |
| Identifiers | `String` for mail/calendar/scheduled (`threadKey`, `eventId`, `accountId`); `Int` for SQLite tasks/projects (`taskId`, `projectId`, `stepId`) | `"alex@work.co/t-1"`, `42` | `Models.swift:128`, `Projects.swift:8` |
| URL | Absolute URL string (never `file://` unless local attachment path is explicitly documented as `localPath`) | `"https://mail.google.com/..."` | `Models.swift:125` |
| Optional / Absent | Explicit `null` or omitted on responses (clients tolerate both); `null` in update requests clears nullable fields, omitted leaves unchanged | `{"dueDate": null}` clears due date | `ProjectStore.swift:415` |
| Keys | `camelCase` throughout | `"threadKey"`, `"isUnread"` | — |

### 2.5 Standard & Domain Error Codes

| Code | Constant (`data.errorType`) | Meaning & Client Handling |
|---|---|---|
| `-32700` | `PARSE_ERROR` | Malformed JSON line on stdin. |
| `-32600` | `INVALID_REQUEST` | Missing `jsonrpc: "2.0"`, missing `method`, batch array, or frame > 16 MiB. |
| `-32601` | `METHOD_NOT_FOUND` | Unknown RPC method name. |
| `-32602` | `INVALID_PARAMS` | Missing/invalid parameter type, malformed email/date/range, or invalid enum value. |
| `-32603` | `INTERNAL_ERROR` | Unexpected bridge exception (scrubbed; never contains credentials or raw email bodies). |
| `-32800` | `REQUEST_CANCELLED` | Cancelled via `$/cancelRequest`. |
| `-32001` | `NOT_FOUND` | Unknown `threadKey`, `messageId`, `eventId`, `taskId`, `projectId`, `scheduledId`, `accountId`, or `sessionId`. |
| `-32002` | `OFFLINE` | Operation requires network/provider connectivity while bridge reports offline. |
| `-32003` | `STORE_UNAVAILABLE` | Local SQLite DB (`mail.db` or `woozy.db`), `woozyctl`, or calendar source is unavailable/not configured. |
| `-32004` | `ENGINE_UNAVAILABLE` | AI engine (`claude`) is missing, signed out, or failing; `data.engineStatus` gives remediation. |
| `-32010` | `SEND_NOT_SENT` | `SendFailure.notSent` (`Protocols.swift:17`): provider refused before sending; safe for user to fix and retry. |
| `-32011` | `SEND_UNKNOWN_MAY_HAVE_SENT` | `SendFailure.unknown` (`Protocols.swift:19`): timeout/dropped connection; `data.mayHaveSent = true`. **NEVER auto-retry; UI must block Send until user checks Sent and confirms `sendAnyway: true`.** |
| `-32012` | `SEND_NEWER_MESSAGE` | `SendFailure.newerMessage` (`Protocols.swift:21`): newer incoming message arrived since `answering`. `data: { newerMessageId, from }`. |
| `-32013` | `MISSING_ATTACHMENT_CHECK` | `AttachmentCheck.mentions` (`AppModel+Mail.swift`) matched body text with zero files attached and `skipAttachmentCheck != true`. UI prompts "Send anyway?" and re-invokes with `skipAttachmentCheck: true`. |
| `-32014` | `ATTACHMENT_TOO_LARGE` | Combined attachments exceed `ComposeFile.refuseBytes` (`25_000_000` bytes, `AppModel+Mail.swift:686`). |
| `-32015` | `ACCOUNT_BUSY_SENDING` | `accounts.remove` refused because an outgoing email from this account is currently in-flight (`AppModel+Accounts.swift:33-41`). |
| `-32016` | `OAUTH_REQUIRED` | `accounts.testImap` / `addImap` called for an OAuth-only domain (`ProviderTable.isOAuthOnly`, e.g. Gmail/Outlook/Yahoo/iCloud). |
| `-32017` | `GUESSED_SERVERS_UNCONFIRMED` | `ProviderTable` guessed IMAP/SMTP hostnames (`needsConfirm == true`) and `confirmGuessedServers != true`; bridge refuses to transmit password until user explicitly confirms hostnames (`IMAPAccounts.swift`). |
| `-32018` | `CANNOT_EDIT_GUEST_EVENT` | `calendar.updateEvent` / `deleteEvent` refused because `canEdit == false` or `guestCount > 0` (`CalendarModel.swift:1583-1585`). |
| `-32019` | `STEP_MOVE_REFUSED` | `projects.moveStep` refused by `StepMove.plan` (`StepMove.swift:10-20`). `data.reason` is `"notOpen" | "itself" | "loop" | "unchanged" | "notOnTree"`. |
| `-32020` | `UNDO_CONFLICT` | `tasks.undo` refused because the task was modified after the recorded `changeId` (`TodoWrites.swift`, `Protocols.swift:174`). |
| `-32021` | `STICKY_CONFLICT` | Reserved for sticky I/O failures (3-way merge normally resolves concurrent edits without throwing). |
| `-32022` | `SAFETY_VIOLATION` | Request violates a `CONTRACT.md`/`SECURITY.md` invariant (e.g. non-TLS IMAP security, plaintext port, path traversal outside allowed location, forbidden hard-delete). |

### 2.6 Startup & Graceful Shutdown Lifecycle

1. **Startup:**
   - Parse CLI flags & env vars.
   - Bind `stdout` to `FrameWriter`, configure `Log` to `stderr` (+ rotating file in live mode).
   - Start listening on `stdin` immediately (so `system.hello` and `system.ping` respond in <20 ms even while live accounts/SQLite warm up asynchronously, mirroring `LaunchingMailService` in `AppEnvironment.swift:22`).
   - Emit an initial `status.changed` notification once live services finish launching.
   - Start background read-only timers (live mode only):
     - Mail poll timer (`preferences.refreshSeconds`, default `30s`, `LiveMailService` sync pass — reads only, never mutates mailbox).
     - Snooze/follow-up wake timer (`60s`, calls `service.wakeDue()` — local snapshot update only).
     - Scheduled-send clock (`30s`, `AppModel+Scheduled.swift:66-123` — fires ONLY user-created `ScheduledEmail` items whose `sendAt <= now`, gated on `synced` or 180s failsafe and `!isOffline`).
     - Task/project DB watcher (`DatabaseProjects` file mtime check or poll, `TasksModel.swift`).
2. **Shutdown (`stdin` EOF, `SIGTERM`, `SIGINT`, or Windows `CTRL_CLOSE_EVENT`):**
   - Stop accepting new RPC requests and cancel all background read/poll/brief timers.
   - Flush any pending local writes: `DraftStore`, `HandledStore`, `SettingsStore`, `DatabaseProjects.flushExport()`.
   - Wait up to `5s` for any already-dispatched `sendReply`/`sendNew`/scheduled send to settle so `ScheduledEmail.state` updates cleanly on disk; if still pending at deadline, exit leaving `state == .sending` on disk so next launch recovers it safely as `.failed { maySent: true }` (`ScheduledSends.swift:254-268`).
   - Exit with code `0`.

---

## 3. Startup Flags, Environment Variables & Local Storage Layout

### 3.1 CLI Flags

```text
WoozyMailBridge [OPTIONS]
```

| Flag | Default | Description |
|---|---|---|
| `--demo` | off (live mode) | Runs completely offline with rich in-memory sample data (`SampleMailService`, `SampleCalendarSource`, `SampleProjects`, `SampleTaskList`, `SampleProjectPlanner`, `VoiceProfile.sample`). Writes **zero** files to disk (`DraftStore`, `HandledStore`, `ScheduledBook`, `SettingsStore`, `StepLabelStore`, `StickyJournal` all run in-memory). Mirrors `AppEnvironment.swift:17-60`. |
| `--demo-scenario <name>` | `standard` | Only valid with `--demo`. Selects a `SampleMailService` scenario (`standard`, `signedOut`, `automated`, `threeAccounts`, `links`, `invites`) for automated UI/E2E tests. |
| `--home <path>` | `$WOOZY_MAIL_HOME` or default | Explicit override for the Woozy Mail local data directory (takes precedence over `WOOZY_MAIL_HOME`). |
| `--todo-db <path>` | `$WOOZY_TODO_DB` or default | Explicit override for the shared SQLite task database path (takes precedence over `WOOZY_TODO_DB`). |
| `--log-level <level>` | `info` | `error` \| `warn` \| `info` \| `debug` for `stderr` diagnostics (never enables raw email/secret logging). |
| `--version` | — | Prints bridge version JSON and exits `0`. |

### 3.2 Environment Variables

| Variable | Resolution & Precedence | Source Reference |
|---|---|---|
| `WOOZY_MAIL_HOME` | Private data directory for mail cache, accounts metadata, drafts, scheduled sends, settings, and logs. Default on macOS: `~/.woozy-mail`; default on Windows: `%LOCALAPPDATA%\WoozyMail` (falling back to `%USERPROFILE%\.woozy-mail` if `LOCALAPPDATA` is unset; honoring `WOOZY_MAIL_HOME` first on all OSes). | `AppEnvironment.swift:105-115`, `OutlookAccounts.swift` |
| `WOOZY_TODO_DB` | Path to shared `woozy.db` SQLite database (`WoozyTodoCore`). Default: `~/.openclaw/workspace/woozy.db` (or `%LOCALAPPDATA%\WoozyMail\woozy.db` on Windows if `~/.openclaw` does not exist and `WOOZY_TODO_DB` is unset). Note: `TodoDatabase.mayCreateImplicitly` (`AppEnvironment.swift:93-99`) prevents overwriting a missing DB when `WOOZY_TODO_DB` is explicitly pointed at a not-yet-synced path. | `AppEnvironment.swift:95-101`, `TodoDatabase.swift` |
| `WOOZY_TODO_HOME` | Root directory for daily sticky notes (`sticky/YYYY-MM-DD.md` and `sticky.lock`). Default: `~/.openclaw/workspace` (or `$WOOZY_MAIL_HOME` on Windows if unset). | `StickyJournal.swift` (`StickyJournal.defaultHome`) |
| `WOOZY_TODO_ENGINE` | Optional folder containing `woozyctl` executable. If `woozyctl` exists, live tasks/projects use `WoozyTodoBridge`; otherwise (default on Windows) live tasks/projects use direct SQLite via `DatabaseProjects`. | `AppEnvironment.swift:66-91`, `WoozyTodoBridge.swift` |
| `WOOZY_MAIL_TZ` | Optional IANA timezone override (e.g. `Australia/Sydney`, `America/New_York`) for `LocalTime.calendar` and deterministic tests. | `Sources/WoozyMailCore/Models.swift` (`LocalTime`) |

### 3.3 Local Files Inside `$WOOZY_MAIL_HOME` (Live Mode)

Every file written by `WoozyMailBridge` MUST be written atomically (write temp file in same directory → rename/replace) with private permissions (`0600` POSIX / current-user-only DACL on Windows; directory `0700` / current-user-only DACL).

| File / Directory | Purpose | Backing Store | Contains Secrets? |
|---|---|---|---|
| `mail.db` (+ `-wal`/`-shm`) | SQLite inbox/thread/brief/link/snooze/follow-up/sender-rule cache | `MailStore` (`LiveMailService`) | No (mail cache only) |
| `accounts.json` | Gmail overrides/hidden flags, Outlook `clientID`/`tenant`/emails, IMAP host/port/security/username, per-account `signatures` | `MailAccounts`, `OutlookAccounts`, `IMAPAccounts`, `SignatureStore` | **NEVER** (passwords/tokens stripped on load & save) |
| `profile.json` | User's `VoiceProfile` (`name`, `fullName`, `casualSignOff`, `formalSignOff`, `style`, `likeness`) | `VoiceProfile.save` (`Models.swift:412-516`) | No |
| `settings.json` | **Windows/Bridge replacement for macOS `UserDefaults`**: all 55 `Preferences.Key` overrides + `theme`, `accent`, `themeColours`, `homeShown`, `homeWallpaper`, `calendarHidden`, `calendarSpan`, `calendarLastLength`, `calendarLastCalendar`, `treeDirections`, `treeDirection`, `tasksScreen`, `appState` | `SettingsStore` (new in `WoozyMailBridge`) | No |
| `drafts.json` | Unsent reply drafts (`replies`) and compose draft (`newEmail`); deleted when empty | `DraftStore` (`DraftStore.swift:7-99`) | No |
| `handled.json` | `[threadKey: HandledMark]` (`messageID`, `markedAt`) | `HandledStore` (`AppModel+Handled.swift:13-64`) | No |
| `scheduled.json` | `[ScheduledEmail]` array (waiting / sending / failed) | `ScheduledStore` (`ScheduledSends.swift`) | No |
| `scheduled-files/<id>/<idx>/<name>` | Private copies of files attached to scheduled sends (cleaned up after send/cancel) | `ScheduledFiles` (`ScheduledSends.swift`) | No |
| `calendar.json` | Cached calendars & events for instant startup | `CalendarCacheFile` (`AppEnvironment.swift:33`) | No |
| `step-labels.json` | `[stepId: label]` project flow stage/card labels (max 40 chars) | `FileStepLabelStore` (`StepLabelStore.swift`) | No |
| `snippets.json` | User text snippets (optional/Phase 3) | `Snippets.swift` | No |
| `calendar-sets.json` | Saved calendar visibility sets (optional/Phase 3) | `CalendarSets.swift` | No |
| `tasks-export.json` | Debounced read-only JSON export written by `DatabaseProjects` | `DatabaseProjects` (`DatabaseProjects.swift`) | No |
| `woozy-mail.log` / `woozy-mail.log.1` | Scrubbed failure log (max 256 KB rotated) | `LogFile` (`Log.swift`) | **NEVER** (`Log.scrub` removes addresses/secrets) |

### 3.4 Demo vs Live Backend Wiring

| Subsystem | `--demo` Mode | Live Mode |
|---|---|---|
| Mail (`MailService`) | `SampleMailService` (`Sources/WoozyMail/SampleMailService.swift`) | `LaunchingMailService` → `LiveMailService` (`Sources/WoozyMailService/LiveMailService.swift`) |
| Accounts | Derived from `SampleMailService.accounts()` (in-memory mutations for demo UX) | `MailAccounts` (`gog` + `accounts.json` + OS Credential Store) |
| AI Engine (`BriefEngine`) | Built-in deterministic sample replies/briefs in `SampleMailService` | `ClaudeCLIEngine` (`Sources/WoozyMailClaude/`, zero tools); on macOS optionally `LocalModelEngine` |
| Calendar (`CalendarSource`) | `SampleCalendarSource(now:)` (`Sources/WoozyMail/SampleCalendarSource.swift`) | `AccountsCalendarSource` over visible Gmail accounts (`AppEnvironment.swift:37-42`) |
| Tasks (`TaskListSource`) | `SampleTaskList(now:)` (`Sources/WoozyMail/SampleTaskList.swift`) | `WoozyTodoBridge` if `woozyctl` exists, else `DatabaseProjects` (`AppEnvironment.swift:78-81`) |
| Projects (`ProjectSource`) | `SampleProjects` (`Sources/WoozyMail/SampleProjects.swift`) | `WoozyTodoBridge` if `woozyctl` exists, else `DatabaseProjects` (`AppEnvironment.swift:73-76`) |
| Sticky Notes | In-memory map seeded with sample daily note | `StickyJournal` (`$WOOZY_TODO_HOME/sticky/YYYY-MM-DD.md`) + `TodoDatabase` task stickies |
| Local Stores (`Drafts`, `Handled`, `Scheduled`, `Settings`, `Profile`, `StepLabels`) | In-memory only (seeded with `VoiceProfile.sample` = Alex Chen; zero disk writes) | Persisted under `$WOOZY_MAIL_HOME` |

---

## 4. Shared Domain Wire Schemas

All methods in §5 reference these canonical JSON object shapes.

### 4.1 Mail Schemas (`Sources/WoozyMailCore/Models.swift`)

```jsonc
// MailAccount (Models.swift:8-24)
{
  "id": "alex@work.co",           // lowercased email
  "email": "alex@work.co",
  "kind": "gmail",                // "gmail" | "outlook" | "imap"
  "label": "Work",
  "colorIndex": 0                 // Int (0..7 palette index)
}

// MailAddress (Models.swift:26-35)
{
  "name": "Sam Patel",            // string | null
  "email": "sam@partner.io",
  "displayName": "Sam Patel"      // computed: non-empty name else email
}

// MailAttachment (Models.swift:38-50)
{
  "id": "att-1",
  "messageId": "m-2",
  "name": "proposal.pdf",         // sanitized via AttachmentNames.safe
  "size": 248120,                 // bytes
  "mimeType": "application/pdf"
}

// MailMessage (Models.swift:52-92)
{
  "id": "m-2",
  "threadId": "t-101",
  "from": { "name": "Sam Patel", "email": "sam@partner.io", "displayName": "Sam Patel" },
  "to": [ /* MailAddress[] */ ],
  "cc": [ /* MailAddress[] */ ],
  "replyTo": [ /* MailAddress[] */ ],
  "subject": "Q2 launch timeline",
  "date": "2026-04-12T03:15:00.000Z",
  "bodyText": "Can you confirm Thursday 2pm works?",
  "quotedText": "On Fri, Alex wrote: ...",  // string | null
  "snippet": "Can you confirm Thursday 2pm works?",
  "isFromMe": false,
  "isAutomated": false,
  "hasHtml": true,                // true if raw HTML exists in MailStore (HTML itself only returned sanitized in mail.thread)
  "attachments": [ /* MailAttachment[] */ ],
  "listUnsubscribe": null,        // string | null (URL/mailto header, untrusted)
  "listUnsubscribePost": null     // string | null
}

// MailThread (Models.swift:118-152)
{
  "id": "t-101",
  "accountId": "alex@work.co",
  "key": "alex@work.co/t-101",    // "\(accountID)/\(id)"
  "subject": "Q2 launch timeline",
  "messages": [ /* MailMessage[], oldest first */ ],
  "isUnread": true,
  "isBulk": false,
  "isStarred": false,
  "isImportant": true,
  "isReplied": false,             // computed: last message isFromMe
  "hasAttachments": true,
  "lastDate": "2026-04-12T03:15:00.000Z",
  "webUrl": "https://mail.google.com/mail/u/0/#inbox/t-101"  // string | null
}

// Brief (Models.swift:170-289)
{
  "threadKey": "alex@work.co/t-101",
  "messageId": "m-2",
  "kind": "needsYou",             // "needsYou" | "fyi"
  "ask": "Confirm Thursday 2pm for the Q2 launch sync",
  "want": "Sam wants to lock in the Thursday slot before sending invites.",
  "deadline": {                   // object | null
    "date": "2026-04-16",
    "time": "14:00",              // "HH:mm" | null
    "quote": "Thursday 2pm"
  },
  "directions": ["Confirm Thursday 2pm", "Ask for Friday instead"], // 0..3 short labels only, NEVER reply prose
  "task": {
    "title": "Confirm Q2 launch sync time with Sam",
    "project": "Launch",          // string | null
    "priority": "high"            // "critical" | "high" | "medium" | "low"
  },
  "event": {                      // BriefEvent | null
    "title": "Q2 Launch Sync",
    "date": "2026-04-16",
    "time": "14:00",              // string | null
    "endTime": "14:45",           // string | null
    "place": "Zoom",              // string | null
    "quote": "Thursday 2pm",
    "source": null                // URL string | null
  },
  "generatedAt": "2026-04-12T03:16:05.000Z"
}

// TaskLink (Models.swift:292-307)
{
  "threadKey": "alex@work.co/t-101",
  "taskId": 108,
  "title": "Confirm Q2 launch sync time with Sam",
  "project": "Launch",            // string | null
  "dueDate": "2026-04-16",        // "YYYY-MM-DD" | null
  "done": false,
  "createdAt": "2026-04-12T03:20:00.000Z",
  "changeId": "chg-92a1"          // string | null (for undoTask)
}

// EventLink (Models.swift:221-241)
{
  "threadKey": "alex@work.co/t-101",
  "created": {
    "id": "evt-55",
    "calendarId": "primary",
    "accountEmail": "alex@work.co",
    "webUrl": "https://calendar.google.com/..."  // string | null
  },
  "event": { /* BriefEvent */ },
  "createdAt": "2026-04-12T03:21:00.000Z"
}

// Snooze (MailTools.swift:141-150) & FollowUp (FollowUps.swift:5-20)
// Snooze:   { "threadKey": "...", "until": "2026-04-13T22:00:00.000Z", "snoozedAt": "...", "woke": false }
// FollowUp: { "threadKey": "...", "due": "2026-04-15T22:00:00.000Z", "since": "..." }

// InboxRow (Models.swift:594-630)
{
  "id": "alex@work.co/t-101",
  "thread": { /* MailThread */ },
  "account": { /* MailAccount */ },
  "senderRule": null,             // "show" | "fold" | null
  "brief": { /* Brief | null */ },
  "link": null,                   // TaskLink | null
  "event": null,                  // EventLink | null
  "snooze": null,                 // Snooze | null
  "followUp": null,               // FollowUp | null
  "handled": null,                // string | null (messageID marked handled)
  "isHandled": false              // computed: handled != nil && handled == lastIncoming?.id
}

// EngineStatus (Models.swift:401-407)
// Tagged union:
{ "state": "ready" }
{ "state": "signedOut", "fix": "Run `claude auth login` in Terminal" }
{ "state": "missing" }
{ "state": "failing", "message": "Claude timed out" }
```

### 4.2 Compose, Draft & Scheduled Send Schemas

```jsonc
// ComposeFile (AppModel+Mail.swift:673-712)
{
  "id": "C:\\Users\\ethan\\Documents\\deck.pdf",
  "name": "deck.pdf",
  "size": 1048576,
  "source": { "kind": "local", "path": "C:\\Users\\ethan\\Documents\\deck.pdf" }
  // OR:
  // "source": { "kind": "forwarded", "threadKey": "alex@work.co/t-101", "attachment": { /* MailAttachment */ } }
}

// ScheduledEmail (ScheduledSends.swift:8-112)
{
  "id": "8F6B2C10-...",
  "sendAt": "2026-04-13T22:00:00.000Z",
  "setAt": "2026-04-12T04:15:00.000Z",
  "accountId": "alex@work.co",
  "threadKey": "alex@work.co/t-101",  // null for new email, non-null for reply
  "replyAll": true,
  "answering": "m-2",                 // string | null
  "to": ["sam@partner.io"],
  "cc": [],
  "bcc": [],
  "subject": "Re: Q2 launch timeline",
  "body": "Thursday 2pm works great.",
  "files": [ /* ComposeFile[] */ ],
  "name": "Sam Patel",
  "state": "waiting",                 // "waiting" | "sending" | "failed"
  "reason": null,                     // string | null (failure explanation)
  "maySent": false,                   // true if interrupted/unknown outcome — NEVER auto-retry
  "newer": false                      // true if stopped because someone replied first
}

// SavedDrafts (DraftStore.swift:7-45)
{
  "replies": {
    "alex@work.co/t-101": {
      "text": "Thursday 2pm works...",
      "replyAll": true,
      "files": [ /* ComposeFile[] */ ],
      "answering": "m-2",             // string | null
      "maySent": false                // bool
    }
  },
  "newEmail": {                       // object | null
    "accountId": "alex@work.co",
    "to": "sam@partner.io",
    "cc": "",
    "bcc": "",
    "showsCc": false,
    "showsBcc": false,
    "subject": "Follow-up",
    "body": "Hi Sam,\n...",
    "line": "Ask for final slides",
    "files": [ /* ComposeFile[] */ ]
  }
}
```

### 4.3 Calendar, Tasks, Projects & Profile Schemas

```jsonc
// CalendarInfo (CalendarModels.swift)
{
  "id": "primary",
  "accountEmail": "alex@work.co",
  "title": "Work",
  "colorHex": "#4285F4",
  "canEdit": true,
  "isPrimary": true,
  "isSelected": true
}

// CalendarEvent (CalendarModels.swift)
{
  "id": "primary/evt-101",
  "eventId": "evt-101",
  "calendarId": "primary",
  "accountEmail": "alex@work.co",
  "title": "Design review",
  "start": "2026-04-12T04:00:00.000Z",
  "end": "2026-04-12T05:00:00.000Z",
  "isAllDay": false,
  "location": "Room 4B",              // string | null
  "notes": "Bring mockups",           // string | null
  "webUrl": "https://calendar.google.com/...", // string | null
  "isRecurring": false,
  "originalStart": null,              // ISO-8601 | null
  "isFree": false,
  "guestCount": 3,
  "myResponse": "accepted",           // "accepted" | "declined" | "tentative" | "needsAction" | null
  "meetingUrl": "https://meet.google.com/...", // string | null
  "alertMinutes": 10,                 // int | null
  "iCalUid": "abc@google.com",        // string | null
  "recurringEventId": null,           // string | null
  "canChange": false                  // computed: calendar.canEdit && guestCount == 0
}

// EventDraft (CalendarModels.swift)
{
  "title": "1:1 with Sam",
  "start": "2026-04-13T01:00:00.000Z",
  "end": "2026-04-13T01:30:00.000Z",
  "isAllDay": false,
  "location": "",
  "notes": "",
  "repeatRule": null,                 // "daily"|"weekdays"|"weekly"|"fortnightly"|"monthly"|"yearly"|null
  "reminder": "tenMinutes",           // "tenMinutes"|"thirtyMinutes"|"hour"|"day"|null
  "withMeet": false,
  "showAsFree": false
}

// TodoItem (TaskList.swift:5-26) + enriched fields from TodoTask (WoozyTodoCore/Models.swift:9-58)
{
  "id": 42,
  "title": "Finalize Windows bridge spec",
  "status": "todo",                   // "todo" | "in_progress" | "done" | "skipped"
  "priority": "high",                 // "critical" | "high" | "medium" | "low"
  "dueDate": "2026-04-12",            // "YYYY-MM-DD" | null
  "dueTime": "17:00",                 // "HH:mm" | null
  "minutesLate": null,                // int | null
  "project": "Windows Port",          // string | null
  "projectId": 3,                     // int | null
  "inProgress": false,
  "section": "today",                 // "morning"|"afternoon"|"evening"|"today"|string|null
  "estimatedMinutes": 45,             // int | null
  "recurring": null,                  // string | null
  "description": null,                // string | null
  "originSender": null,               // string | null
  "originUrl": null,                  // string | null
  "stickyNote": null                  // string | null (per-task sticky if present)
}

// ProjectSummary (Projects.swift)
{
  "id": 3,
  "name": "Windows Port",
  "icon": "laptop",                   // string | null
  "color": "#3B82F6",                 // string | null
  "status": "active",                 // "active" | "on_hold" | "done" | "archived"
  "openCount": 8,
  "doneCount": 3,
  "nowTitle": "Audit JSON-RPC bridge",// string | null
  "canStartCount": 2
}

// ProjectStep (Projects.swift)
{
  "id": 42,
  "title": "Audit JSON-RPC bridge",
  "status": "in_progress",            // "todo" | "in_progress" | "done" | "skipped"
  "priority": "high",                 // "critical" | "high" | "medium" | "low"
  "dueDate": "2026-04-12",            // "YYYY-MM-DD" | null
  "dueTime": null,                    // "HH:mm" | null
  "sortOrder": 10,
  "after": [41],                      // [Int] dependency step IDs
  "isIdea": false,
  "projectId": 3                      // int | null (null = loose task)
}

// VoiceProfile (Models.swift:412-516)
{
  "name": "Alex",
  "fullName": "Alex Chen",
  "casualSignOff": "Cheers,\nAlex",
  "formalSignOff": "Best,\nAlex",
  "style": "Short, warm, direct sentences. No fluff.",
  "likeness": ""
}
```

---

## 5. Complete JSON-RPC 2.0 Method Catalog

Safety tiers referenced below:
- **R (Read-Only):** Zero external or local state mutations. Safe to call on mount, tab switch, or refresh.
- **L (Local-Only Mutation):** Mutates local files/SQLite inside `$WOOZY_MAIL_HOME` or `$WOOZY_TODO_HOME` only. Never contacts mail/calendar servers to mutate remote state.
- **E (External Mutation — Explicit User Action Only):** Mutates remote mailbox, remote calendar, OS credential store, or task database. **MUST ONLY be invoked directly from an explicit user action in the UI (click/keystroke).**

---

### 5.1 System Methods (3)

#### `system.hello` — **[R]**
Handshake invoked once immediately after spawning `WoozyMailBridge`. Returns protocol version, mode, capabilities, and paths.

- **Backing:** `WoozyMailBridge` bootstrap + `AppEnvironment.swift:15-115`
- **Request `params`:**
  ```json
  {
    "clientName": "WoozyMailWindows",
    "clientVersion": "0.1.0",
    "protocolVersion": "1.0"
  }
  ```
- **Response `result`:**
  ```json
  {
    "bridgeVersion": "0.1.0",
    "protocolVersion": "1.0",
    "mode": "live",                   // "demo" | "live"
    "demoScenario": null,             // string | null
    "platform": "windows",            // "windows" | "macos" | "linux"
    "homeDir": "C:\\Users\\ethan\\AppData\\Local\\WoozyMail",
    "todoBackend": "sqlite",          // "demo" | "woozyctl" | "sqlite"
    "timeZone": "Australia/Sydney",
    "capabilities": {
      "localAi": false,               // false on Windows (no macOS FoundationModels)
      "claudeCli": true,
      "gmailGog": true,
      "outlookGraph": true,
      "imapSmtp": true,
      "progressiveSearch": true
    },
    "seq": 0                          // current push notification sequence number
  }
  ```

#### `system.status` — **[R]**
Returns live health of mail sync, AI engine, offline flag, account errors, calendar availability, tasks backend, and scheduled-send readiness.

- **Backing:** `AppModel.swift` (`isOffline`, `snapshot.engine`, `snapshot.accountErrors`, `scheduledSynced`), `LiveMailService.swift:889-892`, `CalendarModel.swift`, `TasksModel.swift`
- **Request `params`:** `{}` (or omitted)
- **Response `result`:**
  ```json
  {
    "mode": "live",
    "ready": true,                    // false while LaunchingMailService is still opening SQLite/accounts
    "isOffline": false,
    "engine": { "state": "ready" },   // EngineStatus
    "lastMailSync": "2026-04-12T04:10:00.000Z",
    "accountCount": 2,
    "accountErrors": {
      "work@company.com": "IMAP sign-in expired"
    },
    "calendar": {
      "available": true,
      "syncing": false,
      "error": null
    },
    "tasks": {
      "backend": "sqlite",            // "demo" | "woozyctl" | "sqlite"
      "available": true,
      "error": null
    },
    "scheduled": {
      "waitingCount": 1,
      "failedCount": 0,
      "clockArmed": true              // true once synced or 180s failsafe passed (AppModel+Scheduled.swift:107-123)
    }
  }
  ```

#### `system.ping` — **[R]**
Lightweight liveness/watchdog probe.

- **Request `params`:** `{ "nonce": "optional-echo-token" }` (optional)
- **Response `result`:**
  ```json
  {
    "pong": true,
    "nonce": "optional-echo-token",
    "uptimeSeconds": 1842.4,
    "serverTime": "2026-04-12T04:15:01.123Z"
  }
  ```

---

### 5.2 Mail Methods (24)

#### `mail.snapshot` — **[R]**
Returns the current `InboxSnapshot` enriched with local `handled` marks (`AppModel+Handled.swift`), accounts list, and optional archived rows.

- **Backing:** `MailService.snapshots()` (`Protocols.swift:181`), `LiveMailService.makeSnapshot` (`LiveMailService.swift:1069-1127`), `AppModel+Handled.swift:28-36`
- **Request `params`:**
  ```json
  {
    "includeArchived": false,         // optional, default false (when true, appends cached archived[] rows)
    "includeContacts": false          // optional, default false (when true, appends contacts[] for autocomplete)
  }
  ```
- **Response `result`:**
  ```json
  {
    "seq": 14,
    "rows": [ /* InboxRow[] — active inbox + due follow-ups, sorted newest first */ ],
    "snoozed": [ /* InboxRow[] — currently snoozed threads */ ],
    "archived": null,                 // InboxRow[] when includeArchived=true, else null
    "accounts": [ /* MailAccount[] */ ],
    "contacts": null,                 // MailAddress[] when includeContacts=true, else null
    "engine": { "state": "ready" },
    "lastSync": "2026-04-12T04:10:00.000Z",
    "readUpTo": "2026-04-12T04:09:42.000Z",
    "accountErrors": {},
    "olderNotFetched": 120,
    "followUps": {
      "alex@work.co/t-88": { "threadKey": "alex@work.co/t-88", "due": "...", "since": "..." }
    }
  }
  ```

#### `mail.refresh` — **[R]**
Triggers an immediate inbox sync across all configured accounts (coalesced with any in-flight sync pass) and queues briefs for eligible unread non-bulk incoming threads. Reads only — never sends, archives, or mutates tasks.

- **Backing:** `MailService.refreshNow()` (`Protocols.swift:182`), `LiveMailService.syncPass()` (`LiveMailService.swift:820-895`)
- **Request `params`:** `{}` (or omitted)
- **Response `result`:**
  ```json
  {
    "synced": true,
    "lastSync": "2026-04-12T04:15:10.000Z",
    "accountErrors": {}
  }
  ```
- **Side Effects:** Emits `mail.updated` notification if snapshot changed, and `status.changed` if `engine`/`accountErrors` changed.

#### `mail.thread` — **[R]**
Returns full thread detail for the reading pane, including bridge-sanitized HTML documents (`BodyHTML.document` / `withoutWebPictures`) and optional invitation parse metadata.

- **Backing:** `LiveMailService.bodyHTML` (`LiveMailService.swift:788-790`), `LiveMailService.readNow` (`Protocols.swift:235`), `BodyHTML` (`Sources/WoozyMailCore/BodyHTML.swift:4-137`), `AppModel+Invites.swift`
- **Request `params`:**
  ```json
  {
    "threadKey": "alex@work.co/t-101",
    "loadRemoteImages": true,         // defaults from settings.remoteImages
    "blockTrackers": true,            // defaults from settings.blockTrackers
    "readBriefIfMissing": true        // triggers readNow(threadKey) for bulk/replied threads opened by user
  }
  ```
- **Response `result`:**
  ```json
  {
    "row": { /* InboxRow */ },
    "messagesHtml": {
      "m-2": {
        "isDesigned": true,           // BodyHTML.isDesigned
        "hasWebPictures": true,       // BodyHTML.hasWebPictures
        "hidesQuotes": false,         // BodyHTML.hidesQuotes
        "sanitizedHtml": "<!doctype html>..." // ALWAYS passed through BodyHTML.document (+ withoutWebPictures if loadRemoteImages=false)
      }
    },
    "invite": null                    // Invitation summary if thread carries a calendar invite (.ics / invite header)
  }
  ```
- **Security Invariant:** Raw unsanitized HTML MUST NEVER leave `WoozyMailBridge`. `sanitizedHtml` is always produced by `BodyHTML.document(for:)` with `<script>`, `<iframe>`, `<form>`, event handlers, and tracking pixels stripped and strict CSP injected (`SECURITY.md`, `BodyHTML.swift`).
- **Errors:** `-32001` (`NOT_FOUND`).

#### `mail.search` — **[R]**
Searches across all accounts' entire mailboxes (not just inbox) and caches found threads locally so they can be opened/answered. Reads only.

- **Backing:** `MailService.searchProgressively(_:limit:)` (`Protocols.swift:215`), `LiveMailService.swift:712-754`, `AppModel+Search.swift`
- **Request `params`:**
  ```json
  {
    "query": "invoice from:stripe",
    "limit": 40,                      // optional, default 40, clamped 1..200
    "progressive": true,              // optional, default false; when true, streams batches via `mail.searchBatch` notification tagged with `searchId`
    "searchId": "srch-9"              // required if progressive=true
  }
  ```
- **Response `result`:**
  ```json
  {
    "query": "invoice from:stripe",
    "rows": [ /* InboxRow[] — full merged deduplicated results, newest first */ ],
    "partialErrors": {                // per-account warnings if some accounts failed while others succeeded
      "imap@old.net": "Search timed out"
    }
  }
  ```
- **Cancellation:** Supports `$/cancelRequest` (cancels underlying `AsyncThrowingStream` per `LiveMailService.swift:752`).

#### `mail.archive` — **[E]**
Removes the thread from Inbox (Gmail removes `INBOX` label; Outlook moves to Archive folder; IMAP `UID MOVE` to Archive). **Never deletes mail.** Also clears any active snooze/follow-up on the thread.

- **Backing:** `MailService.archive(threadKey:)` (`Protocols.swift:200`), `AppModel+Mail.swift`
- **Request `params`:** `{ "threadKey": "alex@work.co/t-101" }`
- **Response `result`:** `{ "ok": true, "threadKey": "alex@work.co/t-101" }`
- **Side Effects:** Optimistically updates local SQLite and pushes `mail.updated`; reverts and returns error if provider rejects.
- **Errors:** `-32001` (`NOT_FOUND`), `-32002` (`OFFLINE`), `-32603`.

#### `mail.unarchive` — **[E]**
Moves an archived thread back into Inbox. Explicit user action (Move to inbox / Undo archive).

- **Backing:** `MailService.unarchive(threadKey:)` (`Protocols.swift:204`)
- **Request `params`:** `{ "threadKey": "alex@work.co/t-101" }`
- **Response `result`:** `{ "ok": true, "threadKey": "alex@work.co/t-101" }`
- **Side Effects:** Pushes `mail.updated`.

#### `mail.markRead` — **[E]**
Marks a thread as read locally and on the remote mailbox, and clears any woken snooze marker (`LiveMailService.swift:792-810`).

- **Backing:** `MailService.markRead(threadKey:)` (`Protocols.swift:205`, `LiveMailService.swift:792-810`)
- **Request `params`:** `{ "threadKey": "alex@work.co/t-101" }`
- **Response `result`:** `{ "ok": true, "threadKey": "alex@work.co/t-101" }`
- **Behavior Note:** Mirrors `LiveMailService.swift:808-809` — marks read locally immediately and logs remote failure without blocking the reader; next sync reconciles if remote failed.

#### `mail.markUnread` — **[E]**
Marks a thread as unread locally and remotely. Reverts local cache and returns error if provider refuses (`Protocols.swift:206-207`).

- **Backing:** `MailService.markUnread(threadKey:)` (`Protocols.swift:207`)
- **Request `params`:** `{ "threadKey": "alex@work.co/t-101" }`
- **Response `result`:** `{ "ok": true, "threadKey": "alex@work.co/t-101" }`

#### `mail.setStarred` — **[E]**
Stars (Gmail) or flags (Outlook/IMAP `\Flagged`) a thread, or removes the star. Reverts and throws if provider fails (`Protocols.swift:208-209`).

- **Backing:** `MailService.setStarred(threadKey:_:)` (`Protocols.swift:209`)
- **Request `params`:** `{ "threadKey": "alex@work.co/t-101", "starred": true }`
- **Response `result`:** `{ "ok": true, "threadKey": "alex@work.co/t-101", "starred": true }`

#### `mail.snooze` — **[L]**
Hides the thread from the active inbox list locally until `until`. Touches **nothing** on the remote mail server (`Protocols.swift:219-220`).

- **Backing:** `MailService.snooze(threadKey:until:)` (`Protocols.swift:220`)
- **Request `params`:**
  ```json
  {
    "threadKey": "alex@work.co/t-101",
    "until": "2026-04-13T22:00:00.000Z"  // must be > now
  }
  ```
- **Response `result`:**
  ```json
  {
    "ok": true,
    "snooze": { "threadKey": "alex@work.co/t-101", "until": "2026-04-13T22:00:00.000Z", "snoozedAt": "...", "woke": false }
  }
  ```
- **Errors:** `-32602` if `until <= now`; `-32001` (`NOT_FOUND`).

#### `mail.unsnooze` — **[L]**
Brings a snoozed thread back into active inbox immediately ("Wake now" or Undo snooze). Local-only (`Protocols.swift:221-222`).

- **Backing:** `MailService.unsnooze(threadKey:)` (`Protocols.swift:222`)
- **Request `params`:** `{ "threadKey": "alex@work.co/t-101" }`
- **Response `result`:** `{ "ok": true, "threadKey": "alex@work.co/t-101" }`

#### `mail.markHandled` — **[L]**
Marks (or unmarks) a thread as handled locally without archiving it or modifying the remote mailbox. Records the thread's newest incoming `messageID` in `$WOOZY_MAIL_HOME/handled.json`; automatically clears if a newer incoming message later arrives (`AppModel+Handled.swift:6-64`).

- **Backing:** `HandledStore` (`AppModel+Handled.swift:13-64`)
- **Request `params`:**
  ```json
  {
    "threadKey": "alex@work.co/t-101",
    "handled": true                   // true = mark handled for current lastIncoming.id; false = clear mark
  }
  ```
- **Response `result`:**
  ```json
  {
    "ok": true,
    "threadKey": "alex@work.co/t-101",
    "handledMessageId": "m-2"         // null when handled=false
  }
  ```
- **Side Effects:** Emits `mail.updated`.

#### `mail.draftReply` — **[R]**
Calls the zero-tool AI engine (`BriefEngine.draft`) to generate reply prose from a user-chosen direction + user's `VoiceProfile` + optional calendar facts. Writes nothing, sends nothing (`Protocols.swift:183-186`).

- **Backing:** `MailService.draft(threadKey:direction:facts:)` (`Protocols.swift:186`), `AppModel+Mail.swift`
- **Request `params`:**
  ```json
  {
    "threadKey": "alex@work.co/t-101",
    "direction": "Confirm Thursday 2pm",
    "facts": ["Calendar shows 2pm-3pm free on Thu 16 Apr"]  // optional string[]; if omitted, bridge may compute calendar facts via CalendarModel when available
  }
  ```
- **Response `result`:**
  ```json
  {
    "threadKey": "alex@work.co/t-101",
    "draft": "Hi Sam,\n\nThursday 2pm works for me — feel free to send the invite over.\n\nCheers,\nAlex",
    "answering": "m-2"                // newest incoming messageID at draft time; UI should persist & pass back to mail.sendReply
  }
  ```
- **Cancellation:** Supports `$/cancelRequest`.
- **Errors:** `-32001`, `-32004` (`ENGINE_UNAVAILABLE`).

#### `mail.adjustDraft` — **[R]**
Revises existing reply draft text per an explicit user instruction (e.g. `"make it shorter"`, `"add that I'll bring slides"`). Zero tools, zero side effects (`Protocols.swift:188`).

- **Backing:** `MailService.adjustDraft(threadKey:draft:instruction:)` (`Protocols.swift:188`)
- **Request `params`:**
  ```json
  {
    "threadKey": "alex@work.co/t-101",
    "draft": "Hi Sam,\n\nThursday 2pm works...",
    "instruction": "Shorter and mention I'll bring the deck"
  }
  ```
- **Response `result`:**
  ```json
  {
    "threadKey": "alex@work.co/t-101",
    "draft": "Hi Sam,\n\nThursday 2pm works — I'll bring the deck.\n\nCheers,\nAlex"
  }
  ```
- **Errors:** `-32001`, `-32004` (`ENGINE_UNAVAILABLE`), `-32602` (empty `draft` or `instruction`).

#### `mail.sendReply` — **[E]**
Sends a plain-text reply on an existing thread. **ONLY invoked after explicit user Send action (and after any UI Undo-Send countdown expires).**

- **Backing:** `MailService.send(_: OutgoingReply)` (`Protocols.swift:189`), `SendFailure` (`Protocols.swift:15-38`), `ComposeFile` (`AppModel+Mail.swift:673-712`)
- **Request `params`:**
  ```json
  {
    "threadKey": "alex@work.co/t-101",
    "body": "Thursday 2pm works — I'll bring the deck.\n\nCheers,\nAlex",
    "replyAll": true,
    "files": [ /* ComposeFile[], optional default [] */ ],
    "answering": "m-2",               // string | null; if non-null, provider refuses with -32012 if a newer incoming message arrived
    "skipAttachmentCheck": false,     // set true only after user confirms "Send anyway" on -32013
    "sendAnyway": false               // set true only after user confirms resend on a draft previously flagged maySent=true
  }
  ```
- **Pre-Send Validation (inside bridge):**
  1. Verify non-empty trimmed `body`.
  2. Verify `ComposeFile.total(files) <= 25_000_000` (`-32014`).
  3. If `files.isEmpty && !skipAttachmentCheck && AttachmentCheck.mentions(body)` → return `-32013` (`MISSING_ATTACHMENT_CHECK`) without touching provider.
  4. Resolve any `.forwarded` `ComposeFile` attachments via `service.attachment(...)` before calling provider.
  5. Track `accountID` in bridge's `inFlightSendAccounts` set so `accounts.remove` refuses with `-32015` while in flight.
  6. On success, delete any matching reply draft in `DraftStore` and emit `mail.updated`.
- **Response `result`:**
  ```json
  {
    "sent": true,
    "threadKey": "alex@work.co/t-101",
    "messageId": "m-3"                // "" if provider (e.g. Outlook) returns none
  }
  ```
- **Errors:** `-32010` (`SEND_NOT_SENT`), `-32011` (`SEND_UNKNOWN_MAY_HAVE_SENT`), `-32012` (`SEND_NEWER_MESSAGE`), `-32013` (`MISSING_ATTACHMENT_CHECK`), `-32014` (`ATTACHMENT_TOO_LARGE`), `-32001`, `-32002`.

#### `mail.sendNew` — **[E]**
Sends a brand-new plain-text email (or forward). **ONLY invoked after explicit user Send action.**

- **Backing:** `MailService.sendNew(_: OutgoingEmail)` (`Protocols.swift:191`), `Compose.swift`
- **Request `params`:**
  ```json
  {
    "accountId": "alex@work.co",
    "to": ["sam@partner.io"],
    "cc": [],
    "bcc": [],
    "subject": "Follow-up from Tuesday",
    "body": "Hi Sam,\n...",
    "files": [ /* ComposeFile[], optional default [] */ ],
    "skipAttachmentCheck": false
  }
  ```
- **Validation:** Requires valid non-empty `accountId` belonging to an active account, at least one valid email in `to`/`cc`/`bcc`, non-empty `body` or `subject`, total attachment size ≤ 25 MB, and `AttachmentCheck` guard (`-32013`). Clears `DraftStore.newEmail` on success.
- **Response `result`:**
  ```json
  {
    "sent": true,
    "accountId": "alex@work.co",
    "messageId": "m-99"
  }
  ```
- **Errors:** `-32010`, `-32011`, `-32013`, `-32014`, `-32001`, `-32002`, `-32602`.

#### `mail.attachment` — **[R / Local Cache]**
Fetches an attachment on explicit user click (or small `.ics` invite parse), caches it privately on disk for the session, applies OS untrusted-file quarantine (**Windows Mark-of-the-Web `Zone.Identifier` ADS `ZoneId=3`**; macOS `com.apple.quarantine`), and returns the local file path.

- **Backing:** `MailService.attachment(threadKey:messageID:attachmentID:name:)` (`Protocols.swift:218`, `LiveMailService.swift:764-779`)
- **Request `params`:**
  ```json
  {
    "threadKey": "alex@work.co/t-101",
    "messageId": "m-2",
    "attachmentId": "att-1",
    "name": "proposal.pdf"            // fallback lookup key when Gmail rotates attachment IDs (LiveMailService.swift:762-769)
  }
  ```
- **Response `result`:**
  ```json
  {
    "localPath": "C:\\Users\\ethan\\AppData\\Local\\Temp\\woozy-att\\proposal.pdf",
    "name": "proposal.pdf",           // AttachmentNames.safe sanitized filename
    "size": 248120,
    "mimeType": "application/pdf",
    "quarantined": true               // MOTW Zone.Identifier written on Windows
  }
  ```
- **Security Invariant:** Bridge NEVER auto-executes or shell-opens the attachment; it only writes the quarantined file and returns `localPath` for the UI to reveal or save-as on explicit user action.

#### `mail.scheduled.list` — **[R]**
Lists all user-created scheduled emails (waiting, sending, failed), sorted soonest `sendAt` first.

- **Backing:** `ScheduledBook.emails` (`ScheduledSends.swift:235-270`)
- **Request `params`:** `{}`
- **Response `result`:**
  ```json
  {
    "items": [ /* ScheduledEmail[] */ ],
    "clockArmed": true
  }
  ```

#### `mail.scheduled.create` — **[L → Deferred E]**
Schedules a reply or new email to send automatically at a user-picked future time (`sendAt > now`). Copies any attached files into `$WOOZY_MAIL_HOME/scheduled-files/<id>/` so deleting/moving original files later won't break the send.

- **Backing:** `AppModel+Scheduled.swift` (`scheduleReply`, `scheduleCompose`), `ScheduledSends.swift`
- **Request `params`:**
  ```json
  {
    "sendAt": "2026-04-13T22:00:00.000Z",  // required, must be > now
    "accountId": "alex@work.co",
    "threadKey": "alex@work.co/t-101",     // null for new email, non-null for reply
    "replyAll": true,                      // default true
    "answering": "m-2",                    // string | null
    "to": ["sam@partner.io"],
    "cc": [],
    "bcc": [],
    "subject": "Re: Q2 launch timeline",
    "body": "Thursday 2pm works.",
    "files": [ /* ComposeFile[] */ ],
    "name": "Sam Patel",                   // display recipient label
    "skipAttachmentCheck": false
  }
  ```
- **Response `result`:**
  ```json
  {
    "item": { /* ScheduledEmail with state: "waiting" */ }
  }
  ```
- **Side Effects:** Persists `scheduled.json` atomically, deletes matching unsent draft in `DraftStore`, emits `mail.updated` & `status.changed`.
- **Errors:** `-32602` (`sendAt <= now` or invalid fields), `-32013`, `-32014`.

#### `mail.scheduled.update` — **[L]**
Reschedules (`sendAt`) and/or edits a scheduled email while `state != "sending"` (also used to retry a `.failed` item after user inspects/fixes it, which resets `state` to `"waiting"` and clears `reason`/`maySent`/`newer`).

- **Backing:** `ScheduledBook.reschedule` / edit (`ScheduledSends.swift`, `AppModel+Scheduled.swift`)
- **Request `params`:**
  ```json
  {
    "id": "8F6B2C10-...",
    "sendAt": "2026-04-14T22:00:00.000Z",  // optional; if present must be > now
    "subject": "Re: Q2 launch timeline",   // optional
    "body": "Updated text...",             // optional
    "to": ["sam@partner.io"],              // optional
    "cc": [],                              // optional
    "bcc": [],                             // optional
    "replyAll": true,                      // optional
    "retryFailed": false                   // required true to transition a failed item (especially maySent=true) back to waiting
  }
  ```
- **Response `result`:** `{ "item": { /* updated ScheduledEmail */ } }`
- **Safety Invariant:** Refuses with `-32015` if `item.state == "sending"`. If `item.maySent == true`, refuses transition to `"waiting"` unless `retryFailed == true` (forcing explicit UI confirmation).

#### `mail.scheduled.cancel` — **[L]**
Cancels a scheduled email (`state != "sending"`), optionally restoring it back into `DraftStore` (mirroring "Cancel & edit" in `AppModel+Scheduled.swift`), and removes its private attachment copies under `scheduled-files/<id>/`.

- **Backing:** `ScheduledBook.cancel` (`ScheduledSends.swift`, `AppModel+Scheduled.swift`)
- **Request `params`:**
  ```json
  {
    "id": "8F6B2C10-...",
    "restoreToDraft": true            // optional, default true: returns/saves text+files to DraftStore
  }
  ```
- **Response `result`:**
  ```json
  {
    "cancelled": true,
    "id": "8F6B2C10-...",
    "restoredDraft": { /* SavedDrafts.Reply or SavedDrafts.NewEmail, or null */ }
  }
  ```
- **Errors:** `-32001` (`NOT_FOUND`), `-32015` (already `"sending"`).

#### `mail.drafts.list` — **[R]**
Returns all persisted unsent drafts (`replies` map keyed by `threadKey` + optional `newEmail`).

- **Backing:** `DraftStore.load()` (`DraftStore.swift:56-99`)
- **Request `params`:** `{}`
- **Response `result`:** `{ "drafts": { /* SavedDrafts */ } }`

#### `mail.drafts.save` — **[L]**
Saves or updates a single reply draft (by `threadKey`) or the `newEmail` compose draft into `$WOOZY_MAIL_HOME/drafts.json` (0600, atomic). Does NOT touch remote mailbox Drafts folders.

- **Backing:** `DraftStore.save(_:)` (`DraftStore.swift:62-99`)
- **Request `params`:**
  ```json
  {
    "kind": "reply",                  // "reply" | "newEmail"
    "threadKey": "alex@work.co/t-101",// required when kind="reply"
    "reply": {                        // required when kind="reply"
      "text": "Draft in progress...",
      "replyAll": true,
      "files": [],
      "answering": "m-2",
      "maySent": false
    },
    "newEmail": null                  // required SavedDrafts.NewEmail object when kind="newEmail"
  }
  ```
- **Response `result`:** `{ "saved": true }`

#### `mail.drafts.delete` — **[L]**
Removes a reply draft or clears the `newEmail` draft. Removes `drafts.json` from disk when both `replies` and `newEmail` become empty (`DraftStore.swift:72-76`).

- **Backing:** `DraftStore.save(_:)` (`DraftStore.swift:62-99`)
- **Request `params`:**
  ```json
  {
    "kind": "reply",                  // "reply" | "newEmail"
    "threadKey": "alex@work.co/t-101" // required when kind="reply"
  }
  ```
- **Response `result`:** `{ "deleted": true }`

---

### 5.3 Accounts Methods (8)

#### `accounts.list` — **[R]**
Lists every discovered account (Gmail via `gog auth list`, Outlook & IMAP from `accounts.json`), including hidden Gmail accounts so the user can re-enable them, plus per-account signature, IMAP server metadata (host/port/security/username — **NEVER passwords/tokens**), and provider readiness (`gog` CLI status, Outlook client ID configured).

- **Backing:** `MailAccounts.listed` (`AppEnvironment.swift:120-165`), `AccountsList.swift`, `Signatures.swift`, `GmailSignIn.readiness()` (`GmailSignIn.swift`), `OutlookAccounts.load` (`OutlookAccounts.swift`), `IMAPAccounts.load` (`IMAPAccounts.swift`)
- **Request `params`:** `{}`
- **Response `result`:**
  ```json
  {
    "accounts": [
      {
        "account": { "id": "alex@work.co", "email": "alex@work.co", "kind": "gmail", "label": "Work", "colorIndex": 0 },
        "hidden": false,
        "signature": "Alex Chen\nProduct Lead",   // string | null
        "error": null,                           // current sync error string | null
        "imapConfig": null                       // non-null only for kind="imap": { imap: {host,port,security,username}, smtp: {host,port,security,username} }
      }
    ],
    "gmailReadiness": {
      "gogInstalled": true,
      "credentialsConfigured": true,
      "message": null
    },
    "outlookConfig": {
      "clientId": "00000000-...",                // string | null (public OAuth app ID, not a secret)
      "tenant": "common"
    }
  }
  ```

#### `accounts.updateMeta` — **[L]**
Updates an account's display `label`, `colorIndex`, `hidden` flag (Gmail show/hide), and/or `signature` in `accounts.json`, then reloads accounts if visibility changed.

- **Backing:** `MailAccounts` (`AppEnvironment.swift:166-236`), `SignatureStore` (`Signatures.swift:132-168`), `AppModel+Accounts.swift`
- **Request `params`:**
  ```json
  {
    "accountId": "alex@work.co",
    "label": "Work",                  // optional string (trimmed)
    "colorIndex": 2,                  // optional int (0..7)
    "hidden": false,                  // optional bool (Gmail only; unhiding reloads mail + calendar)
    "signature": "Alex Chen"          // optional string | null (null or "" clears signature)
  }
  ```
- **Response `result`:** `{ "ok": true, "account": { /* updated MailAccount */ } }`
- **Side Effects:** Calls `service.reloadAccounts` + `calendar.accountsChanged()` when `label`/`colorIndex`/`hidden` changes; emits `mail.updated` (and `calendar.updated` if Gmail visibility changed).

#### `accounts.addGmail` — **[E]**
Initiates Gmail sign-in via `gog auth add <email> --services gmail,calendar` using strict argument arrays (NEVER shell strings). Streams optional sign-in URL progress via `accounts.gmailProgress` notification while awaiting completion, then unhides/reloads mail and calendar.

- **Backing:** `GmailSignIn.add(_:)` (`Sources/WoozyMailGmail/GmailSignIn.swift`), `AddGmail.swift`, `AppModel+Accounts.swift`
- **Request `params`:**
  ```json
  {
    "email": "ethan@gmail.com",
    "label": "Personal",              // optional
    "colorIndex": 1                   // optional
  }
  ```
- **Response `result`:**
  ```json
  {
    "added": true,
    "account": { "id": "ethan@gmail.com", "email": "ethan@gmail.com", "kind": "gmail", "label": "Personal", "colorIndex": 1 }
  }
  ```
- **Cancellation:** Supports `$/cancelRequest` (terminates child `gog` process cleanly).
- **Security Invariant:** Only forwards OAuth URLs validated to `https://accounts.google.com/...` (`GmailSignIn.swift`). Never logs tokens.

#### `accounts.outlookDeviceStart` — **[E]**
Validates and saves Outlook `clientId` and `tenant` (`OutlookAccounts.isClientID`/`isTenant`), initiates Microsoft Entra OAuth 2.0 device-code flow (`OutlookAuth.startSignIn()`), stores the `DeviceCodePrompt` in an ephemeral bridge-memory session map (keyed by opaque `sessionId`), and returns user-facing code & sanitized verification link.

- **Backing:** `OutlookAuth.startSignIn()` (`Sources/WoozyMailOutlook/OutlookAuth.swift:131-145`), `AddOutlook.swift` (`AddOutlookModel.safeLink`)
- **Request `params`:**
  ```json
  {
    "clientId": "12345678-1234-1234-1234-1234567890ab",  // optional if already saved in accounts.json
    "tenant": "common",                                  // optional, default "common"
    "label": "Outlook",                                  // optional
    "colorIndex": 3                                      // optional
  }
  ```
- **Response `result`:**
  ```json
  {
    "sessionId": "odc-7a91c3...",
    "userCode": "ABCD-EFGH",
    "verificationUrl": "https://microsoft.com/devicelogin", // validated https URL via safeLink
    "message": "To sign in, use a web browser to open...",
    "expiresAt": "2026-04-12T04:30:00.000Z",
    "intervalSeconds": 5
  }
  ```
- **Security Invariant:** The raw `device_code` secret stays exclusively in bridge RAM inside the session table and is **NEVER** sent to the UI or written to disk.

#### `accounts.outlookDevicePoll` — **[E]**
Performs one non-blocking poll step (or cancels an active session) for an Outlook device-code session created by `accounts.outlookDeviceStart`. On authorization completion, stores the refresh token in the OS Credential Store (Windows Credential Manager / macOS Keychain), adds the account to `accounts.json`, deletes the in-memory `sessionId`, and reloads `MailService`.

- **Backing:** `OutlookAuth` (`Sources/WoozyMailOutlook/OutlookAuth.swift:147-200` — **see §8.1 gap: add single-step `pollOnce(prompt:)` method**), `OutlookAccounts`, `AppModel+Accounts.swift`
- **Request `params`:**
  ```json
  {
    "sessionId": "odc-7a91c3...",
    "cancel": false                   // optional; if true, destroys session immediately without polling
  }
  ```
- **Response `result`:**
  ```json
  {
    "status": "pending",              // "pending" | "slowDown" | "completed" | "expired" | "declined" | "cancelled" | "failed"
    "intervalSeconds": 5,             // updated polling backoff if Microsoft returns slow_down
    "account": null,                  // MailAccount when status == "completed"
    "error": null                     // human-readable error when status == "failed" | "expired" | "declined"
  }
  ```
- **Security Invariant:** Refresh/access tokens are written strictly to the OS credential store and NEVER included in RPC responses or logs.

#### `accounts.testImap` — **[E]**
Tests IMAP and SMTP connectivity and credentials over TLS 1.2+ (system trust store validation only) without persisting anything. Used for "Test connection" in the Add IMAP form.

- **Backing:** `IMAPAccounts.swift` (`ProviderTable.lookup`, `isOAuthOnly`, `ServerSettings`), `IMAPProvider` / `SMTPClient`
- **Request `params`:**
  ```json
  {
    "email": "alex@fastmail.com",
    "password": "app-password-here",  // EPHEMERAL: scrubbed from all RPC debug logs; zeroed/dropped after test
    "imap": { "host": "imap.fastmail.com", "port": 993, "security": "tls", "username": "alex@fastmail.com" },     // optional: auto-looked-up via ProviderTable if omitted
    "smtp": { "host": "smtp.fastmail.com", "port": 465, "security": "tls", "username": "alex@fastmail.com" },     // optional: auto-looked-up via ProviderTable if omitted
    "confirmGuessedServers": false    // MUST be true if ProviderTable guessed hostnames (needsConfirm=true)
  }
  ```
- **Response `result`:**
  ```json
  {
    "ok": true,
    "resolvedImap": { "host": "imap.fastmail.com", "port": 993, "security": "tls", "username": "alex@fastmail.com" },
    "resolvedSmtp": { "host": "smtp.fastmail.com", "port": 465, "security": "tls", "username": "alex@fastmail.com" },
    "needsConfirm": false,
    "imapOk": true,
    "smtpOk": true,
    "archiveFolder": "Archive",
    "message": "Connected to IMAP and SMTP."
  }
  ```
- **Security Invariants:**
  - Rejects OAuth-only domains (`-32016`).
  - Rejects guessed servers without `confirmGuessedServers: true` (`-32017`) BEFORE sending password over the wire (`SECURITY.md` credential phishing protection).
  - Only `"tls"` or `"starttls"` allowed (`-32022` on anything else). TLS 1.2+ system certificate validation only; never "accept anyway".

#### `accounts.addImap` — **[E]**
Tests IMAP/SMTP credentials (applying the exact same guards as `accounts.testImap`), stores the password strictly in the OS credential store (Windows Credential Manager / macOS Keychain), writes non-secret metadata to `accounts.json`, and reloads `MailService`.

- **Backing:** `IMAPAccounts.save`, `PasswordStore`, `AppModel+Accounts.swift`
- **Request `params`:**
  ```json
  {
    "email": "alex@fastmail.com",
    "password": "app-password-here",  // EPHEMERAL: scrubbed from logs, stored only in OS Credential Store
    "label": "Fastmail",              // optional
    "colorIndex": 4,                  // optional
    "imap": { "host": "imap.fastmail.com", "port": 993, "security": "tls", "username": "alex@fastmail.com" },
    "smtp": { "host": "smtp.fastmail.com", "port": 465, "security": "tls", "username": "alex@fastmail.com" },
    "confirmGuessedServers": false
  }
  ```
- **Response `result`:**
  ```json
  {
    "added": true,
    "account": { "id": "alex@fastmail.com", "email": "alex@fastmail.com", "kind": "imap", "label": "Fastmail", "colorIndex": 4 }
  }
  ```
- **Errors:** `-32016`, `-32017`, `-32022`, `-32602`, `-32603` (auth failure; password is NOT persisted if connection test fails).

#### `accounts.remove` — **[E]**
Removes an account from Woozy Mail. Refuses if any outgoing send for that account is currently in-flight (`-32015`, `AppModel+Accounts.swift:33-41`).
- **Gmail:** Marks `hidden: true` in `accounts.json` (leaves `gog` CLI credentials untouched; returns manual revoke command `gog auth remove '<email>'`).
- **Outlook:** Removes account from `accounts.json` and deletes refresh token from OS credential store.
- **IMAP:** Removes account from `accounts.json` and deletes password from OS credential store.
- In all cases: purges cached threads for the removed account via `service.reloadAccounts(renewing: [], forgetting: [accountId])` and updates calendar via `calendar.accountsChanged()`.

- **Backing:** `AppModel+Accounts.swift`, `AccountsList.swift`, `AppEnvironment.swift`
- **Request `params`:** `{ "accountId": "alex@fastmail.com" }`
- **Response `result`:**
  ```json
  {
    "removed": true,
    "accountId": "alex@fastmail.com",
    "kind": "imap",
    "manualRevokeCommand": null       // "gog auth remove 'alex@gmail.com'" for Gmail, else null
  }
  ```
- **Errors:** `-32001`, `-32015` (`ACCOUNT_BUSY_SENDING`).

---

### 5.4 Calendar Methods (7)

#### `calendar.snapshot` — **[R]**
Returns all known calendars (with hidden/selected states), loaded time window, and cached/loaded events for the requested date range.

- **Backing:** `CalendarModel.swift`, `CalendarPeriod.swift`, `CalendarModels.swift`
- **Request `params`:**
  ```json
  {
    "from": "2026-04-12T00:00:00.000Z",  // optional ISO-8601; defaults to current loaded window
    "to": "2026-04-19T00:00:00.000Z",    // optional ISO-8601
    "includeHidden": false               // optional, default false (when true returns events from hidden calendars too)
  }
  ```
- **Response `result`:**
  ```json
  {
    "seq": 8,
    "available": true,
    "syncing": false,
    "error": null,
    "loadedFrom": "2026-04-06T00:00:00.000Z",
    "loadedTo": "2026-04-20T00:00:00.000Z",
    "calendars": [ /* CalendarInfo[] */ ],
    "hiddenCalendarIds": ["holidays@group.v.calendar.google.com"],
    "events": [ /* CalendarEvent[] sorted by start ascending */ ]
  }
  ```

#### `calendar.refresh` — **[R]**
Fetches fresh calendars and events from the calendar source for the requested window (defaulting to current view span ± buffer), updates `calendar.json` cache, and pushes `calendar.updated`. Reads only.

- **Backing:** `CalendarModel.refresh` / `load` (`CalendarModel.swift`)
- **Request `params`:**
  ```json
  {
    "from": "2026-04-06T00:00:00.000Z",  // optional; defaults to active window
    "to": "2026-04-20T00:00:00.000Z"     // optional
  }
  ```
- **Response `result`:**
  ```json
  {
    "refreshed": true,
    "loadedFrom": "2026-04-06T00:00:00.000Z",
    "loadedTo": "2026-04-20T00:00:00.000Z",
    "eventCount": 24,
    "error": null
  }
  ```

#### `calendar.createEvent` — **[E]**
Creates a new event on the chosen writable calendar (never invites other attendees unless explicitly modeled; mirrors `CalendarSource.create`).

- **Backing:** `CalendarModel.createEvent` (`CalendarModel.swift`), `CalendarModels.swift` (`EventDraft`)
- **Request `params`:**
  ```json
  {
    "calendarId": "primary",
    "accountEmail": "alex@work.co",
    "draft": { /* EventDraft */ }
  }
  ```
- **Validation:** Verifies `title` non-empty, `end > start`, target calendar exists and `canEdit == true`.
- **Response `result`:**
  ```json
  {
    "event": { /* created CalendarEvent */ }
  }
  ```
- **Side Effects:** Updates cache and emits `calendar.updated`.

#### `calendar.updateEvent` — **[E]**
Updates an existing event (including time/date drag/retime, title, notes, location, free/busy, reminder, repeat rule).

- **Backing:** `CalendarModel.updateEvent` (`CalendarModel.swift:1583-1585`), `SeriesScope.swift:6-13`
- **Request `params`:**
  ```json
  {
    "eventId": "primary/evt-101",     // composite CalendarEvent.id
    "draft": { /* EventDraft */ },
    "scope": "single"                 // "single" | "future" | "all" (required if event.isRecurring, ignored otherwise)
  }
  ```
- **Safety Invariant (`CalendarModel.swift:1583-1585`):** Bridge MUST enforce `canChange(event)` (`calendar.canEdit && event.guestCount == 0`) and return `-32018` (`CANNOT_EDIT_GUEST_EVENT`) if violated, so editing never silently blasts calendar update emails to guests.
- **Response `result`:** `{ "event": { /* updated CalendarEvent */ } }`

#### `calendar.deleteEvent` — **[E]**
Deletes a user-owned calendar event (with explicit `SeriesScope` for recurring events).

- **Backing:** `CalendarModel.deleteEvent` (`CalendarModel.swift`), `SeriesScope.swift`
- **Request `params`:**
  ```json
  {
    "eventId": "primary/evt-101",
    "scope": "single"                 // "single" | "future" | "all"
  }
  ```
- **Safety Invariant:** Enforces `canChange(event)` (`canEdit && guestCount == 0` → `-32018`).
- **Response `result`:** `{ "deleted": true, "eventId": "primary/evt-101" }`

#### `calendar.freeTimes` — **[R]**
Computes open slots and formatted human-readable share text across the user's visible calendars (respecting `dayStartsHour`, `showsWeekends`, `secondTimeZone`, and `clock` preferences). Refuses to claim a day is free if that day is outside the loaded calendar range (`CalendarModel.swift`, `FreeTimes.swift`).

- **Backing:** `FreeTimes` (`Sources/WoozyMail/FreeTimes.swift:19-24`), `CalendarModel.freeTimes` (`CalendarModel.swift`)
- **Request `params`:**
  ```json
  {
    "range": "nextThreeWorkdays",     // "nextThreeWorkdays" | "todayAndTomorrow" | "thisWeek" | "nextWeek"
    "minimumMinutes": 30,             // optional, default 30
    "startHour": 9,                   // optional, defaults to working hours / preferences
    "endHour": 17                     // optional
  }
  ```
- **Response `result`:**
  ```json
  {
    "outcome": "ready",               // "ready" | "notLoaded" | "noneOpen"
    "slots": [
      { "start": "2026-04-13T00:00:00.000Z", "end": "2026-04-13T02:30:00.000Z", "day": "2026-04-13" }
    ],
    "formattedText": "Mon 13 Apr: 10am–12:30pm\nTue 14 Apr: 2pm–5pm",
    "secondTimeZone": "America/Los_Angeles"  // string | null
  }
  ```

#### `calendar.respondInvite` — **[E]**
Sends an explicit RSVP (`accepted`, `tentative`, or `declined`) to a calendar invitation, callable either from a Calendar event (`eventId`) or from an Email invitation banner (`threadKey`).

- **Backing:** `CalendarModel+Answers.swift:40-83`, `AppModel+Invites.swift:194-223`, `Invitation.swift`
- **Request `params`:**
  ```json
  {
    "eventId": "primary/evt-202",     // provide eventId OR threadKey (mutually exclusive)
    "threadKey": null,                // alternative when responding from an email invite
    "answer": "accepted",             // "accepted" | "tentative" | "declined"
    "wholeSeries": false              // optional bool, default false
  }
  ```
- **Response `result`:**
  ```json
  {
    "ok": true,
    "answer": "accepted",
    "event": { /* updated CalendarEvent | null */ }
  }
  ```
- **Side Effects:** Emits `calendar.updated` (and `mail.updated` if triggered via `threadKey`).

---

### 5.5 Tasks Methods (10)

#### `tasks.snapshot` — **[R]**
Returns the Today task list (`TaskListSource`), full open/done tasks for table/board views, available project names, and undo capability state.

- **Backing:** `TasksModel.swift`, `TaskList.swift`, `DatabaseProjects.swift`, `WoozyTodoBridge.swift`, `SampleTaskList.swift`
- **Request `params`:**
  ```json
  {
    "includeDone": false,             // optional, default false
    "projectId": null                 // optional int filter; null returns all
  }
  ```
- **Response `result`:**
  ```json
  {
    "seq": 5,
    "backend": "sqlite",              // "demo" | "woozyctl" | "sqlite"
    "available": true,
    "today": [ /* TodoItem[] — due today / overdue / in-progress */ ],
    "all": [ /* TodoItem[] — filtered per includeDone & projectId */ ],
    "projects": [ /* ProjectSummary[] */ ],
    "lastUndoChangeId": "chg-12",     // string | null (most recent undoable changeId in session)
    "error": null
  }
  ```

#### `tasks.add` — **[E]**
Creates a new task explicitly requested by the user (either from Quick Add, Tasks screen, or Make Task). Never invoked automatically.

- **Backing:** `ProjectSource.addStep` / `TodoBridge.addTask` / `TodoWrites.swift`, `TasksModel.swift`
- **Request `params`:**
  ```json
  {
    "title": "Review PR #42",
    "dueDate": "2026-04-12",          // "YYYY-MM-DD" | null
    "dueTime": "16:00",               // "HH:mm" | null
    "projectId": null,                // int | null (or projectName string)
    "projectName": null,              // optional string lookup if projectId omitted
    "priority": "medium",             // "critical"|"high"|"medium"|"low", default "medium"
    "section": null,                  // "morning"|"afternoon"|"evening"|null
    "recurring": null,                // string | null (e.g. "daily", "weekly:mon")
    "description": null,              // string | null
    "isIdea": false,                  // optional bool
    "threadKey": null                 // optional: if created from an email, links TaskLink in MailStore
  }
  ```
- **Response `result`:**
  ```json
  {
    "task": { /* created TodoItem */ },
    "changeId": "chg-441"             // string | null (pass to tasks.undo)
  }
  ```
- **Side Effects:** Emits `tasks.updated` (and `mail.updated` if `threadKey` provided).

#### `tasks.complete` — **[E]**
Marks a task as `done` explicitly on user click/key. Handles recurring task rollover in `TodoWrites.swift` and returns a `changeId` so the user can immediately Undo.

- **Backing:** `TaskListSource.complete(id:)`, `ProjectSource.setStatus(task:status:"done")`, `TodoWrites.swift:95-143`
- **Request `params`:** `{ "taskId": 42 }`
- **Response `result`:**
  ```json
  {
    "ok": true,
    "taskId": 42,
    "changeId": "chg-442",            // string | null (pass to tasks.undo or tasks.uncomplete)
    "nextRecurringTaskId": null       // int | null if a recurring task spawned its next occurrence
  }
  ```
- **Side Effects:** Emits `tasks.updated` (and `mail.updated` if the task is linked to an inbox `TaskLink`).

#### `tasks.uncomplete` — **[E]**
Reopens a completed task back to `todo` (`completed_at = NULL`, `completed_by = NULL`).

- **Backing:** `ProjectStore.setStatus(task:status:"todo")` (`ProjectStore.swift:395-401`), `TodoDatabase.undoComplete` (`TodoWrites.swift:145-172`), `ProjectsModel.swift:1045-1065`
- **Request `params`:**
  ```json
  {
    "taskId": 42,
    "changeId": null                  // optional: required when backend is `woozyctl` (which only reopens via undo of session changeId)
  }
  ```
- **Backend Divergence Note (Audit Finding §8.3):**
  - On `sqlite` (`DatabaseProjects`) and `demo`: directly reopens any completed task (`status = "todo"`), or if `changeId` is supplied, uses `undoComplete` (which also cleans up any rolled-over recurring successor).
  - On `woozyctl`: `woozyctl` keeps completed tasks done unless reversed with `changeId` (`ProjectsModel.swift:1045-1065`). If `backend == "woozyctl"` and no valid session `changeId` exists, returns `-32020` (`UNDO_CONFLICT`) with an explicit message.
- **Response `result`:** `{ "ok": true, "task": { /* reopened TodoItem */ } }`

#### `tasks.update` — **[E]**
Updates one or more fields on an existing task. Only fields present in `params` are modified; explicit `null` clears nullable fields (`dueDate`, `dueTime`, `projectId`, `section`, `description`).

- **Backing:** `ProjectStore.swift` (`rename`, `setDue`, `setStatus`, `moveTask`, `setIdea`), `TodoWrites.swift`
- **Request `params`:**
  ```json
  {
    "taskId": 42,
    "title": "Finalize bridge spec",  // optional string
    "status": "in_progress",          // optional "todo" | "in_progress" | "done" (NOT "skipped")
    "priority": "high",               // optional "critical" | "high" | "medium" | "low"
    "dueDate": "2026-04-13",          // optional "YYYY-MM-DD" | null
    "dueTime": "14:00",               // optional "HH:mm" | null
    "section": "afternoon",           // optional string | null
    "projectId": 3,                   // optional int | null (null moves task to loose)
    "isIdea": false,                  // optional bool
    "description": "See §5"           // optional string | null
  }
  ```
- **Response `result`:** `{ "ok": true, "task": { /* updated TodoItem */ } }`
- **Side Effects:** Emits `tasks.updated`.

#### `tasks.delete` — **[E — Safety-Guarded]**
> **CRITICAL AUDIT FINDING (see §8.2):** Per `CONTRACT.md` ("Woozy Mail never deletes anything... Nothing is sent, archived, deleted, completed or created on its own") and `ProjectStore.swift:372` (which explicitly refuses `status = 'skipped'`), the existing Swift core (`ProjectStore` / `WoozyTodoBridge`) intentionally has **no arbitrary hard-delete API** — only `undo(changeId)` deletes a brand-new untouched task created in the current session.

- **Request `params`:**
  ```json
  {
    "taskId": 42,
    "changeId": null,                 // optional: if reversing a just-created task via Undo
    "confirmSoftArchive": false       // explicit user confirmation flag
  }
  ```
- **Contract-Compliant Behavior Specification:**
  1. If `changeId` is supplied (undoing a task created in this session that hasn't been edited): delegates to `tasks.undo(changeId)` (safe rollback of just-created row).
  2. Otherwise, **NEVER hard-delete rows from `woozy.db`**. If `confirmSoftArchive == true`, marks the task soft-archived/cancelled (`status = "skipped"`, logged in `task_events` with `actor = "woozy-mail"`, reversible via `tasks.undo` returning a `changeId`) — requiring a small, audited opt-in method on `ProjectStore` in Phase 2 (`archiveTask(id:)`). If `confirmSoftArchive != true`, returns `-32022` (`SAFETY_VIOLATION`) explaining that hard deletion is forbidden.
  3. On `woozyctl` backend where soft-delete is unsupported, returns `-32003` (`STORE_UNAVAILABLE`) unless `changeId` is provided.
- **Response `result`:**
  ```json
  {
    "deleted": true,
    "mode": "softArchived",           // "undoneCreate" | "softArchived"
    "taskId": 42,
    "changeId": "chg-445"
  }
  ```

#### `tasks.undo` — **[E]**
Reverses a prior task mutation identified by `changeId` (create, complete, or soft-archive). Refuses with `-32020` (`UNDO_CONFLICT`) if the task was edited since that change (`Protocols.swift:174`, `TodoWrites.swift`).

- **Backing:** `TodoBridge.undoChange(id:)`, `ProjectSource.undo(changeID:)`, `TodoDatabase.undoComplete`
- **Request `params`:** `{ "changeId": "chg-442" }`
- **Response `result`:** `{ "undone": true, "changeId": "chg-442" }`
- **Side Effects:** Emits `tasks.updated` (and `mail.updated` if a linked email task changed).

#### `tasks.parseQuickAdd` — **[R]**
Pure, deterministic, zero-write parser for quick-add natural-language task input (e.g., `"Pay rent tomorrow 9am every month"`).

- **Backing:** `parseDueText(_:now:)` (`Sources/WoozyTodoCore/DueDates.swift:34-55`), `SmartCapture.swift`
- **Request `params`:**
  ```json
  {
    "text": "Pay rent tomorrow 9am every month",
    "now": null                       // optional ISO-8601 anchor for deterministic testing; defaults to bridge clock
  }
  ```
- **Response `result`:**
  ```json
  {
    "title": "Pay rent",
    "dueDate": "2026-04-13",          // "YYYY-MM-DD" | null
    "dueTime": "09:00",               // "HH:mm" | null
    "recurring": "monthly",           // string | null
    "repeatWords": "every month",     // string | null
    "dueLabel": "Tomorrow, 9 am"      // human-readable chip preview | null
  }
  ```

#### `tasks.sticky.get` — **[R]**
Reads either today's daily sticky note (`sticky/YYYY-MM-DD.md` under `$WOOZY_TODO_HOME`, rolling over at 4:00 am local time per `StickyJournal.swift`) or a specific task's sticky note (`taskId != null`). Returns a `base` revision token/snapshot for 3-way line merge on save.

- **Backing:** `StickyJournal` (`Sources/WoozyTodoCore/StickyJournal.swift`), `StickyFile` (`Sources/WoozyTodoCore/StickyNote.swift:33-90`), `TodoDatabase` task stickies (`StickyNote.swift:249-307`)
- **Request `params`:**
  ```json
  {
    "date": null,                     // optional "YYYY-MM-DD"; null = current journal day (4am rollover)
    "taskId": null                    // optional int; if non-null, reads per-task sticky from woozy.db instead of daily file
  }
  ```
- **Response `result`:**
  ```json
  {
    "scope": "daily",                 // "daily" | "task"
    "date": "2026-04-12",             // non-null for daily
    "taskId": null,                   // non-null for task
    "content": "- Buy coffee\n- Call dentist",
    "base": "- Buy coffee\n- Call dentist",  // opaque base text to echo back on tasks.sticky.save for 3-way merge
    "updatedAt": "2026-04-12T03:00:00.000Z"
  }
  ```

#### `tasks.sticky.save` — **[L]**
Persists sticky note edits using `StickyFile.commit(base:mine:)` 3-way line merge (`StickyNote.swift:81-88`, `StickyMerge.merge`) so concurrent edits from another tool or tab are never clobbered.

- **Backing:** `StickyFile.commit(base:mine:)` (`StickyNote.swift:81-88`), `TodoDatabase.setTaskSticky` (`StickyNote.swift:249-307`)
- **Request `params`:**
  ```json
  {
    "date": null,                     // optional "YYYY-MM-DD" for daily sticky
    "taskId": null,                   // optional int for per-task sticky
    "base": "- Buy coffee\n- Call dentist",
    "content": "- Buy coffee\n- Call dentist\n- Pack charger"
  }
  ```
- **Response `result`:**
  ```json
  {
    "saved": true,
    "mergedContent": "- Buy coffee\n- Call dentist\n- Pack charger",  // authoritative post-merge text (UI adopts if concurrent lines merged)
    "hadConcurrentMerge": false
  }
  ```
- **Side Effects:** Emits `tasks.updated` if `taskId != null`.

---

### 5.6 Projects Methods (8)

#### `projects.snapshot` — **[R]**
Returns all projects, per-project details (`steps` + `external` dependencies), loose tasks (no project), custom step/stage labels (`step-labels.json`), per-project flow directions, and planner capability.

- **Backing:** `ProjectsModel.swift`, `Projects.swift`, `StepLabelStore.swift`, `SampleProjects.swift`
- **Request `params`:**
  ```json
  {
    "includeArchived": false          // optional, default false
  }
  ```
- **Response `result`:**
  ```json
  {
    "seq": 6,
    "status": "ready",                // "loading" | "ready" | "unavailable" | "error"
    "error": null,
    "projects": [ /* ProjectSummary[] */ ],
    "details": {
      "3": {
        "project": { /* ProjectSummary */ },
        "steps": [ /* ProjectStep[] */ ],
        "external": [ /* ExternalStep[] */ ]
      }
    },
    "loose": [ /* ProjectStep[] */ ],
    "labels": { "42": "Phase 1" },    // [stepIdString: label] from step-labels.json
    "directions": { "3": "horizontal" }, // per-project FlowAxis overrides ("horizontal"|"vertical")
    "defaultDirection": "horizontal",
    "canPlan": false                  // false on Windows unless planner engine is wired
  }
  ```

#### `projects.flowLayout` — **[R]**
Runs the pure-Foundation topological DAG layout algorithm (`FlowLayout(detail:ghosts:)`, `Sources/WoozyMailCore/FlowLayout.swift:19-362`) for a single project, returning columns, merged stage cards, links, outside stubs, pass-through slots, reading order, and "where it's at" summary so the Windows UI renders the exact same dependency tree as macOS without duplicating graph logic.

- **Backing:** `FlowLayout` (`Sources/WoozyMailCore/FlowLayout.swift:19-362`), `StepMove.plan` (`StepMove.swift:43-60`)
- **Request `params`:**
  ```json
  {
    "projectId": 3,
    "axis": "horizontal",             // optional "horizontal" | "vertical"; defaults to saved direction for project
    "includeGeometry": false          // optional; when true (after Phase 2 removes CoreGraphics from FlowGeometry), returns Double x/y/width/height rects
  }
  ```
- **Response `result`:**
  ```json
  {
    "projectId": 3,
    "axis": "horizontal",
    "goalId": 55,                     // int | null (final sink step)
    "columns": [
      {
        "index": 0,
        "cards": [
          {
            "id": "card-41",
            "stepIds": [41],          // >1 when sequential single-chain steps collapse into a stage card
            "label": "Phase 1",       // from step-labels.json | null
            "standing": "done"        // "doingNow" | "canStart" | "waiting" | "done"
          }
        ]
      }
    ],
    "nodes": [
      {
        "stepId": 42,
        "column": 1,
        "row": 0,
        "standing": "doingNow",
        "waitingOnNames": ["Write audit spec"],
        "isExternal": false
      }
    ],
    "links": [
      { "fromStepId": 41, "toStepId": 42, "isImplied": false, "isIgnored": false, "passThroughColumns": [] }
    ],
    "outsideStubs": [ /* ExternalStep[] linked into this project */ ],
    "readingOrder": [41, 42, 55],
    "whereItsAt": "1 doing now · 2 can start",
    "geometry": null                  // optional Double-based { width, height, cardRects, linkPaths }
  }
  ```
- **Errors:** `-32001` (`NOT_FOUND`).

#### `projects.create` — **[E]**
Creates a new project (optionally promoting an existing loose task `fromTaskId` or seeding initial `steps`).

- **Backing:** `ProjectSource.createProject(name:icon:color:fromTask:)` (`Projects.swift`, `ProjectsModel.swift`)
- **Request `params`:**
  ```json
  {
    "name": "Windows Port",
    "icon": "laptop",                 // optional string | null
    "color": "#3B82F6",               // optional "#RRGGBB" | null
    "fromTaskId": null,               // optional int: promote an existing loose task into this new project
    "steps": ["Audit bridge", "Build Swift target"] // optional string[]: initial sequential or parallel steps
  }
  ```
- **Response `result`:**
  ```json
  {
    "project": { /* ProjectSummary */ },
    "detail": { /* ProjectDetail */ }
  }
  ```
- **Side Effects:** Emits `tasks.updated`.

#### `projects.addStep` — **[E]**
Adds a new step inside a project (or as an idea/backlog item), optionally declaring prerequisite step IDs (`after`).

- **Backing:** `ProjectSource.addStep(project:title:after:idea:)` (`Projects.swift`, `ProjectsModel.swift`)
- **Request `params`:**
  ```json
  {
    "projectId": 3,
    "title": "Implement JSON-RPC dispatcher",
    "after": [42],                    // optional [Int], default []
    "isIdea": false                   // optional bool, default false
  }
  ```
- **Response `result`:**
  ```json
  {
    "step": { /* created ProjectStep */ },
    "changeId": "chg-501"
  }
  ```
- **Side Effects:** Emits `tasks.updated`.

#### `projects.updateStep` — **[E]**
Updates an existing step's title, status, idea flag, parent project, or explicit dependency links (`addAfter` / `removeAfter`).

- **Backing:** `ProjectsModel.swift`, `ProjectStore.swift` (`rename`, `setStatus`, `setIdea`, `moveTask`, `addDependency`, `removeDependency`)
- **Request `params`:**
  ```json
  {
    "stepId": 42,
    "title": "Audit JSON-RPC bridge", // optional
    "status": "in_progress",          // optional "todo" | "in_progress" | "done"
    "priority": "high",               // optional "critical" | "high" | "medium" | "low"
    "isIdea": false,                  // optional bool
    "projectId": 3,                   // optional int | null (null = move to loose)
    "addAfter": [41],                 // optional [Int] prerequisites to add (cycle-checked)
    "removeAfter": []                 // optional [Int] prerequisites to remove
  }
  ```
- **Validation:** Adding a prerequisite that creates a dependency cycle returns `-32019` (`STEP_MOVE_REFUSED`, `data.reason = "loop"`).
- **Response `result`:** `{ "step": { /* updated ProjectStep */ } }`

#### `projects.moveStep` — **[E]**
Moves an open step in a project's dependency tree to sit after `afterStepId` (or to the start/root when `afterStepId` is `null`), using the exact deterministic graph rewire planner `StepMove.plan(moving:after:steps:)` (`Sources/WoozyMailCore/StepMove.swift:43-60`) and executing `applyPlan(add:remove:order:[])` atomically.

- **Backing:** `StepMove.plan` (`StepMove.swift:43-60`), `ProjectSource.applyPlan` (`ProjectsModel.swift`)
- **Request `params`:**
  ```json
  {
    "projectId": 3,
    "stepId": 45,
    "afterStepId": 42                 // int | null (null = move to start with no prerequisites)
  }
  ```
- **Response `result`:**
  ```json
  {
    "moved": true,
    "addedLinks": [ { "fromStepId": 42, "toStepId": 45 } ],
    "removedLinks": [ { "fromStepId": 40, "toStepId": 45 } ],
    "detail": { /* updated ProjectDetail */ }
  }
  ```
- **Errors:** `-32019` (`STEP_MOVE_REFUSED`) with `data.reason` ∈ `{"notOpen", "itself", "loop", "unchanged", "notOnTree"}` — writes NOTHING on refusal.

#### `projects.setStepLabel` — **[L]**
Sets or clears the human-readable stage/card label on a step (cleaned via `StepLabels.clean` to max 40 chars, `StepLabels.swift:11-17`). Persists strictly to `$WOOZY_MAIL_HOME/step-labels.json` (`FileStepLabelStore`) for every positive step ID belonging to the same stage card (`ProjectsModel.swift:1489-1504`); never modifies `woozy.db`.

- **Backing:** `StepLabels.clean` (`StepLabels.swift:11-17`), `FileStepLabelStore` (`StepLabelStore.swift`), `ProjectsModel.swift:1489-1504`
- **Request `params`:**
  ```json
  {
    "projectId": 3,                   // optional (used to resolve multi-step stage card siblings)
    "stepId": 42,
    "label": "Phase 1"                // string | null (empty/whitespace clears label)
  }
  ```
- **Response `result`:**
  ```json
  {
    "stepIds": [42, 43],              // all step IDs in the stage card whose label was updated
    "label": "Phase 1"                // cleaned label, or null if cleared
  }
  ```

#### `projects.setStepDue` — **[E]**
Sets or clears a step's due date (accepting either an exact `"YYYY-MM-DD"` date, `null` to clear, or natural-language `text` parsed by `ProjectsModel.dueDay(from:now:)`).

- **Backing:** `ProjectSource.setDue(task:day:)` (`Projects.swift`), `ProjectsModel.dueDay` (`ProjectsModel.swift`)
- **Request `params`:**
  ```json
  {
    "stepId": 42,
    "dueDate": "2026-04-16",          // "YYYY-MM-DD" | null (ignored if `text` is non-null)
    "text": null,                     // optional natural-language date ("next fri", "in 3 days")
    "clearTime": false                // optional bool, default false
  }
  ```
- **Response `result`:**
  ```json
  {
    "ok": true,
    "stepId": 42,
    "dueDate": "2026-04-16",
    "dueTime": null
  }
  ```

---

### 5.7 Settings & Profile Methods (5)

#### `settings.get` — **[R]**
Returns all 55 typed `Preferences.Key` values (defaults merged with user overrides from `$WOOZY_MAIL_HOME/settings.json`), plus UI/theme persistence fields (`theme`, `accent`, `themeColours`, `homeShown`, `homeWallpaper`, `calendarHidden`, `treeDirections`) and allowed choice metadata.

- **Backing:** `Preferences.swift:395-560`, `AppModel+Theme.swift`, `AppModel+Home.swift`, `Theme.swift:60-64`, `ThemeColours.swift:5-48`
- **Request `params`:** `{}` (or `{ "tab": "mail" }` to filter to one `SettingsPage`)
- **Response `result`:**
  ```json
  {
    "preferences": {
      "opensOn": "home",
      "dockBadge": "needsYou",
      "clock": "twelveHour",
      "refreshSeconds": 30,
      "...": "..."                    // all 55 keys in table §5.7.1 below
    },
    "appearance": {
      "theme": "classic",             // one of 20 Theme.all IDs
      "accent": null,                 // "#RRGGBB" | null
      "themeColours": {}              // { "<theme>" | "<theme>.dark": { background, panels, text, accent } }
    },
    "ui": {
      "homeShown": false,
      "homeWallpaper": true,
      "calendarHidden": [],
      "treeDirections": {}
    }
  }
  ```

#### `settings.update` — **[L]**
Validates and persists a partial update to preferences, theme/accent/colours, or UI persistence keys in `$WOOZY_MAIL_HOME/settings.json` (in-memory in `--demo`), and immediately fires every live side effect (`AppModel+Preferences.swift:9-26`):
- `refreshSeconds` → updates `LiveMailService` poll interval (`setPollInterval(seconds:)`)
- `draftWriter` → updates `LiveMailService` draft writer (`setDraftWriter(_:)`)
- `clock` → updates `ClockWords.style`
- `weekStart`, `showsWeekends`, `secondTimeZone` → recomputes calendar metadata

- **Backing:** `Preferences.swift`, `AppModel+Preferences.swift:9-26`, `AppModel+Theme.swift`
- **Request `params`:**
  ```json
  {
    "preferences": {
      "refreshSeconds": 60,
      "clock": "twentyFourHour",
      "remoteImages": "block"
    },
    "appearance": {                   // optional partial object
      "theme": "nordic",
      "accent": "#2563EB"
    },
    "ui": {                           // optional partial object
      "homeShown": true
    }
  }
  ```
- **Validation:** Every enum key is validated against its exact allowed raw values and every numeric key against `Preferences.Key.numbers` (§5.7.1); invalid values return `-32602` atomically (zero partial writes).
- **Response `result`:** Full updated settings object (same shape as `settings.get`).

#### `settings.resetTab` — **[L]**
Resets every key belonging to a `SettingsPage` tab back to its default (`Preferences.Key.fallback`), persists `settings.json`, and runs side-effect hooks for all changed keys.

- **Backing:** `Preferences.Key.page` (`Preferences.swift:459-474`), `Preferences.reset(page:)`
- **Request `params`:**
  ```json
  {
    "tab": "mail"                     // "general"|"accounts"|"mail"|"calendar"|"tasks"|"writing"|"appearance"|"shortcuts"
  }
  ```
  - Note: resetting `"appearance"` also resets `appearance.theme = "classic"`, `appearance.accent = null`, and `appearance.themeColours = {}` (matching macOS Appearance tab Reset). Resetting `"shortcuts"` is a no-op (0 keys).
- **Response `result`:** Full updated settings object (same shape as `settings.get`).

#### `profile.get` — **[R]**
Returns the user's `VoiceProfile` from `$WOOZY_MAIL_HOME/profile.json` (or `VoiceProfile.sample` in `--demo`) along with whether onboarding setup is complete.

- **Backing:** `VoiceProfile` (`Sources/WoozyMailCore/Models.swift:412-516`), `AppModel+Setup.swift`
- **Request `params`:** `{}`
- **Response `result`:**
  ```json
  {
    "profile": { /* VoiceProfile */ },
    "isConfigured": true,             // true if profile.json exists (always true in --demo)
    "suggested": null                 // optional VoiceProfile.suggested(fullName:) helper
  }
  ```

#### `profile.save` — **[L]**
Validates and normalizes (`SetupState.twoLines(_:)` for sign-offs) and writes `$WOOZY_MAIL_HOME/profile.json` atomically (`0600` / user-only DACL), updating `VoiceProfile.current` immediately for subsequent `mail.draftReply`/`mail.adjustDraft` calls. In `--demo`, updates in-memory only.

- **Backing:** `VoiceProfile.save` (`Models.swift:412-516`), `AppModel+Setup.swift`
- **Request `params`:**
  ```json
  {
    "profile": {
      "name": "Ethan",
      "fullName": "Ethan Wu",
      "casualSignOff": "Cheers,\nEthan",
      "formalSignOff": "Best,\nEthan Wu",
      "style": "Direct, friendly, concise.",
      "likeness": ""
    }
  }
  ```
- **Response `result`:** `{ "saved": true, "profile": { /* normalized VoiceProfile */ } }`

---

#### §5.7.1 Authoritative Table of All 55 `Preferences.Key` Entries (`Preferences.swift:395-543`)

| Tab (`SettingsPage`) | Wire Key (`camelCase`) | Legacy macOS Key | Type & Allowed Values | Default |
|---|---|---|---|---|
| `general` (16) | `opensOn` | `prefs.opensOn` | `"home"\|"mail"\|"calendar"\|"tasks"\|"lastUsed"` | `"home"` |
| `general` | `dockBadge` | `prefs.dockBadge` | `"needsYou"\|"allUnread"\|"off"` | `"needsYou"` |
| `general` | `clock` | `prefs.clock` | `"twelveHour"\|"twentyFourHour"` | `"twelveHour"` |
| `general` | `checksForUpdates` | `prefs.checksForUpdates` | `Bool` | `true` |
| `general` | `showsCalendar` | `prefs.showsCalendar` | `Bool` | `true` |
| `general` | `showsTasks` | `prefs.showsTasks` | `Bool` | `true` |
| `general` | `railProjects` | `prefs.railProjects` | `Bool` | `true` |
| `general` | `notifications` | `prefs.notifications` | `"needsYou"\|"allUnread"\|"off"` | `"needsYou"` |
| `general` | `quietHours` | `prefs.quietHours` | `Bool` | `false` |
| `general` | `quietFrom` | `prefs.quietFrom` | `Int` (`0..23`) | `22` |
| `general` | `quietTo` | `prefs.quietTo` | `Int` (`0..23`) | `7` |
| `general` | `eventAlerts` | `prefs.eventAlerts` | `Bool` | `true` |
| `general` | `eventAlertMinutes` | `prefs.eventAlertMinutes` | `Int` (`5\|10\|15\|30`) | `10` |
| `general` | `allDayMorning` | `prefs.allDayMorning` | `Bool` | `false` |
| `general` | `allDayHour` | `prefs.allDayHour` | `Int` (`0..23`) | `8` |
| `general` | `taskReminders` | `prefs.taskReminders` | `Bool` | `true` |
| `mail` (16) | `undoSendSeconds` | `prefs.undoSendSeconds` | `Int` (`0\|5\|8\|15\|30`) | `8` |
| `mail` | `undoSeconds` | `prefs.undoSeconds` | `Int` (`5\|7\|10\|15`) | `7` |
| `mail` | `afterArchive` | `prefs.afterArchive` | `"nextEmail"\|"backToList"\|"automatic"` | `"automatic"` |
| `mail` | `marksReadOnOpen` | `prefs.marksReadOnOpen` | `Bool` | `true` |
| `mail` | `replyDefault` | `prefs.replyDefault` | `"replyAll"\|"reply"` | `"replyAll"` |
| `mail` | `remoteImages` | `prefs.remoteImages` | `"load"\|"block"` | `"load"` |
| `mail` | `blockTrackers` | `prefs.blockTrackers` | `Bool` | `true` |
| `mail` | `plainTextFirst` | `prefs.plainTextFirst` | `Bool` | `false` |
| `mail` | `refreshSeconds` | `prefs.refreshSeconds` | `Int` (`30\|60\|300\|900`) | `30` |
| `mail` | `openingFilter` | `prefs.openingFilter` | `"lastUsed"\|"all"\|"unread"\|"important"` | `"lastUsed"` |
| `mail` | `receiptsStartOpen` | `prefs.receiptsStartOpen` | `"lastUsed"\|"folded"\|"open"` | `"lastUsed"` |
| `mail` | `snoozeMorningHour` | `prefs.snoozeMorningHour` | `Int` (`0..23`) | `8` |
| `mail` | `snoozeWeekendHour` | `prefs.snoozeWeekendHour` | `Int` (`0..23`) | `9` |
| `mail` | `snoozeLaterHours` | `prefs.snoozeLaterHours` | `Int` (`1\|2\|3\|4\|6`) | `3` |
| `mail` | `todayBesideMail` | `prefs.todayBesideMail` | `Bool` | `true` |
| `mail` | `secondLine` | `prefs.secondLine` | `Bool` | `true` |
| `accounts` (1) | `newMailFrom` | `prefs.newMailFrom` | `"lastUsed"` or `<accountId>` | `"lastUsed"` |
| `writing` (2) | `draftsAhead` | `prefs.draftsAhead` | `Bool` | `true` |
| `writing` | `draftWriter` | `prefs.draftWriter` | `"claudeWhenAvailable"\|"onDeviceOnly"` | `"claudeWhenAvailable"` |
| `calendar` (8) | `weekStart` | `prefs.weekStart` | `"monday"\|"sunday"\|"saturday"` | `"monday"` |
| `calendar` | `calendarOpensOn` | `prefs.calendarOpensOn` | `"lastUsed"\|"day"\|"week"\|"month"` | `"lastUsed"` |
| `calendar` | `eventLength` | `prefs.eventLength` | `"lastUsed"\|"30"\|"60"\|"90"\|"120"` | `"lastUsed"` |
| `calendar` | `newEventHour` | `prefs.newEventHour` | `Int` (`0..23`) | `9` |
| `calendar` | `dayStartsHour` | `prefs.dayStartsHour` | `Int` (`0..23`) | `7` |
| `calendar` | `showsWeekends` | `prefs.showsWeekends` | `Bool` | `true` |
| `calendar` | `newEventCalendar` | `prefs.newEventCalendar` | `"lastUsed"` or `<calendarId>` | `"lastUsed"` |
| `calendar` | `secondTimeZone` | `prefs.secondTimeZone` | `"off"` or valid IANA TZ (`SecondTimeZone.swift:18-40`) | `"off"` |
| `tasks` (3) | `tasksOpenOn` | `prefs.tasksOpenOn` | `"tree"\|"table"\|"board"\|"lastUsed"` | `"tree"` |
| `tasks` | `treeDirection` | `prefs.treeDirection` | `"lastUsed"\|"horizontal"\|"vertical"` | `"lastUsed"` |
| `tasks` | `tableSort` | `prefs.tableSort` | `"treeOrder"\|"due"\|"priority"\|"title"` | `"treeOrder"` |
| `appearance` (9) | `appearance` | `prefs.look.appearance` | `"system"\|"light"\|"dark"` | `"system"` |
| `appearance` | `font` | `prefs.look.font` | `"theme"\|"system"\|"rounded"\|"serif"\|"mono"` | `"theme"` |
| `appearance` | `textSize` | `prefs.look.textSize` | `"small"\|"standard"\|"large"\|"larger"` | `"standard"` |
| `appearance` | `corners` | `prefs.look.corners` | `"theme"\|"square"\|"soft"\|"round"` | `"theme"` |
| `appearance` | `surface` | `prefs.look.surface` | `"theme"\|"solid"\|"glass"\|"ruled"` | `"theme"` |
| `appearance` | `selection` | `prefs.look.selection` | `"theme"\|"wash"\|"bar"\|"inverted"` | `"theme"` |
| `appearance` | `depth` | `prefs.look.depth` | `"theme"\|"flat"\|"soft"\|"elevated"` | `"theme"` |
| `appearance` | `dividers` | `prefs.look.dividers` | `"theme"\|"shown"\|"hidden"` | `"theme"` |
| `appearance` | `increaseContrast` | `prefs.look.increaseContrast` | `Bool` | `false` |

> **Built-in Themes (`Theme.swift:60-64`):** `classic`, `bento`, `graphite`, `amber-glass`, `noir`, `editorial`, `riso`, `terminal`, `neubrutal`, `matcha`, `nordic`, `sakura`, `dusk`, `parchment`, `midnight`, `blueprint`, `atelier`, `synthwave`, `swiss`, `amber-crt`.

---

### 5.8 Companion Extension Methods (Phase 3+ Parity — Optional)

The 65 methods above are the mandatory v1 baseline. The underlying Swift services already expose the following parity actions, which Phase 3–4 engineers may enable under the same JSON-RPC conventions without changing any v1 contract:

- **Home Dashboard:** `home.snapshot` (`HomeContent.make`, `HomeContent.swift:105-144`) — returns precomputed `month`, `day`, `dateLine`, `sentence`, `next`, `needCount`, `cards` (capped at 6), `more`, `reading` (capped at 3 when `need` empty), `events` (cap 5), `projects` (cap 5), `todos` (cap 3).
- **Mail Extensions:** `mail.composeDraft` (`Protocols.swift:193`), `mail.makeTask` / `mail.completeTask` / `mail.undoTask` (`Protocols.swift:198-199, 237`), `mail.addEvent` / `mail.findEvent` / `mail.removeEvent` / `mail.readEventPage` (`Protocols.swift:239-247`), `mail.setFollowUp` / `mail.clearFollowUp` (`Protocols.swift:225-227`), `mail.setSenderRule` (`Protocols.swift:230`), `mail.scheduled.sendNow` (`AppModel+Scheduled.swift`).
- **Project Extensions:** `projects.updateProject`, `projects.dissolveProject`, `projects.reorder`, `projects.setDirection`.

---

## 6. Push Notification Events (Bridge → Client)

Server-initiated notifications carry **no `id`** and include a monotonically increasing bridge-wide `seq: Int` and `timestamp: ISO-8601`. If the UI observes a skipped `seq` after sleep/reconnect or prefers a full reconcile, it calls the relevant `*.snapshot` method.

### 6.1 Coalescing & Backpressure Rules
- Rapid bursts (e.g., 10 briefs landing over 2 seconds during `drainBriefs()`, `LiveMailService.swift:951-1003`) MUST be coalesced on a `150ms` trailing debounce per topic before emitting `mail.updated`, so the UI never thrashes re-renders.
- Deduplication: suppress `mail.updated` when snapshot equality (`next == previous`, `LiveMailService.swift:1042`) holds.
- Never include raw HTML bodies or attachment bytes in push notifications.

### 6.2 Core Push Events (4 Mandatory)

#### `mail.updated`
Emitted after inbox sync, brief completion, snooze/follow-up wake, scheduled-send state change, account reload, or local mail mutation.
```json
{
  "jsonrpc": "2.0",
  "method": "mail.updated",
  "params": {
    "seq": 15,
    "timestamp": "2026-04-12T04:15:30.000Z",
    "reason": "sync",                 // "sync"|"brief"|"mutation"|"snoozeWake"|"followUpDue"|"scheduled"|"accounts"|"handled"
    "snapshot": { /* same shape as mail.snapshot (with archived/contacts omitted) */ },
    "scheduledCount": { "waiting": 1, "failed": 0 },
    "banners": [                      // optional MailBanner[] for Windows Toast notifications (filtered by notifications/quietHours prefs; sender + subject ONLY, zero body text per MailNotifications.swift:33)
      { "id": "b-1", "title": "Sam Patel", "subtitle": "Q2 launch timeline", "threadKeys": ["alex@work.co/t-101"] }
    ]
  }
}
```

#### `calendar.updated`
Emitted after calendar refresh, event create/update/delete, invite RSVP, or Gmail account visibility change.
```json
{
  "jsonrpc": "2.0",
  "method": "calendar.updated",
  "params": {
    "seq": 16,
    "timestamp": "2026-04-12T04:16:00.000Z",
    "reason": "refresh",              // "refresh"|"mutation"|"invite"|"accounts"
    "snapshot": { /* same shape as calendar.snapshot */ }
  }
}
```

#### `tasks.updated`
Emitted after any task/project mutation (`tasks.*`, `projects.*`), linked email task update, or external SQLite `woozy.db` change detected by the bridge's file watcher.
```json
{
  "jsonrpc": "2.0",
  "method": "tasks.updated",
  "params": {
    "seq": 17,
    "timestamp": "2026-04-12T04:16:05.000Z",
    "reason": "mutation",             // "mutation"|"externalDbChange"|"projectChange"
    "tasks": { /* same shape as tasks.snapshot (includeDone=false) */ },
    "projects": { /* same shape as projects.snapshot */ }
  }
}
```

#### `status.changed`
Emitted whenever global connectivity, startup readiness, AI engine state, account errors, or scheduled-send clock/failure state transitions.
```json
{
  "jsonrpc": "2.0",
  "method": "status.changed",
  "params": {
    "seq": 18,
    "timestamp": "2026-04-12T04:16:10.000Z",
    "status": { /* exact shape of system.status result */ }
  }
}
```

### 6.3 Optional Streaming Progress Notifications
- `mail.searchBatch`: `{ "seq": 19, "searchId": "srch-9", "batchIndex": 0, "rows": [ /* InboxRow[] */ ], "done": false }` — emitted only when client passed `progressive: true` to `mail.search`.
- `accounts.gmailProgress`: `{ "seq": 20, "email": "ethan@gmail.com", "stage": "openingBrowser" | "signInPage", "url": "https://accounts.google.com/..." }` — emitted during `accounts.addGmail`.

---

## 7. Safety & Security Contract Enforcement Inside the Bridge

Every invariant from [`CONTRACT.md`](../../CONTRACT.md) and [`SECURITY.md`](../../SECURITY.md) MUST be enforced **inside `WoozyMailBridge` itself** (defense-in-depth — never relying solely on the UI to behave well).

### 7.1 Explicit User Action & Zero Autonomous Side Effects
1. **Background Loops are Strictly Read-Only:**
   - The periodic mail sync timer (`LiveMailService.syncPass`, `LiveMailService.swift:818-895`), AI brief queue (`drainBriefs`, `LiveMailService.swift:951-1003`), snooze wake timer (`wakeDue`), calendar refresh, and SQLite watcher MUST NEVER call `sendReply`, `sendNew`, `archive`, `unarchive`, `markUnread`, `setStarred`, `addTask`, `completeTask`, `createEvent`, `updateEvent`, `deleteEvent`, or `respondInvite`.
   - A `Brief` produced by Claude is strictly inert data attached to an `InboxRow`; it never triggers any action (`LiveMailService.swift:1005`).
2. **Scheduled Sends — The Sole Timed External Action (`ScheduledSends.swift`, `AppModel+Scheduled.swift`):**
   - Only created by explicit `mail.scheduled.create` RPC with `sendAt > now`.
   - **Startup Recovery Invariant (`ScheduledSends.swift:254-268`):** On bridge launch, any item found with `state == "sending"` is immediately transitioned to `state = "failed"`, `maySent = true`, `reason = "Woozy Mail closed while it was sending"`, persisted to disk, and **NEVER auto-retried**.
   - **Pre-Send Sync Gate (`AppModel+Scheduled.swift:107-123`):** The 30s scheduled clock refuses to fire until the first sync after launch completes (or the 180s failsafe elapses so one broken account cannot starve other accounts) AND `!isOffline`.
   - **Durable `.sending` Write-Before-Send:** Before calling `provider.sendReply`/`sendNew`, the bridge sets `state = "sending"` and awaits `ScheduledStore.saveAsync`. If saving to disk fails, the send is **aborted** (preventing duplicate sends on crash).
   - **No Retry Loop:** Any send failure moves the item to `state = "failed"` (setting `maySent = true` on `SendFailure.unknown` and `newer = true` on `SendFailure.newerMessage`). It stays failed until the user explicitly calls `mail.scheduled.update(retryFailed: true)` or `mail.scheduled.cancel`.
3. **Undo-Send Hold Split (UI vs Bridge):**
   - The configurable `undoSendSeconds` (`0|5|8|15|30`, default `8`) countdown runs in the Windows UI toast **before** invoking `mail.sendReply` / `mail.sendNew` (so clicking "Undo" cancels the send before it ever crosses the RPC boundary).
   - Once the UI invokes `mail.sendReply` / `mail.sendNew`, the bridge sends immediately without an extra hidden delay, keeping RPC latency predictable and ensuring the UI cannot misreport a held email as sent if the process exits.

### 7.2 Zero Mail Deletion
- The bridge exposes **NO** `mail.delete` or `mail.trash` method.
- `mail.archive` exclusively removes the Inbox label (Gmail) or moves to the Archive folder (Outlook/IMAP `UID MOVE` / `UIDPLUS`).

### 7.3 Untrusted Email Data, Zero-Tool AI & Attachment Quarantine
- **AI Isolation:** `ClaudeCLIEngine` MUST invoke `claude` with zero tools enabled (`--tools ""` / `--strict-mcp-config` / no tool schema), strictly as an argument array, never passing shell strings. Structured brief output is validated by `Brief` decoder before caching.
- **HTML Sanitization:** `mail.thread` ALWAYS passes raw HTML through `BodyHTML.document(for:)` (and `withoutWebPictures(_:)` when `loadRemoteImages == false`) inside `WoozyMailBridge`. The Windows WebView2 reading pane receives only CSP-locked, script/iframe/form/tracker-stripped HTML and MUST additionally disable JavaScript & external navigation inside the WebView2 instance (opening user-clicked `http://`/`https://` links only via the OS default browser after scheme validation).
- **Attachment Quarantine (Windows):** When `mail.attachment` writes a file to disk, the bridge MUST attach a Windows NTFS Alternate Data Stream `:<path>:Zone.Identifier` containing `[ZoneTransfer]\r\nZoneId=3\r\n` (Internet Zone / Mark of the Web), matching macOS `com.apple.quarantine`, and sanitize filenames with `AttachmentNames.safe` (stripping path separators, `..`, control chars, and Windows reserved device names `CON`, `PRN`, `AUX`, `NUL`, `COM1-9`, `LPT1-9`).

### 7.4 Secret & Credential Hygiene
- **Never on Disk in JSON:** `accounts.json`, `settings.json`, `drafts.json`, `scheduled.json`, and `mail.db` NEVER store IMAP passwords, OAuth access/refresh tokens, or device codes.
- **OS Credential Store:** On Windows, Phase 2 implements `PasswordStore` (IMAP) and `TokenStore` (Outlook) on Win32 Credential Manager (`CredWriteW` / `CredReadW` / `CredDeleteW` with `CRED_PERSIST_LOCAL_MACHINE` or `CRED_PERSIST_ENTERPRISE`, target prefix `WoozyMail:imap:<email>` / `WoozyMail:outlook:<email>`).
- **RPC Logging Scrubbing:** Any diagnostic trace of inbound JSON-RPC requests MUST redact `params.password` on `accounts.testImap` and `accounts.addImap` before formatting. Error messages returned to the client or written to `stderr`/`woozy-mail.log` MUST pass through `Log.scrub` (removing email addresses, bearer tokens, and raw bodies).
- **Guessed IMAP Server Confirmation Gate:** `accounts.testImap` and `accounts.addImap` refuse to transmit credentials to guessed hostnames (`ProviderTable.needsConfirm == true`) unless `confirmGuessedServers: true` (`-32017`).

### 7.5 Subprocess Execution & TLS
- **Argument Arrays Only:** `gog`, `claude`, and `woozyctl` are executed strictly via `Process` with `executableURL` + `arguments: [String]`. Never invoke `cmd.exe /c`, `powershell -Command`, or `/bin/sh -c`.
- **TLS 1.2+ Only:** All HTTPS (Microsoft Graph, event page reader), IMAPS (`tls`/`starttls`), and SMTPS (`tls`/`starttls`) connections enforce TLS 1.2+ validated against the OS system trust store (Windows Schannel / root CA store). Never accept invalid/self-signed certificates and never offer plaintext IMAP/SMTP (`-32022`).

---

## 8. Audit Findings, Codebase Gaps & Phase 2–5 Action Items

The following concrete gaps were identified during this source audit and MUST be addressed cleanly in Phase 2–3 without breaking macOS builds or tests:

1. **`OutlookAuth` Single-Step Poll API (`Sources/WoozyMailOutlook/OutlookAuth.swift:147-200`):**
   - Currently `finishSignIn(prompt:)` loops internally until completion/expiry. For `accounts.outlookDevicePoll`, add a `public func pollOnce(prompt: DeviceCodePrompt) async throws -> DeviceCodePollResult` (`pending`, `slowDown(interval)`, `authorized(tokens)`, `expired`, `declined`) — and have existing `finishSignIn` call `pollOnce` in its loop so macOS code stays DRY and identical.
2. **`tasks.delete` vs `CONTRACT.md` / `ProjectStore.swift:372`:**
   - `ProjectStore.setStatus` intentionally refuses `status = 'skipped'`, and neither `ProjectStore` nor `WoozyTodoBridge` has a hard-delete method (by design). Phase 2 must add an explicit, audited `ProjectStore.archiveTask(id:)` (soft-archive returning a reversible `changeId`, logged in `task_events`) for `tasks.delete(confirmSoftArchive: true)` while keeping hard deletion strictly forbidden.
3. **`tasks.uncomplete` Backend Divergence (`ProjectsModel.swift:1045-1065` vs `ProjectStore.swift:395-401`):**
   - `DatabaseProjects` (Windows default) supports reopening any completed task directly via `setStatus(task:status:"todo")`, whereas `woozyctl` only reopens via `undo(changeID:)`. The bridge exposes `todoBackend` in `system.hello`/`tasks.snapshot` and handles both cleanly per §5.5.
4. **Headless Extraction Out of `Sources/WoozyMail/`:**
   - Move/share pure-Foundation stores (`ScheduledSends.swift`, `DraftStore.swift`, `HandledStore`, `StepLabelStore.swift`, `Signatures.swift`, `FreeTimes.swift`, `SecondTimeZone.swift`, `HomeContent.swift`, `ComposeFile`, `AttachmentCheck`, `Preferences` schema/enums, and `Sample*` services) into a headless SwiftPM library target imported by both `WoozyMail` (macOS) and `WoozyMailBridge` (Windows + macOS).
5. **Windows Persistence & POSIX Replacements (`#if os(Windows)`):**
   - Replace `UserDefaults` in `WoozyMailBridge` with atomic `$WOOZY_MAIL_HOME/settings.json`.
   - Port `Shell.swift` (`Darwin.read/write/fcntl/kill`), `StickyNote.swift` (`flock`/`open`/`rename` → `LockFileEx`/`MoveFileExW`), `IMAPAccounts.swift` (`open(2)` `0600` → current-user DACL), `PasswordStore`/`TokenStore` (Keychain → Win32 Credential Manager), and `AttachmentNames.safe` (add Windows reserved filenames `CON`, `NUL`, etc. + NTFS `Zone.Identifier` ADS).
6. **`CoreGraphics` Removal in `FlowGeometry.swift` (`Sources/WoozyMailCore/FlowGeometry.swift:2`):**
   - `FlowLayout.swift` is already 100% pure `Foundation`. Refactor `FlowGeometry` to compute `Double`-based geometry structs (`FlowPoint`, `FlowSize`, `FlowRect`) with `#if canImport(CoreGraphics)` conversion helpers for macOS, enabling `projects.flowLayout(includeGeometry: true)` on Windows.
7. **macOS-Only AI Target (`WoozyMailLocal`):**
   - `WoozyMailLocal` (FoundationModels) is unavailable on Windows. Gate its dependency in `Package.swift` and `#if os(macOS)` in `AppEnvironment`; on Windows, `ClaudeCLIEngine` is the sole `BriefEngine`, `capabilities.localAi` is `false`, and `projects.snapshot.canPlan` is `false` until a cross-platform planner is added.
8. **Offline Detection Without `NWPathMonitor` (`AppModel.swift`):**
   - `AppModel` uses macOS `Network.NWPathMonitor`. In `WoozyMailBridge` on Windows, implement a lightweight `#if os(Windows)` connectivity monitor via Win32 `NotifyNetworkConnectivityHintChange` / `InternetGetConnectedState` (or `INetworkListManager`), emitting `status.changed` when `isOffline` transitions and pausing `ScheduledBook` sends while offline.
