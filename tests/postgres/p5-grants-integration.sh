#!/usr/bin/env bash
# P5 (grants + limitation de débit) : teste supabase/proposed/20261128132000_p5_durcissement_grants.sql et 20261128132100_p5_limitation_debit_signalement.sql
# sur un PostgreSQL LOCAL OU JETABLE (jamais la production). Variables PG* comme les autres scripts de ce dossier.
set -euo pipefail
: "${PGHOST:?}" "${PGPORT:?}" "${PGUSER:?}" "${PGPASSWORD:=x}" "${PGDATABASE:?}"
export PGSSLMODE=disable PGOPTIONS="-c client_min_messages=warning" PGPASSWORD
cd "$(dirname "$0")/../.."
S1=supabase/proposed/20261128132000_p5_durcissement_grants.sql
S2=supabase/proposed/20261128132100_p5_limitation_debit_signalement.sql
P=(psql -X -q -At -v ON_ERROR_STOP=1)
ok() { echo "PASS: $1"; }
ko() { echo "FAIL: $1"; exit 1; }
q() { "${P[@]}" -c "$1"; }

"${P[@]}" <<'SQL'
do $r$ begin
  if not exists (select 1 from pg_roles where rolname='anon') then create role anon nologin; end if;
  if not exists (select 1 from pg_roles where rolname='authenticated') then create role authenticated nologin; end if;
  if not exists (select 1 from pg_roles where rolname='service_role') then create role service_role nologin; end if;
end $r$;
drop schema if exists public cascade; create schema public;
drop schema if exists private cascade; create schema private;
grant usage on schema public to anon, authenticated, service_role;
grant usage on schema private to authenticated;
-- Reproduit pg_default_acl de la prod (fonctions créées par le rôle courant : EXECUTE à anon, authenticated, service_role).
alter default privileges in schema public grant execute on functions to anon, authenticated, service_role;
create table public.communes (id uuid primary key default gen_random_uuid(), slug text, statut text);
create table public.signalements_citoyens (id uuid primary key default gen_random_uuid(), commune_id uuid, categorie text, description text, photo_url text, latitude double precision, longitude double precision);
insert into public.communes (id, slug, statut) values ('11111111-1111-4111-8111-111111111111', 'diofior', 'actif');
create function public.avant_p5() returns int language sql as $$ select 1 $$;
SQL
[ "$(q "select has_function_privilege('anon','public.avant_p5()','EXECUTE')")" = t ] && ok "base : une fonction créée avant P5 est exécutable par anon (comportement prod actuel)" || ko "base"

"${P[@]}" -f "$S1"; "${P[@]}" -f "$S1"; ok "S1 appliquée deux fois sans erreur (idempotente)"
"${P[@]}" -c "create function public.apres_p5() returns int language sql as \$\$ select 1 \$\$;"
[ "$(q "select has_function_privilege('anon','public.apres_p5()','EXECUTE')")" = f ] && ok "A : nouvelle fonction non exécutable par anon" || ko "A anon"
[ "$(q "select has_function_privilege('authenticated','public.apres_p5()','EXECUTE')")" = t ] && ok "A : nouvelle fonction toujours exécutable par authenticated" || ko "A authenticated"
"${P[@]}" -c "create function private.apres_p5_priv() returns int language sql as \$\$ select 1 \$\$;"
[ "$(q "select has_function_privilege('authenticated','private.apres_p5_priv()','EXECUTE')")" = t ] && ok "A : nouvelle fonction private toujours exécutable par authenticated (RLS)" || ko "A private authenticated"
[ "$(q "select has_function_privilege('anon','private.apres_p5_priv()','EXECUTE')")" = f ] && ok "A : nouvelle fonction private non exécutable par anon" || ko "A private anon"
[ "$(q "select has_function_privilege('anon','public.avant_p5()','EXECUTE')")" = t ] && ok "A : fonction existante inchangée" || ko "A existante"

# B : limiteur
q "select private.limiter('t:1',2,interval '1 hour')"; q "select private.limiter('t:1',2,interval '1 hour')"
if "${P[@]}" -c "select private.limiter('t:1',2,interval '1 hour')" 2>/tmp/p5err; then ko "B : 3e appel aurait dû échouer"; fi
grep -q "Trop de requêtes" /tmp/p5err && ok "B : 3e appel refusé (54000), 2 premiers acceptés" || ko "B message"
q "select private.limiter('t:2',2,interval '1 hour')" && ok "B : autre clé indépendante"
if "${P[@]}" -c "select private.limiter('t:3',0,interval '1 hour')" 2>/dev/null; then ko "B : paramètres invalides acceptés"; else ok "B : paramètres invalides refusés"; fi
for r in anon authenticated; do
  [ "$(q "select has_function_privilege('$r','private.limiter(text,integer,interval)','EXECUTE')")" = f ] || ko "B : $r exécute private.limiter"
  [ "$(q "select has_table_privilege('$r','private.limites_debit','SELECT')")" = f ] || ko "B : $r lit private.limites_debit"
done; ok "B : anon / authenticated sans accès direct au limiteur ni à la table"
[ "$(q "select private.cle_appelant()")" = inconnu ] && ok "B : clé 'inconnu' sans en-tête" || ko "cle_appelant"
[ "$(q "select set_config('request.headers','{\"cf-connecting-ip\":\"1.2.3.4\"}',false)=''; select private.cle_appelant()" | tail -1)" = 1.2.3.4 ] && ok "B : IP lue depuis cf-connecting-ip" || ko "cle_appelant ip"

# C : creer_signalement
"${P[@]}" -f "$S2"
"${P[@]}" -c "grant execute on function public.creer_signalement(text,text,text,text,double precision,double precision) to anon;"
call() { "${P[@]}" -c "set role anon; select set_config('request.headers','{\"cf-connecting-ip\":\"$1\"}',false); select public.creer_signalement('diofior','voirie','Nid de poule rue 5',null,14.1,-16.7);" >/dev/null; }
for i in $(seq 1 10); do call 9.9.9.9 || ko "C : appel $i refusé trop tôt"; done
if call 9.9.9.9 2>/tmp/p5err; then ko "C : 11e appel même IP accepté"; fi
grep -q "Trop de requêtes" /tmp/p5err && ok "C : 11e signalement refusé pour la même IP (10/h)" || ko "C message"
call 8.8.8.8 && ok "C : autre IP non pénalisée"
[ "$(q "select count(*) from public.signalements_citoyens")" = 11 ] && ok "C : 11 signalements insérés (10 + 1), le refusé n'a rien inséré" || ko "C compte"
if "${P[@]}" -c "set role anon; select public.creer_signalement('inconnue','voirie','Nid de poule',null,14.1,-16.7);" 2>/dev/null; then ko "C : commune inconnue acceptée"; else ok "C : validations d'origine conservées (commune inconnue refusée)"; fi

# Aucune opération destructrice dans les fichiers proposés
if grep -Pi '^\s*(drop|truncate)\s|delete\s+from\s+(?!private\.limites_debit)' "$S1" "$S2"; then ko "DROP/TRUNCATE/DELETE actif présent"; fi
ok "aucun DROP / TRUNCATE / DELETE actif hors purge dédiée du limiteur (private.limites_debit)"
echo "OK : P5 validée sur base jetable"
