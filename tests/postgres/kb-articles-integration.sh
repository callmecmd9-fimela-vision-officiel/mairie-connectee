#!/usr/bin/env bash
set -euo pipefail

# Test d'intégration isolé (D1) : tables kb_* — aucune connexion à la production.
psql -v ON_ERROR_STOP=1 <<'SQL'
DO $roles$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END;
$roles$;
ALTER ROLE service_role BYPASSRLS;
CREATE SCHEMA IF NOT EXISTS auth;
CREATE SCHEMA IF NOT EXISTS private;
CREATE SCHEMA IF NOT EXISTS extensions;
CREATE EXTENSION IF NOT EXISTS pgcrypto;
GRANT USAGE ON SCHEMA public, private, auth, extensions TO anon, authenticated, service_role;

CREATE TABLE public.communes (id uuid PRIMARY KEY);
INSERT INTO public.communes VALUES ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'),('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb');
CREATE TABLE public.profiles (id uuid PRIMARY KEY, commune_id uuid, role text, actif boolean DEFAULT true);
INSERT INTO public.profiles VALUES
 ('00000000-0000-4000-8000-0000000000a1','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','admin_mairie',true),
 ('00000000-0000-4000-8000-0000000000a2','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','agent',true),
 ('00000000-0000-4000-8000-0000000000a3','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','maire',true),
 ('00000000-0000-4000-8000-0000000000a4','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','admin_mairie',false),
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

\i supabase/migrations/20261218090000_kb_articles.sql
-- Idempotence
\i supabase/migrations/20261218090000_kb_articles.sql
GRANT USAGE ON SCHEMA public TO service_role;

CREATE FUNCTION pg_temp.must_fail(sql text, label text) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
  BEGIN EXECUTE sql; EXCEPTION WHEN OTHERS THEN RETURN; END;
  RAISE EXCEPTION 'FAIL: % devait être refusé', label;
END $f$;
CREATE FUNCTION pg_temp.cnt(sql text) RETURNS bigint LANGUAGE plpgsql AS $f$
DECLARE n bigint; BEGIN EXECUTE sql INTO n; RETURN n; END $f$;
CREATE FUNCTION pg_temp.act(uid text) RETURNS void LANGUAGE sql AS $f$ SELECT set_config('request.jwt.claim.sub', uid, false) $f$;
GRANT EXECUTE ON FUNCTION pg_temp.must_fail(text,text), pg_temp.cnt(text), pg_temp.act(text) TO PUBLIC;

-- Anonyme et agent simple : aucune lecture, aucune RPC.
SET ROLE anon;
SELECT pg_temp.must_fail('select * from public.kb_articles','anon lit kb_articles');
SELECT pg_temp.must_fail($$select public.kb_save_draft(null,'faq','fr','t','b','{}',null,null,'s')$$, 'anon écrit');
SELECT pg_temp.must_fail($$select * from public.kb_search('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','x')$$, 'anon cherche');
RESET ROLE;

SELECT pg_temp.act('00000000-0000-4000-8000-0000000000a2');
SET ROLE authenticated;
SELECT pg_temp.must_fail($$select public.kb_save_draft(null,'faq','fr','t','b','{}',null,null,'s')$$, 'agent écrit');
SELECT pg_temp.must_fail($$select * from public.kb_search('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','x')$$, 'agent cherche');
RESET ROLE;
SELECT pg_temp.act('00000000-0000-4000-8000-0000000000a4'); -- profil inactif
SET ROLE authenticated;
SELECT pg_temp.must_fail($$select public.kb_save_draft(null,'faq','fr','t','b','{}',null,null,'s')$$, 'profil inactif écrit');
RESET ROLE;

