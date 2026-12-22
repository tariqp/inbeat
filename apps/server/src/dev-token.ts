// Prints an app session for a local test account, to run the app without signing in.
import { loadConfig } from './config.ts';
import { openDb } from './db.ts';
import { SCHEMA } from './schema.ts';
import { Store } from './store.ts';

const config = loadConfig();
if (new URL(config.publicUrl).hostname !== 'localhost') throw new Error('Only for a server on localhost');
const db = await openDb(config.database, SCHEMA);
const store = new Store(db);
const user = await store.signIn({ provider: 'dev', subject: 'dev' }, 0);
console.log(await store.createAppSession(user!.id));
await db.close();
