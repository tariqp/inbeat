import { mkdirSync } from 'node:fs';
import { dirname } from 'node:path';
import { DatabaseSync, type SQLInputValue } from 'node:sqlite';

export type Value = string | number | null;
export type Statement = [sql: string, ...values: Value[]];

/**
 * The little that inbeat needs from a database. SQL is written once, with ? for values,
 * in the subset that SQLite and Postgres share.
 */
export interface Db {
  all<T>(...statement: Statement): Promise<T[]>;
  /** Returns the number of rows changed. */
  run(...statement: Statement): Promise<number>;
  /** All or nothing. */
  batch(statements: Statement[]): Promise<void>;
  close(): Promise<void>;
}

/** SQLite in a file, or Postgres when given a postgres:// address. */
export async function openDb(target: string, schema: string): Promise<Db> {
  return /^postgres(ql)?:/.test(target) ? openPostgres(target, schema) : openSqlite(target, schema);
}

function openSqlite(path: string, schema: string): Db {
  if (path !== ':memory:') mkdirSync(dirname(path), { recursive: true });
  const db = new DatabaseSync(path);
  // NORMAL is safe with WAL: a power cut can lose the last moments, never corrupt the file.
  db.exec('PRAGMA journal_mode = WAL; PRAGMA synchronous = NORMAL; PRAGMA foreign_keys = ON; PRAGMA busy_timeout = 5000;');
  db.exec(schema);

  const prepared = new Map<string, ReturnType<DatabaseSync['prepare']>>();
  const prepare = (sql: string) => {
    let statement = prepared.get(sql);
    if (!statement) prepared.set(sql, (statement = db.prepare(sql)));
    return statement;
  };
  const run = ([sql, ...values]: Statement) => Number(prepare(sql).run(...(values as SQLInputValue[])).changes);

  return {
    all: async <T>(sql: string, ...values: Value[]) => prepare(sql).all(...values) as T[],
    run: async (...statement) => run(statement),
    async batch(statements) {
      // Nothing is awaited in here, so no other request can get in between.
      db.exec('BEGIN IMMEDIATE');
      try {
        statements.forEach(run);
        db.exec('COMMIT');
      } catch (error) {
        db.exec('ROLLBACK');
        throw error;
      }
    },
    close: async () => db.close(),
  };
}

async function openPostgres(url: string, schema: string): Promise<Db> {
  // Loaded only here, so a server on SQLite never touches it.
  const { default: pg } = await import('pg');
  // bigint and numeric arrive as text by default. Ours are times and counts, which fit a number.
  pg.types.setTypeParser(20, Number);
  pg.types.setTypeParser(1700, Number);
  const pool = new pg.Pool({ connectionString: url, max: 10 });
  pool.on('error', (error) => console.error('Postgres connection lost:', error.message));

  const translated = new Map<string, string>();
  const translate = (sql: string) => {
    let text = translated.get(sql);
    if (!text) {
      let n = 0;
      translated.set(sql, (text = sql.replace(/\?/g, () => `$${++n}`)));
    }
    return text;
  };

  async function batch(statements: Statement[]) {
    const client = await pool.connect();
    try {
      await client.query('BEGIN');
      for (const [sql, ...values] of statements) await client.query(translate(sql), values);
      await client.query('COMMIT');
    } catch (error) {
      await client.query('ROLLBACK').catch(() => {});
      throw error;
    } finally {
      client.release();
    }
  }
  // The lock keeps instances that start together from creating the tables at the same time.
  await batch([
    ['SELECT pg_advisory_xact_lock(4627328)'],
    ...schema.split(';').filter((sql) => sql.trim()).map((sql): Statement => [sql.replace(/\bREAL\b/g, 'DOUBLE PRECISION')]),
  ]);

  return {
    all: async <T>(sql: string, ...values: Value[]) => (await pool.query(translate(sql), values)).rows as T[],
    run: async (sql, ...values) => (await pool.query(translate(sql), values)).rowCount ?? 0,
    batch,
    close: () => pool.end(),
  };
}
