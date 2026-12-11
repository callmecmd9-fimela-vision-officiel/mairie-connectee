#!/usr/bin/env bash
# Téléphone obligatoire : creer_demande (20261211160000) et creer_rdv (20261211170000) sur un PostgreSQL LOCAL OU JETABLE (jamais la production).
# Variables PG* comme les autres scripts de ce dossier. Les tables lues par les deux fonctions sont des maquettes de leurs seules colonnes ;
# les fonctions sont celles des migrations, rejouées deux fois (idempotence, droits inchangés).
set -euo pipefail
: "${PGHOST:?}" "${PGPORT:?}" "${PGUSER:?}" "${PGPASSWORD:?}" "${PGDATABASE:?}"
export PGSSLMODE=disable PGOPTIONS="-c client_min_messages=warning" PGTZ=UTC
cd "$(dirname "$0")/../.."
M1=${M1:-supabase/migrations/20261211160000_demande_telephone_obligatoire.sql}
M2=${M2:-supabase/migrations/20261211170000_rdv_telephone_obligatoire.sql}
P=(psql -X -q -At -v ON_ERROR_STOP=1)
U1=11111111-1111-4111-8111-111111111111
fail=0
ok() { if [ "$2" = "$3" ]; then echo "PASS: $1"; else echo "FAIL: $1 (obtenu « $2 », attendu « $3 »)"; fail=1; fi; }

"${P[@]}" >/dev/null <<'SQL'
do $roles$ begin
  if not exists (select 1 from pg_roles where rolname = 'anon') then create role anon nologin; end if;
  if not exists (select 1 from pg_roles where rolname = 'authenticated') then create role authenticated nologin; end if;
