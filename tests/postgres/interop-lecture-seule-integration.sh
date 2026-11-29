#!/usr/bin/env bash
# Interopérabilité en lecture seule : export_finances_locales (migration 20261213000100) et export_registre_ec (20261206000100).
# Vérifie : droits par rôle, isolation entre communes, contenu et totaux, CSV (« ; », UTF-8, injection de formule), reproductibilité (empreinte),
# aucune écriture dans budgets / budget_lignes / engagements, aucune donnée personnelle dans l'export ni dans le journal, budget suspendu, idempotence.
set -euo pipefail
: "${PGHOST:?}" "${PGPORT:?}" "${PGUSER:?}" "${PGPASSWORD:?}" "${PGDATABASE:?}"
export PGSSLMODE=disable
ERR="$(mktemp)"
trap 'rm -f "$ERR"' EXIT

psql -X -v ON_ERROR_STOP=1 -q <<'SQL'
do $roles$
begin
  if not exists (select 1 from pg_catalog.pg_roles where rolname = 'anon') then create role anon nologin; end if;
  if not exists (select 1 from pg_catalog.pg_roles where rolname = 'authenticated') then create role authenticated nologin; end if;
end
$roles$;
drop schema if exists public cascade; drop schema if exists private cascade; drop schema if exists auth cascade; drop schema if exists testh cascade;
create schema public; create schema private; create schema auth; create schema testh;
grant usage on schema public, private, auth, testh to anon, authenticated;

create table auth.users(id uuid primary key, email text);
create function auth.jwt() returns jsonb language sql stable as $$ select coalesce(nullif(current_setting('request.jwt.claims', true), ''), '{}')::jsonb $$;
create function auth.uid() returns uuid language sql stable as $$ select nullif(auth.jwt() ->> 'sub', '')::uuid $$;
grant execute on function auth.jwt(), auth.uid() to anon, authenticated;

create table public.communes(id uuid primary key, nom text not null, slug text unique not null);
create table public.profiles(id uuid primary key, role text not null, commune_id uuid, actif boolean not null default true);
create function private.my_commune() returns uuid language sql stable security definer set search_path = ''
  as $$ select p.commune_id from public.profiles p where p.id = (select auth.uid()) and coalesce(p.actif, true) $$;
create function private.my_role() returns text language sql stable security definer set search_path = ''
  as $$ select p.role::text from public.profiles p where p.id = (select auth.uid()) and coalesce(p.actif, true) $$;
create function private.hors_maintenance() returns boolean language sql stable as $$ select true $$;
create function public.is_super_admin() returns boolean language sql stable security definer set search_path = ''
  as $$ select exists(select 1 from public.profiles where id = auth.uid() and role = 'super_admin') $$;

create table public.audit_log(id bigint generated always as identity primary key, commune_id uuid, user_id uuid, action text, table_name text, row_id text, created_at timestamptz not null default now());
create function private.audit() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  insert into public.audit_log(commune_id, user_id, action, table_name) values (coalesce(new.commune_id, old.commune_id), auth.uid(), tg_op, tg_table_name);
  return coalesce(new, old);
end $$;

-- Interrupteur de fonctionnalités (simulacre de 20261210000100) : budget_local suspendu par défaut, comme en production.
create table public.fonctionnalites_plateforme(code text primary key, suspendue boolean not null default false);
insert into public.fonctionnalites_plateforme(code, suspendue) values ('budget_local', true), ('etat_civil_registre', true);
create function public.fonctionnalite_active(p_code text) returns boolean language sql stable security definer set search_path = ''
  as $$ select not coalesce((select suspendue from public.fonctionnalites_plateforme where code = p_code), false) $$;

create function testh.login(u uuid, anon boolean default false) returns void language sql
  as $$ select set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated', 'is_anonymous', anon)::text, false) $$;
create function testh.denied(q text, st text) returns void language plpgsql as $$
begin
  begin execute q;
  exception when others then
    if sqlstate <> st then raise exception 'état % attendu, obtenu % (%) pour : %', st, sqlstate, sqlerrm, q; end if;
    return;
  end;
  raise exception 'accepté à tort : %', q;
