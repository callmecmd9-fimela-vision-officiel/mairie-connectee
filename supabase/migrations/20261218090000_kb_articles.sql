-- MAIRIE AI Phase D1 — base de connaissances communale kb_* (Cahier v1.0 §233-236, §345).
-- Additif et idempotent : 3 tables nouvelles (vides), RLS dès la création, aucun droit d'écriture direct pour les clients.
-- Le citoyen ne lit jamais kb_* : seule la fonction kb_search (service_role, appelée par assistant-chat) sert les fiches publiées.
-- Cycle : brouillon -> soumis -> approuvé par une AUTRE personne -> publié. Une version non brouillon est figée.
-- Droits « kb.write | kb.validate | kb.publish » : correspondance provisoire sur les rôles réels admin_mairie et maire de la commune.
-- TODO: vérifier avec le propriétaire métier si un rôle dédié kb_* est voulu (aucun n'existe aujourd'hui).
-- TODO: vérifier le nombre de validations requises (D1 : une validation indépendante de l'auteur).
-- TODO: la publication en wolof/sérère est refusée tant que la validation linguistique n'est pas câblée (fr seulement).

CREATE EXTENSION IF NOT EXISTS pg_trgm WITH SCHEMA extensions;
CREATE EXTENSION IF NOT EXISTS unaccent WITH SCHEMA extensions;

CREATE TABLE IF NOT EXISTS public.kb_articles (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  commune_id uuid NOT NULL REFERENCES public.communes(id) ON DELETE CASCADE,
  kind text NOT NULL CHECK (kind IN ('faq','contact','horaires','annonce','explication','local')),
  language text NOT NULL DEFAULT 'fr' CHECK (language IN ('fr','wo','srr')),
  status text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft','in_review','published','archived')),
  published_version_id uuid,
  created_by uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.kb_versions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  article_id uuid NOT NULL REFERENCES public.kb_articles(id) ON DELETE CASCADE,
  version_no integer NOT NULL CHECK (version_no >= 1),
  title text NOT NULL CHECK (char_length(title) BETWEEN 1 AND 200),
  body text NOT NULL CHECK (char_length(body) BETWEEN 1 AND 4000),
  metadata jsonb NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(metadata) = 'object' AND pg_column_size(metadata) <= 8192),
  valid_from date,
  valid_to date,
  source_label text NOT NULL CHECK (char_length(source_label) BETWEEN 1 AND 200),
  search_text text NOT NULL DEFAULT '',
  status text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft','submitted','approved','rejected','published','superseded')),
  author_id uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (article_id, version_no),
  CONSTRAINT kb_versions_validity_check CHECK (valid_from IS NULL OR valid_to IS NULL OR valid_to >= valid_from)
);

DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'kb_articles_published_version_fk') THEN
    ALTER TABLE public.kb_articles ADD CONSTRAINT kb_articles_published_version_fk
      FOREIGN KEY (published_version_id) REFERENCES public.kb_versions(id) ON DELETE SET NULL;
  END IF;
END $$;

CREATE TABLE IF NOT EXISTS public.kb_validations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  version_id uuid NOT NULL REFERENCES public.kb_versions(id) ON DELETE CASCADE,
  validator_id uuid NOT NULL,
  decision text NOT NULL CHECK (decision IN ('approved','rejected')),
  comment text CHECK (comment IS NULL OR char_length(comment) <= 500),
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (version_id, validator_id)
);

CREATE INDEX IF NOT EXISTS kb_articles_commune_status_idx ON public.kb_articles (commune_id, status);
CREATE INDEX IF NOT EXISTS kb_versions_article_idx ON public.kb_versions (article_id);
CREATE INDEX IF NOT EXISTS kb_versions_search_trgm_idx ON public.kb_versions USING gin (search_text extensions.gin_trgm_ops);

-- Texte de recherche dérivé : minuscules, sans accents. Version figée dès qu'elle n'est plus brouillon.
CREATE OR REPLACE FUNCTION private.kb_versions_guard()
RETURNS trigger LANGUAGE plpgsql SET search_path = '' AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    IF OLD.status <> 'draft' AND EXISTS (SELECT 1 FROM public.kb_articles WHERE id = OLD.article_id) THEN
      RAISE EXCEPTION 'kb: une version soumise ne peut pas être supprimée'; -- la suppression en cascade d'une fiche ou d'une commune reste possible
    END IF;
    RETURN OLD;
  END IF;
  IF TG_OP = 'UPDATE' AND OLD.status <> 'draft'
     AND (NEW.title, NEW.body, NEW.metadata, NEW.valid_from, NEW.valid_to, NEW.source_label, NEW.author_id, NEW.article_id, NEW.version_no)
         IS DISTINCT FROM
         (OLD.title, OLD.body, OLD.metadata, OLD.valid_from, OLD.valid_to, OLD.source_label, OLD.author_id, OLD.article_id, OLD.version_no) THEN
    RAISE EXCEPTION 'kb: le contenu d''une version non brouillon est figé';
  END IF;
  NEW.search_text := lower(extensions.unaccent('extensions.unaccent'::regdictionary, NEW.title || ' ' || NEW.body));
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS kb_versions_guard_trg ON public.kb_versions;
CREATE TRIGGER kb_versions_guard_trg BEFORE INSERT OR UPDATE OR DELETE ON public.kb_versions
  FOR EACH ROW EXECUTE FUNCTION private.kb_versions_guard();