end $roles$;
drop schema if exists public cascade; create schema public;
drop schema if exists auth cascade; create schema auth;
drop schema if exists storage cascade; create schema storage;
grant usage on schema public, auth to authenticated, anon;
create function auth.uid() returns uuid language sql stable as $$ select nullif(nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub', '')::uuid $$;
grant execute on function auth.uid() to authenticated, anon;
create table public.communes (id uuid primary key default gen_random_uuid(), slug text not null unique, statut text not null default 'actif', compteur integer not null default 0);
create table public.demarches (id uuid primary key default gen_random_uuid(), commune_id uuid not null, type text not null, service text, statut text not null default 'actif');
create table storage.objects (bucket_id text, name text, owner_id text);
create table public.demandes (id uuid primary key default gen_random_uuid(), commune_id uuid not null, numero text not null unique, type text not null, nom text not null,
  message text not null, objet text, contact text, pieces text[] not null default '{}', service text, citoyen_id uuid, statut text not null default 'nouvelle');
create table public.rdv_planning (commune_id uuid, actif boolean);
create table public.rdv_demandes (id uuid primary key default gen_random_uuid(), commune_id uuid not null, citoyen_id uuid, numero text not null unique, service text not null,
  nom text not null, contact text, motif text not null, date_souhaitee date not null, heure_souhaitee time, statut text not null default 'demandee', date_confirmee date, heure_confirmee time);
create function public.rdv_slots(c uuid, d date) returns table(heure time) language sql stable as $$ select null::time where false $$;
insert into public.communes(slug) values ('fimela');
SQL

appliquer() {
  "${P[@]}" -f "$M1" >/dev/null
  "${P[@]}" -f "$M2" >/dev/null
  # droits de production (migration 20261118145351) ; create or replace ne doit pas les modifier
  "${P[@]}" >/dev/null <<'SQL'
revoke execute on function public.creer_demande(text,text,text,text,text,text,text[],uuid) from public, anon;
grant execute on function public.creer_demande(text,text,text,text,text,text,text[],uuid) to authenticated;
revoke execute on function public.creer_rdv(text,text,text,text,text,date,time) from public, anon;
grant execute on function public.creer_rdv(text,text,text,text,text,date,time) to authenticated;
SQL
}
appliquer
droits() { "${P[@]}" -c "select has_function_privilege('anon','public.creer_demande(text,text,text,text,text,text,text[],uuid)'::regprocedure,'execute')::text || has_function_privilege('authenticated','public.creer_demande(text,text,text,text,text,text,text[],uuid)'::regprocedure,'execute')::text || has_function_privilege('anon','public.creer_rdv(text,text,text,text,text,date,time)'::regprocedure,'execute')::text || has_function_privilege('authenticated','public.creer_rdv(text,text,text,text,text,date,time)'::regprocedure,'execute')::text"; }
# Rejouer les migrations ne doit pas toucher aux droits
"${P[@]}" -f "$M1" >/dev/null; "${P[@]}" -f "$M2" >/dev/null
ok "droits inchangés après rejeu : anon sans accès, authenticated avec (demande, rendez-vous)" "$(droits)" "falsetruefalsetrue"

# exécute un appel comme citoyen connecté ; affiche OK ou le message d'erreur
essai() {
  local out
  out=$("${P[@]}" 2>&1 <<SQL || true
set role authenticated; set request.jwt.claims = '{"sub":"$U1"}';
select $1;
SQL
)
  if printf '%s' "$out" | grep -q 'ERROR:'; then printf '%s' "$out" | grep -m1 'ERROR:' | sed -e 's/^.*ERROR:  *//'; else echo OK; fi
}
demande() { essai "public.creer_demande('fimela','Réclamations','Awa Diop','Lampadaire en panne',null,$1)"; }
rdv() { essai "public.creer_rdv('fimela','secretariat','Awa Diop',$1,'Légalisation de documents',current_date+3)"; }

for c in "null" "''" "'a@b.sn'" "'1234 5678'" "'1234567890123456'" "'texte libre'"; do
  ok "demande refusée sans téléphone valide ($c)" "$(demande "$c")" "Téléphone requis"
  ok "rendez-vous refusé sans téléphone valide ($c)" "$(rdv "$c")" "Téléphone requis"
done
ok "aucun numéro consommé par les refus (compteur de la commune)" "$("${P[@]}" -c "select compteur from public.communes where slug='fimela'")" "0"
ok "aucune ligne créée par les refus" "$("${P[@]}" -c "select (select count(*) from public.demandes)||'/'||(select count(*) from public.rdv_demandes)")" "0/0"

ok "demande acceptée avec 77 123 45 67" "$(demande "'77 123 45 67'")" "OK"
ok "demande acceptée avec +221 77 123 45 67" "$(demande "'+221 77 123 45 67'")" "OK"
ok "rendez-vous accepté avec 77 123 45 67" "$(rdv "'77 123 45 67'")" "OK"
ok "rendez-vous accepté avec +221 77 123 45 67" "$(rdv "'+221 77 123 45 67'")" "OK"
ok "le téléphone est enregistré dans demandes.contact (2 lignes)" "$("${P[@]}" -c "select count(*) from public.demandes where contact in ('77 123 45 67','+221 77 123 45 67')")" "2"
ok "le téléphone est enregistré dans rdv_demandes.contact (2 lignes)" "$("${P[@]}" -c "select count(*) from public.rdv_demandes where contact in ('77 123 45 67','+221 77 123 45 67')")" "2"
ok "compteur de la commune = 2 (seules les demandes acceptées consomment un numéro)" "$("${P[@]}" -c "select compteur from public.communes where slug='fimela'")" "2"

anon=$("${P[@]}" 2>&1 <<'SQL' | grep -m1 'ERROR:' | sed -e 's/^.*ERROR:  *//' || true
set role anon;
select public.creer_demande('fimela','Réclamations','X','Y',null,'77 123 45 67');
SQL
)
ok "anon ne peut toujours pas appeler creer_demande" "${anon%% *}" "permission"
[ "$fail" = 0 ] && echo "TOUS OK" || { echo "ÉCHECS"; exit 1; }
