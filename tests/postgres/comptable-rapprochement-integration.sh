#!/usr/bin/env bash
# Séparation ordonnateur / comptable : gardes SQL du rapprochement de caisse (migration 20261211000600).
set -euo pipefail
: "${PGHOST:?}" "${PGPORT:?}" "${PGUSER:?}" "${PGPASSWORD:?}" "${PGDATABASE:?}"
export PGSSLMODE=disable
export PGOPTIONS="-c client_min_messages=warning"
cd "$(dirname "$0")/../.."
MIG=${MIG:-supabase/migrations/20261211000600_comptable_rapprochement_caisse.sql}
ENC=supabase/migrations/20261202001800_p1_rpc_encaisser_demande.sql

psql -X -q -At -v ON_ERROR_STOP=1 <<'SQL'
do $roles$
begin
  if not exists (select 1 from pg_catalog.pg_roles where rolname = 'anon') then create role anon nologin; end if;
  if not exists (select 1 from pg_catalog.pg_roles where rolname = 'authenticated') then create role authenticated nologin; end if;
  if not exists (select 1 from pg_catalog.pg_roles where rolname = 'service_role') then create role service_role nologin; end if;
end
$roles$;
drop schema if exists public cascade; create schema public;
drop schema if exists private cascade; create schema private;
drop schema if exists auth cascade; create schema auth;
drop schema if exists tst cascade;
grant usage on schema public, private, auth to authenticated, anon;

create table auth.users (id uuid primary key, email text unique);
create function auth.jwt() returns jsonb language sql stable as $$ select coalesce(nullif(current_setting('request.jwt.claims', true), ''), '{}')::jsonb $$;
create function auth.uid() returns uuid language sql stable as $$ select nullif(auth.jwt() ->> 'sub', '')::uuid $$;
create function private.my_commune() returns uuid language sql stable set search_path = ''
  as $$ select nullif(current_setting('test.commune', true), '')::uuid $$;
create function private.my_role() returns text language sql stable set search_path = ''
  as $$ select nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'app_role' $$;
create function private.hors_maintenance() returns boolean language sql stable set search_path = ''
  as $$ select true $$;
create function private.audit() returns trigger language plpgsql as $$ begin return coalesce(new, old); end $$;
grant execute on all functions in schema private, auth to authenticated, anon;

