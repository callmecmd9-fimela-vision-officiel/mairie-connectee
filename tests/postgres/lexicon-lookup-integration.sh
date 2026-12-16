#!/usr/bin/env bash
set -euo pipefail

# MAIRIE LEXICON — migration 3 (normalisation, index lex_lookup, recherche). Base jetable : aucun accès à la production.
cd "$(dirname "$0")/../.."
DB=lexicon_lookup_test
export PGOPTIONS="-c client_min_messages=warning"
run() { psql -X -q -v ON_ERROR_STOP=1 -d "$DB" "$@"; }
psql -X -q -v ON_ERROR_STOP=1 -c "DROP DATABASE IF EXISTS $DB" \
  -c "CREATE DATABASE $DB TEMPLATE template0 ENCODING 'UTF8' LC_COLLATE 'C.UTF-8' LC_CTYPE 'C.UTF-8'"
trap 'psql -X -q -c "DROP DATABASE IF EXISTS $DB"' EXIT

run <<'SQL'
DO $r$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END $r$;
-- Serveur partagé : le rôle peut préexister sans BYPASSRLS (autre test). Comme sur Supabase, il doit contourner la RLS.
ALTER ROLE service_role BYPASSRLS;
CREATE SCHEMA auth; CREATE SCHEMA private; CREATE SCHEMA extensions;
GRANT USAGE ON SCHEMA extensions TO anon, authenticated, service_role;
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
CREATE TABLE public.demarches (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), titre text);
CREATE TABLE public.services (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), nom text);
INSERT INTO public.communes VALUES ('aaaaaaaa-0000-4000-8000-000000000000','fimela'),
                                   ('bbbbbbbb-0000-4000-8000-000000000000','autre');
SQL
run -f supabase/baseline/lexicon_v1_as_deployed.sql >/dev/null
run -c "ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO anon, authenticated, service_role"
run -f supabase/migrations/20261216090000_lexicon_variant_kind_inflected.sql
run -f supabase/migrations/20261216090100_lexicon_scope_model.sql
up() { run -f supabase/migrations/20261217010000_lexicon_lookup_search.sql >/dev/null; }
down() { run -f supabase/rollback/20261217010000_lexicon_lookup_search.down.sql; }
up; up; echo "PASS: montée, rejouée sans erreur"
# Jeu d'essai : on suspend seulement les gardes éditoriales (la publication réelle passe par lex_publish, migration 2).
run <<'SQL'
DO $g$ DECLARE r record; BEGIN
  FOR r IN SELECT c.relname, t.tgname FROM pg_trigger t JOIN pg_class c ON c.oid = t.tgrelid
           WHERE NOT t.tgisinternal AND c.relname LIKE 'lex\_%' AND t.tgname LIKE '%guard%' AND t.tgname NOT LIKE 'lex_user_roles%' LOOP
    EXECUTE format('ALTER TABLE public.%I DISABLE TRIGGER %I', r.relname, r.tgname);
  END LOOP;
END $g$;
SQL

run <<'SQL'
INSERT INTO public.lex_languages (code, name) VALUES ('wo','Wolof') ON CONFLICT DO NOTHING;
INSERT INTO public.lex_languages (code, name) VALUES ('fr','Français') ON CONFLICT DO NOTHING;
INSERT INTO public.profiles (id, commune_id) VALUES
 ('a0000000-0000-4000-8000-000000000001','aaaaaaaa-0000-4000-8000-000000000000'),
 ('a0000000-0000-4000-8000-000000000003','aaaaaaaa-0000-4000-8000-000000000000'),
 ('b0000000-0000-4000-8000-000000000001','bbbbbbbb-0000-4000-8000-000000000000');
INSERT INTO public.lex_user_roles (commune_id, user_id, role) VALUES
 ('aaaaaaaa-0000-4000-8000-000000000000','a0000000-0000-4000-8000-000000000001','lex_contributor'),
 ('bbbbbbbb-0000-4000-8000-000000000000','b0000000-0000-4000-8000-000000000001','lex_contributor');
