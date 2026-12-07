<!-- Build spec for the Tasks screen: project trees, table and board views, project management, AI ordering, and the engine commands behind them. -->
# Tasks screen spec (2026-12-01)

The owner's request: "a notion like system (where database can be viewed in diff ways) ... add a tasks screen ... dependencies like a flow chart, and it shows me where im currently at ... the tree is dynamically evolving as the project evolves". He approved the Trunk design: "tree trunk is perfect". Later: "projects should also have icons or more visual things so its easier to quickly identify and move stuff in between. it should be easy to say something is a project or not and the projects entire status should be able to be changed. ai should be good at creating the task order and stuff like sorting". Later (2026-12-07) he picked a left-to-right workflow graph over the Trunk: "it allows for subtasks or like multi-tasks like stages ... the spacing of this is a lot better", keeping what the tree does; the Tree view is now that flow.

**The look and behaviour are `prototype/projects-prototype.html`.** Open it. Match it in SwiftUI using `docs/DESIGN.md` tokens and controls (`MailButton`, `TextButton`, `Segmented`, `IconButton`, `Chip`, `LineField`, `FloatingCard`, `SectionHeader`, `InfoCard`, `EmptyState`, `ProgressDot`, `Radius`, `Space`, `Height`, `TypeStyle`, `MailInk`). No new colours, no raw numbers for radius, type or spacing.

## Data: Woozy Todo's database, through its engine only
Canonical store is `~/.openclaw/workspace/woozy.db`. The mail app never opens it: every read and write goes through `woozyctl --json` (`~/Developer/woozy-todo/engine/woozyctl`), run with an argument array via `CommandRunning`. Existing tables already hold everything:
- `projects(id, name UNIQUE, type, color '#RRGGBB', icon, status active|on_hold|archived|done, notes, ...)`. `icon` holds an SF Symbol name.
- `tasks(..., project_id, status todo|in_progress|done|skipped, section today|this_week|upcoming|someday, sort_order, parent_id, ...)`.
- `task_dependencies(task_id, dependency_task_id)`: task_id waits on dependency_task_id.
No new tables. An **idea** is an open task in a project with `section='someday'`.

### New engine commands (woozy-todo repo, `engine/`)
All print JSON with `--json`. Every write: transactional, one `task_logs` row per task touched, one `changes.jsonl` entry so `woozyctl undo-change <id>` reverses it fully, and returns `{"ok": true, "change_id": "...", ...}`. Refusals exit non-zero with `{"ok": false, "error": "plain sentence"}` like existing commands.

| Command | Result |
|---|---|
| `list-projects [--include-archived]` | `{"projects": [{"id","name","icon","color","status","type","open_count","done_count","now_title","can_start_count"}]}`; active first, then on_hold, done, archived; by name within. |
| `get-project --id N` | `{"project": {...as above}, "steps": [{"id","title","status","priority","due_date","due_time","sort_order","after": [ids],"is_idea","project_id"}]}`. All the project's tasks including done and skipped. `after` lists ids of tasks that exist, including ones outside the project; those appear once each in `"external": [{"id","title","status","project_name"}]` (project_name null when in no project). |
| `list-loose` | `{"steps": [...]}` open tasks with no project, same shape. |
| `create-project --name X [--icon S] [--color #hex] [--type personal] [--from-task N]` | `{"ok","change_id","project": {...}}`. Name must be unique (refuse otherwise). `--from-task`: the new project takes the task's title as name unless `--name` given; the task's open subtasks (parent_id=N) get project_id and parent_id cleared, each subtask gets a dependency so the original task waits on all of them, and the original task joins the project as its goal. |
| `update-project --id N [--name] [--icon] [--color] [--status]` | Only given fields change. Status is the whole project: `on_hold`, `done` and `archived` projects' tasks are not offered as picks or "what's next" and stay out of Today unless picked by hand; their tasks are not completed or changed. `done` does not complete any task. |
| `dissolve-project --id N` | Open tasks get project_id NULL (dependencies kept), project status `archived`. Undo restores both. |
| `add-step --title T [--project-id N] [--after id ...] [--idea]` | Like `add-task` (same title cleaning, `section=this_week`, or `someday` with `--idea`) plus project and dependencies. `{"ok","change_id","task": {"id","title"}}`. |
| `move-task --id N (--project-id M | --no-project)` | Dependencies to tasks left behind are kept. |
| `add-dependency --task A --after B` | Refuses self links, unknown ids, and anything that makes a cycle ("That would make a loop: B already waits on A."). Idempotent. |
| `remove-dependency --task A --after B` | |
| `set-idea --id N (--on | --off)` | someday vs this_week. |
| `reorder --ids 4,1,7` | sort_order 0..n in that order. |
| `apply-plan --json-input -` | stdin `{"add": [[task, after]], "remove": [[task, after]], "order": [ids]}`; all checked (no cycles after the whole change) then written in one transaction and ONE change id. |
Existing commands still used: `update-task` (title, status in_progress/todo), `complete-task`, `undo-change`.

