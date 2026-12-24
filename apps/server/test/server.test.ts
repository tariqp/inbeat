import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import type { AddressInfo } from 'node:net';
import { createServer, type Server } from 'node:http';
import { after, before, test } from 'node:test';
import { createLocalJWKSet, exportJWK, generateKeyPair, SignJWT } from 'jose';
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { StreamableHTTPClientTransport } from '@modelcontextprotocol/sdk/client/streamableHttp.js';
import { createApp } from '../src/app.ts';
import { brandOf } from '../src/brands.ts';
import { createCode } from '../src/auth.ts';
import type { Config } from '../src/config.ts';
import { type Db, openDb } from '../src/db.ts';
import { fillDemo } from '../src/demo.ts';
import { nonceFor } from '../src/identity.ts';
import { KINDS } from '../src/kinds.ts';
import { nights, trainingSummary, zoneTimes } from '../src/reports.ts';
import { SCHEMA } from '../src/schema.ts';
import { Store } from '../src/store.ts';
import { addDays, dayStart, localDay, localIso } from '../src/time.ts';

let base: string;
let config: Config;
let db: Db;
let store: Store;
let http: Server;
let sign: (claims: { iss: string; aud: string; sub: string; nonce: string }) => Promise<string>;
const TZ = 'Europe/Sarajevo';
const APPLE = 'https://appleid.apple.com';
const VERIFIER = 'v'.repeat(50);
const s256 = (v: string) => createHash('sha256').update(v).digest('base64url');

before(async () => {
  const { privateKey, publicKey } = await generateKeyPair('RS256');
  const jwks = createLocalJWKSet({ keys: [{ ...(await exportJWK(publicKey)), kid: 'k', alg: 'RS256' }] });
  sign = ({ nonce, ...c }) =>
    new SignJWT({ nonce, email: `${c.sub}@example.com` }).setProtectedHeader({ alg: 'RS256', kid: 'k' })
      .setIssuer(c.iss).setAudience(c.aud).setSubject(c.sub).setIssuedAt().setExpirationTime('5m').sign(privateKey);
  http = createServer().listen(0);
  base = `http://localhost:${(http.address() as AddressInfo).port}`;
  config = { publicUrl: base, port: 0, database: '', appleAppId: 'app.test', appleServiceId: 'web.test', maxUsers: 3, heartRateDays: 90 };
  db = await openDb(await testDatabase(), SCHEMA);
  store = new Store(db);
  http.on('request', createApp(config, store, jwks));
});
after(async () => {
  http.close();
  await db.close();
});

/** SQLite in memory, or a schema of its own in the Postgres at TEST_DATABASE_URL. */
async function testDatabase() {
  const url = process.env.TEST_DATABASE_URL;
  if (!url) return ':memory:';
  const schema = `test_${Date.now()}`;
  const admin = await openDb(url, `CREATE SCHEMA ${schema}`);
  await admin.close();
  return `${url}?options=-c%20search_path%3D${schema}`;
}

const post = (path: string, body: unknown, token?: string, method = 'POST') =>
  fetch(base + path, {
    method,
    headers: { 'content-type': 'application/json', ...(token && { authorization: `Bearer ${token}` }) },
    body: JSON.stringify(body),
  });

async function appSignIn(sub: string, nonce?: (challenge: string) => string) {
  const { challenge } = (await (await post('/api/auth/challenge', {})).json()) as { challenge: string };
  const identity_token = await sign({ iss: APPLE, aud: 'app.test', sub, nonce: nonce ? nonce(challenge) : nonceFor(config, challenge) });
  return post('/api/auth/apple', { identity_token, challenge });
}
const tokenOf = async (res: Response) => ((await res.json()) as { token: string }).token;

function browser() {
  let cookie = '';
  return async (path: string, form?: Record<string, string>) => {
    const res = await fetch(new URL(path, base), {
      redirect: 'manual', method: form ? 'POST' : 'GET', headers: { cookie }, body: form && new URLSearchParams(form),
    });
    cookie = res.headers.get('set-cookie')?.split(';')[0] ?? cookie;
    return res;
  };
}