create table public.communes (id uuid primary key);
create table public.profiles (id uuid primary key, role text not null, commune_id uuid);
-- Tables existantes simulées au pire cas : une politique PERMISSIVE d'écriture ouverte à tous les connectés.
do $$
declare t text;
begin
  create table public.demandes (id uuid primary key default gen_random_uuid(), commune_id uuid not null, statut text default 'a_payer', montant numeric);
  create table public.paiements_taxes (id uuid primary key default gen_random_uuid(), commune_id uuid not null, montant numeric not null,
    statut text not null default 'en_attente', source text, date_paiement timestamptz, created_at timestamptz not null default now());
  create table public.quittances (id uuid primary key default gen_random_uuid(), commune_id uuid not null);
  create table public.roles_imposition (id uuid primary key default gen_random_uuid(), commune_id uuid not null);
  create table public.taxes_locales (id uuid primary key default gen_random_uuid(), commune_id uuid not null);
  create table public.contribuables (id uuid primary key default gen_random_uuid(), commune_id uuid not null);
  create table public.tarifs_demarches (id uuid primary key default gen_random_uuid(), commune_id uuid not null);
  create table public.occupations_domaine_public (id uuid primary key default gen_random_uuid(), commune_id uuid not null);
  foreach t in array array['demandes','paiements_taxes','quittances','roles_imposition','taxes_locales','contribuables','tarifs_demarches','occupations_domaine_public'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('grant select, insert, update, delete on public.%I to authenticated', t);
    -- pire cas : écriture permissive ouverte à tous les connectés ; lecture réservée au personnel existant de la commune
    execute format('create policy perm_ins on public.%I for insert to authenticated with check (true)', t);
    execute format('create policy perm_upd on public.%I for update to authenticated using (true) with check (true)', t);
    execute format('create policy perm_del on public.%I for delete to authenticated using (true)', t);
    execute format('create policy staff_sel on public.%I for select to authenticated using ((select private.my_role()) in (''maire'',''finances'') and commune_id = (select private.my_commune()))', t);
  end loop;
end $$;
SQL

# encaisser_demande réelle (extraite de la migration 001800) : préserve la branche « comptable » avant correctif.
psql -X -q -At -v ON_ERROR_STOP=1 <<'SQL'
create sequence public.quittances_num_seq;
SQL
awk '/^create or replace function public.encaisser_demande/{p=1} p{print} p&&/^end \$\$;/{exit}' "$ENC" | psql -X -v ON_ERROR_STOP=1
psql -X -v ON_ERROR_STOP=1 -c "grant execute on function public.encaisser_demande(uuid, numeric, text, text) to authenticated;"
psql -X -At -c "select case when pg_get_functiondef('public.encaisser_demande(uuid, numeric, text, text)'::regprocedure) ~ '''comptable''' then 'AVANT: branche comptable présente' else 'ERREUR: branche absente' end"

# Application de la migration, deux fois (idempotence).
PGOPTIONS="-c client_min_messages=warning" psql -X -v ON_ERROR_STOP=1 -q -f "$MIG"
PGOPTIONS="-c client_min_messages=warning" psql -X -v ON_ERROR_STOP=1 -q -f "$MIG"

psql -X -q -At -v ON_ERROR_STOP=1 <<'SQL'
-- Utilitaires de test -------------------------------------------------------------------------------------------------
create schema tst; grant usage on schema tst to authenticated;
create function tst.as_(p_role text, p_uid uuid, p_commune uuid) returns void language plpgsql as $$
begin
  reset role;
  perform set_config('request.jwt.claims', jsonb_build_object('app_role', p_role, 'sub', p_uid)::text, false);
  perform set_config('test.commune', p_commune::text, false);
  execute 'set role authenticated';
end $$;
create function tst.su() returns void language plpgsql as $$ begin reset role; end $$;
-- exige l'erreur de SQLSTATE p_state
create function tst.expect_err(p_sql text, p_state text, p_msg text) returns void language plpgsql as $$
declare v_state text; v_ok boolean := false;
begin
  begin
    execute p_sql;
  exception when others then
    v_state := sqlstate; v_ok := true;
  end;
  if not v_ok then raise exception 'ECHEC (aucune erreur) : %', p_msg; end if;
  if v_state <> p_state then raise exception 'ECHEC (SQLSTATE % au lieu de %) : %', v_state, p_state, p_msg; end if;
end $$;
-- exige exactement p_n lignes affectées / lues
create function tst.expect_rows(p_sql text, p_n int, p_msg text) returns void language plpgsql as $$
declare n int;
begin
  execute p_sql;
  get diagnostics n = row_count;
  if n <> p_n then raise exception 'ECHEC (% lignes au lieu de %) : %', n, p_n, p_msg; end if;
end $$;
create function tst.expect_some(p_sql text, p_msg text) returns void language plpgsql as $$
declare n int;
begin
  execute p_sql;
  get diagnostics n = row_count;
  if n < 1 then raise exception 'ECHEC (0 ligne) : %', p_msg; end if;
end $$;
grant execute on all functions in schema tst to authenticated;

-- Données --------------------------------------------------------------------------------------------------------------
insert into public.communes values ('11111111-1111-4111-8111-111111111111'), ('22222222-2222-4222-8222-222222222222');
insert into auth.users(id, email) values
  ('a0000000-0000-4000-8000-000000000001', 'comptable1@t.test'), ('a0000000-0000-4000-8000-000000000002', 'comptable2@t.test'),
  ('a0000000-0000-4000-8000-000000000003', 'maire1@t.test'), ('a0000000-0000-4000-8000-000000000004', 'finances1@t.test');
insert into public.paiements_taxes(commune_id, montant, statut, source, created_at) values
  ('11111111-1111-4111-8111-111111111111', 15000, 'paye', 'guichet', now()),
  ('11111111-1111-4111-8111-111111111111', 5000, 'paye', 'guichet', now()),
  ('11111111-1111-4111-8111-111111111111', 9999, 'en_attente', 'guichet', now()),
  ('11111111-1111-4111-8111-111111111111', 7000, 'paye', 'guichet', now() - interval '1 day'),
  ('22222222-2222-4222-8222-222222222222', 3000, 'paye', 'guichet', now());
insert into public.demandes(commune_id) values ('11111111-1111-4111-8111-111111111111');
insert into public.quittances(commune_id) values ('11111111-1111-4111-8111-111111111111'), ('22222222-2222-4222-8222-222222222222');
insert into public.roles_imposition(commune_id) values ('11111111-1111-4111-8111-111111111111');

-- Pilote : la migration a retiré la branche « comptable » de encaisser_demande
do $$ begin
  if pg_get_functiondef('public.encaisser_demande(uuid, numeric, text, text)'::regprocedure) ~ '''comptable''' then
    raise exception 'encaisser_demande accepte encore comptable'; end if;
end $$;

-- 1) Contrainte de rôle -----------------------------------------------------------------------------------------------
insert into public.profiles(id, role, commune_id) values ('a0000000-0000-4000-8000-000000000001', 'comptable', '11111111-1111-4111-8111-111111111111');
select tst.expect_err($q$insert into public.profiles(id, role) values (gen_random_uuid(), 'inconnu')$q$, '23514', 'rôle inconnu refusé par profiles_role_check');

