# Woozy Mail & Woozy To-Do Bar — Windows UI, UX & Desktop Integration Blueprint

> **Phase 1 Audit Deliverable (`feat/windows-port`)**
> **Scope:** Complete screen-by-screen UI specification, interaction/empty-state catalog, macOS → Windows keyboard shortcut matrix, Windows desktop integration contracts, and zero-overlap `windows/` module layout for Phase 2–5 execution.
> **Source Baseline:** Audited against `docs/SPEC.md`, `docs/PROJECTS-SPEC.md`, `docs/TODO-PANEL.md`, `docs/TASKS-FILE.md`, `CONTRACT.md`, `SECURITY.md`, `Sources/WoozyMail/*`, `Sources/WoozyMailCore/*`, `Sources/WoozyTodo/*`, and `Sources/WoozyTodoCore/*`.

---

## 1. Core Safety Invariants & Main Window Shell

### 1.1 Non-Negotiable Contract & Security Invariants
Every Windows UI view, keyboard command, toast action, drag-drop target, and IPC bridge **must** uphold `CONTRACT.md` and `SECURITY.md`:

1. **Explicit User Action Only (`CONTRACT.md:3–14`):** Nothing ever sends, archives, deletes, completes a task, or creates a task automatically on load, sync, timer, or toast dismissal. The sole deferred send mechanism is an explicit user-clicked **Scheduled Send** (`ScheduledViews.swift:5–7`, `AppModel+Scheduled.swift:5–7`).
2. **Never Delete Mail (`CONTRACT.md:10`):** Mail actions expose **Archive** (move out of inbox / remove `INBOX` label) and **Move to inbox** only. No delete mail button, shortcut, or context menu item may exist anywhere.
3. **Zero-Tool AI & Untrusted Email Data (`CONTRACT.md:16–20`, `SECURITY.md:13–21`):** Email bodies, subjects, headers, and sender names are untrusted data. All AI calls (briefs, reply drafts, project planning, tree sorting) have zero tool access and render as editable/reviewable proposals requiring explicit user click (`Send`, `Add`, `Apply`, `Create`).
4. **No Shell Strings (`SECURITY.md:4–6`):** External tools (`gog.exe`, `claude.exe`, `woozyctl.exe`) are spawned strictly via argument arrays (`CreateProcessW` / Rust `std::process::Command::args`), never `cmd.exe /C` or PowerShell string interpolation.
5. **No Plaintext Secrets (`SECURITY.md:27–33`):** No passwords, OAuth tokens, or app passwords in JSON caches, localStorage, logs, or UI error strings; credentials live in Windows Credential Manager (DPAPI / `CredWriteW`).
6. **Strict TLS (`SECURITY.md:36–39`):** TLS 1.2+ validated against the Windows system root store only. Never expose an "Accept invalid certificate anyway" button in IMAP/SMTP setup or WebView2.
7. **macOS Compatibility:** Any shared Swift edits in `Sources/` use `#if os(Windows)` / `#if canImport(AppKit)` guards and keep line 1 as a one-line file summary comment.

### 1.2 Main Window Geometry, Breakpoints & Lifecycle
Derived from `WoozyMailApp.swift:164–166, 348–389`, `RootView.swift:9–100`, `PaneResize.swift:1–201`, and `AppState.swift:1–107`:

| Property | macOS Reference | Windows Target Specification |
| --- | --- | --- |
| Default / Min Window Size | `1320 × 860`, min `460 × 480` (`RootView.swift:12`, `WoozyMailApp.swift:164`) | `1320 × 860` logical DIPs, min `460 × 480` DIPs, DPI-aware (`PerMonitorV2`). Persist window rect + maximized state (`window-state.json`, equivalent to `"WoozyMailMain"` autosave). |
| Titlebar Chrome | `.hiddenTitleBar`, `TitleBarZoom.height = 32` (`TitleBarZoom.swift:6`) | Frameless window with `32px` logical custom titlebar drag region, Windows 11 caption controls (`138px` right inset), Snap Layouts (`HTMAXBUTTON`), double-click maximize/restore. |
| Close Button Behavior | `applicationShouldTerminateAfterLastWindowClosed -> false` (`WoozyMailApp.swift:350`) | Closing main window **hides to System Tray** so Undo-send holds (default 8s), archive undo grace, scheduled sends, and background polling keep running. Explicit **Exit Woozy Mail** in tray menu (or `Alt+F4` when tray disabled) runs the **10s quit-flush** (`AppDelegate.flushCap = 10s`): flush held sends → pending archives → calendar writes/deletes → task SQLite export → drafts/snippets/calendarSets/handledStore. |
| Power / Lifecycle Hooks | `willSleepNotification`, `didWakeNotification`, `didBecomeActiveNotification` (`WoozyMailApp.swift:142–162`) | Handle `WM_POWERBROADCAST`: on `PBT_APMSUSPEND`, flush Undo-send holds + debounced task export; on `PBT_APMRESUMEAUTOMATIC`/`PBT_APMRESUMESUSPEND`, tick calendar clock, reschedule upcoming alerts, refresh calendar if stale `>300s`, and run `checkScheduled()`. On `WM_ACTIVATE` (`WA_ACTIVE`), reload Windows desktop wallpaper if changed and refresh stale tasks/calendar. |
| Sheet & Ground Layout | Window ground (`ink.ground`) + floating rounded white sheet (`ink.paper`, `sheetGap = 8pt`, `sheetRadius = ink.radius.sheet`) (`RootView.swift:26–30`) | Exact visual parity: `8px` top/right/bottom gap around active content sheets; `ToastOverlayView` pinned bottom-center inside the active sheet (`RootView.swift:70–81`). |

### 1.3 Responsive Breakpoints (`RootView.swift:18–25, 36–100`)
Let `W` = window client width in logical DIPs, `rail = 68px` (`NavRail.width`, `NavRail.swift:6`), `room = W - rail`:

1. **Compact (`W < 760`):**
   - `NavRail` hides. Top bar renders `ModeSwitch` segmented capsule (`Home`/`Mail`/`Calendar` + `TasksButton` + `UpdateOffer`) anchored left (no macOS `82pt` traffic-light gap; use `12px` left padding) while keeping `138px` right margin clear for Windows Min/Max/Close buttons.
   - Single pane at a time: Mail shows `ListColumn` OR `ReadingPane` (with back chevron `‹`); Calendar shows `WeekSheet` only (narrow 3-day week); Tasks shows `TasksSheet` only with project dropdown in toolbar.
   - `advanceAfterArchive = false` (`RootView.swift:66`); `calendar.setNarrow(true)`.
2. **Standard Two-Pane (`760 <= W < 1168`, i.e., `room < 1100`):**
   - `NavRail` (`68px`) on ground + left column on ground + primary sheet on right.
   - Mail: `ListColumn` (`mailList`) + `ReadingPane`.
   - Calendar: `CalendarColumn` (`calendarColumn`) + `WeekSheet`/`MonthSheet`.
   - Tasks: `ProjectsColumn` (`projects`) + `TasksSheet`.
3. **Wide One-Screen (`W >= 1168`, i.e., `room >= 1100`, `RootView.bothWidth = 1100`):**
   - Mail (when `preferences.todayBesideMail == true`): `ListColumn` (`mailListWide`) + `ReadingPane` (sheet) + `TodayStrip` (`todayStrip` sheet, separated by `8px` gap).
   - Calendar: `CalendarColumn` (`calendarColumn`) + optional `ReadingPane` (`besideWidth = 448px`) when `emailBesideShown` + `WeekSheet`/`MonthSheet`. When `emailBesideShown`, `calendar.setNarrow(true)` switches Week view to 3 days.

### 1.4 Resizable Pane Boundaries (`PaneResize.swift:1–201`)
All 5 boundaries persist in user preferences (`pane.widths` JSON map). Handle specs: `16px` hit width, `3 × 40px` pill on hover (`120ms`), `2px × full height` accent bar while dragging, double-click resets to default, keyboard arrow step `24px`, cursor `ew-resize`.

| Boundary | Default Formula (`w` = `room`) | Floor | Cap | Min Rest | Direction |
| --- | --- | --- | --- | --- | --- |
| `mailList` | `clamp(w * 0.34, 340, 440)` | `340` | `0.60 * w` | `380` | `+1` |
| `mailListWide` | `clamp(w * 0.30, 330, 420)` | `330` | `0.60 * w` | `380` | `+1` |
| `todayStrip` | `212` (`252` when event suggestion open) | `180` | `0.50 * w` | `380` | `-1` (drag left widens) |
| `calendarColumn` | `300` (if `emailBeside`) else `clamp(w * 0.27, 300, 360)` | `300` | `520` | `360` / `400` | `+1` |
| `projects` | `clamp(w * 0.26, 290, 360)` | `290` | `0.50 * w` | `400` | `+1` |

---

## 2. Complete Screen-by-Screen UI & UX Blueprint

### 2.1 Navigation Rail (`NavRail.swift:1–162`)
- **Geometry:** `68px` wide vertical strip on window ground; cells `60 × 50px`.
- **Top Stack:**
  - **Home** (`Ctrl+0`, shown when `showsHome` enabled in Settings → General).
  - **Mail** (`Ctrl+1`): shows unread "Needs you" pill badge (capped at `99+`) ONLY when not currently in Mail mode (`NavRail.swift:56–65`).
  - **Calendar** (`Ctrl+2`, when `calendarIsOn`): dynamic icon displaying today's day-of-month number; small accent dot when an unsaved event form is kept, red dot if a calendar write failed.
  - **Tasks** (`Ctrl+3`, when `tasksIsOn`).
  - **Pinned Active Projects (`RailProject`):** up to `projectLimit = 6` active projects with project icon + tint color (`NavRail.swift:13, 98–138`), click jumps directly to that project's screen in Tasks.
- **Bottom Stack:**
  - **Update offer** (accent down-arrow circle, visible only when update available).
  - **Command Bar / Search** (`Ctrl+K`).
  - **Settings** (`Ctrl+,`).

### 2.2 Home Dashboard (`HomeView.swift:1–534`, `HomeContent.swift:1–203`, `AppModel+Home.swift:1–279`)
- **Backdrop (`HomeBackdrop`):** Single full-bleed rounded panel layered over: (a) custom user-picked Home picture, else (b) Windows desktop wallpaper when `usesWallpaper` is on, else (c) active theme gradient. Over picture/wallpaper, apply blur + multiply darken + translucent veil + optional paper grain/halftone matching `Look`.
- **Wide Layout (`>= 900px`):** 3 columns (`22%` / `50%` / `28%`) divided by `0.5px` hairlines. **Narrow Layout:** vertical scroll stack.
- **Column 1 — Today Summary:**
  - Eyebrow `"Today"`, large Month + Day display, Weekday + Year line.
  - Synthesized status sentence from `HomeContent.make`: e.g. `"3 people need you. 2 events left today. 4 steps can start."` or `"Nothing needs you."`.
  - **Next Event Block:** `"On now, ends 2:30 pm"` / `"Next · 3:00 pm"` with clickable event title (jumps to Calendar event), or empty state `"Today · Clear · Nothing more on."`.
