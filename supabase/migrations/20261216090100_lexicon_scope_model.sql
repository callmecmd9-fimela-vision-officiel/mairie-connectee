-- MAIRIE LEXICON — migration 1/5, partie B : lexicon_scope_model (dossier §5 et §12).
-- PROPOSÉE, non appliquée en production. Additive et rejouable.
-- Retour arrière : supabase/rollback/20261216090100_lexicon_scope_model.down.sql
--
-- Fonds commun et surcouche communale :
--   * entrée globale (scope='global', commune_id NULL) : publiée, elle est lisible par toutes les communes ;
--   * surcouche : variante, traduction, exemple ou relation d'une commune sur une entrée globale publiée,
--     lisible par cette seule commune ;
--   * écriture du fonds commun : AUCUN client. Le rôle linguistique de plateforme attend la décision
--     du propriétaire sur la composition du comité.
-- La gouvernance (failles F1 à F6) est l'objet de la migration 2 : rien ne les corrige ici.
BEGIN;

-- ---------- Entrées, sens ----------
ALTER TABLE public.lex_entries
  ADD COLUMN IF NOT EXISTS scope text NOT NULL DEFAULT 'commune',
  ADD COLUMN IF NOT EXISTS entry_kind text NOT NULL DEFAULT 'word';
ALTER TABLE public.lex_entries ALTER COLUMN commune_id DROP NOT NULL;
ALTER TABLE public.lex_entries DROP CONSTRAINT IF EXISTS lex_entries_scope_check;
ALTER TABLE public.lex_entries ADD CONSTRAINT lex_entries_scope_check CHECK (
  (scope = 'global' AND commune_id IS NULL) OR (scope = 'commune' AND commune_id IS NOT NULL));
ALTER TABLE public.lex_entries DROP CONSTRAINT IF EXISTS lex_entries_kind_check;
ALTER TABLE public.lex_entries ADD CONSTRAINT lex_entries_kind_check
  CHECK (entry_kind IN ('word', 'locution', 'idiom', 'formula'));
CREATE INDEX IF NOT EXISTS lex_entries_global_idx
  ON public.lex_entries (language_code, normalized_lemma) WHERE scope = 'global';

ALTER TABLE public.lex_senses ADD COLUMN IF NOT EXISTS disambiguation_hint text;

-- ---------- Localités ----------
CREATE TABLE IF NOT EXISTS public.lex_localities (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  commune_id uuid NOT NULL REFERENCES public.communes(id) ON DELETE CASCADE,
  name text NOT NULL CHECK (length(btrim(name)) > 0),
  aliases text[] NOT NULL DEFAULT '{}',
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX IF NOT EXISTS lex_localities_commune_name_uidx
  ON public.lex_localities (commune_id, lower(btrim(name)));

-- ---------- Contenus rattachés ----------
ALTER TABLE public.lex_variants
  ADD COLUMN IF NOT EXISTS source_id uuid REFERENCES public.lex_sources(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS locality_id uuid REFERENCES public.lex_localities(id) ON DELETE RESTRICT;
ALTER TABLE public.lex_variants ALTER COLUMN commune_id DROP NOT NULL;
ALTER TABLE public.lex_translations ALTER COLUMN commune_id DROP NOT NULL;
ALTER TABLE public.lex_examples ALTER COLUMN commune_id DROP NOT NULL;
CREATE INDEX IF NOT EXISTS lex_variants_source_idx ON public.lex_variants (source_id);
CREATE INDEX IF NOT EXISTS lex_variants_locality_id_idx ON public.lex_variants (locality_id);
COMMENT ON COLUMN public.lex_variants.locality_name IS
  'Ancien texte libre, conservé. Utiliser locality_id.';

-- ---------- Relations et règles d'écriture ----------
CREATE TABLE IF NOT EXISTS public.lex_relations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  commune_id uuid REFERENCES public.communes(id) ON DELETE CASCADE,
  entry_id uuid NOT NULL REFERENCES public.lex_entries(id) ON DELETE CASCADE,
  related_entry_id uuid NOT NULL REFERENCES public.lex_entries(id) ON DELETE CASCADE,
  relation_type text NOT NULL CHECK (relation_type IN ('synonym', 'antonym', 'see_also', 'related_expression')),
  status text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'proposed', 'validated', 'rejected', 'archived')),
  created_by uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  validated_by uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CHECK (entry_id <> related_entry_id),
  UNIQUE NULLS NOT DISTINCT (commune_id, entry_id, related_entry_id, relation_type)
);
CREATE INDEX IF NOT EXISTS lex_relations_entry_idx ON public.lex_relations (entry_id, status);
CREATE INDEX IF NOT EXISTS lex_relations_related_idx ON public.lex_relations (related_entry_id);