-- e1 global public « bëgg » ; e2 communale A (visibilité commune) « xam » ; e3 communale B « dëkk » ; e4 global brouillon.
INSERT INTO public.lex_entries (id, commune_id, scope, language_code, lemma, status, visibility, published_at) VALUES
 ('e0000000-0000-4000-8000-000000000001',NULL,'global','wo','bëgg','published','public',now()),
 ('e0000000-0000-4000-8000-000000000002','aaaaaaaa-0000-4000-8000-000000000000','commune','wo','xam','published','commune',now()),
 ('e0000000-0000-4000-8000-000000000003','bbbbbbbb-0000-4000-8000-000000000000','commune','wo','dëkk','published','commune',now()),
 ('e0000000-0000-4000-8000-000000000004',NULL,'global','wo','jàmm','draft','public',NULL);
INSERT INTO public.lex_senses (id, entry_id, definition) VALUES
 ('50000000-0000-4000-8000-000000000001','e0000000-0000-4000-8000-000000000001','vouloir');
INSERT INTO public.lex_variants (commune_id, entry_id, variant, status) VALUES
 (NULL,'e0000000-0000-4000-8000-000000000001','Begg','validated'),
 (NULL,'e0000000-0000-4000-8000-000000000001','bëg-bëg','rejected');
INSERT INTO public.lex_translations (commune_id, source_sense_id, target_language_code, target_text, status) VALUES
 (NULL,'50000000-0000-4000-8000-000000000001','fr','vouloir','validated'),
 (NULL,'50000000-0000-4000-8000-000000000001','fr','brouillon-fr','proposed');

CREATE SCHEMA t;
CREATE TABLE t.result (ok boolean, name text, got text);
CREATE PROCEDURE t.check(p_name text, p_who text, p_sql text, p_expected text)
LANGUAGE plpgsql AS $p$
DECLARE v text; v_sub text;
BEGIN
  v_sub := CASE p_who WHEN 'a' THEN 'a0000000-0000-4000-8000-000000000001'
    WHEN 'a_norole' THEN 'a0000000-0000-4000-8000-000000000003'
    WHEN 'b' THEN 'b0000000-0000-4000-8000-000000000001' ELSE '' END;
  BEGIN
    PERFORM set_config('request.jwt.claim.sub', v_sub, true),
            set_config('role', CASE p_who WHEN 'anon' THEN 'anon' WHEN 'service' THEN 'service_role' ELSE 'authenticated' END, true);
    EXECUTE p_sql INTO v;
    PERFORM set_config('role', 'none', true);
  EXCEPTION WHEN OTHERS THEN v := SQLSTATE;
  END;
  PERFORM set_config('role', 'none', true);
  INSERT INTO t.result VALUES (v IS NOT DISTINCT FROM p_expected, p_name, v);
END $p$;
GRANT USAGE ON SCHEMA t TO anon, authenticated, service_role;
GRANT EXECUTE ON PROCEDURE t.check(text,text,text,text) TO PUBLIC;

