-- MAIRIE LEXICON — migration 3/5 : lexicon_lookup_search (Cahier §6.4, §11 ; Phase B).
-- Additif : extensions pg_trgm/unaccent, fonctions de normalisation, index dérivé lex_lookup (publié seulement),
-- recherche exacte puis tolérante (trigrammes). Aucune donnée source n'est modifiée.
-- Retour arrière : supabase/rollback/20261217010000_lexicon_lookup_search.down.sql
-- TODO: vérifier avec les locuteurs la pliure des graphèmes wolof (ŋ -> n, ñ -> n, ë -> e) avant exposition citoyenne.
-- TODO: vérifier l'application des règles lex_orthographic_rules (non branchée ici : table vide, colonnes non figées).
-- TODO: index trigramme de kb_articles : à poser en Phase D, à la création de la table.

CREATE EXTENSION IF NOT EXISTS pg_trgm WITH SCHEMA extensions;
CREATE EXTENSION IF NOT EXISTS unaccent WITH SCHEMA extensions;

-- NFC, minuscules, ponctuation remplacée par une espace, espaces réduits. L'orthographe d'origine reste dans lex_entries.
CREATE OR REPLACE FUNCTION public.lex_normalize(p_text text)
RETURNS text LANGUAGE sql IMMUTABLE PARALLEL SAFE SET search_path = ''
AS $$
  SELECT nullif(btrim(regexp_replace(
    lower(normalize(coalesce(p_text, ''), NFC)),
    '[[:space:].,;:!?¿¡"“”«»()\[\]{}/\\|_*+=<>~^%$#@&`´''’‘…–—-]+', ' ', 'g')), '')
$$;

-- Forme pliée : sans diacritiques (saisie sans accents). ŋ n'est pas géré par unaccent : traité à part.
CREATE OR REPLACE FUNCTION public.lex_fold(p_text text)
RETURNS text LANGUAGE sql IMMUTABLE PARALLEL SAFE SET search_path = ''
AS $$
  SELECT translate(extensions.unaccent('extensions.unaccent'::regdictionary, public.lex_normalize(p_text)), 'ŋ', 'n')
$$;

