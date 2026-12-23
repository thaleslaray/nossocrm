-- Ninguém vira admin nem troca de organização sozinho.
--
-- 1. handle_new_user lia role e organization_id de raw_user_meta_data, que quem
--    se cadastra escolhe.
-- 2. profiles_update deixava o usuário trocar o próprio role e organization_id.
-- 3. organizations tinha acesso total para qualquer usuário autenticado.
--
-- 4. No schema_init, contatos, negócios e as demais tabelas eram abertos a
--    qualquer usuário autenticado. O instalador não aplica as migrations que
--    corrigiam isso (a sequência não roda do zero), então a correção vem aqui.
--
-- Depende só do schema_init: o instalador aplica os dois arquivos.
-- Pode rodar mais de uma vez, e de novo depois de aplicar as migrations antigas.
-- Nas tabelas do item 4, só troca a política que ainda estiver aberta.

-- 1. Perfil novo nasce sem poder. Só raw_app_meta_data (gravado apenas pelo
--    servidor) define papel e organização. Os fluxos do servidor (instalador,
--    setup e convite) gravam os dois em profiles logo depois de criar o usuário.
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS trigger AS $$
BEGIN
    INSERT INTO public.profiles (id, email, name, avatar, role, organization_id)
    VALUES (
        new.id,
        new.email,
        COALESCE(new.raw_user_meta_data->>'name', new.raw_user_meta_data->>'full_name', split_part(new.email, '@', 1)),
        new.raw_user_meta_data->>'avatar_url',
        COALESCE(new.raw_app_meta_data->>'role', 'user'),
        (new.raw_app_meta_data->>'organization_id')::uuid
    );

    INSERT INTO public.user_settings (user_id)
    VALUES (new.id)
    ON CONFLICT (user_id) DO NOTHING;

    RETURN new;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = '';

-- 2. O usuário só atualiza os dados pessoais. role, organization_id, id e email
--    ficam para o service role (e para o gatilho de troca de e-mail).
REVOKE UPDATE ON public.profiles FROM PUBLIC, anon, authenticated;
GRANT UPDATE (name, avatar, avatar_url, first_name, last_name, nickname, phone, updated_at)
    ON public.profiles TO authenticated;

-- 3. Cada um vê a própria organização; só o admin dela altera. Criar e apagar
--    organização é tarefa do servidor (service role).
DROP POLICY IF EXISTS "authenticated_access" ON public.organizations;
DROP POLICY IF EXISTS "organizations_select_own" ON public.organizations;
CREATE POLICY "organizations_select_own" ON public.organizations
    FOR SELECT TO authenticated
    USING (
        deleted_at IS NULL
        AND id = (SELECT p.organization_id FROM public.profiles p WHERE p.id = (SELECT auth.uid()))
    );

DROP POLICY IF EXISTS "organizations_update_admin" ON public.organizations;
CREATE POLICY "organizations_update_admin" ON public.organizations
    FOR UPDATE TO authenticated
    USING (
        id = (SELECT p.organization_id FROM public.profiles p WHERE p.id = (SELECT auth.uid()) AND p.role = 'admin')
    )
    WITH CHECK (
        id = (SELECT p.organization_id FROM public.profiles p WHERE p.id = (SELECT auth.uid()) AND p.role = 'admin')
    );

-- Organização do usuário logado, lida de profiles. SECURITY DEFINER para poder
-- ser usada na política do próprio profiles sem recursão.
CREATE OR REPLACE FUNCTION public.current_profile_org_id()
RETURNS uuid
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
AS $$ SELECT organization_id FROM public.profiles WHERE id = auth.uid() $$;
REVOKE ALL ON FUNCTION public.current_profile_org_id() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.current_profile_org_id() TO authenticated, service_role;

-- A tela nem sempre manda organization_id; preenche com a de quem está logado.
CREATE OR REPLACE FUNCTION public.fill_organization_id()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
BEGIN
    IF NEW.organization_id IS NULL THEN
        NEW.organization_id := public.current_profile_org_id();
    END IF;
    RETURN NEW;
