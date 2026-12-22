// Fills the account "demo" with 60 days of made-up data, to try inbeat without anyone's Health data: node src/demo.ts
// Run it again to bring the days up to date. Sign in with a code from: node src/invite.ts demo
import { pathToFileURL } from 'node:url';
import { loadConfig } from './config.ts';
import { openDb } from './db.ts';
import type { Metric } from './kinds.ts';
import { SCHEMA } from './schema.ts';
import { type HeartRateHour, type Sample, Store } from './store.ts';
import { addDays, dayStart, localDay } from './time.ts';

const MINUTE = 60_000;
const HOUR = 60 * MINUTE;
const TZ = 'Europe/Berlin';
const DAYS = 60;

export async function fillDemo(store: Store, now = Date.now()) {
  const user = (await store.signIn({ provider: 'code', subject: 'demo' }, 0))!;
  const today = localDay(now, TZ);
  for (let ago = DAYS - 1; ago >= 0; ago--) {
    const { samples, hours, from, to } = demoDay(addDays(today, -ago));
    await store.sync(user.id, {
      timezone: TZ,
      samples: samples.filter((s) => s.end <= now),
      deleted: [],
      heart_rate: { from, to, hours: hours.filter((h) => h.start + HOUR <= now) },
    });
  }
  return user;
}

/** The same day always gets the same numbers, so running this again changes nothing that was there. */
function demoDay(day: string) {
  const n = Date.parse(day) / 86_400_000;
  const vary = (salt: number) => { const x = Math.sin(n * 12.9898 + salt * 78.233) * 43758.5453; return x - Math.floor(x); }; // 0 to 1
  const midnight = dayStart(day, TZ);
  const samples: Sample[] = [];
  const at = (kind: Metric, value: number, start = midnight, end = start) =>
    samples.push({ id: `demo-${kind}-${day}`, kind, start, end, value: Math.round(value * 10) / 10 });

  // The night, from about 23:00 to 6:30.
  let time = midnight - HOUR + Math.round(vary(1) * 40) * MINUTE;
  const stages = ['core', 'deep', 'core', 'rem', 'core', 'deep', 'core', 'rem', 'awake', 'core', 'rem'];
  stages.forEach((stage, i) => {
    const length = Math.round(stage === 'awake' ? 6 : 28 + vary(i + 10) * 28) * MINUTE;
    samples.push({ id: `demo-sleep-${day}-${i}`, kind: 'sleep', start: time, end: time + length, data: { stage } });
    time += length;
  });
  const night = midnight + 3 * HOUR;
  at('resting_heart_rate', 50 + vary(2) * 5, night);
  at('hrv', 55 + vary(3) * 30, night);
  at('respiratory_rate', 13.5 + vary(4) * 1.5, night);
  at('wrist_temperature', 35.4 + vary(5) * 0.6, night);
  at('blood_oxygen', 96 + vary(6) * 3, night);

  // Runs on Tuesday, Thursday (intervals) and Sunday (long).
  const weekday = new Date(day).getUTCDay();
  const km = { 2: 8, 4: 10, 0: 16 }[weekday];
  const start = midnight + 7.5 * HOUR;
  let end = start;
  const running = (since: number) => Math.round(138 + Math.min(18, since / (3 * MINUTE)) + vary(since / 15_000 + 100) * 8);
  if (km) {
    const intervals = weekday === 4;
    const pace = (i: number) => (intervals ? (i % 2 ? 260 : 345) : 330) + Math.round(vary(i + 30) * 10);
    const kilometers = Array.from({ length: km }, (_, i) => pace(i));
    const seconds = kilometers.reduce((a, b) => a + b, 0);
    end = start + seconds * 1000;
    const step = Math.max(1, Math.ceil(seconds / 600 / 15)) * 15;
    const course = Array.from({ length: Math.ceil(seconds / step) }, (_, i) => kilometers[Math.min(km - 1, Math.floor((i * step * km) / seconds))]!);
    const beats = Array.from({ length: Math.floor(seconds / 15) }, (_, i) => running(i * 15_000));
    samples.push({
      id: `demo-run-${day}`, kind: 'workout', start, end,
      data: {
        sport: 'running', source: 'Demo', duration_seconds: seconds, distance_meters: km * 1000, active_energy_kcal: km * 68,
        average_heart_rate: Math.round(beats.reduce((a, b) => a + b, 0) / beats.length), max_heart_rate: Math.max(...beats),
        effort: intervals ? 8 : km > 12 ? 6 : 4, kilometer_seconds: kilometers, step_seconds: step, pace_seconds_per_km: course,
        power_watts: course.map((p) => Math.round(82_000 / p)), cadence_steps_per_minute: course.map((p) => Math.round(225 - p / 6)),
      },
    });
    at('heart_rate_recovery', 28 + vary(7) * 10, end);
    at('vo2_max', 48 + vary(8), end);
  }
  const evening = midnight + 21 * HOUR;
  at('steps', 6000 + vary(20) * 4000 + (km ?? 0) * 1100, midnight, evening);
  at('distance', 4000 + vary(20) * 3000 + (km ?? 0) * 1000, midnight, evening);
  at('flights_climbed', Math.round(3 + vary(21) * 10), midnight, evening);
  at('active_energy', 380 + vary(22) * 200 + (km ?? 0) * 68, midnight, evening);
  at('exercise_time', Math.round(15 + vary(23) * 20 + (end - start) / MINUTE), midnight, evening);
  at('daylight_time', Math.round(30 + vary(24) * 70), midnight, evening);
  if (weekday === 1) {
    at('weight', 71 + vary(25), midnight + 7 * HOUR);
    at('body_fat', 14 + vary(26), midnight + 7 * HOUR);
  }

  // Heart rate every five minutes; every 15 seconds on a run.
  const to = dayStart(addDays(day, 1), TZ);
  const hours: HeartRateHour[] = [];
  for (let hour = midnight; hour < to; hour += HOUR) {
    const readings: number[] = [];
    for (let second = 0; second < 3600; second += 15) {
      const since = hour + second * 1000 - start;
      if (since >= 0 && since < end - start) readings.push(second, running(since));
      else if (second % 300 === 0) readings.push(second, Math.round((since < -HOUR ? 52 : 70) + vary(since / 15_000) * 12));
    }
    hours.push({ start: hour, readings });
  }
  return { samples, hours, from: midnight, to };
}

if (import.meta.url === pathToFileURL(process.argv[1] ?? '').href) {
  const db = await openDb(loadConfig().database, SCHEMA);
  await fillDemo(new Store(db));
  await db.close();
  console.log('The account "demo" has 60 days of made-up data. For a code to sign in: node src/invite.ts demo');
}
