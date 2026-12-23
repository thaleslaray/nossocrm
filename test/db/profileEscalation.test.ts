// @vitest-environment node
import type { PGlite } from '@electric-sql/pglite';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { INSTALLER_MIGRATIONS } from '@/lib/installer/migrations';
import { as as runAs, createDb, migrate } from './harness';

const ORG = '00000000-0000-4000-8000-00000000000a';
const OTHER_ORG = '00000000-0000-4000-8000-00000000000b';
const ADMIN = '10000000-0000-4000-8000-000000000001';
const MEMBER = '10000000-0000-4000-8000-000000000002';

let db: PGlite;

const as = <T = Record<string, unknown>>(userId: string, sql: string) => runAs<T>(db, userId, sql);

async function profile(id: string) {
  const { rows } = await db.query<{ role: string; organization_id: string | null; first_name: string | null }>(
    'SELECT role, organization_id, first_name FROM public.profiles WHERE id = $1',
    [id]
  );
  return rows[0];
}

/** Faz o que os três fluxos de criação fazem: cria o usuário e grava o perfil pelo service role. */
async function createLikeServer(id: string, email: string, role: string, org: string) {
  await db.query('INSERT INTO auth.users (id, email) VALUES ($1, $2)', [id, email]);
  await db.exec('SET ROLE service_role');
  await db.query(
    `INSERT INTO public.profiles (id, email, role, organization_id) VALUES ($1, $2, $3, $4)
     ON CONFLICT (id) DO UPDATE SET role = EXCLUDED.role, organization_id = EXCLUDED.organization_id`,
    [id, email, role, org]
  );
  await db.exec('RESET ROLE');
}

beforeAll(async () => {
  db = await createDb();
  for (const file of INSTALLER_MIGRATIONS) await migrate(db, file);
  await db.query('INSERT INTO public.organizations (id, name) VALUES ($1, $2), ($3, $4)', [ORG, 'A', OTHER_ORG, 'B']);
  await createLikeServer(ADMIN, 'admin@example.com', 'admin', ORG);
  await createLikeServer(MEMBER, 'membro@example.com', 'vendedor', ORG);
}, 60_000);

afterAll(async () => {
  await db?.close();
});

describe('cadastro', () => {
  it('ignora papel e organização vindos do próprio usuário', async () => {
    const id = '10000000-0000-4000-8000-000000000003';
    await db.query('INSERT INTO auth.users (id, email, raw_user_meta_data) VALUES ($1, $2, $3)', [
      id,
      'intruso@example.com',
      JSON.stringify({ role: 'admin', organization_id: ORG }),
    ]);
    expect(await profile(id)).toMatchObject({ role: 'user', organization_id: null });
  });

  it('aceita papel e organização vindos de app_metadata (só o servidor grava)', async () => {
    const id = '10000000-0000-4000-8000-000000000004';
    await db.query('INSERT INTO auth.users (id, email, raw_app_meta_data) VALUES ($1, $2, $3)', [
      id,
      'convidado@example.com',
      JSON.stringify({ role: 'admin', organization_id: ORG }),
    ]);
    expect(await profile(id)).toMatchObject({ role: 'admin', organization_id: ORG });
  });

  it('mantém o papel que o servidor grava depois de criar o usuário', async () => {
    expect(await profile(ADMIN)).toMatchObject({ role: 'admin', organization_id: ORG });
    expect(await profile(MEMBER)).toMatchObject({ role: 'vendedor', organization_id: ORG });
  });
});

describe('perfil', () => {
  it.each([
    ['role', 'admin'],
    ['organization_id', OTHER_ORG],
  ])('membro não troca o próprio %s', async (column, value) => {
    await expect(as(MEMBER, `UPDATE public.profiles SET ${column} = '${value}' WHERE id = '${MEMBER}'`)).rejects.toThrow(
      /permission denied/
    );
    expect(await profile(MEMBER)).toMatchObject({ role: 'vendedor', organization_id: ORG });
  });

  it('membro continua editando os próprios dados', async () => {
    await as(
      MEMBER,
      `UPDATE public.profiles SET first_name = 'Ana', last_name = 'Silva', nickname = 'ana',
         phone = '+5511900000000', avatar_url = 'https://example.com/a.png' WHERE id = '${MEMBER}'`
    );
    expect(await profile(MEMBER)).toMatchObject({ first_name: 'Ana' });
  });
});

describe('organizações', () => {
  it('membro só enxerga a própria', async () => {
    const { rows } = await as<{ id: string }>(MEMBER, 'SELECT id FROM public.organizations');
    expect(rows.map((r) => r.id)).toEqual([ORG]);
  });

  it('membro não altera, não cria e não apaga', async () => {
    const updated = await as(MEMBER, `UPDATE public.organizations SET name = 'X' WHERE id = '${ORG}'`);
    expect(updated.affectedRows).toBe(0);
    const deleted = await as(MEMBER, 'DELETE FROM public.organizations');
    expect(deleted.affectedRows).toBe(0);
    await expect(as(MEMBER, `INSERT INTO public.organizations (name) VALUES ('X')`)).rejects.toThrow(/row-level security/);
  });

  it('admin renomeia só a própria', async () => {
    const own = await as(ADMIN, `UPDATE public.organizations SET name = 'Nova' WHERE id = '${ORG}'`);
    expect(own.affectedRows).toBe(1);
    const other = await as(ADMIN, `UPDATE public.organizations SET name = 'Nova' WHERE id = '${OTHER_ORG}'`);
    expect(other.affectedRows).toBe(0);
  });
});