end $$;
grant execute on all functions in schema testh to anon, authenticated;

-- Schéma minimal des tables lues (colonnes et contraintes du dépôt)
create table public.demandes(id uuid primary key, commune_id uuid not null references public.communes(id), type text, objet text, nom text, statut text);
create table public.paiements_taxes(id uuid primary key default gen_random_uuid(), commune_id uuid not null references public.communes(id), citoyen_id uuid, type_taxe text not null,
  montant numeric not null, reference_paiement text not null, statut text not null default 'en_attente', source text not null default 'taxe', demande_id uuid references public.demandes(id),
  nom text, num_quittance text unique, date_paiement timestamptz);
create table public.marches(id uuid primary key default gen_random_uuid(), commune_id uuid not null references public.communes(id), numero text, reference text, type_marche text,
  objet text not null, mode text, montant numeric not null default 0, attributaire text, statut text not null default 'preparation', date_lancement date, date_attribution date,
  created_at timestamptz not null default now(), unique (id, commune_id));
create table public.marches_avenants(id uuid primary key default gen_random_uuid(), commune_id uuid not null, marche_id uuid not null, montant_supplementaire numeric(15,2) not null default 0,
  foreign key (marche_id, commune_id) references public.marches(id, commune_id));
create table public.budgets(id uuid primary key default gen_random_uuid(), commune_id uuid not null references public.communes(id), annee integer not null);
create table public.budget_lignes(id uuid primary key default gen_random_uuid(), commune_id uuid not null references public.communes(id), montant_prevu numeric(15,2) not null default 0);
create table public.engagements(id uuid primary key default gen_random_uuid(), commune_id uuid not null references public.communes(id), budget_ligne_id uuid, montant numeric(15,2) not null,
  statut text not null default 'engage', date_engagement date not null default current_date);
SQL

# 1. LGEC : tables de signature/rectification absentes (hors dépôt) -> la migration doit s'arrêter avec un message clair, sans rien créer.
psql -X -v ON_ERROR_STOP=1 -q <<'SQL'
create table public.actes_etat_civil(id uuid primary key default gen_random_uuid(), commune_id uuid not null references public.communes(id), type_acte text not null, numero_acte text not null,
  annee_acte integer not null, date_evenement date not null, lieu_evenement text, nom text not null, prenom text not null, sexe text, date_naissance date, lieu_naissance text, profession text,
  pere_nom text, mere_nom text, conjoint_nom text, conjoint_prenom text, conjoint_date_naissance date, conjoint_pere_nom text, conjoint_mere_nom text, officier_etat_civil text, observations text);
SQL
if psql -X -v ON_ERROR_STOP=1 -q -f supabase/migrations/20261128122800_export_lgec_registre_ec.sql 2>"$ERR"; then echo "ERREUR : export_lgec appliquée sans ses prérequis" >&2; exit 1; fi
grep -q "prérequis absents" "$ERR" || { echo "ERREUR : message de prérequis attendu, obtenu :"; cat "$ERR"; exit 1; }
psql -X -v ON_ERROR_STOP=1 -At -c "select to_regprocedure('public.export_registre_ec(integer,text)') is null" | grep -qx t

psql -X -v ON_ERROR_STOP=1 -q <<'SQL'
alter table public.actes_etat_civil add column mode_inscription text, add column date_declaration date, add column declarant text, add column juridiction text,
  add column jugement_numero text, add column jugement_date date, add column signe_le timestamptz, add column signature_reprise boolean;
create table public.actes_mentions_marginales(id uuid primary key default gen_random_uuid(), acte_id uuid not null references public.actes_etat_civil(id), type_mention text, juridiction text,
  jugement_numero text, jugement_date date, motif text, avant jsonb, apres jsonb, created_at timestamptz not null default now());
grant select on public.actes_etat_civil to authenticated; grant update (nom) on public.actes_etat_civil to authenticated;
SQL

