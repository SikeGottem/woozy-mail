// The empty database layout, the same text as the Woozy Todo engine's schema.sql (apart from the default assignee), so the app can make its own database on a new Mac. A test compares the two when the engine is present.
public enum DatabaseSchema {
    public static let sql = #"""
-- Empty database structure for Woozy Todo: only the tables the panel, engine and triage use. The app and the engine load this when a Mac has no database yet.
CREATE TABLE automation_intake (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    source TEXT NOT NULL,
    external_id TEXT NOT NULL,
    thread_id TEXT,
    kind TEXT NOT NULL,
    title TEXT NOT NULL,
    sender TEXT,
    occurred_at TEXT,
    calendar_name TEXT,
    labels_json TEXT NOT NULL DEFAULT '[]',
    priority INTEGER NOT NULL DEFAULT 0,
    classification TEXT NOT NULL DEFAULT 'reference',
    reason TEXT NOT NULL DEFAULT '',
    state TEXT NOT NULL DEFAULT 'new' CHECK (state IN ('new', 'reviewed', 'promoted', 'dismissed')),
    first_seen_at TEXT NOT NULL,
    last_seen_at TEXT NOT NULL, is_current INTEGER NOT NULL DEFAULT 1 CHECK (is_current IN (0, 1)), alerted_at TEXT, linked_task_id INTEGER, linked_job_id INTEGER,
    UNIQUE(source, external_id)
);
CREATE TABLE deadlines (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      title TEXT NOT NULL,
      project_id INTEGER REFERENCES projects(id),
      due_date TEXT NOT NULL,
      weight REAL, -- percentage of grade (e.g. 40.0)
      status TEXT NOT NULL DEFAULT 'upcoming', -- upcoming | submitted | graded
      grade TEXT, -- actual grade if known
      notes TEXT,
      created_at TEXT DEFAULT (datetime('now'))
    );
CREATE TABLE milestones (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  name TEXT NOT NULL,
  project_id INTEGER NOT NULL REFERENCES projects(id) ON DELETE CASCADE,
  target_date TEXT,
  status TEXT NOT NULL DEFAULT 'open',
  sort_order INTEGER DEFAULT 0,
  description TEXT,
  completed_at TEXT,
  created_at TEXT DEFAULT (datetime('now')),
  updated_at TEXT DEFAULT (datetime('now')),
  UNIQUE(project_id, name)
);
CREATE TABLE people (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  name TEXT NOT NULL,
  notes TEXT,
  tags TEXT,
  context TEXT,
  created_at TEXT DEFAULT (datetime('now')),
  updated_at TEXT DEFAULT (datetime('now'))
);
CREATE TABLE projects (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      name TEXT NOT NULL UNIQUE,
      type TEXT NOT NULL DEFAULT 'freelance', -- freelance | uni | personal | product
      color TEXT NOT NULL DEFAULT '#3b82f6',
      icon TEXT,
      status TEXT NOT NULL DEFAULT 'active', -- active | on_hold | archived | done
      client_name TEXT,
      total_value REAL, -- contract value in dollars
      paid REAL DEFAULT 0,
      notes TEXT,
      created_at TEXT DEFAULT (datetime('now')),
      updated_at TEXT DEFAULT (datetime('now'))
    );
CREATE TABLE settings (key TEXT PRIMARY KEY, value TEXT);
CREATE TABLE task_dependencies (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    task_id INTEGER NOT NULL REFERENCES tasks(id) ON DELETE CASCADE,
    dependency_task_id INTEGER NOT NULL REFERENCES tasks(id) ON DELETE CASCADE,
    created_at TEXT DEFAULT (datetime('now')),
    UNIQUE(task_id, dependency_task_id)
  );
CREATE TABLE task_logs (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      task_id INTEGER NOT NULL REFERENCES tasks(id),
      action TEXT NOT NULL,
      from_status TEXT,
      to_status TEXT,
      minutes INTEGER,
      note TEXT,
      created_at TEXT DEFAULT (datetime('now'))
    );
CREATE TABLE tasks (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      title TEXT NOT NULL,
      description TEXT,
      project_id INTEGER REFERENCES projects(id),
      status TEXT NOT NULL DEFAULT 'todo', -- todo | in_progress | done | skipped
      priority TEXT NOT NULL DEFAULT 'medium', -- critical | high | medium | low
      due_date TEXT, -- ISO date
      due_time TEXT, -- HH:MM if specific time
      estimated_minutes INTEGER,
      completed_at TEXT,
      recurring TEXT, -- weekly_mon | weekly_wed | weekly_fri | null
      section TEXT, -- 'this_week' | 'upcoming' | 'someday'
      sort_order INTEGER DEFAULT 0,
      created_at TEXT DEFAULT (datetime('now')),
      updated_at TEXT DEFAULT (datetime('now'))
    , category TEXT, energy_required TEXT DEFAULT 'medium', parent_id INTEGER REFERENCES tasks(id), blocked_reason TEXT, actual_minutes INTEGER, context TEXT, completed_by TEXT, is_focus INTEGER DEFAULT 0, assigned_to TEXT DEFAULT 'me', delegated_to TEXT, delegate_status TEXT, delegate_notes TEXT, difficulty_score INTEGER, difficulty_override INTEGER, milestone_id INTEGER REFERENCES milestones(id) ON DELETE SET NULL);
CREATE INDEX idx_automation_intake_linked ON automation_intake(source, linked_task_id);
CREATE INDEX idx_automation_intake_queue
ON automation_intake(state, priority DESC, occurred_at DESC);
CREATE INDEX idx_deadlines_due ON deadlines(due_date);
CREATE INDEX idx_milestones_project ON milestones(project_id);
CREATE INDEX idx_milestones_status ON milestones(status);
CREATE INDEX idx_people_name ON people(name);
CREATE INDEX idx_task_deps_dep ON task_dependencies(dependency_task_id);
CREATE INDEX idx_task_deps_task ON task_dependencies(task_id);
CREATE INDEX idx_task_logs_action_task ON task_logs(action, task_id, id);
CREATE INDEX idx_task_logs_date ON task_logs(created_at);
CREATE INDEX idx_task_logs_task ON task_logs(task_id);
CREATE INDEX idx_tasks_due ON tasks(due_date);
CREATE INDEX idx_tasks_milestone ON tasks(milestone_id);
CREATE INDEX idx_tasks_parent ON tasks(parent_id);
CREATE INDEX idx_tasks_project ON tasks(project_id);
CREATE INDEX idx_tasks_status ON tasks(status);
CREATE INDEX idx_tasks_status_completed ON tasks(status, completed_at);
"""#

    /// Additive indexes applied idempotently when opening an existing database for writes.
    static let performanceIndexes: [(name: String, sql: String)] = [
        ("idx_automation_intake_linked",
         "CREATE INDEX IF NOT EXISTS idx_automation_intake_linked ON automation_intake(source, linked_task_id)"),
        ("idx_task_logs_action_task",
         "CREATE INDEX IF NOT EXISTS idx_task_logs_action_task ON task_logs(action, task_id, id)"),
        ("idx_tasks_status_completed",
         "CREATE INDEX IF NOT EXISTS idx_tasks_status_completed ON tasks(status, completed_at)"),
        ("idx_tasks_parent",
         "CREATE INDEX IF NOT EXISTS idx_tasks_parent ON tasks(parent_id)"),
    ]
}
