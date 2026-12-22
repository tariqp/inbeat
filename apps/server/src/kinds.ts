/** Numbers an agent can ask for with get_metric. "total" kinds are one row per day, added up on the phone. */
export const METRICS = {
  heart_rate: { unit: 'bpm', total: false },
  resting_heart_rate: { unit: 'bpm', total: false },
  hrv: { unit: 'ms (SDNN)', total: false },
  vo2_max: { unit: 'ml/kg/min', total: false },
  weight: { unit: 'kg', total: false },
  steps: { unit: 'steps', total: true },
  active_energy: { unit: 'kcal', total: true },
} as const;
export type Metric = keyof typeof METRICS;
export const METRIC_NAMES = Object.keys(METRICS) as [Metric, ...Metric[]];
export const KINDS = [...METRIC_NAMES, 'workout', 'sleep'] as const;
export type Kind = (typeof KINDS)[number];