async function startAgent(visit: ReturnType<typeof browser>, scope?: string) {
  const redirect_uri = 'https://agent.example/callback';
  const client = (await (await post('/register', { client_name: '<b>Agent</b>', redirect_uris: [redirect_uri], token_endpoint_auth_method: 'none' })).json()) as { client_id: string };
  const query = new URLSearchParams({
    response_type: 'code', client_id: client.client_id, redirect_uri, code_challenge: s256(VERIFIER), code_challenge_method: 'S256',
    state: 'xyz', resource: `${base}/mcp`, ...(scope && { scope }),
  });
  const res = await visit(`/authorize?${query}`);
  const location = res.headers.get('location')!;
  return { client, r: new URL(location, base).searchParams.get('r')!, page: location };
}
const token = (form: Record<string, string>) => fetch(`${base}/token`, { method: 'POST', body: new URLSearchParams(form) });

async function connectAgent(app: string, send = true) {
  const visit = browser();
  const { client, r, page } = await startAgent(visit);
  const { code: pair } = (await (await post('/api/pair', {}, app)).json()) as { code: string };
  assert.equal((await visit('/login/code', { r, code: pair.toLowerCase() })).status, 303);
  const consent = await (await visit(page)).text();
  assert.match(consent, /agent\.example/);
  assert.ok(!consent.includes('<b>Agent</b>'), 'agent names are escaped');
  assert.match(consent, /name="send"/);
  assert.doesNotMatch(consent, /\bchecked\b/, 'nothing is allowed in advance');
  const back = new URL((await visit('/login/decide', { r, allow: '1', ...(send && { send: '1' }) })).headers.get('location')!);
  assert.equal(back.searchParams.get('state'), 'xyz');
  const form = { grant_type: 'authorization_code', client_id: client.client_id, code: back.searchParams.get('code')!, code_verifier: VERIFIER };
  const res = await token(form);
  assert.equal(res.status, 200);
  assert.equal((await token(form)).status, 400, 'a code works once');
  return { client, ...((await res.json()) as { access_token: string; refresh_token: string; scope: string }) };
}

async function mcp(access: string) {
  const client = new Client({ name: 'test', version: '1' });
  await client.connect(new StreamableHTTPClientTransport(new URL(`${base}/mcp`), { requestInit: { headers: { authorization: `Bearer ${access}` } } }));
  const call = async (name: string, args = {}) => {
    const r = (await client.callTool({ name, arguments: args })) as { isError?: boolean; content: { text: string }[] };
    return { error: !!r.isError, text: r.content[0]!.text, json: () => JSON.parse(r.content[0]!.text) };
  };
  return { client, call };
}

const today = localDay(Date.now(), TZ);
const intervals = {
  name: '6 × 800 m', date: addDays(today, 1), sport: 'running', warmup: { duration_seconds: 600 },
  blocks: [{ repeat: 6, steps: [
    { type: 'work', distance_meters: 800, pace_seconds_per_km: { fastest: 245, slowest: 255 } },
    { type: 'recovery', duration_seconds: 120 },
  ] }],
  cooldown: { duration_seconds: 600 },
};

