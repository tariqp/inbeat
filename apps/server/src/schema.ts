/**
 * Works on SQLite and Postgres. Times are Unix milliseconds.
 * Tokens and codes are stored only as SHA-256 hashes.
 */
export const SCHEMA = `
CREATE TABLE IF NOT EXISTS users (
  id TEXT PRIMARY KEY,
  provider TEXT NOT NULL,
  subject TEXT NOT NULL,
  email TEXT,
  timezone TEXT NOT NULL DEFAULT 'UTC',
  allow_send INTEGER NOT NULL DEFAULT 1,
  synced_at BIGINT,
  created_at BIGINT NOT NULL,
  UNIQUE (provider, subject)
);

-- One row per reading, workout or stretch of sleep. data is JSON, for workouts and sleep
CREATE TABLE IF NOT EXISTS samples (
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  id TEXT NOT NULL,
  kind TEXT NOT NULL,
  start_at BIGINT NOT NULL,
  end_at BIGINT NOT NULL,
  value REAL,
  data TEXT,
  PRIMARY KEY (user_id, id)
);
CREATE INDEX IF NOT EXISTS samples_by_time ON samples (user_id, kind, start_at);

-- Heart rate has about a thousand readings a day, so an hour is packed into one row.
-- readings is a JSON list, second of the hour then bpm, repeated
CREATE TABLE IF NOT EXISTS heart_rate_hours (
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  start_at BIGINT NOT NULL,
  n INTEGER NOT NULL,
  total REAL NOT NULL,
  low REAL NOT NULL,
  high REAL NOT NULL,
  readings TEXT NOT NULL,
  PRIMARY KEY (user_id, start_at)
);
CREATE INDEX IF NOT EXISTS heart_rate_by_age ON heart_rate_hours (start_at);

-- Proof of consent: every choice the user made, with the words they were shown. Rows are only ever added.
-- action is shared (detail is the whole choice, so turning something off is a new row), agent_approved or agent_removed
CREATE TABLE IF NOT EXISTS consents (
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  at BIGINT NOT NULL,
  action TEXT NOT NULL,
  detail TEXT NOT NULL,
  text TEXT
);
CREATE INDEX IF NOT EXISTS consents_by_user ON consents (user_id, at);

-- Workouts sent by agents. status is waiting, on_watch, failed or removing
CREATE TABLE IF NOT EXISTS planned_workouts (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  agent TEXT NOT NULL,
  date TEXT NOT NULL,
  plan TEXT NOT NULL,
  status TEXT NOT NULL DEFAULT 'waiting',
  error TEXT,
  created_at BIGINT NOT NULL
);
CREATE INDEX IF NOT EXISTS planned_by_user ON planned_workouts (user_id, date);

CREATE TABLE IF NOT EXISTS oauth_clients (
  id TEXT PRIMARY KEY,
  info TEXT NOT NULL,
  created_at BIGINT NOT NULL
);

-- An agent the user has approved. Deleting it revokes its tokens
CREATE TABLE IF NOT EXISTS agents (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  client_id TEXT NOT NULL REFERENCES oauth_clients(id) ON DELETE CASCADE,
  name TEXT NOT NULL,
  scopes TEXT NOT NULL,
  last_action TEXT,
  last_used_at BIGINT,
  created_at BIGINT NOT NULL
);
CREATE INDEX IF NOT EXISTS agents_by_user ON agents (user_id);
CREATE INDEX IF NOT EXISTS agents_by_client ON agents (client_id);

-- kind is app (the iPhone app), access or refresh
CREATE TABLE IF NOT EXISTS tokens (
  hash TEXT PRIMARY KEY,
  kind TEXT NOT NULL,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  agent_id TEXT REFERENCES agents(id) ON DELETE CASCADE,
  expires_at BIGINT NOT NULL
);
CREATE INDEX IF NOT EXISTS tokens_by_user ON tokens (user_id);
CREATE INDEX IF NOT EXISTS tokens_by_agent ON tokens (agent_id);

-- Short-lived state, such as sign-ins in progress and one-time codes
CREATE TABLE IF NOT EXISTS pending (
  hash TEXT PRIMARY KEY,
  kind TEXT NOT NULL,
  data TEXT NOT NULL,
  expires_at BIGINT NOT NULL
);
`;