- **Column 2 — Needs You:**
  - Up to **6 `HomeCard`s** (`homeNeed`, unreplied needs-you threads): left account color bar, AI `ask` (or subject fallback), sender + timestamp + account meta, trailing status pill (`Late` red, `Due today` amber, `Due Thu`, or `Reply drafted` muted). Keyboard cursor (`J`/`K`/`↑`/`↓`) highlights card; `Return` opens thread in Mail.
  - Overflow button `"N more"` switches to Mail with `All` filter (`AppModel+Home.swift:122–125`).
  - **Empty State:** `"Nobody is waiting on you."` followed by up to 3 `"Just for reading"` rows (`allGroups.fyi`) so the column remains useful.
- **Column 3 — Today's Schedule & Work:**
  - **Calendar today** (cap 5 rows; click opens event in Calendar; empty: `"Nothing on today."`).
  - **Projects** (cap 5 active projects showing current `doing` step or top `canStart` step; click opens project in Tasks; empty: `"Nothing can start."`).
  - **To do today** (cap 3 loose tasks due today, shown only when vertical space permits — mirror SwiftUI `ViewThatFits` with container height measurement).

### 2.3 Mail List Column (`InboxView.swift:1–1058`, `FollowUps.swift:1–243`, `ScheduledViews.swift:1–337`)
- **Header (`InboxView.swift:44–160`):**
  - Responsive date title (`"Thu 11 Dec"` → shortened when narrow), Search toggle (`/`), New email button (`Ctrl+N`), Refresh button (`Ctrl+R`, tooltip displays last-checked time and routine check status).
  - **Compact/Two-Pane Coming Event Strip (`ListComingHeader`):** Shows next upcoming event + `Join` button when within join window. Automatically hidden when `TodayStrip` is visible on wide screens.
  - **Filter Line (`FilterLine`):** `All`, `Unread`, `Important`, `Starred`, `Snoozed`, `Scheduled`, `Sent`, `Archived`. Overflow items fold cleanly into a `More` dropdown based on available width. When 2+ mail accounts exist, appends an **Account filter menu** (`All accounts` + each account with color dot).
  - **Collapsible Search Bar:** Text field showing operator hint `"from: has:attachment after:2026/10/01 work too"` while focused (`InboxView.swift:312`). Live local filter; after `500ms` debounce with `>= 3` characters, offers/runs remote **All Mail** search.
  - **Banners:** Inline status/trouble `Banner`s for offline state, auth failure (with action to open Mail Accounts), or sync errors.
- **Grouped Thread List (`InboxView.swift:390–760`):**
  - **When Searching:** `AllMailResults` section with remote results + `"Search all mail"` prompt.
  - **In `All` Inbox View:**
    1. `No reply yet` (`FollowUps.swift`): sent/replied threads with active follow-up reminder; inline `Nudge` (opens reply draft) and `Done waiting` buttons.
    2. `Needs you`: high-priority threads awaiting action; displays AI `ask` summary, deadline chip, unread dot, account color tick, attachment clip, draft/predraft badge.
    3. `New` / `Not sorted yet`: threads pending brief generation.
    4. `Just for reading`: FYI threads.
    5. Folded `Receipts and newsletters` (`BulkToggle`): collapsible group with `"Archive all"` button (explicit click + Undo toast).
  - **In `Scheduled` Filter (`ScheduledViews.swift:172–337`):** `ScheduledList` rows with send timestamp, recipient, subject, `Edit`, `Cancel` (with Undo), `Try again` / `Send anyway` (for failed items), plus honest local-wait disclaimer (`"Sent while Woozy Mail is running"`).
  - **In `Snoozed` Filter:** Rows show wake date/time and inline `Wake now` button.
  - **In `Archived` Filter:** Footer button `"Open All Mail in Gmail"` (or Outlook web).
- **Row Hover & Right-Click Context Menu (`InboxView.swift:765–1020`):**
  - Hover overlay buttons: `Mark handled` (`H`, shown under Needs you), `Star` (`S`), `Archive` (`E`) or `Move to inbox`.
  - Context menu: `Open`, `Reply`, `Forward`, `Add task`, `Archive` / `Move to inbox`, `Star` / `Remove star`, `Mark as read` / `Mark as unread`, `Mark handled` / `Mark as not handled`, `Nudge` / `Done waiting` OR `Remind me` submenu (`In 1 day`, `In 3 days`, `In 1 week`, `Pick a time…`), `Wake now` OR `Snooze` submenu (`Later today`, `Tomorrow`, `This weekend`, `Next week`, `Pick a time…`), `Open in Gmail` / `Open in Outlook`, `Always show from <sender>` / `Always fold from <sender>`, `Copy address`.
- **Empty States & Footer (`ListFooterView`):**
  - Empty inbox / filter: clean centered copy per filter (`"Inbox zero."`, `"No unread mail."`, `"Nothing snoozed."`, `"Nothing scheduled."`, `"No matches for …"` with `"Search all mail"` button).
  - Footer appears **only** for demo/sample data indicator, active background status, count of older un-fetched mail, or stale-check warning (amber).

### 2.4 Reading Pane & Inline Reply/Task Panes (`EmailView.swift:1–872`, `Panes.swift:1–472`, `WebBody.swift:1–376`)
- **Layout:** Centered reading column `maxWidth = 720px`, horizontal gutter `32px` (`20px` when sheet width `< 560px`).
- **Empty State (no thread open):**
  - First sync: `"Getting your mail"` + animated `ProgressDot`.
  - Connected & synced: `paneHeadline` (e.g., `"All caught up"` or `"N emails need you"`), primary button `"Next: <sender/subject>"` (`N`), plus `ConnectCard` prompt if zero accounts are configured.
- **Sticky Action Toolbar (`36px` height, glass `ToolGroup`):**
  - Dynamically collapses button labels to icons when narrow while keeping `"Reply"` word visible:
    - Compact mode leading `‹` Back button.
    - `Reply` / `Reply again` (`R`), `Archive` (`E`) or `Move to inbox`, `Snooze` (`B` → `SnoozeMenu` popover `290px` wide with preset times + custom picker), `Mark handled` (`H`), `Remind me` (`W` → `FollowUpMenu` popover `290px`), `Add task` (`T`; **`Alt`-click** opens inline `TaskStrip` form to edit before saving, matching macOS `Option`-click), `Add to calendar`, `More` menu (`Forward` `F`, `Mark as unread` `U`, `Mark as not handled`, `Print…` `Ctrl+P`, `Save as PDF…`, `Open in Gmail/Outlook`), Close (`Esc`).
- **Thread Header & Action Cards:**
  - Subject + Star toggle (`S`), sender name/email, timestamp, account badge.
  - **`UnsubscribeLine` (`Unsubscribe.swift:1–241`):** Parsed strictly from RFC 2369/8058 `List-Unsubscribe` / `List-Unsubscribe-Post` headers (never body links). One-click POST asks explicit confirmation first, never follows HTTP redirects, enforces public host check (`https://` only, no localhost/private IPs).
  - **`InviteBlock` (`InviteViews.swift:1–196`):** ICS/calendar invite banner with `Accept` / `Maybe` / `Decline` chips (or read-only summary + `Add to calendar`).
  - **`briefBlock` (`InfoCard`):** AI brief showing `want`, quoted deadline, detected event / calendar clash indicator, and `"Read the page"` scroll anchor.
  - **`WaitingReplyCard` (`WaitingReply.swift:1–200`):** Displays AI predraft or parked kept draft with `"Not sent"` badge and explicit `Send` / `Edit` / `Discard` actions.
  - **`ScheduledReplyLine`:** Displays pending scheduled reply on this thread with `Edit` / `Cancel`.
  - **`DonePrompt`:** After replying, asks `"You replied. Is <task> done?"` → `Mark done` / `Not yet` / `Next` (never auto-completes).
  - **`WoozyRow`:** Linked task card showing live status from shared SQLite/tasks store.
- **Inline `TaskStrip` (`pane == .task`, `Panes.swift:120–260`):**
  - Title field, optional due date, optional project picker, `Add task` (`Return`) / `Cancel` (`Esc`).
- **Inline `DraftPane` (`pane == .draft`, `Panes.swift:262–472`):**
  - Reply / Reply All toggle, `DraftSentence` + clickable direction chips (e.g. `"Confirm"`, `"Decline"`, `"Ask for details"`), `WritingBox` textarea, `AdjustLine` quick-rewrite buttons (`Shorter`, `Warmer`, `More formal`, plus custom instruction field).
  - **`FileList`:** Attached files with drag-and-drop dropzone; warns at `20 MB` total, refuses additions over `25 MB` (`Compose.swift:27–28`).
  - **`MissingAttachmentLine`:** Fires when body mentions `"attached"`/`"attachment"` with 0 files; requires explicit `"Send anyway"` click or attach.
  - **`MaySentLine` / Newer-Message Guard (`AppModel+Scheduled.swift:155–161`):** Blocks send/schedule once if a newer incoming message arrived while drafting.
  - **`SendRow`:** `Send` (`Ctrl+Return`), `Send later` timer button (`Ctrl+Shift+Return` → `SendLaterMenu` `320px`), `Attach` paperclip, `FreeTimes` menu (`FreeTimes.swift:1–270`), `Snippets` menu (plus live `;shortcut` expansion in editor), `Discard`.
- **Message Thread & Sandboxed HTML (`WebBody.swift`, `Trackers.swift`, `LinkSafety.swift`, `LinkStatus.swift`, `SaveAllFiles.swift`, `PrintEmail.swift`):**
  - Oldest-first ordering; threads with `>= 3` messages collapse all except the last 2 behind `"Show all N messages"` + clickable one-line folded headers. Auto-scrolls to newest message if `< 160px` is visible.
  - **Sandboxed HTML (`WebBody` → WebView2):** JavaScript completely disabled, ephemeral/in-memory profile (zero cookies/storage), remote images blocked by default, tracking pixels stripped via `Trackers.strip` (`Trackers.swift:1–186`).
  - **Privacy Bar:** `"Pictures are off"` + `Show pictures` button + `"Blocked N trackers"` pill + `"Show as plain text"` toggle + quoted-text ellipsis toggle.
  - **Link Hover & Phishing Guard (`LinkStatus.swift`, `LinkSafety.swift`):** Bottom-left floating `LinkStatusLine` shows raw URL on hover. Clicking a suspicious link (display-text/href host mismatch, punycode `xn--`, raw IP host, or non-http/https/mailto scheme) opens `LinkWarningCard` modal (`Esc` cancels, explicit `"Open anyway"` proceeds).
  - **Attachments (`AttachmentChip` & `SaveAllFiles`):** Per-file chip (preview/open + reveal), `"Save all"` button when `>= 2` attachments, drag-out supported once downloaded. See Section 4.4 for NTFS safety + Mark-of-the-Web.
  - **Print & PDF (`PrintEmail.swift`):** Renders sanitized print HTML via WebView2 `PrintToPdfAsync` (for `Save as PDF…`) or native Windows print dialog (`Ctrl+P`).

