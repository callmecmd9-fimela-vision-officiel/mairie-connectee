#!/usr/bin/env bash
# Parcours critiques en SQL (supabase/VERIFY_ALL.sql, section « PARCOURS CRITIQUES », transaction annulée) — sans réseau, base JETABLE.
#   1. interrupteur de fonctionnalités (20261210000100) : écriture refusée, lecture budget bloquée, lecture registre autorisée
#   2. convocation « présence requise » visible via suivre_demande (20261210000200)
#   3. isolation entre deux communes sur demandes et paiements_taxes
# Schéma : stubs minimaux (tables, auth, politiques) + migrations RÉELLES 20261115211717 (boucle isolation_commune), 20261203000300,
# 20261210000100 et 20261210000200. Puis VERIFY_ALL.sql avec fimela.verify_critiques=on : un contrôle en échec => psql en erreur => ce script échoue.
# Enfin 6 mutations volontaires (bris d'un garde) : chacune DOIT faire échouer VERIFY_ALL.sql, sinon le contrôle correspondant est sans effet.
#   Exemple : PGHOST=localhost PGPORT=54329 PGUSER=postgres PGPASSWORD=pw PGDATABASE=postgres bash tests/postgres/parcours-critiques-integration.sh
set -euo pipefail
: "${PGHOST:?}" "${PGPORT:?}" "${PGUSER:?}" "${PGDATABASE:?}"; export PGSSLMODE=disable PGPASSWORD="${PGPASSWORD:-x}"
HERE="$(cd "$(dirname "$0")" && pwd)"; M="$HERE/../../supabase/migrations"; VERIFY="$HERE/../../supabase/VERIFY_ALL.sql"
EXPECTED=40   # nombre de contrôles de la section ; à mettre à jour si la section change (détecte un contrôle perdu ou ignoré)
case "${PGDATABASE}" in *prod*|*production*) echo "REFUS : base de production"; exit 2;; esac
if [ "$(psql -X -At -c "select to_regclass('auth.users') is not null")" = "t" ] && [ "$(psql -X -At -c "select count(*) from auth.users where coalesce(email,'') not like '%@example.test'")" != "0" ]; then
  echo "REFUS : la base contient des utilisateurs Auth réels"; exit 2; fi
SQL() { PGOPTIONS="${PGOPTIONS:-} -c client_min_messages=notice" psql -X -v ON_ERROR_STOP=1 -q "$@"; }

SQL -c "drop schema if exists public cascade; create schema public; drop schema if exists private cascade; drop schema if exists auth cascade;" 2>/dev/null || true
SQL <<'SQL'
do $r$ begin
  if not exists (select 1 from pg_roles where rolname='anon') then create role anon nologin; end if;
  if not exists (select 1 from pg_roles where rolname='authenticated') then create role authenticated nologin; end if;
  if not exists (select 1 from pg_roles where rolname='service_role') then create role service_role nologin; end if;
end $r$;
grant usage on schema public to anon, authenticated, service_role;
create schema private; create schema auth;
create table auth.users(id uuid primary key, email text);
create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid $$;
create function auth.jwt() returns jsonb language sql stable as $$ select coalesce(nullif(current_setting('request.jwt.claims',true),''),'{}')::jsonb $$;
create table public.communes(id uuid primary key default gen_random_uuid(), slug text unique not null, nom text not null, statut text not null default 'actif');
create table public.profiles(id uuid primary key, role text not null default 'citoyen', commune_id uuid, nom text, actif boolean default true);
create function private.my_commune() returns uuid language sql stable security definer set search_path='' as $$ select commune_id from public.profiles where id=auth.uid() $$;
create function private.my_role() returns text language sql stable security definer set search_path='' as $$ select role from public.profiles where id=auth.uid() and coalesce(actif,true) $$;
create function private.can(roles text[]) returns boolean language sql stable security definer set search_path='' as $$ select coalesce(private.my_role()=any(roles),false) $$;
create function private.hors_maintenance() returns boolean language sql stable security definer set search_path='' as $$ select true $$;
-- Colonnes de public.demandes d'après docs/database/PRODUCTION_SCHEMA_CATALOG_2026-11-19.json (+ colonnes de 20261202001600 lues par v_suivi_public).
create table public.demandes(id uuid primary key default gen_random_uuid(), commune_id uuid not null, numero text not null, type text not null, nom text not null,
  message text not null, statut text not null default 'nouvelle', citoyen_id uuid, created_at timestamptz not null default now(), objet text, contact text,
  service text, reponse text, pieces text[] not null default '{}', updated_at timestamptz not null default now(), num_suivi text, montant_du numeric, lieu_retrait text);