-- 2) Saisie par le comptable : total_attendu et écart calculés par le serveur -------------------------------------------
select tst.as_('comptable', 'a0000000-0000-4000-8000-000000000001', '11111111-1111-4111-8111-111111111111');
select tst.expect_err($q$insert into public.rapprochements_caisse(date, total_verse, total_attendu) values (current_date, 1, 999999)$q$, '42501', 'total_attendu non saisissable par le client');
select tst.expect_err($q$insert into public.rapprochements_caisse(date, total_verse, ecart) values (current_date, 1, 5)$q$, '428C9', 'ecart non saisissable par le client');
select tst.expect_err($q$insert into public.rapprochements_caisse(date, total_verse, valide_par) values (current_date, 1, 'a0000000-0000-4000-8000-000000000001')$q$, '42501', 'valide_par non saisissable à la création');
select tst.expect_err($q$insert into public.rapprochements_caisse(date, total_verse) values (current_date + 1, 1)$q$, '22023', 'date future refusée');
select tst.expect_err($q$insert into public.rapprochements_caisse(date, total_verse) values (current_date, -5)$q$, '23514', 'total_verse négatif refusé');
insert into public.rapprochements_caisse(date, total_verse, justificatif) values (current_date, 19000, null);
insert into public.rapprochements_caisse(date, total_verse) values (current_date - 1, 7000);
select tst.su();
do $$ declare r public.rapprochements_caisse; begin
  select * into r from public.rapprochements_caisse where date = current_date;
  if r.total_attendu <> 20000 then raise exception 'total_attendu serveur = % (attendu 20000 : paye du jour de la commune seulement)', r.total_attendu; end if;
  if r.ecart <> -1000 then raise exception 'ecart serveur = % (attendu -1000)', r.ecart; end if;
  if r.commune_id <> '11111111-1111-4111-8111-111111111111' then raise exception 'commune_id par défaut incorrect'; end if;
  if r.saisi_par <> 'a0000000-0000-4000-8000-000000000001' then raise exception 'saisi_par doit être l''utilisateur connecté'; end if;
  select * into r from public.rapprochements_caisse where date = current_date - 1;
  if r.total_attendu <> 7000 or r.ecart <> 0 then raise exception 'rapprochement de la veille : attendu 7000 / ecart 0, obtenu % / %', r.total_attendu, r.ecart; end if;
