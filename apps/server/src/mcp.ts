import { McpServer } from '@modelcontextprotocol/sdk/server/mcp.js';
import type { AuthInfo } from '@modelcontextprotocol/sdk/server/auth/types.js';
import { z } from 'zod';
import project from '../../../package.json' with { type: 'json' };
import { METRIC_NAMES, METRICS } from './kinds.ts';
import { planSchema } from './plan.ts';
import { bucket, estimatedZones, nights, round, summarize, trainingSummary, workoutCourse, workoutSummary } from './reports.ts';
import type { Agent, Store } from './store.ts';
import { addDays, dayStart, localDay, localIso, wholeHours } from './time.ts';

const DAY = 86_400_000;
const MAX_ROWS = 500;
const MAX_PLANNED = 15;
const READ = { readOnlyHint: true, openWorldHint: false };

const reply = (value: unknown) => ({ content: [{ type: 'text' as const, text: JSON.stringify(value) }] });
const refuse = (text: string) => ({ content: [{ type: 'text' as const, text }], isError: true });
const limited = <T>(name: string, rows: T[]) => ({ truncated: rows.length > MAX_ROWS, [name]: rows.slice(0, MAX_ROWS) });

const range = {
  from: z.iso.date().optional().describe('First day, YYYY-MM-DD in the user\'s time zone. Default: 30 days before "to"'),
  to: z.iso.date().optional().describe('Last day, included. Default: today'),
};