-- Une validation n'est jamais modifiée ni supprimée (journal).
CREATE OR REPLACE FUNCTION private.kb_validations_immutable()
RETURNS trigger LANGUAGE plpgsql SET search_path = '' AS $$
BEGIN
  IF TG_OP = 'DELETE' AND NOT EXISTS (SELECT 1 FROM public.kb_versions WHERE id = OLD.version_id) THEN RETURN OLD; END IF; -- cascade de la commune
  RAISE EXCEPTION 'kb: une validation est définitive';
END $$;
DROP TRIGGER IF EXISTS kb_validations_immutable_trg ON public.kb_validations;
CREATE TRIGGER kb_validations_immutable_trg BEFORE UPDATE OR DELETE ON public.kb_validations
  FOR EACH ROW EXECUTE FUNCTION private.kb_validations_immutable();

-- Acteur autorisé : connecté, non anonyme, admin_mairie ou maire actif. Retourne sa commune, sinon NULL.
CREATE OR REPLACE FUNCTION private.kb_actor_commune()
RETURNS uuid LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT CASE
    WHEN (SELECT auth.uid()) IS NULL THEN NULL
    WHEN COALESCE(((SELECT auth.jwt()) ->> 'is_anonymous')::boolean, false) THEN NULL
    WHEN (SELECT private.my_role()) IN ('admin_mairie', 'maire') THEN (SELECT private.my_commune())
    ELSE NULL END
$$;
REVOKE ALL ON FUNCTION private.kb_actor_commune() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.kb_actor_commune() TO authenticated;

-- RLS : lecture réservée au personnel de la commune ; aucune écriture directe (RPC uniquement).
ALTER TABLE public.kb_articles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.kb_versions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.kb_validations ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON public.kb_articles, public.kb_versions, public.kb_validations FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.kb_articles, public.kb_versions, public.kb_validations TO authenticated;

DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['kb_articles','kb_versions','kb_validations'] LOOP
    EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', 'bloque_anonymes_' || t, t);
    EXECUTE format($p$CREATE POLICY %I ON public.%I AS RESTRICTIVE FOR ALL TO authenticated
      USING (COALESCE(((SELECT auth.jwt()) ->> 'is_anonymous')::boolean, false) = false)
      WITH CHECK (COALESCE(((SELECT auth.jwt()) ->> 'is_anonymous')::boolean, false) = false)$p$, 'bloque_anonymes_' || t, t);
  END LOOP;
END $$;

DROP POLICY IF EXISTS kb_articles_select ON public.kb_articles;
CREATE POLICY kb_articles_select ON public.kb_articles FOR SELECT TO authenticated
  USING (commune_id = (SELECT private.kb_actor_commune()));

DROP POLICY IF EXISTS kb_versions_select ON public.kb_versions;
CREATE POLICY kb_versions_select ON public.kb_versions FOR SELECT TO authenticated
  USING (EXISTS (SELECT 1 FROM public.kb_articles a WHERE a.id = article_id AND a.commune_id = (SELECT private.kb_actor_commune())));

DROP POLICY IF EXISTS kb_validations_select ON public.kb_validations;
CREATE POLICY kb_validations_select ON public.kb_validations FOR SELECT TO authenticated
  USING (EXISTS (SELECT 1 FROM public.kb_versions v JOIN public.kb_articles a ON a.id = v.article_id
                 WHERE v.id = version_id AND a.commune_id = (SELECT private.kb_actor_commune())));

-- ---------- RPC du cycle éditorial (SECURITY DEFINER, search_path vide) ----------

