<!-- The to-do bar (Woozy Todo's floating panel) inside Woozy Mail: how it ships and starts, what it stores, the rules its writes follow, and what needs the optional engine. -->
# The to-do bar

The to-do bar is Woozy Todo's floating panel: a small pill at the top of the screen that opens into a task list. It comes
inside Woozy Mail as a helper app (`Woozy Mail.app/Contents/Helpers/Woozy Todo.app`) and runs as its own process, with no
Dock icon, and a checklist icon in the menu bar. **Option-Space** shows or hides the list.

Code: `Sources/WoozyTodoCore` (pure logic and the SQLite database) and `Sources/WoozyTodo` (the AppKit and SwiftUI app).
Tests: `Tests/WoozyTodoCoreTests`, `Tests/WoozyTodoAppTests`, and the shared cases in `Tests/fixtures`.

## How it ships and starts

- `Scripts/package-app.sh` builds the `WoozyTodo` product, puts it in `Contents/Helpers/Woozy Todo.app` with its own
  `Info.plist` (`LSUIElement`, bundle id `com.woozy.todo-panel`, Mail's version and build) and an icon drawn by
  `Scripts/make-todo-icon.swift`, and signs it before the outer app. The disk image and the Sparkle zip carry it with the
  rest of the bundle.
- Woozy Mail starts it as Mail opens (`TodoBarLauncher.swift`), through Launch Services, without bringing it forward. The
  rule is `todoBarAction` in `Sources/WoozyTodoCore/TodoBarRules.swift`:
  - never in `--demo`, `--snapshot`, `--liveshot`, the other windowless modes, or a test run;
  - never when **View > Show the To-Do Bar** is switched off (switching it off quits a running one);
  - never when a stand-alone Woozy Todo is running or installed (its launch agent,
    `~/Library/LaunchAgents/com.woozy.todo-panel.plist`, exists). A stand-alone copy is any running app whose executable
    is `WoozyTodo` under another bundle id. The helper checks the same thing itself as it starts and leaves if so;
  - otherwise it starts, unless this bundle's copy is already running.
- The helper outlives Mail: quitting Mail leaves the pill where it is. It does not come back at login on its own; it
  comes back the next time Mail opens. (A login item through `SMAppService` was left out. It wasn't tried: trying it
  means adding a Login Items entry on a real Mac, and whether registration holds for an ad-hoc signed app that isn't
  notarised, across updates that change its signature, is unknown. Contents/Helpers is the place for a helper Mail
  starts itself; a login item would move it to Contents/Library/LoginItems.)
- **After an update.** Mail records the process it started with the helper's version, build, binary date and path.
  On the next launch a running copy that doesn't match all of them (Sparkle replaced the bundle in place, the copy came
  from another place, or Mail has no record of it) is asked to quit, which saves the sticky note and anything held for
  Undo, and the new one starts. It is forced only if it hasn't quit after five seconds.
- **One copy per database.** The helper takes a lock for its database and settings domain as it starts. A second copy
  on the same data leaves at once without touching the first.
- **Its preferences** (theme, place, the Option-Space switch, the tutorial) are in the `com.woozy.todo-panel` defaults
  domain, apart from Mail's and from a stand-alone install's.

## Without the engine

Woozy Todo has an optional Python engine (`woozyctl`) that is not part of this repo. It plans the day against a calendar,
reads chats and mail for suggested tasks, and writes `state.json` for the panel. Most Macs that get the to-do bar through
Woozy Mail don't have it, and the panel works on the database alone:

| Works without the engine | Needs the engine |
|---|---|
| Adding, ticking and undoing tasks | Suggested tasks from chats and mail |
| Dates and repeats read from what you type, Apple's on-device model tidying titles where available | Calendar times, free time and blocks of time |
| Today, Later, Waiting, subtasks, folding | Start in Claude and its briefs |
| The sticky note and its daily journal | Approving an agent's requests; deadlines to confirm |
| Themes, Settings, Option-Space, the first-run tutorial | GitHub issues; the Settings switches for event states and Suggested, which are left out |

The panel decides by whether `woozyctl` is installed (`EngineCommands.isInstalled`: `WOOZY_TODO_ENGINE`, or the engine's
usual folder). Without it there is no `state.json` to read, which is expected rather than reported as a stopped helper
(`AbsentReason.noEngine`), and Start in Claude is not drawn anywhere: no row button, menu item, key hint or Command-Return.
The engine's other controls only ever appear with a plan, so they never show.

On a Mac with no database the app makes one (`DatabaseCreation.swift`, from `DatabaseSchema.swift`) and opens on the
short tutorial. It does so only where no `WOOZY_TODO_DB` is set and the engine has never run (no `state.json`), so it
never stands in for a database another tool is putting back.

## One list with Woozy Mail

Without Woozy Todo's engine, Woozy Mail's Tasks screen, Today list and Make task read and write this same database, so
the bar and Mail show one list (docs/TASKS-FILE.md). Both get the path from `TodoDatabase.defaultURL`, `WOOZY_TODO_DB`
included, and Mail makes the database by the same rule as the bar when the bar hasn't yet.

- A step added in Mail is a task in `this_week` with a `project_id`. It shows on the bar at its next refresh (the
  fingerprint of the database and its WAL changes on every write), except that a step waiting on an open task
  (`task_dependencies`) stays off the bar until that task is done, as the snapshot query already rules.
- What the bar adds or ticks shows in Mail's Tasks screen and Today list at Mail's next read, every few seconds. Mail's
  Today list is the bar's Today lane, worked out by the same `loadSnapshot` query.
- Done from Mail goes through the bar's completion path (`markDone`, open subtasks with it, the next repeat), so repeats
  and logs behave the same. Mail's writes are `ProjectStore` in WoozyTodoCore: one BEGIN IMMEDIATE transaction each,
  task_logs rows, and Undo from row images kept in memory.
- Two processes now write one file. Every connection waits up to 3 s for a lock (`busy_timeout`) and every write takes the
  write lock up front (`BEGIN IMMEDIATE`), so the two queue instead of failing; reads in Mail run in one read transaction.
  A database made here is WAL; one in rollback-journal mode is left in it and still works, with readers waiting out a
  commit. A lock held past 3 s is refused whole and said as "The task list is busy with another change."

## Storage

- Database: `~/.openclaw/workspace/woozy.db`. The folder name is historic and kept for compatibility with the engine.
  `WOOZY_TODO_DB` overrides it. No new tables: tasks, their logs, suggestions, projects and dependencies are existing
  tables. `PRAGMA busy_timeout=3000`.
- Home: `~/.woozy-todo/` (or `WOOZY_TODO_HOME`, or `<database>.home` beside a database copy). It holds the engine's
  `state.json`, the sticky journal in `sticky/`, and the panel's own small logs.

## Lanes

From `tasks` with status `todo` or `in_progress`:

- **Today:** tasks picked for Today (`section='today'`), plus any open task due today or overdue, unless it is blocked,
  waits on another open task, or was kept out of Today for the day. There is no limit and nothing is hidden behind
  "+N more"; a long Today scrolls with the add field in view. Order: overdue, due today, then picks.
- **Waiting:** `blocked_reason` set and not picked for Today.
- **Later:** everything else, collapsed with a count; dated rows first, soonest first.
- A task that waits on another open task (`task_dependencies`) is not listed at all until what it waits on is done,
  except when it was put in Today by hand or has been started.
- `is_focus` is never used.

## Writes

Only on an explicit click or key press, each in one transaction with a `task_logs` row.

- **Add:** Return adds to Today, unless the task is due on a later date (then Later, `section='this_week'`);
  Command-Return always adds to Today; Add to Later always uses Later. `context='woozy-todo'`.
- **Duplicates:** an add is refused when an open task's title matches after lowercasing, dropping punctuation and
  collapsing spaces. A near match also counts when both titles are 10 or more characters, have the same number of words,
  every number matches, and each pair of words of 5 or more letters is within one edit (shorter words exactly). Cases:
  `Tests/fixtures/duplicate-cases.json`.
- **Complete:** `status='done'`, `completed_at`, `completed_by='woozy-todo'`. Undo puts it back.
- **Moving** in or out of Today changes `section` only. Moving a due task out of Today logs `kept_out_of_today` (undone
  by `returned_to_today`); the latest such row in the day decides.

## Dates and repeats from typed text

`parseDueText` (`DueDates.swift`) is the only free-text date reader. A date phrase counts at the end of the text or after
"due" or "by", and is removed from the title; anything unsure stays as typed. The field shows what it understood before
saving, with "Keep as typed". Where Apple Intelligence is available, the on-device model proposes a tidier title and the
shape of a date ("tomorrow", "Friday"); `resolveSmartCapture` keeps the parser's date whenever it found one.

Repeats live in `tasks.recurring`: `daily`, `weekdays`, `every_N_days`, `weekly_<days>`, `every_N_weeks_<days>`,
`monthly_<D>`, `monthly_last`, `every_N_months_<D>`, `yearly_<MM>_<DD>`. A repeating task always has a due date.
Completing one inserts exactly one successor in the same transaction, due on the first date the rule allows after the
later of the finished due date and today (`Tests/fixtures/recurrence-cases.json`). Undoing the completion skips that
successor if nothing has touched it. Misspellings of date and repeat words (such as "tommorow") are read within a small
edit distance, never for real words that sit near a keyword (`TextMatching.swift`).

## Subtasks

`tasks.parent_id`, one level only. Drag a task onto another, or Tab to nest under the row above and Shift-Tab to undo.
A subtask sits under its parent wherever the parent is shown. Ticking a parent with open subtasks completes them all in
one transaction, and Undo restores every one. A subtask whose parent isn't open shows as an ordinary task.

## Sticky note

One plain-text file per day in `<home>/sticky/YYYY-MM-DD.md`, written atomically under `<home>/sticky.lock`. A day
starts at 4 am. Today's note is editable; past days are read-only. A task's own sticky is its newest `task_logs` row with
`action='sticky'`. Nothing about a sticky changes a task.

## Time zone

Days, due dates and "today" are worked out in Sydney time (`TodoDatabase.timeZone`), the zone Woozy Todo's engine writes
due dates in. Woozy Mail itself follows the Mac's time zone (`LocalTime`).

## Running it by hand

Never point a dev build or a test at the real database. A test instance with `WOOZY_TODO_DB` set gets its own lock, its
own defaults domain (`com.woozy.todo-panel.dev`, or `WOOZY_TODO_DEFAULTS_SUITE`), and never starts the engine or stands
down for a stand-alone install:

```sh
swift build --product WoozyTodo
T=$(mktemp -d); WOOZY_TODO_DB=$T/woozy.db WOOZY_TODO_HOME=$T WOOZY_TODO_DEFAULTS_SUITE=todo.test.$$ WOOZY_TODO_TEST_HOTKEY=1 .build/debug/WoozyTodo
```

`WOOZY_TODO_TEST_HOTKEY=1` uses Control-Option-Shift-K instead of Option-Space. To draw a screen without running the app:

```sh
.build/debug/WoozyTodo --snapshot out.png --state panel-free-now --sample      # add --dark; --state all writes every case
```

The `no-engine-first-run`, `no-engine-pill-welcome`, `no-engine-list` and `no-engine-row-hover` cases draw it as it looks without the engine.
