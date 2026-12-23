-- Ninguém vira admin nem troca de organização sozinho.
--
-- 1. handle_new_user lia role e organization_id de raw_user_meta_data, que quem
--    se cadastra escolhe.
-- 2. profiles_update deixava o usuário trocar o próprio role e organization_id.
-- 3. organizations tinha acesso total para qualquer usuário autenticado.
--
-- Depende só do schema_init: o instalador aplica os dois arquivos.
-- Pode rodar mais de uma vez.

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
