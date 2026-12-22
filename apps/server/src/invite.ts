// Prints a code to sign in without Apple: node src/invite.ts <name>
// The same name is always the same account, also on a new phone.
import { createCode } from './auth.ts';
import { loadConfig } from './config.ts';
import { openDb } from './db.ts';
import { SCHEMA } from './schema.ts';
import { Store } from './store.ts';

const name = process.argv.slice(2).join(' ').trim().toLowerCase();
if (!name || name.length > 60) {
  console.error('Give a name for the account, such as: node src/invite.ts ana');
  process.exit(1);
}
const config = loadConfig();
const db = await openDb(config.database, SCHEMA);
const code = await createCode(new Store(db), 'sign-in', { name });
await db.close();
console.log(`Code for "${name}": ${code}

In the app choose Your own server, enter ${config.publicUrl} and this code.
It works once, for 10 minutes. Whoever has it can open the account.`);
