import { createApp } from './app.ts';
import { loadConfig } from './config.ts';
import { openDb } from './db.ts';
import { SCHEMA } from './schema.ts';
import { Store } from './store.ts';

const config = loadConfig();
const db = await openDb(config.database, SCHEMA);
const store = new Store(db);

const cleanUp = () => store.cleanUp(config.heartRateDays).catch((error) => console.error('Clean-up failed:', error));
await cleanUp();
setInterval(cleanUp, 3_600_000).unref();

const server = createApp(config, store).listen(config.port, () => {
  console.log(`inbeat is running at ${config.publicUrl} (port ${config.port})`);
});
for (const signal of ['SIGINT', 'SIGTERM'] as const) {
  process.on(signal, () => {
    server.close(async () => {
      await db.close();
      process.exit(0);
    });
    server.closeIdleConnections();
  });
}
