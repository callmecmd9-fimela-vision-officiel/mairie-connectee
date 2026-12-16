-- MAIRIE LEXICON — migration 2/5 : lexicon_governance_circuit (dossier §8 et §12, F1 à F6).
-- PROPOSÉE, non appliquée en production. Règles complémentaires validées par le propriétaire le 2026-12-16.
-- Retour arrière : supabase/rollback/20261217000000_lexicon_governance_circuit.down.sql
--
-- Principe : les clients lisent, créent et modifient leurs BROUILLONS. Tout le reste passe par
-- lex_submit, lex_review, lex_arbitrate, lex_publish, lex_withdraw et lex_correct.
-- lex_lookup sera alimentée par la migration 3 (elle n'existe pas encore).
BEGIN;

-- ---------- Modèle ----------
ALTER TABLE public.lex_contributions
  ADD COLUMN IF NOT EXISTS current_round smallint NOT NULL DEFAULT 1,
  ADD COLUMN IF NOT EXISTS language_code text REFERENCES public.lex_languages(code),  -- figée par lex_submit
  ADD COLUMN IF NOT EXISTS ai_requested_by uuid REFERENCES public.profiles(id) ON DELETE SET NULL;
ALTER TABLE public.lex_contributions DROP CONSTRAINT IF EXISTS lex_contributions_ai_origin;
ALTER TABLE public.lex_contributions ADD CONSTRAINT lex_contributions_ai_origin CHECK (
  NOT ai_generated OR (ai_provider IS NOT NULL AND ai_model IS NOT NULL AND ai_prompt_version IS NOT NULL));
ALTER TABLE public.lex_contributions DROP CONSTRAINT lex_contributions_contribution_type_check;
ALTER TABLE public.lex_contributions ADD CONSTRAINT lex_contributions_contribution_type_check CHECK (
  contribution_type IN ('new_entry', 'correction', 'translation', 'variant', 'example', 'source', 'relation', 'orthographic_rule'));

ALTER TABLE public.lex_entries ADD COLUMN IF NOT EXISTS revision integer NOT NULL DEFAULT 1;
ALTER TABLE public.lex_entries DROP CONSTRAINT lex_entries_kind_check;
ALTER TABLE public.lex_entries ADD CONSTRAINT lex_entries_kind_check
  CHECK (entry_kind IN ('word', 'locution', 'expression', 'idiom', 'proverb', 'formula'));
ALTER TABLE public.lex_relations DROP CONSTRAINT lex_relations_relation_type_check;
ALTER TABLE public.lex_relations ADD CONSTRAINT lex_relations_relation_type_check
  CHECK (relation_type IN ('synonym', 'antonym', 'see_also', 'related_expression', 'derived'));

ALTER TABLE public.lex_user_roles ADD COLUMN IF NOT EXISTS competence_languages text[] NOT NULL DEFAULT '{}';
-- Correctif : le déclencheur lex_user_roles_updated_at existait sans la colonne ; toute mise à jour
-- (dont la révocation d'un rôle) échouait.
ALTER TABLE public.lex_user_roles ADD COLUMN IF NOT EXISTS updated_at timestamptz NOT NULL DEFAULT now();

ALTER TABLE public.lex_audit_log DROP CONSTRAINT lex_audit_log_operation_check;
ALTER TABLE public.lex_audit_log ADD CONSTRAINT lex_audit_log_operation_check
  CHECK (operation IN ('INSERT', 'UPDATE', 'DELETE', 'PUBLISH', 'VALIDATE', 'ROLE_CHANGE', 'WITHDRAW'));

CREATE TABLE IF NOT EXISTS public.lex_arbitrations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  contribution_id uuid NOT NULL REFERENCES public.lex_contributions(id) ON DELETE RESTRICT,
  commune_id uuid NOT NULL REFERENCES public.communes(id) ON DELETE CASCADE,
  arbiter_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
  validation_round smallint NOT NULL,
  outcome text NOT NULL CHECK (outcome IN ('reject', 'return_to_draft')),
  reason text NOT NULL CHECK (length(btrim(reason)) > 0),
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (contribution_id, validation_round)
);
ALTER TABLE public.lex_arbitrations ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.lex_arbitrations FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.lex_arbitrations TO authenticated;
DROP POLICY IF EXISTS lex_arbitrations_select ON public.lex_arbitrations;
CREATE POLICY lex_arbitrations_select ON public.lex_arbitrations FOR SELECT TO authenticated
  USING (public.lex_has_role(commune_id));
DROP TRIGGER IF EXISTS lex_arbitrations_audit ON public.lex_arbitrations;
CREATE TRIGGER lex_arbitrations_audit AFTER INSERT OR UPDATE OR DELETE ON public.lex_arbitrations
  FOR EACH ROW EXECUTE FUNCTION public.lex_audit_row();

-- ---------- Plus aucune écriture éditoriale directe (F1 à F4) ----------
REVOKE INSERT, UPDATE, DELETE ON
  public.lex_entries, public.lex_senses, public.lex_translations, public.lex_variants, public.lex_examples,
  public.lex_entry_sources, public.lex_sources, public.lex_relations, public.lex_orthographic_rules,
  public.lex_validations
  FROM authenticated;
REVOKE INSERT, UPDATE ON public.lex_contributions FROM authenticated;
-- Ni statut, ni tour, ni origine IA ne sont accessibles au client.
GRANT INSERT (commune_id, contribution_type, target_entry_id, payload, submitter_id) ON public.lex_contributions TO authenticated;
GRANT UPDATE (contribution_type, target_entry_id, payload) ON public.lex_contributions TO authenticated;

-- Les validations passent désormais par lex_review : auteur et validateur sont fixés par le circuit.
DROP TRIGGER IF EXISTS lex_relations_stamp_authorship ON public.lex_relations;
DROP TRIGGER IF EXISTS lex_orthographic_rules_stamp_authorship ON public.lex_orthographic_rules;

ALTER POLICY lex_contributions_update ON public.lex_contributions
  USING (submitter_id = auth.uid() AND status = 'draft'
         AND public.lex_has_role(commune_id, ARRAY['lex_contributor','lex_validator','lex_arbitrator','lex_manager','lex_admin']::text[]))
  WITH CHECK (submitter_id = auth.uid() AND status = 'draft');
ALTER POLICY lex_contributions_delete ON public.lex_contributions
  USING (submitter_id = auth.uid() AND status = 'draft' AND public.lex_has_role(commune_id));

-- Refus explicite des sessions anonymes sur chaque écriture encore ouverte (dossier §9).
DO $anon$
DECLARE t text; c text;
  v_named constant text := $e$coalesce(auth.jwt() ->> 'is_anonymous', 'false') <> 'true'$e$;
BEGIN
  FOREACH t IN ARRAY ARRAY['lex_contributions', 'lex_localities', 'lex_relations', 'lex_orthographic_rules'] LOOP
    FOREACH c IN ARRAY ARRAY['insert', 'update', 'delete'] LOOP
      EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', t || '_named_' || c, t);
      EXECUTE format('CREATE POLICY %I ON public.%I AS RESTRICTIVE FOR %s TO authenticated %s', t || '_named_' || c, t, c,
        CASE c WHEN 'insert' THEN format('WITH CHECK (%s)', v_named) ELSE format('USING (%s)', v_named) END);
    END LOOP;
  END LOOP;
END;
$anon$;

-- Le contrôle des rôles de cette fonction autorisait la publication directe (F3) : le circuit est
-- désormais la seule voie d'écriture. Restent les invariants.
CREATE OR REPLACE FUNCTION public.lex_guard_entry_mutation()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $function$
BEGIN
  IF TG_OP = 'UPDATE' AND (NEW.commune_id IS DISTINCT FROM OLD.commune_id
                           OR NEW.language_code IS DISTINCT FROM OLD.language_code) THEN
    RAISE EXCEPTION 'La commune et la langue d''une entrée sont immuables' USING ERRCODE = '42501';
  END IF;
  IF NEW.status = 'published' THEN
    NEW.published_at := coalesce(NEW.published_at, now());
    NEW.published_by := coalesce(NEW.published_by, auth.uid());
  END IF;
  RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION public.lex_guard_entry_mutation() FROM PUBLIC, anon, authenticated;

-- ---------- Aides internes ----------
CREATE OR REPLACE FUNCTION public.lex_require_named_user()
RETURNS uuid LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = ''
AS $function$
BEGIN
  IF auth.uid() IS NULL OR coalesce(auth.jwt() ->> 'is_anonymous', 'false') = 'true' THEN
    RAISE EXCEPTION 'Compte nominatif requis' USING ERRCODE = '42501';
  END IF;
  RETURN auth.uid();
END;
$function$;

-- Validateur ou arbitre : rôle exact, MFA et compétence dans la langue (F6).
CREATE OR REPLACE FUNCTION public.lex_require_reviewer(p_commune uuid, p_role text, p_language text)
RETURNS uuid LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = ''
AS $function$
DECLARE v_uid uuid := public.lex_require_named_user();
BEGIN
  IF NOT public.lex_has_role(p_commune, ARRAY[p_role]) OR coalesce(auth.jwt() ->> 'aal', '') <> 'aal2'
     OR NOT EXISTS (SELECT 1 FROM public.lex_user_roles r
                    WHERE r.commune_id = p_commune AND r.user_id = v_uid AND r.role = p_role
                      AND r.revoked_at IS NULL AND (r.expires_at IS NULL OR r.expires_at > now())
                      AND p_language = ANY (r.competence_languages)) THEN
    RAISE EXCEPTION 'Rôle %, MFA et compétence dans la langue requis', p_role USING ERRCODE = '42501';
  END IF;
  RETURN v_uid;
END;
$function$;

CREATE OR REPLACE FUNCTION public.lex_check_keys(p_obj jsonb, p_required text[], p_optional text[])
RETURNS void LANGUAGE plpgsql IMMUTABLE SET search_path = ''
AS $function$
BEGIN
  IF p_obj IS NULL OR jsonb_typeof(p_obj) <> 'object'
     OR EXISTS (SELECT 1 FROM jsonb_object_keys(p_obj) k WHERE k <> ALL (p_required || p_optional))
     OR EXISTS (SELECT 1 FROM unnest(p_required) k WHERE coalesce(btrim(p_obj ->> k), '') = '') THEN
    RAISE EXCEPTION 'Payload mal structuré (requis : %)', p_required USING ERRCODE = '22023';
  END IF;
END;
$function$;

-- Entrée utilisable depuis une commune : la sienne, ou une entrée globale publiée.
CREATE OR REPLACE FUNCTION public.lex_entry_language(p_commune uuid, p_entry uuid)
RETURNS text LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = ''
AS $function$
DECLARE v text;
BEGIN
  SELECT e.language_code INTO v FROM public.lex_entries e
  WHERE e.id = p_entry AND (e.commune_id = p_commune OR (e.commune_id IS NULL AND e.status = 'published'));
  IF v IS NULL THEN RAISE EXCEPTION 'Entrée inconnue pour cette commune' USING ERRCODE = '22023'; END IF;
  RETURN v;
END;
$function$;

-- Valide la structure du payload et renvoie la langue qui fixe la compétence exigée (F5).
CREATE OR REPLACE FUNCTION public.lex_validate_payload(p_type text, p_commune uuid, p_target uuid, p jsonb)
RETURNS text LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = ''
AS $function$
DECLARE
  v_lang text;
  v_item jsonb;
  v_revision integer;
BEGIN
  IF p_type IN ('new_entry', 'correction') THEN
    PERFORM public.lex_check_keys(p, ARRAY['entry', 'senses', 'sources'],
      CASE p_type WHEN 'correction' THEN ARRAY['base_revision'] ELSE '{}'::text[] END);
    PERFORM public.lex_check_keys(p -> 'entry', ARRAY['language_code', 'lemma', 'entry_kind', 'visibility'],
      ARRAY['part_of_speech', 'register', 'domain_category_id', 'pronunciation_ipa', 'pronunciation_guide', 'notes']);
    IF jsonb_typeof(p -> 'senses') <> 'array' OR jsonb_array_length(p -> 'senses') = 0
       OR jsonb_typeof(p -> 'sources') <> 'array' OR jsonb_array_length(p -> 'sources') = 0 THEN
      RAISE EXCEPTION 'Au moins un sens et une source sont requis' USING ERRCODE = '22023';
    END IF;
    IF p -> 'entry' ->> 'entry_kind' NOT IN ('word', 'locution', 'expression', 'idiom', 'proverb', 'formula')
       OR p -> 'entry' ->> 'visibility' NOT IN ('private', 'commune', 'public') THEN
      RAISE EXCEPTION 'Type d''entrée ou visibilité inconnus' USING ERRCODE = '22023';
    END IF;
    FOR v_item IN SELECT * FROM jsonb_array_elements(p -> 'senses') LOOP
      PERFORM public.lex_check_keys(v_item, ARRAY['definition'],
        ARRAY['context_label', 'register', 'usage_note', 'disambiguation_hint']);
    END LOOP;
    FOR v_item IN SELECT * FROM jsonb_array_elements(p -> 'sources') LOOP
      PERFORM public.lex_check_keys(v_item, ARRAY['source_id'], ARRAY['evidence_note']);
      IF NOT EXISTS (SELECT 1 FROM public.lex_sources s WHERE s.id = (v_item ->> 'source_id')::uuid
                     AND (s.commune_id IS NULL OR s.commune_id = p_commune)) THEN
        RAISE EXCEPTION 'Source inconnue pour cette commune' USING ERRCODE = '22023';
      END IF;
    END LOOP;
    v_lang := p -> 'entry' ->> 'language_code';
    IF p_type = 'correction' THEN
      SELECT e.revision INTO v_revision FROM public.lex_entries e
      WHERE e.id = p_target AND e.commune_id = p_commune AND e.status = 'published' AND e.language_code = v_lang;
      IF v_revision IS NULL OR v_revision IS DISTINCT FROM (p ->> 'base_revision')::integer THEN
        RAISE EXCEPTION 'Entrée à corriger introuvable ou révision périmée' USING ERRCODE = '22023';
      END IF;
    END IF;
  ELSIF p_type = 'translation' THEN
    PERFORM public.lex_check_keys(p, ARRAY['source_sense_id', 'target_language_code', 'target_text'],
      ARRAY['target_entry_id', 'context_label', 'source_id']);
    v_lang := public.lex_entry_language(p_commune,
      (SELECT s.entry_id FROM public.lex_senses s WHERE s.id = (p ->> 'source_sense_id')::uuid));
    IF p ->> 'target_entry_id' IS NOT NULL THEN
      PERFORM public.lex_entry_language(p_commune, (p ->> 'target_entry_id')::uuid);
    END IF;
  ELSIF p_type = 'variant' THEN
    PERFORM public.lex_check_keys(p, ARRAY['variant', 'variant_kind'],
      ARRAY['locality_id', 'pronunciation_ipa', 'notes', 'is_preferred', 'source_id']);
    PERFORM (p ->> 'variant_kind')::public.lex_variant_kind;
    v_lang := public.lex_entry_language(p_commune, p_target);
  ELSIF p_type = 'example' THEN
    PERFORM public.lex_check_keys(p, ARRAY['sense_id', 'language_code', 'sentence'],
      ARRAY['translation', 'context_label', 'locality_name', 'source_id']);
    v_lang := public.lex_entry_language(p_commune,
      (SELECT s.entry_id FROM public.lex_senses s WHERE s.id = (p ->> 'sense_id')::uuid));
  ELSIF p_type = 'source' THEN
    PERFORM public.lex_check_keys(p, ARRAY['title', 'source_type', 'access_level', 'language_code'],
      ARRAY['author_name', 'citation', 'reference_url', 'publisher', 'publication_year', 'reliability_level']);
    -- Un locuteur identifié est une source interview ou expert avec un nom.
    IF p ->> 'source_type' IN ('interview', 'expert') AND coalesce(btrim(p ->> 'author_name'), '') = '' THEN
      RAISE EXCEPTION 'Le nom du locuteur est requis' USING ERRCODE = '22023';
    END IF;
    v_lang := p ->> 'language_code';
  ELSIF p_type = 'relation' THEN
    PERFORM public.lex_check_keys(p, ARRAY['entry_id', 'related_entry_id', 'relation_type'], '{}');
    v_lang := public.lex_entry_language(p_commune, (p ->> 'entry_id')::uuid);
    PERFORM public.lex_entry_language(p_commune, (p ->> 'related_entry_id')::uuid);
  ELSIF p_type = 'orthographic_rule' THEN
    PERFORM public.lex_check_keys(p, ARRAY['language_code', 'pattern', 'replacement', 'priority'], '{}');
    v_lang := p ->> 'language_code';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.lex_languages l WHERE l.code = v_lang) THEN
    RAISE EXCEPTION 'Langue inconnue' USING ERRCODE = '22023';
  END IF;
  RETURN v_lang;
