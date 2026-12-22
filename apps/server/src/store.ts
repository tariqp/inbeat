import { createHash, randomBytes, randomUUID } from 'node:crypto';
import type { OAuthClientInformationFull } from '@modelcontextprotocol/sdk/shared/auth.js';
import type { Db, Statement } from './db.ts';
import { type Kind, KINDS } from './kinds.ts';
import type { Plan } from './plan.ts';

const HOUR = 3_600_000;
const DAY = 24 * HOUR;
const APP_SESSION = 180 * DAY;

export const secret = () => randomBytes(32).toString('base64url');
export const sha256 = (text: string) => createHash('sha256').update(text).digest('hex');

export interface User {
  id: string;
  provider: string;
  email: string | null;
  timezone: string;
  allow_send: number;
  synced_at: number | null;
}
export interface Agent {
  id: string;
  user_id: string;
  client_id: string;
  name: string;
  scopes: string;
  last_action: string | null;
  last_used_at: number | null;
}
export interface Sample {
  id: string;
  kind: Kind;
  start: number;
  end: number;
  value?: number;
  data?: Record<string, unknown>;
}
export interface HeartRateHour {
  start: number;
  /** Second of the hour, bpm, second, bpm, … */
  readings: number[];
}
export interface HeartRate {
  from: number;
  to: number;
  hours: HeartRateHour[];
}
export interface Sync {
  timezone: string;
  samples: Sample[];
  deleted: string[];
  heart_rate?: HeartRate;
}
export interface Row {
  id: string;
  start_at: number;
  end_at: number;
  value: number | null;
  data: string | null;
}
export interface HourRow {
  start_at: number;
  n: number;
  total: number;
  low: number;
  high: number;
}
export interface PlannedWorkout {
  id: string;
  agent: string;
  status: string;
  error: string | null;
  plan: Plan;
}
type TokenKind = 'app' | 'access' | 'refresh';

/** Every query of the server. Anything about a user's data takes the user's id. */
export class Store {
  private db: Db;
  constructor(db: Db) {
    this.db = db;
  }
  private async one<T>(...statement: Statement): Promise<T | undefined> {
    return (await this.db.all<T>(...statement))[0];
  }

  // ---- Users ----

  user(id: string) {
    return this.one<User>('SELECT * FROM users WHERE id = ?', id);
  }
  findUser(provider: string, subject: string) {
    return this.one<User>('SELECT * FROM users WHERE provider = ? AND subject = ?', provider, subject);
  }
  /** Finds or creates the account. Returns undefined when the server is full. */
  async signIn(who: { provider: string; subject: string; email?: string }, maxUsers: number) {
    const existing = await this.findUser(who.provider, who.subject);
    if (existing) return existing;
    const users = await this.one<{ n: number }>('SELECT count(*) AS n FROM users');
    if (maxUsers > 0 && users!.n >= maxUsers) return undefined;
    await this.db.run(
      'INSERT INTO users (id, provider, subject, email, created_at) VALUES (?, ?, ?, ?, ?) ON CONFLICT DO NOTHING',
      randomUUID(), who.provider, who.subject, who.email ?? null, Date.now(),
    );
    return this.findUser(who.provider, who.subject);
  }
  setAllowSend(userId: string, allow: boolean) {
    return this.db.run('UPDATE users SET allow_send = ? WHERE id = ?', allow ? 1 : 0, userId);
  }
  deleteUser(userId: string) {
    return this.db.run('DELETE FROM users WHERE id = ?', userId);
  }

  // ---- Consent ----

  /** Records what the user agreed to and applies it: what is not in kinds is deleted. */
  share(userId: string, kinds: Kind[], allowSend: boolean, text: string) {
    return this.db.batch([
      this.consent(userId, 'shared', { kinds, allow_send: allowSend }, text),
      ['UPDATE users SET allow_send = ? WHERE id = ?', allowSend ? 1 : 0, userId],
      ...KINDS.filter((kind) => !kinds.includes(kind)).map((kind) => this.kindDeletion(userId, kind)),
    ]);
  }
  approveAgent(userId: string, detail: { client_id: string; name: string; returns_to: string; scopes: string[] }, text: string) {
    return this.db.run(...this.consent(userId, 'agent_approved', detail, text));
  }
  async hasShared(userId: string) {
    return !!(await this.one("SELECT 1 AS found FROM consents WHERE user_id = ? AND action = 'shared' LIMIT 1", userId));
  }
  private consent(userId: string, action: 'shared' | 'agent_approved' | 'agent_removed', detail: unknown, text: string | null): Statement {
    return ['INSERT INTO consents (user_id, at, action, detail, text) VALUES (?, ?, ?, ?, ?)', userId, Date.now(), action, JSON.stringify(detail), text];
  }