-- Normalisation
CALL t.check('normalize : casse, ponctuation, espaces','service',$$SELECT public.lex_normalize('  Ñaata, DËKK!  ')$$,'ñaata dëkk');
CALL t.check('normalize : NFC (e + accent combinant = é)','service',$$SELECT public.lex_normalize('e'||U&'\0301') = 'é'$$,'true');
CALL t.check('normalize : NULL et vide','service',$$SELECT (public.lex_normalize(NULL) IS NULL AND public.lex_normalize(' .,! ') IS NULL)::text$$,'true');
CALL t.check('normalize : conserve ë ñ ŋ','service',$$SELECT public.lex_normalize('bëgg ñaata ŋ')$$,'bëgg ñaata ŋ');
CALL t.check('fold : sans diacritiques (ë ñ é ŋ)','service',$$SELECT public.lex_fold('Sëñ éŋ')$$,'sen en');
-- Index dérivé : publié seulement
CALL t.check('lookup : brouillon absent','service',$$SELECT count(*) FROM public.lex_lookup WHERE entry_id='e0000000-0000-4000-8000-000000000004'$$,'0');
CALL t.check('lookup : e1 = lemme + variante validée + traduction validée (3)','service',$$SELECT count(*) FROM public.lex_lookup WHERE entry_id='e0000000-0000-4000-8000-000000000001'$$,'3');
CALL t.check('lookup : variante rejetée et traduction proposée absentes','service',$$SELECT count(*) FROM public.lex_lookup WHERE surface IN ('bëg-bëg','brouillon-fr')$$,'0');
-- Recherche
CALL t.check('recherche exacte : bëgg -> 1.0','service',$$SELECT score FROM public.lex_lookup_search('aaaaaaaa-0000-4000-8000-000000000000','bëgg','wo') WHERE entry_id='e0000000-0000-4000-8000-000000000001'$$,'1.0');
CALL t.check('recherche sans diacritiques : « begg » trouve bëgg','service',$$SELECT lemma FROM public.lex_lookup_search('aaaaaaaa-0000-4000-8000-000000000000','begg','wo') LIMIT 1$$,'bëgg');
CALL t.check('recherche majuscules : « BËGG »','service',$$SELECT lemma FROM public.lex_lookup_search('aaaaaaaa-0000-4000-8000-000000000000','BËGG') LIMIT 1$$,'bëgg');
CALL t.check('recherche tolérante : « bëg » trouve bëgg (trigrammes)','service',$$SELECT lemma FROM public.lex_lookup_search('aaaaaaaa-0000-4000-8000-000000000000','bëgga','wo') LIMIT 1$$,'bëgg');
CALL t.check('traduction française : « vouloir » -> bëgg','service',$$SELECT lemma FROM public.lex_lookup_search('aaaaaaaa-0000-4000-8000-000000000000','vouloir','fr') LIMIT 1$$,'bëgg');
CALL t.check('filtre de langue : « vouloir » en wo = rien','service',$$SELECT count(*) FROM public.lex_lookup_search('aaaaaaaa-0000-4000-8000-000000000000','vouloir','wo')$$,'0');
CALL t.check('requête vide ou NULL = aucun résultat','service',$$SELECT count(*) FROM public.lex_lookup_search('aaaaaaaa-0000-4000-8000-000000000000','  ')$$,'0');
CALL t.check('limite bornée à 50','service',$$SELECT count(*) <= 50 FROM public.lex_lookup_search('aaaaaaaa-0000-4000-8000-000000000000','bëgg','wo',9999)$$,'true');
-- Isolation inter-communes, y compris pour le service_role (qui contourne la RLS)
CALL t.check('service : A voit sa commune (xam)','service',$$SELECT count(*) FROM public.lex_lookup_search('aaaaaaaa-0000-4000-8000-000000000000','xam')$$,'1');
CALL t.check('service : A ne voit pas dëkk de B','service',$$SELECT count(*) FROM public.lex_lookup_search('aaaaaaaa-0000-4000-8000-000000000000','dëkk')$$,'0');
CALL t.check('service : B ne voit pas xam de A','service',$$SELECT count(*) FROM public.lex_lookup_search('bbbbbbbb-0000-4000-8000-000000000000','xam')$$,'0');
CALL t.check('service : B voit le fonds global','service',$$SELECT count(*) FROM public.lex_lookup_search('bbbbbbbb-0000-4000-8000-000000000000','bëgg','wo')$$,'1');
-- RLS
CALL t.check('anonyme : lecture de lex_lookup refusée','anon',$$SELECT count(*) FROM public.lex_lookup$$,'42501');
CALL t.check('anonyme : lex_lookup_search refusée','anon',$$SELECT count(*) FROM public.lex_lookup_search('aaaaaaaa-0000-4000-8000-000000000000','xam')$$,'42501');
CALL t.check('anonyme : lex_rebuild_lookup refusée','anon',$$SELECT public.lex_rebuild_lookup('e0000000-0000-4000-8000-000000000001')$$,'42501');
CALL t.check('connecté : lex_rebuild_lookup refusée','a',$$SELECT public.lex_rebuild_lookup('e0000000-0000-4000-8000-000000000001')$$,'42501');
CALL t.check('connecté : écriture directe dans lex_lookup refusée','a',$$INSERT INTO public.lex_lookup (entry_id, scope, visibility, entry_language, surface_language, surface, norm, folded, source_kind) VALUES ('e0000000-0000-4000-8000-000000000001','global','public','wo','wo','x','x','x','lemma')$$,'42501');
CALL t.check('A (rôle) : voit public + sa commune, pas B','a',$$SELECT count(*) FROM public.lex_lookup WHERE entry_id IN ('e0000000-0000-4000-8000-000000000001','e0000000-0000-4000-8000-000000000002','e0000000-0000-4000-8000-000000000003')$$,'4');
CALL t.check('B (rôle) : ne voit pas xam de A','b',$$SELECT count(*) FROM public.lex_lookup WHERE surface = 'xam'$$,'0');
CALL t.check('sans rôle : voit le public mais pas la commune','a_norole',$$SELECT count(*) FROM public.lex_lookup WHERE entry_id IN ('e0000000-0000-4000-8000-000000000001','e0000000-0000-4000-8000-000000000002')$$,'3');
CALL t.check('A : recherche via RLS ne fuit pas dëkk','a',$$SELECT count(*) FROM public.lex_lookup_search('aaaaaaaa-0000-4000-8000-000000000000','dëkk')$$,'0');
SQL

