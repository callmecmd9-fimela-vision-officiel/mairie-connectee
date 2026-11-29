#!/usr/bin/env bash
# RLS du module Cimetières : isolation par commune, rôles, anonymes, super_admin, concessions jamais supprimées.
# Base jetable (rôles et fonctions private.* simulés comme dans security-guards-integration.sh).
set -euo pipefail
: "${PGHOST:?}" "${PGPORT:?}" "${PGUSER:?}" "${PGPASSWORD:?}" "${PGDATABASE:?}"
export PGSSLMODE=disable
cd "$(dirname "$0")/../.."
psql -X -v ON_ERROR_STOP=1 <<'SQL'
do $roles$
begin
  if not exists (select 1 from pg_catalog.pg_roles where rolname = 'anon') then create role anon nologin; end if;
  if not exists (select 1 from pg_catalog.pg_roles where rolname = 'authenticated') then create role authenticated nologin; end if;
end
$roles$;
drop schema if exists public cascade; drop schema if exists private cascade; drop schema if exists auth cascade;
create schema public;
create schema if not exists private;
create schema if not exists auth;
grant usage on schema public, private, auth to anon, authenticated;
-- Comme Supabase : tout droit accordé par défaut à anon / authenticated sur les nouvelles tables (la migration retire ce qu'il faut).
alter default privileges in schema public grant all on tables to anon, authenticated;
create table public.communes(id uuid primary key);
create function private.my_commune() returns uuid language sql stable set search_path = ''
as $$ select nullif(current_setting('test.commune', true), '')::uuid $$;
create function private.my_role() returns text language sql stable set search_path = ''
as $$ select current_setting('request.jwt.claims', true)::jsonb ->> 'app_role' $$;
create function private.hors_maintenance() returns boolean language sql stable set search_path = ''
as $$ select true $$;
create function public.is_super_admin() returns boolean language sql stable set search_path = ''
as $$ select coalesce(current_setting('request.jwt.claims', true)::jsonb ->> 'app_role' = 'super_admin', false) $$;
create function auth.jwt() returns jsonb language sql stable as $$ select current_setting('request.jwt.claims', true)::jsonb $$;
create function private.audit() returns trigger language plpgsql as $$ begin return coalesce(new, old); end $$;
grant execute on all functions in schema private, public, auth to anon, authenticated;
insert into public.communes values ('11111111-1111-4111-8111-111111111111'), ('22222222-2222-4222-8222-222222222222');
SQL

# La migration est rejouée deux fois : elle doit être idempotente.
psql -X -v ON_ERROR_STOP=1 -f supabase/migrations/20261128123800_cimetieres_concessions.sql
psql -X -v ON_ERROR_STOP=1 -f supabase/migrations/20261128123800_cimetieres_concessions.sql

psql -X -v ON_ERROR_STOP=1 <<'SQL'
-- Données de la commune B (insérées en superutilisateur).
insert into public.cimetieres(id, commune_id, nom) values ('b0000000-0000-4000-8000-00000000000b', '22222222-2222-4222-8222-222222222222', 'Cimetiere B');
insert into public.concessions(commune_id, cimetiere_id, numero, titulaire, type, date_fin)
  values ('22222222-2222-4222-8222-222222222222', 'b0000000-0000-4000-8000-00000000000b', 'B-1', 'Titulaire B', 'temporaire', current_date + 30);

create function pg_temp.as_user(p_role text, p_commune text) returns void language plpgsql as $$
begin
  perform set_config('test.commune', p_commune, false);
  perform set_config('request.jwt.claims', json_build_object('app_role', p_role)::text, false);
end $$;

do $$
declare
  A constant text := '11111111-1111-4111-8111-111111111111';
  KA constant uuid := 'a0000000-0000-4000-8000-00000000000a';
  n int; r text;
begin
  -- Secrétariat de A : écrit chez lui, ne voit que A.
  perform pg_temp.as_user('secretariat', A);
  set local role authenticated;
  insert into public.cimetieres(id, nom, geo) values (KA, 'Cimetiere A', '{"lat":14.35,"lng":-16.5}');
  insert into public.concessions(cimetiere_id, numero, titulaire, type, date_debut, date_fin, numero_acte)
    values (KA, 'A-1', 'Titulaire A', 'temporaire', current_date - 400, current_date - 10, 'texte libre 2020/55');
  insert into public.concessions(cimetiere_id, numero, titulaire, type) values (KA, 'A-2', 'Titulaire A2', 'perpetuelle');
  select count(*) into n from public.concessions;
  if n <> 2 then raise exception 'FAIL isolation lecture concessions : % lignes', n; end if;
  select count(*) into n from public.cimetieres;
  if n <> 1 then raise exception 'FAIL isolation lecture cimetieres : % lignes', n; end if;
  select count(*) into n from public.concessions where numero = 'B-1';
  if n <> 0 then raise exception 'FAIL fuite concession de B'; end if;

  -- Concession expirée conservée telle quelle (état dérivé côté interface) : la date_fin passée est acceptée.
  select count(*) into n from public.concessions where date_fin < current_date and statut = 'active';
  if n <> 1 then raise exception 'FAIL concession expirée attendue : %', n; end if;

  -- Écriture dans la commune B refusée (commune_id forcé).
  begin insert into public.cimetieres(commune_id, nom) values ('22222222-2222-4222-8222-222222222222', 'intrus'); raise exception 'FAIL insert commune B accepté';
  exception when insufficient_privilege then null; end;
  -- Concession de A vers un cimetière de B refusée (clé étrangère composite).
  begin insert into public.concessions(cimetiere_id, numero, titulaire, type, date_fin) values ('b0000000-0000-4000-8000-00000000000b', 'X', 'x', 'temporaire', current_date + 5); raise exception 'FAIL FK inter-communes';
  exception when foreign_key_violation then null; end;
  -- Modification d'une ligne de B : aucune ligne touchée.
  update public.concessions set titulaire = 'piratage' where numero = 'B-1';
  get diagnostics n = row_count;
  if n <> 0 then raise exception 'FAIL update inter-communes'; end if;
  -- Suppression de concession interdite (traçabilité).
  begin delete from public.concessions where numero = 'A-1'; raise exception 'FAIL delete concession accepté';
  exception when insufficient_privilege then null; end;
  -- Contraintes métier.
  begin insert into public.concessions(cimetiere_id, numero, titulaire, type) values (KA, 'A-3', 'x', 'temporaire'); raise exception 'FAIL date_fin obligatoire';
  exception when check_violation then null; end;
  begin insert into public.concessions(cimetiere_id, numero, titulaire, type, date_debut, date_fin) values (KA, 'A-4', 'x', 'temporaire', current_date, current_date - 1); raise exception 'FAIL date_fin < date_debut';
  exception when check_violation then null; end;
  begin insert into public.concessions(cimetiere_id, numero, titulaire, type) values (KA, 'A-2', 'dup', 'perpetuelle'); raise exception 'FAIL numero unique';
  exception when unique_violation then null; end;
  begin insert into public.cimetieres(nom, geo) values ('geo KO', '{"lat":120,"lng":0}'); raise exception 'FAIL geo hors bornes';
  exception when check_violation then null; end;
  reset role;

  -- Maire de A : peut résilier une concession.
  perform pg_temp.as_user('maire', A);
  set local role authenticated;
  update public.concessions set statut = 'resiliee' where numero = 'A-1';
  get diagnostics n = row_count;
  if n <> 1 then raise exception 'FAIL maire ne peut pas résilier'; end if;
  reset role;

  -- Technique et adjoint : lecture seule.
  foreach r in array array['technique','adjoint'] loop
    perform pg_temp.as_user(r, A);
    set local role authenticated;
    select count(*) into n from public.concessions;
    if n <> 2 then raise exception 'FAIL lecture rôle % : % lignes', r, n; end if;
    begin insert into public.cimetieres(nom) values ('interdit'); raise exception 'FAIL écriture rôle % acceptée', r;
    exception when insufficient_privilege then null; end;
    update public.concessions set titulaire = 'x' where numero = 'A-2';
    get diagnostics n = row_count;
    if n <> 0 then raise exception 'FAIL update rôle %', r; end if;
    reset role;
  end loop;

  -- Rôles sans droit (agent, finances) : aucune ligne.
  foreach r in array array['agent','finances'] loop
    perform pg_temp.as_user(r, A);
    set local role authenticated;
    select count(*) into n from public.concessions;
    if n <> 0 then raise exception 'FAIL lecture rôle % : % lignes', r, n; end if;
    reset role;
  end loop;

  -- Super admin : aucune écriture ; compte anonyme : aucun accès.
  perform pg_temp.as_user('super_admin', A);
  set local role authenticated;
  begin insert into public.cimetieres(nom) values ('sa'); raise exception 'FAIL super_admin écrit';
  exception when insufficient_privilege then null; end;
  reset role;
  perform set_config('request.jwt.claims', '{"app_role":"maire","is_anonymous":true}', false);
  perform set_config('test.commune', A, false);
  set local role authenticated;
  select count(*) into n from public.concessions;
  if n <> 0 then raise exception 'FAIL anonyme voit % lignes', n; end if;
  reset role;
  set local role anon;
  begin perform count(*) from public.concessions; raise exception 'FAIL rôle anon a accès';
  exception when insufficient_privilege then null; end;
  reset role;
  raise notice 'OK RLS cimetieres / concessions';
end $$;
SQL
