-- =====================================================================
-- Tests lot 5 : droits, consentement, STOP, file de notifications
-- Transaction annulée à la fin. Lancer (rôle postgres), sur une base de DÉVELOPPEMENT :
--   psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f supabase/tests/assistant_notifications.sql
-- ADAPTER : colonnes obligatoires de communes / profiles / auth.users (section fixtures).
-- =====================================================================
begin;

create schema tmp_t;
grant usage on schema tmp_t to authenticated, anon, service_role;

create function tmp_t.expect_denied(q text, label text) returns void language plpgsql as $$
begin
  begin
    execute q;
  exception when insufficient_privilege then
    raise notice 'OK   : %', label;
    return;
  end;
  raise exception 'FAIL : % (accès accordé alors qu''il devait être refusé)', label;
end $$;

create function tmp_t.expect_eq(actual anyelement, expected anyelement, label text) returns void language plpgsql as $$
begin
  if actual is distinct from expected then
    raise exception 'FAIL : % (attendu %, obtenu %)', label, expected, actual;
  end if;
  raise notice 'OK   : %', label;
end $$;

create function tmp_t.as_user(uid uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', uid::text, true);
end $$;
grant execute on all functions in schema tmp_t to authenticated, anon, service_role;

-- Fixtures
\set ca  '''aaaaaaaa-0000-0000-0000-00000000000a'''
\set ua  '''aaaaaaaa-1111-1111-1111-111111111111'''
\set h1  '''1111111111111111111111111111111111111111111111111111111111111111'''
\set h2  '''2222222222222222222222222222222222222222222222222222222222222222'''

insert into public.communes (id) values (:ca);                                            -- ADAPTER
insert into auth.users (id, aud, role, email) values (:ua, 'authenticated', 'authenticated', 'a_maire@test.local');
insert into public.profiles (id, commune_id, role) values (:ua, :ca, 'maire')              -- ADAPTER
  on conflict (id) do update set commune_id = excluded.commune_id, role = excluded.role;
insert into public.assistant_configs (commune_id, wa_phone_number_id) values (:ca, '111111111111');

-- ---------------------------------------------------------------------
-- 1. Aucun accès client aux nouvelles tables et fonctions
-- ---------------------------------------------------------------------
select tmp_t.as_user(:ua);
set local role authenticated;
select tmp_t.expect_denied('select 1 from public.assistant_contacts', 'client ne lit pas assistant_contacts');
select tmp_t.expect_denied('select 1 from public.assistant_abonnements', 'client ne lit pas assistant_abonnements');
select tmp_t.expect_denied('select 1 from public.assistant_modeles', 'client ne lit pas assistant_modeles');
select tmp_t.expect_denied('select 1 from public.assistant_notifications', 'client ne lit pas assistant_notifications');
select tmp_t.expect_denied($q$select public.assistant_opt_in('aaaaaaaa-0000-0000-0000-00000000000a', repeat('1',64), 'x')$q$, 'assistant_opt_in interdit au client');
select tmp_t.expect_denied($q$select public.assistant_opt_out('aaaaaaaa-0000-0000-0000-00000000000a', repeat('1',64))$q$, 'assistant_opt_out interdit au client');
select tmp_t.expect_denied($q$select public.assistant_subscribe('aaaaaaaa-0000-0000-0000-00000000000a', repeat('1',64), 'FIM-1')$q$, 'assistant_subscribe interdit au client');
select tmp_t.expect_denied($q$select public.assistant_enqueue_notification('aaaaaaaa-0000-0000-0000-00000000000a', 'FIM-1', 'STATUT_DEMANDE', array['a'])$q$, 'assistant_enqueue_notification interdit au client');
select tmp_t.expect_denied('select * from public.assistant_claim_notifications(1)', 'assistant_claim_notifications interdit au client');
select tmp_t.expect_denied($q$select public.assistant_notification_resultat(gen_random_uuid(), 'envoye')$q$, 'assistant_notification_resultat interdit au client');
select tmp_t.expect_denied('select notifications_actives from public.assistant_configs', 'notifications_actives illisible côté client');
select tmp_t.expect_denied('select quota_notifications from public.assistant_configs', 'quota_notifications illisible côté client');
select tmp_t.expect_denied($q$update public.assistant_configs set notifications_actives = true$q$, 'client ne peut pas activer les alertes');
reset role;

set local role anon;
select tmp_t.expect_denied('select 1 from public.assistant_contacts', 'anon ne lit pas assistant_contacts');
reset role;

do $$
begin
  if not has_function_privilege('service_role', 'public.assistant_opt_in(uuid,text,text)', 'execute')
     or not has_function_privilege('service_role', 'public.assistant_claim_notifications(int)', 'execute')
     or not has_function_privilege('service_role', 'public.assistant_notification_resultat(uuid,text,text,text,int)', 'execute') then
    raise exception 'FAIL : service_role doit pouvoir exécuter les fonctions du lot 5';
  end if;
  raise notice 'OK   : service_role exécute les fonctions du lot 5';
end $$;

-- ---------------------------------------------------------------------
-- 2. Cycle complet (exécuté en postgres : les droits sont testés plus haut)
-- ---------------------------------------------------------------------
select tmp_t.expect_eq(public.assistant_subscribe(:ca, :h1, 'FIM-2026-000001'), false, 'abonnement refusé sans consentement');

select public.assistant_opt_in(:ca, :h1, 'v1:chiffre-de-test') as contact_id \gset
select tmp_t.expect_eq((select consentement from public.assistant_contacts where id = :'contact_id'), 'accepte', 'opt-in enregistré');
select tmp_t.expect_eq(public.assistant_subscribe(:ca, :h1, 'fim-2026-000001'), true, 'abonnement accepté avec consentement');
select tmp_t.expect_eq((select reference from public.assistant_abonnements where contact_id = :'contact_id'), 'FIM-2026-000001', 'référence normalisée en majuscules');

-- alertes désactivées par défaut : rien n'est mis en file
select tmp_t.expect_eq(public.assistant_enqueue_notification(:ca, 'FIM-2026-000001', 'STATUT_DEMANDE', array['Commune', 'FIM-2026-000001', 'Prête']), 0, 'aucune mise en file si alertes inactives');

update public.assistant_configs set actif = true, notifications_actives = true where commune_id = :ca;
select tmp_t.expect_eq(public.assistant_enqueue_notification(:ca, 'FIM-2026-000001', 'STATUT_DEMANDE', array['Commune', 'FIM-2026-000001', 'Prête']), 1, 'mise en file pour un abonné consentant');
select tmp_t.expect_eq(public.assistant_enqueue_notification(:ca, 'FIM-2026-000001', 'STATUT_DEMANDE', array['Commune', 'FIM-2026-000001', 'Prête']), 0, 'anti-doublon sur 10 minutes');
select tmp_t.expect_eq(public.assistant_enqueue_notification(:ca, 'FIM-2026-999999', 'STATUT_DEMANDE', array['Commune', 'x', 'y']), 0, 'aucune mise en file sans abonné');

-- prise en charge, retry, envoi
select tmp_t.expect_eq((select count(*)::int from public.assistant_claim_notifications(10)), 1, 'claim prend la notification');
select tmp_t.expect_eq((select count(*)::int from public.assistant_claim_notifications(10)), 0, 'claim ne la reprend pas (en cours)');
select id as nid from public.assistant_notifications where contact_id = :'contact_id' limit 1 \gset
select tmp_t.expect_eq((select tentatives from public.assistant_notifications where id = :'nid'), 1, 'tentative comptée');

select public.assistant_notification_resultat(:'nid', 'retry', null, 'meta_130429', 5);
select tmp_t.expect_eq((select statut from public.assistant_notifications where id = :'nid'), 'en_attente', 'retry remet en attente');
select tmp_t.expect_eq((select count(*)::int from public.assistant_claim_notifications(10)), 0, 'retry : pas de reprise avant le délai');

update public.assistant_notifications set prochaine_tentative = now() - interval '1 minute' where id = :'nid';
select tmp_t.expect_eq((select count(*)::int from public.assistant_claim_notifications(10)), 1, 'reprise après le délai');
select public.assistant_notification_resultat(:'nid', 'differe', null, 'quota_notifications', 60);
select tmp_t.expect_eq((select tentatives from public.assistant_notifications where id = :'nid'), 1, 'différé ne compte pas comme tentative');

update public.assistant_notifications set tentatives = 4, statut = 'en_cours' where id = :'nid';
select public.assistant_notification_resultat(:'nid', 'retry', null, 'meta_500', 5);
select tmp_t.expect_eq((select statut from public.assistant_notifications where id = :'nid'), 'echec', 'échec définitif après 4 tentatives');

update public.assistant_notifications set statut = 'en_cours', tentatives = 1 where id = :'nid';
select public.assistant_notification_resultat(:'nid', 'envoye', 'wamid.TEST', null);
select tmp_t.expect_eq((select statut from public.assistant_notifications where id = :'nid'), 'envoye', 'envoi enregistré');
select tmp_t.expect_eq((select wa_message_id from public.assistant_notifications where id = :'nid'), 'wamid.TEST', 'identifiant WhatsApp conservé');

-- ---------------------------------------------------------------------
-- 3. STOP : numéro effacé, abonnements supprimés, file annulée, idempotent
-- ---------------------------------------------------------------------
update public.assistant_notifications set statut = 'en_attente', prochaine_tentative = now() where id = :'nid';
select public.assistant_opt_out(:ca, :h1);
select tmp_t.expect_eq((select consentement from public.assistant_contacts where id = :'contact_id'), 'retire', 'STOP : consentement retiré');
select tmp_t.expect_eq((select msisdn_chiffre from public.assistant_contacts where id = :'contact_id'), null::text, 'STOP : numéro chiffré effacé');
select tmp_t.expect_eq((select count(*)::int from public.assistant_abonnements where contact_id = :'contact_id'), 0, 'STOP : abonnements supprimés');
select tmp_t.expect_eq((select statut from public.assistant_notifications where id = :'nid'), 'annule', 'STOP : notification en file annulée');
select public.assistant_opt_out(:ca, :h1);                       -- 2e STOP : sans erreur
select public.assistant_opt_out(:ca, :h2);                       -- contact inconnu : sans erreur
select tmp_t.expect_eq(public.assistant_subscribe(:ca, :h1, 'FIM-2026-000002'), false, 'abonnement refusé après STOP');
select tmp_t.expect_eq(public.assistant_enqueue_notification(:ca, 'FIM-2026-000001', 'STATUT_DEMANDE', array['a', 'b', 'c']), 0, 'plus aucune mise en file après STOP');

-- Ré-inscription possible (nouveau consentement explicite)
select public.assistant_opt_in(:ca, :h1, 'v1:autre-chiffre') as contact_id2 \gset
select tmp_t.expect_eq(:'contact_id2'::uuid, :'contact_id'::uuid, 'ré-inscription : même ligne de contact');
select tmp_t.expect_eq((select retire_le from public.assistant_contacts where id = :'contact_id'), null::timestamptz, 'ré-inscription : retrait effacé');

-- Garde-fou : un consentement sans numéro est impossible
do $$
begin
  begin
    perform public.assistant_opt_in('aaaaaaaa-0000-0000-0000-00000000000a', repeat('3', 64), '');
  exception when others then
    raise notice 'OK   : opt-in sans numéro chiffré refusé';
    return;
  end;
  raise exception 'FAIL : opt-in sans numéro chiffré accepté';
end $$;

rollback;
\echo 'Tous les tests du lot 5 sont passés (transaction annulée).'
