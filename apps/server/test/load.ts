// How fast is the server with 10,000 users? Fills an empty database, then sends syncs and agent calls together.
//   npm run test:load                     SQLite in a temporary file
//   npm run test:load -- postgres://…     an empty Postgres database
import { spawn } from 'node:child_process';
import { mkdtempSync, rmSync, statSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { openDb } from '../src/db.ts';
import { SCHEMA } from '../src/schema.ts';
import { Store } from '../src/store.ts';

const USERS = 10_000;
const FULL = 1_000; // users with 90 days of heart rate; the rest have none, to keep this short
const ACTIVE = 200;
const SECONDS = 15;
const RATE = 50; // of each kind of request, per second
const HOUR = 3_600_000;

const dir = mkdtempSync(join(tmpdir(), 'inbeat-load-'));
const target = process.argv[2] ?? join(dir, 'load.db');
const postgres = target.startsWith('postgres');
const db = await openDb(target, SCHEMA);
const store = new Store(db);
const [found] = await db.all<{ n: number }>('SELECT count(*) AS n FROM users');
if (found!.n) throw new Error('This database is not empty.');

const numbers = (n: number) => `WITH RECURSIVE i(n) AS (SELECT 0 UNION ALL SELECT n + 1 FROM i WHERE n < ${n - 1})`;
const now = Math.floor(Date.now() / HOUR) * HOUR;
const readings = Array.from({ length: 42 }, (_, i) => [i * 85, 60 + (i % 30)]).flat(); // about 1,000 a day
await db.run(`INSERT INTO users (id, provider, subject, created_at)
  ${numbers(USERS)} SELECT 'user-with-an-id-as-long-as-a-uuid-' || n, 'load', '' || n, 0 FROM i`);
await db.run(`INSERT INTO heart_rate_hours (user_id, start_at, n, total, low, high, readings)
  ${numbers(90 * 24)} SELECT users.id, ${now} - i.n * CAST(${HOUR} AS BIGINT), 42, 3108, 60, 89, '${JSON.stringify(readings)}'
  FROM users CROSS JOIN i WHERE CAST(users.subject AS INTEGER) < ${FULL}`);
await db.run(`INSERT INTO samples (user_id, id, kind, start_at, end_at, data)
  ${numbers(90 * 15)} SELECT users.id, 'sleep-' || i.n, 'sleep', ${now} - (i.n / 15) * CAST(86400000 AS BIGINT) + (i.n % 15) * 1800000,
    ${now} - (i.n / 15) * CAST(86400000 AS BIGINT) + (i.n % 15 + 1) * 1800000, '{"stage":"core"}'
  FROM users CROSS JOIN i WHERE CAST(users.subject AS INTEGER) < ${FULL}`);
await store.addClient({ client_id: 'load', redirect_uris: [] });
const people = await Promise.all(Array.from({ length: ACTIVE }, async (_, n) => {
  const user = (await store.findUser('load', String(n)))!;
  return { app: await store.createAppSession(user.id), agent: (await store.connectAgent(user.id, 'load', 'Load', ['health:read'])).access };
}));
let bytes = postgres ? (await db.all<{ n: number }>('SELECT pg_database_size(current_database()) AS n'))[0]!.n : 0;
await db.close();
if (!postgres) bytes = statSync(target).size;

const port = 3988;
const base = `http://localhost:${port}`;
const server = spawn(process.execPath, ['src/index.ts'], { env: { ...process.env, PORT: String(port), PUBLIC_URL: base, DATABASE_URL: target }, stdio: ['ignore', 'ignore', 'inherit'] });
while (!(await fetch(`${base}/health`).then((r) => r.ok, () => false))) await new Promise((r) => setTimeout(r, 100));

const send = (path: string, token: string, body: unknown) => fetch(base + path, {
  method: 'POST',
  headers: { 'content-type': 'application/json', accept: 'application/json, text/event-stream', authorization: `Bearer ${token}` },
  body: JSON.stringify(body),
});
const tool = (name: string, args = {}) => (n: number) =>
  send('/mcp', people[n % ACTIVE]!.agent, { jsonrpc: '2.0', id: 1, method: 'tools/call', params: { name, arguments: args } });
const day = (ago: number) => new Date(now - ago * 24 * HOUR).toISOString().slice(0, 10);
const kinds: Record<string, (n: number) => Promise<Response>> = {
  'sync an hour': (n) => send('/api/sync', people[n % ACTIVE]!.app, {
    timezone: 'Europe/Sarajevo', heart_rate: { from: now, to: now + HOUR, hours: [{ start: now, readings }] },
  }),
  'get_overview': tool('get_overview'),
  'heart rate, 90 days': tool('get_metric', { metric: 'heart_rate', from: day(89), to: day(0) }),
  'sleep, 30 days': tool('get_sleep'),
};
const times: Record<string, number[]> = {};
let failed = 0;
const waiting: Promise<void>[] = [];
const begin = performance.now();
for (let n = 0; n < SECONDS * RATE; n++) {
  await new Promise((r) => setTimeout(r, Math.max(0, begin + (n * 1000) / RATE - performance.now())));
  for (const [name, request] of Object.entries(kinds)) {
    const start = performance.now();
    waiting.push(request(n).then(async (r) => {
      const text = await r.text();
      if (!r.ok || text.includes('"isError":true')) failed++;
      (times[name] ??= []).push(performance.now() - start);
    }, () => void failed++));
  }
}
await Promise.all(waiting);
server.kill();
rmSync(dir, { recursive: true });

const at = (sorted: number[], p: number) => `${sorted[Math.floor(sorted.length * p)]!.toFixed(1)} ms`;
console.log(`${postgres ? 'Postgres' : 'SQLite'}: ${RATE * 4} requests a second for ${SECONDS} s, ${failed} failed`);
console.log(`${(bytes / FULL / 1e6).toFixed(2)} MB per user with 90 days, so about ${Math.round((bytes / FULL) * USERS / 1e9)} GB for 10,000`);
console.table(Object.fromEntries(Object.entries(times).map(([name, t]) => {
  t.sort((a, b) => a - b);
  return [name, { median: at(t, 0.5), '95%': at(t, 0.95), '99%': at(t, 0.99) }];
})));
