#!/usr/bin/env bash
# Registre des arrêtés : numéros sans trou ni doublon sous concurrence (vraies connexions PostgreSQL parallèles).
set -euo pipefail

: "${PGHOST:?}" "${PGPORT:?}" "${PGUSER:?}" "${PGPASSWORD:?}" "${PGDATABASE:?}"
export PGSSLMODE=disable
psql=(psql -X -v ON_ERROR_STOP=1 -Atq)

# Socle minimal imitant Supabase : rôles, auth.uid()/jwt(), private.my_commune()/can()/hors_maintenance(), communes, profiles, publications.
"${psql[@]}" <<'SQL'
do $r$ begin
  if not exists (select 1 from pg_roles where rolname='anon') then create role anon nologin; end if;
  if not exists (select 1 from pg_roles where rolname='authenticated') then create role authenticated nologin; end if;
end $r$;
drop schema if exists public cascade; drop schema if exists private cascade; drop schema if exists auth cascade;
create schema public;
grant usage on schema public to public;
create schema if not exists auth;
create schema if not exists private;
grant usage on schema auth, private to anon, authenticated;
create or replace function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
create or replace function auth.jwt() returns jsonb language sql stable as $$ select '{}'::jsonb $$;
create table public.communes (id uuid primary key, nom text not null);
create table public.profiles (id uuid primary key, commune_id uuid references public.communes(id), role text not null, actif boolean default true);
create table public.publications (
  id uuid primary key default gen_random_uuid(),
  commune_id uuid not null references public.communes(id),
  reseau text not null constraint publications_reseau_check check (reseau = any (array['Facebook','Instagram','TikTok','YouTube'])),
  jour date not null, texte text not null check (char_length(texte) between 1 and 2200),
  statut text not null default 'brouillon', created_by uuid, categorie text not null default 'actualite'
);
create function private.my_commune() returns uuid language sql stable security definer as $$ select commune_id from public.profiles where id = auth.uid() $$;
create function private.can(roles text[]) returns boolean language sql stable security definer as $$
  select coalesce((select coalesce(actif, true) and role = any(roles) from public.profiles where id = auth.uid()), false) $$;
create function private.hors_maintenance() returns boolean language sql stable as $$ select true $$;
create function public.is_super_admin() returns boolean language sql stable as $$ select false $$;
grant usage on schema public to anon, authenticated;
grant execute on all functions in schema private to authenticated;
grant execute on function public.is_super_admin() to authenticated;
grant select on public.communes, public.profiles to authenticated;

insert into public.communes values ('c0000000-0000-4000-8000-00000000000a', 'Commune A'), ('c0000000-0000-4000-8000-00000000000b', 'Commune B');
insert into public.profiles values
  ('a0000000-0000-4000-8000-00000000000a', 'c0000000-0000-4000-8000-00000000000a', 'maire'),
  ('a0000000-0000-4000-8000-0000000000a1', 'c0000000-0000-4000-8000-00000000000a', 'secretariat'),
  ('a0000000-0000-4000-8000-00000000000b', 'c0000000-0000-4000-8000-00000000000b', 'maire');
SQL

"${psql[@]}" -f supabase/migrations/20261128124000_registre_arretes.sql
"${psql[@]}" -f supabase/migrations/20261128124000_registre_arretes.sql # idempotence

A='c0000000-0000-4000-8000-00000000000a'; B='c0000000-0000-4000-8000-00000000000b'
MA='a0000000-0000-4000-8000-00000000000a'; MB='a0000000-0000-4000-8000-00000000000b'; SEC='a0000000-0000-4000-8000-0000000000a1'
NA=40; NB=15
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
as() { local uid="$1"; shift; "${psql[@]}" -c "select set_config('request.jwt.claim.sub','$uid',false)" -c "$@" | tail -n +2; }

# Brouillons (rôle authenticated : RLS et GRANT réels) : sans numéro, ni statut, ni signature.
"${psql[@]}" <<SQL
set role authenticated;
select set_config('request.jwt.claim.sub','$SEC',false);
insert into public.arretes(commune_id, objet, texte) select '$A', 'Objet A ' || g, 'Texte ' || g from generate_series(1, $NA) g;
select set_config('request.jwt.claim.sub','$MB',false);
insert into public.arretes(commune_id, objet, texte) select '$B', 'Objet B ' || g, 'Texte ' || g from generate_series(1, $NB) g;
SQL
[[ "$("${psql[@]}" -c "select count(*) from public.arretes where numero is null and statut='brouillon'")" -eq $((NA + NB)) ]] || { echo "FAIL: brouillons"; exit 1; }

# Garde-fous : le secrétariat ne signe pas ; un client ne peut pas écrire statut/numero ; communes étanches.
one="$("${psql[@]}" -c "select id from public.arretes where commune_id='$A' limit 1")"
if as "$SEC" "select public.arrete_signer('$one')" >/dev/null 2>"$tmp/e1"; then echo "FAIL: secretariat a signé"; exit 1; fi; grep -q 'seul le Maire' "$tmp/e1"
if as "$MB" "select public.arrete_signer('$one')" >/dev/null 2>"$tmp/e2"; then echo "FAIL: maire d'une autre commune a signé"; exit 1; fi; grep -q 'seul le Maire' "$tmp/e2"
if "${psql[@]}" -c "set role authenticated" -c "select set_config('request.jwt.claim.sub','$MA',false)" -c "update public.arretes set numero=999, statut='signe' where id='$one'" 2>"$tmp/e3"; then echo "FAIL: écriture directe du statut"; exit 1; fi
grep -qi 'permission denied' "$tmp/e3"
[[ "$("${psql[@]}" -c "set role authenticated" -c "select set_config('request.jwt.claim.sub','$MB',false)" -c "select count(*) from public.arretes where commune_id='$A'" | tail -1)" -eq 0 ]] || { echo "FAIL: fuite inter-communes"; exit 1; }