# 2. Rejeu : les deux migrations doivent être idempotentes.
for f in 20261128122800_export_lgec_registre_ec 20261128124500_export_finances_locales; do
  psql -X -v ON_ERROR_STOP=1 -q -f "supabase/migrations/$f.sql"
  psql -X -v ON_ERROR_STOP=1 -q -f "supabase/migrations/$f.sql"
done

# 3. Jeu de données
psql -X -v ON_ERROR_STOP=1 -q <<'SQL'
insert into public.communes(id, nom, slug) values ('aaaaaaaa-0000-4000-8000-00000000000a', 'Commune A', 'com-a'), ('bbbbbbbb-0000-4000-8000-00000000000b', 'Commune B', 'com-b');
insert into auth.users(id, email) select u, u::text || '@example.test' from unnest(array[
 'a0000000-0000-4000-8000-000000000001','a0000000-0000-4000-8000-000000000002','a0000000-0000-4000-8000-000000000003','a0000000-0000-4000-8000-000000000004',
 'a0000000-0000-4000-8000-000000000005','a0000000-0000-4000-8000-000000000006','a0000000-0000-4000-8000-000000000007','a0000000-0000-4000-8000-000000000008']::uuid[]) u;
insert into public.profiles(id, role, commune_id) values
 ('a0000000-0000-4000-8000-000000000001', 'maire', 'aaaaaaaa-0000-4000-8000-00000000000a'),
 ('a0000000-0000-4000-8000-000000000002', 'finances', 'aaaaaaaa-0000-4000-8000-00000000000a'),
 ('a0000000-0000-4000-8000-000000000003', 'adjoint', 'aaaaaaaa-0000-4000-8000-00000000000a'),
 ('a0000000-0000-4000-8000-000000000004', 'secretariat', 'aaaaaaaa-0000-4000-8000-00000000000a'),
 ('a0000000-0000-4000-8000-000000000005', 'agent', 'aaaaaaaa-0000-4000-8000-00000000000a'),
 ('a0000000-0000-4000-8000-000000000006', 'etat_civil', 'aaaaaaaa-0000-4000-8000-00000000000a'),
 ('a0000000-0000-4000-8000-000000000007', 'maire', 'bbbbbbbb-0000-4000-8000-00000000000b'),
 ('a0000000-0000-4000-8000-000000000008', 'finances', 'bbbbbbbb-0000-4000-8000-00000000000b');

insert into public.demandes(id, commune_id, type, objet, nom, statut) values ('d0000001-0000-4000-8000-000000000001', 'aaaaaaaa-0000-4000-8000-00000000000a', 'Acte de naissance', 'Copie', 'Awa Diop', 'paye');
insert into public.paiements_taxes(commune_id, type_taxe, montant, reference_paiement, statut, source, demande_id, nom, num_quittance, date_paiement) values
 ('aaaaaaaa-0000-4000-8000-00000000000a', 'Marché', 5000, 'QT-1', 'paye', 'guichet', null, 'Awa Diop', 'QUIT-2026-000001', '2026-03-10T10:00:00Z'),
 ('aaaaaaaa-0000-4000-8000-00000000000a', 'Patente', 12000.50, 'QT-2', 'paye', 'guichet', null, 'Moussa Fall', 'QUIT-2026-000002', '2026-06-01T10:00:00Z'),
 ('aaaaaaaa-0000-4000-8000-00000000000a', 'Acte de naissance', 3000, 'QT-3', 'paye', 'guichet', 'd0000001-0000-4000-8000-000000000001', 'Awa Diop', 'QUIT-2026-000003', '2026-07-01T10:00:00Z'),
 ('aaaaaaaa-0000-4000-8000-00000000000a', 'Marché', 700, 'QT-4', 'en_attente', 'taxe', null, 'Awa Diop', null, null),
 ('aaaaaaaa-0000-4000-8000-00000000000a', 'Marché', 800, 'QT-5', 'paye', 'guichet', null, 'Awa Diop', 'QUIT-2025-000009', '2025-12-31T23:30:00Z'),
 ('aaaaaaaa-0000-4000-8000-00000000000a', 'Marché', 900, 'QT-6', 'paye', 'guichet', null, 'Awa Diop', 'QUIT-2027-000001', '2027-01-01T00:00:00Z'),
 ('bbbbbbbb-0000-4000-8000-00000000000b', 'Marché', 9999, 'QT-7', 'paye', 'guichet', null, 'Autre Commune', 'QUIT-2026-000100', '2026-03-10T10:00:00Z');