CREATE TABLE IF NOT EXISTS public.lex_orthographic_rules (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  commune_id uuid REFERENCES public.communes(id) ON DELETE CASCADE,
  language_code text NOT NULL REFERENCES public.lex_languages(code),
  pattern text NOT NULL CHECK (length(pattern) > 0),
  replacement text NOT NULL,
  priority integer NOT NULL DEFAULT 100,
  status text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'proposed', 'validated', 'rejected', 'archived')),
  created_by uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  validated_by uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE NULLS NOT DISTINCT (commune_id, language_code, pattern)
);

-- ---------- Cohérence de commune ----------
CREATE OR REPLACE FUNCTION public.lex_guard_child_tenant()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $function$
DECLARE
  v_row jsonb := to_jsonb(NEW);
  v_found boolean := false;
  v_parent_commune uuid;
  v_parent_status public.lex_entry_status;
  v_source uuid := (v_row->>'source_id')::uuid;
  v_locality uuid := (v_row->>'locality_id')::uuid;
  v_target uuid := (v_row->>'target_entry_id')::uuid;
  v_attach boolean := true;  -- création, ou changement de parent ou de commune
BEGIN
  IF TG_OP = 'UPDATE' AND TG_TABLE_NAME <> 'lex_validations' THEN
    v_attach := (v_row->>'commune_id', v_row->>'entry_id', v_row->>'sense_id', v_row->>'source_sense_id')
      IS DISTINCT FROM (to_jsonb(OLD)->>'commune_id', to_jsonb(OLD)->>'entry_id',
                        to_jsonb(OLD)->>'sense_id', to_jsonb(OLD)->>'source_sense_id');
  END IF;
  IF TG_TABLE_NAME = 'lex_validations' THEN
    IF NOT EXISTS (SELECT 1 FROM public.lex_contributions c
                   WHERE c.id = (v_row->>'contribution_id')::uuid AND c.commune_id = NEW.commune_id) THEN
      RAISE EXCEPTION 'Incohérence de commune entre la ligne et son enregistrement parent' USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
  END IF;

  IF TG_TABLE_NAME = 'lex_variants' THEN
    SELECT true, e.commune_id, e.status INTO v_found, v_parent_commune, v_parent_status
    FROM public.lex_entries e WHERE e.id = (v_row->>'entry_id')::uuid;
  ELSE
    SELECT true, e.commune_id, e.status INTO v_found, v_parent_commune, v_parent_status
    FROM public.lex_senses s JOIN public.lex_entries e ON e.id = s.entry_id
    WHERE s.id = coalesce(v_row->>'source_sense_id', v_row->>'sense_id')::uuid;
  END IF;

  -- Parent communal : même commune. Parent global : fonds commun (NULL), ou surcouche rattachée à un parent publié.
  IF v_found IS NOT TRUE
     OR (v_parent_commune IS NOT NULL AND NEW.commune_id IS DISTINCT FROM v_parent_commune)
     OR (v_attach AND v_parent_commune IS NULL AND NEW.commune_id IS NOT NULL AND v_parent_status <> 'published') THEN
    RAISE EXCEPTION 'Incohérence de commune entre la ligne et son enregistrement parent' USING ERRCODE = '23514';
  END IF;

  IF v_source IS NOT NULL AND NOT EXISTS (
       SELECT 1 FROM public.lex_sources s
       WHERE s.id = v_source AND (s.commune_id IS NULL OR s.commune_id = NEW.commune_id)) THEN
    RAISE EXCEPTION 'La source appartient à une autre commune' USING ERRCODE = '23514';
  END IF;
  IF v_locality IS NOT NULL AND NOT EXISTS (
       SELECT 1 FROM public.lex_localities l WHERE l.id = v_locality AND l.commune_id = NEW.commune_id) THEN
    RAISE EXCEPTION 'La localité n''appartient pas à la commune de la variante' USING ERRCODE = '23514';
  END IF;
  IF v_target IS NOT NULL AND NOT EXISTS (
       SELECT 1 FROM public.lex_entries e
       WHERE e.id = v_target AND (e.commune_id IS NULL OR e.commune_id = NEW.commune_id)) THEN
    RAISE EXCEPTION 'L''entrée cible appartient à une autre commune' USING ERRCODE = '23514';
  END IF;
  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.lex_guard_relation()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $function$
