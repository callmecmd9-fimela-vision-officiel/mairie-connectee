#!/usr/bin/env bash
# État civil (P8) : gardes SQL de supabase/proposed/20261128141000_p8_etat_civil_suivi.sql sur un PostgreSQL LOCAL OU JETABLE (jamais la production).
# Variables PG* comme les autres scripts de ce dossier. Les objets de production dont dépend la migration (interrupteur, comptes désactivés, audit) sont
# recréés ici à l'identique ; actes_etat_civil est une maquette des seules colonnes lues par P8 (le trigger de signature de production n'est pas rejoué).
set -euo pipefail
: "${PGHOST:?}" "${PGPORT:?}" "${PGUSER:?}" "${PGPASSWORD:?}" "${PGDATABASE:?}"
export PGSSLMODE=disable PGOPTIONS="-c client_min_messages=warning" PGTZ=UTC
cd "$(dirname "$0")/../.."
MIG=${MIG:-supabase/proposed/20261128141000_p8_etat_civil_suivi.sql}
sub() { sed -e 's/@C1@/11111111-1111-4111-8111-111111111111/g; s/@C2@/22222222-2222-4222-8222-222222222222/g' \
  -e 's/@MA@/a0000000-0000-4000-8000-000000000001/g; s/@AJ@/a0000000-0000-4000-8000-000000000002/g; s/@EC@/a0000000-0000-4000-8000-000000000003/g' \
  -e 's/@SE@/a0000000-0000-4000-8000-000000000004/g; s/@AG@/a0000000-0000-4000-8000-000000000005/g; s/@FI@/a0000000-0000-4000-8000-000000000006/g; s/@M2@/a0000000-0000-4000-8000-000000000007/g' \
  -e 's/@A\([1-7]\)@/b000000\1-0000-4000-8000-000000000001/g'; }
P=(psql -X -q -At -v ON_ERROR_STOP=1)

sub <<'SQL' | "${P[@]}" >/dev/null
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
create function private.hors_maintenance() returns boolean language sql stable set search_path = '' as $$ select coalesce(nullif(current_setting('test.maintenance', true), ''), 'off') <> 'on' $$;
grant execute on all functions in schema private, auth to authenticated, anon;

create table public.communes (id uuid primary key);
create table public.profiles (id uuid primary key, role text not null, commune_id uuid, actif boolean default true);
create table public.audit_log (id bigint generated always as identity primary key, commune_id uuid, user_id uuid, action text, table_name text, row_id uuid, created_at timestamptz default now());
/* private.audit() : définition de production */
create or replace function private.audit() returns trigger language plpgsql security definer set search_path = '' as $f$
declare r jsonb := to_jsonb(coalesce(new,old));
begin insert into public.audit_log(commune_id,user_id,action,table_name,row_id) values ((r->>'commune_id')::uuid,(select auth.uid()),tg_op,tg_table_name,(r->>'id')::uuid); return null; end $f$;
/* comptes désactivés : définition de production */
create or replace function private.compte_non_desactive() returns boolean language sql stable security definer set search_path = '' as
$f$ select not exists (select 1 from public.profiles p where p.id = (select auth.uid()) and p.actif is not true) $f$;
grant execute on function private.compte_non_desactive() to authenticated;
/* interrupteur : définitions de la migration 20261128123300 */
create table public.fonctionnalites_plateforme(code text primary key, libelle text not null, suspendue boolean not null default false, motif text, maj timestamptz not null default now(), maj_par uuid);
insert into public.fonctionnalites_plateforme(code,libelle,suspendue) values ('etat_civil_registre','Registre',false);
create function public.fonctionnalite_active(p_code text) returns boolean language sql stable security definer set search_path='' as
$$ select not coalesce((select suspendue from public.fonctionnalites_plateforme where code=p_code),false) $$;
create function private.gate_fonctionnalite() returns trigger language plpgsql security definer set search_path='' as $$
begin if not public.fonctionnalite_active(TG_ARGV[0]) then raise exception 'Fonctionnalité suspendue (%): gérée par le système national.',TG_ARGV[0] using errcode='P0001'; end if; return coalesce(new,old); end $$;

/* maquette de actes_etat_civil (colonnes lues par P8 + contraintes de production) */
create table public.actes_etat_civil (id uuid primary key default gen_random_uuid(), commune_id uuid not null references public.communes(id) on delete cascade,
 type_acte text not null check (type_acte in ('naissance','mariage','deces')), numero_acte text not null, annee_acte integer not null, date_evenement date not null,
 nom text not null default 'X', prenom text not null default 'Y', mode_inscription text not null default 'ordinaire' check (mode_inscription in ('ordinaire','jugement_suppletif')),
 date_declaration date, signe_le timestamptz, constraint actes_ec_declaration_chk check (date_declaration is null or date_declaration >= date_evenement));
