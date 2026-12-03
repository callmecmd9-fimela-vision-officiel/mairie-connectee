#!/usr/bin/env bash
# Intégrité du budget et droits TRUNCATE (supabase/migrations/20261203140000_budget_integrite_et_droits_truncate.sql).
# Vérifie : TRUNCATE / TRIGGER / REFERENCES retirés à anon et authenticated ; lignes figées après le vote ; montant réalisé figé à la clôture ;
# engagement figé hors statut « engagé » ; création sans champs de circuit ; contrôle de crédit (cumul, annulation, ligne de recette) ; idempotence.
set -euo pipefail
: "${PGHOST:?}" "${PGPORT:?}" "${PGUSER:?}" "${PGPASSWORD:-x}" "${PGDATABASE:?}"
export PGSSLMODE=disable
HERE="$(cd "$(dirname "$0")" && pwd)"
MIG="$HERE/../../supabase/migrations/20261203140000_budget_integrite_et_droits_truncate.sql"

psql -X -v ON_ERROR_STOP=1 -q <<'SQL'
do $roles$
begin
  if not exists (select 1 from pg_catalog.pg_roles where rolname = 'anon') then create role anon nologin; end if;
  if not exists (select 1 from pg_catalog.pg_roles where rolname = 'authenticated') then create role authenticated nologin; end if;
end
$roles$;
drop schema if exists public cascade; drop schema if exists private cascade;
create schema public; create schema private;
grant usage on schema public to anon, authenticated;
alter default privileges in schema public grant all on tables to anon, authenticated;

create table public.budgets(id uuid primary key default gen_random_uuid(), commune_id uuid not null, annee int not null, statut text not null default 'brouillon',
  date_dob date, pv_dob_url text, date_transmission_tutelle date, preuve_transmission_url text, statut_tutelle text, unique (id, commune_id));
create table public.budget_lignes(id uuid primary key default gen_random_uuid(), commune_id uuid not null, budget_id uuid not null,
  chapitre text not null, article text not null, type_recette_depense text not null, montant_prevu numeric(15,2) not null default 0,
  montant_realise numeric(15,2) not null default 0, foreign key (budget_id, commune_id) references public.budgets(id, commune_id) on delete cascade, unique (id, commune_id));
create table public.engagements(id uuid primary key default gen_random_uuid(), commune_id uuid not null, budget_ligne_id uuid not null,
  montant numeric(15,2) not null check (montant > 0), statut text not null default 'engage', date_engagement date not null default current_date,
  ordonnateur_id uuid, date_ordonnancement date, comptable_public text, statut_tresor text, ref_quittance_tresor text, date_paiement_tresor date,
  foreign key (budget_ligne_id, commune_id) references public.budget_lignes(id, commune_id));
alter table public.budgets add constraint budgets_dob_avant_vote_chk check (statut in ('dob','brouillon') or (date_dob is not null and nullif(btrim(pv_dob_url), '') is not null)) not valid;
alter table public.budgets add constraint budgets_transmission_apres_dob_chk check (date_transmission_tutelle is null or date_dob is null or date_transmission_tutelle >= date_dob) not valid;
alter table public.budgets add constraint budgets_tutelle_avant_approbation_chk check (statut not in ('approuve','cloture') or (date_transmission_tutelle is not null and statut_tutelle = 'approuve')) not valid;
alter table public.engagements add constraint engagements_ordonnancement_chk check (statut not in ('ordonnance','paye') or (ordonnateur_id is not null and date_ordonnancement is not null)) not valid;
alter table public.engagements add constraint engagements_paiement_tresor_chk check (statut <> 'paye' or (comptable_public is not null and statut_tresor = 'paye')) not valid;
SQL

psql -X -v ON_ERROR_STOP=1 -q -f "$MIG"
psql -X -v ON_ERROR_STOP=1 -q -f "$MIG"   # idempotence

C=11111111-1111-1111-1111-111111111111
B1=aaaaaaaa-0000-0000-0000-000000000001
L1=bbbbbbbb-0000-0000-0000-000000000001
L2=bbbbbbbb-0000-0000-0000-000000000002
psql -X -v ON_ERROR_STOP=1 -q <<SQL
insert into public.budgets(id, commune_id, annee, statut) values ('$B1', '$C', 2027, 'brouillon');
insert into public.budget_lignes(id, commune_id, budget_id, chapitre, article, type_recette_depense, montant_prevu) values
  ('$L1', '$C', '$B1', '60', '601', 'depense', 1000), ('$L2', '$C', '$B1', '70', '701', 'recette', 5000);
SQL

fails=0
ok() { echo "ok : $1"; }
ko() { echo "ECHEC : $1"; fails=$((fails + 1)); }
# attend : "ok" (la requête doit réussir) ou un motif d'erreur ; exécutée en tant que authenticated
essai() {
  local nom="$1" attendu="$2" sql="$3" out
  if out=$(psql -X -v ON_ERROR_STOP=1 -q -c "set role authenticated; $sql" 2>&1); then
    [[ "$attendu" == "ok" ]] && ok "$nom" || ko "$nom (aurait dû être refusé)"
  else
    if [[ "$attendu" != "ok" && "$out" == *"$attendu"* ]]; then ok "$nom"; else ko "$nom : $out"; fi
  fi
}