DECLARE
  v_attach boolean := true;
BEGIN
  IF TG_OP = 'UPDATE' THEN
    v_attach := (NEW.commune_id, NEW.entry_id, NEW.related_entry_id)
      IS DISTINCT FROM (OLD.commune_id, OLD.entry_id, OLD.related_entry_id);
  END IF;
  IF (SELECT count(*) FROM public.lex_entries e
      WHERE e.id IN (NEW.entry_id, NEW.related_entry_id)
        AND (e.commune_id = NEW.commune_id
             OR (e.commune_id IS NULL AND (NEW.commune_id IS NULL OR e.status = 'published' OR NOT v_attach)))) <> 2 THEN
    RAISE EXCEPTION 'Relation incompatible avec la portée des entrées' USING ERRCODE = '23514';
  END IF;
  RETURN NEW;
END;
$function$;
REVOKE ALL ON FUNCTION public.lex_guard_relation() FROM PUBLIC, anon, authenticated;

-- Lecture du fonds commun : tout membre actif d'un circuit Lexicon, sans exigence AAL2.
CREATE OR REPLACE FUNCTION public.lex_has_any_role()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
AS $function$
  SELECT EXISTS (
    SELECT 1 FROM public.profiles p
    JOIN public.lex_user_roles r ON r.user_id = p.id AND r.commune_id = p.commune_id
    WHERE p.id = (SELECT auth.uid()) AND p.actif IS TRUE
      AND r.revoked_at IS NULL AND (r.expires_at IS NULL OR r.expires_at > now()));
$function$;
REVOKE ALL ON FUNCTION public.lex_has_any_role() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.lex_has_any_role() TO authenticated;

-- ---------- Triggers ----------
DO $triggers$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['lex_localities', 'lex_relations', 'lex_orthographic_rules'] LOOP
    EXECUTE format('DROP TRIGGER IF EXISTS %I ON public.%I', t || '_audit', t);
    EXECUTE format('CREATE TRIGGER %I AFTER INSERT OR UPDATE OR DELETE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.lex_audit_row()', t || '_audit', t);
    EXECUTE format('DROP TRIGGER IF EXISTS %I ON public.%I', t || '_updated_at', t);
    EXECUTE format('CREATE TRIGGER %I BEFORE UPDATE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.lex_set_updated_at()', t || '_updated_at', t);
  END LOOP;
  FOREACH t IN ARRAY ARRAY['lex_relations', 'lex_orthographic_rules'] LOOP
    EXECUTE format('DROP TRIGGER IF EXISTS %I ON public.%I', t || '_guard_status', t);
    EXECUTE format('CREATE TRIGGER %I BEFORE INSERT OR UPDATE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.lex_guard_child_editorial_status()', t || '_guard_status', t);
  END LOOP;
END;
$triggers$;
DROP TRIGGER IF EXISTS lex_relations_guard_tenant ON public.lex_relations;
CREATE TRIGGER lex_relations_guard_tenant BEFORE INSERT OR UPDATE ON public.lex_relations
  FOR EACH ROW EXECUTE FUNCTION public.lex_guard_relation();