create unique index on public.actes_etat_civil(commune_id,type_acte,annee_acte,numero_acte);
grant select, insert on public.actes_etat_civil to authenticated;
alter table public.actes_etat_civil enable row level security;
create policy ec_sel on public.actes_etat_civil for select to authenticated using (commune_id = (select private.my_commune()) and (select private.my_role()) in ('maire','adjoint','secretariat','agent','etat_civil'));
grant select on public.profiles to authenticated;
SQL

# Prérequis manquant : arrêt net avec la liste (transaction annulée)
if { echo "begin; alter table public.actes_etat_civil rename column signe_le to signe_x;"; cat "$MIG"; echo "rollback;"; } | psql -X -q -v ON_ERROR_STOP=1 >/dev/null 2>/tmp/p8_prereq.err; then echo "ECHEC : prérequis absent non détecté"; exit 1; fi
grep -q "actes_etat_civil.signe_le" /tmp/p8_prereq.err || { echo "ECHEC : message de prérequis inattendu"; cat /tmp/p8_prereq.err; exit 1; }

# Migration appliquée DEUX fois (idempotence)
psql -X -q -v ON_ERROR_STOP=1 -f "$MIG"
psql -X -q -v ON_ERROR_STOP=1 -f "$MIG"

sub <<'SQL' | "${P[@]}" >/dev/null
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
insert into public.profiles(id, role, commune_id) values ('@MA@','maire','@C1@'), ('@AJ@','adjoint','@C1@'), ('@EC@','etat_civil','@C1@'), ('@SE@','secretariat','@C1@'),
  ('@AG@','agent','@C1@'), ('@FI@','finances','@C1@'), ('@M2@','maire','@C2@');
/* actes de test (dates relatives à aujourd'hui) : A1 naissance déclarée 74 j après, signée ; A2 naissance sans déclaration (ancienne) ; A3 décès déclaré à 2 j ;
   A4 mariage ; A5 jugement supplétif très tardif ; A6 autre commune ; A7 signé depuis 100 j sans second exemplaire */
insert into public.actes_etat_civil(id,commune_id,type_acte,numero_acte,annee_acte,date_evenement,mode_inscription,date_declaration,signe_le) values
 ('@A1@','@C1@','naissance','1',2026,current_date-200,'ordinaire',current_date-200+74,now()-interval '150 days'),
 ('@A2@','@C1@','naissance','2',2026,current_date-120,'ordinaire',null,null),
 ('@A3@','@C1@','deces','3',2026,current_date-90,'ordinaire',current_date-88,null),
 ('@A4@','@C1@','mariage','4',2026,current_date-90,'ordinaire',null,null),
 ('@A5@','@C1@','naissance','5',2026,current_date-4000,'jugement_suppletif',current_date-10,null),
 ('@A6@','@C2@','naissance','6',2026,current_date-300,'ordinaire',null,null),
 ('@A7@','@C1@','deces','7',2026,current_date-110,'ordinaire',current_date-109,now()-interval '100 days');
grant select on public.audit_log to authenticated;

-- 1. valeurs par défaut : aucun délai, aucune alerte, aucune présomption juridique
select tst.as_('maire','@MA@','@C1@');
select tst.eq($$select count(*)::text from public.ec_alertes()$$, '0', 'sans paramètre : aucune alerte');
select tst.eq($$select count(*)::text from public.ec_parametres$$, '0', 'aucun paramètre par défaut');

