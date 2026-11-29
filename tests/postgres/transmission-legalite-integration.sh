#!/usr/bin/env bash
# Transmission des actes : isolation RLS entre communes (autre commune = 0 ligne), rôles, exécutoire impossible sans AR, audit, idempotence.
set -euo pipefail
: "${PGHOST:?}" "${PGPORT:?}" "${PGUSER:?}" "${PGPASSWORD:?}" "${PGDATABASE:?}"
export PGSSLMODE=disable
psql -X -v ON_ERROR_STOP=1 <<'SQL'
do $roles$
begin
  if not exists (select 1 from pg_catalog.pg_roles where rolname = 'anon') then create role anon nologin; end if;
  if not exists (select 1 from pg_catalog.pg_roles where rolname = 'authenticated') then create role authenticated nologin; end if;
end
$roles$;
drop schema if exists public cascade; drop schema if exists private cascade; drop schema if exists auth cascade;
create schema public; create schema private; create schema auth;
grant usage on schema public, private, auth to anon, authenticated;

create table auth.users(id uuid primary key, email text);
create function auth.jwt() returns jsonb language sql stable as $$ select coalesce(nullif(current_setting('request.jwt.claims', true), ''), '{}')::jsonb $$;
create function auth.uid() returns uuid language sql stable as $$ select nullif(auth.jwt() ->> 'sub', '')::uuid $$;
grant execute on function auth.jwt(), auth.uid() to anon, authenticated;

create table public.communes(id uuid primary key, slug text unique not null);
create table public.profiles(id uuid primary key, role text not null, commune_id uuid, actif boolean not null default true);
create function private.my_commune() returns uuid language sql stable security definer set search_path = ''
  as $$ select p.commune_id from public.profiles p where p.id = (select auth.uid()) and coalesce(p.actif, true) $$;
create function private.my_role() returns text language sql stable security definer set search_path = ''
  as $$ select p.role::text from public.profiles p where p.id = (select auth.uid()) and coalesce(p.actif, true) $$;
create function private.can(r text[]) returns boolean language sql stable security definer set search_path = ''
  as $$ select (select private.my_role()) = any(r) $$;
create function private.hors_maintenance() returns boolean language sql stable as $$ select true $$;
create function public.is_super_admin() returns boolean language sql stable security definer set search_path = ''
  as $$ select exists(select 1 from public.profiles where id = auth.uid() and role = 'super_admin') $$;
grant execute on function private.my_commune(), private.my_role(), private.can(text[]), private.hors_maintenance(), public.is_super_admin() to authenticated;

-- Simulacre du journal d'audit existant : private.audit() (trigger) écrit une ligne par opération.
create table public.journal_audit(id bigint generated always as identity primary key, commune_id text, action text, cible text);
create function private.audit() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  insert into public.journal_audit(commune_id, action, cible) values (coalesce(new.commune_id, old.commune_id)::text, tg_op, tg_table_name);
  return coalesce(new, old);
end $$;

create table public.deliberations(id uuid primary key default gen_random_uuid(), commune_id uuid not null references public.communes(id),
  numero text, objet text, statut text not null default 'projet', jour date, rendue_executoire_le date, unique (id, commune_id));
grant select, update on public.deliberations to authenticated;
create function private.moi_super() returns void language sql as $$ select 1 $$;
SQL

# La migration est rejouée deux fois : elle doit être idempotente.
psql -X -v ON_ERROR_STOP=1 -q -f supabase/migrations/20261128124300_transmissions_legalite.sql
psql -X -v ON_ERROR_STOP=1 -q -f supabase/migrations/20261128124300_transmissions_legalite.sql

psql -X -v ON_ERROR_STOP=1 <<'SQL'
insert into public.communes(id, slug) values ('aaaaaaaa-0000-4000-8000-00000000000a', 'com-a'), ('bbbbbbbb-0000-4000-8000-00000000000b', 'com-b');
insert into auth.users(id, email) values
 ('ae0e0e0e-0000-4000-8000-000000000004', 'maire-a@example.test'), ('af0e0e0e-0000-4000-8000-000000000006', 'sec-a@example.test'),
 ('ba0e0e0e-0000-4000-8000-000000000007', 'agent-a@example.test'), ('be0e0e0e-0000-4000-8000-000000000005', 'maire-b@example.test');
insert into public.profiles(id, role, commune_id) values
 ('ae0e0e0e-0000-4000-8000-000000000004', 'maire', 'aaaaaaaa-0000-4000-8000-00000000000a'),
 ('af0e0e0e-0000-4000-8000-000000000006', 'secretariat', 'aaaaaaaa-0000-4000-8000-00000000000a'),
 ('ba0e0e0e-0000-4000-8000-000000000007', 'agent', 'aaaaaaaa-0000-4000-8000-00000000000a'),
 ('be0e0e0e-0000-4000-8000-000000000005', 'maire', 'bbbbbbbb-0000-4000-8000-00000000000b');