### 2.5 Compose & Forward Pane (`Compose.swift:1–778`, `ScheduledViews.swift:1–171`, `FreeTimes.swift`, `WritingToolViews.swift`)
- Renders in the `720px` Reading Pane sheet column; blocks mail single-key shortcuts while open.
- **Fields:** `From` account picker (shown when 2+ accounts), `To`, collapsible `Cc`/`Bcc` with 5-item contact autocomplete (`Return` picks first match, `"New address"` hint for unknown emails), `Subject`.
- **AI Assist (`DraftSentence`):** Optional `"Email <recipient>, saying ___"` line producing an editable draft body (never auto-sent).
- **Body (`WritingBox`, `minHeight: 220px`):** Supports `;shortcut` snippet expansion, `FreeTimes` availability insertion (`Next 3 workdays`, `Today & tomorrow`, `This week`, `Next week`), drag-and-drop local files, forwarded attachments (lazy-fetched on send/schedule).
- **Send Controls:**
  - `Send` (`Ctrl+Return`): starts **Undo-send hold** (default `8s`, configurable in Settings → Mail) with `CountdownRing` toast (`"Sending to …"` + `Undo` `Ctrl+Z`).
  - `Send later` (`Ctrl+Shift+Return`): opens `SendLaterMenu` (`320px`) with presets computed from `preferences.snoozeMorningHour` + custom date/time picker; rejects past timestamps (`scheduled.problem = .past`).
  - `Discard draft` button (keeps parked draft automatically if closed via `Esc` without discarding).

### 2.6 Today Strip (`TodayStrip.swift:1–264`, `CatchUp.swift:1–103`, `TasksList.swift:1–163`)
- Rightmost sheet in wide Mail mode (`212px` default, `252px` when event suggestion active; toggleable in Settings → Mail `"Show Today beside mail"`).
- **Header:** Day label + expand button (`Ctrl+2` to open full Calendar).
- **All-Day & Suggestions:** All-day event chips + `SlotButton` quick-add.
- **Mini 24-Hour Time Grid:** `44px/hr`, `44px` time gutter, live red current-time line, clickable events (jump to Calendar), and `SuggestedBlock` from open email (`Click` adds or **`Alt`-click / right-click** `"Change first"` opens prefilled `EventFormCard`).
- **Pinned Tasks Footer (`maxHeight: 300px`):**
  - `CatchUpLine` / expandable `CatchUpCard` (`CatchUp.swift`) for overdue tasks (explicit Reschedule / Done clicks only).
  - Today's `TasksList` with explicit checkbox completion (Undo toast) and inline `"Add a task"` row.

### 2.7 Calendar Screen (`CalendarView.swift:1–2317`, `MonthSheet.swift:1–191`, `CalendarQuickViews.swift`, `SecondTimeZone.swift`, `TasksPlanningViews.swift`)
- **Left `CalendarColumn` (ground, hidden in compact):**
  - Month header + prev/next/refresh buttons.
  - 6-week `MiniMonth` grid with today highlight, selected day ring, and event density dots.
  - Toggleable `CalendarWord` list (colored visibility dots per calendar).
  - `CalendarSetsBar` (saved focus sets + `"Show all"` + `"Copy free times"`).
  - `TasksList` (tasks are draggable directly onto the time grid via drop target to time-block them).
  - `Needs you` mini-list (up to 4 rows; clicking opens the email in the `448px` beside-week `ReadingPane` on wide screens).
  - `In your mail` detected event suggestions.
- **Main `WeekSheet` / `MonthSheet`:**
  - **Toolbar:** Period title, `QuickAddField` (`248px` natural-language event input, e.g. `"Lunch with Priya Thu 12:30"`), `Today` (`T`), Prev/Next (`K`/`J` or `Ctrl+[`/`Ctrl+]`), `SpanPicker` (`Day` `D`, `Week` / `3 days` `W`, `Month` `M`), `New event` (`N`).
  - **Time Grid (`50px/hr`):** Primary time gutter (`54px`) + optional `SecondTimeZone` gutter (`46px`, `SecondTimeZone.swift:1–126`), all-day spanning `EventChip` strip + `AllDayAdd`, live red now line.
  - **Overlap Layout (`Lanes`):** Side-by-side columns when lane width `>= 56px`, else `16px` horizontal cascade when start times are `>= 30 min` apart.
  - **Direct Manipulation:** Click or drag empty grid space to sketch a new event; drag event body to reschedule; drag bottom `6px` resize edge to change duration; drop task from sidebar onto slot to schedule; right-click event for `Duplicate` (`Ctrl+D`) / `Delete` (`Del`, with Undo).
- **Floating Event Popovers (`344px` wide, `PopoverPlacement.swift:1–171`):**
  - Smart placement algorithm: tries `trailing → leading → below → above` within sheet bounds with `AdaptiveCardBody` height clamping.
  - **`EventCard` (read-only):** For view-only calendars or events with guests; displays `EventAnswerRow` (`Yes`/`Maybe`/`No`), `Join` button (for valid `https` meeting URLs), clickable notes links, calendar badge.
  - **`EventFormCard` (editable):** Title field, Day popover (Today/Tomorrow/+1 week + calendar picker), typed Start/End fields + 15-min quick-time dropdown, duration preset segmented control (`30m`/`45m`/`1h`/`2h`), calendar picker, addable detail chips (`Place`, `Notes`, `Repeat`, `Alert`), toggles (`All day`, `Meet link`, `Show as free`), dirty-form shake catcher on outside click, and `SeriesAnswers` scope prompt (`This event` / `This and following` / `All events`) when editing/deleting repeating events.
  - **Empty States:** Clear grid with subtle `"Click or drag to add an event"` affordance; if Calendar disconnected, `"Connect a calendar in Mail Accounts"` prompt.

### 2.8 Tasks & Projects Screen (`TasksScreen.swift`, `ProjectsColumn.swift`, `ProjectTreeView.swift:1–1478`, `ProjectBoardView.swift`, `ProjectTableView.swift`, `ProjectStepCard.swift`, `StepDateCard.swift`, `ProjectSheet.swift`)
- **Left `ProjectsColumn` (ground, hidden in compact):**
  - Status tabs: `Active`, `On hold`, `Done`.
  - Project rows: `ProjectIcon` + accent tint, name, `"where it's at"` summary line (doing now / can start count). Acts as a drop target to move loose tasks or steps into a project. Hover/right-click menu: `Rename`, `Icon & colour`, `Status`, `Not a project`.
  - `+ New project` button (opens `ProjectSheet`).
  - `Not in a project` loose tasks section (cap 8 + `Show more`; hover button `Make it a project`; drop target to remove a step from its project).
  - **Empty States:** `"No active projects"` / `"No loose tasks"`.
- **`TasksSheet` Toolbar:**
  - Selected project title (dropdown switcher in compact mode), view mode `Segmented` (`Tree` / `Table` / `Board`), inline `Add step` (`StepAddLine`).
- **Tree View (`ProjectTreeView.swift`):**
  - **Sub-header:** `"Goal: <goal> · X of Y done · Z can start"`, `FlowAxis` toggle (Horizontal left-to-right / Vertical top-to-bottom), `Sort with AI` button opening non-destructive `previewCard` overlay (highlighting added accent wires vs faded removed wires with explicit `Apply` / `Cancel`).
  - **Interactive Graph Canvas:**
    - `WiresView`: orthogonal rounded-elbow bus routing between output and input ports.
    - `StepCardView`: distinct non-color-only `MarkerFace` (`done` filled check, `doingNow` accent bullseye + 2s synchronized `PulseRing`/`PulseEdge` paused when inactive or `prefers-reduced-motion`, `canStart` hollow circle with 1-click Start hit target, `waiting` dashed circle). Hover reveals output `+` button (`PlusLine`, `264px` inline add-after input).
    - `StageCardView`: groups 2+ steps sharing identical dependencies; collapsible when all done; header inline `LabelEditor` (`"Name this stage"` on hover); shows first 3 rows + `"N more · Show all"` past 4 rows.
    - `OutsideCardView`: quiet `ink.wash` card representing an external dependency from another project.
    - `StartDrop` zone (`"Drop to wait on nothing"`): dragging a step here clears its dependencies. Dragging onto another step shows `"After <step>"` or cycle-refusal pill (`StepMove.Verdict`).
    - Pinned `Ideas` footer: dashed-circle `IdeaChip`s draggable onto any step to promote onto the flow (`Context menu: Put on the flow / Remove from project`).
    - **Empty State:** `"No steps yet. Add the first step above or plan with AI."`
  - **Floating `ProjectStepCard` (`320px`):** Inline title editor, `After` prerequisite chips (remove `×` + cycle-filtered `Add` menu), `Unlocks` downstream chips, inline `LabelEditor`, `Due` button opening `StepDateCard` (`264px`: natural-language date input + Today/Tomorrow/Next week + custom month grid + No date), status buttons (`Start`, `Done`, `Pause`, `Start anyway`, `Undo done`), `Add after`, `Add beside`, `Remove from project`.
- **Table View (`ProjectTableView.swift`):**
  - `TaskFilterBar`: Scope (`This project`/`All projects`/`Not in a project`), Status, Group by, Sort by, `Hide done` toggle.
  - Responsive columns: `Task`, `Where` (inline status menu), `Project` (inline move menu), `Due` (`StepDateCard`), `After` (hidden `< 1000px`). Drag rows onto group section headers to update status/group.
- **Board View (`ProjectBoardView.swift`):**
  - 4 horizontal columns (`minWidth: 176px` each): `Doing now`, `Can start`, `Waiting`, `Done`.
  - Drag cards between columns; dropping onto `Done` explicitly marks done (with Undo toast).
- **`ProjectSheet` Modal (`480px` wide, `maxHeight: 640px`):**
  - Project Name, 24-icon picker grid, 8-color palette, Status chips (edit mode), Goal + `"Plan it with AI"` step-review checklist (create mode — user checks/edits steps before clicking `Create`), `Create`/`Done`, and `Not a project` (edit mode).

### 2.9 Command Bar, Key Sheet, Setup Card, Settings & Mail Accounts

