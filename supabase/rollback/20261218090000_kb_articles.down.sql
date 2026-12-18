-- Retour arrière de 20261218090000_kb_articles.sql.
-- Refusé s'il existe du contenu : on ne détruit jamais des fiches validées par un humain.
BEGIN;
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM public.kb_articles) THEN
    RAISE EXCEPTION 'kb: retour arrière refusé, la base de connaissances contient des fiches (exportez puis videz-les explicitement)';
  END IF;
END $$;
DROP FUNCTION IF EXISTS public.kb_search(uuid, text, text, integer);
DROP FUNCTION IF EXISTS public.kb_archive(uuid);
DROP FUNCTION IF EXISTS public.kb_publish(uuid);
DROP FUNCTION IF EXISTS public.kb_validate(uuid, text, text);
DROP FUNCTION IF EXISTS public.kb_submit(uuid);
DROP FUNCTION IF EXISTS public.kb_save_draft(uuid, text, text, text, text, jsonb, date, date, text);
ALTER TABLE IF EXISTS public.kb_articles DROP CONSTRAINT IF EXISTS kb_articles_published_version_fk;
DROP TABLE IF EXISTS public.kb_validations;
DROP TABLE IF EXISTS public.kb_versions;
DROP TABLE IF EXISTS public.kb_articles;
DROP FUNCTION IF EXISTS private.kb_validations_immutable();
DROP FUNCTION IF EXISTS private.kb_versions_guard();
DROP FUNCTION IF EXISTS private.kb_actor_commune();
-- Les extensions pg_trgm et unaccent sont conservées (utilisées par le Lexicon).
COMMIT;