-- ---------- Auteur et validateur : fixés par la base, pas par le client ----------
CREATE OR REPLACE FUNCTION public.lex_stamp_authorship()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $function$
DECLARE
  v_uid uuid := auth.uid();
BEGIN
  IF v_uid IS NULL THEN RETURN NEW; END IF;  -- service et maintenance : inchangé
  IF TG_OP = 'INSERT' THEN
    NEW.validated_by := CASE WHEN NEW.status = 'validated' THEN v_uid END;
    RETURN NEW;
  END IF;
  -- Mise à NULL par la clé étrangère quand le profil est supprimé : on la laisse passer.
  IF NOT (NEW.created_by IS NULL AND OLD.created_by IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.profiles p WHERE p.id = OLD.created_by)) THEN
    NEW.created_by := OLD.created_by;
  END IF;
  IF NOT (NEW.validated_by IS NULL AND OLD.validated_by IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.profiles p WHERE p.id = OLD.validated_by)) THEN
    NEW.validated_by := CASE
      WHEN NEW.status <> 'validated' THEN NULL
      WHEN OLD.status <> 'validated' THEN v_uid
      ELSE OLD.validated_by END;
  END IF;
  RETURN NEW;
END;
$function$;
REVOKE ALL ON FUNCTION public.lex_stamp_authorship() FROM PUBLIC, anon, authenticated;
DO $stamp$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['lex_relations', 'lex_orthographic_rules'] LOOP
    EXECUTE format('DROP TRIGGER IF EXISTS %I ON public.%I', t || '_stamp_authorship', t);
    EXECUTE format('CREATE TRIGGER %I BEFORE INSERT OR UPDATE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.lex_stamp_authorship()', t || '_stamp_authorship', t);
  END LOOP;
END;
$stamp$;

-- ---------- Droits : on retire les droits par défaut avant d'accorder ----------
ALTER TABLE public.lex_localities ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.lex_relations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.lex_orthographic_rules ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.lex_localities, public.lex_relations, public.lex_orthographic_rules
  FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE ON public.lex_localities TO authenticated;
GRANT SELECT ON public.lex_relations TO anon;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.lex_relations TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.lex_orthographic_rules TO authenticated;

-- ---------- Policies des nouvelles tables ----------
DROP POLICY IF EXISTS lex_localities_select ON public.lex_localities;
CREATE POLICY lex_localities_select ON public.lex_localities FOR SELECT TO authenticated
  USING (public.lex_has_role(commune_id));
DROP POLICY IF EXISTS lex_localities_insert ON public.lex_localities;
CREATE POLICY lex_localities_insert ON public.lex_localities FOR INSERT TO authenticated
  WITH CHECK (public.lex_can_manage(commune_id));
DROP POLICY IF EXISTS lex_localities_update ON public.lex_localities;
CREATE POLICY lex_localities_update ON public.lex_localities FOR UPDATE TO authenticated
  USING (public.lex_can_manage(commune_id)) WITH CHECK (public.lex_can_manage(commune_id));

DROP POLICY IF EXISTS lex_relations_select_public ON public.lex_relations;
CREATE POLICY lex_relations_select_public ON public.lex_relations FOR SELECT TO anon, authenticated
  USING (status = 'validated' AND 2 = (
    SELECT count(*) FROM public.lex_entries e
    WHERE e.id IN (lex_relations.entry_id, lex_relations.related_entry_id)
      AND e.status = 'published' AND e.visibility = 'public'
      AND e.commune_id IS NOT DISTINCT FROM lex_relations.commune_id));
DROP POLICY IF EXISTS lex_relations_select_member ON public.lex_relations;
CREATE POLICY lex_relations_select_member ON public.lex_relations FOR SELECT TO authenticated
  USING (public.lex_has_role(commune_id));
DROP POLICY IF EXISTS lex_relations_select_global ON public.lex_relations;
CREATE POLICY lex_relations_select_global ON public.lex_relations FOR SELECT TO authenticated
  USING (commune_id IS NULL AND status = 'validated' AND public.lex_has_any_role() AND 2 = (
    SELECT count(*) FROM public.lex_entries e
    WHERE e.id IN (lex_relations.entry_id, lex_relations.related_entry_id)
      AND e.scope = 'global' AND e.status = 'published' AND e.visibility IN ('commune', 'public')));