CREATE TABLE IF NOT EXISTS public.lex_lookup (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  entry_id uuid NOT NULL REFERENCES public.lex_entries(id) ON DELETE CASCADE,
  sense_id uuid,
  commune_id uuid REFERENCES public.communes(id) ON DELETE CASCADE,
  scope text NOT NULL,
  visibility text NOT NULL,
  entry_language text NOT NULL,
  surface_language text NOT NULL,
  surface text NOT NULL,
  norm text NOT NULL,
  folded text NOT NULL,
  source_kind text NOT NULL CHECK (source_kind IN ('lemma', 'variant', 'translation')),
  locality_id uuid,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS lex_lookup_entry_idx ON public.lex_lookup (entry_id);
CREATE INDEX IF NOT EXISTS lex_lookup_norm_idx ON public.lex_lookup (norm);
CREATE INDEX IF NOT EXISTS lex_lookup_folded_idx ON public.lex_lookup (folded);
CREATE INDEX IF NOT EXISTS lex_lookup_commune_lang_idx ON public.lex_lookup (commune_id, surface_language);
CREATE INDEX IF NOT EXISTS lex_lookup_folded_trgm_idx ON public.lex_lookup USING gin (folded extensions.gin_trgm_ops);

ALTER TABLE public.lex_lookup ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.lex_lookup FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.lex_lookup TO authenticated;
GRANT ALL ON public.lex_lookup TO service_role;

DROP POLICY IF EXISTS bloque_anonymes_lex_lookup ON public.lex_lookup;
CREATE POLICY bloque_anonymes_lex_lookup ON public.lex_lookup AS RESTRICTIVE FOR ALL TO authenticated
  USING (coalesce(((SELECT auth.jwt()) ->> 'is_anonymous')::boolean, false) = false)
  WITH CHECK (coalesce(((SELECT auth.jwt()) ->> 'is_anonymous')::boolean, false) = false);
-- Même visibilité que lex_entries : public pour tout compte nommé, sinon rôle Lexicon de la commune (ou d'un rôle pour le fonds global).
DROP POLICY IF EXISTS lex_lookup_select ON public.lex_lookup;
CREATE POLICY lex_lookup_select ON public.lex_lookup FOR SELECT TO authenticated
  USING (visibility = 'public'
         OR (CASE WHEN commune_id IS NULL THEN public.lex_has_any_role() ELSE public.lex_has_role(commune_id) END));

-- Reconstruit l'index d'une entrée : uniquement si elle est publiée et non archivée. Seule voie d'écriture dans lex_lookup.
CREATE OR REPLACE FUNCTION public.lex_rebuild_lookup(p_entry_id uuid)
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $f$
DECLARE e public.lex_entries; n integer := 0;
BEGIN
  DELETE FROM public.lex_lookup WHERE entry_id = p_entry_id;
  SELECT * INTO e FROM public.lex_entries WHERE id = p_entry_id;
  IF e.id IS NULL OR e.status <> 'published' OR e.archived_at IS NOT NULL THEN RETURN 0; END IF;

  INSERT INTO public.lex_lookup (entry_id, commune_id, scope, visibility, entry_language, surface_language, surface, norm, folded, source_kind)
  SELECT e.id, e.commune_id, e.scope, e.visibility, e.language_code, e.language_code, e.lemma,
         public.lex_normalize(e.lemma), public.lex_fold(e.lemma), 'lemma'
  WHERE public.lex_normalize(e.lemma) IS NOT NULL;
  GET DIAGNOSTICS n = ROW_COUNT;

  INSERT INTO public.lex_lookup (entry_id, commune_id, scope, visibility, entry_language, surface_language, surface, norm, folded, source_kind, locality_id)
  SELECT e.id, e.commune_id, e.scope, e.visibility, e.language_code, e.language_code, v.variant,
         public.lex_normalize(v.variant), public.lex_fold(v.variant), 'variant', v.locality_id
  FROM public.lex_variants v
  WHERE v.entry_id = e.id AND v.status = 'validated' AND public.lex_normalize(v.variant) IS NOT NULL;

  INSERT INTO public.lex_lookup (entry_id, sense_id, commune_id, scope, visibility, entry_language, surface_language, surface, norm, folded, source_kind)
  SELECT e.id, s.id, e.commune_id, e.scope, e.visibility, e.language_code, t.target_language_code, t.target_text,
         public.lex_normalize(t.target_text), public.lex_fold(t.target_text), 'translation'
  FROM public.lex_senses s JOIN public.lex_translations t ON t.source_sense_id = s.id
  WHERE s.entry_id = e.id AND t.status = 'validated' AND public.lex_normalize(t.target_text) IS NOT NULL;

  SELECT count(*) INTO n FROM public.lex_lookup WHERE entry_id = p_entry_id;
  RETURN n;
END $f$;
REVOKE ALL ON FUNCTION public.lex_rebuild_lookup(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.lex_rebuild_lookup(uuid) TO service_role;

CREATE OR REPLACE FUNCTION public.lex_rebuild_all_lookup()
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $f$
DECLARE r record; n integer := 0;
BEGIN
  DELETE FROM public.lex_lookup;
  FOR r IN SELECT id FROM public.lex_entries WHERE status = 'published' AND archived_at IS NULL LOOP
    n := n + public.lex_rebuild_lookup(r.id);
  END LOOP;
  RETURN n;
END $f$;
REVOKE ALL ON FUNCTION public.lex_rebuild_all_lookup() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.lex_rebuild_all_lookup() TO service_role;

-- Déclencheurs : l'index suit la publication (lex_publish) et tout changement des données sources.
CREATE OR REPLACE FUNCTION private.lex_lookup_after_entry()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $f$ BEGIN PERFORM public.lex_rebuild_lookup(NEW.id); RETURN NULL; END $f$;
CREATE OR REPLACE FUNCTION private.lex_lookup_after_variant()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $f$ BEGIN PERFORM public.lex_rebuild_lookup(coalesce(NEW.entry_id, OLD.entry_id)); RETURN NULL; END $f$;
CREATE OR REPLACE FUNCTION private.lex_lookup_after_translation()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $f$
DECLARE v_entry uuid;
BEGIN
  SELECT s.entry_id INTO v_entry FROM public.lex_senses s WHERE s.id = coalesce(NEW.source_sense_id, OLD.source_sense_id);
  IF v_entry IS NOT NULL THEN PERFORM public.lex_rebuild_lookup(v_entry); END IF;
  RETURN NULL;
END $f$;
REVOKE ALL ON FUNCTION private.lex_lookup_after_entry(), private.lex_lookup_after_variant(), private.lex_lookup_after_translation() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS lex_entries_lookup_refresh ON public.lex_entries;
CREATE TRIGGER lex_entries_lookup_refresh AFTER INSERT OR UPDATE OF status, lemma, archived_at, visibility, scope, commune_id, language_code
  ON public.lex_entries FOR EACH ROW EXECUTE FUNCTION private.lex_lookup_after_entry();
DROP TRIGGER IF EXISTS lex_variants_lookup_refresh ON public.lex_variants;
CREATE TRIGGER lex_variants_lookup_refresh AFTER INSERT OR UPDATE OR DELETE
  ON public.lex_variants FOR EACH ROW EXECUTE FUNCTION private.lex_lookup_after_variant();
DROP TRIGGER IF EXISTS lex_translations_lookup_refresh ON public.lex_translations;
CREATE TRIGGER lex_translations_lookup_refresh AFTER INSERT OR UPDATE OR DELETE
  ON public.lex_translations FOR EACH ROW EXECUTE FUNCTION private.lex_lookup_after_translation();

-- Recherche : exact (1.0), exact sans diacritiques (0.9), puis trigrammes (similarité x 0.8, seuil 0.3).
-- SECURITY INVOKER : la RLS de lex_lookup s'applique. Le filtre de commune est AUSSI explicite (le service_role contourne la RLS).
CREATE OR REPLACE FUNCTION public.lex_lookup_search(p_commune_id uuid, p_query text, p_language_code text DEFAULT NULL, p_limit integer DEFAULT 10)
RETURNS TABLE (entry_id uuid, sense_id uuid, lemma text, entry_language text, matched_text text, match_kind text,
               score numeric, scope text, commune_id uuid, locality_id uuid)
LANGUAGE plpgsql VOLATILE SET search_path = ''
AS $f$
DECLARE q_norm text := public.lex_normalize(p_query); q_fold text := public.lex_fold(p_query);
BEGIN
  IF q_norm IS NULL OR p_commune_id IS NULL THEN RETURN; END IF;
  PERFORM set_config('pg_trgm.similarity_threshold', '0.3', true);
  RETURN QUERY
  SELECT b.entry_id, b.sense_id, e.lemma, b.entry_language, b.surface, b.source_kind, b.sc, b.scope, b.commune_id, b.locality_id
  FROM (
    SELECT DISTINCT ON (m.entry_id) m.*
    FROM (
      SELECT l.*, CASE WHEN l.norm = q_norm THEN 1.0
                       WHEN l.folded = q_fold THEN 0.9
                       ELSE round((extensions.similarity(l.folded, q_fold) * 0.8)::numeric, 3) END AS sc
      FROM public.lex_lookup l
      WHERE (l.commune_id IS NULL OR l.commune_id = p_commune_id)
        AND (p_language_code IS NULL OR l.surface_language = p_language_code)
        AND (l.norm = q_norm OR l.folded = q_fold OR l.folded OPERATOR(extensions.%) q_fold)
    ) m
    ORDER BY m.entry_id, m.sc DESC
  ) b
  JOIN public.lex_entries e ON e.id = b.entry_id
  ORDER BY b.sc DESC, e.lemma
  LIMIT greatest(1, least(coalesce(p_limit, 10), 50));
END $f$;
REVOKE ALL ON FUNCTION public.lex_lookup_search(uuid, text, text, integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.lex_lookup_search(uuid, text, text, integer) TO authenticated, service_role;

-- Index trigramme sur les démarches et services (recherche tolérante des intitulés).
CREATE INDEX IF NOT EXISTS demarches_titre_fold_trgm_idx ON public.demarches USING gin (public.lex_fold(titre) extensions.gin_trgm_ops);
CREATE INDEX IF NOT EXISTS services_nom_fold_trgm_idx ON public.services USING gin (public.lex_fold(nom) extensions.gin_trgm_ops);

SELECT public.lex_rebuild_all_lookup();
