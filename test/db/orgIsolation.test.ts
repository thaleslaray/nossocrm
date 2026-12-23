// @vitest-environment node
import type { PGlite } from '@electric-sql/pglite';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { INSTALLER_MIGRATIONS } from '@/lib/installer/migrations';
import { allMigrations, as, createDb, migrate } from './harness';

const FIX = '20261223000000_fix_profile_escalation.sql';
const ORG_A = '00000000-0000-4000-8000-00000000000a';
const ORG_B = '00000000-0000-4000-8000-00000000000b';
const ANA = '10000000-0000-4000-8000-00000000000a'; // vendedora da organização A
const BETO = '10000000-0000-4000-8000-00000000000b'; // admin da organização B
const id = (n: number) => `20000000-0000-4000-8000-${String(n).padStart(12, '0')}`;

// Uma linha da organização B em cada tabela.
const SEED = `
  INSERT INTO public.boards (id, name, organization_id) VALUES ('${id(1)}', 'Funil B', '${ORG_B}');
  INSERT INTO public.board_stages (id, board_id, name, "order", organization_id) VALUES ('${id(2)}', '${id(1)}', 'Novo', 0, '${ORG_B}');
  INSERT INTO public.crm_companies (id, name, organization_id) VALUES ('${id(3)}', 'Empresa B', '${ORG_B}');
  INSERT INTO public.contacts (id, name, organization_id) VALUES ('${id(4)}', 'Contato B', '${ORG_B}');
  INSERT INTO public.products (id, name, price, organization_id) VALUES ('${id(5)}', 'Produto B', 1, '${ORG_B}');
  INSERT INTO public.deals (id, title, board_id, stage_id, organization_id) VALUES ('${id(6)}', 'Negócio B', '${id(1)}', '${id(2)}', '${ORG_B}');
  INSERT INTO public.deal_items (deal_id, name, quantity, price, organization_id) VALUES ('${id(6)}', 'Item B', 1, 1, '${ORG_B}');
  INSERT INTO public.activities (title, type, date, organization_id) VALUES ('Ligar', 'CALL', now(), '${ORG_B}');
  INSERT INTO public.tags (name, organization_id) VALUES ('vip', '${ORG_B}');
  INSERT INTO public.leads (name, organization_id) VALUES ('Lead B', '${ORG_B}');
  INSERT INTO public.deal_notes (deal_id, content) VALUES ('${id(6)}', 'segredo');
  INSERT INTO public.deal_files (deal_id, file_name, file_path) VALUES ('${id(6)}', 'a.pdf', '${id(6)}/a.pdf');
  INSERT INTO storage.objects (bucket_id, name) VALUES ('deal-files', '${id(6)}/a.pdf');
  INSERT INTO public.organization_invites (organization_id, role) VALUES ('${ORG_B}', 'admin'), ('${ORG_A}', 'admin');
`;

const ORG_TABLES = [
  'boards', 'board_stages', 'crm_companies', 'contacts', 'products', 'deals', 'deal_items',
  'activities', 'tags', 'leads',
];

async function seed(db: PGlite) {
  await db.query('INSERT INTO public.organizations (id, name) VALUES ($1, $2), ($3, $4)', [ORG_A, 'A', ORG_B, 'B']);
  for (const [user, email, role, org] of [
    [ANA, 'ana@example.com', 'vendedor', ORG_A],
    [BETO, 'beto@example.com', 'admin', ORG_B],
  ]) {
    await db.query('INSERT INTO auth.users (id, email) VALUES ($1, $2)', [user, email]);
    await db.query(
      `INSERT INTO public.profiles (id, email, role, organization_id) VALUES ($1, $2, $3, $4)
       ON CONFLICT (id) DO UPDATE SET role = EXCLUDED.role, organization_id = EXCLUDED.organization_id`,
      [user, email, role, org]
    );
  }
  await db.exec(SEED);
}

async function count(db: PGlite, user: string, table: string) {
  const { rows } = await as<{ n: number }>(db, user, `SELECT count(*)::int AS n FROM ${table}`);
  return rows[0].n;
}

