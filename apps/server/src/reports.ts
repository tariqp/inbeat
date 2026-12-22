import type { HourRow, Row } from './store.ts';
import { localDay, localIso } from './time.ts';

export const round = (n: number, digits = 1) => Math.round(n * 10 ** digits) / 10 ** digits;

/** Several readings as one: how many, their sum, lowest and highest. */
export type Bucket = HourRow;
export const bucket = (at: number, value: number): Bucket => ({ start_at: at, n: 1, total: value, low: value, high: value });

export type Resolution = 'day' | 'hour' | 'minute';
const KEYS: Record<Resolution, (iso: string) => string> = {
  day: (iso) => iso.slice(0, 10),
  hour: (iso) => `${iso.slice(0, 13)}:00${iso.slice(19)}`,
  minute: (iso) => `${iso.slice(0, 16)}${iso.slice(19)}`,
};

/** Averages per local day, hour or minute. */
export function summarize(buckets: Bucket[], resolution: Resolution, tz: string, digits = 1) {
  const groups = new Map<string, Bucket>();
  for (const b of buckets) {
    const key = KEYS[resolution](localIso(b.start_at, tz));
    const g = groups.get(key);
    if (!g) groups.set(key, { ...b });
    else {
      g.n += b.n;
      g.total += b.total;
      g.low = Math.min(g.low, b.low);
      g.high = Math.max(g.high, b.high);
    }
  }
  return [...groups].map(([key, g]) => ({
    [resolution]: key, average: round(g.total / g.n, digits), min: round(g.low, digits), max: round(g.high, digits), readings: g.n,
  }));
}

/** What only get_workout returns, because it is long: one value for every step_seconds of a workout. */
const COURSE = ['pace_seconds_per_km', 'power_watts', 'cadence_steps_per_minute'];
interface Workout { sport: string; step_seconds?: number; [key: string]: unknown }

export function workoutSummary(row: Row, tz: string): Workout {
  const all = JSON.parse(row.data!) as Workout;
  const { step_seconds, ...data } = Object.fromEntries(Object.entries(all).filter(([key]) => !COURSE.includes(key))) as Workout;
  return { id: row.id, start: localIso(row.start_at, tz), end: localIso(row.end_at, tz), ...data };
}

/** The course of one workout, with heart rate in the same steps. */
export function workoutCourse(row: Row, heart: { at: number; value: number }[]) {
  const data = JSON.parse(row.data!) as Workout;
  // As the phone does it: 15 seconds, or longer steps for a long workout.
  const step = data.step_seconds ?? Math.max(1, Math.ceil((row.end_at - row.start_at) / 1000 / 600 / 15)) * 15;
  const course: Record<string, unknown> = Object.fromEntries(COURSE.filter((key) => key in data).map((key) => [key, data[key]]));
  if (heart.length) {
    const sums: { n: number; total: number }[] = [];
    for (const { at, value } of heart) {
      const sum = (sums[Math.floor((at - row.start_at) / 1000 / step)] ??= { n: 0, total: 0 });
      sum.n++;
      sum.total += value;
    }
    course.heart_rate_bpm = Array.from(sums, (sum) => (sum ? Math.round(sum.total / sum.n) : null));
  }
  return { step_seconds: step, ...course };
}

/** Joins stages less than three hours apart into nights. */
export function nights(rows: Pick<Row, 'start_at' | 'end_at' | 'data'>[], tz: string) {
  const found: { start: number; end: number; pieces: { start: number; end: number; stage: string }[] }[] = [];
  for (const r of rows) {
    const { stage } = JSON.parse(r.data!) as { stage: string };
    let night = found.at(-1);
    if (!night || r.start_at - night.end > 3 * 3_600_000) found.push((night = { start: r.start_at, end: r.end_at, pieces: [] }));
    night.end = Math.max(night.end, r.end_at);
    night.pieces.push({ start: r.start_at, end: r.end_at, stage });
  }
  return found.map((n) => {
    const minutes = (...stages: string[]) => Math.round(covered(n.pieces.filter((p) => stages.includes(p.stage))) / 60_000);
    return {
      day: localDay(n.end, tz),
      start: localIso(n.start, tz),
      end: localIso(n.end, tz),
      asleep_minutes: minutes('deep', 'core', 'rem', 'asleep'),
      deep_minutes: minutes('deep'),
      core_minutes: minutes('core'),
      rem_minutes: minutes('rem'),
      awake_minutes: minutes('awake'),
    };
  });
}

/** Total time covered, counting overlaps (a watch and a phone both recording) once. */
function covered(pieces: { start: number; end: number }[]) {
  let total = 0;
  let until = 0;
  for (const p of pieces) {
    total += Math.max(0, p.end - Math.max(p.start, until));
    until = Math.max(until, p.end);
  }
  return total;
}
