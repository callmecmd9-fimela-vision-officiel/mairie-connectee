-- =====================================================================
-- Tests RLS / droits - assistant virtuel (lots 1 à 3)
-- Tout est exécuté dans une transaction annulée à la fin : aucune donnée conservée.
-- Lancer (rôle postgres) :
--   psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f supabase/tests/assistant_rls.sql
-- Un test raté lève "FAIL : ..." et arrête le script. Succès = "OK : ..." partout, puis ROLLBACK.
-- ADAPTER : colonnes obligatoires de communes / profiles / auth.users dans la section fixtures.
-- =====================================================================
begin;

-- ---------------------------------------------------------------------
-- Helpers (schéma temporaire, annulé avec la transaction)
-- ---------------------------------------------------------------------
create schema tmp_t;
grant usage on schema tmp_t to authenticated, anon, service_role;

create function tmp_t.expect_denied(q text, label text) returns void language plpgsql as $$
begin
  begin
    execute q;
  exception when insufficient_privilege then
    raise notice 'OK   : %', label;
    return;
  end;
  raise exception 'FAIL : % (accès accordé alors qu''il devait être refusé)', label;
end $$;

create function tmp_t.expect_rows(q text, n int, label text) returns void language plpgsql as $$
declare c int;
begin
  execute q;
  get diagnostics c = row_count;
  if c <> n then
    raise exception 'FAIL : % (attendu % ligne(s), obtenu %)', label, n, c;
  end if;
  raise notice 'OK   : %', label;
end $$;