  // ---- Health data ----

  sync(userId: string, { timezone, samples, deleted, heart_rate }: Sync) {
    const work: Statement[] = [];
    for (const s of samples) {
      work.push([
        `INSERT INTO samples (user_id, id, kind, start_at, end_at, value, data) VALUES (?, ?, ?, ?, ?, ?, ?)
         ON CONFLICT (user_id, id) DO UPDATE SET kind = excluded.kind, start_at = excluded.start_at,
           end_at = excluded.end_at, value = excluded.value, data = excluded.data`,
        userId, s.id, s.kind, s.start, s.end, s.value ?? null, s.data ? JSON.stringify(s.data) : null,
      ]);
    }
    for (const id of deleted) work.push(['DELETE FROM samples WHERE user_id = ? AND id = ?', userId, id]);
    if (heart_rate) {
      // The phone sends whole hours, which replace what was there.
      work.push(['DELETE FROM heart_rate_hours WHERE user_id = ? AND start_at >= ? AND start_at < ?', userId, heart_rate.from, heart_rate.to]);
      for (const { start, readings } of heart_rate.hours) {
        const values = readings.filter((_, i) => i % 2 === 1);
        work.push([
          'INSERT INTO heart_rate_hours (user_id, start_at, n, total, low, high, readings) VALUES (?, ?, ?, ?, ?, ?, ?)',
          userId, start, values.length, values.reduce((a, b) => a + b, 0), Math.min(...values), Math.max(...values), JSON.stringify(readings),
        ]);
      }
    }
    work.push(['UPDATE users SET timezone = ?, synced_at = ? WHERE id = ?', timezone, Date.now(), userId]);
    return this.db.batch(work);
  }
  deleteKind(userId: string, kind: Kind) {
    return this.db.run(...this.kindDeletion(userId, kind));
  }
  private kindDeletion(userId: string, kind: Kind): Statement {
    return kind === 'heart_rate'
      ? ['DELETE FROM heart_rate_hours WHERE user_id = ?', userId]
      : ['DELETE FROM samples WHERE user_id = ? AND kind = ?', userId, kind];
  }
  async sharedKinds(userId: string) {
    type Shared = { kind: string; count: number; first: number | null; last: number };
    const [samples, heart] = await Promise.all([
      this.db.all<Shared>(
        'SELECT kind, count(*) AS count, min(start_at) AS first, max(start_at) AS last FROM samples WHERE user_id = ? GROUP BY kind ORDER BY kind', userId),
      this.one<Shared>(
        `SELECT 'heart_rate' AS kind, sum(n) AS count, min(start_at) AS first, max(start_at) AS last FROM heart_rate_hours WHERE user_id = ?`, userId),
    ]);
    return (heart?.first == null ? samples : [heart, ...samples]) as (Shared & { first: number })[];
  }
  /** Everything of one kind that starts in [start, end), oldest first. */
  samples(userId: string, kind: Kind, start: number, end: number) {
    return this.db.all<Row>(
      'SELECT id, start_at, end_at, value, data FROM samples WHERE user_id = ? AND kind = ? AND start_at >= ? AND start_at < ? ORDER BY start_at',
      userId, kind, start, end,
    );
  }
  workout(userId: string, id: string) {
    return this.one<Row>("SELECT id, start_at, end_at, value, data FROM samples WHERE user_id = ? AND id = ? AND kind = 'workout'", userId, id);
  }
  heartRateHours(userId: string, start: number, end: number) {
    return this.db.all<HourRow>(
      'SELECT start_at, n, total, low, high FROM heart_rate_hours WHERE user_id = ? AND start_at >= ? AND start_at < ? ORDER BY start_at',
      userId, start, end,
    );
  }
  async heartRate(userId: string, start: number, end: number) {
    const rows = await this.db.all<{ start_at: number; readings: string }>(
      'SELECT start_at, readings FROM heart_rate_hours WHERE user_id = ? AND start_at > ? AND start_at < ? ORDER BY start_at',
      userId, start - HOUR, end,
    );
    const found: { at: number; value: number }[] = [];
    for (const row of rows) {
      const readings = JSON.parse(row.readings) as number[];
      for (let i = 0; i < readings.length; i += 2) {
        const at = row.start_at + readings[i]! * 1000;
        if (at >= start && at < end) found.push({ at, value: readings[i + 1]! });
      }
    }
    return found;
  }