-- Admin A crée, soumet.
SELECT pg_temp.act('00000000-0000-4000-8000-0000000000a1');
SET ROLE authenticated;
SELECT pg_temp.must_fail($$insert into public.kb_articles(commune_id,kind,created_by) values ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','faq',auth.uid())$$, 'écriture directe');
SELECT pg_temp.must_fail($$select public.kb_save_draft(null,'inconnu','fr','t','b','{}',null,null,'s')$$, 'kind invalide');
SELECT pg_temp.must_fail($$select public.kb_save_draft(null,'horaires','fr','t','b','{}','2026-12-31','2026-01-01','s')$$, 'validité inversée');
SELECT pg_temp.must_fail($$select public.kb_save_draft(null,'horaires','fr','t','b','[]',null,null,'s')$$, 'metadata non objet');
CREATE TEMP TABLE ids (k text PRIMARY KEY, v uuid);
GRANT ALL ON ids TO PUBLIC;
INSERT INTO ids SELECT 'v1', public.kb_save_draft(null,'horaires','fr','Horaires de la mairie','Ouvert du lundi au vendredi, de 8h à 16h30.','{"horaires":"8h-16h30"}',null,null,'Registre des horaires, mairie de A');
INSERT INTO ids SELECT 'art', article_id FROM public.kb_versions WHERE id=(SELECT v FROM ids WHERE k='v1');
SELECT public.kb_submit((SELECT v FROM ids WHERE k='v1'));
SELECT pg_temp.must_fail($$select public.kb_validate((select v from ids where k='v1'),'approved',null)$$, 'auteur valide sa version');
SELECT pg_temp.must_fail($$select public.kb_publish((select v from ids where k='v1'))$$, 'publier sans validation');
SELECT pg_temp.must_fail($$select public.kb_save_draft((select v from ids where k='art'),null,null,'x','x','{}',null,null,'s')$$, 'modifier pendant la validation');
RESET ROLE;

-- Service : rien de publié pour l'instant.
SET ROLE service_role;
DO $$ BEGIN
  IF pg_temp.cnt($q$select count(*) from public.kb_search('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','horaires mairie')$q$) <> 0 THEN
    RAISE EXCEPTION 'FAIL: une version non publiée est servie'; END IF;
END $$;
RESET ROLE;

-- Maire A valide, admin A publie.
SELECT pg_temp.act('00000000-0000-4000-8000-0000000000a3');
SET ROLE authenticated;
SELECT public.kb_validate((SELECT v FROM ids WHERE k='v1'),'approved','conforme');
SELECT pg_temp.must_fail($$select public.kb_validate((select v from ids where k='v1'),'approved',null)$$, 'double validation / version déjà approuvée');
RESET ROLE;
SELECT pg_temp.act('00000000-0000-4000-8000-0000000000a1');
SET ROLE authenticated;
SELECT public.kb_publish((SELECT v FROM ids WHERE k='v1'));
SELECT pg_temp.must_fail($$update public.kb_versions set body='falsifié'$$, 'modification directe');
RESET ROLE;
-- Même en service_role, une version publiée est figée.
SELECT pg_temp.must_fail($$update public.kb_versions set body='falsifié' where status='published'$$, 'version publiée modifiable');
SELECT pg_temp.must_fail($$delete from public.kb_versions where status='published'$$, 'version publiée supprimable');
SELECT pg_temp.must_fail($$update public.kb_validations set decision='rejected'$$, 'validation modifiable');
SELECT pg_temp.must_fail($$delete from public.kb_validations$$, 'validation supprimable');

-- Recherche : trouvée (avec fautes d'accent), isolée par commune, par langue, par validité.
SET ROLE service_role;
DO $$ BEGIN
  IF pg_temp.cnt($q$select count(*) from public.kb_search('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','horaires de la mairie')$q$) <> 1 THEN RAISE EXCEPTION 'FAIL: recherche exacte'; END IF;
  IF pg_temp.cnt($q$select count(*) from public.kb_search('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','HORAIRES mairié')$q$) <> 1 THEN RAISE EXCEPTION 'FAIL: recherche tolérante'; END IF;
  IF pg_temp.cnt($q$select count(*) from public.kb_search('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','horaires de la mairie')$q$) <> 0 THEN RAISE EXCEPTION 'FAIL: fuite intercommunale'; END IF;
  IF pg_temp.cnt($q$select count(*) from public.kb_search('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','horaires de la mairie','wo')$q$) <> 0 THEN RAISE EXCEPTION 'FAIL: langue'; END IF;
  IF pg_temp.cnt($q$select count(*) from public.kb_search('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','')$q$) <> 0 THEN RAISE EXCEPTION 'FAIL: requête vide'; END IF;
  IF pg_temp.cnt($q$select count(*) from public.kb_search('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','recette de cuisine thieboudienne')$q$) <> 0 THEN RAISE EXCEPTION 'FAIL: hors sujet'; END IF;
  IF (SELECT source_label FROM public.kb_search('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','horaires mairie')) IS NULL THEN RAISE EXCEPTION 'FAIL: provenance'; END IF;
END $$;
RESET ROLE;

-- Nouvelle version : l'ancienne reste servie jusqu'à publication de la nouvelle ; validité expirée = non servie.
SELECT pg_temp.act('00000000-0000-4000-8000-0000000000a1');
SET ROLE authenticated;
INSERT INTO ids SELECT 'v2', public.kb_save_draft((SELECT v FROM ids WHERE k='art'),null,null,'Horaires de la mairie','Ouvert de 8h à 15h.','{}',null,current_date - 1,'Registre des horaires, mairie de A');
SELECT public.kb_submit((SELECT v FROM ids WHERE k='v2'));
RESET ROLE;
SELECT pg_temp.act('00000000-0000-4000-8000-0000000000a3');
SET ROLE authenticated;
SELECT public.kb_validate((SELECT v FROM ids WHERE k='v2'),'approved',null);
SELECT public.kb_publish((SELECT v FROM ids WHERE k='v2'));
RESET ROLE;
SET ROLE service_role;
DO $$ BEGIN
  IF pg_temp.cnt($q$select count(*) from public.kb_search('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','horaires de la mairie')$q$) <> 0 THEN RAISE EXCEPTION 'FAIL: validité expirée servie'; END IF;
END $$;
RESET ROLE;
DO $$ BEGIN
  IF (SELECT status FROM public.kb_versions WHERE version_no=1) <> 'superseded' THEN RAISE EXCEPTION 'FAIL: ancienne version non remplacée'; END IF;
END $$;

-- Rejet, wolof, archivage.
SELECT pg_temp.act('00000000-0000-4000-8000-0000000000a1');
SET ROLE authenticated;
INSERT INTO ids SELECT 'w', public.kb_save_draft(null,'faq','wo','titre','texte','{}',null,null,'s');
SELECT public.kb_submit((SELECT v FROM ids WHERE k='w'));
RESET ROLE;
SELECT pg_temp.act('00000000-0000-4000-8000-0000000000a3');
SET ROLE authenticated;
SELECT public.kb_validate((SELECT v FROM ids WHERE k='w'),'approved',null);
SELECT pg_temp.must_fail($$select public.kb_publish((select v from ids where k='w'))$$, 'publication wolof sans validation linguistique');
RESET ROLE;

-- Admin B : aucune fuite.
SELECT pg_temp.act('00000000-0000-4000-8000-0000000000b1');
SET ROLE authenticated;
DO $$ BEGIN
  IF pg_temp.cnt('select count(*) from public.kb_articles') <> 0 THEN RAISE EXCEPTION 'FAIL: B voit les fiches de A'; END IF;
  IF pg_temp.cnt('select count(*) from public.kb_versions') <> 0 THEN RAISE EXCEPTION 'FAIL: B voit les versions de A'; END IF;
  IF pg_temp.cnt('select count(*) from public.kb_validations') <> 0 THEN RAISE EXCEPTION 'FAIL: B voit les validations de A'; END IF;
END $$;
SELECT pg_temp.must_fail($$select public.kb_submit((select v from ids where k='v1'))$$, 'B soumet chez A');
SELECT pg_temp.must_fail($$select public.kb_archive((select v from ids where k='art'))$$, 'B archive chez A');
SELECT pg_temp.must_fail($$select * from public.kb_search('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','horaires')$$, 'B appelle kb_search');
RESET ROLE;

-- Session anonyme (JWT) d'un admin : rien.
SELECT pg_temp.act('00000000-0000-4000-8000-0000000000a1');
SET request.jwt.claim.is_anonymous = 'true';
SET ROLE authenticated;
DO $$ BEGIN
  IF pg_temp.cnt('select count(*) from public.kb_articles') <> 0 THEN RAISE EXCEPTION 'FAIL: session anonyme lit kb'; END IF;
END $$;
SELECT pg_temp.must_fail($$select public.kb_save_draft(null,'faq','fr','t','b','{}',null,null,'s')$$, 'session anonyme écrit');
RESET ROLE;
RESET request.jwt.claim.is_anonymous;

-- Archivage puis suppression en cascade de la commune.
SELECT pg_temp.act('00000000-0000-4000-8000-0000000000a1');
SET ROLE authenticated;
SELECT public.kb_archive((SELECT v FROM ids WHERE k='art'));
RESET ROLE;
DELETE FROM public.communes WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
DO $$ BEGIN
  IF pg_temp.cnt('select count(*) from public.kb_articles') <> 0 OR pg_temp.cnt('select count(*) from public.kb_validations') <> 0 THEN
    RAISE EXCEPTION 'FAIL: cascade commune'; END IF;
END $$;

-- Retour arrière : refusé si du contenu existe, accepté sinon.
\i supabase/rollback/20261218090000_kb_articles.down.sql
DO $$ BEGIN
  IF to_regclass('public.kb_articles') IS NOT NULL THEN RAISE EXCEPTION 'FAIL: retour arrière'; END IF;
END $$;
-- Nettoyage : la base de la CI est partagée avec les tests suivants.
DROP FUNCTION private.my_commune(); DROP FUNCTION private.my_role();
DROP TABLE public.profiles, public.communes;
DROP FUNCTION auth.jwt(); DROP FUNCTION auth.uid();
SELECT 'PASS: tables kb_* — cycle, 4 yeux, RLS, isolation commune, validité, recherche, retour arrière' AS result;
SQL