create function tmp_t.as_user(uid uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', uid::text, true);
end $$;
grant execute on all functions in schema tmp_t to authenticated, anon, service_role;

-- ---------------------------------------------------------------------
-- Fixtures : 2 communes, 3 utilisateurs
--   A_maire (commune A, rôle autorisé), A_agent (commune A, rôle non autorisé), B_maire (commune B)
-- ---------------------------------------------------------------------
\set ca   '''aaaaaaaa-0000-0000-0000-00000000000a'''
\set cb   '''bbbbbbbb-0000-0000-0000-00000000000b'''
\set ua   '''aaaaaaaa-1111-1111-1111-111111111111'''
\set uag  '''aaaaaaaa-2222-2222-2222-222222222222'''
\set ub   '''bbbbbbbb-1111-1111-1111-111111111111'''

insert into public.communes (id) values (:ca), (:cb);                                    -- ADAPTER (nom, etc.)
insert into auth.users (id, aud, role, email) values
  (:ua,  'authenticated', 'authenticated', 'a_maire@test.local'),
  (:uag, 'authenticated', 'authenticated', 'a_agent@test.local'),
  (:ub,  'authenticated', 'authenticated', 'b_maire@test.local');
insert into public.profiles (id, commune_id, role) values                                -- ADAPTER
  (:ua,  :ca, 'maire'),
  (:uag, :ca, 'agent'),
  (:ub,  :cb, 'maire')
on conflict (id) do update set commune_id = excluded.commune_id, role = excluded.role;  -- un trigger sur auth.users peut déjà créer le profil

-- Configs créées côté serveur (le menu par défaut est semé par trigger)
insert into public.assistant_configs (commune_id, wa_phone_number_id) values (:ca, '111111111111'), (:cb, '222222222222');
insert into public.assistant_erreurs (commune_id, code) values (:ca, 'test_a'), (:cb, 'test_b');
insert into public.assistant_conversations (commune_id, contact_hash) values (:ca, 'hash_a'), (:cb, 'hash_b');

-- ---------------------------------------------------------------------
-- 1. Utilisateur autorisé de la commune A
-- ---------------------------------------------------------------------
select tmp_t.as_user(:ua);
set local role authenticated;

select tmp_t.expect_rows('select commune_id from public.assistant_configs', 1, 'A_maire ne voit que sa config');
select tmp_t.expect_rows($q$select 1 from public.assistant_configs where commune_id = 'bbbbbbbb-0000-0000-0000-00000000000b'$q$, 0, 'A_maire ne voit pas la config de B');
select tmp_t.expect_rows('select 1 from public.assistant_menu_items', 4, 'A_maire voit uniquement les 4 lignes de menu de A');
select tmp_t.expect_denied('select 1 from public.assistant_conversations', 'conversations (hash des citoyens) illisibles côté client, même pour le maire');
select tmp_t.expect_denied('select 1 from public.assistant_messages', 'journal des messages illisible côté client (statistiques via assistant_stats)');
select tmp_t.expect_denied('truncate public.assistant_menu_items', 'TRUNCATE refusé (ignore le RLS)');
select tmp_t.expect_rows('select 1 from public.assistant_erreurs', 1, 'A_maire voit uniquement les erreurs de A');

select tmp_t.expect_denied('select token_secret_id from public.assistant_configs', 'token_secret_id illisible côté client');
select tmp_t.expect_denied('select quota_quotidien from public.assistant_configs', 'quota_quotidien illisible côté client');
select tmp_t.expect_denied($q$update public.assistant_configs set actif = true$q$, 'client ne peut pas activer l''assistant');
select tmp_t.expect_denied($q$update public.assistant_configs set wa_phone_number_id = '999'$q$, 'client ne peut pas changer le numéro');
select tmp_t.expect_denied($q$update public.assistant_configs set quota_quotidien = 1000000$q$, 'client ne peut pas changer le quota');
select tmp_t.expect_denied($q$update public.assistant_configs set token_secret_id = gen_random_uuid()$q$, 'client ne peut pas poser un token_secret_id');
select tmp_t.expect_denied($q$insert into public.assistant_configs (commune_id) values (gen_random_uuid())$q$, 'client ne peut pas insérer une config');
select tmp_t.expect_denied('delete from public.assistant_configs', 'client ne peut pas supprimer une config');

select tmp_t.expect_rows($q$update public.assistant_configs set message_accueil = 'Bonjour test'$q$, 1, 'A_maire modifie le message d''accueil de A uniquement');
select tmp_t.expect_rows($q$update public.assistant_menu_items set libelle = 'Menu modifié' where code = '1'$q$, 1, 'A_maire modifie son menu');
select tmp_t.expect_rows($q$update public.assistant_menu_items set libelle = 'Pirate' where commune_id = 'bbbbbbbb-0000-0000-0000-00000000000b'$q$, 0, 'A_maire ne modifie pas le menu de B');
select tmp_t.expect_denied($q$insert into public.assistant_menu_items (commune_id, code, libelle, action) values ('bbbbbbbb-0000-0000-0000-00000000000b', '9', 'Intrus', 'REPONSE')$q$, 'A_maire ne crée pas de menu dans B');

select tmp_t.expect_denied($q$insert into public.assistant_messages (commune_id, wa_message_id, direction) values ('aaaaaaaa-0000-0000-0000-00000000000a', 'x', 'in')$q$, 'client ne peut pas écrire dans assistant_messages');
select tmp_t.expect_denied($q$insert into public.assistant_conversations (commune_id, contact_hash) values ('aaaaaaaa-0000-0000-0000-00000000000a', 'x')$q$, 'client ne peut pas écrire dans assistant_conversations');
select tmp_t.expect_denied($q$insert into public.assistant_erreurs (commune_id, code) values ('aaaaaaaa-0000-0000-0000-00000000000a', 'x')$q$, 'client ne peut pas écrire dans assistant_erreurs');
select tmp_t.expect_denied('select 1 from public.assistant_rate_limits', 'assistant_rate_limits inaccessible');
select tmp_t.expect_denied('select 1 from public.assistant_admin_roles', 'assistant_admin_roles inaccessible');

select tmp_t.expect_denied($q$select public.assistant_get_token('aaaaaaaa-0000-0000-0000-00000000000a')$q$, 'assistant_get_token interdit au client');
select tmp_t.expect_denied($q$select public.assistant_set_token('aaaaaaaa-0000-0000-0000-00000000000a', 'x')$q$, 'assistant_set_token interdit au client');
select tmp_t.expect_denied($q$select public.assistant_user_context('aaaaaaaa-1111-1111-1111-111111111111')$q$, 'assistant_user_context interdit au client');
select tmp_t.expect_denied($q$select public.assistant_rate_limit_hit('aaaaaaaa-0000-0000-0000-00000000000a', 'x')$q$, 'assistant_rate_limit_hit interdit au client');

reset role;

-- ---------------------------------------------------------------------
-- 2. Utilisateur NON autorisé de la commune A (rôle agent)
-- ---------------------------------------------------------------------
select tmp_t.as_user(:uag);
set local role authenticated;

select tmp_t.expect_rows('select 1 from public.assistant_configs', 1, 'A_agent lit la config de sa commune');
select tmp_t.expect_rows($q$update public.assistant_configs set message_accueil = 'Intrus'$q$, 0, 'A_agent ne modifie pas la config (rôle non autorisé)');
select tmp_t.expect_rows($q$update public.assistant_menu_items set libelle = 'Intrus'$q$, 0, 'A_agent ne modifie pas le menu');
select tmp_t.expect_denied($q$insert into public.assistant_menu_items (commune_id, code, libelle, action) values ('aaaaaaaa-0000-0000-0000-00000000000a', '8', 'Intrus', 'REPONSE')$q$, 'A_agent ne crée pas de ligne de menu');
select tmp_t.expect_rows('delete from public.assistant_menu_items', 0, 'A_agent ne supprime pas de menu');
select tmp_t.expect_rows('select 1 from public.assistant_erreurs', 0, 'A_agent ne voit pas le journal d''erreurs');

reset role;

-- ---------------------------------------------------------------------
-- 3. Utilisateur de la commune B : isolation inverse
-- ---------------------------------------------------------------------
select tmp_t.as_user(:ub);
set local role authenticated;

select tmp_t.expect_rows($q$select 1 from public.assistant_configs where commune_id = 'aaaaaaaa-0000-0000-0000-00000000000a'$q$, 0, 'B_maire ne voit pas la config de A');
select tmp_t.expect_denied($q$select 1 from public.assistant_conversations where commune_id = 'aaaaaaaa-0000-0000-0000-00000000000a'$q$, 'B_maire ne lit pas les conversations de A');
select tmp_t.expect_rows($q$select 1 from public.assistant_erreurs where commune_id = 'aaaaaaaa-0000-0000-0000-00000000000a'$q$, 0, 'B_maire ne voit pas les erreurs de A');

reset role;

-- ---------------------------------------------------------------------
-- 4. Anonyme
-- ---------------------------------------------------------------------
set local role anon;
select tmp_t.expect_denied('select 1 from public.assistant_configs', 'anon ne lit pas assistant_configs');
select tmp_t.expect_denied('select 1 from public.assistant_menu_items', 'anon ne lit pas assistant_menu_items');
select tmp_t.expect_denied('select 1 from public.assistant_messages', 'anon ne lit pas assistant_messages');
reset role;

-- ---------------------------------------------------------------------
-- 5. service_role : accès fonctions serveur
-- ---------------------------------------------------------------------
set local role service_role;
select tmp_t.expect_rows($q$select * from public.assistant_user_context('aaaaaaaa-1111-1111-1111-111111111111')$q$, 1, 'service_role lit le contexte utilisateur');
reset role;

do $$
declare ctx record;
begin
  select * into ctx from public.assistant_user_context('aaaaaaaa-1111-1111-1111-111111111111');
  if not ctx.can_manage then raise exception 'FAIL : maire doit pouvoir gérer'; end if;
  select * into ctx from public.assistant_user_context('aaaaaaaa-2222-2222-2222-222222222222');
  if ctx.can_manage then raise exception 'FAIL : agent ne doit pas pouvoir gérer'; end if;
  raise notice 'OK   : assistant_user_context renvoie les bons droits';
end $$;

rollback;
\echo 'Tous les tests RLS sont passés (transaction annulée).'
