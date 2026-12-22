export interface Config {
  publicUrl: string; // origin only, no trailing slash
  port: number;
  /** A file for SQLite, or a postgres:// address. */
  database: string;
  appleAppId: string;
  appleServiceId?: string;
  googleClientId?: string;
  maxUsers: number;
  heartRateDays: number;
}

export function loadConfig(env: NodeJS.ProcessEnv = process.env): Config {
  const port = Number(env.PORT || 3000);
  const url = new URL(env.PUBLIC_URL || `http://localhost:${port}`);
  if (url.pathname !== '/' || url.search || url.hash) {
    throw new Error('PUBLIC_URL must be an origin without a path, e.g. https://health.example.com');
  }
  const maxUsers = Number(env.MAX_USERS || 0);
  if (!Number.isInteger(maxUsers) || maxUsers < 0) throw new Error('MAX_USERS must be a whole number (0 = no limit)');
  const heartRateDays = Number(env.HEART_RATE_DAYS || 90);
  if (!Number.isInteger(heartRateDays) || heartRateDays < 0) throw new Error('HEART_RATE_DAYS must be a whole number (0 = keep everything)');
  return {
    publicUrl: url.origin,
    port,
    database: env.DATABASE_URL || env.DB_PATH || 'data/inbeat.db',
    appleAppId: env.APPLE_APP_ID || 'com.tarikpelko.inbeat',
    appleServiceId: env.APPLE_SERVICE_ID || undefined,
    googleClientId: env.GOOGLE_CLIENT_ID || undefined,
    maxUsers,
    heartRateDays,
  };
}
