// Prints a code to sign in without Apple: node src/invite.ts <name> [--days 30]
// The same name is always the same account, also on a new phone.
import { parseArgs } from 'node:util';
import { createCode } from './auth.ts';
import { loadConfig } from './config.ts';
import { openDb } from './db.ts';
import { SCHEMA } from './schema.ts';
import { Store } from './store.ts';

const { values, positionals } = parseArgs({ allowPositionals: true, options: { days: { type: 'string' } } });
const name = positionals.join(' ').trim().toLowerCase();
if (!name || name.length > 60) {
  console.error('Give a name for the account, such as: node src/invite.ts ana');
  process.exit(1);
}
const days = values.days === undefined ? 0 : Number(values.days);
if (values.days !== undefined && !(Number.isInteger(days) && days >= 1 && days <= 90)) {
  console.error('--days must be a whole number from 1 to 90');
  process.exit(1);
}
const config = loadConfig();
const db = await openDb(config.database, SCHEMA);
const code = await createCode(new Store(db), 'sign-in', { name, reusable: days > 0 }, days ? days * 86_400_000 : undefined);
await db.close();
console.log(`Code for "${name}": ${code}

In the app enter ${config.publicUrl} and this code.
It works ${days ? `any number of times, for ${days} days` : 'once, for 10 minutes'}. Whoever has it can open the account.`);
