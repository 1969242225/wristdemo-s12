CREATE TABLE tasks (
 id TEXT PRIMARY KEY, title TEXT NOT NULL, query TEXT NOT NULL,
 local_time TEXT NOT NULL, zone TEXT NOT NULL, enabled INTEGER NOT NULL DEFAULT 0,
 use_model INTEGER NOT NULL DEFAULT 0, next_run INTEGER NOT NULL,
 run_id TEXT, lease_until INTEGER, last_status TEXT NOT NULL DEFAULT 'never'
);
CREATE INDEX tasks_due ON tasks(enabled, next_run) WHERE run_id IS NULL;
CREATE TABLE inbox (
 id TEXT PRIMARY KEY, task_id TEXT NOT NULL, title TEXT NOT NULL,
 created_at INTEGER NOT NULL, status TEXT NOT NULL, content TEXT NOT NULL,
 read_flag INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX inbox_created ON inbox(created_at DESC);
