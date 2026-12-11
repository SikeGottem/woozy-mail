# Audit 2: Live Electron + Real Swift `WoozyMailBridge` Boot & Interactive Probe

**Date:** 2026-12-11  
**Target Worktree:** `/Users/ethanwu/Developer/woozy-mail-windows-port` (branch `feat/windows-port`)  
**Electron Runtime:** Electron `33.4.11` (`windows/node_modules/.bin/electron`) loading compiled `windows/dist-electron/main.js`, `windows/dist-electron/preload.js`, `windows/dist/index.html`, and `windows/dist/todobar.html`  
**Native Bridge Binary:** Compiled Swift `.build/debug/WoozyMailBridge --demo` (`bridgeVersion: 0.1.0`, `protocolVersion: 1.0`, `mode: "demo"`, `platform: "macos"`)  
**Probe Harness:** Live Playwright CDP (`connect_over_cdp("http://127.0.0.1:9231")`) across 3 interactive passes + direct Swift JSON-RPC verification + visual inspection of all diagnostic screenshots.  
**Screenshots Directory:** `/Users/ethanwu/.t3/userdata/providers/antigravity/ac0a3dfd6dddb20962cecff6ee5fe65e19d3923be20e52c5ab52ff877f7e4c32/antigravity-acp/brain/a53c08eb-46b5-42fd-b8ef-31d1ac033985/scratch/qa-shots/before/`

---

## Executive Verdict: `ISSUES_FOUND` (17 Total — 3 Critical, 4 High, 6 Medium, 4 Low)

The real compiled Electron shell successfully spawns and communicates with the real compiled Swift `WoozyMailBridge --demo` binary over NDJSON JSON-RPC 2.0 in **both** Electron windows (`index.html` and `todobar.html`) with **zero silent fallback** to `DemoBridgeAdapter` (`AppContext.bridgeMode === "electron"`).

However, live end-to-end execution exposed **3 critical production blockers** that mocked unit tests and static typechecks completely missed:
1. **Tasks Screen crashes immediately into `AppErrorBoundary`** (`TypeError: Cannot read properties of undefined (reading 'length')`) against the real Swift bridge due to a JSON schema mismatch in `projects.flowLayout`.
2. **Electron `contextBridge` strips `.code` and `.data` from every rejected `window.woozy.rpc()` error**, collapsing all Swift JSON-RPC error codes (including safety refusal `-32022` `SAFETY_VIOLATION` and `MISSING_ATTACHMENT`) into generic `-32603 INTERNAL_ERROR` inside `BridgeClient`.
3. **Home screen boots as the initial view while `ui.homeShown` defaults to `false` in Swift**, hiding Home from `NavRail` and blocking `Ctrl+0` so users are permanently locked out of Home once they navigate away.

In addition, visual inspection and live interaction surfaced **4 high-severity UI/UX defects** (ReadingPane toolbar hard-clipping `"Add to calendar"`, `"More actions"`, and `"Close email"` completely off-screen at the default `1360×860` size; `Escape` on the Snooze menu closing the entire email; `"Open Woozy Mail ↗"` in the Floating To-Do Bar firing a notification instead of focusing the main window; and `TabRow` failing to re-measure on theme change and clipping `"SHORTCUTS"` to `"SHORTC"` in `Noir`), plus **6 medium** and **4 low** issues.

---

## 1. Live Boot, Security & Real Swift Bridge Verification

