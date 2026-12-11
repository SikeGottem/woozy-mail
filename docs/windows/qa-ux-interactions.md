# QA Audit 3: UX Interactions, Dead Controls, Shortcuts & Cross-Window Sync

**Branch:** `feat/windows-port`  
**Worktree:** `/Users/ethanwu/Developer/woozy-mail-windows-port`  
**Scope:** Full static and behavioral code audit of `windows/src/` (`App.tsx`, `main.tsx`, `todobar.tsx`, `state/AppContext.tsx`, `bridge/`, `utils/shortcuts.ts`, `theme/`, `components/ui/`, and all `screens/*` directories) plus Electron IPC & Swift Bridge push-event boundaries (`windows/electron/*`, `Sources/WoozyMailBridge/*`).  
**Status:** `issues_found` (Phase 1 read-only audit — no source files modified).

---

## Executive Summary

| Metric | Count |
| --- | ---: |
| **Total Issues Found** | **54** |
| Critical | 15 |
| High | 26 |
| Medium | 13 |

### Coverage by Audit Pillar

| Pillar | Issue IDs | Count |
| --- | --- | ---: |
| 1. Dead, Stubbed, Unmounted & Local-Only Controls | `UX-001` – `UX-012` | 12 |
| 2. Cross-Window State Sync (Main ↔ To-Do Bar) & Bridge Lifecycle | `UX-013` – `UX-020` | 8 |
| 3. Keyboard Shortcut Conflicts & macOS / Windows Key Handling | `UX-021` – `UX-029` | 9 |
| 4. Form, Modal & State Completeness | `UX-030` – `UX-045` | 16 |
| 5. Theme & Style Hook Fidelity (All 20 Themes) | `UX-046` – `UX-054` | 9 |

### CONTRACT.md & SECURITY.md Compliance Verification
- **Zero autonomous actions:** Verified across `ReadingPane`, `TodayStrip`, `CalendarSidebar`, `TasksScreen` (`proposeProjectSort`), and `ProjectSheetModal` (`proposeProjectSteps`) — no auto-send, auto-archive, auto-delete, auto-task-create, or auto-task-complete paths exist.
- **No mail deletion:** Verified zero `mail.delete` / `mail.trash` UI affordances anywhere in `windows/src/`.
- **Accounts & HTML safety:** `MailAccountsPanel` enforces TLS 1.2+/STARTTLS, clears typed IMAP passwords on failure and unmount, enforces `confirmGuessedServers` for unrecognised domains, and allow-lists `accounts.google.com` and `*.microsoft.com` OAuth URLs. `EmailHtmlFrame` strips scripts/event handlers and uses sandboxed iframe rendering.

---

## Critical Issues Index

1. **`UX-001`** — `ScheduledListView` is unmounted dead code; Scheduled tab in `InboxPane` lacks Edit, Reschedule, Send Now, account filter, and search.
2. **`UX-002`** — Mail "Add to calendar" toolbar button & TodayStrip Alt-click open `EventFormCard` off-screen without switching to Calendar (clicking visibly does nothing).
3. **`UX-003`** — `ProjectSheetModal` Edit (Rename/Icon/Colour/Goal/Status), project status menu, and Dissolve-archive only mutate local `projectOverrides` state — zero Bridge RPC; all edits vanish on screen switch or reload.
4. **`UX-004`** — Floating To-Do Bar "Open Woozy Mail" button sends an OS notification toast instead of focusing `mainWindow`.
5. **`UX-005`** — To-Do Bar Today/Later lane moves and subtask nesting are `localStorage`-only — zero Bridge RPC and zero sync with Main Window.
6. **`UX-006`** — Nine Settings preferences (`remoteImages: 'load'`, `blockTrackers: false`, `afterArchive`, `secondLine`, `refreshSeconds`, `openingFilter`, `calendarOpensOn`, `newEventCalendar`, `tableSort`) are completely ignored at runtime.
7. **`UX-013`** — Electron startup race (`void bridgeHost.start()` vs `createMainWindow()`) permanently degrades live desktop app to Demo mode if `system.hello` arrives before Swift bridge finishes spawning.
8. **`UX-014`** — Daily Sticky Note has zero cross-window sync between Main Window and Floating To-Do Bar (`tasks.sticky.save` emits no notification for daily notes).
9. **`UX-021`** — `ComposeModal` and `ReplyPane` reject `Ctrl+Enter`/`Ctrl+Shift+Enter` on macOS preview and stop responding whenever focus moves outside the inner modal container.
10. **`UX-030`** — `SettingsModal` (`zIndex: 90`) opens behind `ComposeModal` (`zIndex: 120`), making "Manage snippets…" and `Ctrl+,` invisible while composing.
11. **`UX-031`** — `ReadingPane` `WaitingReplyBox` Undo-send timer silently cancels and drops outgoing emails if the user switches screens during the hold window, and overwrites earlier timers on concurrent sends.
12. **`UX-032`** — To-Do Bar `Shift+Enter` append-to-sticky reads a stale `stickyNote` closure right after `loadStickyNote()`, silently dropping notes or overwriting yesterday's journal.
13. **`UX-033`** — `Make Task` inline strip Priority dropdown looks up pre-RPC stale `app.allTasks` by title (`undefined` or mutates an unrelated existing task).
14. **`UX-046`** — `HomeScreen` ruled cards are completely illegible (black text on dark navy/forest/photo ground) on any `deepColour` Light theme with `Surface: Crisp ruled` or custom Home picture.
15. **`UX-047`** — `TodayStrip` event blocks are completely illegible in `Neubrutal` Dark (cream-white text on bright neon fills) and transparent/unprinted in `Riso`.

---

## 1. Dead, Stubbed, Unmounted & Local-Only Controls

### `UX-001` [Critical] `ScheduledListView` is completely unmounted dead code; Scheduled tab lacks Edit, Reschedule, Send Now, Filter & Search
- **Files:**
  - `windows/src/screens/mail/InboxPane.tsx:875-914, 1612-1730`
  - `windows/src/screens/compose/ScheduledListView.tsx:1-900`
- **Root Cause:** `ScheduledListView` implements full scheduled-queue management (Edit in composer/reply pane, Reschedule with `SendLaterPopover`, Send Now, Cancel with Undo, Retry failed, account filter, and search). However, `InboxPane.tsx` never imports or mounts `ScheduledListView`. Instead, lines `875-914` render a barebones local `ScheduledRowItem` (`1612-1730`) that ONLY supports `Cancel` and `Try again`, completely omits `Edit`, `Reschedule`, and `Send now`, and ignores both `accountFilter` and `searchQuery`.
- **Fix:** Replace the inline `ScheduledRowItem` list inside `InboxPane.tsx:875-914` with `<ScheduledListView />` (passing `accountFilter` and `searchQuery`), and remove the redundant `ScheduledRowItem` implementation.

### `UX-002` [Critical] Mail "Add to calendar" toolbar button and TodayStrip Alt-click visibly do nothing
- **Files:**
  - `windows/src/screens/mail/ReadingPane.tsx:434, 442, 942-954`
  - `windows/src/screens/mail/TodayStrip.tsx:190-199`
  - `windows/src/state/AppContext.tsx:2105-2144`