end $$;
-- un seul rapprochement par commune et par jour
select tst.as_('comptable', 'a0000000-0000-4000-8000-000000000001', '11111111-1111-4111-8111-111111111111');
select tst.expect_err($q$insert into public.rapprochements_caisse(date, total_verse) values (current_date, 1)$q$, '23505', 'doublon commune/date refusé');
-- modification du brouillon : l'écart est recalculé par le serveur
select tst.expect_rows($q$update public.rapprochements_caisse set total_verse = 20500 where date = current_date$q$, 1, 'comptable modifie son brouillon');
select tst.expect_err($q$update public.rapprochements_caisse set total_attendu = 1 where date = current_date$q$, '42501', 'total_attendu non modifiable');
select tst.expect_err($q$update public.rapprochements_caisse set ecart = 0 where date = current_date$q$, '428C9', 'ecart non modifiable');
select tst.expect_err($q$update public.rapprochements_caisse set date = current_date - 5 where date = current_date$q$, '42501', 'date non modifiable (pas de privilège colonne)');
select tst.su();
do $$ begin
  if (select ecart from public.rapprochements_caisse where date = current_date) <> 500 then raise exception 'ecart non recalculé après modification (attendu 500)'; end if;
end $$;

-- 3) Le maire (ordonnateur) et les finances : lecture seule, aucune saisie ni validation ---------------------------------
select tst.as_('maire', 'a0000000-0000-4000-8000-000000000003', '11111111-1111-4111-8111-111111111111');
select tst.expect_rows($q$select * from public.rapprochements_caisse$q$, 2, 'le maire lit les rapprochements de sa commune');
select tst.expect_err($q$insert into public.rapprochements_caisse(date, total_verse) values (current_date - 2, 1)$q$, '42501', 'le maire ne saisit pas');
select tst.expect_rows($q$update public.rapprochements_caisse set total_verse = 1$q$, 0, 'le maire ne modifie pas (RLS)');
select tst.expect_rows($q$delete from public.rapprochements_caisse$q$, 0, 'le maire ne supprime pas (RLS)');
select tst.expect_err($q$update public.rapprochements_caisse set valide_par = 'a0000000-0000-4000-8000-000000000003'$q$, '42501', 'le maire ne pose pas valide_par (privilège colonne)');
select tst.expect_err($q$select public.valider_rapprochement_caisse((select id from public.rapprochements_caisse where date = current_date))$q$, '42501', 'le maire ne valide pas via la RPC');
select tst.as_('finances', 'a0000000-0000-4000-8000-000000000004', '11111111-1111-4111-8111-111111111111');
select tst.expect_rows($q$select * from public.rapprochements_caisse$q$, 2, 'les finances lisent');
select tst.expect_err($q$insert into public.rapprochements_caisse(date, total_verse) values (current_date - 2, 1)$q$, '42501', 'les finances ne saisissent pas');
select tst.expect_err($q$select public.valider_rapprochement_caisse((select id from public.rapprochements_caisse where date = current_date))$q$, '42501', 'les finances ne valident pas');
select tst.su();

-- 3b) Garde au niveau de la table (même si la RPC / les droits colonne étaient contournés : propriétaire de la table) -------
select set_config('app.rapprochement_rpc', '1', false);
do $$ begin perform set_config('request.jwt.claims', '{"app_role":"maire","sub":"a0000000-0000-4000-8000-000000000003"}', false); end $$;
select tst.expect_err($q$update public.rapprochements_caisse set valide_par = 'a0000000-0000-4000-8000-000000000003' where date = current_date$q$, '42501', 'trigger : le maire ne valide pas, même avec le drapeau RPC');
do $$ begin perform set_config('request.jwt.claims', '{"app_role":"comptable","sub":"a0000000-0000-4000-8000-000000000001"}', false); end $$;
select set_config('app.rapprochement_rpc', '', false);
select tst.expect_err($q$update public.rapprochements_caisse set valide_par = 'a0000000-0000-4000-8000-000000000001' where date = current_date$q$, '42501', 'trigger : validation hors RPC refusée, même pour le comptable');
select tst.expect_err($q$insert into public.rapprochements_caisse(commune_id, date, total_verse, valide_par, valide_le) values ('11111111-1111-4111-8111-111111111111', current_date - 9, 0, 'a0000000-0000-4000-8000-000000000001', now())$q$, '42501', 'trigger : création déjà validée refusée');

