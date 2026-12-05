-- =====================================================================
-- Tests lots 6-7 : demandes d'agent (droits, isolation entre communes, STOP) et statistiques
-- Transaction annulée à la fin. Base de DÉVELOPPEMENT, rôle postgres :
--   psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f supabase/tests/assistant_agent.sql
-- ADAPTER : colonnes obligatoires de communes / profiles / auth.users, valeurs de profiles.role.
-- =====================================================================
begin;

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

create function tmp_t.expect_eq(actual anyelement, expected anyelement, label text) returns void language plpgsql as $$
begin
  if actual is distinct from expected then
    raise exception 'FAIL : % (attendu %, obtenu %)', label, expected, actual;
  end if;
  raise notice 'OK   : %', label;
end $$;

create function tmp_t.as_user(uid uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', uid::text, true);
end $$;
grant execute on all functions in schema tmp_t to authenticated, anon, service_role;

\set ca  '''aaaaaaaa-0000-0000-0000-00000000000a'''
\set cb  '''bbbbbbbb-0000-0000-0000-00000000000b'''
\set uag '''aaaaaaaa-2222-2222-2222-222222222222'''
\set uci '''aaaaaaaa-3333-3333-3333-333333333333'''
\set ub  '''bbbbbbbb-2222-2222-2222-222222222222'''
\set h1  '''1111111111111111111111111111111111111111111111111111111111111111'''

insert into public.communes (id) values (:ca), (:cb);                                         -- ADAPTER
insert into auth.users (id, aud, role, email) values
  (:uag, 'authenticated', 'authenticated', 'agent_a@test.local'),
  (:uci, 'authenticated', 'authenticated', 'citoyen_a@test.local'),
  (:ub,  'authenticated', 'authenticated', 'agent_b@test.local');
insert into public.profiles (id, commune_id, role) values (:uag, :ca, 'agent'), (:uci, :ca, 'citoyen'), (:ub, :cb, 'agent')  -- ADAPTER
  on conflict (id) do update set commune_id = excluded.commune_id, role = excluded.role;
insert into public.assistant_configs (commune_id, wa_phone_number_id) values (:ca, '111111111111'), (:cb, '222222222222');

-- Création côté serveur (service_role = postgres ici)
select public.assistant_handoff_open(:ca, :h1, 'v1:chiffre');
select public.assistant_handoff_message_in(:ca, :h1, 'Bonjour');
select tmp_t.expect_eq((select count(*) from public.assistant_handoff_messages)::int, 1, 'message du citoyen enregistré');
select tmp_t.expect_eq(public.assistant_handoff_message_in(:ca, repeat('9', 64), 'x'), false, 'message sans demande ouverte : refusé');
select tmp_t.expect_eq((select count(*) from public.assistant_handoffs where contact_hash = :h1)::int, 1, 'une seule demande ouverte par citoyen');
select public.assistant_handoff_open(:ca, :h1, 'v1:chiffre2');
select tmp_t.expect_eq((select count(*) from public.assistant_handoffs where contact_hash = :h1)::int, 1, 'ré-ouverture : pas de doublon');

-- Agent de la commune A
select tmp_t.as_user(:uag);
set local role authenticated;
select tmp_t.expect_eq((select count(*) from public.assistant_handoffs)::int, 1, 'agent A voit la demande de sa commune');
select tmp_t.expect_eq((select count(*) from public.assistant_handoff_messages)::int, 1, 'agent A voit les messages');
select tmp_t.expect_denied('select msisdn_chiffre from public.assistant_handoffs', 'numéro chiffré illisible côté client');
select tmp_t.expect_denied($q$update public.assistant_handoffs set statut = 'clos'$q$, 'client ne modifie pas une demande');
select tmp_t.expect_denied($q$insert into public.assistant_handoff_messages (commune_id, handoff_id, direction, contenu) select commune_id, id, 'out', 'x' from public.assistant_handoffs$q$, 'client n''écrit pas de message');
select tmp_t.expect_denied($q$select public.assistant_handoff_open('aaaaaaaa-0000-0000-0000-00000000000a', repeat('1',64), 'x')$q$, 'fonctions serveur interdites au client');
select tmp_t.expect_denied($q$select public.assistant_stats(30)$q$, 'agent sans droit de gestion : pas de statistiques');
reset role;

-- Citoyen de la commune A (rôle sans droit agent) : rien
select tmp_t.as_user(:uci);
set local role authenticated;
select tmp_t.expect_eq((select count(*) from public.assistant_handoffs)::int, 0, 'rôle non agent : aucune demande visible');
reset role;

-- Agent de la commune B : isolation
select tmp_t.as_user(:ub);
set local role authenticated;
select tmp_t.expect_eq((select count(*) from public.assistant_handoffs)::int, 0, 'agent B ne voit pas la commune A');
select tmp_t.expect_eq((select count(*) from public.assistant_handoff_messages)::int, 0, 'agent B ne voit pas les messages de A');
reset role;

-- Clôture : le numéro chiffré est effacé
select public.assistant_handoff_close(:ca, (select id from public.assistant_handoffs where contact_hash = :h1));
select tmp_t.expect_eq((select msisdn_chiffre from public.assistant_handoffs where contact_hash = :h1), null::text, 'clôture : numéro effacé');

-- STOP : tout est supprimé, même sans consentement aux alertes
select public.assistant_handoff_open(:ca, :h1, 'v1:chiffre3');
select public.assistant_opt_out(:ca, :h1);
select tmp_t.expect_eq((select count(*) from public.assistant_handoffs where contact_hash = :h1)::int, 0, 'STOP : demandes supprimées');
select tmp_t.expect_eq((select count(*) from public.assistant_handoff_messages)::int, 0, 'STOP : échanges supprimés');

-- Statistiques : rôle de gestion de la commune A uniquement
insert into public.profiles (id, commune_id, role) values (:uci, :ca, 'maire')                -- ADAPTER : rôle présent dans assistant_admin_roles
  on conflict (id) do update set role = excluded.role;
insert into public.assistant_messages (commune_id, wa_message_id, direction, type, action, statut)
  values (:ca, 'w1', 'in', 'text', 'NON_COMPRIS', 'traite'), (:ca, 'w2', 'in', 'text', 'TARIFS', 'traite'), (:cb, 'w3', 'in', 'text', 'TARIFS', 'traite');
select tmp_t.as_user(:uci);
set local role authenticated;
select tmp_t.expect_eq((public.assistant_stats(30)->>'messages')::int, 2, 'statistiques : uniquement la commune de l''appelant');
select tmp_t.expect_eq((public.assistant_stats(30)->>'non_compris')::int, 1, 'statistiques : messages non compris comptés');
select tmp_t.expect_eq((public.assistant_stats(30)->'par_action'->>'TARIFS')::int, 1, 'statistiques : répartition par action');
reset role;

rollback;