-- 2. paramètres : maire seul, bornes
select tst.as_('adjoint','@AJ@','@C1@');
select tst.expect_err($$select public.ec_parametres_definir(60,30,30)$$, '42501', 'adjoint ne règle pas les délais');
select tst.as_('finances','@FI@','@C1@');
select tst.expect_err($$select public.ec_parametres_definir(60,30,30)$$, '42501', 'finances refusé');
select tst.as_('maire','@MA@','@C1@');
select tst.expect_err($$select public.ec_parametres_definir(0,30,30)$$, '22023', 'délai 0 refusé');
select tst.expect_err($$select public.ec_parametres_definir(60,3651,30)$$, '22023', 'délai > 3650 refusé');
select tst.expect_err($$insert into public.ec_parametres(commune_id) values ('@C1@')$$, '42501', 'aucune écriture directe');
select public.ec_parametres_definir(60,30,30);
select tst.eq($$select delai_declaration_naissance_jours||'/'||delai_declaration_deces_jours||'/'||delai_second_exemplaire_jours from public.ec_parametres$$, '60/30/30', 'délais enregistrés');
select public.ec_parametres_definir(60,null,30);
select tst.eq($$select coalesce(delai_declaration_deces_jours::text,'nul') from public.ec_parametres$$, 'nul', 'délai vidé = règle désactivée');
select public.ec_parametres_definir(60,30,30);
select tst.as_('maire','@M2@','@C2@');
select tst.eq($$select count(*)::text from public.ec_parametres$$, '0', 'paramètres d''une autre commune invisibles');

-- 3. centres : adjoint ou maire, premier = principal, un seul principal, pas de rétrogradation ni de désactivation du principal
select tst.as_('secretariat','@SE@','@C1@');
select tst.expect_err($$select public.centre_ec_definir('CP','Centre principal')$$, '42501', 'secrétariat ne crée pas de centre');
select tst.as_('adjoint','@AJ@','@C1@');
select tst.expect_err($$select public.centre_ec_definir('c','x')$$, '22023', 'code invalide refusé');
select tst.expect_err($$select public.centre_ec_definir('CP','x')$$, '22023', 'nom trop court refusé');
select public.centre_ec_definir('cp', 'Centre principal', 'Mairie');
select tst.eq($$select principal::text from public.centres_etat_civil where code='CP'$$, 'true', 'premier centre = principal');
select public.centre_ec_definir('CS1', 'Centre secondaire', null, false, true);
select tst.eq($$select count(*)::text from public.centres_etat_civil where principal$$, '1', 'un seul principal');
select tst.expect_err($$select public.centre_ec_definir('CP','Centre principal',null,false,true)$$, '22023', 'rétrogradation du principal refusée');
select tst.expect_err($$select public.centre_ec_definir('CP','Centre principal',null,true,false)$$, '22023', 'principal inactif refusé');
select tst.expect_err($$select public.centre_ec_definir('CS1','Centre secondaire',null,true,false)$$, '22023', 'nouveau principal inactif refusé');
select public.centre_ec_definir('CS1', 'Centre secondaire', null, true, true);
select tst.eq($$select code from public.centres_etat_civil where principal$$, 'CS1', 'le principal change sans trou');
select tst.eq($$select count(*)::text from public.centres_etat_civil where principal$$, '1', 'toujours un seul principal');
select public.centre_ec_definir('OLD', 'Ancien centre', null, false, false);
select tst.expect_err($$insert into public.centres_etat_civil(commune_id,code,nom) values ('@C1@','ZZ','Zz')$$, '42501', 'aucune écriture directe sur les centres');
select tst.expect_err($$update public.centres_etat_civil set nom='x'$$, '42501', 'aucun UPDATE direct');
select tst.as_('maire','@M2@','@C2@');
select tst.eq($$select count(*)::text from public.centres_etat_civil$$, '0', 'centres d''une autre commune invisibles');
select public.centre_ec_definir('CP','Centre principal commune 2');
select tst.as_('maire','@MA@','@C1@');
select tst.eq($$select count(*)::text from public.centres_etat_civil$$, '3', 'commune 1 : 3 centres (CS1, CP, OLD) sans fuite');
select tst.su();
select tst.expect_err($$delete from public.centres_etat_civil$$, '42501', 'centres jamais supprimés');
select tst.expect_err($$truncate public.centres_etat_civil$$, '0A000', 'TRUNCATE refusé (table référencée par FK)');
select tst.expect_err($$update public.centres_etat_civil set code='ZZ' where code='CS1'$$, '42501', 'code non modifiable');

-- 4. rattachement automatique à la saisie d'un acte, existants non touchés
insert into public.actes_etat_civil(id,commune_id,type_acte,numero_acte,annee_acte,date_evenement) values ('a1111111-0000-4000-8000-000000000008','@C1@','naissance','8',2026,current_date-5);
select tst.eq($$select c.code from public.actes_ec_rattachements r join public.centres_etat_civil c on c.id=r.centre_id where r.acte_id='a1111111-0000-4000-8000-000000000008'$$, 'CS1', 'nouvel acte rattaché au principal');
select tst.eq($$select count(*)::text from public.actes_ec_rattachements where acte_id='@A1@'$$, '0', 'actes existants non rattachés d''office');
select tst.eq($$select coalesce(centre_code,'aucun') from public.actes_ec_suivi where acte_id='@A1@'$$, 'aucun', 'vue : acte sans centre');
select tst.eq($$select count(*)::text from public.actes_ec_suivi$$, '8', 'la vue couvre tous les actes (superutilisateur)');

