/** Numbers an agent can ask for with get_metric. "total" kinds are one row per day, added up on the phone. */
export const METRICS = {
  heart_rate: { unit: 'bpm', total: false },
  resting_heart_rate: { unit: 'bpm', total: false },
  hrv: { unit: 'ms (SDNN)', total: false },
  vo2_max: { unit: 'ml/kg/min', total: false },
  heart_rate_recovery: { unit: 'bpm the heart rate fell in the first minute after a workout', total: false },
  respiratory_rate: { unit: 'breaths/min, mostly during sleep', total: false },
  wrist_temperature: { unit: '°C during sleep', total: false },
  blood_oxygen: { unit: '%', total: false },
  weight: { unit: 'kg', total: false },
  body_fat: { unit: '%', total: false },
  steps: { unit: 'steps', total: true },
  distance: { unit: 'm walked and run', total: true },
  flights_climbed: { unit: 'flights', total: true },
  active_energy: { unit: 'kcal', total: true },
  exercise_time: { unit: 'min', total: true },
  daylight_time: { unit: 'min', total: true },
} as const;
export type Metric = keyof typeof METRICS;
export const METRIC_NAMES = Object.keys(METRICS) as [Metric, ...Metric[]];
export const KINDS = [...METRIC_NAMES, 'workout', 'sleep'] as const;
export type Kind = (typeof KINDS)[number];
