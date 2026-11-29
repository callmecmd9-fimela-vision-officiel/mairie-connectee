#!/usr/bin/env bash
# Régie de recettes (P4) : gardes SQL de supabase/proposed/20261128131000_p4_regie_recettes.sql sur un PostgreSQL LOCAL OU JETABLE (jamais la production).
# Variables PG* comme les autres scripts de ce dossier. encaisser_demande réelle (4 arguments) extraite de la migration 20261128121900.
set -euo pipefail
: "${PGHOST:?}" "${PGPORT:?}" "${PGUSER:?}" "${PGPASSWORD:?}" "${PGDATABASE:?}"
export PGSSLMODE=disable PGOPTIONS="-c client_min_messages=warning"
cd "$(dirname "$0")/../.."
MIG=${MIG:-supabase/proposed/20261128131000_p4_regie_recettes.sql}
ENC=supabase/migrations/20261128121900_p1_rpc_encaisser_demande.sql
sub() { sed -e 's/@C1@/11111111-1111-4111-8111-111111111111/g; s/@C2@/22222222-2222-4222-8222-222222222222/g' \
  -e 's/@CP@/a0000000-0000-4000-8000-000000000001/g; s/@M1@/a0000000-0000-4000-8000-000000000003/g; s/@F1@/a0000000-0000-4000-8000-000000000004/g' \
  -e 's/@F2@/a0000000-0000-4000-8000-000000000005/g; s/@MC2@/a0000000-0000-4000-8000-000000000006/g; s/@AG@/a0000000-0000-4000-8000-000000000007/g' \
  -e 's/@D\([1-5]\)@/d000000\1-0000-4000-8000-000000000001/g'; }
P=(psql -X -q -At -v ON_ERROR_STOP=1)

sub <<'SQL' | "${P[@]}"
do $roles$ begin
  if not exists (select 1 from pg_roles where rolname = 'anon') then create role anon nologin; end if;
  if not exists (select 1 from pg_roles where rolname = 'authenticated') then create role authenticated nologin; end if;
end $roles$;
drop schema if exists public cascade; create schema public;
drop schema if exists private cascade; create schema private;
drop schema if exists auth cascade; create schema auth;
drop schema if exists tst cascade;
grant usage on schema public, private, auth to authenticated, anon;
create function auth.jwt() returns jsonb language sql stable as $$ select coalesce(nullif(current_setting('request.jwt.claims', true), ''), '{}')::jsonb $$;
create function auth.uid() returns uuid language sql stable as $$ select nullif(auth.jwt() ->> 'sub', '')::uuid $$;
create function private.my_commune() returns uuid language sql stable set search_path = '' as $$ select nullif(current_setting('test.commune', true), '')::uuid $$;
create function private.my_role() returns text language sql stable set search_path = '' as $$ select nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'app_role' $$;
create function private.hors_maintenance() returns boolean language sql stable set search_path = '' as $$ select true $$;
create function private.audit() returns trigger language plpgsql as $$ begin return null; end $$;
grant execute on all functions in schema private, auth to authenticated, anon;

create table public.communes (id uuid primary key);
create table public.profiles (id uuid primary key, role text not null, commune_id uuid, nom text, actif boolean default true);
create table public.compteurs (commune_id uuid not null references public.communes(id) on delete cascade, cle text not null, annee integer not null, n integer not null default 0, primary key (commune_id, cle, annee));
create table public.parametres_systeme (commune_id text not null, cle text not null, valeur jsonb, updated_at timestamptz default now(), updated_by uuid, primary key (commune_id, cle));
create table public.demandes (id uuid primary key default gen_random_uuid(), commune_id uuid not null, statut text default 'a_payer', montant numeric, montant_du numeric, objet text, type text,
  citoyen_id uuid, nom text, statut_paiement text default 'non_paye', mode_paiement text);
create sequence public.quittances_num_seq;
create table public.paiements_taxes (id uuid primary key default gen_random_uuid(), commune_id uuid not null, citoyen_id uuid, type_taxe text, montant numeric not null, statut text not null default 'en_attente',
  demande_id uuid, nom text, source text not null default 'taxe', date_paiement timestamptz, created_at timestamptz not null default now(), num_quittance text, agent_id uuid, ref_recu text,
  reference_paiement text not null default ('QT-' || upper(replace(gen_random_uuid()::text, '-', ''))));