  // ---- Workouts from agents ----

  async plannedWorkouts(userId: string, fromDay = ''): Promise<PlannedWorkout[]> {
    const rows = await this.db.all<Omit<PlannedWorkout, 'plan'> & { plan: string }>(
      'SELECT id, agent, status, error, plan FROM planned_workouts WHERE user_id = ? AND date >= ? ORDER BY date, created_at', userId, fromDay);
    return rows.map((row) => ({ ...row, plan: JSON.parse(row.plan) }));
  }
  async planWorkout(userId: string, agent: string, plan: Plan) {
    const id = randomUUID();
    await this.db.run('INSERT INTO planned_workouts (id, user_id, agent, date, plan, created_at) VALUES (?, ?, ?, ?, ?, ?)',
      id, userId, agent, plan.date, JSON.stringify(plan), Date.now());
    return id;
  }
  /** A workout an agent has cancelled meanwhile stays cancelled. */
  setWorkoutStatus(userId: string, id: string, status: string, error: string | null) {
    return this.db.run("UPDATE planned_workouts SET status = ?, error = ? WHERE id = ? AND user_id = ? AND status <> 'removing'", status, error, id, userId);
  }
  cancelWorkout(userId: string, id: string) {
    return this.db.run("UPDATE planned_workouts SET status = 'removing' WHERE id = ? AND user_id = ?", id, userId);
  }
  deleteWorkout(userId: string, id: string) {
    return this.db.run('DELETE FROM planned_workouts WHERE id = ? AND user_id = ?', id, userId);
  }

  // ---- Agents ----

  async client(id: string): Promise<OAuthClientInformationFull | undefined> {
    const row = await this.one<{ info: string }>('SELECT info FROM oauth_clients WHERE id = ?', id);
    return row && JSON.parse(row.info);
  }
  addClient(info: OAuthClientInformationFull) {
    return this.db.run('INSERT INTO oauth_clients (id, info, created_at) VALUES (?, ?, ?)', info.client_id, JSON.stringify(info), Date.now());
  }
  agents(userId: string) {
    return this.db.all<Agent & { client: string }>(
      `SELECT agents.*, oauth_clients.info AS client FROM agents JOIN oauth_clients ON oauth_clients.id = agents.client_id
       WHERE user_id = ? ORDER BY coalesce(last_used_at, agents.created_at) DESC`, userId);
  }
  /** Connecting the same agent again replaces the earlier approval. */
  async connectAgent(userId: string, clientId: string, name: string, scopes: string[]) {
    const id = randomUUID();
    const tokens = this.newAgentTokens(userId, id);
    await this.db.batch([
      ['DELETE FROM agents WHERE user_id = ? AND client_id = ?', userId, clientId],
      ['INSERT INTO agents (id, user_id, client_id, name, scopes, created_at) VALUES (?, ?, ?, ?, ?, ?)', id, userId, clientId, name, scopes.join(' '), Date.now()],
      ...tokens.statements,
    ]);
    return tokens;
  }
  async removeAgent(userId: string, id: string) {
    const agent = await this.one<Agent>('SELECT * FROM agents WHERE id = ? AND user_id = ?', id, userId);
    if (!agent) return;
    await this.db.batch([
      this.consent(userId, 'agent_removed', { client_id: agent.client_id, name: agent.name }, null),
      ['DELETE FROM agents WHERE id = ? AND user_id = ?', id, userId],
    ]);
  }
  agentUsed(id: string, action: string) {
    return this.db.run('UPDATE agents SET last_action = ?, last_used_at = ? WHERE id = ?', action, Date.now(), id);
  }

  // ---- Tokens ----

