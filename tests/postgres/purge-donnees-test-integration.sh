#!/usr/bin/env bash
# Purge des données de test (supabase/proposed/20261130000000_purge_donnees_test.sql).
# Vérifie : droits (service_role seul), interrupteur verrouillé par défaut, aperçu sans suppression, garde-fou des clés étrangères,
# suppression réelle (identités et séquences remises à 1), gardes anti-TRUNCATE réactivées, configuration et comptes intacts,
# journalisation, comptes citoyens listés (jamais les administrateurs), mot de passe (bcrypt) et limitation des essais, idempotence.
set -euo pipefail
: "${PGHOST:?}" "${PGPORT:?}" "${PGUSER:?}" "${PGPASSWORD:?}" "${PGDATABASE:?}"
export PGSSLMODE=disable

psql -X -v ON_ERROR_STOP=1 -q <<'SQL'
do $roles$
begin
  if not exists (select 1 from pg_catalog.pg_roles where rolname = 'anon') then create role anon nologin; end if;
  if not exists (select 1 from pg_catalog.pg_roles where rolname = 'authenticated') then create role authenticated nologin; end if;
  if not exists (select 1 from pg_catalog.pg_roles where rolname = 'service_role') then create role service_role nologin; end if;
end
$roles$;
drop schema if exists public cascade; drop schema if exists private cascade; drop schema if exists auth cascade; drop schema if exists extensions cascade;
create schema public; create schema private; create schema auth; create schema extensions;
create extension if not exists pgcrypto with schema extensions;
grant usage on schema public, private, auth, extensions to anon, authenticated, service_role;

-- Comptes : deux administrateurs plateforme (A actif, B inactif), un agent, un citoyen.
create table auth.users(id uuid primary key, email text, encrypted_password text);
insert into auth.users values
  ('00000000-0000-0000-0000-0000000000a1', 'sa@test.sn',   extensions.crypt('Secret-Valide-1', extensions.gen_salt('bf'))),
  ('00000000-0000-0000-0000-0000000000b1', 'inact@test.sn', extensions.crypt('Autre-Secret-2',  extensions.gen_salt('bf'))),
  ('00000000-0000-0000-0000-0000000000c1', 'agent@test.sn', extensions.crypt('x', extensions.gen_salt('bf'))),
  ('00000000-0000-0000-0000-0000000000d1', 'citoyen@test.sn', extensions.crypt('x', extensions.gen_salt('bf')));
create table public.communes(id uuid primary key, nom text not null, slug text unique not null);
insert into public.communes values ('11111111-1111-1111-1111-111111111111', 'Commune A', 'commune-a');
create table public.profiles(id uuid primary key, role text not null, commune_id uuid references public.communes(id), actif boolean not null default true);
insert into public.profiles values
  ('00000000-0000-0000-0000-0000000000a1', 'super_admin', null, true),
  ('00000000-0000-0000-0000-0000000000c1', 'maire', '11111111-1111-1111-1111-111111111111', true),
  ('00000000-0000-0000-0000-0000000000d1', 'citoyen', null, true);
create table public.platform_admins(user_id uuid primary key, email text, niveau text, actif boolean not null default true, created_at timestamptz default now());
insert into public.platform_admins(user_id, email, niveau, actif) values
  ('00000000-0000-0000-0000-0000000000a1', 'sa@test.sn', 'proprietaire', true),
  ('00000000-0000-0000-0000-0000000000b1', 'inact@test.sn', 'admin', false);
create table public.personnel(id uuid primary key default gen_random_uuid(), commune_id uuid, nom text);
insert into public.personnel(commune_id, nom) values ('11111111-1111-1111-1111-111111111111', 'Agent 1');
create table public.fonctionnalites_plateforme(code text primary key, libelle text not null, suspendue boolean not null default false, motif text, maj timestamptz default now(), maj_par uuid);
create table public.platform_audit(id bigint generated always as identity primary key, admin_id uuid, email text, action text, commune_id uuid, detail jsonb, created_at timestamptz default now());