test('from sign-in to a workout on the watch', async () => {
  const app = await tokenOf(await appSignIn('ana'));
  const start = dayStart(today, TZ);
  const HOUR = 3_600_000;
  const heart_rate = {
    from: start - HOUR, to: start + HOUR,
    hours: [{ start: start - HOUR, readings: [3599, 90] }, { start, readings: [0, 50, 1, 70, 60, 63] }],
  };
  const body = {
    timezone: TZ,
    samples: [
      { id: 'w', kind: 'workout', start, end: start + HOUR, data: { sport: 'running', distance_meters: 10_000 } },
      { id: 'v', kind: 'hrv', start, end: start, value: 41.26 }, { id: 'gone', kind: 'hrv', start, end: start, value: 1 },
    ],
    heart_rate,
  };
  // Sent twice, as after a lost reply: nothing may count double.
  assert.equal((await post('/api/sync', body, app)).status, 204);
  assert.equal((await post('/api/sync', { ...body, deleted: ['gone'] }, app)).status, 204);
  const outside = { ...heart_rate, hours: [{ start: start + 5 * HOUR, readings: [0, 50] }] };
  assert.equal((await post('/api/sync', { timezone: TZ, heart_rate: outside }, app)).status, 400);

  const agent = await connectAgent(app);
  const { client, call } = await mcp(agent.access_token);
  assert.equal((await client.listTools()).tools.length, 9);
  assert.equal((await call('get_overview')).json().today, today);
  const days = (await call('get_metric', { metric: 'heart_rate', from: addDays(today, -1), to: today })).json().values;
  assert.deepEqual(days, [
    { day: addDays(today, -1), average: 90, min: 90, max: 90, readings: 1 },
    { day: today, average: 61, min: 50, max: 70, readings: 3 },
  ]);
  const at = (ms: number) => new Date(ms).toISOString();
  const exact = async (resolution: string) =>
    (await call('get_metric', { metric: 'heart_rate', start: at(start), end: at(start + 60_000), resolution })).json().values;
  assert.deepEqual((await exact('raw')).map((v: { value: number }) => v.value), [50, 70], 'the end is left out');
  assert.deepEqual((await exact('minute')).map((v: { average: number }) => v.average), [60]);
  assert.equal((await call('get_metric', { metric: 'hrv', from: today, to: today })).json().values[0].average, 41.3);
  assert.ok((await call('get_metric', { metric: 'heart_rate', resolution: 'raw' })).error, 'a month of raw readings is too much');
  assert.equal((await call('get_workouts', { sport: 'running' })).json().workouts[0].distance_meters, 10_000);
  assert.equal((await call('get_workouts', { sport: 'cycling' })).json().workouts.length, 0);

  assert.ok((await call('send_workout', { ...intervals, date: addDays(today, -1) })).error);
  const both = { ...intervals, blocks: [{ repeat: 1, steps: [{ type: 'work', distance_meters: 800, duration_seconds: 60 }] }] };
  assert.ok((await call('send_workout', both)).error, 'one goal per step');
  const { id } = (await call('send_workout', intervals)).json();
  const [planned] = (await (await fetch(`${base}/api/workouts`, { headers: { authorization: `Bearer ${app}` } })).json()) as any[];
  assert.equal(planned.id, id);
  assert.equal(planned.plan.blocks[0].repeat, 6);
  await post(`/api/workouts/${id}`, { status: 'on_watch' }, app, 'PATCH');
  assert.equal((await call('get_sent_workouts')).json()[0].status, 'on_watch');
  await call('cancel_workout', { id });
  await post(`/api/workouts/${id}`, { status: 'on_watch' }, app, 'PATCH');
  assert.equal((await call('get_sent_workouts')).json()[0].status, 'removing');

  await post('/api/me', { allow_send: false }, app, 'PATCH');
  assert.ok((await call('send_workout', intervals)).error);

  const refreshed = await token({ grant_type: 'refresh_token', client_id: agent.client.client_id, refresh_token: agent.refresh_token });
  assert.equal(refreshed.status, 200);

  const agents = (await (await fetch(`${base}/api/agents`, { headers: { authorization: `Bearer ${app}` } })).json()) as { id: string }[];
  await post(`/api/agents/${agents[0]!.id}`, {}, app, 'DELETE');
  await assert.rejects(call('get_overview'), 'removing an agent cuts it off at once');
});

