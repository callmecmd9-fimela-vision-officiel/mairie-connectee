#!/usr/bin/env bash
# Renvoi e-senegal.sn : validation du lien par la base (https, domaine e-senegal.sn uniquement) et exposition publique conditionnée à l'activation.
set -euo pipefail
: "${PGHOST:?}" "${PGPORT:?}" "${PGUSER:?}" "${PGPASSWORD:?}" "${PGDATABASE:?}"
export PGSSLMODE=disable
psql=(psql -X -v ON_ERROR_STOP=1 -Atq)
"${psql[@]}" <<'SQL'
do $r$ begin
  if not exists (select 1 from pg_roles where rolname='anon') then create role anon nologin; end if;
  if not exists (select 1 from pg_roles where rolname='authenticated') then create role authenticated nologin; end if;
end $r$;
drop schema if exists public cascade; drop schema if exists private cascade; drop schema if exists auth cascade;
create schema public;
grant usage on schema public to public;
create table public.communes (id uuid primary key, slug text, statut text);
create table public.demarches (id uuid primary key default gen_random_uuid(), commune_id uuid not null references public.communes(id), type text, titre text, description text, pieces text, conditions text, delai text, autorite text, famille text, service text, frais text, retrait text, modele text, statut text not null default 'actif', actif boolean default true);
insert into public.communes values ('c0000000-0000-4000-8000-00000000000a', 'fimela', 'actif');
SQL
"${psql[@]}" -f supabase/migrations/20261128123700_demarches_renvoi_esenegal.sql
"${psql[@]}" -f supabase/migrations/20261128123700_demarches_renvoi_esenegal.sql 2>/dev/null # idempotence
C='c0000000-0000-4000-8000-00000000000a'
ins() { "${psql[@]}" -c "insert into public.demarches(commune_id,titre,relevee_etat,lien_externe) values ('$C','t',$1,$2)" 2>/dev/null; }
ins false null
ins true "'https://e-senegal.sn/casier'"
ins true "'https://www.e-senegal.sn/'"
ins false "'https://demarches.e-senegal.sn/x?a=1#b'"
for bad in "'http://e-senegal.sn/'" "'https://e-senegal.sn.evil.com/'" "'https://evil.com/e-senegal.sn'" "'https://evil.com/?u=https://e-senegal.sn/'" "'https://e-senegal.sn@evil.com/'" "'https://e-senegal.sn:8443/'" "'javascript:alert(1)'" "'https://e-senegal.sn/ x'" "'https://xe-senegal.sn/'" "'//e-senegal.sn/'"; do
  if ins false "$bad"; then echo "FAIL: lien accepté à tort : $bad"; exit 1; fi
done
if ins true null; then echo "FAIL: renvoi activé sans lien"; exit 1; fi
[[ "$("${psql[@]}" -c "select count(*) from public.demarches where relevee_etat is false and lien_externe is null")" -eq 1 ]]
# Exposition publique : lien masqué quand le renvoi est désactivé.
"${psql[@]}" -c "update public.demarches set lien_externe='https://e-senegal.sn/z' where lien_externe is null" >/dev/null
[[ "$("${psql[@]}" -c "set role anon" -c "select count(*) from public.demarches_commune('fimela') where relevee_etat is false and lien_externe is not null" | tail -1)" -eq 0 ]] || { echo "FAIL: lien exposé alors que le renvoi est désactivé"; exit 1; }
[[ "$("${psql[@]}" -c "set role anon" -c "select count(*) from public.demarches_commune('fimela') where relevee_etat and lien_externe like 'https://%e-senegal.sn%'" | tail -1)" -eq 2 ]] || { echo "FAIL: lien non exposé"; exit 1; }
echo "PASS: renvoi e-senegal.sn : lien validé par la base, exposé seulement si activé."
