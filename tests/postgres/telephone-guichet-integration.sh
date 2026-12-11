#!/usr/bin/env bash
# Téléphone obligatoire au guichet : déclencheur trg_demandes_telephone_obligatoire (20261211180000) sur un PostgreSQL LOCAL OU JETABLE
# (jamais la production). Variables PG* comme les autres scripts de ce dossier. La table demandes est une maquette de ses seules colonnes
# utiles, avec une RLS « personnel de la commune A » et un déclencheur BEFORE INSERT témoin (num_suivi) pour prouver que le circuit est intact.
set -euo pipefail
: "${PGHOST:?}" "${PGPORT:?}" "${PGUSER:?}" "${PGPASSWORD:?}" "${PGDATABASE:?}"
export PGSSLMODE=disable PGOPTIONS="-c client_min_messages=warning" PGTZ=UTC
cd "$(dirname "$0")/../.."
M=${M:-supabase/migrations/20261211180000_demande_telephone_guichet.sql}
P=(psql -X -q -At -v ON_ERROR_STOP=1)
A=aaaaaaaa-0000-4000-8000-00000000000a
B=bbbbbbbb-0000-4000-8000-00000000000b
fail=0
ok() { if [ "$2" = "$3" ]; then echo "PASS: $1"; else echo "FAIL: $1 (obtenu « $2 », attendu « $3 »)"; fail=1; fi; }

"${P[@]}" >/dev/null <<SQL
do \$r\$ begin
  if not exists (select 1 from pg_roles where rolname = 'anon') then create role anon nologin; end if;
  if not exists (select 1 from pg_roles where rolname = 'authenticated') then create role authenticated nologin; end if;
  if not exists (select 1 from pg_roles where rolname = 'service_role') then create role service_role nologin bypassrls; end if;
end \$r\$;
alter role service_role bypassrls;
drop schema if exists public cascade; create schema public;
grant usage on schema public to authenticated, anon, service_role;
create table public.demandes (id uuid primary key default gen_random_uuid(), commune_id uuid not null, numero text, num_suivi text,
  type text, nom text, message text, objet text, contact text, telephone text, statut text not null default 'nouvelle');
create function public.demandes_set_num_suivi() returns trigger language plpgsql as \$f\$
begin new.num_suivi := 'S-' || left(new.id::text, 8); return new; end \$f\$;
create trigger trg_demandes_num_suivi before insert on public.demandes for each row execute function public.demandes_set_num_suivi();
alter table public.demandes enable row level security;
create policy personnel_a on public.demandes for all to authenticated using (commune_id = '$A') with check (commune_id = '$A');
grant select, insert, update on public.demandes to authenticated, service_role;
-- RPC témoin : SECURITY DEFINER comme creer_demande / assistant_demande_creer (valide elle-même ; ici volontairement sans numéro)
create function public.rpc_temoin(p_tel text) returns text language plpgsql security definer set search_path to '' as \$f\$
declare n text; begin insert into public.demandes(commune_id, numero, telephone) values ('$A', 'RPC-1', p_tel) returning num_suivi into n; return n; end \$f\$;
grant execute on function public.rpc_temoin(text) to authenticated;
SQL

"${P[@]}" -f "$M" >/dev/null
"${P[@]}" -f "$M" >/dev/null # rejeu : idempotence

# exécute une instruction sous un rôle ; affiche OK, le SQLSTATE ou le message
essai() {
  local out
  out=$("${P[@]}" 2>&1 <<SQL || true
\\set VERBOSITY sqlstate
set role $1;
$2;
select 'OK';
SQL
)
  echo "$out" | tail -n 1 | sed 's/^ERROR: *//'
}
msg() { "${P[@]}" 2>&1 <<SQL | grep -m1 -E '^(ERROR|OK)' | sed 's/^ERROR: *//' || true
set role $1;
$2;
select 'OK';
SQL
}