test('one workout from start to end', async () => {
  const app = await store.createAppSession((await store.findUser('apple', 'ana'))!.id);
  const start = dayStart(today, TZ);
  const run = { sport: 'running', effort: 7, kilometer_seconds: [300, 290], step_seconds: 15, pace_seconds_per_km: [300, null, 245], power_watts: [250, null, 310] };
  const samples = [
    { id: 'run', kind: 'workout', start, end: start + 45_000, data: run },
    { id: 't', kind: 'wrist_temperature', start, end: start, value: 35.678 },
    { id: 'd', kind: 'distance', start, end: start, value: 8123.4 },
  ];
  const heart_rate = { from: start, to: start + 3_600_000, hours: [{ start, readings: [0, 120, 10, 130, 31, 160, 50, 99] }] };
  assert.equal((await post('/api/sync', { timezone: TZ, samples, heart_rate }, app)).status, 204);
  const { call } = await mcp((await connectAgent(app)).access_token);

  const listed = (await call('get_workouts')).json().workouts.find((w: { id: string }) => w.id === 'run');
  assert.equal(listed.effort, 7);
  assert.deepEqual(listed.kilometer_seconds, [300, 290]);
  assert.ok(!('pace_seconds_per_km' in listed), 'the long lists only come with one workout');
  assert.deepEqual((await call('get_workout', { id: 'run' })).json().course, {
    step_seconds: 15, pace_seconds_per_km: [300, null, 245], power_watts: [250, null, 310], heart_rate_bpm: [125, null, 160],
  });
  assert.ok((await call('get_workout', { id: 't' })).error, 'only workouts');
  assert.equal((await call('get_metric', { metric: 'wrist_temperature', from: today })).json().values[0].average, 35.68);
  assert.deepEqual((await call('get_metric', { metric: 'distance', from: today })).json().values, [{ day: today, total: 8123 }]);
  assert.equal(await store.workout((await store.signIn({ provider: 'apple', subject: 'ben' }, 0))!.id, 'run'), undefined, 'someone else\'s workout');
});

test('users never see each other, and read only means read only', async () => {
  const app = await tokenOf(await appSignIn('ben'));
  const agent = await connectAgent(app, false);
  assert.equal(agent.scope, 'health:read');
  const { client, call } = await mcp(agent.access_token);
  assert.ok(!(await client.listTools()).tools.some((t) => t.name === 'send_workout'));
  assert.deepEqual((await call('get_overview')).json().shared, []);
  assert.equal((await call('get_workouts')).json().workouts.length, 0);
  const none = (await call('get_training_summary')).json();
  assert.deepEqual([none.sports, none.weeks, none.zones], [[], [], undefined]);
});

test('consent is recorded with the words shown, and applied', async () => {
  const app = await tokenOf(await appSignIn('ben'));
  const me = async () => (await (await fetch(`${base}/api/me`, { headers: { authorization: `Bearer ${app}` } })).json()) as { consented: boolean; allow_send: boolean };
  const { id } = (await store.findUser('apple', 'ben'))!;
  await db.run('DELETE FROM consents WHERE user_id = ?', id);
  assert.equal((await me()).consented, false);

  const share = (kinds: string[], allow_send: boolean, text = 'What you turn on is copied') => post('/api/consent', { kinds, allow_send, text }, app);
  assert.equal((await share(['blood'], true)).status, 400);
  assert.equal((await share(['hrv'], true, '')).status, 400, 'no consent without the words');
  assert.equal((await me()).consented, false);
  assert.equal((await share(['hrv', 'heart_rate'], true)).status, 204);
  assert.equal((await me()).consented, true);
  const samples = [{ id: 'h', kind: 'hrv', start: 0, end: 0, value: 40 }];
  await post('/api/sync', { timezone: TZ, samples, heart_rate: { from: 0, to: 3_600_000, hours: [{ start: 0, readings: [0, 60] }] } }, app);
  assert.equal((await store.sharedKinds(id)).length, 2);
  assert.equal((await share(['hrv'], false)).status, 204);
  assert.deepEqual((await store.sharedKinds(id)).map((k) => k.kind), ['hrv'], 'what is turned off is deleted');
  assert.equal((await me()).allow_send, false);

  await connectAgent(app, false);
  for (const agent of await store.agents(id)) await post(`/api/agents/${agent.id}`, {}, app, 'DELETE');
  const rows = await db.all<{ at: number; action: string; detail: string; text: string | null }>('SELECT * FROM consents WHERE user_id = ? ORDER BY at', id);
  const [first, second, approved, ...removed] = rows;
  assert.ok(Math.abs(first!.at - Date.now()) < 60_000);
  assert.equal(first!.text, 'What you turn on is copied');
  assert.deepEqual([first, second].map((row) => JSON.parse(row!.detail)), [{ kinds: ['hrv', 'heart_rate'], allow_send: true }, { kinds: ['hrv'], allow_send: false }]);
  assert.equal(approved!.action, 'agent_approved');
  assert.deepEqual(JSON.parse(approved!.detail).scopes, ['health:read'], 'what was allowed, not what was asked for');
  assert.match(approved!.text!, /Let <b>Agent<\/b> use inbeat\?\nYou will return to agent\.example\nRead your Health data: /);
  assert.ok(removed.length > 0 && removed.every((row) => row.action === 'agent_removed'));
  assert.equal((await share([], false)).status, 204);
  assert.deepEqual(await store.sharedKinds(id), []);
});