-- 4) Isolation entre communes ------------------------------------------------------------------------------------------
insert into public.profiles(id, role, commune_id) values ('a0000000-0000-4000-8000-000000000002', 'comptable', '22222222-2222-4222-8222-222222222222');
select tst.as_('comptable', 'a0000000-0000-4000-8000-000000000002', '22222222-2222-4222-8222-222222222222');
select tst.expect_rows($q$select * from public.rapprochements_caisse$q$, 0, 'comptable de la commune 2 ne voit rien de la commune 1');
select tst.expect_err($q$select public.valider_rapprochement_caisse((select id from public.rapprochements_caisse where date = current_date limit 1))$q$, '22023', 'RPC sur id invisible : identifiant null');
select tst.su();
create table tst.ids as select id from public.rapprochements_caisse where date = current_date;
grant select on tst.ids to authenticated;
select tst.as_('comptable', 'a0000000-0000-4000-8000-000000000002', '22222222-2222-4222-8222-222222222222');
select tst.expect_err($q$select public.valider_rapprochement_caisse((select id from tst.ids))$q$, 'P0002', 'comptable de la commune 2 ne valide pas un rapprochement de la commune 1');
select tst.expect_err($q$insert into public.rapprochements_caisse(commune_id, date, total_verse) values ('11111111-1111-4111-8111-111111111111', current_date - 3, 1)$q$, '42501', 'insertion dans une autre commune refusée');
select tst.su();

-- 5) Validation par le comptable ; écart non nul exige un justificatif --------------------------------------------------
select tst.as_('comptable', 'a0000000-0000-4000-8000-000000000001', '11111111-1111-4111-8111-111111111111');
select tst.expect_err($q$select public.valider_rapprochement_caisse((select id from tst.ids))$q$, '23514', 'écart non nul sans justificatif : validation refusée');
select tst.expect_rows($q$update public.rapprochements_caisse set justificatif = 'Bordereau de versement n° 123' where date = current_date$q$, 1, 'ajout du justificatif');
select tst.expect_rows($q$select public.valider_rapprochement_caisse((select id from tst.ids))$q$, 1, 'le comptable valide');
select tst.expect_rows($q$select public.valider_rapprochement_caisse((select id from public.rapprochements_caisse where date = current_date - 1))$q$, 1, 'validation sans écart (7000 = 7000), sans justificatif');
select tst.su();
do $$ declare r public.rapprochements_caisse; begin
  select * into r from public.rapprochements_caisse where date = current_date;
  if r.valide_par <> 'a0000000-0000-4000-8000-000000000001' or r.valide_le is null then raise exception 'valide_par / valide_le non posés'; end if;
  if r.ecart <> 500 or r.total_attendu <> 20000 then raise exception 'chiffres changés à la validation'; end if;
end $$;

-- 6) Immuabilité d'un rapprochement validé -----------------------------------------------------------------------------
select tst.as_('comptable', 'a0000000-0000-4000-8000-000000000001', '11111111-1111-4111-8111-111111111111');
select tst.expect_rows($q$update public.rapprochements_caisse set total_verse = 1 where date = current_date$q$, 0, 'comptable : plus de modification (RLS)');
select tst.expect_rows($q$delete from public.rapprochements_caisse where date = current_date$q$, 0, 'comptable : plus de suppression (RLS)');
select tst.expect_err($q$select public.valider_rapprochement_caisse((select id from tst.ids))$q$, '55000', 'double validation refusée');
select tst.su();
select tst.expect_err($q$update public.rapprochements_caisse set total_verse = 1 where date = current_date$q$, '55000', 'trigger : UPDATE refusé même au propriétaire');
select tst.expect_err($q$update public.rapprochements_caisse set justificatif = 'x', valide_par = null, valide_le = null where date = current_date$q$, '55000', 'trigger : dé-validation refusée');
select tst.expect_err($q$delete from public.rapprochements_caisse where date = current_date$q$, '55000', 'trigger : DELETE refusé même au propriétaire');
select tst.expect_err($q$truncate public.rapprochements_caisse$q$, '55000', 'TRUNCATE refusé');
select tst.expect_err($q$delete from public.communes where id = '11111111-1111-4111-8111-111111111111'$q$, '55000', 'suppression de commune en cascade bloquée par le rapprochement validé');