Tests live in `engine/tests/test_projects.py`, hermetic like the others (temp DB via the existing helpers), covering every command, cycle refusal, undo of each write, from-task conversion, and that on_hold projects' tasks leave the picks.

## Swift layers (woozy-mail)
Shared types are fixed in `Sources/WoozyMailCore/Projects.swift` (written first; change only if impossible, and say so). `ProposedStep.after` in `proposeSteps` results means indexes into the returned array; in `PlanProposal.newSteps` it means existing task ids.

- **Bridge** `Sources/WoozyMailTodo/WoozyProjects.swift`: `extension WoozyTodoBridge: ProjectSource` mapping each method to the commands above (reuse the bridge's `call`). Arguments as `--flag=value`, titles after `--` where the parser allows. Tests with a fake `CommandRunning` in `Tests/WoozyMailTodoTests/WoozyProjectsTests.swift`.
- **AI** `Sources/WoozyMailLocal/ProjectPlanner.swift`: `LocalProjectPlanner: ProjectPlanning` on FoundationModels (`@Generable` fields, greedy sampling). The model refers to steps by short index numbers it is given, never by free text; Swift maps them back to ids. Validation drops unknown indexes, self links, any link that creates a cycle, links to done steps' reverse, and caps new steps at 3 (order) or 12 (proposeSteps). Prompt in plain words: a step waits on another only when it truly cannot start before it; prefer parallel lines where work is independent; the order puts what unblocks the most first. Tests with a fake model in `Tests/WoozyMailLocalTests/ProjectPlannerTests.swift` (validation logic must be testable without the real model: put it in a pure function). Unavailable model: `isAvailable` false and the UI hides the AI buttons.
- **Layout** `Sources/WoozyMailCore/FlowLayout.swift` and `FlowGeometry.swift` (words in `StepWords.swift`): pure functions from `[ProjectStep]` (non-idea, not skipped) to a left-to-right flow. Rules: the goal is the open sink step with the longest chain behind it (ties: highest sort_order); if all done, the last done sink. A step's column is its longest-path depth (status never counts), so column 0 waits on nothing in the project. Steps in one column with exactly the same prerequisites and exactly the same dependents (at least one link, never the goal) are one stage card. A task outside the project that a step waits on is an outside card in the column before that step (when that would be before column 0, every step moves one column right). Back edges from cycles already in the data are ignored (deterministically, by id); a link another path implies is not drawn (`impliedLinks`). A link that skips columns gets a pass-through slot in each column between. The order in each column is from the links alone (barycentre sweeps, fewest crossings kept, sort order on ties). `FlowGeometry` places it at a sheet width: card frames, ports, each column lined up with what it joins (isotonic placement, then small jogs and passing links straightened), and every wire as a right-angled polyline through its own channel in the gap between columns; wires that share a target or a source share a bus. A step "can start" when open, not in progress, and every `after` is done. Deterministic. Tests in `Tests/WoozyMailCoreTests/FlowLayoutTests.swift`: chain, fork-join and stages, the 16-step Arm build in three states and three widths, a skip-column link, outside cards, a cycle in the data, empty, all done, stability across status changes, and that no wire passes through a card, runs along an unrelated wire, or ends on one.
- **Model** `Sources/WoozyMail/ProjectsModel.swift`: `@MainActor @Observable final class ProjectsModel` holding projects, the open project's detail, loose tasks, selected view (tree, table, board), table filters/group/sort, the step card selection, AI proposal preview state, and every write as optimistic-then-confirm with Undo toasts (same pattern as `TasksModel`). Refreshes after each write and on `refresh()`. Tests in `Tests/WoozyMailAppTests/ProjectsModelTests.swift` with a fake `ProjectSource` and fake `ProjectPlanning`.
- **Views** (each owns its own files):
  - Tree: `Sources/WoozyMail/ProjectTreeView.swift` (+ `ProjectStepCard.swift`): the flow (it replaced the Trunk at the owner's request, after the GitHub Actions workflow graph): cards in columns left to right, stages, outside cards, solid wires with ports (green once done), the step in progress raised and pulsing, can-start marks in accent, no line across the flow (the header line says where it's at), Ideas section with drag onto a step to place it (adds the dependency and clears idea), click a step for the floating card (Where, After with add/remove, Unlocks, Due; Done / Add after / Add beside / Delete->here "Remove from project" since nothing is deleted). "Sort with AI" (TextButton accent, hidden when unavailable) shows the proposal as a preview over the flow: new links as accent wires, links taken away as faded wires, the reason in an InfoCard, Apply (primary) and Cancel.
  - Table and board: `Sources/WoozyMail/ProjectTableView.swift`, `Sources/WoozyMail/ProjectBoardView.swift`: all tasks (projects and loose), Notion-like: filter (project, status), group by (project, status, none), sort (tree order, due, priority, title), hide done; status and project editable inline (MenuWord); board columns Doing now / Can start / Waiting / Done with drag between them (Done only via drop, which calls setStatus done: an explicit user action). Rows show the project icon tile.
  - Projects column and management: `Sources/WoozyMail/ProjectsColumn.swift`, `Sources/WoozyMail/ProjectIcon.swift`, `Sources/WoozyMail/ProjectSheet.swift`: the left column (Projects heading, each with an icon tile in its colour and the "where it's at" line, a status filter: Active, On hold, Done; "Not in a project" loose tasks), New project (name, icon picker of ~24 curated SF Symbols, colour from the calendar dot palette, optional goal sentence with "Plan it with AI" that fills steps from `proposeSteps` for review before creating), project menu (Rename, Icon and colour, Status: Active/On hold/Done/Archived, Not a project). On a loose task: "Make it a project" (createProject fromTask). Drag a loose task onto a project in the column to move it; drag a step onto another project too.
  - Wiring: the same agent adds `.tasks` to `AppModel.Mode` with ⌘3, the Segmented option "Tasks" in the title bar (CalendarView.swift's title bar switch, and wherever Mode is switched), RootView placement, Labels/`Verb` words, KeyHelp entries, `--demo` sample data (`Sources/WoozyMail/SampleProjects.swift` implementing ProjectSource in memory with the prototype's robot arm, Tidepool game, Fernhill rebrand, Site studio and the loose errands), and real wiring in `AppEnvironment.swift` (WoozyTodoBridge as ProjectSource, LocalProjectPlanner when available).

## One list (without the engine)
Without `woozyctl`, `TasksBackend` hands the screens `DatabaseProjects` (`Sources/WoozyMailTodo/DatabaseProjects.swift`),
which is ProjectSource, TaskListSource and TodoBridge on the to-do bar's own database through `ProjectStore`
(`Sources/WoozyTodoCore/ProjectStore.swift`). It keeps the rules in the table above, with the same refusal sentences:
unique names ignoring case, `--from-task` taking the task's open subtasks in as steps it waits on, self links and loops
refused ("That would make a loop: B already waits on A."), ideas as `section='someday'`, dissolve sending open tasks back
with their links, apply-plan checked whole and written as one change. Each write is one transaction with task_logs rows
and returns a change id; Undo restores exactly the rows that change touched and refuses if any changed since (last 50,
in memory). The old `tasks.json` store is gone: its file is moved into the database once (docs/TASKS-FILE.md). With
`woozyctl` installed everything above still goes through the engine, unchanged.

## Not in v1
Milestones (the `milestones` table) are left untouched.

## Words
Sentence case, prototype voice. Verbs: New project, Add step, Add after, Add beside, Sort with AI, Plan it with AI, Apply, Cancel, Make it a project, Not a project, Remove from project, Done, Undo. Status words: Doing now, Can start, Waiting, Done. Project status: Active, On hold, Done, Archived. Toasts under 60 characters ("Moved to Robot arm", "Robot arm on hold").

## Public repo
This repository is public. Sample data, tests, docs and comments use made-up names only: never the owner's real projects, clients, friends, course codes or tasks. Use the prototype's names (Robot arm, Tidepool game, Fernhill rebrand, Site studio, and its errands).

## Safety
Every write only from a click, drag or key press. AI proposals change nothing until Apply. Nothing deleted. Tests never touch the real database, `claude`, or real `woozyctl`.