DROP POLICY IF EXISTS lex_orthographic_rules_select ON public.lex_orthographic_rules;
CREATE POLICY lex_orthographic_rules_select ON public.lex_orthographic_rules FOR SELECT TO authenticated
  USING (public.lex_has_role(commune_id)
         OR (commune_id IS NULL AND status = 'validated' AND public.lex_has_any_role()));

DO $write$
DECLARE
  t text;
  v_editable text;
  v_member constant text := $m$public.lex_has_role(commune_id, ARRAY['lex_contributor','lex_validator','lex_manager','lex_admin']::text[])$m$;
BEGIN
  FOREACH t IN ARRAY ARRAY['lex_relations', 'lex_orthographic_rules'] LOOP
    -- Un contenu validé ne se modifie ni ne se supprime sans habilitation de validation.
    v_editable := v_member || $e$ AND (status <> 'validated' OR public.lex_can_validate(commune_id))$e$;
    EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', t || '_insert', t);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR INSERT TO authenticated WITH CHECK (created_by = auth.uid() AND %s)', t || '_insert', t, v_member);
    EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', t || '_update', t);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR UPDATE TO authenticated USING (%s) WITH CHECK (%s)', t || '_update', t, v_editable, v_member);
    EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', t || '_delete', t);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR DELETE TO authenticated USING (%s)', t || '_delete', t, v_editable);
  END LOOP;
END;
$write$;

-- ---------- Lecture du fonds commun ----------
DROP POLICY IF EXISTS lex_entries_select_global ON public.lex_entries;
CREATE POLICY lex_entries_select_global ON public.lex_entries FOR SELECT TO authenticated
  USING (scope = 'global' AND status = 'published' AND visibility IN ('commune', 'public') AND public.lex_has_any_role());

DROP POLICY IF EXISTS lex_senses_select_global ON public.lex_senses;
CREATE POLICY lex_senses_select_global ON public.lex_senses FOR SELECT TO authenticated
  USING (public.lex_has_any_role() AND EXISTS (
    SELECT 1 FROM public.lex_entries e WHERE e.id = lex_senses.entry_id
      AND e.scope = 'global' AND e.status = 'published' AND e.visibility IN ('commune', 'public')));

DROP POLICY IF EXISTS lex_entry_sources_select_global ON public.lex_entry_sources;
CREATE POLICY lex_entry_sources_select_global ON public.lex_entry_sources FOR SELECT TO authenticated
  USING (public.lex_has_any_role() AND EXISTS (
    SELECT 1 FROM public.lex_entries e WHERE e.id = lex_entry_sources.entry_id
      AND e.scope = 'global' AND e.status = 'published' AND e.visibility IN ('commune', 'public')));

DROP POLICY IF EXISTS lex_variants_select_global ON public.lex_variants;
CREATE POLICY lex_variants_select_global ON public.lex_variants FOR SELECT TO authenticated
  USING (commune_id IS NULL AND status = 'validated' AND public.lex_has_any_role() AND EXISTS (
    SELECT 1 FROM public.lex_entries e WHERE e.id = lex_variants.entry_id
      AND e.status = 'published' AND e.visibility IN ('commune', 'public')));

DROP POLICY IF EXISTS lex_translations_select_global ON public.lex_translations;
CREATE POLICY lex_translations_select_global ON public.lex_translations FOR SELECT TO authenticated
  USING (commune_id IS NULL AND status = 'validated' AND public.lex_has_any_role() AND EXISTS (
    SELECT 1 FROM public.lex_senses s JOIN public.lex_entries e ON e.id = s.entry_id
    WHERE s.id = lex_translations.source_sense_id
      AND e.status = 'published' AND e.visibility IN ('commune', 'public')));