create table public.demande_historique(id bigint generated always as identity primary key, demande_id uuid not null, commune_id uuid not null, statut text, service text, auteur uuid, created_at timestamptz not null default now());
create table public.citoyen_notifications(id bigint generated always as identity primary key, user_id uuid, commune_id uuid, demande_id uuid, titre text, corps text, created_at timestamptz not null default now());
create table public.paiements_taxes(id uuid primary key default gen_random_uuid(), commune_id uuid not null, citoyen_id uuid, montant numeric, statut text, quittance_url text);
-- Banc d'essai : tables d'état civil et de budget minimales (seul commune_id compte pour l'interrupteur).
create table public.actes_etat_civil(id uuid primary key default gen_random_uuid(), commune_id uuid not null);
create table public.budgets(id uuid primary key default gen_random_uuid(), commune_id uuid not null);
create table public.engagements(id uuid primary key default gen_random_uuid(), commune_id uuid not null);
alter table public.demandes enable row level security; alter table public.paiements_taxes enable row level security;
alter table public.actes_etat_civil enable row level security; alter table public.budgets enable row level security; alter table public.engagements enable row level security;
-- demandes_personnel : expression de production (catalogue du 2026-11-19).
create policy demandes_personnel on public.demandes for all to authenticated
  using ((select private.can('{maire,adjoint,cabinet,secretariat,agent,etat_civil,technique,finances,rh}'::text[])) and (commune_id=(select private.my_commune()) or (select private.my_role())='super_admin')
    and ((select private.my_role()) = any(array['maire','adjoint','cabinet','secretariat','agent','super_admin']) or service=(select private.my_role()) or ((select private.my_role())='etat_civil' and type='État civil')))
  with check ((select private.can('{maire,adjoint,cabinet,secretariat,agent,etat_civil,technique,finances,rh}'::text[])) and (commune_id=(select private.my_commune()) or (select private.my_role())='super_admin'));
create policy maintenance_serveur on public.demandes as restrictive for all to authenticated using ((select private.hors_maintenance())) with check ((select private.hors_maintenance()));
-- paiements_taxes : politiques de supabase/proposed/20261124_paiements_taxes_portail_fiscal.sql (lecture citoyen / personnel de la commune).
create policy ptx_cit_sel on public.paiements_taxes for select to authenticated using (citoyen_id=(select auth.uid()));
create policy ptx_cit_ins on public.paiements_taxes for insert to authenticated with check (citoyen_id=(select auth.uid()) and statut='en_attente');
create policy ptx_staff_sel on public.paiements_taxes for select to authenticated
  using (exists(select 1 from public.profiles p where p.id=(select auth.uid()) and p.commune_id=paiements_taxes.commune_id and p.role in('maire','finances','secretariat','agent')));
-- Pire cas volontaire : écriture ouverte côté RLS sur état civil / budget, pour prouver que les triggers de l'interrupteur protègent seuls.
create policy test_sel on public.actes_etat_civil for select to authenticated using (true);
create policy test_ecr on public.actes_etat_civil for all to authenticated using (true) with check (true);
create policy test_sel on public.budgets for select to authenticated using (true);
create policy test_ecr on public.budgets for all to authenticated using (true) with check (true);
create policy test_sel on public.engagements for select to authenticated using (true);
create policy test_ecr on public.engagements for all to authenticated using (true) with check (true);
grant usage on schema auth, private to authenticated, anon;
grant execute on all functions in schema auth, private to authenticated, anon;
grant all on all tables in schema public to authenticated;
SQL
# Isolation par commune : boucle réelle de 20261115211717 (lignes 1 à 9), appliquée à toutes les tables ayant commune_id.
sed -n 1,9p "$M/20261115211717_saas_p1_isolation_tenants.sql" | SQL
# Migrations réelles, appliquées deux fois (idempotence).
for f in 20261203000300_fix_rls_demandes_citoyen 20261210000100_interrupteur_fonctionnalites 20261210000200_demandes_presence_requise; do
  SQL -f "$M/$f.sql" -f "$M/$f.sql"
done
# Droits : anon sans accès direct aux tables ; les RPC publiques gardent EXECUTE par défaut (PUBLIC).
SQL -c "revoke all on all tables in schema public from anon; grant all on all tables in schema public to authenticated; revoke all on public.fonctionnalites_plateforme from authenticated; grant select on public.fonctionnalites_plateforme to authenticated;"

# --- Passage nominal : tous les contrôles doivent être verts -------------------------------------------------------------
OUT="$(PGOPTIONS="-c fimela.verify_critiques=on" SQL -f "$VERIFY" 2>&1 >/dev/null)" || { echo "$OUT"; echo "ECHEC : VERIFY_ALL.sql (parcours critiques)"; exit 1; }
echo "$OUT" | grep -q "PARCOURS CRITIQUES : $EXPECTED controles OK" || { echo "$OUT"; echo "ECHEC : nombre de contrôles inattendu (attendu $EXPECTED) ou section ignorée"; exit 1; }
echo "OK   parcours critiques : $EXPECTED contrôles verts (transaction annulée)"
[ "$(SQL -At -c "select count(*) from public.communes where slug like 'verif-%'")" = "0" ] || { echo "ECHEC : la transaction n'a pas été annulée"; exit 1; }
echo "OK   aucune donnée résiduelle"
# Sans le drapeau : section ignorée, aucune écriture.
OUT="$(SQL -f "$VERIFY" 2>&1 >/dev/null)"; echo "$OUT" | grep -q "IGNORES" || { echo "ECHEC : la section devrait être ignorée sans fimela.verify_critiques"; exit 1; }
echo "OK   section ignorée sans drapeau"

# --- Mutations : chaque bris d'un garde DOIT faire échouer VERIFY_ALL.sql (la mutation est annulée par le ROLLBACK de la section) -----------------
mutant() { # $1 = contrôle attendu en échec (extrait), $2 = SQL de mutation
  local f; f="$(mktemp)"; printf 'begin;\n%s\n' "$2" > "$f"
  if OUT="$(PGOPTIONS="-c fimela.verify_critiques=on" SQL -f "$f" -f "$VERIFY" 2>&1 >/dev/null)"; then rm -f "$f"; echo "$OUT"; echo "ECHEC : mutation non détectée : $1"; exit 1; fi
  rm -f "$f"
  echo "$OUT" | grep -q "ECHEC CONTROLE : .*$1" || { echo "$OUT"; echo "ECHEC : la mutation « $1 » a échoué pour une autre raison"; exit 1; }
  echo "OK   mutation détectée : $1"
}
mutant "insert sur budgets refuse quand suspendue" "alter table public.budgets disable trigger zz_gate_ff;"
mutant "lecture budgets bloquee" "drop policy ff_gate_sel on public.budgets;"
mutant "ecriture d'un paiement dans B refusee" "drop policy isolation_commune on public.paiements_taxes;"
mutant "le maire de A ne voit que les 3 demandes de A" "drop policy isolation_commune on public.demandes; create policy fuite on public.demandes for select to authenticated using (true);"
mutant "convocation visible" "create or replace function public.suivre_demande(p_commune text,p_numero text) returns table(type text,statut text,service text,reponse text,cree timestamptz,historique jsonb) language sql stable security definer set search_path to '' as \$f\$ select d.type,d.statut,d.service,null::text,d.created_at,'[]'::jsonb from public.demandes d join public.communes c on c.id=d.commune_id where c.slug=p_commune and d.numero=upper(trim(p_numero)) \$f\$;"
mutant "lecture du registre autorisee" "create policy bloque_registre on public.actes_etat_civil as restrictive for select to authenticated using (false);"
echo "TOUS OK"
