#!/usr/bin/env bash
# RLS du module Collecte des déchets : isolation par commune, rôles, statut de tournée par l'agent, rattachement signalement -> point.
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
alter default privileges in schema public grant all on tables to anon, authenticated;
create table public.communes(id uuid primary key);
create table auth.users(id uuid primary key);
create table public.profiles(id uuid primary key, commune_id uuid, role text);
create table public.signalements_citoyens(id uuid primary key default gen_random_uuid(), commune_id uuid not null, categorie text, statut text default 'nouveau');
create function private.my_commune() returns uuid language sql stable set search_path = ''
as $$ select nullif(current_setting('test.commune', true), '')::uuid $$;
create function private.my_role() returns text language sql stable set search_path = ''
as $$ select current_setting('request.jwt.claims', true)::jsonb ->> 'app_role' $$;
create function private.hors_maintenance() returns boolean language sql stable set search_path = '' as $$ select true $$;
create function public.is_super_admin() returns boolean language sql stable set search_path = ''
as $$ select coalesce(current_setting('request.jwt.claims', true)::jsonb ->> 'app_role' = 'super_admin', false) $$;
create function auth.jwt() returns jsonb language sql stable as $$ select current_setting('request.jwt.claims', true)::jsonb $$;
create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claims', true)::jsonb ->> 'sub', '')::uuid $$;
create function private.audit() returns trigger language plpgsql as $$ begin return coalesce(new, old); end $$;
grant execute on all functions in schema private, public, auth to anon, authenticated;
insert into public.communes values ('11111111-1111-4111-8111-111111111111'), ('22222222-2222-4222-8222-222222222222');
insert into auth.users values ('a1a1a1a1-0000-4000-8000-000000000001'), ('a2a2a2a2-0000-4000-8000-000000000002'), ('b1b1b1b1-0000-4000-8000-000000000003');
insert into public.profiles values
  ('a1a1a1a1-0000-4000-8000-000000000001', '11111111-1111-4111-8111-111111111111', 'agent'),
  ('a2a2a2a2-0000-4000-8000-000000000002', '11111111-1111-4111-8111-111111111111', 'agent'),
  ('b1b1b1b1-0000-4000-8000-000000000003', '22222222-2222-4222-8222-222222222222', 'agent');
insert into public.signalements_citoyens(id, commune_id, categorie) values
  ('5a000000-0000-4000-8000-00000000000a', '11111111-1111-4111-8111-111111111111', 'Dépôt sauvage'),
  ('5b000000-0000-4000-8000-00000000000b', '22222222-2222-4222-8222-222222222222', 'Dépôt sauvage');
SQL

# Rejouée deux fois : idempotence.
psql -X -v ON_ERROR_STOP=1 -f supabase/migrations/20261128124400_collecte_dechets.sql
psql -X -v ON_ERROR_STOP=1 -f supabase/migrations/20261128124400_collecte_dechets.sql

psql -X -v ON_ERROR_STOP=1 <<'SQL'
insert into public.points_collecte(id, commune_id, nom, type) values ('b0000000-0000-4000-8000-00000000000b', '22222222-2222-4222-8222-222222222222', 'Point B', 'bac');
insert into public.tournees(id, commune_id, jour, agent_id) values ('b7000000-0000-4000-8000-00000000000b', '22222222-2222-4222-8222-222222222222', current_date, 'b1b1b1b1-0000-4000-8000-000000000003');

create function pg_temp.as_user(p_role text, p_commune text, p_sub text default null) returns void language plpgsql as $$
begin
  perform set_config('test.commune', p_commune, false);
  perform set_config('request.jwt.claims', json_build_object('app_role', p_role, 'sub', p_sub)::text, false);
end $$;

do $$
declare
  A constant text := '11111111-1111-4111-8111-111111111111';
  AG1 constant text := 'a1a1a1a1-0000-4000-8000-000000000001';
  AG2 constant text := 'a2a2a2a2-0000-4000-8000-000000000002';
  P constant uuid := 'a0000000-0000-4000-8000-00000000000a';
  T1 constant uuid := 'a7000000-0000-4000-8000-000000000001';
  T2 constant uuid := 'a7000000-0000-4000-8000-000000000002';
  n int; r text; s text;