DROP POLICY IF EXISTS lex_examples_select_global ON public.lex_examples;
CREATE POLICY lex_examples_select_global ON public.lex_examples FOR SELECT TO authenticated
  USING (commune_id IS NULL AND status = 'validated' AND public.lex_has_any_role() AND EXISTS (
    SELECT 1 FROM public.lex_senses s JOIN public.lex_entries e ON e.id = s.entry_id
    WHERE s.id = lex_examples.sense_id
      AND e.status = 'published' AND e.visibility IN ('commune', 'public')));

-- La branche publique existante ne doit pas exposer la surcouche d'une commune sur une entrée globale.
ALTER POLICY lex_variants_select ON public.lex_variants USING (
  (status = 'validated' AND EXISTS (
    SELECT 1 FROM public.lex_entries e WHERE e.id = lex_variants.entry_id
      AND e.status = 'published' AND e.visibility = 'public'
      AND e.commune_id IS NOT DISTINCT FROM lex_variants.commune_id))
  OR public.lex_has_role(commune_id));
ALTER POLICY lex_translations_select ON public.lex_translations USING (
  (status = 'validated' AND EXISTS (
    SELECT 1 FROM public.lex_senses s JOIN public.lex_entries e ON e.id = s.entry_id
    WHERE s.id = lex_translations.source_sense_id
      AND e.status = 'published' AND e.visibility = 'public'
      AND e.commune_id IS NOT DISTINCT FROM lex_translations.commune_id))
  OR public.lex_has_role(commune_id));
ALTER POLICY lex_examples_select ON public.lex_examples USING (
  (status = 'validated' AND EXISTS (
    SELECT 1 FROM public.lex_senses s JOIN public.lex_entries e ON e.id = s.entry_id
    WHERE s.id = lex_examples.sense_id
      AND e.status = 'published' AND e.visibility = 'public'
      AND e.commune_id IS NOT DISTINCT FROM lex_examples.commune_id))
  OR public.lex_has_role(commune_id));

-- ---------- Recherche : fonds commun + commune demandée ----------
CREATE OR REPLACE FUNCTION public.lex_search(p_commune_id uuid, p_query text, p_language_code text DEFAULT NULL::text, p_limit integer DEFAULT 25)
RETURNS TABLE(entry_id uuid, language_code text, lemma text, part_of_speech text, status public.lex_entry_status, rank real)
LANGUAGE sql STABLE SET search_path TO 'pg_catalog', 'public'
AS $function$
  select e.id,e.language_code,e.lemma,e.part_of_speech,e.status,
    ts_rank(e.search_document,plainto_tsquery('simple',coalesce(p_query,''))) as rank
  from public.lex_entries e
  where (e.commune_id = p_commune_id or e.scope = 'global')
    and e.status = 'published'
    and e.visibility in ('commune','public')
    and (p_language_code is null or e.language_code = p_language_code)
    and (
      e.normalized_lemma like '%' || lower(btrim(p_query)) || '%'
      or e.search_document @@ plainto_tsquery('simple',coalesce(p_query,''))
      or exists (
        select 1 from public.lex_variants v
        where v.entry_id = e.id and v.status = 'validated'
          and (v.commune_id is null or v.commune_id = p_commune_id)
          and v.normalized_variant like '%' || lower(btrim(p_query)) || '%'
      )
    )
  order by rank desc,e.lemma
  limit greatest(1,least(coalesce(p_limit,25),100));
$function$;

-- ---------- Les 16 localités de Fimela (source : js/communes-geo.js ; aucun alias inventé) ----------
INSERT INTO public.lex_localities (commune_id, name)
SELECT c.id, v.name
FROM public.communes c
CROSS JOIN (VALUES
  ('Fimela'), ('Baboucar Toumbou'), ('Djilor'), ('Kobongoye'), ('Kobongoye 2'), ('Mar Fafaco'),
  ('Mar Lothie'), ('Mar Soulou'), ('Mbissel'), ('Ndangane village'), ('Ndangane campement'),
  ('Ndiédieng'), ('Samba Dia'), ('Samba Diallo'), ('Simal'), ('Yayème')
) AS v(name)
WHERE c.slug = 'fimela'
ON CONFLICT DO NOTHING;

COMMIT;