-- Limiteur : copie fidèle de private.limiter (migration P5).
create table private.limites_debit(cle text not null, fenetre_debut timestamptz not null, n integer not null default 0, primary key (cle, fenetre_debut));
create function private.limiter(p_cle text, p_max integer, p_fenetre interval) returns void language plpgsql security definer set search_path = '' as $$
declare v_sec double precision := extract(epoch from p_fenetre); v_debut timestamptz; v_n integer;
begin
  v_debut := to_timestamp(floor(extract(epoch from now()) / v_sec) * v_sec);
  insert into private.limites_debit (cle, fenetre_debut, n) values (left(p_cle, 200), v_debut, 1)
  on conflict (cle, fenetre_debut) do update set n = private.limites_debit.n + 1 returning n into v_n;
  if v_n > p_max then raise exception 'Trop de requêtes, réessayez plus tard.' using errcode = '54000'; end if;
end $$;

-- Tables de données de test (sous-ensemble de la liste réelle) : demandes et dépendances, régie protégée, compteurs, journaux.
create table public.demandes(id bigint generated always as identity primary key, commune_id uuid, objet text);
create table public.demande_historique(id bigint generated always as identity primary key, demande_id bigint references public.demandes(id), action text);
create table public.paiements_taxes(id bigint generated always as identity primary key, demande_id bigint references public.demandes(id), montant int);
create table public.regie_journal(id bigint generated always as identity primary key, evenement text);
create function public.garde_truncate() returns trigger language plpgsql as $$ begin raise exception 'TRUNCATE interdit (journal append-only)'; end $$;
create trigger trg_regie_jou_trunc before truncate on public.regie_journal for each statement execute function public.garde_truncate();
create table public.compteurs(commune_id uuid, cle text, annee int, n int);
create table public.audit_log(id bigint generated always as identity primary key, action text);
create table public.signalements_citoyens(id uuid primary key default gen_random_uuid(), cree_par uuid references public.profiles(id), description text);
create sequence public.facture_seq;

insert into public.demandes(commune_id, objet) values ('11111111-1111-1111-1111-111111111111', 'Acte de naissance'), ('11111111-1111-1111-1111-111111111111', 'Extrait');
insert into public.demande_historique(demande_id, action) select id, 'cree' from public.demandes;
insert into public.paiements_taxes(demande_id, montant) select id, 1000 from public.demandes;
insert into public.regie_journal(evenement) values ('e1'), ('e2'), ('e3');
insert into public.compteurs values ('11111111-1111-1111-1111-111111111111', 'courrier_out', 2026, 2);
insert into public.audit_log(action) values ('a'), ('b'), ('c'), ('d');
insert into public.signalements_citoyens(cree_par, description) values ('00000000-0000-0000-0000-0000000000d1', 'Poubelle pleine');
select setval('public.facture_seq', 7);
SQL

# 1. Application de la migration, deux fois (idempotence), puis interrupteur verrouillé par défaut.
for _ in 1 2; do psql -X -v ON_ERROR_STOP=1 -q -f supabase/proposed/20261130000000_purge_donnees_test.sql; done

psql -X -v ON_ERROR_STOP=1 -q <<'SQL'
do $$
declare r jsonb; a constant uuid := '00000000-0000-0000-0000-0000000000a1'; b constant uuid := '00000000-0000-0000-0000-0000000000b1';
        c constant uuid := '00000000-0000-0000-0000-0000000000c1'; n int;