| Check | Result | Concrete Evidence |
|---|---|---|
| Binary resolution (`bridgeHost.ts`) | **PASS** | Resolved `/Users/ethanwu/Developer/woozy-mail-windows-port/.build/debug/WoozyMailBridge`, `state: "ready"`, `mode: "demo"`, `restartCount: 0`, stderr: `[WoozyMailBridge] ... [bridge] started mode=demo platform=macos`. |
| Main Window (`index.html`) bridge mode | **PASS** | Inspected live React `AppContext` fiber: `bridgeMode: "electron"`, `isBootstrapping: false`, `lastError: null`, `hello.bridgeVersion: "0.1.0"`, `counts: { mailRows: 15, snoozedRows: 1, archivedRows: 1, calendarEvents: 29, calendars: 3, projects: 7, todayTasks: 8, allTasks: 46, accounts: 4, scheduledSends: 1 }`. |
| Floating To-Do Bar (`todobar.html`) bridge mode | **PASS** | Inspected live React `AppContext` fiber: `bridgeMode: "electron"`, `lastError: null`, identical live Swift counts. |
| Real Swift mutation round-trip proof | **PASS** | Archiving `studio@woozy.example/nadia` mutated real Swift `mail.snapshot` (`inboxCount: 15→14`, `archivedCount: 1→2`) and Undo restored it (`14→15`, `2→1`). Creating `"Live Audit Sync"` persisted to Swift `calendar.snapshot` (`cal-30`). Quick-adding `"Review bridge audit tomorrow 3pm"` persisted to Swift `tasks.snapshot` (`id: 88`). Sticky journal auto-save persisted to Swift `tasks.sticky.get`. |
| Reload stability & boot console check | **PASS** | Reloading `index.html` with listeners attached maintained `bridgeMode: "electron"` with `0` console errors, `0` page errors, `0` failed requests. |
| Electron renderer sandbox (`SECURITY.md`) | **PASS** | `typeof window.require === 'undefined'`, `typeof window.process === 'undefined'`, `typeof window.Buffer === 'undefined'`, `window.woozy.isElectron === true`. |
| `mail.delete` / `mail.trash` refusal (`CONTRACT.md`) | **PARTIAL / FAIL (CRITICAL-02)** | Swift `WoozyMailBridge` refuses both with JSON-RPC `code: -32022, data: { errorType: "SAFETY_VIOLATION" }`, **but** `preload.ts` throws across `contextBridge` which strips `.code` and `.data` → renderer receives `code: undefined, data: undefined`! |
| Dev launch with `ELECTRON_RUN_AS_NODE=1` | **FAIL (MEDIUM-06)** | Inheriting `ELECTRON_RUN_AS_NODE=1` (from VS Code / Cursor / T3 Code terminals) crashes `dist-electron/main.js:2007` with `TypeError: Cannot read properties of undefined (reading 'requestSingleInstanceLock')`. |

---

## 2. Screen-by-Screen Interactive & Visual Matrix

