#!/usr/bin/env bash
# Durée des pièces jointes : seuls les dossiers terminés depuis plus de 3 mois perdent leurs pièces ; rien d'autre ne change.
set -euo pipefail
: "${PGHOST:?}" "${PGPORT:?}" "${PGUSER:?}" "${PGDATABASE:?}"
export PGSSLMODE=disable
psql -X -v ON_ERROR_STOP=1 -q <<'SQL'
do $roles$ begin
  if not exists (select 1 from pg_roles where rolname = 'anon') then create role anon nologin; end if;
  if not exists (select 1 from pg_roles where rolname = 'authenticated') then create role authenticated nologin; end if;
end $roles$;
drop schema if exists public cascade; drop schema if exists private cascade; drop schema if exists auth cascade;
create schema public; create schema private; create schema auth;
grant usage on schema public to anon, authenticated;
create table auth.users(id uuid primary key);
create function auth.uid() returns uuid language sql stable as $$ select null::uuid $$;
create function private.my_role() returns text language sql stable as $$ select nullif(current_setting('test.role', true), '') $$;
create table public.durees_conservation(type_donnee text primary key, mois integer not null check (mois > 0));
alter table public.durees_conservation enable row level security;
insert into public.durees_conservation values ('demande_cloturee', 60), ('notification_citoyen', 12), ('consentement', 60);
create table public.demandes(id uuid primary key default gen_random_uuid(), numero text not null, nom text not null, contact text,
  pieces text[] not null default '{}', statut text not null, created_at timestamptz not null default now(), updated_at timestamptz);
create table public.demande_historique(demande_id uuid not null, statut text, created_at timestamptz not null default now());
create table public.suivi_tokens(demande_id uuid not null);
create table public.citoyen_notifications(created_at timestamptz not null default now());
create table public.consentements(created_at timestamptz not null default now());
create table public.signalements_ec(statut text);
create function private.demande_est_close(p text) returns boolean language sql immutable as $$
  select coalesce(p in ('traitee', 'redirigee', 'cloturee', 'rejetee', 'retire'), false) $$;
create function private.touche() returns trigger language plpgsql as $$ begin new.updated_at := now(); return new; end $$;
create trigger touche before update on public.demandes for each row execute function private.touche();
SQL
M=supabase/migrations/20261228113824_conservation_pieces_jointes.sql
psql -X -v ON_ERROR_STOP=1 -q -f supabase/migrations/20261227002836_dossiers_clos_lecture_seule.sql
psql -X -v ON_ERROR_STOP=1 -q -f "$M"
psql -X -v ON_ERROR_STOP=1 -q -f "$M"   # idempotente
psql -X -v ON_ERROR_STOP=1 -q <<'SQL'
-- updated_at est récent partout : seule la date de l'historique doit compter.
insert into public.demandes(numero, nom, contact, pieces, statut, updated_at)
select v.n, 'Awa', '770000000', '{x.pdf}', v.s, now() from (values
  ('retire-vieux','retire'), ('rejete-vieux','rejetee'), ('clos-vieux','cloturee'), ('retire-recent','retire'),
  ('traitee-vieux','traitee'), ('pret-vieux','pret_a_retirer'), ('en-cours-vieux','en_cours'), ('tres-vieux','retire')) v(n, s);
insert into public.demande_historique(demande_id, statut, created_at)
select id, statut, now() - case when numero = 'retire-recent' then interval '2 months' when numero = 'tres-vieux' then interval '61 months' else interval '4 months' end
  from public.demandes;
do $$
declare j jsonb; r record;
begin
  j := private.purge_donnees_expirees();
  if (j ->> 'pieces_retirees')::int <> 4 then raise exception 'pièces retirées : %', j; end if;
  for r in select * from public.demandes loop
    if r.numero in ('retire-vieux','rejete-vieux','clos-vieux') and (cardinality(r.pieces) <> 0 or r.nom <> 'Awa' or r.contact is null) then
      raise exception '% : seules les pièces devaient partir', r.numero; end if;
    if r.numero in ('retire-recent','traitee-vieux','pret-vieux','en-cours-vieux') and cardinality(r.pieces) <> 1 then
      raise exception '% : pièces supprimées à tort', r.numero; end if;
    if r.numero = 'tres-vieux' and (r.nom <> 'Anonymisé' or r.contact is not null) then
      raise exception 'anonymisation à 60 mois repoussée par le retrait des pièces'; end if;
  end loop;
  if (private.purge_donnees_expirees() ->> 'pieces_retirees')::int <> 0 then raise exception 'non idempotente'; end if;
end $$;
-- Le personnel ne peut toujours pas modifier un dossier clos.
do $$ begin
  perform set_config('test.role', 'agent', true);
  begin update public.demandes set pieces = '{}' where numero = 'retire-recent'; raise exception 'dossier clos modifiable';
  exception when insufficient_privilege then null; end;
end $$;
-- Le public lit les durées, sans pouvoir les changer.
do $$ begin
  set local role anon;
  if (select mois from public.durees_conservation where type_donnee = 'pieces_jointes') <> 3 then raise exception 'durée illisible'; end if;
  begin update public.durees_conservation set mois = 1; raise exception 'écriture anon';
  exception when insufficient_privilege then null; end;
  reset role;
end $$;
SQL
psql -X -v ON_ERROR_STOP=1 -q -f supabase/rollback/20261228113824_conservation_pieces_jointes.down.sql
psql -X -v ON_ERROR_STOP=1 -q <<'SQL'
do $$ begin
  if exists (select 1 from public.durees_conservation where type_donnee = 'pieces_jointes') then raise exception 'retour arrière : durée restante'; end if;
  if has_table_privilege('anon', 'public.durees_conservation', 'select') then raise exception 'retour arrière : lecture anon restante'; end if;
  if private.purge_donnees_expirees() ? 'pieces_retirees' then raise exception 'retour arrière : fonction non restaurée'; end if;
end $$;
select 'PASS: durée des pièces jointes (périmètre, échéance longue, lecture publique, retour arrière)' as resultat;
SQL