/** A server for one request by one approved agent; it only ever sees that user's rows. */
export async function createMcp(store: Store, auth: AuthInfo) {
  const agent = auth.extra!.agent as Agent;
  const userId = agent.user_id;
  const user = (await store.user(userId))!;
  const tz = user.timezone;
  const now = localIso(Date.now(), tz);
  const today = now.slice(0, 10);
  const canSend = auth.scopes.includes('workouts:send');

  const server = new McpServer(
    { name: 'inbeat', version: project.version },
    {
      instructions:
        `The user's own Apple Health data${canSend ? ', and a way to send workouts to their Apple Watch' : ''}. ` +
        'Start with get_overview to see what is shared and how fresh it is. Data arrives when the phone syncs, so today may be incomplete.',
    },
  );
  const used = (action: string) => store.agentUsed(agent.id, action);
  function span(input: { from?: string; to?: string }) {
    const to = input.to ?? today;
    const from = input.from ?? addDays(to, -30);
    return { from, to, start: dayStart(from, tz), end: dayStart(addDays(to, 1), tz) };
  }

  if (auth.scopes.includes('health:read')) addReadTools();
  if (canSend) addSendTools();
  return server;

  function addReadTools() {
    server.registerTool('get_overview', {
      title: 'What is shared',
      description:
        'What the user shares and the days it covers, the last sync, today\'s date, and whether last night\'s sleep has arrived. Call this first.',
      annotations: READ,
    }, async () => {
      await used('Looked at what is shared');
      const [shared, sleep] = await Promise.all([
        store.sharedKinds(userId),
        store.samples(userId, 'sleep', Date.now() - 2 * DAY, Date.now()),
      ]);
      return reply({
        today,
        timezone: tz,
        last_sync: user.synced_at && localIso(user.synced_at, tz),
        last_night_ready: nights(sleep, tz).some((n) => n.day === today && n.asleep_minutes >= 180),
        shared: shared.map((s) => ({ kind: s.kind, count: s.count, first_day: localDay(s.first, tz), last_day: localDay(s.last, tz) })),
      });
    });

    server.registerTool('get_workouts', {
      title: 'Workouts',
      description:
        'Completed workouts, newest first: sport, start, duration, distance, energy, heart rate, how hard it felt to the user ' +
        '(effort, 1 to 10; estimated_effort is the watch\'s guess) and, for runs, the seconds each full kilometer took. ' +
        'For how one went from start to end, such as its intervals, call get_workout with its id.',
      inputSchema: { ...range, sport: z.string().max(40).optional().describe('e.g. running, cycling') },
      annotations: READ,
    }, async (input) => {
      await used('Read your workouts');
      const s = span(input);
      const workouts = (await store.samples(userId, 'workout', s.start, s.end))
        .map((r) => workoutSummary(r, tz))
        .filter((w) => !input.sport || w.sport === input.sport)
        .reverse();
      return reply({ from: s.from, to: s.to, ...limited('workouts', workouts) });
    });

    server.registerTool('get_workout', {
      title: 'One workout, from start to end',
      description:
        'One workout in short steps: heart rate and, for runs, pace, power and cadence. Each list has one value per step_seconds from the start; ' +
        'null means standing still or nothing measured. Use it to see how intervals went.',
      inputSchema: { id: z.string().max(100).describe('From get_workouts') },
      annotations: READ,
    }, async ({ id }) => {
      const row = await store.workout(userId, id);
      if (!row) return refuse('No such workout.');
      await used('Read a workout');
      return reply({ ...workoutSummary(row, tz), course: workoutCourse(row, await store.heartRate(userId, row.start_at, row.end_at)) });
    });

    server.registerTool('get_training_summary', {
      title: 'Training summary',
      description:
        'Workouts added up per sport, and per sport in each week: how many, minutes, distance, energy and minutes in each heart rate zone. ' +
        'Use it for how a week or a training block is going, instead of adding up get_workouts. ' +
        'Pass zone_limits if you know the user\'s zones, or ask for them; otherwise zones are estimated from the highest heart rate in their workouts, ' +
        'which is too low if they have not gone all out lately. Weeks start on Monday, those without workouts are left out, and the first and last can be partial.',
      inputSchema: {
        ...range,
        zone_limits: z.array(z.number().int().min(40).max(250)).min(1).max(9)
          .refine((limits) => limits.every((limit, i) => !i || limit > limits[i - 1]!), 'Must go up')
          .optional().describe('The bpm at which zone 2, zone 3 and so on begin, e.g. [120, 140, 155, 170] for five zones'),
      },
      annotations: READ,
    }, async (input) => {
      const s = span(input);
      if (addDays(s.from, 366) < s.to) return refuse('Ask for at most a year at a time.');
      await used('Added up your training');
      // The highest heart rate needs more than a week of workouts to mean something.
      const since = Math.min(s.start, s.end - 90 * DAY);
      const rows = await store.samples(userId, 'workout', since, s.end);
      const workouts: Parameters<typeof trainingSummary>[0] = [];
      for (const row of rows) {
        if (row.start_at >= s.start) workouts.push({ row, heart: await store.heartRate(userId, row.start_at, row.end_at) });
      }
      let highest = 0;
      for (const row of rows) highest = Math.max(highest, (JSON.parse(row.data!) as { max_heart_rate?: number }).max_heart_rate ?? 0);
      for (const { heart } of workouts) for (const { value } of heart) highest = Math.max(highest, value);
      const limits = input.zone_limits ?? (highest ? estimatedZones(highest) : undefined);
      return reply({
        from: s.from,
        to: s.to,
        zones: limits && {
          limits_bpm: limits,
          source: input.zone_limits ? 'given' : `estimated: 60, 70, 80 and 90% of ${Math.round(highest)} bpm, the highest in workouts since ${localDay(since, tz)}`,
        },
        ...trainingSummary(workouts, limits, tz),
      });
    });

    server.registerTool('get_sleep', {
      title: 'Sleep',
      description: 'Sleep per night, in minutes by stage. A night belongs to the day the user woke up.',
      inputSchema: range,
      annotations: READ,
    }, async (input) => {
      await used('Read your sleep');
      const s = span(input);
      const rows = await store.samples(userId, 'sleep', s.start - DAY, s.end);
      return reply({ from: s.from, to: s.to, ...limited('nights', nights(rows, tz).filter((n) => n.day >= s.from && n.day <= s.to)) });
    });

    server.registerTool('get_metric', {
      title: 'A Health metric',
      description:
        `One metric over time. Units: ${METRIC_NAMES.map((m) => `${m} ${METRICS[m].unit}`).join(', ')}. ` +
        'Use "day" for trends, "hour" for within a day, "minute" for within a workout, "raw" for every reading. ' +
        `${METRIC_NAMES.filter((m) => METRICS[m].total).join(', ')} are always daily totals.`,
      inputSchema: {
        metric: z.enum(METRIC_NAMES),
        ...range,
        start: z.iso.datetime({ offset: true }).optional().describe('Exact start, instead of from/to. Needs end'),
        end: z.iso.datetime({ offset: true }).optional(),
        resolution: z.enum(['day', 'hour', 'minute', 'raw']).default('day'),
      },
      annotations: READ,
    }, async ({ metric, resolution, ...input }) => {
      if (!input.start !== !input.end) return refuse('Give both start and end, or neither.');
      const s = span(input);
      const start = input.start ? Date.parse(input.start) : s.start;
      const end = input.end ? Date.parse(input.end) : s.end;
      if (metric === 'heart_rate' && (resolution === 'raw' || resolution === 'minute') && end - start > 2 * DAY) {
        return refuse('Ask for at most two days of heart rate at a time in this detail, or use "hour" or "day".');
      }
      await used(`Read your ${metric.replaceAll('_', ' ')}`);
      const { unit, total } = METRICS[metric];
      const digits = metric === 'wrist_temperature' ? 2 : 1; // Tenths of a degree matter.
      const values = (rows: unknown[]) => reply({ metric, unit, ...limited('values', rows) });

      if (total) {
        const rows = await store.samples(userId, metric, start, end);
        return values(rows.map((r) => ({ day: localDay(r.start_at, tz), total: Math.round(r.value!) })));
      }
      // Stored hours answer a trend without unpacking them, if they line up with the user's clock.
      if (metric === 'heart_rate' && !input.start && (resolution === 'day' || resolution === 'hour') && wholeHours(start, tz)) {
        return values(summarize(await store.heartRateHours(userId, start, end), resolution, tz));
      }
      const readings = metric === 'heart_rate'
        ? await store.heartRate(userId, start, end)
        : (await store.samples(userId, metric, start, end)).map((r) => ({ at: r.start_at, value: r.value! }));
      if (resolution === 'raw') return values(readings.map((r) => ({ at: localIso(r.at, tz), value: round(r.value, digits) })));
      return values(summarize(readings.map((r) => bucket(r.at, r.value)), resolution, tz, digits));
    });
  }

  function addSendTools() {
    server.registerTool('send_workout', {
      title: 'Send a workout to Apple Watch',
      description:
        'Schedules a structured workout in the Workout app on the user\'s Apple Watch. Agree on the workout with the user before sending it. ' +
        'The phone picks it up on its next sync, or at once when the user opens the inbeat app.',
      inputSchema: planSchema.shape,
      annotations: { readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: false },
    }, async (plan) => {
      if (!user.allow_send) return refuse('The user has turned off sending workouts in the inbeat app.');
      if (`${plan.date}T${plan.time}` <= now.slice(0, 16)) return refuse(`That time has passed. It is ${now.slice(0, 16)} for the user.`);
      const upcoming = (await store.plannedWorkouts(userId, today)).filter((w) => w.status === 'waiting' || w.status === 'on_watch');
      if (upcoming.length >= MAX_PLANNED) return refuse(`There are already ${upcoming.length} upcoming workouts, the most a watch holds. Cancel one first.`);
      const id = await store.planWorkout(userId, agent.name, plan);
      await used('Sent a workout');
      return reply({ id, status: 'waiting', note: 'Not on the watch yet. It gets there on the phone\'s next sync; opening the inbeat app does it at once.' });
    });

    server.registerTool('get_sent_workouts', {
      title: 'Sent workouts',
      description: 'Upcoming workouts sent to the watch. status: waiting (for the phone), on_watch, failed, or removing.',
      annotations: READ,
    }, async () => reply(await store.plannedWorkouts(userId, today)));

    server.registerTool('cancel_workout', {
      title: 'Cancel a sent workout',
      description: 'Takes a workout from get_sent_workouts off the watch, on the phone\'s next sync.',
      inputSchema: { id: z.string() },
      annotations: { readOnlyHint: false, destructiveHint: true, idempotentHint: true, openWorldHint: false },
    }, async ({ id }) => {
      if (!(await store.cancelWorkout(userId, id))) return refuse('No such workout.');
      await used('Cancelled a workout');
      return reply({ id, status: 'removing' });
    });
  }
}