| Screen / Feature | Screenshot (`before/`) | Status | Key Findings |
|---|---|---|---|
| **Home Screen** | `home.png` | **ISSUES** | 5 Needs You cards, Calendar Today, Projects, To Do Today render cleanly; clicking card #1 opens exact thread `studio@woozy.example/nadia` in Mail. **Defects:** `"December"` truncates to **`"Dece..."`** (`MEDIUM-01`), and `Home` button is missing from `NavRail` (`CRITICAL-03`). |
| **Mail — Inbox & Reading Pane** | `mail.png` | **ISSUES** | 3-pane layout (`Inbox` + `ReadingPane` + `TodayStrip`), Brief card, all 9 filter tabs (`All`, `Needs you`, `More → Unread/Important/Starred/Snoozed/Scheduled/Sent/Archived`), bulk fold/expand (`7→15`), Archive + Undo toast, `ComposeModal` (`Ctrl+N`), and `Add task` strip work against real Swift bridge. **Defects:** ReadingPane toolbar clips `"Add to calendar"` by 77px and pushes `"More actions"` (`128px`) & `"Close email"` (`188px`) completely off-screen (`HIGH-01`); `Esc` on Snooze menu closes the entire email (`HIGH-02`); zero Swift demo emails have `bodyHtml`/invites (`MEDIUM-03`); stray space before comma in sender header (`LOW-01`). |
| **Mail — ReplyPane** | `reply.png` | **PASS** | Rich `ReplyPane` mounts (`[data-testid="reply-pane"]`), AI direction chip `"Yes, Saturday works"` generates real Swift draft, quick-adjust `"Shorter"` mutates draft via `mail.adjustDraft`, Discard closes cleanly. |
| **Calendar — Week / Day / Month** | `calendar.png`, `calendar-month.png` | **PASS** | Week (`7 – 13 Dec`, 15 events, live Now line), Day (`1` column, `3` events), Month (`35` cells) render cleanly with zero console errors. `Share free times` (`FreeTimesModal`) populates live Swift slots and closes on `Esc`. |
| **Calendar — EventFormCard** | `event-form.png` | **PASS** | `New event` opens anchored `EventFormCard`, submits `"Live Audit Sync"` cleanly to real Swift `calendar.createEvent` (`cal-30`), and closes on `Esc`. |
| **Tasks — Tree (Horizontal & Vertical)** | `tasks-tree-h.png`, `tasks-tree-v.png` | **CRASH (CRITICAL-01)** | **100% crashed into `AppErrorBoundary`** (`TypeError: Cannot read properties of undefined (reading 'length')`) the instant `projects.flowLayout` returns from real Swift bridge! Vertical toggle and `StepPopover` completely unreachable. |
| **Tasks — Board & Table** | `tasks-board.png`, `tasks-table.png` | **PASS (after reload workaround)** | Bypassing Tree via `settings.update({ preferences: { tasksOpenOn: 'board' } })` + reload proves **Board** (4 columns, 6 cards) and **Table** (6 rows) render cleanly with `0` console errors against real Swift data. **Minor defects:** live `tasksOpenOn` setting ignored until reload (`MEDIUM-04`), Table `Status` column collides with `Title` (`LOW-02`). |
| **Settings (All 8 Tabs + Themes)** | `settings-appearance.png`, `theme-noir.png`, `theme-neubrutal.png` | **ISSUES** | Opens on `Ctrl+,` and gear icon; closes on `Esc`. All 8 tabs (`General`, `Accounts` [4 real Swift accounts], `Mail`, `Calendar`, `Tasks`, `Writing`, `Appearance`, `Shortcuts`) render non-empty content. Themes (`Noir`, `Bento`, `Riso`, `Neubrutal`, `Classic`) switch CSS tokens and sync live to `todobar.html`. **Defects:** In `Noir`, Settings `TabRow` clips `"SHORTCUTS"` to `"SHORTC"` (`HIGH-04`) and `NavRail` truncates `"CALENDAR"` to `"CALEND..."` (`MEDIUM-05`); Appearance curated preset row hard-clips 5th pill (`LOW-03`). |
| **Command Bar** | `command-bar.png` | **PASS (minor search gap)** | Opens on `Ctrl+K` (42 items), filters `"Fernhill"` cleanly to 5 items, closes on `Esc`. Minor: local search omits matching Fernhill inbox email thread from instant results (`LOW-04`). |
| **Floating To-Do Bar (`todobar.html`)** | `todobar-pill.png`, `todobar.png` | **ISSUES** | Compact pill (`320×48`) expands cleanly to `440×580` panel (`33` tasks, zero overflow). Smart-capture NLP (`"Due tomorrow, 3 pm"`) persists to Swift (`id: 88`); tick + Undo banner restores cleanly; Daily Sticky Journal auto-saves to Swift; NavRail `To-Do` button toggles visibility (`true→false→true`). **Defect:** `"Open Woozy Mail ↗"` does not focus main window (`HIGH-03`). |

---

## 3. Complete Issue List (Ruthless, Concrete, Reproducible)

### Critical Issues

#### `CRITICAL-01`: Tasks Screen Crashes Immediately into `AppErrorBoundary` Against Real Swift `WoozyMailBridge`
- **Severity:** Critical (Complete feature crash / blocker)
- **Files:**
  - `windows/src/screens/tasks/ProjectTreeView.tsx` (`:350-359`, `:371`, `:417-418`, `:530`, `:546`, `:550-552`, `:918-919`, `:1087-1088`)
  - `Sources/WoozyMailBridge/FlowLayoutSerializer.swift` (`:19`, `:134-160`)
  - `windows/src/types/models.ts` (`:713-739`)
- **Observed Error (Live Electron Console):**
  ```text
  TypeError: Cannot read properties of undefined (reading 'length')
      at cs (windows/dist/assets/screen-tasks-o0OHv4os.js:50:67093)
  [WoozyMail ErrorBoundary] TypeError: Cannot read properties of undefined (reading 'length')
  ```