# Cycle de vie : l'index suit les données sources (déclencheurs).
run <<'SQL'
UPDATE public.lex_entries SET status='published', published_at=now() WHERE id='e0000000-0000-4000-8000-000000000004';
CALL t.check('publication : jàmm apparaît','service',$$SELECT count(*) FROM public.lex_lookup WHERE surface='jàmm'$$,'1');
UPDATE public.lex_variants SET status='rejected' WHERE variant='Begg';
CALL t.check('variante rejetée : retirée de l''index','service',$$SELECT count(*) FROM public.lex_lookup WHERE surface='Begg'$$,'0');
UPDATE public.lex_variants SET status='validated' WHERE variant='Begg';
CALL t.check('variante revalidée : de retour','service',$$SELECT count(*) FROM public.lex_lookup WHERE surface='Begg'$$,'1');
UPDATE public.lex_translations SET status='validated' WHERE target_text='brouillon-fr';
CALL t.check('traduction validée : ajoutée','service',$$SELECT count(*) FROM public.lex_lookup WHERE surface='brouillon-fr'$$,'1');
UPDATE public.lex_entries SET archived_at=now() WHERE id='e0000000-0000-4000-8000-000000000004';
CALL t.check('archivage : jàmm retiré','service',$$SELECT count(*) FROM public.lex_lookup WHERE entry_id='e0000000-0000-4000-8000-000000000004'$$,'0');
UPDATE public.lex_entries SET lemma='bëgg-bi' WHERE id='e0000000-0000-4000-8000-000000000001';
CALL t.check('changement de lemme : index mis à jour','service',$$SELECT count(*) FROM public.lex_lookup WHERE surface='bëgg-bi'$$,'1');
DELETE FROM public.lex_entries WHERE id='e0000000-0000-4000-8000-000000000003';
CALL t.check('suppression : lignes d''index supprimées en cascade','service',$$SELECT count(*) FROM public.lex_lookup WHERE entry_id='e0000000-0000-4000-8000-000000000003'$$,'0');
CALL t.check('reconstruction complète cohérente','service',$$SELECT (public.lex_rebuild_all_lookup() = (SELECT count(*) FROM public.lex_lookup))::text$$,'true');
SQL
run -At -c "SELECT CASE WHEN ok THEN 'PASS: ' ELSE 'FAIL: ' END || name || CASE WHEN ok THEN '' ELSE ' (obtenu ' || coalesce(got,'NULL') || ')' END FROM t.result ORDER BY ok, name"
if [ "$(run -At -c 'SELECT count(*) FROM t.result WHERE NOT ok')" != "0" ]; then echo "ASSERTION_FAILED: au moins un contrôle a échoué"; exit 1; fi

# Retour arrière : les données sources sont intactes, l'index disparaît, la remontée reconstruit l'index.
SRC=$(run -At -c "SELECT (SELECT count(*) FROM public.lex_entries)||'/'||(SELECT count(*) FROM public.lex_variants)||'/'||(SELECT count(*) FROM public.lex_translations)")
down; echo "PASS: descente"
[ "$(run -At -c "SELECT to_regclass('public.lex_lookup') IS NULL AND to_regprocedure('public.lex_lookup_search(uuid,text,text,integer)') IS NULL")" = "t" ] || { echo "ASSERTION_FAILED: objets restants"; exit 1; }
[ "$(run -At -c "SELECT (SELECT count(*) FROM public.lex_entries)||'/'||(SELECT count(*) FROM public.lex_variants)||'/'||(SELECT count(*) FROM public.lex_translations)")" = "$SRC" ] || { echo "ASSERTION_FAILED: données sources modifiées par la descente"; exit 1; }
echo "PASS: données sources intactes après descente"
up; [ "$(run -At -c 'SELECT count(*) > 0 FROM public.lex_lookup')" = "t" ] || { echo "ASSERTION_FAILED: index non reconstruit"; exit 1; }
echo "PASS: remontée, index reconstruit"