END;
$$;

DO $$
DECLARE
    org_check constant text := 'organization_id = (SELECT public.current_profile_org_id())';
    user_check constant text := 'user_id = (SELECT auth.uid())';
    deal_check constant text := 'EXISTS (SELECT 1 FROM public.deals d WHERE d.id = deal_id AND d.organization_id = (SELECT public.current_profile_org_id()))';
    one_org uuid;
    t text;
    p text;
    opened boolean;
BEGIN
    IF (SELECT count(*) FROM public.organizations) = 1 THEN
        SELECT id INTO one_org FROM public.organizations;
    END IF;

    -- Tabelas com organization_id
    FOREACH t IN ARRAY ARRAY[
        'activities', 'boards', 'board_stages', 'contacts', 'crm_companies', 'custom_field_definitions',
        'deals', 'deal_items', 'leads', 'products', 'tags', 'system_notifications'
    ] LOOP
        opened := false;
        FOR p IN
            SELECT policyname FROM pg_policies
            WHERE schemaname = 'public' AND tablename = t AND policyname IN (
                'Enable all access for authenticated users',
                'Enable read access for authenticated users',
                'Enable insert access for authenticated users',
                'Enable update access for authenticated users',
                'Enable delete access for authenticated users')
        LOOP
            EXECUTE format('DROP POLICY %I ON public.%I', p, t);
            opened := true;
        END LOOP;
        CONTINUE WHEN NOT opened;

        -- Registros antigos sem organização sumiriam da tela. Com uma organização
        -- só, são dela. Com mais de uma, ficam para o dono do banco decidir.
        IF one_org IS NOT NULL THEN
            EXECUTE format('UPDATE public.%I SET organization_id = $1 WHERE organization_id IS NULL', t) USING one_org;
        END IF;

        EXECUTE format('DROP TRIGGER IF EXISTS %I ON public.%I', t || '_fill_org_id', t);
        EXECUTE format(
            'CREATE TRIGGER %I BEFORE INSERT ON public.%I FOR EACH ROW EXECUTE FUNCTION public.fill_organization_id()',
            t || '_fill_org_id', t);
        EXECUTE format('CREATE POLICY %I ON public.%I FOR ALL TO authenticated USING (%s) WITH CHECK (%s)',
            t || '_org_scope', t, org_check, org_check);
    END LOOP;

    -- Tabelas do próprio usuário
    FOREACH t IN ARRAY ARRAY[
        'ai_audio_notes', 'ai_conversations', 'ai_decisions', 'ai_suggestion_interactions', 'user_consents'
    ] LOOP
        IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = t
                   AND policyname = 'Enable all access for authenticated users') THEN
            EXECUTE format('DROP POLICY "Enable all access for authenticated users" ON public.%I', t);
            EXECUTE format('CREATE POLICY %I ON public.%I FOR ALL TO authenticated USING (%s) WITH CHECK (%s)',
                t || '_own', t, user_check, user_check);
        END IF;
    END LOOP;

    -- Anotações e arquivos seguem a organização do negócio
    FOREACH t IN ARRAY ARRAY['deal_notes', 'deal_files'] LOOP
        p := CASE t WHEN 'deal_notes' THEN 'deal_notes_access' ELSE 'deal_files_access' END;
        IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = t AND policyname = p) THEN
            EXECUTE format('DROP POLICY %I ON public.%I', p, t);
            EXECUTE format('CREATE POLICY %I ON public.%I FOR ALL TO authenticated USING (%s) WITH CHECK (%s)',
                t || '_org_scope', t, deal_check, deal_check);
        END IF;
    END LOOP;

    -- Registros de auditoria e alertas: ler os da organização
    FOREACH t IN ARRAY ARRAY['audit_logs', 'security_alerts'] LOOP
        IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = t
                   AND policyname = 'Enable all access for authenticated users') THEN
            EXECUTE format('DROP POLICY "Enable all access for authenticated users" ON public.%I', t);
            EXECUTE format('CREATE POLICY %I ON public.%I FOR SELECT TO authenticated USING (%s)',
                t || '_org_read', t, org_check);
            IF t = 'audit_logs' THEN
                -- a tela de consentimento grava o próprio registro
                CREATE POLICY "audit_logs_insert_own" ON public.audit_logs FOR INSERT TO authenticated
                    WITH CHECK (user_id = (SELECT auth.uid())
                        AND (organization_id IS NULL OR organization_id = (SELECT public.current_profile_org_id())));
            END IF;
        END IF;
    END LOOP;

    -- Estágios globais (sem organização): todos leem, admin altera
    IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'lifecycle_stages'
               AND policyname = 'Enable all access for authenticated users') THEN
        DROP POLICY "Enable all access for authenticated users" ON public.lifecycle_stages;
        CREATE POLICY "lifecycle_stages_read" ON public.lifecycle_stages FOR SELECT TO authenticated USING (true);
        CREATE POLICY "lifecycle_stages_admin" ON public.lifecycle_stages FOR ALL TO authenticated
            USING (EXISTS (SELECT 1 FROM public.profiles WHERE id = (SELECT auth.uid()) AND role = 'admin'))
            WITH CHECK (EXISTS (SELECT 1 FROM public.profiles WHERE id = (SELECT auth.uid()) AND role = 'admin'));
    END IF;

    -- rate_limits é só do servidor
    DROP POLICY IF EXISTS "Enable all access for authenticated users" ON public.rate_limits;

    -- Arquivos dos negócios no Storage: o caminho começa com o id do negócio
    IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'storage' AND tablename = 'objects'
               AND policyname = 'deal_files_read') THEN
        DROP POLICY IF EXISTS "deal_files_upload" ON storage.objects;
        DROP POLICY IF EXISTS "deal_files_read" ON storage.objects;
        DROP POLICY IF EXISTS "deal_files_delete" ON storage.objects;
        DROP POLICY IF EXISTS "deal_files_org_scope" ON storage.objects;
        CREATE POLICY "deal_files_org_scope" ON storage.objects FOR ALL TO authenticated
            USING (bucket_id = 'deal-files' AND EXISTS (
                SELECT 1 FROM public.deals d
                WHERE d.id::text = (storage.foldername(objects.name))[1]
                  AND d.organization_id = (SELECT public.current_profile_org_id())))
            WITH CHECK (bucket_id = 'deal-files' AND EXISTS (
                SELECT 1 FROM public.deals d
                WHERE d.id::text = (storage.foldername(objects.name))[1]
                  AND d.organization_id = (SELECT public.current_profile_org_id())));
    END IF;