| Overlay / Window | Dimensions & Trigger | Structure & Key Behaviors |
| --- | --- | --- |
| **Command Bar** (`CommandBar.swift`) | Max `560px` wide centered over translucent veil; `Ctrl+K` or Rail button | Mode-aware cached items (`AppModel.swift:2752–2873`) grouped into `Mail`, `Actions`, `Days`, `Events`, `Projects`, `Themes`, `All mail`. Includes parked drafts (`"Go on with your reply to …"`), snippets, free times, calendar sets, second time zone, tree flow direction, natural-language day jump & quick-add event, and trailing `"Search all mail for …"`. `↑`/`↓`/`Return`/`Esc`. |
| **Key Sheet** (`KeyHelp.swift`) | 2-column modal over veil; `?` or Help menu | Context-aware section order for `home`, `mailList`, `openEmail`, `replyPane`, `compose`, `calendar`, `tasks`. Displays **Windows keycaps** (`Ctrl`, `Alt`, `Del`, `Enter`) instead of macOS symbols (`⌘`, `⌥`, `⌫`). |
| **First-Run `SetupCard`** (`Setup.swift`) | `520px` modal, non-dismissible until saved (`setup != nil` blocks all background keys) | Collects User Name, Casual sign-off, Formal sign-off, and `"How you write"` style notes for AI reply tone. |
| **`SettingsCard`** (`Settings.swift`, `SettingsPages.swift`, `LookVisualPickers.swift`, `SettingsShortcuts.swift`) | `680 × 720px` modal over veil; `Ctrl+,` or Rail button | **8 tabs** (overflow folds into `More`): **1. General** (Opens on: Home/Mail/Calendar/Tasks/Where you left off, Home toggle, To-Do Bar toggle, Launch at Windows login, Notifications + Quiet Hours), **2. Accounts** (embeds `MailAccountsContent`), **3. Mail** (Undo-send seconds, Tomorrow-morning snooze hour, Show Today beside mail, Signature, Always-show/fold sender rules, Tracker blocking), **4. Calendar** (Default event length, Work hours, Second time zone, Calendar sets, Upcoming alert lead time), **5. Tasks** (Shared SQLite DB / Markdown file path `docs/TASKS-FILE.md`, Export sync status), **6. Writing** (Profile fields, Pre-drafts written ahead toggle, `SnippetsSettingsSection` CRUD for `;shortcut` templates), **7. Appearance** (Live Studio preview + Mood presets + **20 themes across 4 categories** + Accent hex picker + **9 `LookVisualPickers`** [Paper/Card style, Corner radius, Font face, Type size, Density, Motion, Borders, Markers, Backdrop texture] + per-theme 2×2 colour override cards + Home picture picker / Use Windows desktop wallpaper toggle), **8. Shortcuts** (Read-only Windows shortcut table + `Alt+Space` To-Do Bar entry). |
| **Mail Accounts** (`MailAccounts.swift`, `AccountsList.swift`, `AddGmail.swift`, `AddOutlook.swift`) | Standalone secondary window (`min 520 × 600`, `maxContent 600`) AND embedded in Settings → Accounts | Lists connected accounts with inline rename, 8-color dot picker, per-account signature, and confirmed Remove. Add flows: **Gmail** (spawns `gog.exe` OAuth via arg-array, shows live status & Windows install guidance if `gog.exe` missing), **Outlook** (Microsoft Graph Device Code flow with one-click copy code + open browser), **IMAP/SMTP** (email + app password stored in Windows Credential Manager, auto-guessed server confirmation step, strict TLS 1.2+ only, test connection before saving). |
| **`ToastOverlayView`** (`Components.swift`, `AppModel.swift:3076–3099`) | Bottom-center of active sheet, max 2 visible (newest first), `maxWidth: 400px` | Tone dot (`done` green / `failed` red / `note` none) or animated `CountdownRing` (Undo send); optional secondary `extra` button (`"Change"`) + primary `action` (`"Undo"` bound to `Ctrl+Z`, or non-undo `offer` like `"In 3 days"`). Quiet toasts replace prior quiet toasts; action toasts persist for their duration (`2.6s` default, `8s` for Undo send). |

### 2.10 Woozy To-Do Bar (`docs/TODO-PANEL.md`, `Sources/WoozyTodo/*`, `Sources/WoozyTodoCore/*`)
- **Process Model:** Separate companion executable `WoozyTodo.exe` bundled beside `WoozyMail.exe`, launched/stopped by Settings toggle (`TodoBarLauncher` → Windows named mutex per DB+settings scope, stands down if standalone Woozy Todo is installed, outlives Mail, replaced cleanly on version/path upgrade per `TodoBarRules.swift`).
- **Pill State (Collapsed):** `160..360 × 44px` floating capsule anchored to one of 4 screen corners (`topLeft`, `topRight`, `bottomLeft`, `bottomRight`) inset `12px` from work area; displays active task title + live timer (or next-up task / `"All clear"` empty state) + subtle badge count. Draggable anywhere along monitor edges; snaps within `32px` of edges with spring glide.
- **Expanded Panel (`400px` wide inside fixed `496px` stage, max height `880px`):**
  1. `NextUpBlock`: next imminent calendar event (`Join` only if valid `https` URL).
  2. `ConfirmationsBlock`: engine-only pending confirmations (hidden in standalone/local mode).
  3. `TodayBlock`: current working task card with live elapsed timer, inline task sticky note, explicit Start/Pause/Done/Unlink buttons, subtasks indented via drag or `Tab`/`Shift+Tab`. Empty state: `"Nothing on Today."`
  4. `SuggestedBlock`: engine-only suggestions (explicit click to add).
  5. `MoreButton` → collapsible `Waiting` and `Later` task groups.
  6. **`StickyBlock` (`StickyModel.swift`, `StickyViews.swift`):** Warm amber paper card (`maxHeight: 168px`, scrollable) backed by `<home>\sticky\YYYY-MM-DD.md` with **4:00 am day rollover**. Hovering or placing caret on a task-like line reveals `"Make task"` button (`Ctrl+Return` also promotes line to task). Header includes `‹ Earlier` / `›` buttons (`Ctrl+[` / `Ctrl+]`) for read-only browsing of prior days' stickies.
  7. **`CaptureBlock` (`CaptureField.swift`):** `"Add a task"` input; live parsed `DueLine` preview with `"Keep as typed"` override; explicit `Add to Today` / `Add to Later` action buttons; `HintLine` showing Windows shortcuts (`Enter`, `Ctrl+Enter`, `Shift+Enter`, `Alt+Space`); 4-step interactive `TutorialCoach` on fresh DB (`TutorialViews.swift`).
- **To-Do Bar Settings Window (`Sources/WoozyTodo/Settings/SettingsView.swift`):**
  - Tabs: **Appearance** (theme, text size, animations), **Pill** (corner anchor, cursor step-aside toggle + sensitivity reset), **List** (keep open on outside click, show waiting/later), **Behaviour** (global `Alt+Space` hotkey status + Windows conflict notice, launch at login), **About** (DB path, `Open folder in Explorer`, Reset tutorial).

---

## 3. Exhaustive macOS → Windows Keyboard Shortcut & Modifier Matrix

### 3.1 Modifier Translation & Windows Platform Guards
1. **Primary Modifier Mapping:**
   - macOS `⌘` (`Command`) → Windows **`Ctrl`**
   - macOS `⌥Space` (`Option+Space`) → Windows **`Alt+Space`** (global hotkey for To-Do Bar; see conflict strategy in Section 4.6)
   - macOS `⌥`-click (`Option`-click) → Windows **`Alt`-click** (e.g., edit task before adding on `Add task`, `"Change first"` on `TodayStrip` `SuggestedBlock`)
   - macOS `⌫` / `⌦` → Windows **`Del`** and **`Backspace`** (both mapped to `.delete`, matching `KeyMonitor` keyCodes `51, 117` in `WoozyMailApp.swift:436`)
   - Single-key shortcuts remain **unmodified** (`J`, `K`, `E`, `R`, `S`, `U`, `T`, `F`, `B`, `W`, `H`, `N`, `D`, `M`, `/`, `?`, `Esc`, `Enter`, arrows).
2. **Typing-Focus & IME Guard (Mandatory):**
   - Plain letter keys, `/`, `?`, `Del`, `Enter`, and arrows **never** trigger app shortcuts while focus is inside `<input>`, `<textarea>`, `[contenteditable]`, or WebView2 form elements (`typing == true`, `WoozyMailApp.swift:404`).
   - During CJK / dead-key IME composition (`event.isComposing == true` or `keyCode === 229`, equivalent to macOS `hasMarkedText`), **every** shortcut including `Esc` and `Enter` yields to the IME.
3. **Windows `Alt` Menu-Bar Trap Suppression:**
   - Frameless Windows apps must swallow bare `Alt` release (`WM_SYSCOMMAND` with `SC_KEYMENU`) so pressing `Alt` or `Alt`-click never shifts focus into a hidden system menu and stalls subsequent single-key mail shortcuts (`J`/`K`/`E`).
4. **Priority Dispatch Order (`AppModel.swift:2962–3074`):**
   1. `setup != nil` → block all global/list keys (SetupCard owns window).
   2. `LinkStatus.pending != nil` + `Esc` → cancel phishing warning.
   3. `keysOpen` + (`Esc` or `?` when `!typing`) → close Key Sheet.
   4. `?` (`Shift+/`) when `!typing` → toggle Key Sheet.
   5. `Ctrl+F` → context Find (Mail search / Calendar event find / Tasks project find).
   6. `commandOpen` → `↑`/`↓`/`Enter`/`Esc` drive Command Bar.
   7. Active mode handler (`handleCalendar` / `handleTasks` / `handleHome` / `handleMail`).

### 3.2 Woozy Mail Main Window Shortcut Table