create function public.t_numq() returns trigger language plpgsql as $$ begin if new.num_quittance is null and new.statut = 'paye' then new.num_quittance := 'QUIT-' || to_char(now(), 'YYYY') || '-' || lpad(nextval('public.quittances_num_seq')::text, 6, '0'); end if; return new; end $$;
create trigger t_numq before insert on public.paiements_taxes for each row execute function public.t_numq();
create table public.quittances (id uuid primary key default gen_random_uuid(), commune_id uuid not null, demande_id uuid, paiement_id uuid not null, num_quittance text not null, montant numeric not null,
  source text not null, ref_recu text not null, emise_par uuid, created_at timestamptz not null default now());
SQL
awk '/^create or replace function public.encaisser_demande/{p=1} p{print} p&&/^end \$\$;/{exit}' "$ENC" | psql -X -q -v ON_ERROR_STOP=1
psql -X -q -v ON_ERROR_STOP=1 -c "grant execute on function public.encaisser_demande(uuid, numeric, text, text) to authenticated;"
psql -X -q -v ON_ERROR_STOP=1 -c "grant select, insert, update on public.demandes, public.paiements_taxes, public.quittances to authenticated;"

# Migration appliquée DEUX fois (idempotence)
psql -X -q -v ON_ERROR_STOP=1 -f "$MIG"
psql -X -q -v ON_ERROR_STOP=1 -f "$MIG"

sub <<'SQL' | "${P[@]}"
create schema tst; grant usage on schema tst to authenticated;
create function tst.as_(p_role text, p_uid uuid, p_commune uuid) returns void language plpgsql as $$
begin reset role; perform set_config('request.jwt.claims', jsonb_build_object('app_role', p_role, 'sub', p_uid)::text, false); perform set_config('test.commune', p_commune::text, false); execute 'set role authenticated'; end $$;
create function tst.su() returns void language plpgsql as $$ begin reset role; end $$;
create function tst.expect_err(p_sql text, p_state text, p_msg text) returns void language plpgsql as $$
declare v_state text; v_ok boolean := false;
begin begin execute p_sql; exception when others then v_state := sqlstate; v_ok := true; end;
  if not v_ok then raise exception 'ECHEC (aucune erreur) : %', p_msg; end if;
  if v_state <> p_state then raise exception 'ECHEC (SQLSTATE % au lieu de %) : %', v_state, p_state, p_msg; end if; end $$;
create function tst.eq(p_sql text, p_exp text, p_msg text) returns void language plpgsql as $$
declare v text; begin execute p_sql into v; if v is distinct from p_exp then raise exception 'ECHEC (« % » au lieu de « % ») : %', v, p_exp, p_msg; end if; end $$;
grant execute on all functions in schema tst to authenticated;

insert into public.communes values ('@C1@'), ('@C2@');
insert into public.profiles(id, role, commune_id, nom) values ('@CP@','comptable','@C1@','Compta'), ('@M1@','maire','@C1@','Maire'), ('@F1@','finances','@C1@','Awa Régisseur'),
  ('@F2@','finances','@C1@','Moussa Finances'), ('@MC2@','maire','@C2@','Maire 2'), ('@AG@','agent','@C1@','Agent');
insert into public.demandes(id, commune_id, montant, montant_du, objet, type, nom) values
  ('@D1@','@C1@',30000,30000,'Acte','x','A'), ('@D2@','@C1@',25000,25000,'Acte','x','B'), ('@D3@','@C1@',10000,10000,'Acte','x','C'), ('@D4@','@C1@',5000,5000,'Acte','x','D'), ('@D5@','@C2@',1000,1000,'Acte','x','E');
grant select on public.profiles, public.compteurs, public.parametres_systeme to authenticated;

-- 1. nomination : maire seul, agent « finances » de la commune, plafond > 0, un seul mandat actif par agent
select tst.as_('maire','@M1@','@C1@');
select tst.expect_err($$select public.regie_nommer('@F1@', 0, null)$$, '22023', 'plafond nul refusé');
select tst.expect_err($$select public.regie_nommer('@AG@', 50000, null)$$, '22023', 'agent non finances refusé');
select tst.eq($$select count(*)::text from public.regie_agents_eligibles()$$, '2', 'deux agents finances éligibles');
select public.regie_nommer('@F1@', 50000, 'Arrêté 12');
select tst.expect_err($$select public.regie_nommer('@F1@', 60000, null)$$, '23505', 'double nomination refusée');
select tst.as_('finances','@F1@','@C1@');
select tst.expect_err($$select public.regie_nommer('@F2@', 1000, null)$$, '42501', 'les finances ne nomment pas');
select tst.expect_err($$insert into public.regisseurs(commune_id, agent_id, plafond_encaisse) values ('@C1@','@F2@',1)$$, '42501', 'aucune écriture directe client');