test('sign-ins for another server, app or browser are refused', async () => {
  assert.equal((await appSignIn('eve', (c) => nonceFor({ ...config, publicUrl: 'https://other.example' }, c))).status, 401);
  const { challenge } = (await (await post('/api/auth/challenge', {})).json()) as { challenge: string };
  const wrong = await sign({ iss: APPLE, aud: 'another.app', sub: 'eve', nonce: nonceFor(config, challenge) });
  assert.equal((await post('/api/auth/apple', { identity_token: wrong, challenge })).status, 401);
  assert.equal((await post('/api/sync', { timezone: TZ }, 'nope')).status, 401);
  assert.equal((await post('/mcp', {})).status, 401);

  const { r, page } = await startAgent(browser());
  assert.equal((await browser()(page)).status, 400, 'a sign-in page only opens in the browser that started it');
  assert.equal((await browser()('/login/decide', { r, allow: '1' })).status, 400);
});

test('Apple on the agent page finds an account, but never makes one', async () => {
  const apple = async (visit: ReturnType<typeof browser>, page: string, sub: string) => {
    const r = new URL(page, base).searchParams.get('r')!;
    const to = new URL((await visit(`/login/start/apple?r=${r}`)).headers.get('location')!);
    const id_token = await sign({ iss: APPLE, aud: 'web.test', sub, nonce: to.searchParams.get('nonce')! });
    return visit('/login/callback/apple', { state: to.searchParams.get('state')!, id_token });
  };
  const stranger = browser();
  assert.match(await (await apple(stranger, (await startAgent(stranger)).page, 'cat')).text(), /No inbeat account/);

  assert.equal((await appSignIn('cat')).status, 200);
  const visit = browser();
  const { page } = await startAgent(visit);
  assert.equal((await apple(visit, page, 'cat')).status, 303);
  assert.match(await (await visit(page)).text(), /Read your Health data/);

  assert.equal((await appSignIn('one-too-many')).status, 403, 'MAX_USERS');
  assert.equal((await appSignIn('ana')).status, 200);
});

test('a code from the server signs in without Apple', async () => {
  const signIn = (code: string) => post('/api/auth/code', { code });
  const idOf = async (res: Response) => (await store.appSession(await tokenOf(res)))!;
  const full = await createCode(store, 'sign-in', { name: 'dora' });
  assert.equal((await signIn(full)).status, 403, 'MAX_USERS counts these accounts too');

  config.maxUsers++;
  const code = await createCode(store, 'sign-in', { name: 'dora' });
  assert.equal((await signIn('AAAA-AAAA')).status, 401);
  const first = await signIn(code.toLowerCase().replace('-', ' '));
  assert.equal(first.status, 200);
  assert.equal((await signIn(code)).status, 401, 'a code works once');
  const id = await idOf(first);
  assert.equal(await idOf(await signIn(await createCode(store, 'sign-in', { name: 'dora' }))), id, 'the same name is the same account');

  const lasting = await createCode(store, 'sign-in', { name: 'dora', reusable: true }, 86_400_000);
  for (let i = 0; i < 2; i++) assert.equal(await idOf(await signIn(lasting)), id, 'a code made with --days works again');

  const pair = await createCode(store, 'pair', { userId: id });
  assert.equal((await signIn(pair)).status, 401, 'a code for an agent does not sign in');
  await store.deleteUser(id);
  config.maxUsers--;
});

test('wrong codes run out', async () => {
  const visit = browser();
  const { r } = await startAgent(visit);
  for (let i = 0; i < 5; i++) assert.match(await (await visit('/login/code', { r, code: 'AAAA-AAAA' })).text(), /wrong or has expired/);
  assert.match(await (await visit('/login/code', { r, code: 'AAAA-AAAA' })).text(), /Too many tries/);
});