insert into public.marches(id, commune_id, numero, reference, type_marche, objet, mode, montant, attributaire, statut, date_lancement, date_attribution) values
 ('e0000001-0000-4000-8000-000000000001', 'aaaaaaaa-0000-4000-8000-00000000000a', 'M1', 'M-2026-01', 'travaux', 'Route; "lot 1"', 'Gré à gré', 1000000, 'SARL Routes', 'attribue', '2026-01-10', '2026-02-01'),
 ('e0000002-0000-4000-8000-000000000002', 'aaaaaaaa-0000-4000-8000-00000000000a', 'M2', 'M-2026-02', 'services', 'Brouillon', null, 777, null, 'preparation', null, null),
 ('e0000003-0000-4000-8000-000000000003', 'aaaaaaaa-0000-4000-8000-00000000000a', 'N-3', null, null, '=cmd|x', null, 500, null, 'en_cours', '2026-05-05', null),
 ('e0000004-0000-4000-8000-000000000004', 'aaaaaaaa-0000-4000-8000-00000000000a', 'M4', 'M-2025-01', 'travaux', 'Ancien', null, 123, null, 'attribue', null, '2025-06-01'),
 ('e0000005-0000-4000-8000-000000000005', 'bbbbbbbb-0000-4000-8000-00000000000b', 'B1', 'B-2026-01', 'travaux', 'Marché de B', null, 4242, null, 'attribue', null, '2026-02-02');
insert into public.marches_avenants(commune_id, marche_id, montant_supplementaire) values ('aaaaaaaa-0000-4000-8000-00000000000a', 'e0000001-0000-4000-8000-000000000001', 250000);

insert into public.engagements(id, commune_id, montant, statut, date_engagement) values
 ('f0000001-0000-4000-8000-000000000001', 'aaaaaaaa-0000-4000-8000-00000000000a', 400000, 'engage', '2026-03-01'),
 ('f0000002-0000-4000-8000-000000000002', 'aaaaaaaa-0000-4000-8000-00000000000a', 111, 'annule', '2026-03-02'),
 ('f0000003-0000-4000-8000-000000000003', 'aaaaaaaa-0000-4000-8000-00000000000a', 222, 'engage', '2026-03-03'),
 ('f0000004-0000-4000-8000-000000000004', 'aaaaaaaa-0000-4000-8000-00000000000a', 333, 'engage', '2025-03-04'),
 ('f0000005-0000-4000-8000-000000000005', 'bbbbbbbb-0000-4000-8000-00000000000b', 444, 'engage', '2026-03-05');
insert into public.budgets(commune_id, annee) values ('aaaaaaaa-0000-4000-8000-00000000000a', 2026);
insert into public.budget_lignes(commune_id, montant_prevu) values ('aaaaaaaa-0000-4000-8000-00000000000a', 1000);

insert into public.actes_etat_civil(id, commune_id, type_acte, numero_acte, annee_acte, date_evenement, nom, prenom, signe_le) values
 ('c0000001-0000-4000-8000-000000000001', 'aaaaaaaa-0000-4000-8000-00000000000a', 'naissance', '1', 2026, '2026-01-02', 'Sow', 'Fatou', now()),
 ('c0000002-0000-4000-8000-000000000002', 'aaaaaaaa-0000-4000-8000-00000000000a', 'naissance', '2', 2026, '2026-01-03', 'Ba', 'Ibou', null),
 ('c0000003-0000-4000-8000-000000000003', 'bbbbbbbb-0000-4000-8000-00000000000b', 'naissance', '1', 2026, '2026-01-02', 'Ndiaye', 'Aby', now()),
 ('c0000004-0000-4000-8000-000000000004', 'aaaaaaaa-0000-4000-8000-00000000000a', 'deces', '7', 2025, '2025-01-02', 'Fall', 'Omar', now());