- **Visual Proof:** `before/tasks-tree-h.png` and `before/tasks-tree-v.png` both display `"This view ran into a display problem — Cannot read properties of undefined (reading 'length')"`.
- **Exact Root Cause:**
  1. In real Electron mode (`isElectronBridge === true`), `ProjectTreeView` calls `projects.flowLayout` (`ProjectTreeView.tsx:324`) and swaps `layout` from `localLayout` to the live Swift response (`:350-357`).
  2. Real Swift `FlowLayoutSerializer.swift` returns `columns: [{ index, cards: [...] }]` and `geometry: { width, height, cardWidth, cardRects, linkPaths }` — it **omits** top-level `layout.cards` and **omits** `geometry.frames` (plus `inPort`/`outPort`, `passes`, `levelStart`, `levelEnd`).
  3. `ProjectTreeView.tsx:530` immediately evaluates `layout.cards.length === 0` → `TypeError: Cannot read properties of undefined (reading 'length')`. Even after fixing `layout.cards`, lines `:371`, `:418`, `:546`, `:552`, `:919`, `:1088` dereference `geometry.frames[card.id]` (which is also `undefined` in Swift's payload).
  4. Mocked unit tests missed this because `isElectronBridge` defaults to `false`, falling back to TypeScript `computeFlowLayoutResult` which populates both `cards` and `frames`.
- **Fix Direction:** Either normalize Swift's `projects.flowLayout` response in `BridgeClient` / `ProjectTreeView` (flattening `columns[].cards` → `cards` and deriving `geometry.frames` from `geometry.cardRects` or falling back cleanly to `localLayout` when `frames` is absent) AND/OR emit `cards` + `geometry.frames` (with ports) from `FlowLayoutSerializer.swift`.

#### `CRITICAL-02`: Electron `contextBridge` Strips `.code` and `.data` From All Rejected `window.woozy.rpc()` Errors
- **Severity:** Critical (Breaks `CONTRACT.md` error code contract `-32022` and every structured RPC error flow)
- **Files:**
  - `windows/electron/preload.ts` (`:29-41`, `:59-67`)
  - `windows/src/bridge/client.ts` (`:83-100`)
- **Observed Live Behavior:**
  - Direct Swift CLI test confirms `WoozyMailBridge` returns:
    `{ "error": { "code": -32022, "message": "Woozy Mail never deletes email. Use mail.archive instead.", "data": { "errorType": "SAFETY_VIOLATION" } } }`
  - In the live Electron renderer, `await window.woozy.rpc('mail.delete', { threadKey: 'probe' })` rejects with:
    `{ code: undefined, message: "Woozy Mail never deletes email. Use mail.archive instead.", data: undefined }`.
- **Exact Root Cause:** `preload.ts:61` constructs an `Error` instance with custom properties (`err.code`, `err.data`) inside the preload realm and throws it through Electron's `contextBridge.exposeInMainWorld('woozy', ...)`. Electron's structured clone across `contextIsolation: true` + `sandbox: true` strips non-standard own properties from rejected `Error` objects. `BridgeClient.normalizeBridgeError()` (`client.ts:87`) then sees `typeof obj.code !== 'number'` and overwrites **every** Swift bridge error to `-32603 INTERNAL_ERROR` with empty `data: {}`. This silently breaks renderer handling of `SAFETY_VIOLATION (-32022)`, `MISSING_ATTACHMENT`, `IMAP_GUESS_CONFIRMATION_REQUIRED`, `AUTH_REQUIRED`, and `REQUEST_CANCELLED`.
- **Fix Direction:** Return the structured `RpcIpcEnvelope<T>` directly across `contextBridge` (e.g., `rpcEnvelope` or resolve `{ ok, result, error }` from preload) and construct `BridgeRpcError` inside the renderer realm (`BridgeClient`), OR encode `{ code, message, data }` into the error message/cause and parse it inside `BridgeClient`.

#### `CRITICAL-03`: App Boots Onto `Home` While Swift `settings.get` Sets `ui.homeShown: false` — Locking Users Out of Home
- **Severity:** Critical (Broken primary navigation on cold launch)
- **Files:**
  - `Sources/WoozyMailBridge/SettingsStore.swift` (`:563` `var homeShown: Bool = false`, `:714`)
  - `windows/src/screens/shell/NavRail.tsx` (`:405`)
  - `windows/src/App.tsx` (`:431`)
  - `windows/src/screens/shell/TitleBar.tsx` (`:244`)
- **Observed Live Behavior:** Real Swift `settings.get` returns `preferences.opensOn: "home"` **and** `ui.homeShown: false`. On boot, `AppContext` switches to `activePlace: "home"` (`before/home.png`), yet `NavRail` renders only `Mail`, `Calendar`, `Tasks` — **no `Home` button** — and `Ctrl+0` is blocked. Once the user clicks any Needs You card or another tab, they cannot navigate back to Home via rail or shortcut unless they manually enable Settings → General → "Show Home screen".
- **Fix Direction:** Align Swift's default `PersistedUI.homeShown` (`SettingsStore.swift:563`) to `true` (matching `windows/src/state/AppContext.tsx:155` and `demoFallback.ts:323`), and ensure `opensOn === "home"` is never inconsistent with `homeShown`.

---

### High Issues

#### `HIGH-01`: ReadingPane Action Toolbar Hard-Clips `"Add to calendar"` and Pushes `"More actions"` (`...`) & `"Close email"` (`×`) Off-Screen at Default `1360×860`
- **Severity:** High (Unreachable core actions: Forward, Mark unread, Open in browser, Print/PDF, Close email)
- **Files:** `windows/src/screens/mail/ReadingPane.tsx` (`:375`, `:850-975`)
- **Visual & Geometric Proof (`before/mail.png` + Pass 2 measurement):**
  - ReadingPane bounds at `1360×860` in default 3-pane mode: `left=464, right=1132, width=668px`.
  - `"Add to calendar"`: `left=1050, right=1209` → **clipped by 77px** (`"Add to"` visibly sliced).
  - `"More actions"` (`...`): `left=1224, right=1260` → **128px past right edge (`completelyOffRight: true`)**.
  - `"Close email"` (`×`): `left=1284, right=1320` → **188px past right edge (`completelyOffRight: true`)**.
- **Exact Root Cause:** `toolbarShowsWords = paneWidth >= 600` (`ReadingPane.tsx:375`), but rendering full-word buttons for `Reply` + `Archive` + `Snooze` + `Mark handled` + `Add task` + `Add to calendar` + `More` + `Close` requires `~850px`, overflowing a `668px` pane whose sheet has `overflow: hidden`.
- **Fix Direction:** Raise `toolbarShowsWords` threshold dynamically based on actual action count (e.g., `>= 860px` when 5 tool buttons are present) or switch `ToolGroup` to compact icon-only mode automatically via measured width / `ResizeObserver` so `"More actions"` and `"Close email"` never clip.

#### `HIGH-02`: Pressing `Escape` While `Snooze` Menu Is Open Closes Both the Menu and the Open Email
- **Severity:** High (Broken keyboard Esc cascade)
- **Files:**
  - `windows/src/screens/mail/ReadingPane.tsx` (`:255-262`)
  - `windows/src/screens/mail/MailScreen.tsx` (`:198-229`)
- **Observed Live Behavior (Pass 3):** With `studio@woozy.example/nadia` open, clicking `Snooze` opens `[data-testid="snooze-floating-menu"]`. Pressing `Escape` once produces `{ snoozeStillOpen: false, hasReadingPane: false, hasIdle: true }` — closing the entire email thread instead of only dismissing the Snooze popover! The same bug applies to `moreMenuOpen` (`ReadingPane.tsx:257`).
- **Exact Root Cause:** `ReadingPane.tsx:255-262` handles `Escape` on `document` **without calling `e.preventDefault()` or `e.stopPropagation()`**. In React 18, `setSnoozeOpen(false)` flushes synchronously inside the discrete `keydown` event, re-binding `MailScreen`'s `window` listener with `snoozeMenuOpen === false` before the same event bubbles to `window`, which then invokes `closeThread()`.
- **Fix Direction:** Call `e.preventDefault(); e.stopPropagation();` in `ReadingPane.tsx:256-259` whenever `moreMenuOpen || snoozeOpen` is dismissed.

#### `HIGH-03`: Floating To-Do Bar `"Open Woozy Mail ↗"` Button Does Not Focus the Main Window
- **Severity:** High (Dead / broken cross-window control)
- **Files:**
  - `windows/src/screens/todobar/TodoBarApp.tsx` (`:1398-1407`, `:1687-1694`)
  - `windows/electron/preload.ts` / `windows/electron/main.ts`
- **Observed Code/Runtime Behavior:** Clicking `"Open Woozy Mail ↗"` in `todobar.html` calls `window.woozy.platform.notify({ title: 'Woozy Mail', body: 'Opening Woozy Mail', silent: true, action: { type: 'focus-mail' } })`, which fires a silent OS notification instead of focusing `mainWindow` (`focusMainWindow()` is only called inside the notification's `click` callback!).
- **Fix Direction:** Expose a dedicated `IPC_CHANNELS.WINDOW_FOCUS_MAIN` IPC handler in `main.ts` + `preload.ts` that directly invokes `focusMainWindow()`, and call it from `handleOpenWoozyMail()`.

#### `HIGH-04`: `TabRow` Does Not Recalculate Overflow on Theme Switch and Omits `letterSpacing` in Width Probe — Clipping `"SHORTCUTS"` to `"SHORTC"` in `Noir`
- **Severity:** High (Clipped tab bar across themes with uppercase/tracked labels)
- **Files:** `windows/src/components/ui/TabRow.tsx` (`:254-257`, `:320-337`)
- **Visual Proof:** `before/theme-noir.png` clearly shows `GENERAL ACCOUNTS MAIL CALENDAR TASKS WRITING APPEARANCE SHORTC` cut off at the right border of Settings modal.
- **Exact Root Cause:**
  1. `TabRow.tsx:257` `useLayoutEffect` only depends on `[items, spacing, ink.face.sizeScale]` — changing themes (`ink.style.label.uppercase`, `ink.style.label.tracking`, `ink.face.windowsStack`) does not trigger `recomputeOverflow()`.
  2. The hidden width-probe `<span>` (`:330-334`) sets `fontFamily`, `fontSize`, and `fontWeight`, but omits `letterSpacing: resolveRoleTypography(ink, 'note', 600, 'label').letterSpacingPx`.
- **Fix Direction:** Apply `letterSpacing` to the width-probe spans and add `ink.style.label.uppercase`, `ink.style.label.tracking`, and `ink.face.windowsStack` to `useLayoutEffect` dependencies.

---

### Medium Issues

#### `MEDIUM-01`: Home Screen Truncates Month Name `"December"` to `"Dece..."` at Default `1360×860`
- **Severity:** Medium (Prominent hero typography clipping on first screen)
- **Files:** `windows/src/screens/home/HomeScreen.tsx` (`:1000-1028`)
- **Visual Proof:** `before/home.png` shows **`Dece...`** above **`11`** in the left 22% column.
- **Fix Direction:** Clamp display month font size dynamically to container width (e.g., `clamp(28px, 3.2vw, 52px)` or abbreviate/scale for long month names like September/December) so the full month name is always legible without ellipsis.

#### `MEDIUM-02`: Cold Startup Race Between `void bridgeHost.start()` and Renderer `BridgeClient.connect()`
- **Severity:** Medium (Intermittent silent fallback to `DemoBridgeAdapter` on slower machines)
- **Files:**
  - `windows/electron/main.ts` (`:950-953`)
  - `windows/electron/bridgeHost.ts` (`:265-391`, `:458-465`)
  - `windows/src/bridge/client.ts` (`:230-273`)
- **Root Cause:** `main.ts:951` starts the Swift bridge without awaiting spawn (`void bridgeHost.start(); await createMainWindow();`). If `index.html` calls `system.hello` before `BridgeHost.start()` finishes spawning `this.child`, `BridgeHost.call()` rejects immediately (`WoozyMailBridge process is not running`) instead of queueing behind an in-flight `startPromise`, causing `BridgeClient.connect()` (`:266`) to permanently switch to `DemoBridgeAdapter` for the entire session.
- **Fix Direction:** Make `BridgeHost.call()` await any active `starting` promise (or queue calls briefly during `'starting'`) before rejecting.

#### `MEDIUM-03`: Real Swift `WoozyMailBridge --demo` Has Zero HTML Emails (`bodyHtml`) and Zero Invites (`invite`)
- **Severity:** Medium (Demo parity gap; HTML iframe, tracker blocker, remote-image banner, and invite RSVP card are never exercised against real Swift bridge)
- **Files:** `Sources/WoozyMailBridge/` demo fixture generator & `windows/electron/main.ts` (`:221`) vs `windows/src/screens/mail/EmailHtmlFrame.tsx` (`:483`)
- **Evidence:** Probing all 15 `mail.snapshot` rows and `mail.thread` responses from `WoozyMailBridge --demo` returned `hasHtml: [False]`, `messagesHtml: {}`, and `invite: null` on every thread (`iframes=0`).
- **Additional Note:** `main.ts:221` comments `sandbox=""` whereas `EmailHtmlFrame.tsx:483` uses `sandbox="allow-popups allow-popups-to-escape-sandbox"` (no `allow-scripts` or `allow-same-origin`, so script-safe, but comment and implementation diverge).
- **Fix Direction:** Include at least 1 rich HTML email (with remote image + tracking pixel) and 1 calendar invitation thread in Swift `--demo` fixtures so live Electron QA exercises `EmailHtmlFrame` + Electron CSP end to end.

#### `MEDIUM-04`: Changing `Settings → Tasks → Tasks opens on` Does Not Update Active `tasksView` Until Reload
- **Severity:** Medium (Confusing preference UX; also prevented switching away from crashed Tree view without reload)
- **Files:** `windows/src/state/AppContext.tsx` (`:887-889` and `updatePreferences`)
- **Evidence:** Setting `Tasks opens on` to `Board` in Pass 2 persisted to Swift (`tasksOpenOn: "board"`), yet navigating to Tasks still attempted to mount `Tree` until `window.location.reload()`.
- **Fix Direction:** When `updatePreferences` changes `tasksOpenOn` to a concrete view (`'tree' | 'board' | 'table'`), sync `setTasksView` immediately (or reset when entering Tasks).

#### `MEDIUM-05`: `NavRail` Truncates `"CALENDAR"` to `"CALEND..."` in `Noir` Theme
- **Severity:** Medium (Nav label clipping in uppercase themes)
- **Files:** `windows/src/screens/shell/NavRail.tsx` (`:188-203`)
- **Visual Proof:** `before/theme-noir.png` (left rail) shows `CALEND...` under the Calendar icon.
- **Fix Direction:** Slightly reduce `tiny` uppercase label font-size/tracking in `NavRail` or widen `cellWidth` / allow `maxWidth: NAV_RAIL.width - 2` so 8-character labels like `"CALENDAR"` and `"SETTINGS"` fit without truncation.

#### `MEDIUM-06`: Dev Electron Launch Fails When `ELECTRON_RUN_AS_NODE=1` Is Inherited From IDE Terminals
- **Severity:** Medium (Developer workflow friction in VS Code / Cursor / T3 Code)
- **Files:** `windows/package.json` (`start:electron`)
- **Evidence:** Running `windows/node_modules/.bin/electron windows --demo` in a terminal with `ELECTRON_RUN_AS_NODE=1` crashes immediately with `TypeError: Cannot read properties of undefined (reading 'requestSingleInstanceLock')`.
- **Fix Direction:** Strip `ELECTRON_RUN_AS_NODE` in dev launch scripts / documentation (e.g., cross-platform launcher wrapper or `env -u ELECTRON_RUN_AS_NODE`).

---

### Low / Visual Polish Issues

#### `LOW-01`: Stray Space Before Comma in ReadingPane Sender Metadata
- **Files:** `windows/src/screens/mail/ReadingPane.tsx` (`:1118-1146`)
- **Visual Proof:** `before/mail.png` and `before/reply.png` display `nadia@juniperskincare.example , to • Freelance (gmail)` due to `gap: 6` between `<span>{primaryFrom.email}</span>` and `<span>, to</span>`.
- **Fix Direction:** Put the comma inside the email span or remove the gap between the email span and `, to`.

#### `LOW-02`: Tasks Table View `Status` Column (`Doing now ⌄`) Collides With `Title` Column
- **Files:** `windows/src/screens/tasks/ProjectTableView.tsx`
- **Visual Proof:** `before/tasks-table.png` row 3 shows `• Doing now ⌄Fernhill signage proof` with zero horizontal separation between the chevron and the title text.
- **Fix Direction:** Widen the `Status` grid column (e.g., from `130px` to `152px`) or add explicit `columnGap` / right padding.

#### `LOW-03`: Settings → Appearance Curated Presets Row Hard-Clips 5th Card Without Scroll Affordance
- **Files:** `windows/src/screens/settings/AppearanceTab.tsx`
- **Visual Proof:** `before/settings-appearance.png`, `before/theme-noir.png`, `before/theme-neubrutal.png` all slice the 5th preset (`Warm...`) vertically mid-word at the right edge.
- **Fix Direction:** Wrap preset pills or add a subtle right-edge fade + horizontal scroll affordance / arrow buttons.

#### `LOW-04`: Command Bar Instant Search for `"Fernhill"` Omits Matching Inbox Email Thread
- **Files:** `windows/src/screens/command/CommandBar.tsx`
- **Visual Proof:** `before/command-bar.png` displays Fernhill project + 3 Fernhill calendar events + `"Search all mail for 'Fernhill'"`, but omits Maren Holt's inbox thread (`studio@woozy.example/fernhill`) because local mail indexing checks subject/sender/ask without checking thread body/snippet text.
- **Fix Direction:** Include message preview/body text in local Command Bar mail matching so obvious inbox hits appear immediately alongside Projects and Events.

---

## 4. Diagnostic Screenshots Captured (`before/`)

All screenshots saved under `/Users/ethanwu/.t3/userdata/providers/antigravity/ac0a3dfd6dddb20962cecff6ee5fe65e19d3923be20e52c5ab52ff877f7e4c32/antigravity-acp/brain/a53c08eb-46b5-42fd-b8ef-31d1ac033985/scratch/qa-shots/before/`:

- `home.png` — Live Home screen (`Dece...` month truncation & missing `Home` NavRail button visible)
- `mail.png` — Live 3-pane Mail screen (ReadingPane toolbar clipping `"Add to"`, off-screen `"More actions"`/`"Close email"`, stray space before comma visible)
- `reply.png` — Live `ReplyPane` with direction chips, sign-off selector, quick-adjust bar, and draft input
- `calendar.png` — Live Calendar Week view (`7 – 13 Dec`, 15 events, live Now line)
- `calendar-month.png` — Live Calendar Month view (35 cells, all-day pills, tentative/declined styling)
- `event-form.png` — Live anchored `EventFormCard` with preview slot on Friday
- `tasks-tree-h.png` — Live Tasks Tree (Horizontal) crash into `AppErrorBoundary` (`Cannot read properties of undefined (reading 'length')`)
- `tasks-tree-v.png` — Live Tasks Tree (Vertical) crash state (blocked by same `ProjectTreeView` crash)
- `tasks-board.png` — Live Tasks Board view against real Swift bridge (via `tasksOpenOn: "board"` + reload)
- `tasks-table.png` — Live Tasks Table view against real Swift bridge (`Doing now ⌄` colliding with `Title` visible)
- `settings-appearance.png` — Live Settings → Appearance tab (`Classic` theme, 5th curated preset clipped)
- `theme-noir.png` — Live `Noir` theme switch (`SHORTC` clipped in Settings `TabRow`, `CALEND...` truncated in `NavRail`)
- `theme-neubrutal.png` — Live `Neubrutal` theme switch (hard shadows, yellow ground, purple accent)
- `command-bar.png` — Live Command Bar (`Ctrl+K`, query `"Fernhill"`)
- `todobar-pill.png` — Live Floating To-Do Bar compact pill (`320×48`)
- `todobar.png` — Live Floating To-Do Bar expanded panel (`440×580`, Today + Later lanes, Smart Capture)

---

## 5. Process Cleanup Confirmation

Verified via `ps aux | grep -iE 'woozy-mail-windows-port|WoozyMailBridge'` after all probes: **0 leftover Electron processes, 0 leftover `WoozyMailBridge` processes**, and all temporary `--user-data-dir` directories were removed.