- **Root Cause:** Clicking "Add to calendar" in `ReadingPane` or Alt-clicking a suggested event in `TodayStrip` calls `openNewEventForm(...)`, which populates `eventForm` state in `AppContext` WITHOUT switching `activePlace` to `'calendar'`. Because `EventFormCard` only mounts inside `CalendarScreen` (`CalendarScreen.tsx:920-953`), the form opens hidden off-screen while the user remains on Mail with zero visual feedback (only a subtle dot appears on the Calendar rail icon).
- **Fix:** Call `setActivePlace('calendar')` (and `setCalendarAnchorDate(...)` matching the prefilled event's date) inside `openNewEventForm` or in the `ReadingPane`/`TodayStrip` handlers, OR render `EventFormCard` in a root modal overlay when `activePlace !== 'calendar'`.

### `UX-003` [Critical] Project editing (`ProjectSheetModal`), status changes, and dissolve-archive are local-only (zero Bridge RPC)
- **Files:**
  - `windows/src/screens/tasks/TasksScreen.tsx:69-71, 270-311, 921-941`
- **Root Cause:**
  - `handleChangeProjectStatus` (`270-283`) writes only to component-local `projectOverrides` state and shows a `"marked ..."` toast — never calling any Bridge RPC.
  - `ProjectSheetModal`'s `onUpdate` (`935-941`) writes `name`, `icon`, `color`, `goal`, and `status` only to local `projectOverrides` and shows `"Updated ..."` — never calling any Bridge RPC.
  - `handleDissolveProject` (`285-311`) moves open steps to `projectId: null` via RPC, then archives the project ONLY in local `projectOverrides` (`297-300`).
  - `onCreate` (`921-934`) saves `goal` only in local `projectOverrides`.
  - Navigating to Mail/Home/Calendar unmounts `TasksScreen`, silently discarding every rename, icon/color pick, status change, goal, and dissolve-archive!
- **Fix:** Add `projects.update` (supporting `name`, `icon`, `color`, `goal`, `status`) and `projects.dissolve` (or `status: 'archived'`) RPC methods in Swift Bridge + `BridgeClient` + `AppContext`, call them from `TasksScreen`, and delete `projectOverrides`.

### `UX-004` [Critical] Floating To-Do Bar "Open Woozy Mail" button sends an OS notification instead of focusing main window
- **Files:**
  - `windows/src/screens/todobar/TodoBarApp.tsx:1398-1412`
  - `windows/electron/main.ts:732-746`
  - `windows/electron/preload.ts`
- **Root Cause:** Clicking "Open Woozy Mail" in the floating To-Do Bar invokes:
  ```ts
  window.woozy.platform.notify({ title: 'Woozy Mail', body: 'Opening Woozy Mail', action: { type: 'focus-mail' } });
  ```
  `main.ts:732-746` only displays a native OS toast notification and only focuses `mainWindow` if the user manually clicks that OS toast banner! Clicking the button itself never focuses or restores `mainWindow`.
- **Fix:** Add an explicit `woozy:window:focus-main` IPC channel (`window.woozy.windowControls.focusMain()` or `window.woozy.todoBar.focusMainWindow()`) that calls `focusMainWindow()` directly in `main.ts`, and call it from `TodoBarApp.tsx:1400`.

### `UX-005` [Critical] To-Do Bar lane moves ("Today"/"Later") and subtask nesting are `localStorage`-only (no Bridge RPC)
- **Files:**
  - `windows/src/screens/todobar/TodoBarApp.tsx:1272-1305, 1344-1371`
- **Root Cause:** `handleMoveLane` (`1272-1305`) persists lane changes (`today` ↔ `later`) ONLY to `window.localStorage` (`LANE_OVERRIDE_KEY`), never calling `updateTask` / `tasks.update` to update `dueDate` / scheduling in the Bridge. Similarly, `Tab` / `Shift+Tab` / drag subtask reparenting writes ONLY to `localStorage` (`PARENT_MAP_KEY`). Main Window (`Home`, `Mail` TodayStrip, `Calendar` sidebar, `Tasks`) never reflects any lane move or nesting performed in the To-Do Bar.
- **Fix:** For lane moves, call `app.updateTask({ taskId, dueDate: lane === 'today' ? todayIso : tomorrowIso })` (or a dedicated backend scheduling field) so both windows stay synced via `tasks.updated`. For subtask nesting, either persist `parentTaskId` through `tasks.update` or remove the misleading local-only nesting until backed by storage.

### `UX-006` [Critical] Nine Settings preferences are completely ignored at runtime
- **Files:**
  - `windows/src/state/AppContext.tsx:641, 860-895, 1060, 1194-1196, 2107-2110`
  - `windows/src/screens/mail/ReadingPane.tsx:804`
  - `windows/src/screens/mail/EmailHtmlFrame.tsx:255`
  - `windows/src/screens/mail/InboxPane.tsx`
  - `windows/src/screens/tasks/ProjectTableView.tsx:112`
  - `windows/src/screens/settings/SettingsTabs.tsx:564-674, 798-914, 966-980`
- **Root Cause:** Every one of the following user-facing Settings controls updates `preferences` in the bridge, yet the UI never reads the saved preference:
  1. **Mail › Remote images (`preferences.remoteImages === 'load'`)**: `AppContext.tsx:1060` and `ReadingPane.tsx:804` check only `Boolean(remoteImagesLoadedByThread[id])` — remote images remain blocked on every thread even when set to "Always load".
  2. **Mail › Block tracking pixels (`preferences.blockTrackers`)**: `EmailHtmlFrame.tsx:255` hardcodes `blockTrackers: true`, ignoring `preferences.blockTrackers === false`.
  3. **Mail › After archiving (`preferences.afterArchive`)**: `AppContext.tsx:1194-1196` always closes the reading pane (`setOpenThreadKey(null)`) instead of opening the next thread when `'nextEmail'` or `'automatic'` (wide).
  4. **Mail › Second line (`preferences.secondLine`)**: Never read anywhere in `InboxPane.tsx`; toggling it off does nothing.
  5. **Mail › Check frequency (`preferences.refreshSeconds`)**: No polling timer in `AppContext.tsx` reads `preferences.refreshSeconds`.
  6. **Mail › Opening filter (`preferences.openingFilter`)**: `mailFilter` is always initialized to `'all'` and never applies `openingFilter` on startup.
  7. **Calendar › Calendar opens on (`preferences.calendarOpensOn`)**: `calendarSpan` is always initialized to `'week'` and never applies `calendarOpensOn` on startup.
  8. **Calendar › New events go in (`preferences.newEventCalendar`)**: `openNewEventForm` (`AppContext.tsx:2107-2110`) ignores `preferences.newEventCalendar` and always picks the first editable calendar.
  9. **Tasks › Table default sort (`preferences.tableSort`)**: `AppContext.tsx:641, 882-892` never initializes `tableSort` from `settingsRes.preferences.tableSort`, AND `ProjectTableView.tsx:112` uses hardcoded local `useState<TableColumnSort>('treeOrder')` that doesn't even accept `tableSort` as a prop.
- **Fix:** Wire each of the 9 preferences to its corresponding consumer (`selectThread`/`ReadingPane`/`EmailHtmlFrame`, `archiveThread`, `InboxRowItem`, `AppContext` mail polling interval & bootstrap initialization, `openNewEventForm`, and `ProjectTableView` initial `sortCol`).

### `UX-007` [High] Settings › Writing Local AI (Ollama / Foundry) endpoint, model & engine selector are `localStorage`-only and ignored by Reset
- **Files:**
  - `windows/src/screens/settings/SettingsTabs.tsx:51-53, 1057-1079, 1244-1280, 1420-1423`
- **Root Cause:** `aiEngine`, `localEndpoint`, and `localModel` are stored strictly in `window.localStorage` (`woozy.aiEngine`, `woozy.localAiEndpoint`, `woozy.localAiModel`). Neither `AppContext`, `BridgeClient`, nor `Sources/WoozyMailBridge` ever reads them, so configuring an Ollama/Foundry endpoint and model has no effect on draft generation. Additionally, `Reset this tab` (`1420-1423`) calls `resetSettingsTab('writing')`, which never resets these three localStorage keys or local component state, and `isTabChanged(preferences, 'writing')` misses changes to them.
- **Fix:** Persist `aiEngine`, `localAiEndpoint`, and `localAiModel` in Bridge `settings.update` so the Swift Bridge AI runner uses them, and include them in `resetSettingsTab('writing')` and `isTabChanged`.

### `UX-008` [High] Calendar Sets and Reply Snippets are ephemeral in-memory state only (lost on reload)
- **Files:**
  - `windows/src/state/AppContext.tsx:2072-2103, 2768-2786`
- **Root Cause:** `createCalendarSet`, `deleteCalendarSet`, `addSnippet`, and `removeSnippet` only call React `setState`. They call neither Bridge RPC nor `localStorage`. Every saved Calendar Set and every custom Reply Snippet created in Settings › Writing disappears on window reload.
- **Fix:** Persist Calendar Sets and Reply Snippets via Bridge `settings.update` (with `localStorage` fallback in Demo mode) and hydrate them during `AppProvider` bootstrap.

### `UX-009` [High] `preferences.opensOn === 'lastUsed'` and `preferences.tasksOpenOn === 'lastUsed'` never persist last-used state
- **Files:**
  - `windows/src/state/AppContext.tsx:884-889, 2788-2790`
- **Root Cause:** `AppContext` checks `settingsRes.preferences.opensOn !== 'lastUsed'` and `tasksOpenOn !== 'lastUsed'` at bootstrap, but `setActivePlace` (`2788-2790`) and `setTasksView` never persist the last visited place or tasks view to `uiSettings` or `localStorage`. Selecting "Where you left off" always boots into default `'home'`/`'tree'`.
- **Fix:** Persist `lastPlace` and `lastTasksView` (and `lastMailFilter` / `lastCalendarSpan` for `UX-006`) in `uiSettings` or `localStorage` on change, and restore them during bootstrap when the corresponding preference is `'lastUsed'`.

### `UX-010` [High] Compact window mode (`<760px`) hides `NavRail` with zero mouse/touch entrypoints to Settings, Command Bar, or To-Do Bar
- **Files:**
  - `windows/src/App.tsx:595`
  - `windows/src/screens/shell/TitleBar.tsx:394-423, 510-535`
- **Root Cause:** When viewport width drops below `760px` (`isCompact === true`), `App.tsx:595` unmounts `<NavRail />`. `TitleBar.tsx:394-423` replaces the rail places with a `<Segmented>` switcher, but omits the three utility buttons (`Search / Command Bar`, `To-Do Bar`, `Settings`) completely. Users on narrow/split-screen windows cannot click to open Settings, Search, or To-Do Bar.
- **Fix:** Add compact `<IconButton>` controls (or an overflow menu) for Search (`Ctrl+K`), To-Do Bar, and Settings (`Ctrl+,`) in `TitleBar` when `compact === true`.

### `UX-011` [Medium] ReadingPane "Save all" attachments loops single-file Save dialog N times instead of using `platform.saveAllAttachments`
- **Files:**
  - `windows/src/screens/mail/ReadingPane.tsx:1896-1900`
  - `windows/electron/preload.ts` / `windows/electron/windowsPlatform.ts`
- **Root Cause:** Electron exposes `window.woozy.platform.saveAllAttachments` (single native folder picker), yet `ReadingPane.tsx:1896-1900` loops over every attachment calling `handleSaveAttachment`, popping up N sequential Save File dialogs.
- **Fix:** When `window.woozy?.platform?.saveAllAttachments` is available, fetch all attachment blobs (or bridge temp paths) and pass them in one batch to `saveAllAttachments`.

### `UX-012` [Medium] Settings › General "Reset this tab" button stays disabled when only "Show Home screen" was toggled
- **Files:**
  - `windows/src/screens/settings/SettingsTabs.tsx:194-198, 411-414`
  - `windows/src/screens/settings/SettingsChrome.tsx:101-104`
- **Root Cause:** "Show Home screen" mutates `uiSettings.homeShown` (`SettingsTabs.tsx:197`), NOT `preferences`. However, `ResetRow` passes `changed={isTabChanged(preferences, 'general')}`, which only checks `preferences` keys. If the user only disables Home, "Reset this tab" remains disabled.
- **Fix:** Compute `changed={isTabChanged(preferences, 'general') || uiSettings.homeShown !== DEFAULT_UI_SETTINGS.homeShown}` in `GeneralTab`.

---

## 2. Cross-Window State Sync (Main Window ↔ Floating To-Do Bar) & Bridge Lifecycle

### `UX-013` [Critical] Startup race in Electron `main.ts` permanently degrades app to Demo mode
- **Files:**
  - `windows/electron/main.ts:951-952`
  - `windows/electron/bridgeHost.ts:458`
  - `windows/src/bridge/client.ts:246-273`
- **Root Cause:** `main.ts:951-952` launches `void bridgeHost.start()` concurrently with `createMainWindow()` without awaiting bridge readiness. If the renderer mounts `AppProvider` and invokes `system.hello` before `bridgeHost.spawn()` finishes, `bridgeHost.call()` rejects immediately with `-32003` (`BRIDGE_NOT_RUNNING`). `BridgeClient.connect()` (`client.ts:246-273`) catches that single error and permanently falls back to `DemoBridgeAdapter` with zero retry or backoff, leaving the live Electron app stuck in Demo mode until manual restart.
- **Fix:** Await `bridgeHost.start()` (or queue incoming RPC calls inside `BridgeHost.call()` while `state === 'starting'` up to a startup timeout), and add bounded retry in `BridgeClient.connect()` before falling back to Demo mode.

### `UX-014` [Critical] Daily Sticky Note has ZERO cross-window sync between Main Window and Floating To-Do Bar
- **Files:**
  - `Sources/WoozyMailBridge/CalendarTasksHandlers.swift:732-752`
  - `windows/src/state/AppContext.tsx:907-932, 2467-2492`
- **Root Cause:**
  1. In `CalendarTasksHandlers.swift:732-752`, `tasks.sticky.save` only emits a `tasks.updated` notification when saving a task-attached sticky (`taskId != nil`); saving the daily journal sticky (`taskId == nil`) emits NO bridge push notification at all.
  2. `AppContext.tsx:907-932` only refreshes `refreshTasksAndProjects()` on `tasks.updated` and NEVER reloads `stickyNote` or listens for sticky updates.
  3. Consequently, editing the daily Sticky Journal in the Floating To-Do Bar never updates the Main Window (and vice versa), leaving stale `stickyNote.base` values that cause silent overwrites on subsequent saves.
- **Fix:** Emit a `tasks.stickyUpdated` (with `{ date, taskId }`) push notification from `CalendarTasksHandlers.swift` on every `tasks.sticky.save`, broadcast it to all windows via `BridgeHost`, and subscribe in `AppContext` to refresh `stickyNote` when the matching date/task changes (plus `BroadcastChannel` / `storage` fallback for Demo mode).

### `UX-015` [High] Demo/Fallback mode has ZERO cross-window sync between Main Window and Floating To-Do Bar
- **Files:**
  - `windows/src/bridge/client.ts:154-160`
  - `windows/src/todobar.tsx:94`
- **Root Cause:** When the Swift bridge binary is unavailable (dev/preview/demo mode), `index.html` and `todobar.html` each instantiate an independent in-memory `DemoBridgeAdapter`. Adding, ticking, editing, or deleting a task or sticky note in `todobar.html` never appears in `index.html` (and vice versa).
- **Fix:** Add a lightweight `BroadcastChannel('woozy-demo-sync')` (or `localStorage` snapshot bus) inside `DemoBridgeAdapter` so mutations in either Electron renderer broadcast updated tasks/stickies/settings and emit `tasks.updated` / `settings.updated` to sibling windows.

### `UX-016` [High] Electron `TODOBAR_STATE_CHANGED` IPC never reaches Main Window (`NavRail` & Settings go stale)
- **Files:**
  - `windows/electron/todoBarWindow.ts:522-527`
  - `windows/src/screens/shell/NavRail.tsx:307-324`
  - `windows/src/screens/settings/SettingsTabs.tsx:106-117`
- **Root Cause:** `TodoBarWindowManager.broadcastState()` (`todoBarWindow.ts:522-527`) sends `IPC_CHANNELS.TODOBAR_STATE_CHANGED` ONLY to `this.window` (the To-Do Bar window itself), never to `mainWindow` (or `BrowserWindow.getAllWindows()`). Both `NavRail.tsx:313` and `SettingsTabs.tsx:113` subscribe to `window.woozy.todoBar.onStateChange`, expecting live updates when the user toggles the To-Do Bar with `Alt+Space` or from the system tray — those listeners never fire!
- **Fix:** Broadcast `IPC_CHANNELS.TODOBAR_STATE_CHANGED` to every live `BrowserWindow` (`BrowserWindow.getAllWindows()`) inside `TodoBarWindowManager.broadcastState()`.

### `UX-017` [High] Cross-window Theme sync in To-Do Bar misses `themeColours` and ignores `null` resets
- **Files:**
  - `windows/src/screens/todobar/TodoBarApp.tsx:223-244`
  - `windows/src/theme/ThemeProvider.tsx:189-255`
- **Root Cause:** `useCrossWindowThemeSync()` in `TodoBarApp.tsx:223-244`:
  1. Never handles `STORAGE_KEYS.themeColours`, so per-theme custom background/panel/text/accent colour changes in Main Window never update the Floating To-Do Bar.
  2. Guards `STORAGE_KEYS.look` (`236`) and `STORAGE_KEYS.theme` (`228`) with `if (event.newValue)`. When Main Window calls `resetLook()` (`ThemeProvider.tsx:251`, which calls `localStorage.removeItem(STORAGE_KEYS.look)` -> `event.newValue === null`), To-Do Bar ignores the event and stays stuck on the old Look & Craft overrides.
- **Fix:** Move cross-window `storage` sync into `ThemeProvider.tsx` itself (shared by both windows), handling `STORAGE_KEYS.theme`, `STORAGE_KEYS.look` (calling `resetLook()` when `newValue === null`), `STORAGE_KEYS.accent`, and `STORAGE_KEYS.themeColours`.

### `UX-018` [High] `AppContext` `mail.updated` never refreshes `scheduledSends` or `openThreadDetail`
- **Files:**
  - `windows/src/state/AppContext.tsx:907-909, 1646-1665`
  - `Sources/WoozyMailBridge/BridgeServer.swift:460, 473`
- **Root Cause:** When the Swift bridge dispatches or fails a scheduled send, it emits `mail.updated`. `AppContext.tsx:907-909` only runs `refreshMail()`, which does NOT refresh `scheduledSends` (leaving already-sent items stuck in the Scheduled queue) and does NOT refresh `openThreadDetail` (leaving the open ReadingPane missing newly arrived or newly sent messages). `sendReply` (`1646-1665`) also omits refreshing `openThreadDetail`.
- **Fix:** Refresh `scheduledSends` inside `refreshMail()` (or in the `mail.updated` handler) and re-fetch `mail.thread` whenever `openThreadKey` is non-null after `mail.updated` or `sendReply`.

### `UX-019` [Medium] Floating To-Do Bar mounts full `AppProvider`, causing redundant fetches and taskbar badge contention
- **Files:**
  - `windows/src/todobar.tsx:94`
  - `windows/src/state/AppContext.tsx:832-856, 2880-2889`
- **Root Cause:** `todobar.tsx:94` wraps `<TodoBarApp />` in the full `<AppProvider />`, which fetches full mail threads, calendar events, drafts, scheduled sends, and accounts on mount AND runs the `setBadgeCount` effect (`2880-2889`), competing with `mainWindow` over Electron's taskbar/tray badge count.
- **Fix:** Add a `scope?: 'full' | 'todobar'` prop to `AppProvider` so `todobar.tsx` only bootstraps tasks, projects, sticky note, and settings, and skips `setBadgeCount` and `onAppCommand` registration.

### `UX-020` [Medium] `App.tsx` Bridge-to-`ThemeProvider` hydration drops `themeColours` and stops syncing permanently
- **Files:**
  - `windows/src/App.tsx:268-300`
- **Root Cause:** `AppShell`'s one-time hydration effect (`270-300`) checks `hasLocalThemeOverride()` and skips hydration whenever `woozy.theme` exists in `localStorage`. Even on a fresh profile where it DOES run, it hydrates `theme`, `accent`, and `look`, but never hydrates `app.appearance.themeColours`.
- **Fix:** Hydrate `app.appearance.themeColours` alongside `theme`/`accent`/`look` on bridge bootstrap, and reconcile `ThemeProvider` state when `settings.updated` notifications arrive from the bridge.

---

## 3. Keyboard Shortcut Conflicts & macOS / Windows Key Handling

### `UX-021` [Critical] `ComposeModal` & `ReplyPane` reject `Ctrl+Enter`/`Ctrl+Shift+Enter` on macOS preview and fail when focus leaves inner div
- **Files:**
  - `windows/src/screens/compose/ComposeModal.tsx:456-458`
  - `windows/src/screens/compose/ReplyPane.tsx:434-436`
  - `windows/src/App.tsx:361-366, 504-506`
- **Root Cause:**
  1. While `App.tsx:361-366` ergonomically accepts BOTH `Ctrl` and `Cmd` on macOS previews, `ComposeModal.tsx:456-458` and `ReplyPane.tsx:434-436` strictly enforce `isMac ? e.metaKey && !e.ctrlKey : e.ctrlKey && !e.metaKey`, silently rejecting `Ctrl+Enter` and `Ctrl+Shift+Enter` on macOS preview.
  2. Both rely solely on a React container `onKeyDown` handler. If focus moves to the outer backdrop or a portalled/detached element, the container handler doesn't fire, and `App.tsx:504-506` hits `default: break;` — completely dropping the `sendActiveDraft` and `toggleSendLater` actions resolved by `shortcuts.ts:337-340`!
- **Fix:** Accept `event.ctrlKey || (platform === 'macos' && event.metaKey)` consistently (or share a single `isPrimaryMod(event, platform)` helper), and attach a `window` listener (or handle `sendActiveDraft`/`toggleSendLater` via an AppContext/ref callback from `App.tsx`).

### `UX-022` [High] `Escape` leaks out of menus and inner popovers, simultaneously dismissing parent modals or open emails
- **Files:**
  - `windows/src/components/ui/Fields.tsx:796-798, 943-945` (`MenuWord`, `Dropdown`)
  - `windows/src/components/ui/TabRow.tsx:275-277` (`More` overflow menu)
  - `windows/src/screens/mail/ReadingPane.tsx:255-262` (`MoreActionsMenu`)
  - `windows/src/screens/mail/InboxPane.tsx:245-249` (`ContextMenu`)
  - `windows/src/screens/calendar/EventFormCard.tsx:1639-1645, 1813-1819, 1942-1948` (`InlineDatePickerPopover`, `QuickTimeMenu`, `DetailChoicePopover`)
- **Root Cause:**
  - `MenuWord`, `Dropdown`, `TabRow`, `ReadingPane`'s `MoreActionsMenu`, and `InboxPane`'s `ContextMenu` listen on `document` for `Escape` WITHOUT calling `event.preventDefault()` or `event.stopPropagation()`. The event bubbles to `window`, where `SettingsModal`, `CalendarScreen`, `MailScreen`, and `App.tsx` ALSO execute their `Escape` handlers — closing BOTH the dropdown AND the entire `SettingsModal`, `EventFormCard`, or open email thread in one keypress!
  - `InlineDatePickerPopover`, `QuickTimeMenu`, and `DetailChoicePopover` inside `EventFormCard` have NO `Escape` listener at all, so `Escape` jumps straight to `CalendarScreen` and closes/shakes the whole event form.
- **Fix:** Register capture-phase (or `document`-level with `event.preventDefault(); event.stopPropagation();`) `Escape` handlers in every menu/popover (`MenuWord`, `Dropdown`, `TabRow`, `MoreActionsMenu`, `ContextMenu`, `InlineDatePickerPopover`, `QuickTimeMenu`, `DetailChoicePopover`), and ensure `SettingsModal`, `MailScreen`, `CalendarScreen`, and `App.tsx` bail out when `event.defaultPrevented` is true.

### `UX-023` [High] Single-key `Enter` hijacks focused `<button>` / `<a>` elements on Home and Mail
- **Files:**
  - `windows/src/screens/home/HomeScreen.tsx:839-846`
  - `windows/src/screens/mail/MailScreen.tsx:272-279`
  - `windows/src/screens/mail/InboxPane.tsx:325-332`
- **Root Cause:** Global `window` `keydown` handlers check `isTypingTarget(event.target)` (which returns `false` for `<button>`, `<a>`, `[role="tab"]`, `[role="radio"]`), then intercept `Enter` with `event.preventDefault()`. When a keyboard user Tabs onto a toolbar button, filter tab, or `NavRail` button and presses `Enter`, the shortcut hijacks the keypress and opens the highlighted Home card or Mail thread instead of activating the focused button.
- **Fix:** Before handling bare `Enter` in window-level shortcuts, check `const el = event.target as HTMLElement | null; if (el?.closest('button, a, [role="button"], [role="tab"], [role="radio"], [role="menuitem"], [role="option"], [role="switch"]')) return;`.

### `UX-024` [High] `CalendarScreen` single-letter shortcuts lack `composeOpen` and `linkWarning` guards
- **Files:**
  - `windows/src/screens/calendar/CalendarScreen.tsx:484-573`
- **Root Cause:** `CalendarScreen`'s `keydown` guard (`487-490`) checks `settingsOpen || accountsModalOpen || shortcutsOpen || commandBarOpen || freeTimesOpen`, but omits `composeOpen` and `linkWarning !== null`. If a user presses `Ctrl+Shift+N` on Calendar to open `ComposeModal` and focus lands on a modal button (e.g., Attach, Cc, Send Later, Close), pressing `J`, `K`, `D`, `W`, `M`, `T`, `N`, or `Delete` executes Calendar mutations behind the Compose modal!
- **Fix:** Add `composeOpen || linkWarning !== null` to the modal-blocking guard at `CalendarScreen.tsx:487`.

### `UX-025` [High] `Ctrl+2` and `Ctrl+Shift+N` ignore `preferences.showsCalendar === false`
- **Files:**
  - `windows/src/App.tsx:430-446`
- **Root Cause:** Line `431-432` checks `uiSettings.homeShown` for `home` and `preferences.showsTasks` for `tasks`, but forgets to guard `action.place === 'calendar' && !app.preferences.showsCalendar` — AND `case 'newEvent'` (`442-446`) switches to `'calendar'` and opens an event form even when Calendar is disabled in Settings › General.
- **Fix:** Add `if (action.place === 'calendar' && !app.preferences.showsCalendar) break;` at line `432`, and guard `case 'newEvent'` with `if (!app.preferences.showsCalendar) break;`.

### `UX-026` [High] Documented keyboard shortcuts are unimplemented in Mail, Calendar, and To-Do Bar
- **Files:**
  - `windows/src/screens/mail/MailScreen.tsx:284-343` (`W` — Remind me if no reply)
  - `windows/src/screens/calendar/CalendarScreen.tsx:484-573` (`ArrowUp`/`ArrowDown`, `Enter`)
  - `windows/src/screens/todobar/TodoBarApp.tsx:1308-1381` (`Mod+W` collapse, `Enter` on focused row)
  - `windows/src/screens/command/ShortcutsSheet.tsx:79, 92, 96, 118, 124`
  - `windows/src/screens/settings/SettingsTabs.tsx:1479, 1504, 1508`
  - `windows/src/utils/shortcuts.ts:124, 414-415, 426-427, 433`
- **Root Cause:** Every one of these shortcuts is prominently advertised in BOTH `ShortcutsSheet` (`?`) and `Settings › Shortcuts`, and even mapped in `shortcuts.ts`, yet has zero handler in the actual screen:
  1. **`W` in Mail** (`mailOpenFollowUp`): `MailScreen.tsx:284-343` never switches on `'w'` (no follow-up popover opens).
  2. **`ArrowUp` / `ArrowDown` and `Enter` in Calendar**: `CalendarScreen.tsx:484-573` handles `ArrowLeft`/`ArrowRight`, `J`/`K`, `T`, `D`/`W`/`M`, `N`, `Ctrl+D`, `Delete`, `Escape`, but never handles `ArrowUp`/`ArrowDown` (cycle events or week in Month) or `Enter` (open/edit selected event).
  3. **`Mod+W` and `Enter` on focused task in To-Do Bar**: `TodoBarApp.tsx:1308-1381` handles `Escape`, `ArrowUp`/`ArrowDown`, `Space`, `Tab`/`Shift+Tab`, `Delete`, but ignores `Ctrl+W`/`Cmd+W` (collapse bar) and `Enter` on a focused task row.
- **Fix:** Implement the missing `W` handler in `MailScreen`, `ArrowUp`/`ArrowDown`/`Enter` handlers in `CalendarScreen`, and `Mod+W` / row-`Enter` in `TodoBarApp` (or remove unsupported entries from `ShortcutsSheet` and `SettingsTabs`).

### `UX-027` [High] Missing `Escape` dismissal in Board/Table `StepPopover` modals and leaked `Escape` in `ProjectTreeView`
- **Files:**
  - `windows/src/screens/tasks/ProjectBoardView.tsx:471-551`
  - `windows/src/screens/tasks/ProjectTableView.tsx:570-676`
  - `windows/src/screens/tasks/ProjectTreeView.tsx:234-257`
- **Root Cause:**
  1. `ProjectBoardView` and `ProjectTableView` render `StepPopover` and `StepDateCard` inside fixed backdrop overlays (`zIndex: 110`) with NO `Escape` key listener. Unless focus happens to sit inside the title or date `<input>`, pressing `Escape` does nothing.
  2. Conversely, `ProjectTreeView.tsx:234-257` attaches an unguarded `window` `keydown` listener for `Escape` that does NOT check `event.defaultPrevented` or whether `SettingsModal`, `CommandBar`, `ProjectSheetModal`, or `ComposeModal` is open — so pressing `Escape` to close Settings or CommandBar also closes the open `StepPopover` or cancels an AI Sort Preview behind it.
- **Fix:** Add `Escape` listeners (with `preventDefault()` + `stopPropagation()`) to the modal wrappers in `ProjectBoardView` and `ProjectTableView`, and guard `ProjectTreeView.tsx:235` with `if (e.defaultPrevented || app.settingsOpen || app.commandBarOpen || app.composeOpen || sheetModalOpen) return;`.

### `UX-028` [Medium] `CommandBar` hijacks `Home` and `End` keys while typing in search input
- **Files:**
  - `windows/src/screens/command/CommandBar.tsx:859-869`
- **Root Cause:** `CommandBar` attaches a capture-phase `window` `keydown` listener that intercepts `Home` and `End` to jump to the first/last palette result, calling `event.preventDefault()`. Users cannot press `Home` or `End` to move the text caret to the start/end of their search query inside `command-bar-input`.
- **Fix:** Ignore `Home`/`End` when `event.target === inputRef.current` and `query.length > 0` (or only support `ArrowUp`/`ArrowDown`/`PageUp`/`PageDown` for list navigation).

### `UX-029` [Medium] To-Do Bar `StickyJournalView` `Ctrl+[` / `Ctrl+]` listener fires even on Tasks tab or inside inputs
- **Files:**
  - `windows/src/screens/todobar/TodoBarApp.tsx:412-425`
- **Root Cause:** `StickyJournalView` registers a `window` `keydown` listener for `Ctrl+[` / `Ctrl+]` whenever mounted without checking whether `activeTab === 'sticky'` or guarding unrelated inputs, causing unintended journal date stepping when the user is on the Tasks tab (if kept mounted) or editing Quick Add.
- **Fix:** Only step journal dates when the Sticky tab is active and the target is either inside the Sticky view or non-input, and call `event.preventDefault()`.

---

## 4. Form, Modal & State Completeness

### `UX-030` [Critical] `SettingsModal` (`zIndex: 90`) opens BEHIND `ComposeModal` (`zIndex: 120`)
- **Files:**
  - `windows/src/screens/settings/SettingsModal.tsx:116`
  - `windows/src/screens/compose/ComposeModal.tsx:664`
  - `windows/src/screens/compose/ComposeTools.tsx` (`onManageSnippets`)
- **Root Cause:** `ComposeModal` uses `zIndex: 120`, while `SettingsModal` uses `zIndex: 90` (and `MailAccountsModal` uses `zIndex: 100`). Clicking "Manage snippets…" inside `ComposeModal` (which calls `openSettings('writing')`) or pressing `Ctrl+,` while composing renders `SettingsModal` completely obscured behind `ComposeModal`.
- **Fix:** Establish a single shared z-index scale (e.g., `ComposeModal: 90`, `ProjectSheetModal: 100`, `SettingsModal: 130`, `MailAccountsModal: 140`, `CommandBar: 150`, `ShortcutsSheet: 160`, `LinkWarning: 170`).

### `UX-031` [Critical] `ReadingPane` `WaitingReplyBox` send-hold timer drops outgoing emails on unmount and collides across threads
- **Files:**
  - `windows/src/screens/mail/ReadingPane.tsx:557-637`
- **Root Cause:** `WaitingReplyBox` manages its Undo-send delay timer in a single component-local `waitingSendTimerRef`.
  1. Its unmount cleanup (`useEffect` cleanup) clears `waitingSendTimerRef` without committing the pending send! If the user clicks "Send" on a pre-drafted reply and switches to Home, Calendar, or Tasks (or closes the thread) during the 5–30s Undo-send hold window, the email is **silently dropped forever** even though the toast says "Sending…".
  2. Clicking "Send" on Thread A and then Thread B within the hold window overwrites `waitingSendTimerRef.current`, silently cancelling Thread A's timer without sending it!
- **Fix:** Move all Undo-send hold timers into `AppContext` keyed by `pendingSendId` (just like `ComposeModal` / `ReplyPane` pending sends), so switching views never cancels an in-flight hold and concurrent sends never collide.

### `UX-032` [Critical] To-Do Bar `Shift+Enter` append-to-sticky uses stale `stickyNote` closure after `loadStickyNote`
- **Files:**
  - `windows/src/screens/todobar/TodoBarApp.tsx:1168-1179`
  - `windows/src/state/AppContext.tsx:2467-2492`
- **Root Cause:** When the user presses `Shift+Enter` in Quick Add to append a line to today's Daily Sticky Journal, `TodoBarApp.tsx:1168-1179` calls:
  ```ts
  await app.loadStickyNote({ date: logicalStickyToday });
  // ... immediately in the same closure:
  await app.saveStickyNote(nextContent);
  ```
  Because React state (`stickyNote`) has NOT re-rendered between those two awaited calls in the same handler, `app.saveStickyNote` reads the stale `stickyNote` from the previous render! If `stickyNote` was `null`, `saveStickyNote` returns early and **silently drops the note**; if `stickyNote` was open on yesterday's date, `saveStickyNote` **overwrites yesterday's journal** with today's appended line!
- **Fix:** Return the loaded `StickyNote` directly from `loadStickyNote()` and allow `saveStickyNote(content, target?: { date?: string; taskId?: number; base?: string })` to accept an explicit target/base instead of relying on stale React closure state.

### `UX-033` [Critical] `Make Task` inline strip Priority dropdown is broken (stale `allTasks` closure)
- **Files:**
  - `windows/src/screens/mail/ReadingPane.tsx:1701-1710`
- **Root Cause:** Submitting the inline `Make Task` strip calls `await makeTaskFromThread(row.id, title, dueDate)` (which doesn't accept `priority` and doesn't return the created task ID). Immediately afterward, lines `1705-1710` search `app.allTasks.find((t) => t.title === title)` from the **pre-RPC stale closure** to patch `priority`. That lookup either returns `undefined` (dropping the chosen priority) or matches an older unrelated task that happens to share the same title and corrupts its priority!
- **Fix:** Accept `priority?: TaskPriority` directly in `makeTaskFromThread` (passing it to `tasks.create` / `mail.makeTask`) and return the created `TaskItem` from `makeTaskFromThread`.

### `UX-034` [High] `ProjectSheetModal` wipes typed user input on background refresh, corrupts `afterIndices` on remove, and drops AI step dependencies
- **Files:**
  - `windows/src/screens/tasks/ProjectSheetModal.tsx:87-108, 157-163, 439-441`
  - `windows/src/screens/tasks/TasksScreen.tsx:921-934`
- **Root Cause:**
  1. `ProjectSheetModal.tsx:87-108` includes `allProjects` in its reset `useEffect` dependency array. Any background project/task poll or cross-window sync while the modal is open creates a new `allProjects` array reference and **resets the entire form** (`name`, `goal`, `icon`, `colorIndex`, `proposedSteps`), wiping everything the user typed!
  2. Removing a suggested step (`439-441`: `prev.filter((_, i) => i !== idx)`) shifts subsequent array indices without remapping `afterIndices`, so later steps display wrong dependency names (or drop them).
  3. On submit (`157-163`), `onCreate` strips `afterIndices` and sends flat `string[]` steps, discarding the entire dependency graph shown in the "Suggested steps" preview.
- **Fix:** Only initialize modal state on `open` transition (`false -> true`) or `project?.id` change (remove `allProjects` from deps using a ref for `firstUnusedPaletteIndex`). Key `ProposedNewStep` dependencies by stable `step.id` instead of array indices, and pass dependency edges through `onCreate` -> `addProjectStep` when creating the project.

### `UX-035` [High] `StepPopover` `Escape` in title commits instead of cancelling; `depMenuOpen` / `moreMenuOpen` never close on outside click or `Escape`
- **Files:**
  - `windows/src/screens/tasks/StepPopover.tsx:495-528, 617-621, 661-695, 933-984`
- **Root Cause:**
  1. `StepPopover.tsx:523-528` registers a cleanup `useEffect(() => () => commitTitle(), [step.id])`. When a user edits a step's title and presses `Escape` (`617-621`) to cancel, `onClose()` unmounts `StepPopover`, triggering the cleanup effect and **committing the cancelled edit**!
  2. Neither the "Add dependency" dropdown (`depMenuOpen`, `661-695`) nor the "More step actions" menu (`moreMenuOpen`, `933-984`) has an outside-click (`mousedown`) or `Escape` handler, leaving menus stuck open if the user clicks elsewhere in the popover.
- **Fix:** Track a `cancelledRef` set on `Escape` so unmount cleanup skips `commitTitle()`, and add outside-click + capture-`Escape` dismissal to both `depMenuOpen` and `moreMenuOpen` wrappers.

### `UX-036` [High] ReadingPane "Connect account" empty state opens TWO modals simultaneously
- **Files:**
  - `windows/src/screens/mail/ReadingPane.tsx:734-737`
- **Root Cause:** Clicking "Connect account" in the zero-accounts empty state calls BOTH `setAccountsModalOpen(true)` AND `openSettings('accounts')`, stacking `MailAccountsModal` (`zIndex: 100`) on top of `SettingsModal` (`zIndex: 90`) so closing one unexpectedly reveals a duplicate accounts UI behind it.
- **Fix:** Call only `setAccountsModalOpen(true)` (or only `openSettings('accounts')`).

### `UX-037` [High] `EventFormCard` `overflowY: 'auto'` clips inner popovers; right-click Delete deletes recurring events without scope confirmation
- **Files:**
  - `windows/src/screens/calendar/EventFormCard.tsx:860-865, 926-965, 1298-1335`
  - `windows/src/screens/calendar/CalendarScreen.tsx:964-968`
- **Root Cause:**
  1. `EventFormCard.tsx:862` sets `overflowY: 'auto'` on `FloatingCard` (344px wide). Per CSS spec, `overflow-y: auto` forces `overflow-x: auto` too. As a result, `InlineDatePickerPopover` (`width: 248px`, `left: 0`) on the All-Day End Date field overflows the right side of the card and clips columns, and `DetailChoicePopover` (`top: '100%'`) on Repeat/Alert chips near the bottom clips/scrolls inside the card.
  2. Right-clicking a recurring event on the calendar grid and selecting `Delete` (`CalendarScreen.tsx:964-968`) immediately calls `deleteEvent(target.id, 'single')` without confirmation or asking `Only this event` / `This and following` / `All events` (unlike `EventFormCard`'s Delete button).
- **Fix:** Render `EventFormCard`'s popovers via a fixed-position portal (or outside the scrollable body), and open the inline delete/series confirmation (or confirm dialog) when deleting from `EventContextMenuPopover`.

### `UX-038` [High] `openEditEventForm` drops `repeatRule` and corrupts `alertMinutes`; `updateEvent` ignores server `res.event`
- **Files:**
  - `windows/src/state/AppContext.tsx:2146-2167, 2200-2234`
- **Root Cause:**
  1. `openEditEventForm` (`2161-2162`) hardcodes `repeatRule: null` and maps `alertMinutes` via `=== 30 ? 'thirtyMinutes' : === 60 ? 'hour' : 'tenMinutes'` — turning `null` (calendar's own alert) and `1440` (`'day'`) into `'tenMinutes'`, so saving any unrelated change silently overwrites the event's reminder!
  2. `updateEvent` (`2224-2226`) never merges `res.event` back into `calendarEvents`, leaving server-computed fields (`alertMinutes`, `meetingUrl`, `webUrl`, `isRecurring`) stale until full refresh.
- **Fix:** Map `alertMinutes` accurately (`null -> null`, `10 -> 'tenMinutes'`, `30 -> 'thirtyMinutes'`, `60 -> 'hour'`, `1440 -> 'day'`), and replace the matching event in `calendarEvents` with `res.event` inside `updateEvent`.

### `UX-039` [High] Invite RSVP in `ReadingPane` and `EventFormCard` shows false success on RPC failure
- **Files:**
  - `windows/src/screens/mail/ReadingPane.tsx:1286-1297`
  - `windows/src/screens/calendar/EventFormCard.tsx:200-205`
- **Root Cause:**
  - `ReadingPane.tsx:1286-1297` calls `respondToInvite` (which catches errors internally without rethrowing or returning a boolean) and sets `setAnswered(ans)` inside `.finally()`, marking the invite as answered even when the RPC failed.
  - `ReadOnlyEventCard` (`EventFormCard.tsx:200-205`) optimistically sets `setLocalAnswer(ans)`, clears `rsvpSending` with a hardcoded `setTimeout(..., 350)`, and never reverts `localAnswer` if `respondToInvite` fails.
- **Fix:** Return `Promise<boolean>` from `respondToInvite` in `AppContext`, await it in both components, and only update/retain `answered`/`localAnswer` when `true` (reverting to `event.myResponse` on `false`).

### `UX-040` [High] `AppContext` Undo stale closures, `scheduleSend` draft leaks & `ScheduledListView`/`WaitingReplyCard` Edit race
- **Files:**
  - `windows/src/state/AppContext.tsx:1204-1206, 1236, 1331, 1386-1388, 1912-2010`
  - `windows/src/screens/compose/ScheduledListView.tsx:234-266`
  - `windows/src/screens/compose/WaitingReplyCard.tsx:263-267`
- **Root Cause:**
  1. `archiveThread` (`1204-1206`) and `snoozeThread` (`1386-1388`) pass `unarchiveThread`/`unsnoozeThread` captured *before* optimistic state updates moved the row — clicking Undo looks in the stale pre-move array and fails to restore the row optimistically. `archiveAllBulk` (`1236`) and `toggleHandled` (`1331`) undo callbacks call the bridge directly without updating optimistic state.
  2. `scheduleSend` (`1912-1968`) for a reply does not clear `parkedDrafts[threadKey]`, ignores `replyAll` recipients, and only searches `mailRows` (failing on snoozed/archived threads); for `newEmail`, it neither deletes the saved draft nor validates empty recipients.
  3. `cancelScheduledSend` (`1992-2010`) with `restoreToDraft: true` restores reply drafts into `parkedDrafts` but ignores restored `newEmail` drafts.
  4. `ScheduledListView.handleOpenInComposer` (`234-266`) and `WaitingReplyCard.ScheduledReplyLine.handleEdit` (`263-267`) call `startReply(item.threadKey)` immediately after `await cancelScheduledSend(...)` in the same tick before `parkedDrafts` re-renders — opening an empty `ReplyPane`!
- **Fix:** Use functional `setState` / ref-backed state in Undo callbacks, clean up `parkedDrafts`/saved drafts in `scheduleSend`, pass `replyAll` and check `snoozedRows`/`archivedRows`, and pass the restored body explicitly to `startReply(threadKey, { body })` / `openCompose(...)`.

### `UX-041` [High] To-Do Bar `StickyJournalView` drops dirty edits on collapse/unmount and swallows RPC errors silently
- **Files:**
  - `windows/src/screens/todobar/TodoBarApp.tsx:370-372, 392-396`
- **Root Cause:**
  1. On collapse (`Esc` / pill click) or tab switch, `StickyJournalView`'s unmount cleanup (`392-396`) cancels `saveTimerRef.current` without flushing `dirtyRef.current`, silently discarding the last ~600ms of typing.
  2. `TodoBarApp` does not render a `ToastStack` or inline error banner, and `StickyJournalView` catches save failures silently (`370-372`), giving zero feedback when task/sticky saves fail.
- **Fix:** Flush `saveStickyNote(latestContentRef.current)` when `dirtyRef.current` is true on unmount/collapse, and render a compact inline status/error line inside `TodoBarApp` when an RPC fails.

### `UX-042` [Medium] `ComposeModal` `overflow: hidden` clips Send Later, Snippets, Free Times, and Slash Picker popovers
- **Files:**
  - `windows/src/screens/compose/ComposeModal.tsx:694, 749, 1005, 1098`
- **Root Cause:** The modal card (`694`) applies `overflow: 'hidden'`, and the body editor sits inside an `overflowY: 'auto'` scroll area (`749`). On compact window heights (`<= 700px`), `SendLaterPopover`, `SnippetsMenuButton`, `FreeTimesMenuButton`, and `SlashSnippetPicker` render with `position: 'absolute'` inside these clipped ancestors and get cut off.
- **Fix:** Render `SendLaterPopover`, `SnippetsMenuButton` menu, `FreeTimesMenuButton` menu, and `SlashSnippetPicker` in fixed-position portals anchored via `getBoundingClientRect()`.

### `UX-043` [Medium] `TimeGridView` task drag-over always previews `"Task"` and drag/resize lack `onPointerCancel` cleanup
- **Files:**
  - `windows/src/screens/calendar/TimeGridView.tsx:1187-1194, 1242-1248, 1656-1660`
- **Root Cause:**
  1. `handleDragOver` (`1192`) calls `e.dataTransfer.getData('text/plain')`, which Chromium/HTML5 DnD spec restricts to `""` during `dragover` (readable only on `drop`). Consequently, the task-drop ghost ALWAYS displays generic `"Task"` with default duration instead of the dragged task's actual title and `estimatedMinutes`.
  2. Empty-slot drag-sketch (`1242-1248`) and event bottom-edge resize (`1656-1660`) omit `onPointerCancel` handlers — if focus switches or pointer capture is cancelled mid-drag, the ghost/resize state stays frozen on the grid.
- **Fix:** Store the active dragged `TaskDragPayload` in shared state/context on `dragstart` in `CalendarSidebar` (cleared on `dragend`), and wire `onPointerCancel` on both drag-sketch and event-resize handlers to reset state cleanly.

### `UX-044` [Medium] `AppContext` `selectThread` lacks race-condition guard; `toggleStarred` misses snoozed/archived rows and rollback
- **Files:**
  - `windows/src/state/AppContext.tsx:1052-1085, 1285-1312`
- **Root Cause:** Rapidly pressing `J`/`K` or clicking threads fires overlapping `mail.thread` RPCs; an earlier slow response can resolve after a newer thread selection and overwrite `openThreadDetail` with the wrong email body. Separately, `toggleStarred` (`1285-1312`) only updates `mailRows` (leaving stars stale in `snoozedRows`/`archivedRows`) and doesn't revert `openThreadDetail` on RPC failure.
- **Fix:** Track a monotonically increasing `selectThreadSeqRef` and ignore stale responses where `seq !== selectThreadSeqRef.current`. Update and roll back `mailRows`, `snoozedRows`, `archivedRows`, and `openThreadDetail` atomically in `toggleStarred`.

### `UX-045` [Medium] `CommandBar` Unarchive action is unreachable dead code; Reply opens without selecting the thread
- **Files:**
  - `windows/src/screens/command/CommandBar.tsx:262-290`
- **Root Cause:** `activeRow` (`262-266`) searches only `mailRows` and `snoozedRows` (never `archivedRows`). Thus whenever `isArchivedRow` is `true`, `activeRow` is `null`, causing the `if (activeRow)` block (`274`) to be skipped and making `if (!isArchivedRow)` (`289`) always true — Unarchive can never appear! Also, CommandBar's `Reply` (`283-286`) calls `app.startReply(activeRow.id)` without first calling `app.selectThread(activeRow.id)`, so if the thread was only highlighted (`selectedMailKey`, not open), `ReplyPane` never appears on screen.
- **Fix:** Include `app.archivedRows.find(...)` in `activeRow`, add an `Unarchive` action when `isArchivedRow` is true, and call `await app.selectThread(activeRow.id)` before `app.startReply(activeRow.id)` in CommandBar Reply.

---

## 5. Theme & Style Hook Fidelity (All 20 Themes)

### `UX-046` [Critical] `HomeScreen` ruled cards are completely illegible (black text on dark background) on `deepColour` Light themes + Ruled surface
- **Files:**
  - `windows/src/screens/home/HomeScreen.tsx:265, 343-346, 387, 423, 437`
  - `windows/src/theme/contrast.ts:1024-1067`
- **Root Cause:** On any Light theme that uses `deepColour` on Home (e.g., `Bento`, `Paper`, `Matcha`, `Sakura`, `Nordic`, `Amber Glass`, `Mint`, `Sage`, `Slate`, `Rose`) when the user selects `Look & Craft › Surface: Crisp ruled` — OR on ANY Light theme with a custom Home picture and `Surface: Crisp ruled` — `HomeScreen` renders a dark `look.ground` (where `look.words` is white `#FFFFFF`). However, when `isRuled` is true (`337`), `HomeCardView` sets `cardBg = 'transparent'` (`346`), draws `title` in `ink.primary` (`#111111` black, `423`), `meta` in `ink.secondary` (dark gray, `437`), `borderBottom` in `ink.rule` (`387`), and `HomeCardPillView` in `ink.primary`/`ink.accentText` (`265`) — rendering **black text directly over dark navy/forest/photo backgrounds**!
- **Fix:** When `isRuled` is true on a dark `look.ground` (`look.mode === 'deepColour' || look.mode === 'picture'`), use `look.words`, `look.quiet`, and `look.hairline` for ruled card text, metadata, pill, and bottom rule instead of `ink.primary`/`ink.secondary`/`ink.rule` (or scope the ruled card with a dark-ground `InkScope`).

### `UX-047` [Critical] `TodayStrip` event blocks are completely illegible in `Neubrutal` Dark and transparent in `Riso`
- **Files:**
  - `windows/src/screens/mail/TodayStrip.tsx:346, 359, 478, 506`
  - `windows/src/theme/contrast.ts:505, 535`
  - `windows/src/theme/themesStyle.ts:542-554, 574`
- **Root Cause:**
  1. In **Neubrutal Dark**, `eventTint()` returns bright neon `loudFill` colors (`#FF7AC6`, `#B8F02E`, `#38D2F2`, `#FFA238`), which require dark `#111111` text (`ink.style.loud.words`). `TodayStrip.tsx:359` and `506` ignore `ink.style.loud.words` and render `ink.primary` (`#F5EFE3` cream white) directly over neon fills (contrast drops to ~1.2:1 on lime/cyan — completely unreadable!).
  2. In **Riso**, `eventFill(ink)` returns `0` (`contrast.ts:505`), so `eventTint()` returns transparent alpha `0`. Unlike `TimeGridView`, `TodayStrip` never calls `resolveEventFaceStyle()` / `eventBlock()`, leaving Riso event blocks transparent instead of duotone printed blocks.
- **Fix:** Replace `TodayStrip`'s ad-hoc `eventTint` styling with the shared `resolveEventFaceStyle()` helper from `windows/src/screens/calendar/calendarHelpers.ts:580-686`, which handles Classic, Noir/Ruled, Riso `eventBlock`, and Neubrutal `loudFill` + `loud.words` accurately.

### `UX-048` [High] `InboxPane` and `ProjectsColumn` bypass `computeRowSurface`, breaking Noir, Riso, Neubrutal, Editorial, Terminal & Amber CRT selection + FloodPane menus
- **Files:**
  - `windows/src/screens/mail/InboxPane.tsx:1045, 1289-1337`
  - `windows/src/screens/tasks/ProjectsColumn.tsx:180-185, 602-615, 718-780`
  - `windows/src/screens/shell/shellChrome.tsx:289-384`
- **Root Cause:**
  1. Both `InboxPane` (`1289-1337`) and `ProjectsColumn` (`180-185, 602-615`) hardcode `backgroundColor = rgbaToCss(ink.paper)` for the open/selected row instead of using `computeRowSurface(ink, ...)` (`shellChrome.tsx:289-384`):
     - In **Noir**, `ground === paper`, so the open row blends invisibly into the background instead of inverting (`ink.primary` fill + `ink.paper` text).
     - In **Riso** (inside `<FloodPane>`), open rows miss the signature orange `openBlock` fill and knocked-out text.
     - In **Neubrutal**, open rows miss the lime/magenta `loud.openRow` fill, thick outline, and 4px hard shadow.
     - In **Editorial / Blueprint**, open rows miss the 3px accent `bar` indicator.
     - In **Terminal / Amber CRT**, open rows fail to invert.
  2. Both `InboxPane`'s right-click `ContextMenu` (`1045`) and `ProjectsColumn`'s options menu (`718-780`) render inside `<FloodPane>`, so in **Riso** floating menus inherit dark blue flood ink (`flood.deep` background) instead of crisp paper `ink.raised`.
- **Fix:** Style active rows in `InboxPane` and `ProjectsColumn` with `computeRowSurface(ink, ...)` (and wrap inverted/`openBlock` rows in `<InkScope>` so inner icons/text flip cleanly), and render context menus outside `<FloodPane>` (e.g., via portal on root `ink`).

### `UX-049` [High] `MailIcon` `checkmark.circle.fill` and `Tick` draw invisible/low-contrast checkmarks on `Noir` Dark and `Neubrutal` Light
- **Files:**
  - `windows/src/components/ui/Icons.tsx:151-157`
  - `windows/src/components/ui/Cards.tsx:209, 219`
  - `windows/src/theme/themesStyle.ts:53-60`
- **Root Cause:**
  1. `Icons.tsx:155` draws the checkmark inside `checkmark.circle.fill` using `stroke="var(--ink-on-accent, #FFFFFF)"`. When `checkmark.circle.fill` is rendered with `doneMark(ink)` on **Noir Dark** (`ink.primary = #FFFFFF` AND `--ink-on-accent = #FFFFFF`), it paints a **white checkmark on a white circle (1.0:1, invisible)**! On **Neubrutal Light** (`ink.green = #1C7036` and `--ink-on-accent = #000000`), it paints a black checkmark on dark green (~2.1:1).
  2. `Tick` (`Cards.tsx:209, 219`) fills with `tickDone(ink)` (`ink.green` = `#8CC09A` sage on Noir Dark) and draws the checkmark in `ink.onAccent` (`#FFFFFF`), yielding only **2.08:1** contrast (failing WCAG 3:1).
- **Fix:** Compute the checkmark stroke/icon colour against the actual circle fill colour (choosing `WHITE` vs `BLACK` by WCAG `ratio(WHITE, fill) >= ratio(BLACK, fill)`, or using `ink.paper` when filled with `ink.primary`) rather than `ink.onAccent`.

### `UX-050` [High] `HomeScreen` inline `filter: blur(...)` destroys `Noir` greyscale & `Riso` duotone picture filters
- **Files:**
  - `windows/src/screens/home/HomeScreen.tsx:1357-1363`
  - `windows/src/theme/global.css:365-371`
- **Root Cause:** `HomeScreen.tsx:1357` applies `className="woozy-picture-treated"` (which sets `filter: grayscale(1) contrast(1.35)` for Noir and `filter: url(#woozy-duotone-filter)` for Riso in `global.css:365-371`), then immediately overwrites `filter` inline on line `1363` with `style={{ filter: \`blur(\${HOME_PICTURE.blur}px)\` }}`. CSS inline `style.filter` completely overrides the class rule, breaking Noir monochrome and Riso duotone backdrop treatment.
- **Fix:** Compose the filter chain cleanly (e.g., apply `blur(...)` on an inner wrapper and `.woozy-picture-treated` on an outer wrapper, or concatenate CSS custom properties `filter: blur(...) var(--style-picture-filter, )`).

### `UX-051` [High] `.woozy-crt-scanlines` and `.woozy-crt-glow` are dead CSS rules — `Terminal` and `Amber CRT` never render CRT effects
- **Files:**
  - `windows/src/theme/global.css:374-400`
  - `windows/src/App.tsx:563`
  - `windows/src/screens/todobar/TodoBarApp.tsx:1586`
- **Root Cause:** `themes.ts:850` sets `data-style-crt="true"` on `<html>` for `terminal` and `amber-crt`, and `global.css:374-400` defines `[data-style-crt="true"] .woozy-crt-scanlines` and `.woozy-crt-glow`. However, zero components anywhere in `windows/src/` attach either class name, so CRT scanlines and phosphor glow never appear on any screen.
- **Fix:** Attach `woozy-crt-scanlines` to `App.tsx`'s root shell (`woozy-window-ground`) and `TodoBarApp`'s container, and attach `woozy-crt-glow` to display headings / status numerals.

### `UX-052` [Medium] `TodoBarApp` clips `Neubrutal` 6px hard shadow and lacks `.woozy-sheet` frosted glass
- **Files:**
  - `windows/src/screens/todobar/TodoBarApp.tsx:1442, 1479-1481, 1586, 1602-1607`
- **Root Cause:** The transparent frameless To-Do Bar window uses `padding: 3px`–`4px` inside an `overflow: hidden` root, clipping the 6px offset `hardShadow` on `Neubrutal`. Additionally, the expanded drawer (`1586`) uses opaque `backgroundColor: rgbaToCss(ink.paper)` instead of `.woozy-sheet`, so glass themes (`Bento`, `Matcha`, `Sakura`, `Synthwave`, `Amber Glass`) render flat opaque drawers without frosted glass blur.
- **Fix:** Reserve at least `8px` bottom/right outer padding in the To-Do Bar window when `ink.style.hardShadow` is active (matching `todoBarWindow.ts` dimensions), and apply `.woozy-sheet` to the expanded drawer surface.

### `UX-053` [Medium] `CommandBar` selected-row icons keep `ink.secondary` on inverted selection themes (`Noir`, `Terminal`, `Amber CRT`, `Riso`)
- **Files:**
  - `windows/src/screens/command/CommandBar.tsx:271, 1086-1102`
- **Root Cause:** `CommandBar.tsx:271` bakes `const iconColor = rgbaToCss(ink.secondary)` into every `CommandPaletteItem`'s JSX icon inside `useMemo`. When a row is active on inverted themes (`Noir`, `Terminal`, `Amber CRT`, `Riso`), `surface.foregroundOverride` flips the row text to `ink.paper` (e.g., black on white or green-black on phosphor green), while the icon stays `ink.secondary`, becoming faint or clashing against the inverted block.
- **Fix:** Pass `color="currentColor"` to palette item icons (or render icons via a callback `(color: string) => ReactNode`) and set `color: rgbaToCss(surface.foregroundOverride ?? ink.secondary)` on the icon wrapper.

### `UX-054` [Medium] `ProjectTreeView`, `TimeGridView` ghost, and `HomeScreen` toast theme/order drift
- **Files:**
  - `windows/src/screens/tasks/ProjectTreeView.tsx:1472-1523, 1757, 2265`
  - `windows/src/screens/calendar/TimeGridView.tsx:964-986, 1696-1704`
  - `windows/src/screens/home/HomeScreen.tsx:980`
  - `windows/src/App.tsx:523-525`
- **Root Cause:**
  1. `ProjectTreeView`'s `SingleStepFlowCard` (`1472-1523`) ignores `ink.style.selection === 'inverted'` and `ink.style.cards === 'ruled'`, and both `SingleStepFlowCard` (`1757`) and `StageStepRow` (`2265`) hardcode `borderRadius: '9999px'` on trailing `+` port buttons even when `ink.style.squareShapes` is true (`Noir`, `Editorial`, `Neubrutal`, `Terminal`, `Amber CRT`, `Blueprint`, `Swiss`).
  2. `TimeGridView`'s `GhostEventBlock` (`1696-1704`) and `FormAllDayGhostChip` (`964-986`) handle `isLoud` (Neubrutal) and Classic, but ignore `Riso` (`eventBlock`) and `Noir` monochrome (`calendarMark` / `eventFill`), rendering raw blue tints over Noir monochrome grids.
  3. `HomeScreen.tsx:980` passes `app.visibleToasts` directly to `<ToastStack />`, whereas `App.tsx:523-525` passes `app.visibleToasts.slice().reverse()` — causing `ToastStack.tsx:234` (`.slice(-2).reverse()`) to display toasts in opposite chronological order on Home vs Mail/Calendar/Tasks.
- **Fix:** Respect `ink.style.squareShapes` on port `+` buttons and `selection`/`cards` tokens on `SingleStepFlowCard`; reuse `resolveEventFaceStyle` (or `eventBlock`/`calendarMark`) for `GhostEventBlock` and `FormAllDayGhostChip`; standardize toast ordering between `HomeScreen` and `App.tsx`.