# Concurrence : toutes les signatures de A et B en parallèle + signatures annulées (rollback) + signatures doubles du même brouillon.
ids_a=($("${psql[@]}" -c "select id from public.arretes where commune_id='$A' order by id"))
ids_b=($("${psql[@]}" -c "select id from public.arretes where commune_id='$B' order by id"))
for id in "${ids_a[@]}"; do
  ( "${psql[@]}" -c "select set_config('request.jwt.claim.sub','$MA',false)" -c "select (public.arrete_signer('$id')).numero" | tail -1 >"$tmp/a_$id" ) &
done
for id in "${ids_b[@]}"; do
  ( "${psql[@]}" -c "select set_config('request.jwt.claim.sub','$MB',false)" -c "select (public.arrete_signer('$id')).numero" | tail -1 >"$tmp/b_$id" ) &
done
# Annulations : numéro pris puis transaction annulée -> ne doit laisser aucun trou (ces brouillons restent à signer ensuite).
"${psql[@]}" -c "insert into public.arretes(commune_id, objet, texte) select '$A', 'A annuler ' || g, 'x' from generate_series(1, 6) g"
for id in $("${psql[@]}" -c "select id from public.arretes where objet like 'A annuler %'"); do
  ( "${psql[@]}" -c "begin" -c "select set_config('request.jwt.claim.sub','$MA',false)" -c "select public.arrete_signer('$id')" -c "select pg_sleep(0.05)" -c "rollback" >/dev/null ) &
done
# Cinq signatures simultanées du même brouillon : un seul numéro.
dbl="$("${psql[@]}" -c "insert into public.arretes(commune_id, objet, texte) values ('$B','Double signature','x') returning id")"
for i in 1 2 3 4 5; do
  ( "${psql[@]}" -c "select set_config('request.jwt.claim.sub','$MB',false)" -c "select (public.arrete_signer('$dbl')).numero" | tail -1 >"$tmp/d_$i" ) &
done
wait

# Les brouillons annulés sont signés après coup : la suite doit rester continue.
for id in $("${psql[@]}" -c "select id from public.arretes where objet like 'A annuler %' and statut='brouillon' order by id"); do
  as "$MA" "select (public.arrete_signer('$id')).numero" >/dev/null
done

check() { # commune, attendu
  local got; got="$("${psql[@]}" -c "select coalesce(string_agg(numero::text, ',' order by numero), '') from public.arretes where commune_id='$1' and statut='signe'")"
  local want; want="$(seq -s, 1 "$2")"
  [[ "$got" == "$want" ]] || { echo "FAIL: numéros commune $1 = [$got] attendu [$want]"; exit 1; }
}
check "$A" $((NA + 6))
check "$B" $((NB + 1))
[[ "$(cat "$tmp"/d_* | sort -u | wc -l)" -eq 1 ]] || { echo "FAIL: signature double = numéros différents"; exit 1; }
[[ "$("${psql[@]}" -c "select count(*) from (select commune_id, annee, numero from public.arretes where numero is not null group by 1,2,3 having count(*)>1) x")" -eq 0 ]] || { echo "FAIL: doublon"; exit 1; }

# Un arrêté signé est figé et indélébile ; la publication crée la ligne Publications ; la vérification publique est anonyme et minimale.
if "${psql[@]}" -c "update public.arretes set objet='Altéré' where id='$one'" 2>"$tmp/e4"; then echo "FAIL: arrêté signé modifiable"; exit 1; fi; grep -q 'plus modifiable' "$tmp/e4"
if "${psql[@]}" -c "delete from public.arretes where id='$one'" 2>"$tmp/e5"; then echo "FAIL: arrêté signé supprimable"; exit 1; fi; grep -q 'ne peut pas être supprimé' "$tmp/e5"
[[ "$(as "$SEC" "select (public.arrete_publier('$one')).statut")" == "publie" ]]
[[ "$(as "$SEC" "select (public.arrete_publier('$one')).statut")" == "publie" ]]
[[ "$("${psql[@]}" -c "select count(*) from public.publications where reseau='Mairie' and statut='publie'")" -eq 1 ]] || { echo "FAIL: publication"; exit 1; }
brouillon="$("${psql[@]}" -c "insert into public.arretes(commune_id, objet, texte) values ('$A','Pas encore signé','x') returning id")"
if as "$SEC" "select public.arrete_publier('$brouillon')" >/dev/null 2>"$tmp/e6"; then echo "FAIL: publication d'un brouillon"; exit 1; fi; grep -q 'doit être signé' "$tmp/e6"
ref="AR-$(echo "$one" | tr -d '-' | tr a-f A-F)"
[[ "$("${psql[@]}" -c "set role anon" -c "select count(*) from public.verifier_arrete('$ref')" | tail -1)" -eq 1 ]] || { echo "FAIL: vérification"; exit 1; }
ref_b="AR-$(echo "$brouillon" | tr -d '-' | tr a-f A-F)"
[[ "$("${psql[@]}" -c "set role anon" -c "select count(*) from public.verifier_arrete('$ref_b')" | tail -1)" -eq 0 ]] || { echo "FAIL: brouillon vérifiable"; exit 1; }
[[ "$("${psql[@]}" -c "set role anon" -c "select count(*) from public.verifier_arrete('n''importe quoi')" | tail -1)" -eq 0 ]] || { echo "FAIL: référence invalide"; exit 1; }

echo "PASS: $((NA + 6)) + $((NB + 1)) signatures concurrentes : numéros 1..N par commune, sans trou ni doublon."