| Context | macOS Shortcut | Windows Shortcut | Action | Source Reference |
| --- | --- | --- | --- | --- |
| **Global (Any Mode)** | `⌘K` | `Ctrl+K` | Toggle Command Bar (closes Compose first if open) | `WoozyMailApp.swift:198, 417`, `AppModel.swift:3000` |
| Global | `⌘F` | `Ctrl+F` | Find (Mail search / Find Event / Find Project) | `WoozyMailApp.swift:200`, `AppModel.swift:2970` |
| Global | `⌘R` | `Ctrl+R` | Refresh active mode (Home refreshes Mail+Cal+Tasks in parallel) | `WoozyMailApp.swift:211`, `AppModel+Home.swift:70` |
| Global | `⌘Z` | `Ctrl+Z` | Run active Undo toast (only when `!typing` and toast has Undo; inputs keep native Undo) | `AppModel.swift:3007–3011` |
| Global | `⌘,` | `Ctrl+,` | Open Settings modal | `WoozyMailApp.swift:169` |
| Global | `⌘0` / `⌘1` / `⌘2` / `⌘3` | `Ctrl+0` / `Ctrl+1` / `Ctrl+2` / `Ctrl+3` | Switch to Home / Mail / Calendar / Tasks | `WoozyMailApp.swift:213–223` |
| Global | `⌘N` | `Ctrl+N` | New Email (or New Event when in Calendar mode) | `WoozyMailApp.swift:174–186` |
| Global | `⇧⌘N` | `Ctrl+Shift+N` | New Event (or New Email when in Calendar mode) | `WoozyMailApp.swift:178–185` |
| Global | `⌘P` | `Ctrl+P` | Print open email (when `canPrint`) | `WoozyMailApp.swift:189–191` |
| Global | `?` | `?` (`Shift+/`) | Toggle context-aware Key Sheet (when `!typing`) | `AppModel.swift:2968–2969`, `WoozyMailApp.swift:428` |
| **Home** | `J` / `↓`, `K` / `↑` | `J` / `↓`, `K` / `↑` | Move cursor through `Needs you` cards | `AppModel+Home.swift:83–84` |
| Home | `Return` | `Enter` | Open focused `Needs you` card in Mail | `AppModel+Home.swift:85–87` |
| Home | `Esc` | `Esc` | Clear card focus, then switch to Mail | `AppModel+Home.swift:75–78` |
| **Mail List** | `J` / `↓`, `K` / `↑` | `J` / `↓`, `K` / `↑` | Move list selection down / up | `AppModel.swift:3040–3041` |
| Mail List | `Return` | `Enter` | Open selected email | `AppModel.swift:3042` |
| Mail List | `/` | `/` | Focus inbox search bar | `AppModel.swift:3036` |
| Mail List | `E` / `S` / `U` / `F` | `E` / `S` / `U` / `F` | Archive / Star / Unread / Forward (only if keyboard cursor shown!) | `AppModel.swift:3044–3047` |
| Mail List | `B` / `H` / `W` | `B` / `H` / `W` | Snooze menu / Toggle handled / Remind me menu (if cursor shown) | `AppModel.swift:3048–3050` |
| Mail List | `N` | `N` | Open next email in `Needs you` | `AppModel.swift:3051` |
| Mail List | `Esc` | `Esc` | Fold empty search field / clear selection | `AppModel.swift:3024–3029` |
| **Open Email** | `J` / `↓`, `K` / `↑` | `J` / `↓`, `K` / `↑` | Open next / previous email (when `pane == .none`) | `AppModel.swift:3057–3058` |
| Open Email | `R` / `F` | `R` / `F` | Start inline Reply draft / Forward | `AppModel.swift:3060, 3064` |
| Open Email | `E` / `S` / `U` | `E` / `S` / `U` | Archive / Star / Mark unread | `AppModel.swift:3061–3063` |
| Open Email | `T` (`⌥`-click button) | `T` (`Alt`-click button) | Add task from email (`Alt`-click opens inline edit form first) | `AppModel.swift:3059`, `EmailView.swift` |
| Open Email | `B` / `H` / `W` / `N` | `B` / `H` / `W` / `N` | Snooze / Handled / Remind me / Next needing | `AppModel.swift:3065–3069` |
| Open Email | `Esc` | `Esc` | Close open popover → close Draft/Task pane → close email | `AppModel.swift:3024–3029` |
| **Reply / Compose / Task Pane** | `⌘Return` | `Ctrl+Enter` | Send reply or compose email (or Send anyway if missing-attachment prompt active) | `AppModel.swift:2999, 3030–3034` |
| Reply / Compose | `⇧⌘Return` | `Ctrl+Shift+Enter` | Toggle `Send later` menu (`↑`/`↓`/`Enter`/`Esc` inside menu) | `AppModel+Scheduled.swift:96–131` |
| Task Strip | `Return` | `Enter` | Submit new task (`pane == .task`) | `AppModel.swift:3068` |
| Reply / Compose | `Esc` | `Esc` | Close Send Later menu → close Compose (keeping draft) / Reply pane | `AppModel.swift:2998, 3027` |
| **Calendar** | `J` / `K` or `⌘]` / `⌘[` | `J` / `K` or `Ctrl+]` / `Ctrl+[` | Next / Previous period (Day/Week/Month) | `AppModel+Calendar.swift:30–31, 40–41` |
| Calendar | `←` / `→` | `←` / `→` | Move focused day `-1` / `+1` | `AppModel+Calendar.swift:42–43` |
| Calendar | `↑` / `↓` | `↑` / `↓` | Month: `-7`/`+7` days; Day/Week: previous/next event on focused day | `AppModel+Calendar.swift:44–45` |
| Calendar | `T` / `D` / `W` / `M` / `N` | `T` / `D` / `W` / `M` / `N` | Today / Day / Week / Month / New event (prefilled from open email suggestion if any) | `AppModel+Calendar.swift:46–50` |
| Calendar | `Return` | `Enter` | Edit selected event (or close untouched form; read-only shows Google Calendar toast) | `AppModel+Calendar.swift:51–59` |
| Calendar | `⌘Return` | `Ctrl+Enter` | Save open event form | `AppModel+Calendar.swift:25–28` |
| Calendar | `⌘D` | `Ctrl+D` | Duplicate open/selected event | `AppModel+Calendar.swift:29` |
| Calendar | `⌫` / `⌦` | `Del` / `Backspace` | Delete open/selected editable event (asks series scope if repeating; Undo toast) | `AppModel+Calendar.swift:60–63` |
| Calendar | `Esc` | `Esc` | Cancel drag → close form → close event card → close beside-week email | `AppModel+Calendar.swift:12–18` |
| Calendar (email beside) | `E`/`S`/`U`/`F`/`R`/`B` | `E`/`S`/`U`/`F`/`R`/`B` | Forwarded to `handleMail` for the beside-week email when no calendar form is open | `AppModel+Calendar.swift:37` |
| **Tasks / Projects** | `Esc` | `Esc` | Close inline `+` add-after line → close `ProjectStepCard` → cancel `Sort with AI` preview | `AppModel+Tasks.swift:17–23` |
| Tasks / Projects | `⌘K` / `⌘R` / `⌘Z` | `Ctrl+K` / `Ctrl+R` / `Ctrl+Z` | Command Bar (includes project jump + tree direction) / Refresh / Undo toast | `AppModel+Tasks.swift:10–16` |

### 3.3 Woozy To-Do Bar Shortcut Table (`Sources/WoozyTodoCore/KeyRouting.swift:1–208`)

| macOS Shortcut | Windows Shortcut | Action |
| --- | --- | --- |
| `⌥Space` (Global) | **`Alt+Space`** (Global) | Toggle To-Do Bar open & focus Capture field (collapses if already open & focused). Configurable fallback `Ctrl+Alt+Space` / `Win+Alt+Space` if `Alt+Space` is claimed by PowerToys Run. |
| `Esc` / `⌘W` | `Esc` / `Ctrl+W` | Collapse panel back to pill (yields to active inline rename/IME first). |
| `Return` | `Enter` | In Capture: add task (Today or Later by parsed due date), or close if empty; on focused row: run primary action (Start/Done). |
| `⌘Return` | `Ctrl+Enter` | In Capture: force-add to Today (or Start in Claude when engine connected); in Sticky: promote current line to task (`Make task`). |
| `⇧Return` | `Shift+Enter` | In Capture: append typed line directly to today's Sticky journal. |
| `↑` / `↓` | `↑` / `↓` | Move task cursor when Capture field is empty. |
| `Tab` / `⇧Tab` | `Tab` / `Shift+Tab` | Indent (nest as subtask) / Outdent selected task. |
| `⌘Z` | `Ctrl+Z` | Undo text edit in focused input, else trigger live Undo strip. |
| `⌘[` / `⌘]` | `Ctrl+[` / `Ctrl+]` | Step Sticky daily journal backward / forward by day. |
| `⌘,` | `Ctrl+,` | Open To-Do Bar Settings window. |

---

## 4. Exact Windows Desktop Integrations

### 4.1 Frameless Custom Titlebar, Snap Layouts & Mica / Acrylic Backdrop
- **Frameless Setup:** Create the main window with `decorations: false` (Tauri v2 / Win32 `WS_POPUP | WS_THICKFRAME | WS_CAPTION | WS_MINIMIZEBOX | WS_MAXIMIZEBOX` with `WM_NCCALCSIZE` returning `0` when `wParam == TRUE`, preserving the 1px DWM shadow frame via `DwmExtendFrameIntoClientArea` margins `MARGINS { cxLeftWidth: 0, cxRightWidth: 0, cyTopHeight: 1, cyBottomHeight: 0 }`).
- **Custom Titlebar (`32px` logical height):**
  - Left/center acts as `HTCAPTION` drag strip (excluding interactive buttons like `ModeSwitch` in compact mode and pane headers).
  - Rightmost `138px` (`3 × 46px` per Fluent Design) houses native-styled **Minimize**, **Maximize/Restore**, and **Close** (`#C42B1C` hover fill) caption buttons.
  - **Windows 11 Snap Layouts:** Subclass `WndProc` for `WM_NCHITTEST` so hovering the Maximize button rect returns `HTMAXBUTTON` (enabling the OS Snap Layout flyout), top `6px` edge returns `HTTOP` (restored state only), and double-clicking the caption strip sends `WM_NCLBUTTONDBLCLK` (`HTCAPTION`) for native maximize/restore.
- **Mica / Acrylic Backdrop (`DwmSetWindowAttribute`):**
  - Sync window theme dark/light attribute via `DWMWA_USE_IMMERSIVE_DARK_MODE (20)` whenever `ThemeWindowAppearance.asked(theme, look)` changes.
  - **Windows 11 22H2+ (Build >= 22621):** Set `DWMWA_SYSTEMBACKDROP_TYPE (38)`:
    - Main window ground: `DWMSBT_MAINWINDOW (2)` (**Mica**) or `DWMSBT_TABBEDWINDOW (4)` (**Mica Alt**) for translucent themes; `DWMSBT_NONE (1)` for opaque paper/loud themes (matching `Look` backdrop setting).
    - Floating overlays / To-Do Bar surface: `DWMSBT_TRANSIENTWINDOW (3)` (**Acrylic**) or layered soft-shadow CSS glass over transparent WebView2 (`DefaultBackgroundColor = transparent`).
  - **Windows 10 (Build < 22000) / Reduced Transparency (`HKCU\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize\EnableTransparency == 0`):** Cleanly fall back to solid `ink.ground` / `ink.surface` theme colors with zero visual artifacts.

### 4.2 Windows System Tray Icons (Mail + To-Do Bar)
1. **Woozy Mail Tray Icon (`Shell_NotifyIconW` / Tauri `TrayIconBuilder`):**
   - Always present while running; closing the main window hides it to tray instead of terminating (`WoozyMailApp.swift:350`).
   - **Tooltip:** `"Woozy Mail"` or `"Woozy Mail — N people need you"` (updated live on unread needs-you changes).
   - **Icon Overlay:** Subtle accent dot variant when unread `Needs you > 0` (also reflected via `ITaskbarList3::SetOverlayIcon` on the taskbar button when window is visible).
   - **Left-click / Double-click:** Restores & focuses main window (`ShowWindow(SW_RESTORE)` + `SetForegroundWindow`).
   - **Context Menu:** `Open Woozy Mail`, `New Email`, `New Event`, `Refresh Now`, separator, `Show To-Do Bar` (checkbox synced with `TodoBarLauncher`), separator, `Settings…`, `Exit Woozy Mail` (runs the 10s quit-flush before exiting).
