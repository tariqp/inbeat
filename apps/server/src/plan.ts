import { z } from 'zod';

const pace = z
  .object({
    fastest: z.number().int().min(120).max(1800),
    slowest: z.number().int().min(120).max(1800),
  })
  .refine((p) => p.fastest < p.slowest, 'fastest must be a smaller number of seconds than slowest')
  .describe('Pace range in seconds per kilometre, e.g. 4:05–4:15 /km is {fastest: 245, slowest: 255}');
const heartRate = z
  .object({ min: z.number().int().min(40).max(230), max: z.number().int().min(40).max(230) })
  .refine((h) => h.min < h.max, 'min must be lower than max')
  .describe('Heart rate range in bpm');

const fields = {
  duration_seconds: z.number().int().min(5).max(86_400).optional(),
  distance_meters: z.number().int().min(10).max(500_000).optional(),
  pace_seconds_per_km: pace.optional(),
  heart_rate_bpm: heartRate.optional(),
};
type Fields = { duration_seconds?: unknown; distance_meters?: unknown; pace_seconds_per_km?: unknown; heart_rate_bpm?: unknown };
const oneGoal = (s: Fields) => !(s.duration_seconds && s.distance_meters);
const oneTarget = (s: Fields) => !(s.pace_seconds_per_km && s.heart_rate_bpm);
const GOAL = 'Give duration_seconds or distance_meters, not both. Give neither for a step that ends when the athlete taps';
const TARGET = 'Give a pace or a heart rate target, not both';

const step = z.object(fields).refine(oneGoal, GOAL).refine(oneTarget, TARGET);
const intervalStep = z
  .object({ type: z.enum(['work', 'recovery']), ...fields })
  .refine(oneGoal, GOAL)
  .refine(oneTarget, TARGET);

export const planSchema = z.object({
  name: z.string().trim().min(1).max(60).describe('Shown on the watch, e.g. "6 × 800 m"'),
  date: z.iso.date().describe('Day of the workout in the athlete\'s time zone, YYYY-MM-DD'),
  time: z.string().regex(/^([01]\d|2[0-3]):[0-5]\d$/).default('09:00').describe('Local time, HH:MM'),
  sport: z.enum(['running', 'cycling', 'walking', 'hiking']),
  location: z.enum(['outdoor', 'indoor']).default('outdoor'),
  warmup: step.optional(),
  blocks: z
    .array(z.object({ repeat: z.number().int().min(1).max(50).default(1), steps: z.array(intervalStep).min(1).max(20) }))
    .min(1)
    .max(20)
    .describe('Run in order. Intervals are one block with repeat, holding a work and a recovery step'),
  cooldown: step.optional(),
});
export type Plan = z.infer<typeof planSchema>;