-- 5. rattacher des actes
select tst.as_('secretariat','@SE@','@C1@');
select tst.expect_err($$select public.ec_rattacher_actes(array['@A1@']::uuid[], (select id from public.centres_etat_civil where code='CP'))$$, '42501', 'secrétariat ne rattache pas');
select tst.as_('etat_civil','@EC@','@C1@');
select tst.expect_err($$select public.ec_rattacher_actes(array[]::uuid[], (select id from public.centres_etat_civil where code='CP'))$$, '22023', 'liste vide refusée');
select tst.expect_err($$select public.ec_rattacher_actes(array['@A1@']::uuid[], (select id from public.centres_etat_civil where code='OLD'))$$, 'P0002', 'centre inactif refusé');
select tst.expect_err($$select public.ec_rattacher_actes(array['@A6@']::uuid[], (select id from public.centres_etat_civil where code='CP'))$$, 'P0002', 'acte d''une autre commune refusé');
select tst.expect_err($$select public.ec_rattacher_actes(array['@A1@','@A6@']::uuid[], (select id from public.centres_etat_civil where code='CP'))$$, 'P0002', 'un acte étranger annule tout le lot');
select tst.eq($$select count(*)::text from public.actes_ec_rattachements where acte_id='@A1@'$$, '0', 'lot refusé : aucun événement');
select tst.eq($$select public.ec_rattacher_actes(array['@A1@','@A2@','@A1@']::uuid[], (select id from public.centres_etat_civil where code='CP'), 'Reprise du registre')::text$$, '2', 'deux actes rattachés (doublon ignoré)');
select tst.eq($$select public.ec_rattacher_actes(array['@A1@','@A2@']::uuid[], (select id from public.centres_etat_civil where code='CP'))::text$$, '0', 'idempotent : déjà rattachés');
select tst.eq($$select centre_code from public.actes_ec_suivi where acte_id='@A1@'$$, 'CP', 'vue : centre courant');
select public.ec_rattacher_actes(array['@A1@']::uuid[], (select id from public.centres_etat_civil where code='CS1'), 'Transfert');
select tst.eq($$select centre_code from public.actes_ec_suivi where acte_id='@A1@'$$, 'CS1', 'vue : dernier rattachement');
select tst.eq($$select count(*)::text from public.actes_ec_rattachements where acte_id='@A1@'$$, '2', 'historique conservé (2 événements)');
select tst.eq($$select public.ec_rattacher_actes(array['@A1@']::uuid[], (select id from public.centres_etat_civil where code='CP'))::text$$, '1', 'retour vers un centre = nouvel événement');
select tst.eq($$select count(*)::text from public.actes_ec_rattachements where acte_id='@A1@'$$, '3', 'historique complet (3 événements)');
select tst.su();
select tst.expect_err($$update public.actes_ec_rattachements set motif='x'$$, '42501', 'événement non modifiable');
select tst.expect_err($$delete from public.actes_ec_rattachements$$, '42501', 'événement non supprimable');
select tst.expect_err($$truncate public.actes_ec_rattachements$$, '42501', 'TRUNCATE refusé');
SQL