-- 2. encaissement : régisseur seul, reçu numéroté, plafond bloquant, numérotation sans trou
select tst.as_('finances','@F2@','@C1@');
select tst.expect_err($$select public.encaisser_especes('@D1@', 30000)$$, '42501', 'finances non régisseur refusé');
select tst.as_('finances','@F1@','@C1@');
select tst.eq($$select public.encaisser_especes('@D1@', 30000)->>'num_recu'$$, 'RE-' || to_char(now() at time zone 'UTC','YYYY') || '-000001', 'premier reçu RE-AAAA-000001');
select tst.eq($$select ref_recu from public.paiements_taxes where demande_id='@D1@'$$, 'RE-' || to_char(now() at time zone 'UTC','YYYY') || '-000001', 'ref_recu de la quittance = numéro du reçu');
select tst.expect_err($$select public.encaisser_especes('@D2@', 25000)$$, '55000', 'plafond 50000 dépassé (30000 + 25000)');
select tst.eq($$select count(*)::text from public.encaissements_especes$$, '1', 'refus du plafond : aucun reçu créé');
select tst.eq($$select public.encaisser_especes('@D3@', 10000)->>'num_recu'$$, 'RE-' || to_char(now() at time zone 'UTC','YYYY') || '-000002', 'numérotation sans trou après un refus');
select tst.expect_err($$select public.encaisser_especes('@D4@', 4999)$$, '22023', 'montant différent du dû refusé (encaisser_demande)');
select tst.eq($$select encaisse_detenue::text from public.v_regie_encaisse$$, '40000.00', 'encaisse détenue 40 000');

-- 3. immuabilité et lecture
select tst.expect_err($$update public.encaissements_especes set montant = 1$$, '42501', 'pas de droit UPDATE client');
select tst.expect_err($$delete from public.encaissements_especes$$, '42501', 'pas de droit DELETE client');
select tst.su();
select tst.expect_err($$update public.encaissements_especes set montant = 1$$, '42501', 'UPDATE hors RPC refusé même en propriétaire');
select tst.expect_err($$delete from public.encaissements_especes$$, '55000', 'DELETE refusé');
select tst.expect_err($$truncate public.encaissements_especes$$, '55000', 'TRUNCATE refusé');
select tst.expect_err($$update public.regie_journal set action = 'x'$$, '55000', 'journal append-only (UPDATE)');
select tst.expect_err($$delete from public.regie_journal$$, '55000', 'journal append-only (DELETE)');
select tst.as_('finances','@F2@','@C1@');
select tst.eq($$select count(*)::text from public.encaissements_especes$$, '0', 'un autre agent finances ne voit pas les reçus du régisseur');
select tst.eq($$select count(*)::text from public.regie_journal$$, '0', 'journal illisible pour les finances');
select tst.as_('maire','@MC2@','@C2@');
select tst.eq($$select count(*)::text from public.encaissements_especes$$, '0', 'autre commune : aucune lecture');
select tst.as_('maire','@M1@','@C1@');
select tst.eq($$select count(*)::text from public.encaissements_especes$$, '2', 'maire lit les reçus de sa commune');
select tst.eq($$select count(*)::text from public.regie_journal where action in ('nomination','encaissement')$$, '3', 'journal : 1 nomination + 2 encaissements');

-- 4. versement au comptable : déclaré par le régisseur, confirmé par le comptable seul, l'encaisse ne baisse qu'à la confirmation
select tst.as_('finances','@F2@','@C1@');
select tst.expect_err($$select public.regie_declarer_versement()$$, '42501', 'versement réservé au régisseur');
select tst.as_('finances','@F1@','@C1@');
select tst.eq($$select public.regie_declarer_versement()->>'num_bordereau'$$, 'VR-' || to_char(now() at time zone 'UTC','YYYY') || '-000001', 'bordereau VR-AAAA-000001');
select tst.expect_err($$select public.regie_declarer_versement()$$, '55000', 'rien de plus à verser');
select tst.eq($$select encaisse_detenue::text from public.v_regie_encaisse$$, '40000.00', 'encaisse inchangée tant que non confirmé');
select tst.expect_err($$select public.encaisser_especes('@D2@', 25000)$$, '55000', 'plafond toujours bloquant tant que le versement n''est pas confirmé (40000 + 25000)');