-- 7) Le comptable lit les encaissements, n'écrit ni demandes ni taxes (les finances, si : pas de régression) -------------
select tst.as_('comptable', 'a0000000-0000-4000-8000-000000000001', '11111111-1111-4111-8111-111111111111');
select tst.expect_rows($q$select * from public.paiements_taxes$q$, 4, 'lecture des paiements de SA commune (4 lignes, pas celle de la commune 2)');
select tst.expect_rows($q$select * from public.quittances$q$, 1, 'lecture des quittances de sa commune');
select tst.expect_rows($q$select * from public.roles_imposition$q$, 1, 'lecture des rôles d''imposition de sa commune');
select tst.expect_rows($q$select * from public.demandes$q$, 0, 'aucune lecture des demandes (données personnelles)');
do $$
declare t text; ins text;
begin
  foreach t in array array['demandes','paiements_taxes','quittances','roles_imposition','taxes_locales','contribuables','tarifs_demarches','occupations_domaine_public'] loop
    ins := case t when 'paiements_taxes' then 'insert into public.paiements_taxes(commune_id, montant) values (''11111111-1111-4111-8111-111111111111'', 1)'
      else format('insert into public.%I(commune_id) values (''11111111-1111-4111-8111-111111111111'')', t) end;
    perform tst.expect_err(ins, '42501', 'comptable : INSERT refusé sur ' || t);
    perform tst.expect_rows(format('update public.%I set commune_id = commune_id', t), 0, 'comptable : UPDATE sans effet sur ' || t);
    perform tst.expect_rows(format('delete from public.%I', t), 0, 'comptable : DELETE sans effet sur ' || t);
  end loop;
end $$;
select tst.as_('finances', 'a0000000-0000-4000-8000-000000000004', '11111111-1111-4111-8111-111111111111');
do $$
declare t text; ins text;
begin
  foreach t in array array['demandes','paiements_taxes','quittances','roles_imposition','taxes_locales','contribuables','tarifs_demarches','occupations_domaine_public'] loop
    ins := case t when 'paiements_taxes' then 'insert into public.paiements_taxes(commune_id, montant) values (''11111111-1111-4111-8111-111111111111'', 1)'
      else format('insert into public.%I(commune_id) values (''11111111-1111-4111-8111-111111111111'')', t) end;
    perform tst.expect_rows(ins, 1, 'finances : INSERT inchangé sur ' || t);
    perform tst.expect_some(format('update public.%I set commune_id = commune_id', t), 'finances : UPDATE inchangé sur ' || t);
  end loop;
end $$;
select tst.su();

-- 8) encaisser_demande : le comptable n'encaisse pas, les finances passent toujours le contrôle de rôle -------------------
select tst.as_('comptable', 'a0000000-0000-4000-8000-000000000001', '11111111-1111-4111-8111-111111111111');
select tst.expect_err($q$select public.encaisser_demande(gen_random_uuid(), 1000, 'guichet', 'R-1')$q$, '42501', 'comptable : encaisser_demande refusé');
select tst.as_('finances', 'a0000000-0000-4000-8000-000000000004', '11111111-1111-4111-8111-111111111111');
select tst.expect_err($q$select public.encaisser_demande(gen_random_uuid(), 1000, 'guichet', 'R-1')$q$, 'P0002', 'finances : franchit le contrôle de rôle (demande inconnue -> P0002)');
select tst.su();

select 'PASS: rôle comptable, rapprochement de caisse (écart serveur, maire refusé, validé immuable), lecture seule demandes/taxes, isolation commune';
SQL