sub <<'SQL' | "${P[@]}" >/dev/null
-- 6. second exemplaire
select tst.as_('agent','@AG@','@C1@');
select tst.expect_err($$select public.ec_second_exemplaire('@A1@', current_date-100, 'Tribunal d''instance')$$, '42501', 'agent ne dépose pas');
select tst.as_('secretariat','@SE@','@C1@');
select tst.expect_err($$select public.ec_second_exemplaire('@A1@', null, 'Tribunal')$$, '22023', 'date obligatoire');
select tst.expect_err($$select public.ec_second_exemplaire('@A1@', current_date+1, 'Tribunal')$$, '22023', 'date future refusée');
select tst.expect_err($$select public.ec_second_exemplaire('@A1@', current_date-201, 'Tribunal')$$, '22023', 'dépôt avant l''évènement refusé');
select tst.expect_err($$select public.ec_second_exemplaire('@A1@', current_date-100, 'T')$$, '23514', 'destinataire trop court refusé');
select tst.expect_err($$select public.ec_second_exemplaire('@A6@', current_date-100, 'Tribunal')$$, 'P0002', 'acte d''une autre commune refusé');
select public.ec_second_exemplaire('@A1@', current_date-100, 'Tribunal d''instance de Fatick');
select tst.eq($$select second_destinataire||'|'||second_nb_enregistrements from public.actes_ec_suivi where acte_id='@A1@'$$, 'Tribunal d''instance de Fatick|1', 'dépôt visible dans la vue');
select tst.expect_err($$select public.ec_second_exemplaire('@A1@', current_date-100, 'Tribunal d''instance de Fatick')$$, '22023', 'dépôt identique refusé');
select tst.expect_err($$select public.ec_second_exemplaire('@A1@', current_date-99, 'Tribunal d''instance de Fatick')$$, '22023', 'correction sans motif refusée');
select public.ec_second_exemplaire('@A1@', current_date-99, 'Tribunal d''instance de Fatick', 'Erreur de date');
select tst.eq($$select second_depose_le::text||'|'||second_nb_enregistrements from public.actes_ec_suivi where acte_id='@A1@'$$, (current_date-99)::text||'|2', 'correction = nouvel événement, ancien conservé');
select tst.su();
select tst.eq($$select count(*)::text from public.actes_ec_seconds_exemplaires where acte_id='@A1@'$$, '2', 'historique du dépôt conservé');
select tst.expect_err($$update public.actes_ec_seconds_exemplaires set destinataire='x'$$, '42501', 'dépôt non modifiable');
select tst.expect_err($$delete from public.actes_ec_seconds_exemplaires$$, '42501', 'dépôt non supprimable');
select tst.expect_err($$truncate public.actes_ec_seconds_exemplaires$$, '42501', 'TRUNCATE refusé');
select tst.expect_err($$delete from public.actes_etat_civil where id='@A1@'$$, '23503', 'un acte suivi ne peut pas être supprimé (FK restrict)');

-- 7. alertes (délais 60 / 30 / 30)
select tst.as_('agent','@AG@','@C1@');
select tst.eq($$select string_agg(genre||':'||numero_acte,',' order by genre,numero_acte) from public.ec_alertes()$$,
  'declaration_non_renseignee:2,declaration_tardive:1,declaration_tardive:5,second_exemplaire_manquant:7', 'quatre alertes attendues (A3 à 2 j, A4 mariage, A6 autre commune exclus)');
select tst.eq($$select ecart_jours||'/'||delai_jours from public.ec_alertes('declaration_tardive') where numero_acte='1'$$, '74/60', 'écart 74 j pour un délai de 60 j');
select tst.eq($$select count(*)::text from public.ec_alertes('second_exemplaire_manquant')$$, '1', 'filtre par type');
select tst.eq($$select ecart_jours||'/'||delai_jours from public.ec_alertes('second_exemplaire_manquant')$$, '100/30', 'second exemplaire : 100 j / 30 j');
select tst.eq($$select (select mode_inscription from public.ec_alertes('declaration_tardive') where numero_acte='5')$$, 'jugement_suppletif', 'le jugement supplétif est signalé comme tel');
select tst.expect_err($$select * from public.ec_alertes('x')$$, '22023', 'type d''alerte inconnu');
select tst.as_('finances','@FI@','@C1@');
select tst.expect_err($$select * from public.ec_alertes()$$, '42501', 'finances sans accès aux alertes');
select tst.as_('maire','@M2@','@C2@');
select tst.eq($$select count(*)::text from public.ec_alertes()$$, '0', 'autre commune : sans paramètres, aucune alerte (pas de fuite)');
select tst.as_('maire','@MA@','@C1@');
select public.ec_parametres_definir(null,null,null);
select tst.eq($$select count(*)::text from public.ec_alertes()$$, '0', 'délais vidés : plus aucune alerte');
select public.ec_parametres_definir(60,30,30);

-- 8. interrupteur : écritures suspendues, lecture et alertes conservées
select tst.su();
update public.fonctionnalites_plateforme set suspendue = true where code = 'etat_civil_registre';
select tst.as_('secretariat','@SE@','@C1@');
select tst.expect_err($$select public.ec_second_exemplaire('@A2@', current_date-10, 'Tribunal')$$, 'P0001', 'dépôt bloqué par l''interrupteur');
select tst.as_('maire','@MA@','@C1@');
select tst.expect_err($$select public.centre_ec_definir('NEW','Nouveau')$$, 'P0001', 'centre bloqué par l''interrupteur');
select tst.eq($$select count(*)::text from public.ec_alertes()$$, '4', 'alertes lisibles malgré la suspension');
select tst.eq($$select count(*)::text from public.actes_ec_suivi$$, '7', 'vue lisible malgré la suspension');
select tst.su();
update public.fonctionnalites_plateforme set suspendue = false where code = 'etat_civil_registre';