ok "un seul déclencheur, AFTER INSERT, activé" "$("${P[@]}" -c "select count(*)||tgenabled||(pg_get_triggerdef(oid) like '%AFTER INSERT ON public.demandes FOR EACH ROW%')::text from pg_trigger where tgrelid='public.demandes'::regclass and tgname='trg_demandes_telephone_obligatoire' group by tgenabled, oid")" "1Otrue"
ok "fonction non exécutable par l'API" "$("${P[@]}" -c "select has_function_privilege('authenticated','public.demandes_garde_telephone()','execute')::text||has_function_privilege('anon','public.demandes_garde_telephone()','execute')::text")" "falsefalse"

ok "guichet : téléphone valide (contact + telephone) accepté" "$(essai authenticated "insert into public.demandes(commune_id,numero,contact,telephone) values ('$A','G-1','77 123 45 67','77 123 45 67')")" "OK"
ok "guichet : format international accepté" "$(essai authenticated "insert into public.demandes(commune_id,numero,contact) values ('$A','G-2','+221 77 123 45 67')")" "OK"
ok "guichet : telephone seul valide accepté" "$(essai authenticated "insert into public.demandes(commune_id,numero,telephone) values ('$A','G-3','771234567')")" "OK"
ok "guichet : sans téléphone refusé" "$(msg authenticated "insert into public.demandes(commune_id,numero) values ('$A','G-4')")" "Téléphone requis"
ok "guichet : téléphone vide refusé (23514)" "$(essai authenticated "insert into public.demandes(commune_id,numero,contact,telephone) values ('$A','G-5','','')")" "23514"
ok "guichet : 8 chiffres refusé" "$(essai authenticated "insert into public.demandes(commune_id,numero,contact) values ('$A','G-6','77 123 45 6')")" "23514"
ok "guichet : 16 chiffres refusé" "$(essai authenticated "insert into public.demandes(commune_id,numero,contact) values ('$A','G-7','1234567890123456')")" "23514"
ok "guichet : texte libre refusé" "$(essai authenticated "insert into public.demandes(commune_id,numero,contact) values ('$A','G-8','appeler 771234567')")" "23514"
ok "guichet : insertion multiple avec une ligne fautive entièrement annulée" "$(essai authenticated "insert into public.demandes(commune_id,numero,contact) values ('$A','G-9','771234567'),('$A','G-10',null)")" "23514"
ok "aucune ligne fautive enregistrée" "$("${P[@]}" -c "select count(*) from public.demandes where numero in ('G-4','G-5','G-6','G-7','G-8','G-9','G-10')")" "0"
ok "isolation : écriture hors commune toujours refusée en 42501 (RLS avant le déclencheur)" "$(essai authenticated "insert into public.demandes(commune_id,numero) values ('$B','X-1')")" "42501"
ok "anon : insertion directe toujours refusée (droits)" "$(essai anon "insert into public.demandes(commune_id,numero) values ('$A','N-1')")" "42501"
ok "RPC SECURITY DEFINER non concernée (valide elle-même)" "$(essai authenticated "select public.rpc_temoin(null)")" "OK"
ok "service_role non concerné" "$(essai service_role "insert into public.demandes(commune_id,numero) values ('$B','SR-1')")" "OK"
ok "propriétaire / scripts non concernés" "$("${P[@]}" -c "insert into public.demandes(commune_id,numero) values ('$A','PG-1') returning 'OK'")" "OK"
ok "circuit intact : num_suivi toujours posé par le déclencheur BEFORE" "$("${P[@]}" -c "select count(*) from public.demandes where num_suivi is null or num_suivi not like 'S-%'")" "0"
ok "mise à jour d'une demande sans téléphone (statut, encaissement) non concernée" "$(essai authenticated "update public.demandes set statut='a_payer' where numero='PG-1'")" "OK"
ok "mise à jour effective" "$("${P[@]}" -c "select statut from public.demandes where numero='PG-1'")" "a_payer"

if [ "$fail" -ne 0 ]; then echo "ÉCHEC"; exit 1; fi
echo "Tous les contrôles sont passés."
