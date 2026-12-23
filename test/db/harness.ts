import { readdirSync, readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { PGlite } from '@electric-sql/pglite';
import { pgcrypto } from '@electric-sql/pglite/contrib/pgcrypto';
import { unaccent } from '@electric-sql/pglite/contrib/unaccent';
import { uuid_ossp } from '@electric-sql/pglite/contrib/uuid_ossp';

const root = resolve(__dirname, '../..');

export const allMigrations = () => readdirSync(resolve(root, 'supabase/migrations')).sort();

export async function createDb() {
  const db = new PGlite({ extensions: { pgcrypto, unaccent, uuid_ossp } });
  await db.exec(readFileSync(resolve(root, 'test/db/supabaseStub.sql'), 'utf8'));
  return db;
}

export async function migrate(db: PGlite, file: string) {
  // pg_net não existe no PGlite; nada testado aqui faz chamada HTTP.
  const sql = readFileSync(resolve(root, 'supabase/migrations', file), 'utf8').replace(
    /^CREATE EXTENSION IF NOT EXISTS pg_net.*$/gim,
    ''
  );
  await db.exec(sql);
}

export async function as<T = Record<string, unknown>>(db: PGlite, userId: string, sql: string) {
  await db.exec(`SELECT set_config('request.jwt.claims', '{"sub":"${userId}"}', false); SET ROLE authenticated;`);
  try {
    return await db.query<T>(sql);
  } finally {
    await db.exec('RESET ROLE');
  }
}