-- 9. maintenance, compte désactivé, anonyme
select tst.su(); select set_config('test.maintenance','on',false);
select tst.as_('maire','@MA@','@C1@');
select tst.expect_err($$select public.centre_ec_definir('NEW','Nouveau')$$, '55000', 'maintenance : écriture refusée');
select tst.su(); select set_config('test.maintenance','off',false);
select tst.as_('etat_civil','@EC@','@C1@');
select tst.eq($$select count(*)::text from public.actes_ec_rattachements$$, '5', 'lecture directe (rôle registre) : 5 rattachements visibles');
select tst.su();
update public.profiles set actif = false where id = '@EC@';
select tst.as_('etat_civil','@EC@','@C1@');
select tst.eq($$select count(*)::text from public.actes_ec_rattachements$$, '0', 'compte désactivé : lecture bloquée');
select tst.su();
update public.profiles set actif = true where id = '@EC@';
select tst.as_('financier','@FI@','@C1@');
select tst.eq($$select count(*)::text from public.actes_ec_seconds_exemplaires$$, '0', 'rôle hors registre : aucune ligne');
select tst.su();
select set_config('request.jwt.claims', jsonb_build_object('app_role','maire','sub','@MA@','is_anonymous',true)::text, false);
select set_config('test.commune','@C1@',false);
set role authenticated;
select tst.eq($$select count(*)::text from public.centres_etat_civil$$, '0', 'session anonyme : lecture bloquée');
select tst.su();

-- 10. journal d'audit : chaque écriture est tracée (table, action, commune, auteur)
select tst.eq($$select count(*)::text from public.audit_log where table_name='centres_etat_civil' and action='INSERT'$$, '4', 'audit : 4 créations de centres (3 + commune 2)');
select tst.eq($$select count(*)::text from public.audit_log where table_name='actes_ec_seconds_exemplaires' and user_id='@SE@'$$, '2', 'audit : dépôts attribués à leur auteur');
select tst.eq($$select count(*)::text from public.audit_log where table_name='actes_ec_rattachements' and action='INSERT'$$, '5', 'audit : 5 rattachements (1 auto + 4 manuels)');
select tst.eq($$select count(*)::text from public.audit_log where table_name='ec_parametres' and user_id='@MA@'$$, '5', 'audit : changements de paramètres');

-- 11. aucune donnée existante modifiée par la migration (actes inchangés) et migration rejouable sans effet
select tst.eq($$select count(*)::text from public.actes_etat_civil$$, '8', 'actes intacts');
SQL

# Rejeu sur base alimentée : aucun doublon, aucune perte
BEFORE=$(psql -X -q -At -c "select (select count(*) from public.centres_etat_civil)||'/'||(select count(*) from public.actes_ec_rattachements)||'/'||(select count(*) from public.actes_ec_seconds_exemplaires)||'/'||(select count(*) from public.ec_parametres)")
psql -X -q -v ON_ERROR_STOP=1 -f "$MIG"
AFTER=$(psql -X -q -At -c "select (select count(*) from public.centres_etat_civil)||'/'||(select count(*) from public.actes_ec_rattachements)||'/'||(select count(*) from public.actes_ec_seconds_exemplaires)||'/'||(select count(*) from public.ec_parametres)")
[ "$BEFORE" = "$AFTER" ] || { echo "ECHEC : rejeu de la migration a modifié les données ($BEFORE -> $AFTER)"; exit 1; }

# 12. concurrence : 6 sessions déposent le même second exemplaire pour le même acte -> un seul enregistrement
for i in 1 2 3 4 5 6; do
  ( sub <<'SQL' | psql -X -q -At >/dev/null 2>&1 || true
select tst.as_('secretariat','@SE@','@C1@');
select public.ec_second_exemplaire('@A3@', current_date-50, 'Tribunal d''instance de Fatick');
SQL
  ) &
done
wait
sub <<'SQL' | "${P[@]}" >/dev/null
select tst.eq($$select count(*)::text from public.actes_ec_seconds_exemplaires where acte_id='@A3@'$$, '1', 'concurrence : un seul dépôt identique enregistré');
SQL
echo "OK : etat-civil-suivi (P8) — toutes les vérifications passent"