CREATE OR REPLACE FUNCTION public.kb_save_draft(
  p_article_id uuid, p_kind text, p_language text, p_title text, p_body text,
  p_metadata jsonb, p_valid_from date, p_valid_to date, p_source_label text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE v_commune uuid := private.kb_actor_commune(); v_art public.kb_articles; v_last public.kb_versions; v_id uuid;
BEGIN
  IF v_commune IS NULL THEN RAISE EXCEPTION 'kb: accès refusé' USING ERRCODE = '42501'; END IF;
  IF p_article_id IS NULL THEN
    INSERT INTO public.kb_articles (commune_id, kind, language, created_by)
    VALUES (v_commune, p_kind, COALESCE(p_language, 'fr'), (SELECT auth.uid())) RETURNING * INTO v_art;
  ELSE
    SELECT * INTO v_art FROM public.kb_articles WHERE id = p_article_id AND commune_id = v_commune FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'kb: fiche introuvable' USING ERRCODE = '42501'; END IF;
    IF v_art.status = 'archived' THEN RAISE EXCEPTION 'kb: fiche archivée'; END IF;
  END IF;
  SELECT * INTO v_last FROM public.kb_versions WHERE article_id = v_art.id ORDER BY version_no DESC LIMIT 1;
  IF FOUND AND v_last.status = 'submitted' THEN RAISE EXCEPTION 'kb: une version est en attente de validation'; END IF;
  IF FOUND AND v_last.status = 'draft' THEN
    UPDATE public.kb_versions SET title = p_title, body = p_body, metadata = COALESCE(p_metadata, '{}'::jsonb),
      valid_from = p_valid_from, valid_to = p_valid_to, source_label = p_source_label, author_id = (SELECT auth.uid())
      WHERE id = v_last.id RETURNING id INTO v_id;
  ELSE
    INSERT INTO public.kb_versions (article_id, version_no, title, body, metadata, valid_from, valid_to, source_label, author_id)
    VALUES (v_art.id, COALESCE(v_last.version_no, 0) + 1, p_title, p_body, COALESCE(p_metadata, '{}'::jsonb),
            p_valid_from, p_valid_to, p_source_label, (SELECT auth.uid())) RETURNING id INTO v_id;
  END IF;
  UPDATE public.kb_articles SET updated_at = now() WHERE id = v_art.id;
  RETURN v_id;
END $$;

CREATE OR REPLACE FUNCTION public.kb_submit(p_version_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE v_commune uuid := private.kb_actor_commune(); v public.kb_versions; a public.kb_articles;
BEGIN
  IF v_commune IS NULL THEN RAISE EXCEPTION 'kb: accès refusé' USING ERRCODE = '42501'; END IF;
  SELECT v2.* INTO v FROM public.kb_versions v2 JOIN public.kb_articles a2 ON a2.id = v2.article_id
    WHERE v2.id = p_version_id AND a2.commune_id = v_commune FOR UPDATE OF v2;
  IF NOT FOUND THEN RAISE EXCEPTION 'kb: version introuvable' USING ERRCODE = '42501'; END IF;
  IF v.status <> 'draft' THEN RAISE EXCEPTION 'kb: seule une version brouillon peut être soumise'; END IF;
  UPDATE public.kb_versions SET status = 'submitted' WHERE id = v.id;
  UPDATE public.kb_articles SET status = CASE WHEN status = 'published' THEN status ELSE 'in_review' END, updated_at = now()
    WHERE id = v.article_id;
END $$;

CREATE OR REPLACE FUNCTION public.kb_validate(p_version_id uuid, p_decision text, p_comment text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE v_commune uuid := private.kb_actor_commune(); v public.kb_versions;
BEGIN
  IF v_commune IS NULL THEN RAISE EXCEPTION 'kb: accès refusé' USING ERRCODE = '42501'; END IF;
  IF p_decision NOT IN ('approved', 'rejected') THEN RAISE EXCEPTION 'kb: décision invalide'; END IF;
  SELECT v2.* INTO v FROM public.kb_versions v2 JOIN public.kb_articles a2 ON a2.id = v2.article_id
    WHERE v2.id = p_version_id AND a2.commune_id = v_commune FOR UPDATE OF v2;
  IF NOT FOUND THEN RAISE EXCEPTION 'kb: version introuvable' USING ERRCODE = '42501'; END IF;
  IF v.status <> 'submitted' THEN RAISE EXCEPTION 'kb: version non soumise'; END IF;
  IF v.author_id = (SELECT auth.uid()) THEN RAISE EXCEPTION 'kb: l''auteur ne peut pas valider sa propre version'; END IF;
  INSERT INTO public.kb_validations (version_id, validator_id, decision, comment)
    VALUES (v.id, (SELECT auth.uid()), p_decision, p_comment);
  UPDATE public.kb_versions SET status = CASE WHEN p_decision = 'approved' THEN 'approved' ELSE 'rejected' END WHERE id = v.id;
  IF p_decision = 'rejected' THEN
    UPDATE public.kb_articles SET status = CASE WHEN published_version_id IS NULL THEN 'draft' ELSE 'published' END, updated_at = now()
      WHERE id = v.article_id;
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.kb_publish(p_version_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE v_commune uuid := private.kb_actor_commune(); v public.kb_versions; a public.kb_articles;
BEGIN
  IF v_commune IS NULL THEN RAISE EXCEPTION 'kb: accès refusé' USING ERRCODE = '42501'; END IF;
  SELECT v2.* INTO v FROM public.kb_versions v2 JOIN public.kb_articles a2 ON a2.id = v2.article_id
    WHERE v2.id = p_version_id AND a2.commune_id = v_commune FOR UPDATE OF v2;
  IF NOT FOUND THEN RAISE EXCEPTION 'kb: version introuvable' USING ERRCODE = '42501'; END IF;
  IF v.status <> 'approved' THEN RAISE EXCEPTION 'kb: la version doit être approuvée'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.kb_validations x WHERE x.version_id = v.id AND x.decision = 'approved' AND x.validator_id <> v.author_id) THEN
    RAISE EXCEPTION 'kb: validation indépendante de l''auteur requise';
  END IF;
  SELECT * INTO a FROM public.kb_articles WHERE id = v.article_id FOR UPDATE;
  IF a.language <> 'fr' THEN RAISE EXCEPTION 'kb: publication wolof/sérère refusée sans validation linguistique'; END IF;
  IF a.published_version_id IS NOT NULL THEN
    UPDATE public.kb_versions SET status = 'superseded' WHERE id = a.published_version_id;
  END IF;
  UPDATE public.kb_versions SET status = 'published' WHERE id = v.id;
  UPDATE public.kb_articles SET status = 'published', published_version_id = v.id, updated_at = now() WHERE id = a.id;
END $$;

CREATE OR REPLACE FUNCTION public.kb_archive(p_article_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE v_commune uuid := private.kb_actor_commune(); a public.kb_articles;
BEGIN
  IF v_commune IS NULL THEN RAISE EXCEPTION 'kb: accès refusé' USING ERRCODE = '42501'; END IF;
  SELECT * INTO a FROM public.kb_articles WHERE id = p_article_id AND commune_id = v_commune FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'kb: fiche introuvable' USING ERRCODE = '42501'; END IF;
  IF a.published_version_id IS NOT NULL THEN
    UPDATE public.kb_versions SET status = 'superseded' WHERE id = a.published_version_id;
  END IF;
  UPDATE public.kb_articles SET status = 'archived', published_version_id = NULL, updated_at = now() WHERE id = a.id;
END $$;

REVOKE ALL ON FUNCTION public.kb_save_draft(uuid,text,text,text,text,jsonb,date,date,text), public.kb_submit(uuid),
  public.kb_validate(uuid,text,text), public.kb_publish(uuid), public.kb_archive(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.kb_save_draft(uuid,text,text,text,text,jsonb,date,date,text), public.kb_submit(uuid),
  public.kb_validate(uuid,text,text), public.kb_publish(uuid), public.kb_archive(uuid) TO authenticated;

-- ---------- Recherche (service_role uniquement) ----------
-- Filtre explicite : commune, fiche publiée, version publiée, période de validité, langue. 5 fiches au plus.
CREATE OR REPLACE FUNCTION public.kb_search(p_commune_id uuid, p_query text, p_language text DEFAULT 'fr', p_limit integer DEFAULT 5)
RETURNS TABLE (article_id uuid, version_id uuid, kind text, language text, title text, body text, metadata jsonb,
               valid_from date, valid_to date, source_label text, score real)
LANGUAGE sql STABLE SET search_path = '' AS $$
  WITH q AS (SELECT lower(extensions.unaccent('extensions.unaccent'::regdictionary, COALESCE(p_query, ''))) AS t)
  SELECT a.id, v.id, a.kind, a.language, v.title, v.body, v.metadata, v.valid_from, v.valid_to, v.source_label,
         GREATEST(extensions.similarity(v.search_text, q.t), extensions.word_similarity(q.t, v.search_text))::real AS score
  FROM q, public.kb_articles a
  JOIN public.kb_versions v ON v.id = a.published_version_id AND v.status = 'published'
  WHERE a.commune_id = p_commune_id AND a.status = 'published' AND a.language = p_language
    AND length(btrim(q.t)) >= 2
    AND (v.valid_from IS NULL OR v.valid_from <= current_date) AND (v.valid_to IS NULL OR v.valid_to >= current_date)
    AND GREATEST(extensions.similarity(v.search_text, q.t), extensions.word_similarity(q.t, v.search_text)) >= 0.2
  ORDER BY 11 DESC, v.valid_from DESC NULLS LAST, a.id
  LIMIT LEAST(GREATEST(COALESCE(p_limit, 5), 1), 5)
$$;
REVOKE ALL ON FUNCTION public.kb_search(uuid, text, text, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.kb_search(uuid, text, text, integer) TO service_role;

GRANT ALL ON public.kb_articles, public.kb_versions, public.kb_validations TO service_role;