END $$;

-- Perfis: cada um vê o seu e os da própria organização.
DROP POLICY IF EXISTS "profiles_select" ON public.profiles;
CREATE POLICY "profiles_select" ON public.profiles
    FOR SELECT TO authenticated
    USING (id = (SELECT auth.uid()) OR organization_id = (SELECT public.current_profile_org_id()));

-- Convites: o código de um convite de admin vale como promoção, então só admin lê.
DROP POLICY IF EXISTS "Members can view organization invites" ON public.organization_invites;
DROP POLICY IF EXISTS "organization_invites_select" ON public.organization_invites;
DROP POLICY IF EXISTS "organization_invites_admin_select" ON public.organization_invites;
CREATE POLICY "organization_invites_admin_select" ON public.organization_invites
    FOR SELECT TO authenticated
    USING (EXISTS (SELECT 1 FROM public.profiles p WHERE p.id = (SELECT auth.uid())
        AND p.role = 'admin' AND p.organization_id = organization_invites.organization_id));

-- Estas funções ignoravam as políticas. Passam a valer as de quem chama.
ALTER FUNCTION public.mark_deal_won(uuid) SECURITY INVOKER;
ALTER FUNCTION public.mark_deal_lost(uuid, text) SECURITY INVOKER;
ALTER FUNCTION public.reopen_deal(uuid) SECURITY INVOKER;
ALTER FUNCTION public.get_dashboard_stats() SECURITY INVOKER;
ALTER FUNCTION public.get_contact_stage_counts() SECURITY INVOKER;