  private newToken(kind: TokenKind, userId: string, agentId: string | null, ttl: number) {
    const token = secret();
    const statement: Statement = [
      'INSERT INTO tokens (hash, kind, user_id, agent_id, expires_at) VALUES (?, ?, ?, ?, ?)', sha256(token), kind, userId, agentId, Date.now() + ttl];
    return { token, statement };
  }
  private newAgentTokens(userId: string, agentId: string) {
    const access = this.newToken('access', userId, agentId, HOUR);
    const refresh = this.newToken('refresh', userId, agentId, 90 * DAY);
    return { access: access.token, refresh: refresh.token, expiresIn: HOUR / 1000, statements: [access.statement, refresh.statement] };
  }
  async createAppSession(userId: string) {
    const { token, statement } = this.newToken('app', userId, null, APP_SESSION);
    await this.db.run(...statement);
    return token;
  }
  /** Returns the user's id, and keeps a session that is in use alive. */
  async appSession(token: string) {
    const now = Date.now();
    const hash = sha256(token);
    const row = await this.one<{ user_id: string; expires_at: number }>(
      "SELECT user_id, expires_at FROM tokens WHERE hash = ? AND kind = 'app' AND expires_at > ?", hash, now);
    if (row && row.expires_at < now + APP_SESSION - DAY) {
      await this.db.run('UPDATE tokens SET expires_at = ? WHERE hash = ?', now + APP_SESSION, hash);
    }
    return row?.user_id;
  }
  deleteToken(token: string) {
    return this.db.run('DELETE FROM tokens WHERE hash = ?', sha256(token));
  }
  agentByToken(kind: 'access' | 'refresh', token: string) {
    return this.one<Agent & { expires_at: number }>(
      'SELECT agents.*, tokens.expires_at FROM tokens JOIN agents ON agents.id = tokens.agent_id WHERE hash = ? AND kind = ? AND expires_at > ?',
      sha256(token), kind, Date.now());
  }
  async refreshAgent(agent: Agent, used: string) {
    const tokens = this.newAgentTokens(agent.user_id, agent.id);
    const soon = Date.now() + 60_000;
    await this.db.batch([
      // The used token stays valid for a minute in case the reply is lost on the way.
      ['UPDATE tokens SET expires_at = ? WHERE hash = ? AND expires_at > ?', soon, sha256(used), soon],
      ...tokens.statements,
    ]);
    return tokens;
  }

  // ---- Short-lived state ----

  async putPending(kind: string, data: unknown, ttl: number, key = secret()) {
    await this.db.run(
      `INSERT INTO pending (hash, kind, data, expires_at) VALUES (?, ?, ?, ?)
       ON CONFLICT (hash) DO UPDATE SET kind = excluded.kind, data = excluded.data, expires_at = excluded.expires_at`,
      sha256(key), kind, JSON.stringify(data), Date.now() + ttl);
    return key;
  }
  async peekPending<T>(kind: string, key: string): Promise<T | undefined> {
    const row = await this.one<{ data: string }>('SELECT data FROM pending WHERE hash = ? AND kind = ? AND expires_at > ?', sha256(key), kind, Date.now());
    return row && JSON.parse(row.data);
  }
  /** Reads and deletes in one step, so a code works once. */
  async takePending<T>(kind: string, key: string): Promise<T | undefined> {
    const row = await this.one<{ data: string }>(
      'DELETE FROM pending WHERE hash = ? AND kind = ? AND expires_at > ? RETURNING data', sha256(key), kind, Date.now());
    return row && JSON.parse(row.data);
  }

  async cleanUp(heartRateDays: number) {
    const now = Date.now();
    if (heartRateDays > 0) await this.db.run('DELETE FROM heart_rate_hours WHERE start_at < ?', now - heartRateDays * DAY);
    await this.db.run('DELETE FROM pending WHERE expires_at <= ?', now);
    await this.db.run('DELETE FROM tokens WHERE expires_at <= ?', now);
    // Agents whose every token has run out, then registrations nobody approved within a day.
    await this.db.run('DELETE FROM agents WHERE created_at < ? AND NOT EXISTS (SELECT 1 FROM tokens WHERE agent_id = agents.id)', now - HOUR);
    await this.db.run('DELETE FROM oauth_clients WHERE created_at < ? AND NOT EXISTS (SELECT 1 FROM agents WHERE client_id = oauth_clients.id)', now - DAY);
  }
}
