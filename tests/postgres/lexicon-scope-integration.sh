#!/usr/bin/env bash
set -euo pipefail

# MAIRIE LEXICON — migration 1 (portée globale et communale). Base jetable : aucun accès à la production.
# Montée (deux fois : rejouable), descente comparée au catalogue d'origine, remontée, puis isolation.
# Ne couvre PAS la gouvernance (F1 à F6) : migration 2.
cd "$(dirname "$0")/../.."
DB=lexicon_scope_test
TMP=$(mktemp -d)
export PGOPTIONS="-c client_min_messages=warning"
run() { psql -X -q -v ON_ERROR_STOP=1 -d "$DB" "$@"; }
psql -X -q -v ON_ERROR_STOP=1 -c "DROP DATABASE IF EXISTS $DB" -c "CREATE DATABASE $DB"
trap 'rm -rf "$TMP"; psql -X -q -c "DROP DATABASE IF EXISTS $DB"' EXIT

run <<'SQL'
DO $r$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END $r$;
CREATE SCHEMA auth;
CREATE SCHEMA private;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS
  $$ SELECT NULLIF(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
CREATE FUNCTION auth.jwt() RETURNS jsonb LANGUAGE sql STABLE AS $$
  SELECT jsonb_build_object('sub', auth.uid(),
    'aal', coalesce(NULLIF(current_setting('request.jwt.claim.aal', true), ''), 'aal2'),
    'is_anonymous', coalesce(NULLIF(current_setting('request.jwt.claim.is_anonymous', true), ''), 'false')::boolean) $$;
GRANT USAGE ON SCHEMA auth, public TO anon, authenticated, service_role;
CREATE TABLE public.communes (id uuid PRIMARY KEY, slug text NOT NULL UNIQUE);
CREATE TABLE public.profiles (id uuid PRIMARY KEY, commune_id uuid REFERENCES public.communes(id),
  actif boolean NOT NULL DEFAULT true, nom text, role text, service text);
INSERT INTO public.communes VALUES ('aaaaaaaa-0000-4000-8000-000000000000','fimela'),
                                   ('bbbbbbbb-0000-4000-8000-000000000000','autre');
SQL
run -f supabase/baseline/lexicon_v1_as_deployed.sql >/dev/null
# Comme sur Supabase : les nouveaux objets reçoivent tous les droits par défaut, à la migration de les retirer.
run -c "ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO anon, authenticated, service_role"

snapshot() {
  run -At <<'SQL'
SELECT 'col', table_name, column_name, udt_name, is_nullable, column_default FROM information_schema.columns WHERE table_schema='public' ORDER BY 2,3;
SELECT 'con', conrelid::regclass, conname, pg_get_constraintdef(oid) FROM pg_constraint WHERE connamespace='public'::regnamespace ORDER BY 2::text,3;
SELECT 'pol', tablename, policyname, permissive, roles, cmd, qual, with_check FROM pg_policies WHERE schemaname='public' ORDER BY 2,3;
SELECT 'fun', proname, prosrc, proconfig, prosecdef FROM pg_proc WHERE pronamespace='public'::regnamespace ORDER BY 2;
SELECT 'trg', tgrelid::regclass, tgname, pg_get_triggerdef(oid) FROM pg_trigger WHERE NOT tgisinternal ORDER BY 2::text,3;
SELECT 'idx', indexname, indexdef FROM pg_indexes WHERE schemaname='public' ORDER BY 2;
SELECT 'acl', table_name, grantee, privilege_type FROM information_schema.role_table_grants WHERE table_schema='public' ORDER BY 2,3,4;
SQL
}
up() {
  run -f supabase/migrations/20261216090000_lexicon_variant_kind_inflected.sql
  run -f supabase/migrations/20261216090100_lexicon_scope_model.sql
}
down() { run -f supabase/rollback/20261216090100_lexicon_scope_model.down.sql; }

snapshot > "$TMP/avant"
up; up 2>/dev/null; echo "PASS: montée, rejouée sans erreur"
down
snapshot > "$TMP/apres"
diff "$TMP/avant" "$TMP/apres" || { echo "ASSERTION_FAILED: la descente ne restaure pas le catalogue"; exit 1; }
echo "PASS: descente, catalogue identique à l'origine"
up; echo "PASS: remontée"
run -c "INSERT INTO public.lex_localities (commune_id, name) VALUES ('bbbbbbbb-0000-4000-8000-000000000000','ajoutée à la main')"
if down >/dev/null 2>&1; then echo "ASSERTION_FAILED: descente acceptée malgré une localité ajoutée"; exit 1; fi
run -c "DELETE FROM public.lex_localities WHERE name = 'ajoutée à la main'"
echo "PASS: descente refusée pour une localité ajoutée"

run <<'SQL'
-- Jeu d'essai. Les triggers sont suspendus pour semer du publié (la publication réelle viendra en migration 2).
SET session_replication_role = replica;
INSERT INTO public.lex_languages (code, name) VALUES ('wo','Wolof');
INSERT INTO public.profiles (id, commune_id) VALUES
 ('a0000000-0000-4000-8000-000000000001','aaaaaaaa-0000-4000-8000-000000000000'), -- A contributeur
 ('a0000000-0000-4000-8000-000000000002','aaaaaaaa-0000-4000-8000-000000000000'), -- A gestionnaire
 ('a0000000-0000-4000-8000-000000000003','aaaaaaaa-0000-4000-8000-000000000000'), -- A sans rôle
 ('b0000000-0000-4000-8000-000000000001','bbbbbbbb-0000-4000-8000-000000000000'); -- B contributeur
INSERT INTO public.lex_user_roles (commune_id, user_id, role)
SELECT p.commune_id, p.id, v.role FROM public.profiles p JOIN (VALUES
 ('a0000000-0000-4000-8000-000000000001'::uuid,'lex_contributor'),
 ('a0000000-0000-4000-8000-000000000002','lex_manager'),
 ('b0000000-0000-4000-8000-000000000001','lex_contributor')) v(id, role) ON v.id = p.id;
-- e1 global public, e2 global « commune », e3 global brouillon, e4 communale A publiée
INSERT INTO public.lex_entries (id, commune_id, scope, language_code, lemma, status, visibility, published_at) VALUES
 ('e0000000-0000-4000-8000-000000000001',NULL,'global','wo','glob-pub','published','public',now()),
 ('e0000000-0000-4000-8000-000000000002',NULL,'global','wo','glob-com','published','commune',now()),
 ('e0000000-0000-4000-8000-000000000003',NULL,'global','wo','glob-draft','draft','public',NULL),
 ('e0000000-0000-4000-8000-000000000004','aaaaaaaa-0000-4000-8000-000000000000','commune','wo','glob-a','published','commune',now());
INSERT INTO public.lex_senses (id, entry_id, definition) VALUES
 ('50000000-0000-4000-8000-000000000001','e0000000-0000-4000-8000-000000000001','essai');
INSERT INTO public.lex_variants (commune_id, entry_id, variant, status) VALUES
 (NULL,'e0000000-0000-4000-8000-000000000001','var-fonds','validated'),
 ('aaaaaaaa-0000-4000-8000-000000000000','e0000000-0000-4000-8000-000000000001','var-locale-a','validated');
INSERT INTO public.lex_sources (id, commune_id, title) VALUES
 ('c0000000-0000-4000-8000-000000000001','aaaaaaaa-0000-4000-8000-000000000000','source A');
INSERT INTO public.lex_localities (id, commune_id, name) VALUES
 ('10000000-0000-4000-8000-000000000001','aaaaaaaa-0000-4000-8000-000000000000','localité A');
SET session_replication_role = origin;

CREATE SCHEMA t;
CREATE TABLE t.result (ok boolean, name text, got text);
-- Exécute p_sql sous un rôle et un utilisateur ; compare la valeur obtenue, ou le SQLSTATE de l'erreur.
CREATE PROCEDURE t.check(p_name text, p_who text, p_sql text, p_expected text, p_aal text DEFAULT 'aal2')
LANGUAGE plpgsql AS $p$
DECLARE v text; v_sub text;
BEGIN
  v_sub := CASE p_who WHEN 'a' THEN 'a0000000-0000-4000-8000-000000000001'
    WHEN 'a_mgr' THEN 'a0000000-0000-4000-8000-000000000002'
    WHEN 'a_norole' THEN 'a0000000-0000-4000-8000-000000000003'
    WHEN 'b' THEN 'b0000000-0000-4000-8000-000000000001' ELSE '' END;
  BEGIN
    PERFORM set_config('request.jwt.claim.sub', v_sub, true), set_config('request.jwt.claim.aal', p_aal, true),
            set_config('role', CASE WHEN p_who = 'anon' THEN 'anon' ELSE 'authenticated' END, true);
    EXECUTE p_sql INTO v;
    PERFORM set_config('role', 'none', true);
  EXCEPTION WHEN OTHERS THEN v := SQLSTATE;
  END;
  PERFORM set_config('role', 'none', true);
  INSERT INTO t.result VALUES (v IS NOT DISTINCT FROM p_expected, p_name, v);
END $p$;

CALL t.check('16 localités semées pour Fimela (plus 1 d''essai)','a','SELECT count(*) FROM public.lex_localities','17');
CALL t.check('aucune localité de Fimela visible par B','b','SELECT count(*) FROM public.lex_localities','0');
CALL t.check('contributeur : validated_by ignoré','a',$$INSERT INTO public.lex_orthographic_rules (commune_id, language_code, pattern, replacement, created_by, validated_by) VALUES ('aaaaaaaa-0000-4000-8000-000000000000','wo','rv','x','a0000000-0000-4000-8000-000000000001','a0000000-0000-4000-8000-000000000002') RETURNING coalesce(validated_by::text,'vide')$$,'vide');
CALL t.check('contributeur : created_by non modifiable','a',$$UPDATE public.lex_orthographic_rules SET created_by='a0000000-0000-4000-8000-000000000002' WHERE pattern='rv' RETURNING created_by$$,'a0000000-0000-4000-8000-000000000001');
CALL t.check('gestionnaire : validation signée par la base','a_mgr',$$UPDATE public.lex_orthographic_rules SET status='validated', validated_by=NULL WHERE pattern='rv' RETURNING validated_by$$,'a0000000-0000-4000-8000-000000000002');
CALL t.check('contributeur : ne dévalide pas','a',$$WITH u AS (UPDATE public.lex_orthographic_rules SET status='draft' WHERE pattern='rv' RETURNING 1) SELECT count(*) FROM u$$,'0');
CALL t.check('contributeur : ne supprime pas le validé','a',$$WITH d AS (DELETE FROM public.lex_orthographic_rules WHERE pattern='rv' RETURNING 1) SELECT count(*) FROM d$$,'0');
CALL t.check('gestionnaire : supprime le validé','a_mgr',$$WITH d AS (DELETE FROM public.lex_orthographic_rules WHERE pattern='rv' RETURNING 1) SELECT count(*) FROM d$$,'1');

CALL t.check('anon lit le global public seulement','anon','SELECT string_agg(lemma, '','' ORDER BY lemma) FROM public.lex_entries','glob-pub');
CALL t.check('B lit le global publié, rien de A ni les brouillons','b','SELECT string_agg(lemma, '','' ORDER BY lemma) FROM public.lex_entries','glob-com,glob-pub');
CALL t.check('B en aal1 lit le fonds commun','b','SELECT count(*) FROM public.lex_entries','2','aal1');
CALL t.check('compte sans rôle : global public seulement','a_norole','SELECT count(*) FROM public.lex_entries','1');
CALL t.check('B lit le sens du global','b','SELECT count(*) FROM public.lex_senses','1');
CALL t.check('A voit la variante du fonds et la sienne','a','SELECT count(*) FROM public.lex_variants','2');
CALL t.check('B ne voit pas la surcouche de A','b','SELECT string_agg(variant, '','') FROM public.lex_variants','var-fonds');
CALL t.check('anon ne voit pas la surcouche de A','anon','SELECT string_agg(variant, '','') FROM public.lex_variants','var-fonds');

CALL t.check('portée : global avec commune refusé','a',$q$WITH x AS (INSERT INTO public.lex_entries (commune_id, scope, language_code, lemma, created_by) VALUES ('aaaaaaaa-0000-4000-8000-000000000000','global','wo','x',auth.uid()) RETURNING 1) SELECT count(*) FROM x$q$,'23514');
CALL t.check('client : communal sans commune refusé par la RLS','a',$q$WITH x AS (INSERT INTO public.lex_entries (scope, language_code, lemma, created_by) VALUES ('commune','wo','x',auth.uid()) RETURNING 1) SELECT count(*) FROM x$q$,'42501');
DO $c$ BEGIN
  INSERT INTO public.lex_entries (scope, language_code, lemma) VALUES ('commune','wo','x');
  INSERT INTO t.result VALUES (false, 'contrainte : communal sans commune refusé', 'accepté');
EXCEPTION WHEN check_violation THEN INSERT INTO t.result VALUES (true, 'contrainte : communal sans commune refusé', '23514');
END $c$;
CALL t.check('gestionnaire : écriture globale refusée','a_mgr',$q$WITH x AS (INSERT INTO public.lex_entries (scope, language_code, lemma, created_by) VALUES ('global','wo','x',auth.uid()) RETURNING 1) SELECT count(*) FROM x$q$,'42501');
CALL t.check('contributeur : variante du fonds commun refusée','a',$q$WITH x AS (INSERT INTO public.lex_variants (entry_id, variant) VALUES ('e0000000-0000-4000-8000-000000000001','x') RETURNING 1) SELECT count(*) FROM x$q$,'42501');
CALL t.check('contributeur : surcouche sur global publié acceptée','b',$q$WITH x AS (INSERT INTO public.lex_variants (commune_id, entry_id, variant, variant_kind) VALUES ('bbbbbbbb-0000-4000-8000-000000000000','e0000000-0000-4000-8000-000000000001','var-b','inflected') RETURNING 1) SELECT count(*) FROM x$q$,'1');
CALL t.check('surcouche sur global brouillon refusée','b',$q$WITH x AS (INSERT INTO public.lex_variants (commune_id, entry_id, variant) VALUES ('bbbbbbbb-0000-4000-8000-000000000000','e0000000-0000-4000-8000-000000000003','x') RETURNING 1) SELECT count(*) FROM x$q$,'23514');
CALL t.check('B ne rattache rien à une entrée de A','b',$q$WITH x AS (INSERT INTO public.lex_variants (commune_id, entry_id, variant) VALUES ('bbbbbbbb-0000-4000-8000-000000000000','e0000000-0000-4000-8000-000000000004','x') RETURNING 1) SELECT count(*) FROM x$q$,'23514');
CALL t.check('localité d''une autre commune refusée','b',$q$WITH x AS (INSERT INTO public.lex_variants (commune_id, entry_id, variant, locality_id) VALUES ('bbbbbbbb-0000-4000-8000-000000000000','e0000000-0000-4000-8000-000000000001','x','10000000-0000-4000-8000-000000000001') RETURNING 1) SELECT count(*) FROM x$q$,'23514');
CALL t.check('source d''une autre commune refusée','b',$q$WITH x AS (INSERT INTO public.lex_variants (commune_id, entry_id, variant, source_id) VALUES ('bbbbbbbb-0000-4000-8000-000000000000','e0000000-0000-4000-8000-000000000001','x','c0000000-0000-4000-8000-000000000001') RETURNING 1) SELECT count(*) FROM x$q$,'23514');

CALL t.check('relation communale A sur deux globales publiées','a',$q$WITH x AS (INSERT INTO public.lex_relations (commune_id, entry_id, related_entry_id, relation_type, created_by) VALUES ('aaaaaaaa-0000-4000-8000-000000000000','e0000000-0000-4000-8000-000000000001','e0000000-0000-4000-8000-000000000002','synonym',auth.uid()) RETURNING 1) SELECT count(*) FROM x$q$,'1');
CALL t.check('relation invisible pour B','b','SELECT count(*) FROM public.lex_relations','0');
CALL t.check('relation de B vers une entrée de A refusée','b',$q$WITH x AS (INSERT INTO public.lex_relations (commune_id, entry_id, related_entry_id, relation_type, created_by) VALUES ('bbbbbbbb-0000-4000-8000-000000000000','e0000000-0000-4000-8000-000000000001','e0000000-0000-4000-8000-000000000004','synonym',auth.uid()) RETURNING 1) SELECT count(*) FROM x$q$,'23514');
CALL t.check('relation validée par un simple contributeur refusée','a',$q$WITH x AS (UPDATE public.lex_relations SET status='validated' RETURNING 1) SELECT count(*) FROM x$q$,'42501');
CALL t.check('règle d''écriture communale A','a',$q$WITH x AS (INSERT INTO public.lex_orthographic_rules (commune_id, language_code, pattern, replacement, created_by) VALUES ('aaaaaaaa-0000-4000-8000-000000000000','wo','aa','a',auth.uid()) RETURNING 1) SELECT count(*) FROM x$q$,'1');
CALL t.check('règle invisible pour B','b','SELECT count(*) FROM public.lex_orthographic_rules','0');
CALL t.check('anon : aucune lecture des règles','anon','SELECT count(*) FROM public.lex_orthographic_rules','42501');
CALL t.check('anon : aucune lecture des localités','anon','SELECT count(*) FROM public.lex_localities','42501');
CALL t.check('anon : aucune écriture de relation','anon','WITH x AS (DELETE FROM public.lex_relations RETURNING 1) SELECT count(*) FROM x','42501');
CALL t.check('contributeur : pas d''ajout de localité','a',$q$WITH x AS (INSERT INTO public.lex_localities (commune_id, name) VALUES ('aaaaaaaa-0000-4000-8000-000000000000','x') RETURNING 1) SELECT count(*) FROM x$q$,'42501');
CALL t.check('gestionnaire : ajout de localité','a_mgr',$q$WITH x AS (INSERT INTO public.lex_localities (commune_id, name) VALUES ('aaaaaaaa-0000-4000-8000-000000000000','Essai') RETURNING 1) SELECT count(*) FROM x$q$,'1');
CALL t.check('gestionnaire : pas de suppression de localité','a_mgr','WITH x AS (DELETE FROM public.lex_localities RETURNING 1) SELECT count(*) FROM x','42501');

CALL t.check('recherche : B trouve le global, pas l''entrée de A','b',$q$SELECT string_agg(lemma, ',' ORDER BY lemma) FROM public.lex_search('bbbbbbbb-0000-4000-8000-000000000000','glob')$q$,'glob-com,glob-pub');
CALL t.check('recherche : A trouve aussi la sienne','a',$q$SELECT count(*) FROM public.lex_search('aaaaaaaa-0000-4000-8000-000000000000','glob')$q$,'3');
CALL t.check('recherche : B ne trouve pas par la variante de A','b',$q$SELECT count(*) FROM public.lex_search('bbbbbbbb-0000-4000-8000-000000000000','var-locale-a')$q$,'0');

-- Retrait d'une entrée globale : la commune doit encore pouvoir archiver sa surcouche, pas en ajouter.
SET session_replication_role = replica;
UPDATE public.lex_entries SET status = 'archived' WHERE id = 'e0000000-0000-4000-8000-000000000001';
SET session_replication_role = origin;
CALL t.check('entrée globale retirée : A archive encore sa surcouche','a',$q$WITH x AS (UPDATE public.lex_variants SET status='archived' WHERE variant='var-locale-a' RETURNING 1) SELECT count(*) FROM x$q$,'1');
CALL t.check('entrée globale retirée : A modifie encore sa relation','a',$q$WITH x AS (UPDATE public.lex_relations SET status='archived' RETURNING 1) SELECT count(*) FROM x$q$,'1');
CALL t.check('entrée globale retirée : nouvelle surcouche refusée','a',$q$WITH x AS (INSERT INTO public.lex_variants (commune_id, entry_id, variant) VALUES ('aaaaaaaa-0000-4000-8000-000000000000','e0000000-0000-4000-8000-000000000001','x') RETURNING 1) SELECT count(*) FROM x$q$,'23514');

SELECT CASE WHEN ok THEN 'PASS: ' ELSE 'ASSERTION_FAILED (' || coalesce(got,'NULL') || '): ' END || name FROM t.result;
DO $f$ DECLARE n int; BEGIN
  SELECT count(*) INTO n FROM t.result WHERE ok IS NOT TRUE;
  IF n > 0 THEN RAISE EXCEPTION '% assertion(s) en échec', n; END IF;
END $f$;
SQL

if down 2>"$TMP/err"; then echo "ASSERTION_FAILED: la descente aurait dû refuser de détruire des données"; exit 1; fi
grep -q 'Retour arrière refusé' "$TMP/err" && echo "PASS: descente refusée quand des données dépendent de la migration"