insert into public.actes_mentions_marginales(acte_id, type_mention, motif) values ('c0000001-0000-4000-8000-000000000001', 'rectification', 'Orthographe');

-- Verrou de contrôle : toute écriture dans le budget lève une erreur ; empreinte du contenu avant export.
create function testh.no_write() returns trigger language plpgsql as $$ begin raise exception 'écriture interdite sur %', tg_table_name using errcode = 'P0001'; end $$;
create trigger zz_no_write before insert or update or delete on public.engagements for each row execute function testh.no_write();
create trigger zz_no_write before insert or update or delete on public.budgets for each row execute function testh.no_write();
create trigger zz_no_write before insert or update or delete on public.budget_lignes for each row execute function testh.no_write();
create table testh.avant as select (select md5(string_agg(e::text, '' order by e.id)) from public.engagements e) as eng,
  (select md5(string_agg(b::text, '' order by b.id)) from public.budgets b) as bud, (select md5(string_agg(l::text, '' order by l.id)) from public.budget_lignes l) as lig;
SQL

# 4. Droits : refus par rôle, anon, anonymes ; isolation par commune.
psql -X -v ON_ERROR_STOP=1 -q <<'SQL'
select testh.login('a0000000-0000-4000-8000-000000000003'); set role authenticated;   -- adjoint
select testh.denied('select public.export_finances_locales(2026)', '42501');
reset role; select testh.login('a0000000-0000-4000-8000-000000000004'); set role authenticated;  -- secrétariat
select testh.denied('select public.export_finances_locales(2026)', '42501');
reset role; select testh.login('a0000000-0000-4000-8000-000000000005'); set role authenticated;  -- agent
select testh.denied('select public.export_finances_locales(2026)', '42501');
reset role; select testh.login('a0000000-0000-4000-8000-000000000006'); set role authenticated;  -- état civil
select testh.denied('select public.export_finances_locales(2026)', '42501');
reset role; select testh.login('a0000000-0000-4000-8000-000000000001', true); set role authenticated;  -- compte anonyme (jeton d'un maire, drapeau anonyme)
select testh.denied('select public.export_finances_locales(2026)', '42501');
select testh.denied('select public.export_registre_ec(2026)', '42501');
reset role; select set_config('request.jwt.claims', '', false); set role authenticated;  -- sans session
select testh.denied('select public.export_finances_locales(2026)', '28000');
reset role; set role anon;
select testh.denied('select public.export_finances_locales(2026)', '42501');
select testh.denied('select public.export_registre_ec(2026)', '42501');
reset role;
SQL

# 5. Contenu, CSV, mapping, reproductibilité, budget suspendu (maire A).
psql -X -v ON_ERROR_STOP=1 -q <<'SQL'
select testh.login('a0000000-0000-4000-8000-000000000001'); set role authenticated;
do $$ declare r jsonb; r2 jsonb; l text[]; begin
  perform testh.denied('select public.export_finances_locales(null)', '22023');
  perform testh.denied('select public.export_finances_locales(1999)', '22023');
  r := public.export_finances_locales(2026);
  assert r->>'format' = 'finances-locales-export' and r->>'commune' = 'Commune A' and (r->>'annee')::int = 2026, 'entête';
  assert (r->'donnees'->'nb') = '{"recettes":3,"marches":2,"engagements":0}'::jsonb, 'effectifs : ' || (r->'donnees'->>'nb');
  assert (r->'donnees'->'totaux'->>'recettes')::numeric = 20000.50, 'total recettes';
  assert (r->'donnees'->'totaux'->>'marches')::numeric = 1250500, 'total marchés (avenant inclus)';
  assert (r->>'engagements_suspendus')::boolean and jsonb_array_length(r->'donnees'->'engagements') = 0, 'budget suspendu : engagements non lus';
  assert (r->>'nb_lignes_sans_compte')::int = 5, 'sans mapping : 5 lignes sans compte';
  assert r->'donnees'->'recettes'->0->>'code_nature' = 'taxe:Marché' and r->'donnees'->'recettes'->2->>'code_nature' = 'demande:Acte de naissance', 'natures des recettes';
  assert r->'donnees'->'recettes'->2->>'origine' = 'demande', 'origine demande';
  assert (r->'donnees'->'marches'->0->>'montant_avenants')::numeric = 250000, 'avenants';
  assert r::text not like '%Diop%' and r::text not like '%Fall%' and r::text not like '%citoyen%', 'aucune donnée personnelle dans l''export';
  l := string_to_array(r->>'csv', E'\r\n');
  assert array_length(l, 1) = 6, 'CSV : 1 entête + 5 lignes, obtenu ' || array_length(l, 1);
  assert l[1] = 'section;reference;date;code_nature;compte;libelle;statut;montant', 'entête CSV';
  assert l[2] = 'recettes;QUIT-2026-000001;2026-03-10;taxe:Marché;;Marché;paye;5000.00', 'ligne CSV recette : ' || l[2];
  assert l[3] like 'recettes;QUIT-2026-000002;2026-06-01;taxe:Patente;;Patente;paye;12000.50', 'décimales';
  assert l[5] = 'marches;M-2026-01;2026-02-01;marche:travaux;;"Route; ""lot 1""";attribue;1250000.00', 'échappement ; et " : ' || l[5];
  assert l[6] = 'marches;N-3;2026-05-05;marche:non_classe;;''=cmd|x;en_cours;500.00', 'injection de formule neutralisée : ' || l[6];
  r2 := public.export_finances_locales(2026);
  assert r->>'empreinte' = r2->>'empreinte' and r->'donnees' = r2->'donnees' and r->>'csv' = r2->>'csv', 'export reproductible';
  assert (public.export_finances_locales(2025)->'donnees'->'nb'->>'recettes')::int = 1, '31/12/2025 23:30 UTC = 2025 (Africa/Dakar)';
  assert (public.export_finances_locales(2027)->'donnees'->'nb'->>'recettes')::int = 1, '2027';
end $$;

-- Mapping : finances et maire écrivent, les autres non ; commune B ne voit rien ; code_nature immuable.
insert into public.mapping_comptable(code_nature, compte, libelle) values ('taxe:Marché', '7061', 'Droits de place');
select testh.denied($q$insert into public.mapping_comptable(code_nature, compte) values ('invalide', '7061')$q$, '23514');
select testh.denied($q$insert into public.mapping_comptable(code_nature, compte) values ('taxe:Marché', '7062')$q$, '23505');
select testh.denied($q$insert into public.mapping_comptable(commune_id, code_nature, compte) values ('bbbbbbbb-0000-4000-8000-00000000000b', 'taxe:X', '1')$q$, '42501');
select testh.denied($q$update public.mapping_comptable set code_nature = 'taxe:Y'$q$, '42501');
do $$ declare r jsonb; l text[]; begin
  r := public.export_finances_locales(2026);
  l := string_to_array(r->>'csv', E'\r\n');
  assert l[2] = 'recettes;QUIT-2026-000001;2026-03-10;taxe:Marché;7061;Marché;paye;5000.00', 'compte appliqué : ' || l[2];
  assert (r->>'nb_lignes_sans_compte')::int = 4, 'une ligne mappée de moins';
end $$;
reset role; select testh.login('a0000000-0000-4000-8000-000000000002'); set role authenticated;  -- finances A
insert into public.mapping_comptable(code_nature, compte) values ('taxe:Patente', '7064');
select testh.denied($q$select public.export_finances_locales(null)$q$, '22023');
reset role; select testh.login('a0000000-0000-4000-8000-000000000004'); set role authenticated;  -- secrétariat
select testh.denied($q$insert into public.mapping_comptable(code_nature, compte) values ('taxe:Z', '1')$q$, '42501');
do $$ begin assert (select count(*) from public.mapping_comptable) = 0, 'secrétariat : aucune ligne visible'; end $$;
reset role; select testh.login('a0000000-0000-4000-8000-000000000008'); set role authenticated;  -- finances B
do $$ declare r jsonb; begin
  assert (select count(*) from public.mapping_comptable) = 0, 'commune B : mapping de A invisible';
  r := public.export_finances_locales(2026);
  assert r->>'commune' = 'Commune B' and (r->'donnees'->'nb'->>'recettes')::int = 1 and (r->'donnees'->'totaux'->>'recettes')::numeric = 9999, 'commune B : ses seules recettes';
  assert (r->'donnees'->'nb'->>'marches')::int = 1 and r::text not like '%Route%', 'commune B : ses seuls marchés';
end $$;
reset role;
SQL

# 6. Rattachement engagements : droits RLS, puis budget actif -> engagements lus (annulés, autres communes et hors année exclus).
psql -X -v ON_ERROR_STOP=1 -q <<'SQL'
select testh.login('a0000000-0000-4000-8000-000000000003'); set role authenticated;  -- adjoint : lecture seule
select testh.denied($q$insert into public.marches_engagements(marche_id, engagement_id) values ('e0000001-0000-4000-8000-000000000001', 'f0000001-0000-4000-8000-000000000001')$q$, '42501');
reset role; select testh.login('a0000000-0000-4000-8000-000000000002'); set role authenticated;  -- finances A
insert into public.marches_engagements(marche_id, engagement_id) values
 ('e0000001-0000-4000-8000-000000000001', 'f0000001-0000-4000-8000-000000000001'), ('e0000001-0000-4000-8000-000000000001', 'f0000002-0000-4000-8000-000000000002'),
 ('e0000001-0000-4000-8000-000000000001', 'f0000004-0000-4000-8000-000000000004'), ('e0000001-0000-4000-8000-000000000001', 'f0000005-0000-4000-8000-000000000005');
select testh.denied($q$insert into public.marches_engagements(marche_id, engagement_id, commune_id) values ('e0000001-0000-4000-8000-000000000001', 'f0000003-0000-4000-8000-000000000003', 'bbbbbbbb-0000-4000-8000-00000000000b')$q$, '42501');
do $$ declare r jsonb; begin
  r := public.export_finances_locales(2026);   -- toujours suspendu : aucune lecture des engagements
  assert (r->>'engagements_suspendus')::boolean and (r->'donnees'->'nb'->>'engagements')::int = 0, 'suspendu : engagements non exportés';
end $$;
reset role;
update public.fonctionnalites_plateforme set suspendue = false where code = 'budget_local';
select testh.login('a0000000-0000-4000-8000-000000000002'); set role authenticated;
do $$ declare r jsonb; r2 jsonb; l text[]; begin
  r := public.export_finances_locales(2026);
  assert not (r->>'engagements_suspendus')::boolean, 'budget actif';
  assert (r->'donnees'->'nb'->>'engagements')::int = 1 and (r->'donnees'->'totaux'->>'engagements')::numeric = 400000, 'un seul engagement exporté : ' || (r->'donnees'->>'nb');
  assert r->'donnees'->'engagements'->0->>'code_nature' = 'engagement:marche' and r->'donnees'->'engagements'->0->>'marche_reference' = 'M-2026-01', 'engagement rattaché';
  l := string_to_array(r->>'csv', E'\r\n');
  assert array_length(l, 1) = 7 and l[7] like 'engagements;M-2026-01;2026-03-01;engagement:marche;;%;engage;400000.00', 'ligne CSV engagement : ' || l[7];
  r2 := public.export_finances_locales(2026);
  assert r->>'empreinte' = r2->>'empreinte', 'reproductible avec engagements';
end $$;
reset role;
SQL

# 7. Lecture seule : aucune écriture dans le budget (verrous de contrôle intacts), journal sans donnée personnelle.
psql -X -v ON_ERROR_STOP=1 -q <<'SQL'
do $$ begin
  assert (select eng from testh.avant) is not distinct from (select md5(string_agg(e::text, '' order by e.id)) from public.engagements e), 'engagements modifiés';
  assert (select bud from testh.avant) is not distinct from (select md5(string_agg(b::text, '' order by b.id)) from public.budgets b), 'budgets modifiés';
  assert (select lig from testh.avant) is not distinct from (select md5(string_agg(l::text, '' order by l.id)) from public.budget_lignes l), 'budget_lignes modifiées';
  assert (select count(*) from public.audit_log where action like 'export_finances_locales:2026:%') >= 3, 'exports journalisés';
  assert not exists(select 1 from public.audit_log where action ~* '(diop|fall|awa|moussa)' or action like '%@%'), 'aucune donnée personnelle dans le journal';
end $$;
SQL

# 8. LGEC : registre en lecture seule.
psql -X -v ON_ERROR_STOP=1 -q <<'SQL'
select testh.login('a0000000-0000-4000-8000-000000000001'); set role authenticated;  -- maire A
do $$ declare r jsonb; begin
  r := public.export_registre_ec(2026);
  assert (r->>'nb_actes')::int = 1 and (r->>'nb_non_signes_exclus')::int = 1, 'signés / non signés : ' || (r->>'nb_actes') || '/' || (r->>'nb_non_signes_exclus');
  assert r->'actes'->0->>'nom' = 'Sow' and jsonb_array_length(r->'actes'->0->'mentions_marginales') = 1, 'acte et mention marginale';
  assert r::text not like '%Ndiaye%', 'autre commune exclue';
  assert (public.export_registre_ec(2025, 'deces')->>'nb_actes')::int = 1, 'filtre type / année';
  assert (public.export_registre_ec(2026, 'mariage')->>'nb_actes')::int = 0, 'aucun mariage';
  assert public.export_registre_ec(2026)->'actes' = public.export_registre_ec(2026)->'actes', 'reproductible';
end $$;
select testh.denied('select public.export_registre_ec(2026, ''autre'')', '22023');
select testh.denied('select public.export_registre_ec(null)', '22023');
select testh.denied($q$update public.actes_etat_civil set identifiant_national = 'X1'$q$, '42501');
reset role; select testh.login('a0000000-0000-4000-8000-000000000006'); set role authenticated;  -- état civil : autorisé
select testh.denied('select public.export_registre_ec(1500)', '22023');
do $$ begin assert (public.export_registre_ec(2026)->>'nb_actes')::int = 1, 'état civil autorisé'; end $$;
reset role; select testh.login('a0000000-0000-4000-8000-000000000004'); set role authenticated;  -- secrétariat : refusé
select testh.denied('select public.export_registre_ec(2026)', '42501');
reset role; select testh.login('a0000000-0000-4000-8000-000000000005'); set role authenticated;  -- agent : refusé
select testh.denied('select public.export_registre_ec(2026)', '42501');
reset role; select testh.login('a0000000-0000-4000-8000-000000000007'); set role authenticated;  -- maire B : ses actes seulement
do $$ declare r jsonb; begin r := public.export_registre_ec(2026); assert r->'actes'->0->>'nom' = 'Ndiaye' and (r->>'nb_actes')::int = 1, 'maire B : ses actes'; end $$;
reset role;
-- Identifiant national : unique par commune, libre entre communes, format contrôlé.
update public.actes_etat_civil set identifiant_national = 'NAT/2026/1' where id = 'c0000001-0000-4000-8000-000000000001';
update public.actes_etat_civil set identifiant_national = 'NAT/2026/1' where id = 'c0000003-0000-4000-8000-000000000003';
do $$ begin
  begin update public.actes_etat_civil set identifiant_national = 'NAT/2026/1' where id = 'c0000004-0000-4000-8000-000000000004'; raise exception 'doublon accepté';
  exception when unique_violation then null; end;
  begin update public.actes_etat_civil set identifiant_national = 'espace interdit' where id = 'c0000004-0000-4000-8000-000000000004'; raise exception 'format accepté';
  exception when check_violation then null; end;
  assert (select count(*) from public.audit_log where action like 'export_registre_ec:%') >= 5, 'exports du registre journalisés';
end $$;
SQL
echo "OK : interopérabilité en lecture seule (finances locales + registre LGEC)"