test('deleting the account deletes everything', async () => {
  const app = await tokenOf(await appSignIn('ana'));
  assert.equal((await post('/api/me', {}, app, 'DELETE')).status, 204);
  assert.equal((await db.all('SELECT 1 FROM consents WHERE user_id NOT IN (SELECT id FROM users)')).length, 0);
  for (const table of ['samples', 'heart_rate_hours', 'planned_workouts']) {
    const [row] = await db.all<{ n: number }>(`SELECT count(*) AS n FROM ${table}`);
    assert.equal(row!.n, 0, table);
  }
  assert.equal((await post('/api/pair', {}, app)).status, 401);
});

test('clean-up drops old heart rate and keeps the rest', async () => {
  const user = (await store.signIn({ provider: 'apple', subject: 'old' }, 0))!;
  const old = { id: '1', kind: 'hrv' as const, start: 0, end: 0, value: 1 };
  await store.sync(user.id, { timezone: 'UTC', samples: [old], deleted: [], heart_rate: { from: 0, to: 3_600_000, hours: [{ start: 0, readings: [0, 60] }] } });
  await store.cleanUp(90);
  assert.deepEqual((await store.sharedKinds(user.id)).map((k) => k.kind), ['hrv']);
});

test('a batch is all or nothing', async () => {
  const user = (await store.signIn({ provider: 'apple', subject: 'old' }, 0))!;
  await assert.rejects(db.batch([["UPDATE users SET timezone = 'Changed' WHERE id = ?", user.id], ['INSERT INTO users (id) VALUES (?)', 'x']]));
  assert.equal((await store.user(user.id))!.timezone, 'UTC');
});

test('health tells the version', async () => {
  const health = (await (await fetch(`${base}/health`)).json()) as { ok: boolean; version: string };
  assert.equal(health.ok, true);
  assert.match(health.version, /^\d+\.\d+\.\d+$/);
});

test('days follow the time zone, also when the clocks change', () => {
  assert.equal(localIso(Date.parse('2026-12-22T23:30:00Z'), TZ), '2026-12-23T00:30:00+01:00');
  assert.equal(dayStart('2026-03-29', TZ), Date.parse('2026-03-28T23:00:00Z'));
  assert.equal(dayStart('2026-03-30', TZ), Date.parse('2026-03-29T22:00:00Z'));
  assert.equal(dayStart('2026-10-26', TZ), Date.parse('2026-10-25T23:00:00Z'));
  assert.equal(localIso(0, 'Asia/Kolkata'), '1970-01-01T05:30:00+05:30');
});

test('sleep: stages join into a night and overlaps count once', () => {
  const at = (h: number) => Date.parse('2026-12-21T22:00:00Z') + h * 3_600_000;
  const piece = (a: number, b: number, stage: string) => ({ start_at: at(a), end_at: at(b), data: JSON.stringify({ stage }) });
  const [night, ...rest] = nights([piece(0, 2, 'core'), piece(1, 3, 'core'), piece(3, 4, 'deep'), piece(4, 4.5, 'awake')], TZ);
  assert.equal(rest.length, 0);
  assert.equal(night!.day, '2026-12-22');
  assert.equal(night!.asleep_minutes, 240);
  assert.equal(night!.awake_minutes, 30);
});

test('time in zones: a reading holds until the next, for a minute at most', () => {
  const heart = [[0, 119], [10, 120], [30, 150], [300, 150]].map(([s, value]) => ({ at: s! * 1000, value: value! }));
  assert.deepEqual(zoneTimes(heart, 320_000, [120, 140]), [10_000, 20_000, 80_000]);
});