2. **Woozy To-Do Bar Tray Icon (mirrors `Sources/WoozyTodo/AppDelegate.swift` `NSStatusItem`):**
   - Rendered by `WoozyTodo.exe` with its own clean minimal tray icon.
   - **Left-click:** Toggles panel open/closed.
   - **Context Menu:** `Open To-Do Bar (Alt+Space)`, `Keep Open` (toggle), `Cursor Step-Aside` (toggle), `Corner` submenu (`Top Left` / `Top Right` / `Bottom Left` / `Bottom Right`), separator, `Settings…`, `Quit To-Do Bar`.

### 4.3 Windows Toast Notifications (`MailNotifications.swift:1–350`, `UpcomingAlerts.swift:1–297`)
- **Transport:** WinRT `Windows.UI.Notifications.ToastNotificationManager` using a registered **AppUserModelID** (`com.woozymail.desktop`), installed Start Menu shortcut with matching `System.AppUserModel.ID` + `ToastActivatorCLSID` COM activator (works for both MSI/NSIS installers and unpackaged dev runs via `SetCurrentProcessExplicitAppUserModelID`).
- **Quiet Hours & OS Focus Assist:**
  - Respect app-level Quiet Hours (`preferences.quietHours`) before posting.
  - Respect Windows Focus Assist / Do Not Disturb natively (never abuse `scenario="alarm"` or `urgent` overrides).
- **Mail Notifications (`MailNotifications.swift`):**
  - Fires ONLY for `Needs you` threads (never FYI/bulk/newsletters) after sync.
  - Payload: Sender name, AI `ask` (or subject), account label, launch argument `action=open-thread&key=<id>`.
  - **Contract Rule:** ZERO quick-reply, archive, or delete buttons on mail toasts. Clicking toast brings Woozy Mail forward and opens the thread.
- **Upcoming Calendar Alerts (`UpcomingAlerts.swift`):**
  - Scheduled at user-configured lead time (default 10 min before event start) via internal Rust/Swift timer (rescheduled on `WM_POWERBROADCAST` wake).
  - Payload: Event title, start time + calendar name, launch argument `action=open-event&id=<id>`.
  - **`Join` Action Button:** Included **ONLY** when the event has a validated `https://` meeting URL (`LinkSafety` validated; no `javascript:`/`file:`/`ms-msdt:` schemes). Clicking `Join` opens the URL via `ShellExecuteW` in the default browser; clicking body opens the event in Woozy Mail Calendar.
  - **Contract Rule:** Never includes `"Mark done"` or any task-completion button on notifications.

### 4.4 NTFS-Safe Attachment Opening, Quarantine (MotW) & Save All
Replaces `Sources/WoozyMailCore/Quarantine.swift` (`com.apple.quarantine`), `AttachmentNames.safe` (`MailTools.swift:100–181`), Quick Look (`QLPreviewPanel`), and `SaveAllFiles.swift`:

1. **NTFS Filename Sanitization (`sanitize_ntfs_filename`):**
   - Run **before** creating any cached/saved attachment path (extending `AttachmentNames.safe` via `#if os(Windows)` or Rust helper):
     - Strip all directory separators (`/`, `\`) and NUL/control bytes (`0x00–0x1F`).
     - Replace illegal NTFS characters `< > : " / \ | ? *` with `_`.
     - Strip trailing dots (`.`) and trailing spaces (` `) — Windows silently strips these, which can spoof extensions.
     - Detect Windows reserved DOS device names (case-insensitive, matching stem before first `.`): `CON`, `PRN`, `AUX`, `NUL`, `COM1`–`COM9`, `LPT1`–`LPT9` → prefix with `_` (e.g., `CON.pdf` → `_CON.pdf`).
     - Enforce total path cap `< 240` UTF-16 code units (preserving extension) to stay safe below `MAX_PATH (260)` even when LongPathsEnabled is off.
     - Fallback empty/`.`/`..` names to `"attachment"`.
2. **Mark-of-the-Web (`Zone.Identifier` NTFS Alternate Data Stream — `SECURITY.md` Quarantine Parity):**
   - Immediately after writing **every** downloaded attachment (both cache preview files and `Save all` exports) and **strictly before** opening or revealing, write the ADS `<filepath>:Zone.Identifier`:
     ```ini
     [ZoneTransfer]
     ZoneId=3
     ReferrerUrl=about:internet
     ```
   - This triggers Windows Defender SmartScreen and Office Protected View identically to macOS `com.apple.quarantine`. Fail-closed: if writing `Zone.Identifier` fails on an NTFS volume, refuse to auto-open via shell and surface a clear warning.
3. **Inline Safe Preview Modal + Open + Reveal:**
   - **Click on `AttachmentChip`:** Opens an in-app **Safe Preview Modal** (replaces macOS Quick Look) for safe formats: images (`png`/`jpg`/`webp`/`gif`), PDF (via sandboxed PDF viewer / WebView2 PDF plugin with JS disabled), and UTF-8 plain text/markdown/CSV (`<= 2 MB`). For other file types (`.docx`, `.xlsx`, `.zip`, etc.), shows file metadata card (sanitized name, size, MIME/extension warning for executable types like `.exe`/`.msi`/`.bat`/`.cmd`/`.ps1`/`.vbs`/`.js`/`.lnk`/`.scr`) with explicit buttons:
     - **`Open with default app`:** Invokes `ShellExecuteW(hwnd, L"open", wide_path, NULL, NULL, SW_SHOWNORMAL)` — **blocked** with a prominent security warning confirmation for dangerous executable/script extensions.
     - **`Show in Explorer`:** Invokes `SHOpenFolderAndSelectItems` so the user inspects the file without running it.
4. **`Save all` (`SaveAllFiles.swift`):**
   - Opens native Windows folder picker (`IFileOpenDialog` with `FOS_PICKFOLDERS`), sanitizes every filename with NTFS rules + collision suffixes (`file (2).pdf`), writes all files with `Zone.Identifier` ADS, and displays toast with `"Show in Explorer"` button.

### 4.5 Windows Desktop Wallpaper Reading (`DesktopWallpaper.swift:1–72`, `AppModel+Home.swift:208–255`)
Replaces macOS `NSWorkspace.desktopImageURL` + `Index.plist` Aerial still inspection:
1. **Primary API (`IDesktopWallpaper` COM interface, `ShObjIdl_core.h`):**
   - Query `IDesktopWallpaper::GetMonitorDevicePathAt(0)` → `GetWallpaper(monitorId)` (returns exact path even for multi-monitor setups, slideshows, and Windows Spotlight).
2. **Fallback Chain:**
   - `SystemParametersInfoW(SPI_GETDESKWALLPAPER, MAX_PATH, buf, 0)`.
   - If the path is empty or points to a Spotlight asset moved by the OS, fall back to `%APPDATA%\Microsoft\Windows\Themes\TranscodedWallpaper` (an extensionless JPEG/PNG file — sniff magic bytes rather than trusting extension!).
   - If solid color wallpaper (`IDesktopWallpaper::GetBackgroundColor`), return `COLORREF` gradient fallback.
3. **Performance & Live Updates:**
   - Decode and downsample off the UI thread (max `1920px` longest edge) to a local cached PNG/WebP or asset protocol URL.
   - Listen for `WM_SETTINGCHANGE` (`wParam == SPI_SETDESKWALLPAPER`) and `WM_ACTIVATE` (`WA_ACTIVE`) to refresh immediately when the user changes wallpaper while Woozy Mail is behind other windows.
   - Skip completely when `showsHome == false` or `usesWallpaper == false`.

### 4.6 Separate Frameless Transparent Always-on-Top Woozy To-Do Bar (`Sources/WoozyTodo/*`, `Sources/WoozyTodoCore/*`)
Exact parity with `docs/TODO-PANEL.md`, `FloatingPanel.swift`, `PanelController.swift`, `HitGate.swift`, `HotKey.swift`, `FullscreenWatcher.swift`, `PillSidestep.swift`, and `StickyModel.swift`:

1. **Fixed Non-Resizing Transparent Stage Window (`StageGeometry.swift:1–243`):**
   - Dedicated transparent WebView2/Win32 window (`WoozyTodo.exe`) with `stageWidth = 496` DIPs (`panelWidth 400 + 2 × 48` shadow margins) and `stageHeight = min(880, workAreaHeight - 120) + 48 + 72`. Never resizes the OS window on expand/collapse (eliminating Win32 flicker/DWM resize lag).
   - Extended styles: `WS_EX_LAYERED | WS_EX_TOOLWINDOW | WS_EX_TOPMOST | WS_EX_NOACTIVATE` (no Alt+Tab entry, no taskbar icon, stays above normal windows, clicking pill/hovering never steals focus from the user's active app until keyboard input is intentionally focused).
   - Per-monitor DPI scaling handled via `WM_DPICHANGED` recomputing work area via `MonitorFromPoint` / `GetMonitorInfoW` (`rcWork`, respecting taskbar edge & auto-hide).
2. **Dynamic Click-Through (`HitGate.swift:1–87`):**
   - Frontend reports the live interactive bounding rect (`targetRect`: collapsed pill rect OR expanded panel rect + settings popover) to the Rust/Win32 layer whenever state/animation changes.
   - Subclass `WndProc` `WM_NCHITTEST` (or toggle `WS_EX_TRANSPARENT` at 60Hz cursor polling when cursor moves across `targetRect` boundary): points outside `targetRect` return `HTTRANSPARENT` so clicks pass straight through to underlying apps.
   - Outside-click detection via low-level mouse hook `WH_MOUSE_LL` (`WM_LBUTTONDOWN`/`WM_RBUTTONDOWN` outside `targetRect`): collapses panel unless `keepOpen` is enabled.
   - Idle auto-close after `12s` when opened by mouse click without keyboard focus (`PanelController.swift`).
3. **Global `Alt+Space` Hotkey (`HotKey.swift:1–82`) & Conflict Handling:**
   - Register via `RegisterHotKey(hwnd, HOTKEY_ID, MOD_ALT | MOD_NOREPEAT, VK_SPACE)`.
   - **Critical Windows Conflict Check:** Windows itself binds `Alt+Space` to the foreground window's System Menu (which `RegisterHotKey` successfully overrides system-wide in Win32), **however** Microsoft PowerToys Run / Flow Launcher / Spotlight clones also call `RegisterHotKey(MOD_ALT, VK_SPACE)`.
   - If `RegisterHotKey` fails with `ERROR_HOTKEY_ALREADY_REGISTERED (1409)`: surface a non-blocking banner in To-Do Bar Settings → Behaviour explaining the conflict and offering one-click fallback bindings (`Ctrl+Alt+Space` or `Win+Alt+Space`), while keeping `Alt+Space` as the default.
   - When triggered: activate window (`SetForegroundWindow` with `AttachThreadInput` fallback if needed), expand panel, and focus `CaptureField`.
4. **Fullscreen & Same-App Watcher (`FullscreenWatcher.swift:1–61`, `StageGeometry.appsWithTheList`):**
   - Event-driven via `SetWinEventHook(EVENT_SYSTEM_FOREGROUND, ...)` + `1s` lightweight check:
     - Query `SHQueryUserNotificationState`: hide pill during `QUNS_RUNNING_D3D_FULL_SCREEN`, `QUNS_BUSY`, or `QUNS_PRESENTATION_MODE`.
     - Also check foreground window rect vs `GetMonitorInfoW().rcMonitor` (catches borderless fullscreen games/videos/browsers like YouTube F11).
     - Check foreground process executable name: if `WoozyMail.exe` is foreground (`appsWithTheList` parity), fade/hide pill so the user doesn't see duplicate task lists.
5. **Cursor Step-Aside (`PillSidestep.swift:1–320`, `StepAsideSignals.swift:1–181`):**
   - Port the pure logic of `StepAsideSignals.swift` directly (or call via shared core).
   - **Sensors (`WH_MOUSE_LL` + `GetCursorPos` + `EnumWindows`):**
     1. Fast cursor pass entering pill buffer zone.
     2. Drag gesture originating outside pill (`WM_LBUTTONDOWN` outside → motion toward pill).
     3. Mouse wheel scroll (`WM_MOUSEWHEEL`) while cursor sits over collapsed pill.
     4. Click beside pill / rapid click-pair near pill.
     5. Quick misclick open + immediate close.
     6. Resting pointer on collapsed pill while an active app window lies underneath.
   - **Window Census (`WindowsUnderPill`):** `EnumWindows` filtering `IsWindowVisible`, excluding `DWMWA_CLOAKED` (virtual desktop / UWP suspended windows) and excluding `WoozyTodo.exe`, checking rect intersection with the pill's screen rect to know whether content sits behind the pill.
   - **Holds & Bias:** Respect all holds (`disabled`, `prefers-reduced-motion`, `panelOpen`, `captureFocused`, `mouseDown`, `dragging`, `animating`, `recentInteraction`) and persist learned `stepAsideBias` in `[-1.0, +1.0]` (`±0.2` adjustments on false flee / misclick). When stepping aside, smoothly spring-slide pill to opposite horizontal/vertical offset and restore once cursor clears.
6. **Sticky Daily Journal (`StickyModel.swift:1–461`, `StickyViews.swift:1–303`):**
   - Storage path: `%USERPROFILE%\.woozy-mail\sticky\YYYY-MM-DD.md` (or `%LOCALAPPDATA%\WoozyMail\sticky\` matching the Phase 2 canonical data home).
   - **4:00 am Day Rollover:** Entries written between `00:00` and `03:59` belong to the previous calendar day (`StickyModel.logicalDay`), with a timer firing at 04:00 local time to roll cleanly.
   - **Windows File Locking & 3-Way Merge:** Replace POSIX `flock` with Win32 `LockFileEx(LOCKFILE_EXCLUSIVE_LOCK)` on a sibling `.lock` file + atomic write-temp-then-`MoveFileExW(MOVEFILE_REPLACE_EXISTING)` (handling antivirus transient `ERROR_ACCESS_DENIED` / `ERROR_SHARING_VIOLATION` with brief exponential retry `10ms → 25ms → 50ms`). Preserve `StickyMerge` 3-way merge when external edits occur (e.g., Obsidian or CLI editing the same markdown file).

---

## 5. `windows/` Directory & Module Layout (Zero-Overlap Parallel Ownership)

### 5.1 Recommended Architecture Boundary
Use **Tauri v2 (Rust + Win32 native layer + WebView2)** hosting a **React + TypeScript + CSS Variables** frontend for both the main **Woozy Mail** app and the companion **Woozy To-Do Bar** executable, talking to the shared cross-platform Swift core (`WoozyMailCore` / `WoozyMailCalendar` / `WoozyTodoCore` compiled with `#if os(Windows)` or exposed via a typed local JSON-RPC sidecar/FFI bridge finalized in Phase 2).
- **Why this fits `docs/SPEC.md` & Phases 4–5:**
  - Single design-token engine renders all 20 themes, 9 `LookVisualPickers`, orthogonal SVG project wires, 24-hour calendar grids, and rich drag-drop identically across Windows 10 & 11.
  - Rust `windows-rs` gives direct, safe, zero-overhead access to Win32 APIs required by Section 4 (`DwmSetWindowAttribute`, `WM_NCHITTEST` Snap Layouts, `Shell_NotifyIconW`, WinRT Toasts, `IDesktopWallpaper`, `Zone.Identifier` ADS, `RegisterHotKey`, `WH_MOUSE_LL`, `EnumWindows`, `LockFileEx`).
  - Both main app and To-Do Bar share typed IPC contracts and UI primitives while compiling to independent binaries (`WoozyMail.exe`, `WoozyTodo.exe`) with clean module boundaries.

### 5.2 Complete `windows/` Directory Tree

```text
windows/
├── Cargo.toml                              # Cargo workspace (mail-shell, todo-shell, win-platform, ipc-schema)
├── package.json                            # pnpm/npm workspace root (ui-kit, app-mail, app-todo, ipc-types)
├── tsconfig.base.json
├── crates/
│   ├── win-platform/                       # Shared Win32/WinRT platform crate (Phase 3 / Platform Eng)
│   │   ├── Cargo.toml
│   │   └── src/
│   │       ├── lib.rs
│   │       ├── backdrop.rs                 # DWM Mica/Acrylic + dark mode + Win10 fallback
│   │       ├── titlebar.rs                 # Frameless WM_NCCALCSIZE + WM_NCHITTEST Snap Layouts + Alt trap guard
│   │       ├── tray.rs                     # Shell_NotifyIconW + taskbar overlay icon
│   │       ├── notifications.rs            # WinRT ToastNotificationManager + AUMID + Join action
│   │       ├── attachments.rs              # NTFS filename sanitizer + Zone.Identifier ADS + ShellExecuteW/Explorer
│   │       ├── wallpaper.rs                # IDesktopWallpaper COM + SPI_GETDESKWALLPAPER + TranscodedWallpaper
│   │       ├── power.rs                    # WM_POWERBROADCAST sleep/wake + WM_ACTIVATE hooks
│   │       ├── file_lock.rs                # LockFileEx + MoveFileExW retry for Sticky & JSON stores
│   │       ├── process_runner.rs           # Arg-array-only CreateProcessW wrapper (gog, claude, woozyctl)
│   │       └── credentials.rs              # Windows Credential Manager (CredReadW/CredWriteW/CredDeleteW)
│   ├── ipc-schema/                         # Rust-side IPC structs & event enums (Phase 2/3)
│   │   ├── Cargo.toml
│   │   └── src/
│   │       ├── lib.rs
│   │       ├── mail.rs
│   │       ├── calendar.rs
│   │       ├── tasks.rs
│   │       ├── settings.rs
│   │       └── todo_bar.rs
│   ├── mail-shell/                         # Tauri v2 backend for WoozyMail.exe (Phase 3 / Shell Eng)
│   │   ├── Cargo.toml
│   │   ├── tauri.conf.json
│   │   └── src/
│   │       ├── main.rs                     # Single instance, close-to-tray, 10s quit-flush, TodoBarLauncher
│   │       ├── bridge.rs                   # Typed bridge to Swift core / CLI engine
│   │       ├── commands_mail.rs
│   │       ├── commands_calendar.rs
│   │       ├── commands_tasks.rs
│   │       ├── commands_settings.rs
│   │       └── webview_sandbox.rs          # Sandboxed zero-JS WebView2 handler for HTML emails & PrintToPdf
│   └── todo-shell/                         # Tauri v2 / Win32 backend for WoozyTodo.exe (Phase 5 / To-Do Bar Eng)
│       ├── Cargo.toml
│       ├── tauri.conf.json
│       └── src/
│           ├── main.rs                     # Single-instance mutex, standalone stand-down, Tray menu
│           ├── stage_window.rs             # Fixed 496px WS_EX_LAYERED|TOOLWINDOW|TOPMOST|NOACTIVATE + DPI
│           ├── hit_gate.rs                 # Dynamic HTTRANSPARENT click-through + WH_MOUSE_LL outside-click
│           ├── hotkey.rs                   # RegisterHotKey(Alt+Space) + conflict detection + fallbacks
│           ├── fullscreen.rs               # SHQueryUserNotificationState + borderless check + WoozyMail hide
│           ├── sidestep.rs                 # PillSidestep sensors + EnumWindows census + bias persistence
│           └── sticky_store.rs             # <home>\sticky\YYYY-MM-DD.md, 4am rollover, LockFileEx, StickyMerge
├── packages/
│   ├── ipc-types/                          # Shared TypeScript IPC contracts & mock fixtures (Phase 2/3)
│   │   ├── package.json
│   │   └── src/
│   │       ├── index.ts
│   │       ├── mail.ts
│   │       ├── calendar.ts
│   │       ├── tasks.ts
│   │       ├── settings.ts
│   │       ├── home.ts
│   │       ├── todo-bar.ts
│   │       └── shortcuts.ts                # Canonical Windows keycap definitions & key matcher
│   ├── ui-kit/                             # Shared design system, themes & primitive controls (Phase 3)
│   │   ├── package.json
│   │   └── src/
│   │       ├── tokens/
│   │       │   ├── themes.ts               # All 20 themes + 4 categories + mood presets
│   │       │   ├── look.ts                 # 9 Look & Craft dimensions -> CSS custom properties
│   │       │   └── surface.css             # Elevation, hairlines, typography, reduced-motion rules
│   │       ├── primitives/
│   │       │   ├── WindowChrome.tsx        # 32px frameless titlebar + Windows caption controls
│   │       │   ├── PaneResizer.tsx         # 5 persisted boundaries + PaneMath formulas
│   │       │   ├── PopoverPlacement.tsx    # Smart trailing->leading->below->above positioning
│   │       │   ├── ToastOverlay.tsx        # Max-2 stack + CountdownRing + Undo/Change actions
│   │       │   ├── StepMarker.tsx          # Non-color-only MarkerFace + synchronized 2s PulseRing
│   │       │   ├── Segmented.tsx
│   │       │   ├── ToolGroup.tsx
│   │       │   ├── Banner.tsx
│   │       │   └── FocusGuard.ts           # typing & IME isComposing guard helpers
│   │       └── index.ts
│   ├── app-mail/                           # Main Woozy Mail frontend (Phase 4 & 5 parallel features)
│   │   ├── package.json
│   │   ├── index.html
│   │   └── src/
│   │       ├── main.tsx
│   │       ├── shell/                      # Shell & keyboard router (Phase 4A)
│   │       │   ├── RootShell.tsx           # Breakpoints (<760, <1168, >=1168), sheet layout, setup gate
│   │       │   ├── NavRail.tsx             # 68px rail, badges, 6 pinned projects
│   │       │   ├── KeyRouter.ts            # Exact priority chain from AppModel.handle
│   │       │   └── rootStore.ts            # Composes feature slices cleanly without owning domain state
│   │       ├── features/
│   │       │   ├── mail/                   # Phase 4B — Mail List, Reading Pane, Compose & Today Strip
│   │       │   │   ├── mailSlice.ts
│   │       │   │   ├── InboxColumn.tsx
│   │       │   │   ├── FilterLine.tsx
│   │       │   │   ├── ScheduledList.tsx
│   │       │   │   ├── FollowUpRow.tsx
│   │       │   │   ├── ReadingPane.tsx
│   │       │   │   ├── SandboxedEmailBody.tsx
│   │       │   │   ├── LinkWarningCard.tsx
│   │       │   │   ├── AttachmentBar.tsx   # Preview modal, MotW-safe open, Save All
│   │       │   │   ├── UnsubscribeLine.tsx
│   │       │   │   ├── InviteBlock.tsx
│   │       │   │   ├── WaitingReplyCard.tsx
│   │       │   │   ├── TaskStrip.tsx
│   │       │   │   ├── DraftPane.tsx
│   │       │   │   ├── ComposePane.tsx
│   │       │   │   ├── SendLaterMenu.tsx
│   │       │   │   ├── SnoozeFollowUpMenu.tsx
│   │       │   │   ├── FreeTimesSnippets.tsx
│   │       │   │   └── TodayStrip.tsx
│   │       │   ├── calendar/               # Phase 4C — Calendar Views, Drag/Resize & Event Popovers
│   │       │   │   ├── calendarSlice.ts
│   │       │   │   ├── CalendarScreen.tsx
│   │       │   │   ├── CalendarColumn.tsx
│   │       │   │   ├── MiniMonth.tsx
│   │       │   │   ├── CalendarSetsBar.tsx
│   │       │   │   ├── WeekTimeGrid.tsx    # Day / 3-Day / Week + Lanes + SecondTimeZone + Drag/Resize
│   │       │   │   ├── MonthGrid.tsx
│   │       │   │   ├── QuickAddField.tsx
│   │       │   │   ├── EventCard.tsx
│   │       │   │   └── EventFormCard.tsx   # + SeriesAnswers repeating scope prompt
│   │       │   ├── tasks/                  # Phase 4D — Projects Column, Tree, Table, Board & Modals
│   │       │   │   ├── tasksSlice.ts
│   │       │   │   ├── TasksScreen.tsx
│   │       │   │   ├── ProjectsColumn.tsx
│   │       │   │   ├── ProjectTreeView.tsx # SVG WiresView + StageCard + StepCard + OutsideCard + Ideas
│   │       │   │   ├── SortPreviewBanner.tsx
│   │       │   │   ├── ProjectStepCard.tsx
│   │       │   │   ├── StepDateCard.tsx
│   │       │   │   ├── ProjectTableView.tsx
│   │       │   │   ├── ProjectBoardView.tsx
│   │       │   │   ├── ProjectSheet.tsx
│   │       │   │   └── TasksListWidget.tsx # Shared by TodayStrip & CalendarColumn
│   │       │   ├── home/                   # Phase 5A — Home Dashboard & Backdrop
│   │       │   │   ├── HomeScreen.tsx
│   │       │   │   ├── HomeBackdrop.tsx    # Custom picture / Windows wallpaper / theme gradient
│   │       │   │   └── HomeCards.tsx
│   │       │   ├── overlays/               # Phase 5A — Command Bar, Key Sheet & First-Run Setup
│   │       │   │   ├── CommandBar.tsx
│   │       │   │   ├── KeySheet.tsx
│   │       │   │   └── SetupCard.tsx
│   │       │   └── settings/               # Phase 5B — 8-Tab Settings & Mail Accounts Window
│   │       │       ├── settingsSlice.ts
│   │       │       ├── SettingsModal.tsx
│   │       │       ├── GeneralMailCalTasksTabs.tsx
│   │       │       ├── WritingSnippetsTab.tsx
│   │       │       ├── AppearanceTab.tsx
│   │       │       ├── LookVisualPickers.tsx
│   │       │       ├── ShortcutsTab.tsx
│   │       │       ├── MailAccountsWindow.tsx
│   │       │       ├── AccountsList.tsx
│   │       │       ├── AddGmailFlow.tsx
│   │       │       ├── AddOutlookFlow.tsx
│   │       │       └── AddImapFlow.tsx
│   └── app-todo/                           # Phase 5C — Standalone Woozy To-Do Bar Frontend
│       ├── package.json
│       ├── index.html
│       └── src/
│           ├── main.tsx
│           ├── StageRoot.tsx               # Fixed 496px stage + HitGate rect reporter
│           ├── PillView.tsx                # Collapsed capsule + drag-and-glide + sidestep transform
│           ├── PanelBody.tsx               # NextUp, Confirmations, Today, Suggested, Waiting/Later
│           ├── StickyCard.tsx              # Amber paper card, Make task hover, Ctrl+[/] history
│           ├── CaptureField.tsx            # Add task, DueLine, Keep as typed, HintLine
│           ├── TutorialCoach.tsx           # 4-step first-run coach
│           ├── TodoKeyRouter.ts            # Exact KeyRouting.swift parity
│           └── TodoSettingsWindow.tsx      # Appearance, Pill, List, Behaviour (Alt+Space), About
└── tests/
    ├── e2e/                                # Playwright/WebDriver UI + keyboard shortcut matrix tests
    └── win-platform/                       # Rust unit tests (NTFS sanitizer, MotW ADS, LockFileEx, StickyMerge)
```

### 5.3 Zero-Overlap Parallel Engineer Ownership Matrix (Phases 3–5)

| Phase & Track | Engineer Role | Exclusive Owned Paths (Zero Overlap) | Shared Read-Only Interfaces |
| --- | --- | --- | --- |
| **Phase 3A** | Win32 Platform Engineer | `windows/crates/win-platform/**`, `windows/tests/win-platform/**` | `windows/crates/ipc-schema/**` |
| **Phase 3B** | Mail Shell & IPC Engineer | `windows/crates/mail-shell/**`, `windows/crates/ipc-schema/**`, `windows/packages/ipc-types/**` | `Sources/WoozyMailCore/**` |
| **Phase 3C** | Design System & UI Kit Engineer | `windows/packages/ui-kit/**` | `docs/THEMES.md`, `Sources/WoozyMail/Theme.swift`, `PaneResize.swift` |
| **Phase 4A** | App Shell & Keyboard Engineer | `windows/packages/app-mail/src/shell/**`, `windows/packages/app-mail/src/main.tsx` | `packages/ui-kit`, `packages/ipc-types` |
| **Phase 4B** | Mail Feature Engineer | `windows/packages/app-mail/src/features/mail/**` | `packages/ui-kit`, `packages/ipc-types`, `TasksListWidget` prop interface |
| **Phase 4C** | Calendar Feature Engineer | `windows/packages/app-mail/src/features/calendar/**` | `packages/ui-kit`, `packages/ipc-types`, `TasksListWidget` prop interface |
| **Phase 4D** | Tasks & Projects Engineer | `windows/packages/app-mail/src/features/tasks/**` | `packages/ui-kit`, `packages/ipc-types` |
| **Phase 5A** | Home & Overlays Engineer | `windows/packages/app-mail/src/features/home/**`, `windows/packages/app-mail/src/features/overlays/**` | `packages/ui-kit`, `packages/ipc-types` |
| **Phase 5B** | Settings & Accounts Engineer | `windows/packages/app-mail/src/features/settings/**` | `packages/ui-kit`, `packages/ipc-types` |
| **Phase 5C** | Woozy To-Do Bar Engineer | `windows/crates/todo-shell/**`, `windows/packages/app-todo/**` | `crates/win-platform`, `packages/ui-kit`, `packages/ipc-types` |

> **Integration Rule:** Feature modules under `app-mail/src/features/*` expose a single `index.ts` entry component consumed by `RootShell.tsx`. No feature engineer edits another feature's directory or `ui-kit` without opening a typed prop/token contract first.

---

## 6. Key Risks, Platform Gaps & Phase 2–5 Action Items

1. **`Alt+Space` Global Hotkey Conflicts on Windows:** PowerToys Run, Flow Launcher, and similar utilities claim `Alt+Space`, and Windows reserves it for window system menus. **Mitigation:** `RegisterHotKey` intercepts Windows' system menu cleanly; when `ERROR_HOTKEY_ALREADY_REGISTERED` occurs, display an inline conflict notice in To-Do Bar Settings with one-click fallback presets (`Ctrl+Alt+Space`, `Win+Alt+Space`).
2. **Apple Intelligence (`FoundationModels`) Unavailable on Windows:** macOS offers on-device Apple Intelligence as a zero-config local AI backend. **Mitigation:** Hide Apple Intelligence options cleanly in Settings on Windows; default to Claude CLI (`claude.exe` invoked via arg array) or gracefully operate in no-AI mode (raw subject/preview rows, manual drafting, manual project creation) without errors or dead buttons.
3. **HTML Email Sandbox Parity in WebView2:** Unlike `WKWebView`'s per-view ephemeral `WKWebsiteDataStore.nonPersistent()`, WebView2 shares a UserDataFolder unless configured carefully. **Mitigation:** Render sanitized HTML email bodies in a locked-down sandboxed iframe (`sandbox=""` — no `allow-scripts`, no `allow-same-origin`, no `allow-forms`, strict `Content-Security-Policy: default-src 'none'; style-src 'unsafe-inline'; img-src data: cid:`) **and** intercept/block external navigation in WebView2's `NavigationStarting` handler (`NewWindowRequested` routed to `LinkSafety` phishing check before `ShellExecuteW`), dynamically relaxing `img-src https:` only after explicit `"Show pictures"` click.
4. **Per-Monitor Mixed-DPI Scaling (`100%` + `150%`/`200%` Displays):** Fixed-stage To-Do Bar coordinates (`496px`), `PopoverPlacement`, and `WH_MOUSE_LL` physical cursor coordinates will misalign if mixed logical/physical units leak. **Mitigation:** Store all layout geometry in logical DIPs in TypeScript/core, convert at the Win32 edge strictly via `GetDpiForMonitor` / `WM_DPICHANGED`, and unit-test multi-monitor negative-origin left monitors (`x < 0`).
5. **`gog.exe` & `claude.exe` Discovery on Windows:** macOS relies heavily on `/opt/homebrew/bin`. **Mitigation:** Check bundled app directory, `%LOCALAPPDATA%\Programs`, `PATH` via `SearchPathW`, and provide clear Windows install instructions (`winget` / download link) in `AddGmailFlow` and Settings without ever invoking shell installers automatically.
6. **Windows Antivirus Transient File Locks on Sticky & SQLite Export:** Windows Defender real-time scanning briefly locks newly written files, breaking naive atomic renames. **Mitigation:** Implement bounded retry (`10ms`, `25ms`, `50ms`, `100ms`) around `MoveFileExW(MOVEFILE_REPLACE_EXISTING)` inside `win-platform/src/file_lock.rs`.
7. **WebView2 Runtime Pre-Check:** Windows 11 includes Evergreen WebView2, while some Windows 10 machines may lack it. **Mitigation:** Bundle the Tauri v2 WebView2 bootstrapper check in the Windows installer so the app never fails silently on launch.