insert into public.deliberations(id, commune_id, numero, objet, statut, jour) values
 ('d0000001-0000-4000-8000-000000000001', 'aaaaaaaa-0000-4000-8000-00000000000a', 'A-1', 'Objet A1', 'adoptee', '2026-01-10'),
 ('d0000002-0000-4000-8000-000000000002', 'aaaaaaaa-0000-4000-8000-00000000000a', 'A-2', 'Projet A2', 'projet', '2026-01-11'),
 ('d0000003-0000-4000-8000-000000000003', 'bbbbbbbb-0000-4000-8000-00000000000b', 'B-1', 'Objet B1', 'adoptee', '2026-01-12');

-- Maire A : création, garde-fous d'insertion.
select set_config('request.jwt.claims', '{"sub":"ae0e0e0e-0000-4000-8000-000000000004","role":"authenticated"}', false);
set role authenticated;
insert into public.transmissions_legalite(acte_type, acte_id, destinataire) values ('deliberation', 'd0000001-0000-4000-8000-000000000001', 'Représentant de l''État');
do $$ begin
  begin insert into public.transmissions_legalite(acte_type, acte_id, destinataire) values ('deliberation', 'd0000003-0000-4000-8000-000000000003', 'X');
    raise exception 'délibération d''une autre commune acceptée'; exception when sqlstate 'P0001' then if sqlerrm like '%acceptée' then raise; end if; end;
  begin insert into public.transmissions_legalite(commune_id, acte_type, acte_id, destinataire) values ('bbbbbbbb-0000-4000-8000-00000000000b', 'deliberation', 'd0000003-0000-4000-8000-000000000003', 'X');
    raise exception 'insertion dans une autre commune acceptée'; exception when sqlstate '42501' then null; end;
  begin insert into public.transmissions_legalite(acte_type, acte_id, destinataire) values ('deliberation', 'd0000002-0000-4000-8000-000000000002', 'X');
    raise exception 'délibération non adoptée acceptée'; exception when sqlstate 'P0001' then if sqlerrm like '%acceptée' then raise; end if; end;
  begin insert into public.transmissions_legalite(acte_type, acte_id, destinataire) values ('arrete', 'd0000001-0000-4000-8000-000000000001', 'X');
    raise exception 'arrêté accepté (hors périmètre)'; exception when sqlstate 'P0001' then if sqlerrm like '%accepté%' then raise; end if; end;
  begin insert into public.transmissions_legalite(acte_type, acte_id, destinataire) values ('deliberation', 'd0000001-0000-4000-8000-000000000001', 'Doublon');
    raise exception 'doublon actif accepté'; exception when unique_violation then null; end;
  begin insert into public.transmissions_legalite(acte_type, acte_id, destinataire, statut) values ('deliberation', 'd0000001-0000-4000-8000-000000000001', 'X', 'executoire');
    raise exception 'insertion directe exécutoire acceptée'; exception when others then if sqlerrm like '%acceptée' then raise; end if; end;
end $$;

-- Exécutoire IMPOSSIBLE sans AR (table et délibération).
do $$ declare v uuid; begin
  select id into v from public.transmissions_legalite limit 1;
  begin update public.transmissions_legalite set statut = 'transmis' where id = v; raise exception 'transmis sans date accepté'; exception when check_violation then null; end;
  update public.transmissions_legalite set statut = 'transmis', date_transmission = '2026-01-15' where id = v;
  begin update public.transmissions_legalite set statut = 'executoire' where id = v; raise exception 'exécutoire sans AR accepté'; exception when check_violation then null; end;
  begin update public.transmissions_legalite set statut = 'ar_recu' where id = v; raise exception 'ar_recu sans AR accepté'; exception when check_violation then null; end;
  begin update public.transmissions_legalite set statut = 'ar_recu', ar_reference = 'AR-1', ar_date = '2026-01-14' where id = v; raise exception 'AR antérieur à la transmission accepté'; exception when check_violation then null; end;
  begin update public.deliberations set rendue_executoire_le = current_date where id = 'd0000001-0000-4000-8000-000000000001';
    raise exception 'délibération exécutoire sans AR acceptée'; exception when sqlstate 'P0001' then if sqlerrm like '%acceptée' then raise; end if; end;
  begin update public.transmissions_legalite set acte_id = 'd0000002-0000-4000-8000-000000000002' where id = v; raise exception 'acte modifiable'; exception when sqlstate 'P0001' then if sqlerrm like '%modifiable' then raise; end if; end;
  update public.transmissions_legalite set statut = 'ar_recu', ar_reference = 'AR-1', ar_date = '2026-01-16' where id = v;
  if exists (select 1 from public.deliberations where id = 'd0000001-0000-4000-8000-000000000001' and rendue_executoire_le is not null) then raise exception 'exécutoire dès ar_recu'; end if;