function isolationTests(database: () => PGlite) {
  it.each([...ORG_TABLES, 'deal_notes', 'deal_files', 'storage.objects'])('%s: outra organização não lê', async (table) => {
    expect(await count(database(), ANA, table)).toBe(0);
    expect(await count(database(), BETO, table)).toBeGreaterThan(0);
  });

  it('outra organização não altera, não apaga e não insere', async () => {
    const db = database();
    expect((await as(db, ANA, `UPDATE public.contacts SET name = 'x'`)).affectedRows).toBe(0);
    expect((await as(db, ANA, 'DELETE FROM public.deals')).affectedRows).toBe(0);
    expect((await as(db, ANA, 'DELETE FROM storage.objects')).affectedRows).toBe(0);
    await expect(
      as(db, ANA, `INSERT INTO public.contacts (name, organization_id) VALUES ('x', '${ORG_B}')`)
    ).rejects.toThrow(/row-level security/);
    await expect(
      as(db, ANA, `INSERT INTO storage.objects (bucket_id, name) VALUES ('deal-files', '${id(6)}/x.pdf')`)
    ).rejects.toThrow(/row-level security/);
  });

  it('as funções de negócio não atravessam organizações', async () => {
    const db = database();
    // Na sequência inteira a função recusa com erro; só no instalador ela não acha a linha.
    await as(db, ANA, `SELECT public.mark_deal_won('${id(6)}')`).catch(() => undefined);
    const { rows } = await db.query<{ is_won: boolean }>(`SELECT is_won FROM public.deals WHERE id = '${id(6)}'`);
    expect(rows[0].is_won).toBe(false);
    const stats = await as<{ s: { total_deals: number } }>(db, ANA, 'SELECT public.get_dashboard_stats() AS s');
    expect(stats.rows[0].s.total_deals).toBe(0);
  });

  it('perfis de outra organização não aparecem', async () => {
    const { rows } = await as<{ id: string }>(database(), ANA, 'SELECT id FROM public.profiles');
    expect(rows.map((r) => r.id)).toEqual([ANA]);
  });

  it('vendedor não lê convites (o código de um convite de admin o tornaria admin)', async () => {
    expect(await count(database(), ANA, 'public.organization_invites')).toBe(0);
    expect(await count(database(), BETO, 'public.organization_invites')).toBe(1);
  });

  it('cada um continua trabalhando na própria organização', async () => {
    const db = database();
    await as(db, ANA, `INSERT INTO public.contacts (name, organization_id) VALUES ('Da Ana', '${ORG_A}')`);
    expect(await count(db, ANA, 'public.contacts')).toBe(1);
    await as(db, ANA, `DELETE FROM public.contacts`);
    await as(db, BETO, `INSERT INTO storage.objects (bucket_id, name) VALUES ('deal-files', '${id(6)}/b.pdf')`);
    await as(db, BETO, `SELECT public.mark_deal_won('${id(6)}')`);
    const { rows } = await db.query<{ is_won: boolean }>(`SELECT is_won FROM public.deals WHERE id = '${id(6)}'`);
    expect(rows[0].is_won).toBe(true);
  });
}

describe('instalação nova (só o instalador)', () => {
  let db: PGlite;
  beforeAll(async () => {
    db = await createDb();
    for (const file of INSTALLER_MIGRATIONS) await migrate(db, file);
    await seed(db);
  }, 60_000);
  afterAll(() => db?.close());

  isolationTests(() => db);

  it('preenche a organização quando a tela não manda', async () => {
    await as(db, ANA, `INSERT INTO public.contacts (name) VALUES ('Sem org')`);
    const { rows } = await db.query<{ organization_id: string }>(`SELECT organization_id FROM public.contacts WHERE name = 'Sem org'`);
    expect(rows[0].organization_id).toBe(ORG_A);
  });

  it('só admin altera os estágios globais', async () => {
    expect((await as(db, ANA, `UPDATE public.lifecycle_stages SET name = 'x'`)).affectedRows).toBe(0);
    expect((await as(db, BETO, `UPDATE public.lifecycle_stages SET color = 'red'`)).affectedRows).toBeGreaterThan(0);
  });

  it('aceita o resto da sequência por cima e rodar a correção de novo', async () => {
    const errors: string[] = [];
    for (const file of allMigrations().filter((f) => !INSTALLER_MIGRATIONS.includes(f))) {
      await migrate(db, file).catch((e: Error) => errors.push(e.message));
    }
    expect(errors.filter((e) => /polic(y|ies).*already exists/.test(e))).toEqual([]);
    await migrate(db, FIX);
    expect(await count(db, ANA, 'public.deals')).toBe(0);
    expect(await count(db, ANA, 'public.organization_invites')).toBe(0);
  });
});

describe('instalação antiga com registros sem organização', () => {
  it('não some nada: com uma organização só, os registros passam para ela', async () => {
    const db = await createDb();
    await migrate(db, INSTALLER_MIGRATIONS[0]);
    await db.query('INSERT INTO public.organizations (id, name) VALUES ($1, $2)', [ORG_A, 'A']);
    await db.exec(`INSERT INTO public.contacts (name) VALUES ('antigo'); INSERT INTO public.tags (name) VALUES ('antiga');`);
    await migrate(db, FIX);
    await migrate(db, FIX);
    const { rows } = await db.query<{ organization_id: string }>(
      'SELECT organization_id FROM public.contacts UNION ALL SELECT organization_id FROM public.tags'
    );
    expect(rows.map((r) => r.organization_id)).toEqual([ORG_A, ORG_A]);
    await db.close();
  }, 60_000);
});

describe('banco com a sequência inteira', () => {
  let db: PGlite;
  const failed: string[] = [];
  beforeAll(async () => {
    db = await createDb();
    for (const file of allMigrations()) {
      await migrate(db, file).catch(() => failed.push(file));
    }
    await seed(db);
  }, 60_000);
  afterAll(() => db?.close());

  it('a correção aplica; as migrations antigas que falham do zero são conhecidas', () => {
    expect(failed).not.toContain(FIX);
    // Motivo de o instalador não aplicar a sequência. Se a lista mudar, reveja INSTALLER_MIGRATIONS.
    expect(failed).toMatchInlineSnapshot(`
      [
        "20260223000002_fix_search_messages_rpc.sql",
        "20260224000000_performance_indexes_and_rls_cache.sql",
        "20260224000001_rls_use_get_user_org_id.sql",
        "20260409120000_hitl_pending_alerts.sql",
      ]
    `);
  });

  isolationTests(() => db);
});
