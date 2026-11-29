#!/usr/bin/env bash
# P7 : teste supabase/proposed/20261128140000_p7_declencheurs_sms_push.sql sur un PostgreSQL LOCAL OU JETABLE (jamais la production).
# pg_cron, pg_net et le Vault sont simulés (stubs) : le test vérifie la logique SQL (garde-fous, forme de l'appel, idempotence), pas le réseau.
set -euo pipefail
: "${PGHOST:?}" "${PGPORT:?}" "${PGUSER:?}" "${PGDATABASE:?}"
export PGSSLMODE=disable PGOPTIONS="-c client_min_messages=warning"
cd "$(dirname "$0")/../.."
SQL=supabase/proposed/20261128140000_p7_declencheurs_sms_push.sql
P=(psql -X -q -At -v ON_ERROR_STOP=1); q() { "${P[@]}" -c "$1"; }
ok() { echo "PASS: $1"; }; ko() { echo "FAIL: $1"; exit 1; }

"${P[@]}" <<'SQL'
do $r$ begin
  if not exists (select 1 from pg_roles where rolname='authenticated') then create role authenticated nologin; end if;
  if not exists (select 1 from pg_roles where rolname='anon') then create role anon nologin; end if;
end $r$;
drop schema if exists public cascade; create schema public;
drop schema if exists private cascade; create schema private;
drop schema if exists net cascade; create schema net;
drop schema if exists vault cascade; create schema vault;
drop schema if exists cron cascade; create schema cron;
create table public.sms_outbox (id uuid primary key default gen_random_uuid(), statut text not null default 'en_attente', next_try_at timestamptz not null default now());
create table public.citoyen_notifications (id uuid primary key default gen_random_uuid(), user_id uuid, titre text, corps text);
create table vault.decrypted_secrets (name text, decrypted_secret text);
create table net.appels (url text, headers jsonb, body jsonb);
create function net.http_post(url text, headers jsonb default '{}', body jsonb default '{}') returns bigint language plpgsql as $f$
begin
  if current_setting('p7.net_ko', true) = '1' then raise exception 'réseau KO'; end if;
  insert into net.appels values (url, headers, body); return 1; end $f$;
create table cron.jobs (jobname text primary key, schedule text, command text);
create function cron.schedule(p_name text, p_sched text, p_cmd text) returns bigint language sql as
 $f$ insert into cron.jobs values (p_name, p_sched, p_cmd) on conflict (jobname) do update set schedule=excluded.schedule, command=excluded.command returning 1::bigint $f$;
SQL
"${P[@]}" -f "$SQL"; "${P[@]}" -f "$SQL"; ok "S appliquée deux fois sans erreur (idempotente)"
[ "$(q "select count(*) from cron.jobs where jobname='sms-dispatch'")" = 1 ] && ok "un seul cron sms-dispatch (* * * * *)" || ko "cron en double"
[ "$(q "select count(*) from pg_trigger where tgname='trg_push_notifier'")" = 1 ] && ok "un seul trigger push" || ko "trigger en double"

# Push
q "insert into public.citoyen_notifications(user_id,titre,corps) values (gen_random_uuid(),'T','C')"
[ "$(q "select count(*) from net.appels")" = 0 ] && ok "push : sans secret Vault, aucun appel (inerte)" || ko "appel sans secret"
q "insert into vault.decrypted_secrets values ('push_webhook_secret','s3cret')"
q "insert into public.citoyen_notifications(user_id,titre,corps) values ('11111111-1111-4111-8111-111111111111','Titre','Corps')"
[ "$(q "select count(*) from net.appels where url like '%/functions/v1/push-send' and headers->>'x-push-secret'='s3cret'")" = 1 ] && ok "push : appel de push-send avec x-push-secret" || ko "appel push"
[ "$(q "select body->>'type'||'/'||(body->>'table')||'/'||(body->'record'->>'user_id') from net.appels order by 1 limit 1")" = "INSERT/citoyen_notifications/11111111-1111-4111-8111-111111111111" ] && ok "push : charge utile {type:INSERT, table, record} attendue par push-send" || ko "charge utile"
"${P[@]}" -c "set p7.net_ko='1'; insert into public.citoyen_notifications(user_id,titre,corps) values (gen_random_uuid(),'X','Y')" && ok "push : une panne réseau n'empêche pas l'insertion" || ko "insertion bloquée"
[ "$(q "select count(*) from public.citoyen_notifications")" = 3 ] && ok "push : 3 notifications insérées" || ko "compte notifications"
for r in anon authenticated; do [ "$(q "select has_function_privilege('$r','private.push_notifier()','EXECUTE')")" = f ] || ko "$r exécute push_notifier"; done; ok "push : fonction non exécutable par anon / authenticated"

# SMS : on exécute la commande planifiée telle que stockée
CMD=$(q "select command from cron.jobs where jobname='sms-dispatch'")
q "truncate net.appels"; q "delete from vault.decrypted_secrets"
"${P[@]}" -c "$CMD"; [ "$(q "select count(*) from net.appels")" = 0 ] && ok "sms : aucun appel sans secret ni SMS en attente" || ko "sms appel vide"
q "insert into public.sms_outbox default values"
"${P[@]}" -c "$CMD"; [ "$(q "select count(*) from net.appels")" = 0 ] && ok "sms : SMS en attente mais sans secret → aucun appel" || ko "sms sans secret"
q "insert into vault.decrypted_secrets values ('sms_dispatch_secret','abc')"
"${P[@]}" -c "$CMD"; [ "$(q "select count(*) from net.appels where url like '%/functions/v1/sms-dispatch' and headers->>'x-sms-secret'='abc'")" = 1 ] && ok "sms : SMS en attente + secret → appel avec x-sms-secret" || ko "sms appel"
q "update public.sms_outbox set statut='envoye'; truncate net.appels"
"${P[@]}" -c "$CMD"; [ "$(q "select count(*) from net.appels")" = 0 ] && ok "sms : file vide → aucun appel" || ko "sms file vide"
q "update public.sms_outbox set statut='en_attente', next_try_at=now()+interval '1 hour'"
"${P[@]}" -c "$CMD"; [ "$(q "select count(*) from net.appels")" = 0 ] && ok "sms : nouvelle tentative non échue → aucun appel" || ko "sms next_try"
if grep -Pi '^\s*(drop|truncate)\s|delete\s+from' "$SQL"; then ko "opération destructrice dans le SQL"; fi; ok "aucun DROP / TRUNCATE / DELETE dans le SQL proposé"
echo "OK : P7 déclencheurs validés sur base jetable"