end $$;
reset role;

-- Secrétariat A voit et modifie la ligne de SA commune ; passage à exécutoire avec AR : la délibération reçoit sa date.
select set_config('request.jwt.claims', '{"sub":"af0e0e0e-0000-4000-8000-000000000006","role":"authenticated"}', false);
set role authenticated;
do $$ declare n int; begin
  select count(*) into n from public.transmissions_legalite; if n <> 1 then raise exception 'secrétariat A : % ligne(s) (attendu 1)', n; end if;
  update public.transmissions_legalite set statut = 'executoire' where acte_id = 'd0000001-0000-4000-8000-000000000001';
  if not exists (select 1 from public.deliberations where id = 'd0000001-0000-4000-8000-000000000001' and rendue_executoire_le is not null) then raise exception 'date exécutoire non reportée'; end if;
  begin update public.transmissions_legalite set statut = 'ar_recu' where acte_id = 'd0000001-0000-4000-8000-000000000001'; raise exception 'statut final modifié'; exception when sqlstate 'P0001' then if sqlerrm like '%modifié' then raise; end if; end;
  begin delete from public.transmissions_legalite; raise exception 'suppression autorisée'; exception when insufficient_privilege then null; end;
end $$;
reset role;

-- ISOLATION : maire B = 0 ligne ; ses écritures sur la commune A n'atteignent rien.
select set_config('request.jwt.claims', '{"sub":"be0e0e0e-0000-4000-8000-000000000005","role":"authenticated"}', false);
set role authenticated;
do $$ declare n int; begin
  select count(*) into n from public.transmissions_legalite; if n <> 0 then raise exception 'FUITE inter-communes : maire B voit % ligne(s)', n; end if;
  select count(*) into n from public.transmissions_legalite where commune_id = 'aaaaaaaa-0000-4000-8000-00000000000a'; if n <> 0 then raise exception 'FUITE : filtre sur la commune A'; end if;
  update public.transmissions_legalite set destinataire = 'pirate'; get diagnostics n = row_count; if n <> 0 then raise exception 'maire B a modifié % ligne(s) de A', n; end if;
end $$;
reset role;

-- Rôle non autorisé (agent A) et anonyme : aucune ligne, aucune écriture.
select set_config('request.jwt.claims', '{"sub":"ba0e0e0e-0000-4000-8000-000000000007","role":"authenticated"}', false);
set role authenticated;
do $$ declare n int; begin
  select count(*) into n from public.transmissions_legalite; if n <> 0 then raise exception 'agent A voit % ligne(s)', n; end if;
  begin insert into public.transmissions_legalite(acte_type, acte_id, destinataire) values ('deliberation', 'd0000001-0000-4000-8000-000000000001', 'X'); raise exception 'agent : insertion acceptée'; exception when sqlstate '42501' then null; end;
end $$;
reset role;
select set_config('request.jwt.claims', '', false);
set role anon;
do $$ begin
  begin perform 1 from public.transmissions_legalite; raise exception 'anon : lecture autorisée'; exception when insufficient_privilege then null; end;
end $$;
reset role;

-- Transmission refusée : peut être refaite (nouvelle ligne), l'ancienne reste dans l'historique.
insert into public.deliberations(id, commune_id, numero, objet, statut, jour) values ('d0000004-0000-4000-8000-000000000004', 'aaaaaaaa-0000-4000-8000-00000000000a', 'A-4', 'Objet A4', 'adoptee', '2026-02-01');
select set_config('request.jwt.claims', '{"sub":"ae0e0e0e-0000-4000-8000-000000000004","role":"authenticated"}', false);
set role authenticated;
insert into public.transmissions_legalite(acte_type, acte_id, destinataire, statut, date_transmission) values ('deliberation', 'd0000004-0000-4000-8000-000000000004', 'X', 'transmis', '2026-02-02');
update public.transmissions_legalite set statut = 'refuse' where acte_id = 'd0000004-0000-4000-8000-000000000004';
insert into public.transmissions_legalite(acte_type, acte_id, destinataire) values ('deliberation', 'd0000004-0000-4000-8000-000000000004', 'X (nouvel envoi)');
reset role;

-- Journalisation par l'audit existant.
do $$ declare n int; begin
  select count(*) into n from public.journal_audit where cible = 'transmissions_legalite'; if n <> 7 then raise exception 'audit : % ligne(s) (attendu 7)', n; end if;
  select count(*) into n from public.journal_audit where cible = 'transmissions_legalite' and commune_id = 'bbbbbbbb-0000-4000-8000-00000000000b'; if n <> 0 then raise exception 'audit : écriture rattachée à la mauvaise commune'; end if;
end $$;
SQL
echo "OK : transmission-legalite (PostgreSQL)"
