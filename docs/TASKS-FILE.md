<!-- The tasks.json format: where the built-in store keeps projects, steps and loose tasks when Woozy Todo isn't installed, and how a person or a coding agent can read and edit it safely. -->
# tasks.json

When Woozy Todo's engine (`woozyctl`) isn't on the Mac, the Tasks screen and the Today list keep everything in one file:
`~/.woozy-mail/tasks.json` (or `$WOOZY_MAIL_HOME/tasks.json`). With `woozyctl` installed this file is not used at all.

It is plain JSON, pretty-printed with sorted keys, so people and coding agents can read and edit it. The app checks the
file's date and size on every read (the Tasks screen reads every few seconds while it is open), so an edit shows up on its
own. The app writes the whole file at once (write to a temporary file, then swap), and only when something changed.

## Example

```json
{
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
  "tasks" : [
    { "after" : [], "id" : 5, "idea" : false, "sort_order" : 0, "status" : "todo", "title" : "Water the plants" }
  ],
  "version" : 1
}
```

(The app writes each step over several lines; the example is squeezed to fit.)

## Keys

Top level
- `version`: 1. A file with a higher number is left alone.
- `projects`: list of projects.
- `tasks`: tasks in no project. The open ones are the Today list and the "Not in a project" list.

A project
- `id`: whole number, unique among projects.
- `name`: unique (the app refuses a second "Robot arm", ignoring case).
- `status`: `active`, `on_hold`, `done` or `archived`. Default `active`.
- `icon`: an SF Symbol name, optional. `color`: `"#RRGGBB"`, optional.
- `steps`: the project's tasks. A task belongs to the project it is listed under.

A step (or a loose task)
- `id`: whole number, unique among **all** tasks, in every project and in `tasks`.
- `title`: text.
- `status`: `todo`, `in_progress`, `done` or `skipped`. Default `todo`.
- `after`: ids this step waits on. They may be in another project or in `tasks`. Default `[]`.
- `idea`: `true` keeps it in the project's Ideas, off the tree. Default `false`.
- `sort_order`: order within its list, smallest first. Default `0`.
- Optional: `priority` (`low`, `medium`, `high`; default `medium`), `due_date` (`"2026-12-18"`), `due_time` (`"17:00"`).

The tree works out the rest by itself: the goal, the lanes, what can start and where "You are here" goes.

## Editing by hand or by an agent

- **Add a step**: add an object to the project's `steps` with a new `id` (highest id in the file + 1), a `title`, and
  `after` listing the ids it waits on. `id` may be left out: the app gives it the next free number and writes it on its
  next save, but then nothing else can name it in `after` until it has one.
- **Mark a step done**: set its `"status"` to `"done"`. Use `"in_progress"` for the one being worked on now.
- **Move a task** to another project: cut its object from one `steps` list (or `tasks`) and paste it into another.
- **Never** delete a task to finish it; mark it done. Don't make loops in `after` (the app refuses them, and the tree
  ignores any it finds in the file).
- Keys the app doesn't know (say `"notes"`) are kept as they are when the app saves.
- Missing optional keys get the defaults above.

If the file can't be read (broken JSON, a status word the app doesn't know, two tasks with the same id, a wrong type),
the app **does not touch it**: the Tasks screen says what is wrong and where the file is, and every change is refused
until it is fixed. Guessing would change data, so the app doesn't guess.

## Undo

Each change made in the app has an id, and Undo puts back exactly what that change touched. The last 50 changes are kept
in memory only, so a change from before the app last started can't be undone. Undo refuses when anything it would put
back has changed since, including by an edit to the file.
