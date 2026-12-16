-- Retour arrière de 20261217010000_lexicon_lookup_search.sql.
-- lex_lookup est une table dérivée (reconstructible) : aucune donnée source n'est touchée.
-- Les extensions pg_trgm et unaccent sont conservées (peuvent servir ailleurs).
BEGIN;
DROP TRIGGER IF EXISTS lex_entries_lookup_refresh ON public.lex_entries;
DROP TRIGGER IF EXISTS lex_variants_lookup_refresh ON public.lex_variants;
DROP TRIGGER IF EXISTS lex_translations_lookup_refresh ON public.lex_translations;
DROP FUNCTION IF EXISTS public.lex_lookup_search(uuid, text, text, integer);
DROP FUNCTION IF EXISTS public.lex_rebuild_all_lookup();
DROP FUNCTION IF EXISTS public.lex_rebuild_lookup(uuid);
DROP FUNCTION IF EXISTS private.lex_lookup_after_entry();
DROP FUNCTION IF EXISTS private.lex_lookup_after_variant();
DROP FUNCTION IF EXISTS private.lex_lookup_after_translation();
DROP TABLE IF EXISTS public.lex_lookup;
DROP INDEX IF EXISTS public.demarches_titre_fold_trgm_idx;
DROP INDEX IF EXISTS public.services_nom_fold_trgm_idx;
DROP FUNCTION IF EXISTS public.lex_fold(text);
DROP FUNCTION IF EXISTS public.lex_normalize(text);
COMMIT;
