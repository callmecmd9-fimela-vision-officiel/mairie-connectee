#!/usr/bin/env bash
# P3 onboarding : initialisation idempotente de fatick/djilass/joal/djirnda, sans effet sur fimela ni diofior.
# À lancer UNIQUEMENT sur un PostgreSQL local ou jetable (jamais la production). Variables PG* comme les autres scripts de ce dossier.
set -euo pipefail
: "${PGHOST:?}" "${PGPORT:?}" "${PGUSER:?}" "${PGPASSWORD:?}" "${PGDATABASE:?}"
export PGSSLMODE=disable
psql=(psql -X -v ON_ERROR_STOP=1 -Atq)
"${psql[@]}" <<'SQL'
create table public.communes (id uuid primary key default gen_random_uuid(), slug text unique, statut text, latitude double precision, longitude double precision, zoom_defaut int, bbox jsonb, geojson_perimetre jsonb);
create table public.indicateurs (commune_id uuid primary key references public.communes(id), couleur text, population int not null default 0);
create table public.parametres_systeme (commune_id text not null, cle text not null, valeur jsonb, primary key (commune_id, cle));
create table public.demarches (id uuid primary key default gen_random_uuid(), commune_id uuid not null references public.communes(id), type text not null, titre text not null, description text, pieces text, conditions text, delai text, autorite text,
  actif boolean not null default true, famille text, service text, frais text, retrait text, modele text, statut text not null default 'actif' check (statut in ('actif','inactif','archive')), relevee_etat boolean not null default false, lien_externe text);
insert into public.communes(slug, statut, latitude, bbox) values ('fimela','actif',14.133,'{"east":1}'), ('commune-de-diofior','essai',14.0,'{"east":1}'), ('fatick','essai',14.316,'{"east":1}'),
  ('djilass','essai',14.25,'{"east":1}'), ('djirnda','essai',13.98,'{"east":1}'), ('joal','essai',null,null);
insert into public.indicateurs(commune_id, couleur, population) select id, '#0b5a2e', 30886 from public.communes where slug='fimela';
insert into public.indicateurs(commune_id) select id from public.communes where slug in ('fatick','djilass','djirnda'); -- joal : ligne manquante volontairement
insert into public.parametres_systeme select id::text, 'idle_min', to_jsonb(30) from public.communes where slug='fatick'; -- valeur déjà fixée : ne doit pas être écrasée
insert into public.demarches(commune_id,type,titre,actif,statut,service,modele) select id,'État civil','Certificat de vie',true,'actif','etat_civil','identite' from public.communes where slug='fimela';
insert into public.demarches(commune_id,type,titre,actif,statut) select id,'Urbanisme','Démarche inactive de Fimela',false,'inactif' from public.communes where slug='fimela';
SQL
snap() { "${psql[@]}" -c "select md5(string_agg(x::text, '|' order by x::text)) from (select c.*, i::text i from public.communes c left join public.indicateurs i on i.commune_id=c.id where c.slug in ('fimela','commune-de-diofior')
  union all select null,null,null,null,null,null,null,null, d::text from public.demarches d where d.commune_id=(select id from public.communes where slug='fimela')) x"; }
AVANT=$(snap)
for i in 1 2; do # 2e passage = idempotence
  "${psql[@]}" -f supabase/proposed/20261128130000_p3_onboarding_communes_base.sql
  "${psql[@]}" -f supabase/proposed/20261128130100_p3_onboarding_communes_catalogue.sql
done
q() { "${psql[@]}" -c "$1"; }
[[ "$(snap)" == "$AVANT" ]] || { echo "FAIL: fimela ou diofior modifiés"; exit 1; }
[[ "$(q "select count(*) from public.indicateurs")" -eq 5 ]] || { echo "FAIL: indicateurs (attendu 5 : fimela + 4)"; exit 1; }
[[ "$(q "select count(*) from public.parametres_systeme where cle in ('idle_min','mdp_min')")" -eq 8 ]] || { echo "FAIL: parametres (attendu 4 x 2)"; exit 1; }
[[ "$(q "select valeur::text from public.parametres_systeme p join public.communes c on c.id::text=p.commune_id where c.slug='fatick' and cle='idle_min'")" == "30" ]] || { echo "FAIL: valeur existante écrasée"; exit 1; }
[[ "$(q "select count(*) from public.parametres_systeme p join public.communes c on c.id::text=p.commune_id where c.slug in ('fimela','commune-de-diofior')")" -eq 0 ]] || { echo "FAIL: paramètres créés pour fimela/diofior"; exit 1; }
[[ "$(q "select count(*) from public.demarches d join public.communes c on c.id=d.commune_id where c.slug in ('fatick','djilass','joal','djirnda')")" -eq 4 ]] || { echo "FAIL: catalogue (1 démarche active x 4 communes, sans doublon)"; exit 1; }
[[ "$(q "select count(*) from public.demarches d join public.communes c on c.id=d.commune_id where c.slug in ('fatick','djilass','joal','djirnda') and (d.actif or d.statut<>'inactif')")" -eq 0 ]] || { echo "FAIL: démarche copiée active"; exit 1; }
[[ "$(q "select count(*) from public.demarches d join public.communes c on c.id=d.commune_id where c.slug='commune-de-diofior'")" -eq 0 ]] || { echo "FAIL: catalogue copié vers diofior"; exit 1; }
[[ "$(q "select latitude is not null and bbox is not null and geojson_perimetre #>> '{properties,approximatif}'='true' from public.communes where slug='joal'")" == "t" ]] || { echo "FAIL: repère Joal"; exit 1; }
[[ "$(q "select latitude from public.communes where slug='fatick'")" == "14.316" ]] || { echo "FAIL: repère existant modifié"; exit 1; }
echo "OK onboarding communes : additif, idempotent, fimela et diofior intacts"