test('training adds up per sport and per week from Monday', () => {
  const at = (day: string) => dayStart(day, TZ);
  const workout = (day: string, data: object, bpm?: number) => ({
    row: { id: day, start_at: at(day), end_at: at(day) + 60_000, value: null, data: JSON.stringify(data) },
    heart: bpm ? [{ at: at(day), value: bpm }] : [],
  });
  const run = { sport: 'running', duration_seconds: 60, distance_meters: 200, active_energy_kcal: 10 };
  // A Sunday, then the Monday and Tuesday after it.
  const workouts = [workout('2026-12-06', run, 130), workout('2026-12-07', run), workout('2026-12-08', { sport: 'yoga' }, 90)];
  const one = { sport: 'running', workouts: 1, minutes: 1, distance_meters: 200, active_energy_kcal: 10 };
  const yoga = { sport: 'yoga', workouts: 1, minutes: 1, zone_minutes: [1, 0] };
  assert.deepEqual(trainingSummary(workouts, [120], TZ), {
    sports: [
      { sport: 'running', workouts: 2, minutes: 2, distance_meters: 400, active_energy_kcal: 20, zone_minutes: [0, 1], workouts_without_heart_rate: 1 },
      yoga,
    ],
    weeks: [
      { week_from: '2026-11-30', sports: [{ ...one, zone_minutes: [0, 1] }] },
      { week_from: '2026-12-07', sports: [{ ...one, workouts_without_heart_rate: 1 }, yoga] },
    ],
  });
});

test('a logo goes by the address, not the name', () => {
  assert.equal(brandOf(['https://claude.ai/api/mcp/auth_callback']), 'claude');
  assert.equal(brandOf(['https://chatgpt.com/connector_platform_oauth_redirect']), 'chatgpt');
  assert.equal(brandOf(['https://callback.mistral.ai/v1/integrations_auth/oauth2_callback']), 'mistral');
  assert.equal(brandOf(['https://www.perplexity.ai/rest/connections/oauth_callback', 'https://enterprise.perplexity.ai/rest/connections/oauth_callback']), 'perplexity');
  assert.equal(brandOf(['https://grok.com/connectors-oauth-exchange-code/', 'https://console.x.ai/connectors-oauth-exchange-code/']), 'grok');
  for (const uris of [[], ['https://claude.ai.evil.example/'], ['https://callback.mistral.ai.evil.example/'], ['https://www.perplexity.ai.evil.example/'], ['https://notgrok.com/'], ['https://claude.ai/', 'https://grok.com/'], ['http://claude.ai/'], ['https://claude.ai/', 'https://evil.example/'], ['nonsense']]) {
    assert.equal(brandOf(uris), null, uris.join());
  }
});

test('the demo account has data for every kind, and filling it again adds nothing', async () => {
  const now = dayStart(today, 'Europe/Berlin') + 22 * 3_600_000;
  const { id } = await fillDemo(store, now);
  const shared = await store.sharedKinds(id);
  assert.deepEqual(shared.map((s) => s.kind).sort(), [...KINDS].sort());
  await fillDemo(store, now);
  assert.deepEqual(await store.sharedKinds(id), shared);

  await store.addClient({ client_id: 'demo', redirect_uris: [] });
  const { call } = await mcp((await store.connectAgent(id, 'demo', 'Demo', ['health:read'])).access);
  const { workouts } = (await call('get_workouts')).json();
  assert.ok(workouts.length > 5);
  const { course } = (await call('get_workout', { id: workouts[0].id })).json();
  assert.ok(course.heart_rate_bpm.length > 50 && course.pace_seconds_per_km.length > 50);

  const summary = (await call('get_training_summary')).json();
  assert.match(summary.zones.source, /^estimated/);
  const [running] = summary.sports;
  assert.equal(running.workouts, workouts.length);
  assert.equal(running.distance_meters, workouts.reduce((sum: number, w: { distance_meters: number }) => sum + w.distance_meters, 0));
  const inZones = running.zone_minutes.reduce((a: number, b: number) => a + b, 0);
  assert.ok(Math.abs(inZones - running.minutes) < workouts.length, 'every minute of a run is in a zone');
  const given = (await call('get_training_summary', { zone_limits: [100, 200] })).json();
  assert.deepEqual(given.zones, { limits_bpm: [100, 200], source: 'given' });
  assert.deepEqual([given.sports[0].zone_minutes[0], given.sports[0].zone_minutes[2]], [0, 0]);
  assert.ok((await call('get_training_summary', { zone_limits: [150, 120] })).error, 'limits go up');
  assert.ok((await call('get_training_summary', { from: '2020-01-01' })).error, 'a year at most');
  await store.deleteUser(id);
});