END;
$function$;

-- ---------- Circuit ----------
CREATE OR REPLACE FUNCTION public.lex_submit(p_contribution_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $function$
DECLARE v_uid uuid := public.lex_require_named_user(); c public.lex_contributions;
BEGIN
  SELECT * INTO c FROM public.lex_contributions WHERE id = p_contribution_id FOR NO KEY UPDATE;
  IF c.id IS NULL OR c.submitter_id IS DISTINCT FROM v_uid OR NOT public.lex_has_role(c.commune_id,
       ARRAY['lex_contributor','lex_validator','lex_arbitrator','lex_manager','lex_admin']::text[]) THEN
    RAISE EXCEPTION 'Seul l''auteur habilité soumet son brouillon' USING ERRCODE = '42501';
  END IF;
  IF c.status <> 'draft' THEN RAISE EXCEPTION 'Seul un brouillon se soumet' USING ERRCODE = '55000'; END IF;
  UPDATE public.lex_contributions SET status = 'submitted', submitted_at = now(),
    language_code = public.lex_validate_payload(c.contribution_type, c.commune_id, c.target_entry_id, c.payload)
  WHERE id = c.id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.lex_review(p_contribution_id uuid, p_decision public.lex_validation_decision, p_comment text DEFAULT NULL)
RETURNS public.lex_contribution_status LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $function$
DECLARE v_uid uuid; c public.lex_contributions; v_status public.lex_contribution_status;
BEGIN
  PERFORM public.lex_require_named_user();
  SELECT * INTO c FROM public.lex_contributions WHERE id = p_contribution_id FOR NO KEY UPDATE;
  IF c.id IS NULL OR NOT public.lex_has_role(c.commune_id) THEN
    RAISE EXCEPTION 'Contribution inaccessible' USING ERRCODE = '42501';
  END IF;
  IF c.status NOT IN ('submitted', 'in_review') THEN
    RAISE EXCEPTION 'Cette contribution n''est pas en relecture' USING ERRCODE = '55000';
  END IF;
  v_uid := public.lex_require_reviewer(c.commune_id, 'lex_validator', c.language_code);
  IF v_uid = c.submitter_id OR v_uid = c.ai_requested_by THEN
    RAISE EXCEPTION 'Ni l''auteur ni le demandeur ne valident' USING ERRCODE = '42501';
  END IF;
  IF p_decision IN ('reject', 'request_changes') AND coalesce(btrim(p_comment), '') = '' THEN
    RAISE EXCEPTION 'Un commentaire est obligatoire' USING ERRCODE = '22023';
  END IF;
  INSERT INTO public.lex_validations (contribution_id, commune_id, validator_id, decision, comments, validation_round)
  VALUES (c.id, c.commune_id, v_uid, p_decision, p_comment, c.current_round);
  IF p_decision = 'request_changes' THEN
    UPDATE public.lex_contributions SET status = 'draft', current_round = current_round + 1, submitted_at = NULL WHERE id = c.id;
  END IF;
  SELECT status INTO v_status FROM public.lex_contributions WHERE id = c.id;
  RETURN v_status;
END;
$function$;

-- L'arbitre rejette ou renvoie en brouillon : il ne remplace jamais une des deux approbations.
CREATE OR REPLACE FUNCTION public.lex_arbitrate(p_contribution_id uuid, p_outcome text, p_reason text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $function$
DECLARE v_uid uuid; c public.lex_contributions;
BEGIN
  PERFORM public.lex_require_named_user();
  SELECT * INTO c FROM public.lex_contributions WHERE id = p_contribution_id FOR NO KEY UPDATE;
  IF c.id IS NULL OR NOT public.lex_has_role(c.commune_id) THEN
    RAISE EXCEPTION 'Contribution inaccessible' USING ERRCODE = '42501';
  END IF;
  IF c.status <> 'arbitration' THEN RAISE EXCEPTION 'Aucun arbitrage ouvert' USING ERRCODE = '55000'; END IF;
  v_uid := public.lex_require_reviewer(c.commune_id, 'lex_arbitrator', c.language_code);
  IF v_uid = c.submitter_id OR v_uid = c.ai_requested_by OR EXISTS (
       SELECT 1 FROM public.lex_validations v WHERE v.contribution_id = c.id
         AND v.validation_round = c.current_round AND v.validator_id = v_uid) THEN
    RAISE EXCEPTION 'L''arbitre doit être indépendant de ce dossier' USING ERRCODE = '42501';
  END IF;
  INSERT INTO public.lex_arbitrations (contribution_id, commune_id, arbiter_id, validation_round, outcome, reason)
  VALUES (c.id, c.commune_id, v_uid, c.current_round, p_outcome, p_reason);
  IF p_outcome = 'reject' THEN
    UPDATE public.lex_contributions SET status = 'rejected', resolved_at = now(), resolved_by = v_uid, resolution_note = p_reason WHERE id = c.id;
  ELSE
    UPDATE public.lex_contributions SET status = 'draft', current_round = current_round + 1, submitted_at = NULL WHERE id = c.id;
  END IF;
END;
$function$;

-- Seule porte de publication. Renvoie l'identifiant de l'objet publié.
CREATE OR REPLACE FUNCTION public.lex_publish(p_contribution_id uuid)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $function$
DECLARE
  v_uid uuid := public.lex_require_named_user();
  c public.lex_contributions;
  p jsonb; e jsonb; v_item jsonb;
  v_id uuid;
  v_second uuid;
  v_count integer;
  v_n integer := 0;
BEGIN
  SELECT * INTO c FROM public.lex_contributions WHERE id = p_contribution_id FOR NO KEY UPDATE;
  IF c.id IS NULL OR NOT public.lex_can_manage(c.commune_id) THEN
    RAISE EXCEPTION 'Publication réservée au gestionnaire' USING ERRCODE = '42501';
  END IF;
  SELECT count(DISTINCT validator_id), (array_agg(validator_id ORDER BY created_at DESC))[1] INTO v_count, v_second
  FROM public.lex_validations
  WHERE contribution_id = c.id AND validation_round = c.current_round AND decision = 'approve'
    AND validator_id IS DISTINCT FROM c.submitter_id AND validator_id IS DISTINCT FROM c.ai_requested_by;
  IF c.status <> 'approved' OR v_count < 2 THEN
    RAISE EXCEPTION 'Deux approbations indépendantes sont requises' USING ERRCODE = '55000';
  END IF;
  p := c.payload;
  PERFORM public.lex_validate_payload(c.contribution_type, c.commune_id, c.target_entry_id, p);

  IF c.contribution_type IN ('new_entry', 'correction') THEN
    e := p -> 'entry';
    IF c.contribution_type = 'new_entry' THEN
      INSERT INTO public.lex_entries (commune_id, language_code, lemma, entry_kind, visibility,
        part_of_speech, register, domain_category_id, pronunciation_ipa, pronunciation_guide, notes,
        status, created_by, published_by, published_at, metadata)
      VALUES (c.commune_id, e ->> 'language_code', e ->> 'lemma', e ->> 'entry_kind', e ->> 'visibility',
        e ->> 'part_of_speech', e ->> 'register', (e ->> 'domain_category_id')::uuid, e ->> 'pronunciation_ipa',
        e ->> 'pronunciation_guide', e ->> 'notes', 'published', c.submitter_id, v_uid, now(),
        CASE WHEN c.ai_generated THEN jsonb_build_object('origin', 'ai_suggestion_human_validated') ELSE '{}'::jsonb END)
      RETURNING id INTO v_id;
    ELSE
      v_id := c.target_entry_id;
      -- Verrou : deux corrections de la même révision ne passent pas toutes les deux.
      PERFORM 1 FROM public.lex_entries WHERE id = v_id AND revision = (p ->> 'base_revision')::integer FOR UPDATE;
      IF NOT FOUND THEN RAISE EXCEPTION 'Révision périmée' USING ERRCODE = '55000'; END IF;
      UPDATE public.lex_entries SET lemma = e ->> 'lemma',
        entry_kind = e ->> 'entry_kind', visibility = e ->> 'visibility', part_of_speech = e ->> 'part_of_speech',
        register = e ->> 'register', domain_category_id = (e ->> 'domain_category_id')::uuid,
        pronunciation_ipa = e ->> 'pronunciation_ipa', pronunciation_guide = e ->> 'pronunciation_guide',
        notes = e ->> 'notes', updated_by = c.submitter_id, published_by = v_uid, published_at = now(), revision = revision + 1
      WHERE id = v_id;
      -- Un sens retiré ne doit pas emporter en cascade ses traductions et exemples.
      v_count := jsonb_array_length(p -> 'senses');
      IF EXISTS (SELECT 1 FROM public.lex_senses s WHERE s.entry_id = v_id AND s.sense_number > v_count
                 AND (EXISTS (SELECT 1 FROM public.lex_translations t WHERE t.source_sense_id = s.id)
                      OR EXISTS (SELECT 1 FROM public.lex_examples x WHERE x.sense_id = s.id))) THEN
        RAISE EXCEPTION 'Un sens portant des traductions ou exemples ne peut pas être retiré' USING ERRCODE = '55000';
      END IF;
      DELETE FROM public.lex_senses WHERE entry_id = v_id AND sense_number > v_count;
      DELETE FROM public.lex_entry_sources WHERE entry_id = v_id;
    END IF;
    FOR v_item IN SELECT * FROM jsonb_array_elements(p -> 'senses') LOOP
      v_n := v_n + 1;
      INSERT INTO public.lex_senses (entry_id, sense_number, definition, context_label, register, usage_note, disambiguation_hint, created_by)
      VALUES (v_id, v_n, v_item ->> 'definition', v_item ->> 'context_label', v_item ->> 'register',
              v_item ->> 'usage_note', v_item ->> 'disambiguation_hint', c.submitter_id)
      ON CONFLICT (entry_id, sense_number) DO UPDATE SET definition = excluded.definition,
        context_label = excluded.context_label, register = excluded.register,
        usage_note = excluded.usage_note, disambiguation_hint = excluded.disambiguation_hint;
    END LOOP;
    FOR v_item IN SELECT * FROM jsonb_array_elements(p -> 'sources') LOOP
      INSERT INTO public.lex_entry_sources (entry_id, source_id, evidence_note)
      VALUES (v_id, (v_item ->> 'source_id')::uuid, v_item ->> 'evidence_note');
    END LOOP;
  ELSIF c.contribution_type = 'translation' THEN
    INSERT INTO public.lex_translations (commune_id, source_sense_id, target_language_code, target_text, target_entry_id,
      context_label, source_id, status, created_by, validated_by)
    VALUES (c.commune_id, (p ->> 'source_sense_id')::uuid, p ->> 'target_language_code', p ->> 'target_text',
      (p ->> 'target_entry_id')::uuid, p ->> 'context_label', (p ->> 'source_id')::uuid, 'validated', c.submitter_id, v_second)
    RETURNING id INTO v_id;
  ELSIF c.contribution_type = 'variant' THEN
    INSERT INTO public.lex_variants (commune_id, entry_id, variant, variant_kind, locality_id, pronunciation_ipa, notes,
      is_preferred, source_id, status, created_by, validated_by)
    VALUES (c.commune_id, c.target_entry_id, p ->> 'variant', (p ->> 'variant_kind')::public.lex_variant_kind,
      (p ->> 'locality_id')::uuid, p ->> 'pronunciation_ipa', p ->> 'notes', coalesce((p ->> 'is_preferred')::boolean, false),
      (p ->> 'source_id')::uuid, 'validated', c.submitter_id, v_second)
    RETURNING id INTO v_id;
  ELSIF c.contribution_type = 'example' THEN
    INSERT INTO public.lex_examples (commune_id, sense_id, language_code, sentence, translation, context_label, locality_name,
      source_id, status, created_by, validated_by)
    VALUES (c.commune_id, (p ->> 'sense_id')::uuid, p ->> 'language_code', p ->> 'sentence', p ->> 'translation',
      p ->> 'context_label', p ->> 'locality_name', (p ->> 'source_id')::uuid, 'validated', c.submitter_id, v_second)
    RETURNING id INTO v_id;
  ELSIF c.contribution_type = 'source' THEN
    INSERT INTO public.lex_sources (commune_id, title, source_type, access_level, language_code, author_name, citation,
      reference_url, publisher, publication_year, reliability_level, created_by)
    VALUES (c.commune_id, p ->> 'title', p ->> 'source_type', p ->> 'access_level', p ->> 'language_code', p ->> 'author_name',
      p ->> 'citation', p ->> 'reference_url', p ->> 'publisher', (p ->> 'publication_year')::integer,
      (p ->> 'reliability_level')::smallint, c.submitter_id)
    RETURNING id INTO v_id;
  ELSIF c.contribution_type = 'relation' THEN
    INSERT INTO public.lex_relations (commune_id, entry_id, related_entry_id, relation_type, status, created_by, validated_by)
    VALUES (c.commune_id, (p ->> 'entry_id')::uuid, (p ->> 'related_entry_id')::uuid, p ->> 'relation_type',
      'validated', c.submitter_id, v_second)
    RETURNING id INTO v_id;
  ELSE
    INSERT INTO public.lex_orthographic_rules (commune_id, language_code, pattern, replacement, priority, status, created_by, validated_by)
    VALUES (c.commune_id, p ->> 'language_code', p ->> 'pattern', p ->> 'replacement', (p ->> 'priority')::integer,
      'validated', c.submitter_id, v_second)
    RETURNING id INTO v_id;
  END IF;

  UPDATE public.lex_contributions SET status = 'published', resolved_at = now(), resolved_by = v_uid,
    target_entry_id = CASE WHEN c.contribution_type = 'new_entry' THEN v_id ELSE target_entry_id END
  WHERE id = c.id;
  INSERT INTO public.lex_audit_log (commune_id, actor_id, table_name, record_id, operation, new_data)
  VALUES (c.commune_id, v_uid, 'lex_contributions', c.id::text, 'PUBLISH', jsonb_build_object('published_id', v_id));
  RETURN v_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.lex_withdraw(p_kind text, p_id uuid, p_reason text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $function$
DECLARE v_uid uuid := public.lex_require_named_user(); v_table text; v_commune uuid;
BEGIN
  v_table := CASE p_kind WHEN 'entry' THEN 'lex_entries' WHEN 'translation' THEN 'lex_translations'
    WHEN 'variant' THEN 'lex_variants' WHEN 'example' THEN 'lex_examples' WHEN 'relation' THEN 'lex_relations'
    WHEN 'orthographic_rule' THEN 'lex_orthographic_rules' END;
  IF v_table IS NULL OR coalesce(btrim(p_reason), '') = '' THEN
    RAISE EXCEPTION 'Type connu et motif obligatoires' USING ERRCODE = '22023';
  END IF;
  EXECUTE format('SELECT commune_id FROM public.%I WHERE id = $1 FOR UPDATE', v_table) INTO v_commune USING p_id;
  IF NOT public.lex_can_manage(v_commune) THEN
    RAISE EXCEPTION 'Retrait réservé au gestionnaire' USING ERRCODE = '42501';
  END IF;
  IF p_kind = 'entry' THEN
    UPDATE public.lex_entries SET status = 'archived', archived_at = now(), updated_by = v_uid WHERE id = p_id;
  ELSE
    EXECUTE format('UPDATE public.%I SET status = ''archived'' WHERE id = $1', v_table) USING p_id;
  END IF;
  INSERT INTO public.lex_audit_log (commune_id, actor_id, table_name, record_id, operation, new_data)
  VALUES (v_commune, v_uid, v_table, p_id::text, 'WITHDRAW', jsonb_build_object('reason', p_reason));
END;
$function$;

-- Crée le brouillon d'une correction ; la révision de référence est fixée par la base.
CREATE OR REPLACE FUNCTION public.lex_correct(p_entry_id uuid, p_payload jsonb)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $function$
DECLARE v_uid uuid := public.lex_require_named_user(); v_commune uuid; v_revision integer; v_id uuid;
BEGIN
  SELECT commune_id, revision INTO v_commune, v_revision FROM public.lex_entries WHERE id = p_entry_id AND status = 'published';
  IF v_commune IS NULL OR NOT public.lex_has_role(v_commune,
       ARRAY['lex_contributor','lex_validator','lex_arbitrator','lex_manager','lex_admin']::text[]) THEN
    RAISE EXCEPTION 'Correction impossible sur cette entrée' USING ERRCODE = '42501';
  END IF;
  INSERT INTO public.lex_contributions (commune_id, contribution_type, target_entry_id, payload, submitter_id)
  VALUES (v_commune, 'correction', p_entry_id, p_payload || jsonb_build_object('base_revision', v_revision), v_uid)
  RETURNING id INTO v_id;
  RETURN v_id;
END;
$function$;

-- ---------- Surface RPC : liste fermée ----------
REVOKE ALL ON FUNCTION
  public.lex_require_named_user(), public.lex_require_reviewer(uuid, text, text), public.lex_check_keys(jsonb, text[], text[]),
  public.lex_entry_language(uuid, uuid), public.lex_validate_payload(text, uuid, uuid, jsonb),
  public.lex_submit(uuid), public.lex_review(uuid, public.lex_validation_decision, text), public.lex_arbitrate(uuid, text, text),
  public.lex_publish(uuid), public.lex_withdraw(text, uuid, text), public.lex_correct(uuid, jsonb)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION
  public.lex_submit(uuid), public.lex_review(uuid, public.lex_validation_decision, text), public.lex_arbitrate(uuid, text, text),
  public.lex_publish(uuid), public.lex_withdraw(text, uuid, text), public.lex_correct(uuid, jsonb)
  TO authenticated;

COMMIT;
