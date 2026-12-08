<!-- Where Woozy Mail keeps projects and tasks without Woozy Todo's engine (the database shared with the to-do bar), the one-time move from the old tasks.json, the read-only tasks-export.json for agents, and what a safe agent write path could look like. -->
# Tasks without Woozy Todo's engine: the database, the old tasks.json, and the export

## The store is the to-do bar's database

When Woozy Todo's engine (`woozyctl`) isn't on the Mac, the Tasks screen, the Today list and an email's Make task keep
everything in the same SQLite database the to-do bar uses: `~/.openclaw/workspace/woozy.db` (or `$WOOZY_TODO_DB`). Both
apps get that path from one function, `TodoDatabase.defaultURL`. So the bar and the Tasks screen show one list: a step
added in Mail is on the bar at its next refresh (unless it waits on an open step, see docs/TODO-PANEL.md, One list), and
a task added or ticked in the bar is in Mail's Tasks screen and Today list at Mail's next read, every few seconds.

With `woozyctl` installed none of this is used: Mail goes through the engine exactly as before.

Mail makes the database if the bar hasn't yet, by the bar's own rule (no `WOOZY_TODO_DB` set, and the engine has never
run here). Every change is one transaction with a `task_logs` row for each task it touches, and Undo works for the last
50 changes made in Mail since it started (kept in memory). The code is `ProjectStore` in WoozyTodoCore and
`DatabaseProjects` in WoozyMailTodo.

## The old tasks.json is moved in once

Before this, Woozy Mail kept its own `~/.woozy-mail/tasks.json` (or `$WOOZY_MAIL_HOME/tasks.json`). The first time Mail
opens the database it moves that file in:

- Everything is added in one transaction: projects (name, icon, colour, status), steps and loose tasks (title, status,
  priority, due date and time, order, idea), and what each waits on. Ids are new; the map from old to new ids is kept in
  the database's `settings` table under `woozy_mail.tasks_json_imported`, with when it happened.
- Keys the database has no column for (an email's `"link"` and `"from"`, `"notes"`, anything else) are written into the
  task's description under "Kept from tasks.json:"; a project's go into its notes, and top-level ones into the record.
  Nothing is dropped. A link to a task that wasn't in the file, a link to itself, or one that closes a loop is left out
  and said in the task's description.
- Open tasks in no project go into Today, which is where the Today list showed them. Done tasks keep no completion time,
  so they don't count as done today.
- It only ever adds. Whatever the bar already holds stays as it is; a project whose name is taken comes in as
  "Robot arm (from tasks.json)".
- Then the file is renamed `tasks.imported-<date>.json` (with `-2`, `-3` if that name is taken). It is never deleted.
- It runs once. The record in the database stops it running again, even if a `tasks.json` appears later; that one is
  left where it is, and the app says it isn't read.
- A `tasks.json` that can't be read (broken JSON, a missing id, a status word the app doesn't know, two tasks with one
  id) is left exactly as it is, nothing is moved, and the app says why in one sentence. The Tasks screen works on the
  database meanwhile, and a fixed file comes in on a later launch.

## The read-only export: tasks-export.json

Agents were told they could read the roadmap as JSON. They still can: `~/.woozy-mail/tasks-export.json` is written on
launch and after every change made in Mail (written whole to a temporary file, then swapped in, so a reader never sees
half of it). It has the shape tasks.json had, plus `"read_only": true` and a `"note"` saying edits are not read back.
A task's description, when it has one, is under `"description"`. Ids are the database's.

Changes made in the bar alone show in the export after Mail's next change or launch, not at once.

```json
{
  "note" : "Read only. Woozy Mail writes this copy of your task list on launch and after each change made in it. Edits here are not read back: change tasks in Woozy Mail or the to-do bar.",
  "projects" : [
    {
      "color" : "#0070E0",
      "icon" : "cpu",
      "id" : 1,
      "name" : "Robot arm",
      "status" : "active",
      "steps" : [
        { "after" : [], "id" : 1, "idea" : false, "sort_order" : 0, "status" : "done", "title" : "Pick the servos" },
        { "after" : [1], "id" : 2, "idea" : false, "sort_order" : 1, "status" : "in_progress", "title" : "Order parts" },
        { "after" : [2], "due_date" : "2026-12-18", "id" : 3, "idea" : false, "sort_order" : 2, "status" : "todo", "title" : "First reach test" },
        { "after" : [], "id" : 4, "idea" : true, "sort_order" : 3, "status" : "todo", "title" : "Mount a camera" }
      ]
    }
  ],
  "read_only" : true,
  "tasks" : [
    { "after" : [], "id" : 5, "idea" : false, "sort_order" : 0, "status" : "todo", "title" : "Water the plants" }
  ],
  "version" : 1
}
```

(The app writes each step over several lines; the example is squeezed to fit.)

### Keys

Top level: `version` (1), `read_only` (true), `note`, `projects`, and `tasks` (tasks in no project, done ones included).

A project: `id`, `name`, `status` (`active`, `on_hold`, `done`, `archived`), `icon` (an SF Symbol name), `color`
(`"#RRGGBB"`), and `steps`, its tasks in order.

A step or loose task: `id`, `title`, `status` (`todo`, `in_progress`, `done`, `skipped`), `after` (ids it waits on, in
any project), `idea` (in the project's Ideas, off the tree), `sort_order`, and when set `priority` (left out when
`medium`), `due_date`, `due_time`, `description`.

## Editing by hand or by an agent is no longer read back

This is a step back for agents. Before, an agent could add a step or mark one done by editing tasks.json, and the app
picked it up. Now the export is a copy: an edit to it is overwritten at the next change and never reaches the list.
The only ways to change tasks are Woozy Mail, the to-do bar, and Woozy Todo's engine where it is installed.

### What a safe write path could be (not built)

Writing the database directly from an agent would skip the rules (no loops, unique names), the logs and Undo. A safer
shape, sketched here only:

- A small command, `woozy-mail tasks <verb> --json`, with the same verbs the Tasks screen uses (`add-step`,
  `set-status`, `add-dependency`, `move`, `rename`, `undo`), each going through `ProjectStore`, so every change is one
  transaction, logged, loop-checked and answered with a change id or a plain refusal.
- Or an inbox folder: the agent drops `~/.woozy-mail/tasks-requests/<id>.json` naming one verb, and Mail applies it on its
  next read, writes the result next to it (`<id>.result.json`), and never applies the same request twice.
- Either way: nothing that marks a task done without saying who asked, and a change log the person can undo from.

## Undo

Each change made in Mail has an id, and Undo puts back exactly what that change touched: every task row, project row and
link set, as they were. It refuses when any of it has changed since, in Mail, the bar or anywhere else, and a task the
change made is taken back out only if nothing else has used it (a repeat a completion put in place is marked skipped
instead, as the bar's own undo does). The last 50 changes are kept in memory only, so a change from before Mail last
started can't be undone. Moving tasks.json in is not undoable; the renamed file is the way back.
