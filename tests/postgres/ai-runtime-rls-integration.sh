#!/usr/bin/env bash
set -euo pipefail

# Test d'intégration isolé (T-08) : tables ai_* — aucune connexion à la production.
psql -v ON_ERROR_STOP=1 <<'SQL'
DO $roles$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END;
$roles$;
CREATE SCHEMA IF NOT EXISTS auth;
CREATE SCHEMA IF NOT EXISTS private;
CREATE EXTENSION IF NOT EXISTS pgcrypto;
GRANT USAGE ON SCHEMA public, private, auth TO anon, authenticated, service_role;

CREATE TABLE public.communes (id uuid PRIMARY KEY);
INSERT INTO public.communes VALUES ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'),('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb');
CREATE TABLE public.profiles (id uuid PRIMARY KEY, commune_id uuid, role text, actif boolean DEFAULT true);
INSERT INTO public.profiles VALUES
 ('00000000-0000-4000-8000-0000000000a1','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','admin_mairie',true),
 ('00000000-0000-4000-8000-0000000000a2','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','agent',true),
 ('00000000-0000-4000-8000-0000000000b1','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','admin_mairie',true);

CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT NULLIF(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
CREATE FUNCTION auth.jwt() RETURNS jsonb LANGUAGE sql STABLE AS $$
  SELECT jsonb_build_object('sub', auth.uid(), 'aal','aal2',
    'is_anonymous', COALESCE(NULLIF(current_setting('request.jwt.claim.is_anonymous', true), ''), 'false')::boolean) $$;
GRANT EXECUTE ON FUNCTION auth.uid(), auth.jwt() TO anon, authenticated, service_role;
CREATE FUNCTION private.my_commune() RETURNS uuid LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS
 $$ select p.commune_id from public.profiles p where p.id=(select auth.uid()) and coalesce(p.actif,true) $$;
CREATE FUNCTION private.my_role() RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS
 $$ select p.role from public.profiles p where p.id=(select auth.uid()) and coalesce(p.actif,true) $$;
GRANT EXECUTE ON FUNCTION private.my_commune(), private.my_role() TO anon, authenticated;
GRANT SELECT ON public.profiles, public.communes TO authenticated;

\i supabase/migrations/20261216093155_ai_runtime_rls.sql
-- Idempotence
\i supabase/migrations/20261216093155_ai_runtime_rls.sql
\i supabase/migrations/20261217020000_ai_eval_test_split_lock.sql
\i supabase/migrations/20261217020000_ai_eval_test_split_lock.sql

GRANT USAGE ON SCHEMA public TO service_role;
GRANT ALL ON ALL TABLES IN SCHEMA public TO service_role;

-- Données (service_role)
INSERT INTO public.ai_intents (scope, code, label_fr) VALUES ('global','horaires','Horaires');
INSERT INTO public.ai_intents (scope, commune_id, code, label_fr) VALUES
 ('commune','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','a_only','A'),
 ('commune','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','b_only','B');
INSERT INTO public.ai_turn_metrics (commune_id, outcome) VALUES
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','answered'),('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','answered');
INSERT INTO public.ai_provider_configs (commune_id, kind, provider, secret_ref) VALUES
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','stt','kiriku','KIRIKU_TOKEN');
INSERT INTO public.ai_sessions (commune_id, intent) VALUES ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','horaires');
INSERT INTO public.ai_eval_utterances (expected_intent, language, text, split) VALUES ('horaires','fr','x','test');

CREATE FUNCTION pg_temp.must_fail(sql text, label text) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
  BEGIN EXECUTE sql; EXCEPTION WHEN OTHERS THEN RETURN; END;
  RAISE EXCEPTION 'FAIL: % devait être refusé', label;
END $f$;
CREATE FUNCTION pg_temp.cnt(sql text) RETURNS bigint LANGUAGE plpgsql AS $f$
DECLARE n bigint; BEGIN EXECUTE sql INTO n; RETURN n; END $f$;
GRANT EXECUTE ON FUNCTION pg_temp.must_fail(text,text), pg_temp.cnt(text) TO PUBLIC;

-- Verrou du jeu de test
SELECT pg_temp.must_fail($$update public.ai_eval_utterances set text='autre' where split='test'$$, 'modifier une phrase de test');
SELECT pg_temp.must_fail($$delete from public.ai_eval_utterances where split='test'$$, 'supprimer une phrase de test');
SELECT pg_temp.must_fail($$update public.ai_eval_utterances set split='dev' where split='test'$$, 'basculer test vers dev');
INSERT INTO public.ai_eval_utterances (expected_intent, language, text, split) VALUES ('horaires','fr','dev-1','dev');
SELECT pg_temp.must_fail($$update public.ai_eval_utterances set split='test' where text='dev-1'$$, 'basculer dev vers test');
UPDATE public.ai_eval_utterances SET text='dev-2' WHERE text='dev-1';
DELETE FROM public.ai_eval_utterances WHERE text='dev-2';

-- Contraintes (service)
SELECT pg_temp.must_fail($$insert into public.ai_provider_configs(commune_id,kind,provider,secret_ref) values ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','llm','x','sk-ant-valeur-reelle')$$, 'secret en clair');
SELECT pg_temp.must_fail($$insert into public.ai_intents(scope,code,label_fr) values ('commune','zz','z')$$, 'scope commune sans commune');
SELECT pg_temp.must_fail($$insert into public.ai_sessions(commune_id,slots) values ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','[1]')$$, 'slots non objet');
SELECT pg_temp.must_fail($$insert into public.ai_turn_metrics(commune_id,outcome,confidence) values ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','answered',2)$$, 'confiance > 1');

-- Anonyme
SET ROLE anon;
SELECT pg_temp.must_fail('select * from public.ai_intents','anon lit ai_intents');
SELECT pg_temp.must_fail('select * from public.ai_sessions','anon lit ai_sessions');
SELECT pg_temp.must_fail('select * from public.ai_turn_metrics','anon lit metrics');
RESET ROLE;

-- Admin commune A
SET request.jwt.claim.sub = '00000000-0000-4000-8000-0000000000a1';
SET ROLE authenticated;
DO $$ BEGIN
  IF pg_temp.cnt('select count(*) from public.ai_intents') <> 2 THEN RAISE EXCEPTION 'FAIL: A doit voir global + A seulement'; END IF;
  IF pg_temp.cnt('select count(*) from public.ai_turn_metrics') <> 1 THEN RAISE EXCEPTION 'FAIL: metrics A'; END IF;
  IF pg_temp.cnt('select count(*) from public.ai_provider_configs') <> 1 THEN RAISE EXCEPTION 'FAIL: configs A'; END IF;
END $$;
SELECT pg_temp.must_fail('select * from public.ai_sessions','admin lit ai_sessions');
SELECT pg_temp.must_fail('select * from public.ai_utterances','admin lit ai_utterances');
SELECT pg_temp.must_fail('select * from public.ai_eval_utterances','admin lit éval');
SELECT pg_temp.must_fail($$insert into public.ai_turn_metrics(commune_id,outcome) values ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','answered')$$, 'admin écrit metrics');
SELECT pg_temp.must_fail($$update public.ai_provider_configs set enabled=true$$, 'admin modifie config fournisseur');
SELECT pg_temp.must_fail($$insert into public.ai_intents(scope,code,label_fr) values ('global','pirate','x')$$, 'admin crée intention globale');
SELECT pg_temp.must_fail($$insert into public.ai_intents(scope,commune_id,code,label_fr) values ('commune','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','x','x')$$, 'admin écrit chez B');
INSERT INTO public.ai_intents(scope,commune_id,code,label_fr) VALUES ('commune','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','ok_a','ok');
DO $$ BEGIN
  UPDATE public.ai_intents SET label_fr='hack' WHERE scope='global';
  IF FOUND THEN RAISE EXCEPTION 'FAIL: admin a modifié une intention globale'; END IF;
  DELETE FROM public.ai_intents WHERE commune_id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
  IF FOUND THEN RAISE EXCEPTION 'FAIL: admin a supprimé chez B'; END IF;
END $$;
RESET ROLE;

-- Agent simple (pas admin) de A
SET request.jwt.claim.sub = '00000000-0000-4000-8000-0000000000a2';
SET ROLE authenticated;
DO $$ BEGIN
  IF pg_temp.cnt('select count(*) from public.ai_turn_metrics') <> 0 THEN RAISE EXCEPTION 'FAIL: agent voit metrics'; END IF;
  IF pg_temp.cnt('select count(*) from public.ai_provider_configs') <> 0 THEN RAISE EXCEPTION 'FAIL: agent voit configs'; END IF;
END $$;
SELECT pg_temp.must_fail($$insert into public.ai_intents(scope,commune_id,code,label_fr) values ('commune','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','ag','x')$$, 'agent écrit intention');
RESET ROLE;

-- Admin anonyme (JWT anonyme) de A
SET request.jwt.claim.sub = '00000000-0000-4000-8000-0000000000a1';
SET request.jwt.claim.is_anonymous = 'true';
SET ROLE authenticated;
DO $$ BEGIN
  IF pg_temp.cnt('select count(*) from public.ai_intents') <> 0 THEN RAISE EXCEPTION 'FAIL: session anonyme lit ai_intents'; END IF;
END $$;
RESET ROLE;
RESET request.jwt.claim.is_anonymous;

-- Purge
UPDATE public.ai_sessions SET expires_at = now() - interval '1 minute';
DO $$ BEGIN
  IF private.ai_purge_sessions() <> 1 THEN RAISE EXCEPTION 'FAIL: purge'; END IF;
END $$;
SET ROLE authenticated;
SELECT pg_temp.must_fail('select private.ai_purge_sessions()','purge appelable par le public');
RESET ROLE;

DROP TABLE public.ai_utterances, public.ai_eval_utterances, public.ai_sessions, public.ai_turn_metrics, public.ai_provider_configs, public.ai_intents;
DROP FUNCTION private.ai_eval_test_lock();
DROP FUNCTION private.ai_purge_sessions();
DROP FUNCTION private.my_commune(); DROP FUNCTION private.my_role();
DROP TABLE public.profiles, public.communes;
DROP FUNCTION auth.jwt(); DROP FUNCTION auth.uid();
SELECT 'PASS: tables ai_* — RLS, isolation commune, anonymes, secrets, purge' AS result;
SQL