begin
  -- Technique de A : crée point, tournées, rattache un signalement.
  perform pg_temp.as_user('technique', A);
  set local role authenticated;
  insert into public.points_collecte(id, nom, geo, type) values (P, 'Depot marche', '{"lat":14.35,"lng":-16.5}', 'depot_sauvage');
  insert into public.tournees(id, jour, agent_id) values (T1, current_date, AG1::uuid), (T2, current_date, AG2::uuid);
  insert into public.signalements_points(signalement_id, point_id) values ('5a000000-0000-4000-8000-00000000000a', P);
  select count(*) into n from public.signalements_points;
  if n <> 1 then raise exception 'FAIL rattachement signalement : % lignes', n; end if;
  -- Un signalement n'a qu'un seul point.
  begin insert into public.signalements_points(signalement_id, point_id) values ('5a000000-0000-4000-8000-00000000000a', P); raise exception 'FAIL double rattachement';
  exception when unique_violation then null; end;
  -- Signalement d'une autre commune refusé ; point d'une autre commune refusé.
  begin insert into public.signalements_points(signalement_id, point_id) values ('5b000000-0000-4000-8000-00000000000b', P); raise exception 'FAIL signalement de B rattaché';
  exception when check_violation then null; end;
  begin insert into public.signalements_points(signalement_id, point_id) values ('5a000000-0000-4000-8000-00000000000a', 'b0000000-0000-4000-8000-00000000000b'); raise exception 'FAIL point de B';
  exception when foreign_key_violation or unique_violation then null; end;
  -- Agent d'une autre commune refusé.
  begin insert into public.tournees(jour, agent_id) values (current_date, 'b1b1b1b1-0000-4000-8000-000000000003'); raise exception 'FAIL agent de B';
  exception when check_violation then null; end;
  -- Isolation en lecture et écriture inter-communes.
  select count(*) into n from public.points_collecte; if n <> 1 then raise exception 'FAIL isolation points : %', n; end if;
  select count(*) into n from public.tournees; if n <> 2 then raise exception 'FAIL isolation tournées : %', n; end if;
  begin insert into public.points_collecte(commune_id, nom) values ('22222222-2222-4222-8222-222222222222', 'intrus'); raise exception 'FAIL insert commune B';
  exception when insufficient_privilege then null; end;
  update public.tournees set statut = 'annulee' where id = 'b7000000-0000-4000-8000-00000000000b';
  get diagnostics n = row_count; if n <> 0 then raise exception 'FAIL update tournée de B'; end if;
  begin insert into public.points_collecte(nom, type) values ('x', 'inconnu'); raise exception 'FAIL type'; exception when check_violation then null; end;
  begin insert into public.points_collecte(nom, geo) values ('x', '{"lat":99,"lng":0}'); raise exception 'FAIL geo'; exception when check_violation then null; end;
  reset role;

  -- Agent 1 : ne voit que SA tournée, voit les points, ne modifie rien d'autre que le statut.
  perform pg_temp.as_user('agent', A, AG1);
  set local role authenticated;
  select count(*) into n from public.tournees; if n <> 1 then raise exception 'FAIL agent voit % tournées', n; end if;
  select count(*) into n from public.points_collecte; if n <> 1 then raise exception 'FAIL agent ne voit pas les points'; end if;
  select count(*) into n from public.signalements_points; if n <> 0 then raise exception 'FAIL agent voit les liens'; end if;
  update public.tournees set statut = 'en_cours' where id = T1;
  get diagnostics n = row_count; if n <> 1 then raise exception 'FAIL agent démarre sa tournée'; end if;
  update public.tournees set statut = 'terminee' where id = T2;
  get diagnostics n = row_count; if n <> 0 then raise exception 'FAIL agent modifie la tournée d''un autre'; end if;
  begin update public.tournees set jour = current_date + 1 where id = T1; raise exception 'FAIL agent change le jour';
  exception when insufficient_privilege then null; end;
  begin update public.tournees set agent_id = 'a2a2a2a2-0000-4000-8000-000000000002' where id = T1; raise exception 'FAIL agent réaffecte';
  exception when insufficient_privilege then null; end;
  begin update public.tournees set statut = 'planifiee' where id = T1; raise exception 'FAIL retour arrière';
  exception when insufficient_privilege then null; end;
  begin update public.tournees set statut = 'annulee' where id = T1; raise exception 'FAIL agent annule';
  exception when insufficient_privilege then null; end;
  update public.tournees set statut = 'terminee' where id = T1;
  get diagnostics n = row_count; if n <> 1 then raise exception 'FAIL agent termine sa tournée'; end if;
  begin update public.tournees set statut = 'en_cours' where id = T1; raise exception 'FAIL statut définitif rouvert';
  exception when insufficient_privilege or object_not_in_prerequisite_state then null; end;
  begin insert into public.tournees(jour, agent_id) values (current_date, AG1::uuid); raise exception 'FAIL agent crée une tournée';
  exception when insufficient_privilege then null; end;
  begin insert into public.points_collecte(nom) values ('x'); raise exception 'FAIL agent crée un point';
  exception when insufficient_privilege then null; end;
  delete from public.tournees where id = T1; get diagnostics n = row_count; if n <> 0 then raise exception 'FAIL agent supprime'; end if;
  reset role;

  -- Maire : peut annuler une tournée planifiée ; adjoint : lecture seule ; rôles sans droit : rien.
  perform pg_temp.as_user('maire', A);
  set local role authenticated;
  update public.tournees set statut = 'annulee' where id = T2;
  get diagnostics n = row_count; if n <> 1 then raise exception 'FAIL maire annule'; end if;
  reset role;
  perform pg_temp.as_user('adjoint', A);
  set local role authenticated;
  select count(*) into n from public.tournees; if n <> 2 then raise exception 'FAIL adjoint lecture : %', n; end if;
  begin insert into public.points_collecte(nom) values ('x'); raise exception 'FAIL adjoint écrit'; exception when insufficient_privilege then null; end;
  reset role;
  foreach r in array array['finances','rh'] loop
    perform pg_temp.as_user(r, A);
    set local role authenticated;
    select count(*) into n from public.points_collecte; if n <> 0 then raise exception 'FAIL rôle % voit des points', r; end if;
    select count(*) into n from public.tournees; if n <> 0 then raise exception 'FAIL rôle % voit des tournées', r; end if;
    reset role;
  end loop;

  -- Super admin : aucune écriture ; anonyme et rôle anon : aucun accès.
  perform pg_temp.as_user('super_admin', A);
  set local role authenticated;
  begin insert into public.points_collecte(nom) values ('sa'); raise exception 'FAIL super_admin écrit'; exception when insufficient_privilege then null; end;
  reset role;
  perform set_config('request.jwt.claims', '{"app_role":"maire","is_anonymous":true}', false);
  set local role authenticated;
  select count(*) into n from public.points_collecte; if n <> 0 then raise exception 'FAIL anonyme voit % points', n; end if;
  reset role;
  set local role anon;
  begin perform count(*) from public.tournees; raise exception 'FAIL rôle anon'; exception when insufficient_privilege then null; end;
  reset role;
  raise notice 'OK RLS collecte des déchets';
end $$;
SQL