begin
  assert (select suspendue from public.fonctionnalites_plateforme where code = 'purge_donnees_test'), 'interrupteur verrouillé (suspendu) par défaut';
  assert (select count(*) from public.fonctionnalites_plateforme where code = 'purge_donnees_test') = 1, 'une seule ligne après deux applications';

  -- 2. Droits : anon / authenticated refusés ; service_role autorisé.
  set local role anon;
  begin perform public.purger_donnees_test(a, false); raise exception 'anon aurait dû être refusé';
  exception when insufficient_privilege then null; end;
  begin perform public.purge_verifier_mdp(a, 'x'); raise exception 'anon aurait dû être refusé (mdp)';
  exception when insufficient_privilege then null; end;
  reset role;
  set local role authenticated;
  begin perform public.purger_donnees_test(a, true); raise exception 'authenticated aurait dû être refusé';
  exception when insufficient_privilege then null; end;
  reset role;

  -- 3. Verrouillée : même un administrateur plateforme actif est refusé tant que l'interrupteur est suspendu.
  begin perform public.purger_donnees_test(a, false); raise exception 'purge aurait dû être verrouillée';
  exception when insufficient_privilege then null; end;

  update public.fonctionnalites_plateforme set suspendue = false where code = 'purge_donnees_test';

  -- 4. Réservée aux administrateurs plateforme actifs (agent et administrateur inactif refusés).
  begin perform public.purger_donnees_test(c, false); raise exception 'un agent aurait dû être refusé';
  exception when insufficient_privilege then null; end;
  begin perform public.purger_donnees_test(b, false); raise exception 'un administrateur inactif aurait dû être refusé';
  exception when insufficient_privilege then null; end;

  -- 5. Aperçu : compte, ne supprime rien.
  r := public.purger_donnees_test(a, false);
  assert (r ->> 'execute')::boolean = false, 'aperçu : execute = false';
  assert (r ->> 'total')::int = 2 + 2 + 2 + 3 + 1 + 4 + 1, 'aperçu : total des lignes (' || (r ->> 'total') || ')';
  assert jsonb_array_length(r -> 'citoyens') = 1 and (r -> 'citoyens' ->> 0) = '00000000-0000-0000-0000-0000000000d1', 'aperçu : seul le citoyen est listé (ni administrateur, ni agent)';
  assert jsonb_array_length(r -> 'absentes') > 50, 'aperçu : les tables absentes de ce schéma de test sont ignorées et signalées';
  assert (select count(*) from public.demandes) = 2 and (select count(*) from public.regie_journal) = 3 and (select count(*) from public.audit_log) = 4, 'aperçu : rien n''est supprimé';
  assert (select count(*) from public.platform_audit) = 0, 'aperçu : rien n''est journalisé';

  -- 6. Garde-fou : une table non listée qui référence une table purgée bloque la purge, sans rien supprimer.
  create table public.zz_orphelin(demande_id bigint references public.demandes(id));
  begin perform public.purger_donnees_test(a, true); raise exception 'le garde-fou des clés étrangères aurait dû bloquer';
  exception when raise_exception then
    assert sqlerrm like 'Purge impossible%zz_orphelin%', 'message du garde-fou : ' || sqlerrm;
  end;
  assert (select count(*) from public.demandes) = 2, 'garde-fou : aucune suppression';
  drop table public.zz_orphelin;
end $$;
SQL

# 2. Mot de passe : bon, faux, puis limitation à 5 essais (le 6e est refusé avec 54000).
psql -X -v ON_ERROR_STOP=1 -q <<'SQL'
do $$
declare a constant uuid := '00000000-0000-0000-0000-0000000000a1'; b constant uuid := '00000000-0000-0000-0000-0000000000b1';
begin
  begin perform public.purge_verifier_mdp(b, 'Autre-Secret-2'); raise exception 'administrateur inactif aurait dû être refusé';
  exception when insufficient_privilege then null; end;
  assert public.purge_verifier_mdp(a, 'Secret-Valide-1') is true, 'bon mot de passe accepté';
  assert public.purge_verifier_mdp(a, 'mauvais') is false, 'mauvais mot de passe refusé';
  assert public.purge_verifier_mdp(a, '') is false, 'mot de passe vide refusé (ne consomme pas d''essai)';
  assert public.purge_verifier_mdp(a, 'encore-faux') is false, '3e essai compté : refusé';
  assert public.purge_verifier_mdp(a, 'Secret-Valide-1') is true, '4e essai compté : accepté';
  assert public.purge_verifier_mdp(a, 'Secret-Valide-1') is true, '5e essai compté : toujours dans la limite';
  begin perform public.purge_verifier_mdp(a, 'Secret-Valide-1'); raise exception 'le 6e essai compté aurait dû être limité';
  exception when sqlstate '54000' then null; end;