-- 5. confirmation : comptable seul, référence obligatoire, une seule fois ; l'encaisse baisse alors
select tst.as_('maire','@M1@','@C1@');
select tst.expect_err($$select public.regie_confirmer_versement((select id from public.versements_regie), 'REC-77')$$, '42501', 'le maire (ordonnateur) ne confirme pas');
select tst.as_('comptable','@CP@','@C1@');
select tst.expect_err($$select public.regie_confirmer_versement((select id from public.versements_regie), ' ')$$, '22023', 'référence du récépissé obligatoire');
select tst.eq($$select public.regie_confirmer_versement((select id from public.versements_regie), 'REC-COMPTA-77')->>'montant'$$, '40000.00', 'versement confirmé');
select tst.expect_err($$select public.regie_confirmer_versement((select id from public.versements_regie), 'REC-COMPTA-78')$$, '55000', 'déjà confirmé');
select tst.expect_err($$update public.versements_regie set montant = 1$$, '42501', 'comptable : aucun UPDATE direct');
select tst.eq($$select count(*)::text from public.versements_regie where statut = 'confirme'$$, '1', 'comptable lit les versements');
select tst.as_('finances','@F1@','@C1@');
select tst.eq($$select (encaisse_detenue = 0)::text from public.v_regie_encaisse$$, 'true', 'encaisse allégée après confirmation');
select tst.eq($$select public.encaisser_especes('@D2@', 25000)->>'num_recu'$$, 'RE-' || to_char(now() at time zone 'UTC','YYYY') || '-000003', 'encaissement de nouveau possible');

-- 6. modification du mandat : désactivation refusée tant que des espèces restent à verser ; journalisée
select tst.as_('maire','@M1@','@C1@');
select tst.expect_err($$select public.regie_modifier((select id from public.regisseurs), 80000, false)$$, '55000', 'désactivation refusée : 25000 à verser');
select tst.eq($$select (public.regie_modifier((select id from public.regisseurs), 80000, true)).plafond_encaisse::text$$, '80000.00', 'plafond modifiable');
select tst.eq($$select count(*)::text from public.regie_journal where action = 'modification' and detail ->> 'plafond_avant' = '50000.00'$$, '1', 'modification journalisée (avant/après)');

-- 7. obligation de la régie : le chemin direct (encaisser_demande) est bloqué, encaisser_especes reste possible
select tst.eq($$select public.regie_definir_obligatoire(true)::text$$, 'true', 'régie obligatoire activée');
select tst.as_('finances','@F2@','@C1@');
select tst.expect_err($$select public.encaisser_demande('@D4@', 5000, 'guichet', 'REC-DIRECT')$$, '55000', 'encaissement direct bloqué quand la régie est obligatoire');
select tst.eq($$select count(*)::text from public.demandes where id = '@D4@' and statut = 'a_payer'$$, '1', 'blocage : la demande reste à payer, rien n''est écrit');
select tst.as_('finances','@F1@','@C1@');
select tst.eq($$select count(*)::text from public.regie_journal$$, '0', 'journal toujours illisible pour les finances');
select tst.as_('maire','@MC2@','@C2@');
select tst.expect_err($$select public.regie_definir_obligatoire(true)$$, '55000', 'commune 2 : pas de régisseur, obligation refusée');
select tst.as_('maire','@M1@','@C1@');
select tst.eq($$select public.regie_definir_obligatoire(false)::text$$, 'false', 'obligation levée');
select tst.as_('finances','@F2@','@C1@');
select tst.eq($$select (public.encaisser_demande('@D4@', 5000, 'guichet', 'REC-DIRECT') like 'QUIT-%')::text$$, 'true', 'chemin direct de nouveau ouvert quand l''obligation est levée');

-- 8. comptes anonymes refusés
select tst.su();
select set_config('request.jwt.claims', jsonb_build_object('app_role','finances','sub','@F1@','is_anonymous', true)::text, false);
select set_config('test.commune', '@C1@', false);
set role authenticated;
select tst.expect_err($$select public.encaisser_especes('@D4@', 5000)$$, '42501', 'compte anonyme refusé');
select tst.su();
select 'OK régie de recettes : nomination, plafond, reçu numéroté sans trou, versement + confirmation, immuabilité, journal, obligation, isolation';
SQL