essai "TRUNCATE refusé à authenticated" "permission denied" "truncate table public.engagements"
essai "TRUNCATE refusé à anon" "permission denied" "reset role; set role anon; truncate table public.budgets"
essai "création d'un trigger refusée à authenticated" "permission denied" "create trigger x after insert on public.budgets for each row execute function private.budget_lignes_garde()"
droit=$(psql -X -tAc "select count(*) from information_schema.role_table_grants where table_schema='public' and grantee in ('anon','authenticated') and privilege_type in ('TRUNCATE','TRIGGER','REFERENCES')")
[[ "$droit" == "0" ]] && ok "plus aucun droit TRUNCATE/TRIGGER/REFERENCES" || ko "droits restants : $droit"
psql -X -q -c "create table public.neuve(id int)"
droit=$(psql -X -tAc "select count(*) from information_schema.role_table_grants where table_name='neuve' and grantee='authenticated' and privilege_type='TRUNCATE'")
[[ "$droit" == "0" ]] && ok "une table créée plus tard n'a pas TRUNCATE" || ko "droits par défaut"

# Crédit
essai "engagement dans le crédit" ok "insert into public.engagements(commune_id, budget_ligne_id, montant) values ('$C', '$L1', 600)"
essai "dépassement du crédit refusé" "Crédit insuffisant" "insert into public.engagements(commune_id, budget_ligne_id, montant) values ('$C', '$L1', 500)"
essai "engagement jusqu'au solde exact" ok "insert into public.engagements(commune_id, budget_ligne_id, montant) values ('$C', '$L1', 400)"
essai "engagement sur ligne de recette refusé" "ligne de dépense" "insert into public.engagements(commune_id, budget_ligne_id, montant) values ('$C', '$L2', 10)"
essai "hausse du montant au-delà du crédit refusée" "Crédit insuffisant" "update public.engagements set montant = 700 where montant = 600"
psql -X -q -c "update public.engagements set statut = 'annule' where montant = 400"
essai "crédit libéré par l'annulation" ok "insert into public.engagements(commune_id, budget_ligne_id, montant) values ('$C', '$L1', 400)"
essai "création avec champs d'ordonnancement refusée" "sans champs d'ordonnancement" "insert into public.engagements(commune_id, budget_ligne_id, montant, comptable_public) values ('$C', '$L1', 1, 'X')"

# Gel de l'engagement
psql -X -q -c "update public.engagements set statut = 'liquide' where montant = 600"
essai "montant figé après liquidation" "ne sont plus modifiables" "update public.engagements set montant = 100 where montant = 600"
essai "ligne figée après liquidation" "ne sont plus modifiables" "update public.engagements set budget_ligne_id = '$L2' where montant = 600"

# Gel des lignes
essai "ligne modifiable avant le vote" ok "update public.budget_lignes set montant_prevu = 1500 where id = '$L1'"
psql -X -q -c "update public.budgets set statut = 'vote', date_dob = '2026-10-01', pv_dob_url = 'https://pv'"
essai "ajout de ligne refusé après le vote" "plus ajouter" "insert into public.budget_lignes(commune_id, budget_id, chapitre, article, type_recette_depense, montant_prevu) values ('$C', '$B1', '61', '611', 'depense', 1)"
essai "suppression de ligne refusée après le vote" "plus supprimer" "delete from public.budget_lignes where id = '$L2'"
essai "montant prévu figé après le vote" "plus modifiable" "update public.budget_lignes set montant_prevu = 9999 where id = '$L1'"
essai "montant réalisé encore saisissable après le vote" ok "update public.budget_lignes set montant_realise = 100 where id = '$L1'"
psql -X -q -c "update public.budgets set statut = 'cloture', date_transmission_tutelle = '2026-11-01', statut_tutelle = 'approuve'"
essai "montant réalisé figé à la clôture" "Budget clôturé" "update public.budget_lignes set montant_realise = 200 where id = '$L1'"
# Chemin serveur (propriétaire) non bloqué
psql -X -v ON_ERROR_STOP=1 -q -c "update public.budget_lignes set montant_prevu = 2000 where id = '$L1'" && ok "chemin serveur inchangé" || ko "chemin serveur bloqué"

valid=$(psql -X -tAc "select count(*) from pg_constraint where conrelid in ('public.budgets'::regclass,'public.engagements'::regclass) and not convalidated")
[[ "$valid" == "0" ]] && ok "contraintes validées" || ko "contraintes non validées : $valid"

[[ $fails -eq 0 ]] && echo "TOUT EST OK" || { echo "$fails échec(s)"; exit 1; }