end $$;
SQL

# 3. Purge réelle (deux fois : la seconde ne trouve plus rien et ne casse rien).
psql -X -v ON_ERROR_STOP=1 -q <<'SQL'
do $$
declare r jsonb; a constant uuid := '00000000-0000-0000-0000-0000000000a1'; nid bigint;
begin
  r := public.purger_donnees_test(a, true);
  assert (r ->> 'execute')::boolean, 'purge réelle : execute = true';
  assert (select count(*) from public.demandes) = 0 and (select count(*) from public.demande_historique) = 0
     and (select count(*) from public.paiements_taxes) = 0 and (select count(*) from public.regie_journal) = 0
     and (select count(*) from public.compteurs) = 0 and (select count(*) from public.audit_log) = 0
     and (select count(*) from public.signalements_citoyens) = 0, 'toutes les données de test supprimées (y compris le journal protégé)';
  -- Les gardes anti-TRUNCATE sont réactivées et fonctionnent de nouveau.
  assert (select tgenabled from pg_trigger where tgname = 'trg_regie_jou_trunc') = 'O', 'garde anti-TRUNCATE réactivée';
  begin truncate public.regie_journal; raise exception 'la garde anti-TRUNCATE aurait dû bloquer';
  exception when raise_exception then assert sqlerrm like 'TRUNCATE interdit%', 'garde : ' || sqlerrm; end;
  -- Configuration, comptes et agents intacts.
  assert (select count(*) from public.communes) = 1 and (select count(*) from public.profiles) = 3
     and (select count(*) from public.personnel) = 1 and (select count(*) from public.platform_admins) = 2
     and (select count(*) from auth.users) = 4, 'communes, profils, agents, administrateurs et comptes conservés';
  -- Numérotation : les identités et les séquences repartent de 1.
  insert into public.demandes(commune_id, objet) values ('11111111-1111-1111-1111-111111111111', 'Nouvelle') returning id into nid;
  assert nid = 1, 'identité de demandes remise à 1 (obtenu ' || nid || ')';
  assert nextval('public.facture_seq') = 1, 'séquence facture_seq remise à 1';
  -- Journalisation : le journal d'audit plateforme ne contient plus que la trace de la purge.
  assert (select count(*) from public.platform_audit) = 1 and (select action from public.platform_audit) = 'purge_donnees_test', 'purge journalisée (seule trace)';
  assert (select (detail ->> 'lignes_supprimees')::int from public.platform_audit) = (r ->> 'total')::int, 'le journal indique le nombre de lignes supprimées';
  -- Seconde purge : rien à supprimer (hors la demande de test), aucune erreur.
  r := public.purger_donnees_test(a, true);
  assert (select count(*) from public.demandes) = 0, 'seconde purge : demande de test supprimée';
  assert (select tgenabled from pg_trigger where tgname = 'trg_regie_jou_trunc') = 'O', 'garde toujours réactivée après la seconde purge';
end $$;
SQL

# 4. Verrou de mise en production : suspendue à nouveau, la purge est de nouveau refusée.
psql -X -v ON_ERROR_STOP=1 -q <<'SQL'
update public.fonctionnalites_plateforme set suspendue = true where code = 'purge_donnees_test';
do $$
begin
  begin perform public.purger_donnees_test('00000000-0000-0000-0000-0000000000a1', true); raise exception 'purge aurait dû être verrouillée';
  exception when insufficient_privilege then null; end;
end $$;
drop schema if exists public cascade; create schema public; drop schema if exists private cascade; drop schema if exists auth cascade; drop schema if exists extensions cascade;
SQL
echo "OK : purge des données de test (droits, verrou, aperçu, suppression, gardes, compteurs, mot de passe)"
