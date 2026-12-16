-- ============================================================================
-- NE JAMAIS REJOUER SUR LA PRODUCTION. NE JAMAIS COPIER DANS supabase/migrations/.
-- Baseline RECONSTRUITE à partir du catalogue de production (requête en lecture seule du 2026-12-15,
-- projet fimela-vision-officiel). Ce N'EST PAS un pg_dump : elle sert uniquement à bâtir un
-- PostgreSQL de recette (CI) sur lequel appliquer les migrations.
-- Périmètre : objets lex_* uniquement (13 tables, 4 enums, fonctions, triggers, RLS, policies, droits).
-- Prérequis fournis par le banc de test (stubs) : public.communes, public.profiles, auth.*, rôles anon/authenticated/service_role.
-- Elle reflète l'état APRÈS les 3 migrations Lexicon du dépôt (rôles, durcissement, sérialisation) : ne pas les rejouer ensuite.
-- LIMITES CONNUES (à compléter par un export pg_dump) :
--   * colonnes générées (normalized_lemma, normalized_variant) : déduites du DEFAULT exporté, à confirmer par pg_dump ;
--   * policies : le caractère PERMISSIVE/RESTRICTIVE n'est pas exporté (PERMISSIVE supposé) ;
--   * ACL d'exécution des fonctions et droits de colonnes non rejoués.
-- ============================================================================
SET check_function_bodies = off;

-- ---------- Types énumérés ----------
CREATE TYPE public.lex_contribution_status AS ENUM ('draft', 'submitted', 'in_review', 'approved', 'rejected', 'arbitration', 'published', 'withdrawn');
CREATE TYPE public.lex_entry_status AS ENUM ('draft', 'submitted', 'in_review', 'approved', 'published', 'rejected', 'archived');
CREATE TYPE public.lex_validation_decision AS ENUM ('approve', 'reject', 'request_changes', 'abstain');
CREATE TYPE public.lex_variant_kind AS ENUM ('orthographic', 'phonetic', 'regional', 'colloquial', 'historical', 'other');

-- ---------- Tables (colonnes) ----------
CREATE TABLE public.lex_audit_log (
  actor_id uuid,
  commune_id uuid,
  id bigint NOT NULL,
  new_data jsonb,
  occurred_at timestamp with time zone NOT NULL DEFAULT now(),
  old_data jsonb,
  operation text NOT NULL,
  record_id text,
  request_id text,
  table_name text NOT NULL
);
CREATE TABLE public.lex_categories (
  commune_id uuid,
  created_at timestamp with time zone NOT NULL DEFAULT now(),
  created_by uuid,
  description text,
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  is_active boolean NOT NULL DEFAULT true,
  is_global boolean NOT NULL DEFAULT false,
  name text NOT NULL,
  parent_id uuid,
  slug text NOT NULL,
  sort_order integer NOT NULL DEFAULT 0,
  updated_at timestamp with time zone NOT NULL DEFAULT now()
);
CREATE TABLE public.lex_contributions (
  ai_generated boolean NOT NULL DEFAULT false,
  ai_model text,
  ai_prompt_version text,
  ai_provider text,
  commune_id uuid NOT NULL,
  contribution_type text NOT NULL,
  created_at timestamp with time zone NOT NULL DEFAULT now(),
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  payload jsonb NOT NULL,
  resolution_note text,
  resolved_at timestamp with time zone,
  resolved_by uuid,
  status lex_contribution_status NOT NULL DEFAULT 'draft'::lex_contribution_status,
  submitted_at timestamp with time zone,
  submitter_id uuid,
  target_entry_id uuid,
  updated_at timestamp with time zone NOT NULL DEFAULT now()
);
CREATE TABLE public.lex_entries (
  archived_at timestamp with time zone,
  audio_url text,
  commune_id uuid NOT NULL,
  created_at timestamp with time zone NOT NULL DEFAULT now(),
  created_by uuid,
  domain_category_id uuid,
  grammatical_gender text,
  grammatical_number text,
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  is_canonical boolean NOT NULL DEFAULT false,
  language_code text NOT NULL,
  lemma text NOT NULL,
  metadata jsonb NOT NULL DEFAULT '{}'::jsonb,
  normalized_lemma text GENERATED ALWAYS AS (lower(btrim(lemma))) STORED,
  notes text,
  part_of_speech text,
  pronunciation_guide text,
  pronunciation_ipa text,
  published_at timestamp with time zone,
  published_by uuid,
  register text,
  search_document tsvector,
  status lex_entry_status NOT NULL DEFAULT 'draft'::lex_entry_status,
  updated_at timestamp with time zone NOT NULL DEFAULT now(),
  updated_by uuid,
  visibility text NOT NULL DEFAULT 'private'::text
);
CREATE TABLE public.lex_entry_sources (
  created_at timestamp with time zone NOT NULL DEFAULT now(),
  entry_id uuid NOT NULL,
  evidence_note text,
  source_id uuid NOT NULL
);
CREATE TABLE public.lex_examples (
  commune_id uuid NOT NULL,
  context_label text,
  created_at timestamp with time zone NOT NULL DEFAULT now(),
  created_by uuid,
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  language_code text NOT NULL,
  locality_name text,
  sense_id uuid NOT NULL,
  sentence text NOT NULL,
  source_id uuid,
  status text NOT NULL DEFAULT 'draft'::text,
  translation text,
  updated_at timestamp with time zone NOT NULL DEFAULT now(),
  validated_by uuid
);
CREATE TABLE public.lex_languages (
  code text NOT NULL,
  created_at timestamp with time zone NOT NULL DEFAULT now(),
  family text,
  is_active boolean NOT NULL DEFAULT true,
  is_source_language boolean NOT NULL DEFAULT true,
  is_target_language boolean NOT NULL DEFAULT true,
  metadata jsonb NOT NULL DEFAULT '{}'::jsonb,
  name text NOT NULL,
  native_name text,
  script text NOT NULL DEFAULT 'Latn'::text,
  updated_at timestamp with time zone NOT NULL DEFAULT now()
);
CREATE TABLE public.lex_senses (
  confidence numeric(4,3),
  context_label text,
  created_at timestamp with time zone NOT NULL DEFAULT now(),
  created_by uuid,
  definition text NOT NULL,
  entry_id uuid NOT NULL,
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  register text,
  sense_number integer NOT NULL DEFAULT 1,
  updated_at timestamp with time zone NOT NULL DEFAULT now(),
  usage_note text
);
CREATE TABLE public.lex_sources (
  access_level text NOT NULL DEFAULT 'internal'::text,
  author_name text,
  citation text,
  commune_id uuid,
  created_at timestamp with time zone NOT NULL DEFAULT now(),
  created_by uuid,
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  language_code text,
  locality_name text,
  metadata jsonb NOT NULL DEFAULT '{}'::jsonb,
  publication_year integer,
  publisher text,
  reference_url text,
  reliability_level smallint,
  source_type text NOT NULL DEFAULT 'other'::text,
  title text NOT NULL
);
CREATE TABLE public.lex_translations (
  commune_id uuid NOT NULL,
  confidence numeric(4,3),
  context_label text,
  created_at timestamp with time zone NOT NULL DEFAULT now(),
  created_by uuid,
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  source_id uuid,
  source_sense_id uuid NOT NULL,
  status text NOT NULL DEFAULT 'draft'::text,
  target_entry_id uuid,
  target_language_code text NOT NULL,
  target_text text NOT NULL,
  translation_type text NOT NULL DEFAULT 'equivalent'::text,
  updated_at timestamp with time zone NOT NULL DEFAULT now(),
  validated_by uuid
);
CREATE TABLE public.lex_user_roles (
  commune_id uuid NOT NULL,
  expires_at timestamp with time zone,
  granted_at timestamp with time zone NOT NULL DEFAULT now(),
  granted_by uuid,
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  reason text,
  revoked_at timestamp with time zone,
  role text NOT NULL,
  user_id uuid NOT NULL
);
CREATE TABLE public.lex_validations (
  comments text,
  commune_id uuid NOT NULL,
  contribution_id uuid NOT NULL,
  created_at timestamp with time zone NOT NULL DEFAULT now(),
  decision lex_validation_decision NOT NULL,
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  validation_round smallint NOT NULL DEFAULT 1,
  validator_id uuid NOT NULL
);
CREATE TABLE public.lex_variants (
  commune_id uuid NOT NULL,
  created_at timestamp with time zone NOT NULL DEFAULT now(),
  created_by uuid,
  entry_id uuid NOT NULL,
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  is_preferred boolean NOT NULL DEFAULT false,
  locality_code text,
  locality_name text,
  normalized_variant text GENERATED ALWAYS AS (lower(btrim(variant))) STORED,
  notes text,
  pronunciation_ipa text,
  status text NOT NULL DEFAULT 'proposed'::text,
  updated_at timestamp with time zone NOT NULL DEFAULT now(),
  validated_by uuid,
  variant text NOT NULL,
  variant_kind lex_variant_kind NOT NULL DEFAULT 'orthographic'::lex_variant_kind
);

-- ---------- Contraintes (PK/UNIQUE, puis CHECK, puis FK) ----------
ALTER TABLE public.lex_audit_log ADD CONSTRAINT lex_audit_log_pkey PRIMARY KEY (id);
ALTER TABLE public.lex_categories ADD CONSTRAINT lex_categories_pkey PRIMARY KEY (id);
ALTER TABLE public.lex_contributions ADD CONSTRAINT lex_contributions_pkey PRIMARY KEY (id);
ALTER TABLE public.lex_entries ADD CONSTRAINT lex_entries_pkey PRIMARY KEY (id);
ALTER TABLE public.lex_entry_sources ADD CONSTRAINT lex_entry_sources_pkey PRIMARY KEY (entry_id, source_id);
ALTER TABLE public.lex_examples ADD CONSTRAINT lex_examples_pkey PRIMARY KEY (id);
ALTER TABLE public.lex_languages ADD CONSTRAINT lex_languages_pkey PRIMARY KEY (code);
ALTER TABLE public.lex_senses ADD CONSTRAINT lex_senses_entry_number_unique UNIQUE (entry_id, sense_number);
ALTER TABLE public.lex_senses ADD CONSTRAINT lex_senses_pkey PRIMARY KEY (id);
ALTER TABLE public.lex_sources ADD CONSTRAINT lex_sources_pkey PRIMARY KEY (id);
ALTER TABLE public.lex_translations ADD CONSTRAINT lex_translations_pkey PRIMARY KEY (id);
ALTER TABLE public.lex_user_roles ADD CONSTRAINT lex_user_roles_pkey PRIMARY KEY (id);
ALTER TABLE public.lex_user_roles ADD CONSTRAINT lex_user_roles_unique UNIQUE (commune_id, user_id, role);
ALTER TABLE public.lex_validations ADD CONSTRAINT lex_validations_one_decision_per_validator UNIQUE (contribution_id, validator_id, validation_round);
ALTER TABLE public.lex_validations ADD CONSTRAINT lex_validations_pkey PRIMARY KEY (id);
ALTER TABLE public.lex_variants ADD CONSTRAINT lex_variants_pkey PRIMARY KEY (id);
ALTER TABLE public.lex_audit_log ADD CONSTRAINT lex_audit_log_operation_check CHECK ((operation = ANY (ARRAY['INSERT'::text, 'UPDATE'::text, 'DELETE'::text, 'PUBLISH'::text, 'VALIDATE'::text, 'ROLE_CHANGE'::text])));
ALTER TABLE public.lex_categories ADD CONSTRAINT lex_categories_scope CHECK ((((is_global = true) AND (commune_id IS NULL)) OR ((is_global = false) AND (commune_id IS NOT NULL))));
ALTER TABLE public.lex_contributions ADD CONSTRAINT lex_contributions_contribution_type_check CHECK ((contribution_type = ANY (ARRAY['new_entry'::text, 'correction'::text, 'translation'::text, 'variant'::text, 'example'::text, 'source'::text])));
ALTER TABLE public.lex_contributions ADD CONSTRAINT lex_contributions_payload_object CHECK ((jsonb_typeof(payload) = 'object'::text));
ALTER TABLE public.lex_entries ADD CONSTRAINT lex_entries_lemma_not_blank CHECK ((length(btrim(lemma)) > 0));
ALTER TABLE public.lex_entries ADD CONSTRAINT lex_entries_publish_consistency CHECK ((((status = 'published'::lex_entry_status) AND (published_at IS NOT NULL)) OR (status <> 'published'::lex_entry_status)));
ALTER TABLE public.lex_entries ADD CONSTRAINT lex_entries_register_check CHECK (((register IS NULL) OR (register = ANY (ARRAY['neutral'::text, 'formal'::text, 'informal'::text, 'colloquial'::text, 'technical'::text, 'religious'::text, 'archaic'::text, 'vulgar'::text, 'unknown'::text]))));
ALTER TABLE public.lex_entries ADD CONSTRAINT lex_entries_visibility_check CHECK ((visibility = ANY (ARRAY['private'::text, 'commune'::text, 'public'::text])));
ALTER TABLE public.lex_examples ADD CONSTRAINT lex_examples_sentence_not_blank CHECK ((length(btrim(sentence)) > 0));
ALTER TABLE public.lex_examples ADD CONSTRAINT lex_examples_status_check CHECK ((status = ANY (ARRAY['draft'::text, 'proposed'::text, 'validated'::text, 'rejected'::text, 'archived'::text])));
ALTER TABLE public.lex_languages ADD CONSTRAINT lex_languages_code_format CHECK ((code ~ '^[a-z]{2,3}(-[A-Za-z0-9]+)*$'::text));
ALTER TABLE public.lex_senses ADD CONSTRAINT lex_senses_confidence_check CHECK (((confidence IS NULL) OR ((confidence >= (0)::numeric) AND (confidence <= (1)::numeric))));
ALTER TABLE public.lex_senses ADD CONSTRAINT lex_senses_definition_not_blank CHECK ((length(btrim(definition)) > 0));
ALTER TABLE public.lex_senses ADD CONSTRAINT lex_senses_sense_number_check CHECK ((sense_number > 0));
ALTER TABLE public.lex_sources ADD CONSTRAINT lex_sources_access_level_check CHECK ((access_level = ANY (ARRAY['public'::text, 'internal'::text, 'restricted'::text])));
ALTER TABLE public.lex_sources ADD CONSTRAINT lex_sources_reliability_level_check CHECK (((reliability_level >= 1) AND (reliability_level <= 5)));
ALTER TABLE public.lex_sources ADD CONSTRAINT lex_sources_source_type_check CHECK ((source_type = ANY (ARRAY['book'::text, 'article'::text, 'dictionary'::text, 'interview'::text, 'audio'::text, 'archive'::text, 'official_document'::text, 'expert'::text, 'other'::text])));
ALTER TABLE public.lex_sources ADD CONSTRAINT lex_sources_title_not_blank CHECK ((length(btrim(title)) > 0));
ALTER TABLE public.lex_translations ADD CONSTRAINT lex_translations_confidence_check CHECK (((confidence IS NULL) OR ((confidence >= (0)::numeric) AND (confidence <= (1)::numeric))));
ALTER TABLE public.lex_translations ADD CONSTRAINT lex_translations_status_check CHECK ((status = ANY (ARRAY['draft'::text, 'proposed'::text, 'validated'::text, 'rejected'::text, 'archived'::text])));
ALTER TABLE public.lex_translations ADD CONSTRAINT lex_translations_text_not_blank CHECK ((length(btrim(target_text)) > 0));
ALTER TABLE public.lex_translations ADD CONSTRAINT lex_translations_translation_type_check CHECK ((translation_type = ANY (ARRAY['equivalent'::text, 'literal'::text, 'contextual'::text, 'approximate'::text, 'explanation'::text])));
ALTER TABLE public.lex_user_roles ADD CONSTRAINT lex_user_roles_role_check CHECK ((role = ANY (ARRAY['lex_reader'::text, 'lex_contributor'::text, 'lex_validator'::text, 'lex_arbitrator'::text, 'lex_manager'::text, 'lex_admin'::text])));
ALTER TABLE public.lex_validations ADD CONSTRAINT lex_validations_validation_round_check CHECK ((validation_round > 0));
ALTER TABLE public.lex_variants ADD CONSTRAINT lex_variants_not_blank CHECK ((length(btrim(variant)) > 0));
ALTER TABLE public.lex_variants ADD CONSTRAINT lex_variants_status_check CHECK ((status = ANY (ARRAY['proposed'::text, 'validated'::text, 'rejected'::text, 'archived'::text])));
ALTER TABLE public.lex_categories ADD CONSTRAINT lex_categories_commune_id_fkey FOREIGN KEY (commune_id) REFERENCES communes(id) ON DELETE CASCADE;
ALTER TABLE public.lex_categories ADD CONSTRAINT lex_categories_created_by_fkey FOREIGN KEY (created_by) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.lex_categories ADD CONSTRAINT lex_categories_parent_id_fkey FOREIGN KEY (parent_id) REFERENCES lex_categories(id) ON DELETE SET NULL;
ALTER TABLE public.lex_contributions ADD CONSTRAINT lex_contributions_commune_id_fkey FOREIGN KEY (commune_id) REFERENCES communes(id) ON DELETE CASCADE;
ALTER TABLE public.lex_contributions ADD CONSTRAINT lex_contributions_resolved_by_fkey FOREIGN KEY (resolved_by) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.lex_contributions ADD CONSTRAINT lex_contributions_submitter_id_fkey FOREIGN KEY (submitter_id) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.lex_contributions ADD CONSTRAINT lex_contributions_target_entry_id_fkey FOREIGN KEY (target_entry_id) REFERENCES lex_entries(id) ON DELETE SET NULL;
ALTER TABLE public.lex_entries ADD CONSTRAINT lex_entries_commune_id_fkey FOREIGN KEY (commune_id) REFERENCES communes(id) ON DELETE CASCADE;
ALTER TABLE public.lex_entries ADD CONSTRAINT lex_entries_created_by_fkey FOREIGN KEY (created_by) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.lex_entries ADD CONSTRAINT lex_entries_domain_category_id_fkey FOREIGN KEY (domain_category_id) REFERENCES lex_categories(id) ON DELETE SET NULL;
ALTER TABLE public.lex_entries ADD CONSTRAINT lex_entries_language_code_fkey FOREIGN KEY (language_code) REFERENCES lex_languages(code);
ALTER TABLE public.lex_entries ADD CONSTRAINT lex_entries_published_by_fkey FOREIGN KEY (published_by) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.lex_entries ADD CONSTRAINT lex_entries_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.lex_entry_sources ADD CONSTRAINT lex_entry_sources_entry_id_fkey FOREIGN KEY (entry_id) REFERENCES lex_entries(id) ON DELETE CASCADE;
ALTER TABLE public.lex_entry_sources ADD CONSTRAINT lex_entry_sources_source_id_fkey FOREIGN KEY (source_id) REFERENCES lex_sources(id) ON DELETE CASCADE;
ALTER TABLE public.lex_examples ADD CONSTRAINT lex_examples_commune_id_fkey FOREIGN KEY (commune_id) REFERENCES communes(id) ON DELETE CASCADE;
ALTER TABLE public.lex_examples ADD CONSTRAINT lex_examples_created_by_fkey FOREIGN KEY (created_by) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.lex_examples ADD CONSTRAINT lex_examples_language_code_fkey FOREIGN KEY (language_code) REFERENCES lex_languages(code);
ALTER TABLE public.lex_examples ADD CONSTRAINT lex_examples_sense_id_fkey FOREIGN KEY (sense_id) REFERENCES lex_senses(id) ON DELETE CASCADE;
ALTER TABLE public.lex_examples ADD CONSTRAINT lex_examples_source_id_fkey FOREIGN KEY (source_id) REFERENCES lex_sources(id) ON DELETE SET NULL;
ALTER TABLE public.lex_examples ADD CONSTRAINT lex_examples_validated_by_fkey FOREIGN KEY (validated_by) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.lex_senses ADD CONSTRAINT lex_senses_created_by_fkey FOREIGN KEY (created_by) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.lex_senses ADD CONSTRAINT lex_senses_entry_id_fkey FOREIGN KEY (entry_id) REFERENCES lex_entries(id) ON DELETE CASCADE;
ALTER TABLE public.lex_sources ADD CONSTRAINT lex_sources_commune_id_fkey FOREIGN KEY (commune_id) REFERENCES communes(id) ON DELETE CASCADE;
ALTER TABLE public.lex_sources ADD CONSTRAINT lex_sources_created_by_fkey FOREIGN KEY (created_by) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.lex_sources ADD CONSTRAINT lex_sources_language_code_fkey FOREIGN KEY (language_code) REFERENCES lex_languages(code);
ALTER TABLE public.lex_translations ADD CONSTRAINT lex_translations_commune_id_fkey FOREIGN KEY (commune_id) REFERENCES communes(id) ON DELETE CASCADE;
ALTER TABLE public.lex_translations ADD CONSTRAINT lex_translations_created_by_fkey FOREIGN KEY (created_by) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.lex_translations ADD CONSTRAINT lex_translations_source_id_fkey FOREIGN KEY (source_id) REFERENCES lex_sources(id) ON DELETE SET NULL;
ALTER TABLE public.lex_translations ADD CONSTRAINT lex_translations_source_sense_id_fkey FOREIGN KEY (source_sense_id) REFERENCES lex_senses(id) ON DELETE CASCADE;
ALTER TABLE public.lex_translations ADD CONSTRAINT lex_translations_target_entry_id_fkey FOREIGN KEY (target_entry_id) REFERENCES lex_entries(id) ON DELETE SET NULL;
ALTER TABLE public.lex_translations ADD CONSTRAINT lex_translations_target_language_code_fkey FOREIGN KEY (target_language_code) REFERENCES lex_languages(code);
ALTER TABLE public.lex_translations ADD CONSTRAINT lex_translations_validated_by_fkey FOREIGN KEY (validated_by) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.lex_user_roles ADD CONSTRAINT lex_user_roles_commune_id_fkey FOREIGN KEY (commune_id) REFERENCES communes(id) ON DELETE CASCADE;
ALTER TABLE public.lex_user_roles ADD CONSTRAINT lex_user_roles_granted_by_fkey FOREIGN KEY (granted_by) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.lex_user_roles ADD CONSTRAINT lex_user_roles_user_id_fkey FOREIGN KEY (user_id) REFERENCES profiles(id) ON DELETE CASCADE;
ALTER TABLE public.lex_validations ADD CONSTRAINT lex_validations_commune_id_fkey FOREIGN KEY (commune_id) REFERENCES communes(id) ON DELETE CASCADE;
ALTER TABLE public.lex_validations ADD CONSTRAINT lex_validations_contribution_id_fkey FOREIGN KEY (contribution_id) REFERENCES lex_contributions(id) ON DELETE CASCADE;
ALTER TABLE public.lex_validations ADD CONSTRAINT lex_validations_validator_id_fkey FOREIGN KEY (validator_id) REFERENCES profiles(id) ON DELETE RESTRICT;
ALTER TABLE public.lex_variants ADD CONSTRAINT lex_variants_commune_id_fkey FOREIGN KEY (commune_id) REFERENCES communes(id) ON DELETE CASCADE;
ALTER TABLE public.lex_variants ADD CONSTRAINT lex_variants_created_by_fkey FOREIGN KEY (created_by) REFERENCES profiles(id) ON DELETE SET NULL;
ALTER TABLE public.lex_variants ADD CONSTRAINT lex_variants_entry_id_fkey FOREIGN KEY (entry_id) REFERENCES lex_entries(id) ON DELETE CASCADE;
ALTER TABLE public.lex_variants ADD CONSTRAINT lex_variants_validated_by_fkey FOREIGN KEY (validated_by) REFERENCES profiles(id) ON DELETE SET NULL;

-- ---------- Index (hors index de contraintes) ----------
CREATE INDEX lex_audit_actor_time_idx ON public.lex_audit_log USING btree (actor_id, occurred_at DESC);
CREATE INDEX lex_audit_commune_time_idx ON public.lex_audit_log USING btree (commune_id, occurred_at DESC);
CREATE INDEX lex_categories_parent_idx ON public.lex_categories USING btree (parent_id);
CREATE INDEX lex_contributions_queue_idx ON public.lex_contributions USING btree (commune_id, status, submitted_at);
CREATE INDEX lex_contributions_submitter_idx ON public.lex_contributions USING btree (submitter_id, created_at DESC);
CREATE INDEX lex_entries_category_idx ON public.lex_entries USING btree (domain_category_id);
CREATE INDEX lex_entries_commune_language_idx ON public.lex_entries USING btree (commune_id, language_code, status);
CREATE INDEX lex_entries_created_by_idx ON public.lex_entries USING btree (created_by);
CREATE INDEX lex_entries_normalized_idx ON public.lex_entries USING btree (commune_id, language_code, normalized_lemma);
CREATE INDEX lex_entries_search_gin_idx ON public.lex_entries USING gin (search_document);
CREATE INDEX lex_examples_commune_language_idx ON public.lex_examples USING btree (commune_id, language_code);
CREATE INDEX lex_examples_sense_idx ON public.lex_examples USING btree (sense_id, status);
CREATE INDEX lex_senses_entry_idx ON public.lex_senses USING btree (entry_id);
CREATE INDEX lex_translations_commune_idx ON public.lex_translations USING btree (commune_id, status);
CREATE INDEX lex_translations_source_sense_idx ON public.lex_translations USING btree (source_sense_id);
CREATE INDEX lex_translations_target_idx ON public.lex_translations USING btree (target_language_code, target_text);
CREATE INDEX lex_user_roles_commune_role_active_idx ON public.lex_user_roles USING btree (commune_id, role, revoked_at, expires_at);
CREATE INDEX lex_user_roles_user_commune_idx ON public.lex_user_roles USING btree (user_id, commune_id) WHERE (revoked_at IS NULL);
CREATE INDEX lex_validations_contribution_idx ON public.lex_validations USING btree (contribution_id, validation_round);
CREATE INDEX lex_validations_validator_idx ON public.lex_validations USING btree (validator_id, created_at DESC);
CREATE INDEX lex_variants_entry_idx ON public.lex_variants USING btree (entry_id, status);
CREATE INDEX lex_variants_locality_idx ON public.lex_variants USING btree (commune_id, locality_name);
CREATE INDEX lex_variants_normalized_idx ON public.lex_variants USING btree (commune_id, normalized_variant);
CREATE UNIQUE INDEX lex_categories_commune_slug_uidx ON public.lex_categories USING btree (commune_id, slug) WHERE (NOT is_global);
CREATE UNIQUE INDEX lex_categories_global_slug_uidx ON public.lex_categories USING btree (slug) WHERE is_global;

-- ---------- Fonctions ----------
CREATE OR REPLACE FUNCTION private.lex_adjust_commune_admin_count(p_commune_id uuid, p_delta integer)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_count bigint;
BEGIN
  IF p_commune_id IS NULL OR p_delta NOT IN (-1, 1) THEN
    RAISE EXCEPTION 'Paramètres de compteur administrateur invalides'
      USING ERRCODE = '22023';
  END IF;

  INSERT INTO private.lex_commune_admin_counts (commune_id, active_admin_count)
  VALUES (p_commune_id, 0)
  ON CONFLICT (commune_id) DO NOTHING;

  IF p_delta = 1 THEN
    UPDATE private.lex_commune_admin_counts
       SET active_admin_count = active_admin_count + 1,
           updated_at = clock_timestamp()
     WHERE commune_id = p_commune_id
     RETURNING active_admin_count INTO v_count;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'Compteur administrateur communal introuvable'
        USING ERRCODE = '23503';
    END IF;
    RETURN;
  END IF;

  -- UPDATE ... WHERE count > 1 est atomique. En cas de concurrence PostgreSQL
  -- réévalue le prédicat après attente du verrou de ligne (EvalPlanQual).
  UPDATE private.lex_commune_admin_counts
     SET active_admin_count = active_admin_count - 1,
         updated_at = clock_timestamp()
   WHERE commune_id = p_commune_id
     AND active_admin_count > 1
   RETURNING active_admin_count INTO v_count;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Impossible de retirer le dernier administrateur actif de la commune'
      USING ERRCODE = '23514';
  END IF;
END;
$function$;

CREATE OR REPLACE FUNCTION private.lex_guard_profile_admin_count()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_role record;
BEGIN
  IF TG_OP = 'DELETE' THEN
    IF OLD.actif IS TRUE THEN
      FOR v_role IN
        SELECT commune_id
        FROM public.lex_user_roles
        WHERE user_id = OLD.id
          AND commune_id = OLD.commune_id
          AND role = 'lex_admin'
          AND revoked_at IS NULL
          AND expires_at IS NULL
      LOOP
        PERFORM private.lex_adjust_commune_admin_count(v_role.commune_id, -1);
      END LOOP;
    END IF;
    RETURN OLD;
  END IF;

  IF OLD.actif IS TRUE
     AND (NEW.actif IS DISTINCT FROM TRUE OR NEW.commune_id IS DISTINCT FROM OLD.commune_id) THEN
    FOR v_role IN
      SELECT commune_id
      FROM public.lex_user_roles
      WHERE user_id = OLD.id
        AND commune_id = OLD.commune_id
        AND role = 'lex_admin'
        AND revoked_at IS NULL
        AND expires_at IS NULL
    LOOP
      PERFORM private.lex_adjust_commune_admin_count(v_role.commune_id, -1);
    END LOOP;
  END IF;

  IF OLD.actif IS DISTINCT FROM TRUE
     AND NEW.actif IS TRUE
     AND NEW.commune_id IS NOT DISTINCT FROM OLD.commune_id THEN
    FOR v_role IN
      SELECT commune_id
      FROM public.lex_user_roles
      WHERE user_id = NEW.id
        AND commune_id = NEW.commune_id
        AND role = 'lex_admin'
        AND revoked_at IS NULL
        AND expires_at IS NULL
    LOOP
      PERFORM private.lex_adjust_commune_admin_count(v_role.commune_id, 1);
    END LOOP;
  END IF;

  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION private.lex_guard_user_role_mutation()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_actor uuid := auth.uid();
  v_is_admin boolean := false;
  v_is_manager boolean := false;
  v_target_commune uuid;
  v_target_active boolean;
  v_target_role text;
  v_old_active boolean := false;
  v_new_active boolean := false;
BEGIN
  IF TG_OP = 'INSERT' THEN
    -- Le verrou du profil sérialise une attribution avec sa désactivation
    -- ou son transfert communal, y compris via service_role.
    SELECT p.commune_id, p.actif, p.role
      INTO v_target_commune, v_target_active, v_target_role
    FROM public.profiles AS p
    WHERE p.id = NEW.user_id
    FOR UPDATE;

    IF NOT FOUND OR v_target_commune IS DISTINCT FROM NEW.commune_id OR v_target_active IS DISTINCT FROM true THEN
      RAISE EXCEPTION 'Le compte cible doit avoir un profil actif dans cette commune'
        USING ERRCODE = '23514';
    END IF;

    IF NEW.role = 'lex_admin' AND NEW.expires_at IS NOT NULL THEN
      RAISE EXCEPTION 'Le rôle lex_admin ne peut pas expirer ; utilisez une révocation explicite'
        USING ERRCODE = '22023';
    END IF;

    IF v_actor IS NOT NULL THEN
      v_is_admin := public.lex_has_role(NEW.commune_id, ARRAY['lex_admin']::text[]);
      v_is_manager := public.lex_has_role(NEW.commune_id, ARRAY['lex_manager']::text[]);

      IF NOT (v_is_admin OR v_is_manager) THEN
        RAISE EXCEPTION 'Droits insuffisants pour attribuer un rôle Lexicon'
          USING ERRCODE = '42501';
      END IF;

      IF v_is_manager AND NOT v_is_admin
         AND NEW.role NOT IN ('lex_reader', 'lex_contributor', 'lex_validator', 'lex_arbitrator') THEN
        RAISE EXCEPTION 'Un gestionnaire ne peut pas attribuer ce rôle'
          USING ERRCODE = '42501';
      END IF;

      IF NEW.reason IS NULL OR length(btrim(NEW.reason)) = 0 THEN
        RAISE EXCEPTION 'Le motif de l''attribution est obligatoire'
          USING ERRCODE = '23514';
      END IF;

      IF NEW.role IN ('lex_admin', 'lex_manager')
         AND coalesce(v_target_role, '') NOT IN (
           'maire', 'adjoint', 'cabinet', 'secretariat', 'finances',
           'rh', 'etat_civil', 'technique', 'agent', 'conseiller',
           'comptable', 'super_admin', 'admin_mairie'
         ) THEN
        RAISE EXCEPTION 'Les rôles administrateur et gestionnaire sont réservés aux comptes du personnel municipal'
          USING ERRCODE = '23514';
      END IF;

      IF NEW.expires_at IS NOT NULL AND NEW.expires_at <= now() THEN
        RAISE EXCEPTION 'La date d''expiration doit être dans le futur'
          USING ERRCODE = '22023';
      END IF;

      NEW.granted_by := v_actor;
      NEW.granted_at := now();
      NEW.revoked_at := NULL;
    END IF;

    IF NEW.role = 'lex_admin' AND NEW.revoked_at IS NULL
       AND NEW.expires_at IS NULL
       AND EXISTS (
         SELECT 1 FROM public.profiles p
         WHERE p.id = NEW.user_id
           AND p.commune_id = NEW.commune_id
           AND p.actif IS TRUE
       ) THEN
      PERFORM private.lex_adjust_commune_admin_count(NEW.commune_id, 1);
    END IF;

    RETURN NEW;
  END IF;

  IF TG_OP = 'UPDATE' THEN
    IF NEW.role = 'lex_admin' AND NEW.expires_at IS NOT NULL THEN
      RAISE EXCEPTION 'Le rôle lex_admin ne peut pas expirer ; utilisez une révocation explicite'
        USING ERRCODE = '22023';
    END IF;

    IF v_actor IS NOT NULL THEN
      IF NEW.id IS DISTINCT FROM OLD.id
         OR NEW.commune_id IS DISTINCT FROM OLD.commune_id
         OR NEW.user_id IS DISTINCT FROM OLD.user_id
         OR NEW.role IS DISTINCT FROM OLD.role
         OR NEW.granted_by IS DISTINCT FROM OLD.granted_by
         OR NEW.granted_at IS DISTINCT FROM OLD.granted_at THEN
        RAISE EXCEPTION 'Une affectation existante est immuable ; révoquez-la puis créez une nouvelle affectation'
          USING ERRCODE = '42501';
      END IF;

      v_is_admin := public.lex_has_role(OLD.commune_id, ARRAY['lex_admin']::text[]);
      v_is_manager := public.lex_has_role(OLD.commune_id, ARRAY['lex_manager']::text[]);

      IF NOT (v_is_admin OR v_is_manager) THEN
        RAISE EXCEPTION 'Droits insuffisants pour modifier cette affectation'
          USING ERRCODE = '42501';
      END IF;

      IF v_is_manager AND NOT v_is_admin
         AND OLD.role NOT IN ('lex_reader', 'lex_contributor', 'lex_validator', 'lex_arbitrator') THEN
        RAISE EXCEPTION 'Un gestionnaire ne peut pas modifier un rôle privilégié'
          USING ERRCODE = '42501';
      END IF;

      IF NEW.expires_at IS NOT NULL AND NEW.expires_at <= now() AND NEW.revoked_at IS NULL THEN
        RAISE EXCEPTION 'Une expiration passée doit être enregistrée comme une révocation'
          USING ERRCODE = '22023';
      END IF;
    END IF;

    v_old_active := OLD.role = 'lex_admin'
      AND OLD.revoked_at IS NULL
      AND OLD.expires_at IS NULL
      AND EXISTS (
        SELECT 1 FROM public.profiles p
        WHERE p.id = OLD.user_id
          AND p.commune_id = OLD.commune_id
          AND p.actif IS TRUE
      );

    v_new_active := NEW.role = 'lex_admin'
      AND NEW.revoked_at IS NULL
      AND NEW.expires_at IS NULL
      AND EXISTS (
        SELECT 1 FROM public.profiles p
        WHERE p.id = NEW.user_id
          AND p.commune_id = NEW.commune_id
          AND p.actif IS TRUE
      );

    IF v_old_active AND NOT v_new_active THEN
      PERFORM private.lex_adjust_commune_admin_count(OLD.commune_id, -1);
    ELSIF NOT v_old_active AND v_new_active THEN
      PERFORM private.lex_adjust_commune_admin_count(NEW.commune_id, 1);
    END IF;

    RETURN NEW;
  END IF;

  IF TG_OP = 'DELETE' THEN
    IF v_actor IS NOT NULL THEN
      RAISE EXCEPTION 'Suppression interdite : utilisez la révocation logique'
        USING ERRCODE = '42501';
    END IF;

    IF OLD.role = 'lex_admin'
       AND OLD.revoked_at IS NULL
       AND OLD.expires_at IS NULL
       AND EXISTS (
         SELECT 1 FROM public.profiles p
         WHERE p.id = OLD.user_id
           AND p.commune_id = OLD.commune_id
           AND p.actif IS TRUE
       ) THEN
      PERFORM private.lex_adjust_commune_admin_count(OLD.commune_id, -1);
    END IF;

    RETURN OLD;
  END IF;

  RETURN NULL;
END;
$function$;

CREATE OR REPLACE FUNCTION public.lex_audit_row()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_old jsonb;
  v_new jsonb;
  v_commune uuid;
  v_id text;
begin
  if tg_op <> 'INSERT' then v_old := to_jsonb(old); end if;
  if tg_op <> 'DELETE' then v_new := to_jsonb(new); end if;
  v_commune := coalesce((v_new->>'commune_id')::uuid,(v_old->>'commune_id')::uuid);
  v_id := coalesce(v_new->>'id',v_old->>'id');
  insert into public.lex_audit_log
    (commune_id,actor_id,table_name,record_id,operation,old_data,new_data)
  values
    (v_commune,auth.uid(),tg_table_name,v_id,tg_op,v_old,v_new);
  if tg_op = 'DELETE' then return old; else return new; end if;
end;
$function$;

CREATE OR REPLACE FUNCTION public.lex_can_manage(p_commune_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  SELECT public.lex_has_role(
    p_commune_id,
    ARRAY['lex_manager', 'lex_admin']::text[]
  );
$function$;

CREATE OR REPLACE FUNCTION public.lex_can_validate(p_commune_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select public.lex_has_role(p_commune_id,
    array['lex_validator','lex_arbitrator','lex_manager','lex_admin']::text[]);
$function$;

CREATE OR REPLACE FUNCTION public.lex_current_user_is_active()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  SELECT EXISTS (
    SELECT 1
    FROM public.profiles AS p
    WHERE p.id = (SELECT auth.uid())
      AND p.actif IS TRUE
  );
$function$;

CREATE OR REPLACE FUNCTION public.lex_guard_child_editorial_status()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if new.status in ('validated','approved','published')
     and not public.lex_can_validate(new.commune_id) then
    raise exception 'Seul un validateur habilité peut valider ce contenu'
      using errcode = '42501';
  end if;
  return new;
end;
$function$;

CREATE OR REPLACE FUNCTION public.lex_guard_child_tenant()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_commune uuid;
begin
  if tg_table_name = 'lex_variants' then
    select commune_id into v_commune from public.lex_entries where id = new.entry_id;
  elsif tg_table_name = 'lex_translations' then
    select e.commune_id into v_commune
    from public.lex_senses s join public.lex_entries e on e.id=s.entry_id
    where s.id = new.source_sense_id;
  elsif tg_table_name = 'lex_examples' then
    select e.commune_id into v_commune
    from public.lex_senses s join public.lex_entries e on e.id=s.entry_id
    where s.id = new.sense_id;
  elsif tg_table_name = 'lex_validations' then
    select commune_id into v_commune from public.lex_contributions where id = new.contribution_id;
  end if;

  if v_commune is null or new.commune_id is distinct from v_commune then
    raise exception 'Incohérence de commune entre la ligne et son enregistrement parent'
      using errcode = '23514';
  end if;
  return new;
end;
$function$;

CREATE OR REPLACE FUNCTION public.lex_guard_entry_mutation()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if tg_op = 'INSERT' then
    if new.created_by is distinct from auth.uid() and auth.uid() is not null then
      raise exception 'created_by doit correspondre à l''utilisateur connecté'
        using errcode = '42501';
    end if;
    if new.status not in ('draft','submitted') and not public.lex_can_manage(new.commune_id) then
      raise exception 'Seul un responsable peut créer une entrée déjà approuvée/publiée'
        using errcode = '42501';
    end if;
    return new;
  end if;

  if old.status = 'published' and not public.lex_can_manage(old.commune_id) then
    raise exception 'Une entrée publiée ne peut être modifiée que par un responsable'
      using errcode = '42501';
  end if;

  if new.status is distinct from old.status
     and new.status in ('approved','published','rejected','archived')
     and not public.lex_can_manage(old.commune_id) then
    raise exception 'Droit insuffisant pour modifier le statut éditorial'
      using errcode = '42501';
  end if;

  if new.commune_id is distinct from old.commune_id
     or new.language_code is distinct from old.language_code then
    raise exception 'La commune et la langue d''une entrée sont immuables'
      using errcode = '42501';
  end if;

  if new.status = 'published' then
    new.published_at := coalesce(new.published_at,now());
    new.published_by := coalesce(new.published_by,auth.uid());
  end if;
  return new;
end;
$function$;

CREATE OR REPLACE FUNCTION public.lex_guard_validation()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_submitter uuid;
begin
  select submitter_id into v_submitter
  from public.lex_contributions where id = new.contribution_id;

  if auth.uid() is not null and new.validator_id is distinct from auth.uid() then
    raise exception 'validator_id doit correspondre à l''utilisateur connecté'
      using errcode = '42501';
  end if;

  if v_submitter is not null and v_submitter = new.validator_id then
    raise exception 'Un contributeur ne peut pas valider sa propre proposition'
      using errcode = '42501';
  end if;

  if not public.lex_can_validate(new.commune_id) then
    raise exception 'Droit de validation insuffisant'
      using errcode = '42501';
  end if;

  if not exists (
    select 1 from public.lex_contributions c
    where c.id = new.contribution_id and c.commune_id = new.commune_id
  ) then
    raise exception 'Contribution introuvable dans cette commune'
      using errcode = '23503';
  end if;

  return new;
end;
$function$;

CREATE OR REPLACE FUNCTION public.lex_has_role(p_commune_id uuid, p_roles text[] DEFAULT ARRAY['lex_reader'::text, 'lex_contributor'::text, 'lex_validator'::text, 'lex_arbitrator'::text, 'lex_manager'::text, 'lex_admin'::text])
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  SELECT auth.uid() IS NOT NULL
    AND public.lex_current_user_is_active()
    AND (
      NOT coalesce('lex_admin' = ANY (p_roles), false)
      OR coalesce((SELECT auth.jwt() ->> 'aal'), '') = 'aal2'
    )
    AND EXISTS (
      SELECT 1
      FROM public.profiles AS p
      WHERE p.id = auth.uid()
        AND p.actif IS TRUE
        AND p.commune_id = p_commune_id
    )
    AND EXISTS (
      SELECT 1
      FROM public.lex_user_roles AS r
      WHERE r.commune_id = p_commune_id
        AND r.user_id = auth.uid()
        AND r.role = ANY (p_roles)
        AND r.revoked_at IS NULL
        AND (r.expires_at IS NULL OR r.expires_at > now())
    );
$function$;

CREATE OR REPLACE FUNCTION public.lex_list_commune_profiles(p_commune_id uuid)
 RETURNS TABLE(id uuid, nom text, role text, service text, actif boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  SELECT p.id, p.nom, p.role, p.service, p.actif
  FROM public.profiles AS p
  WHERE p.commune_id = p_commune_id
    AND p.actif IS TRUE
    AND public.lex_has_role(p_commune_id, ARRAY['lex_admin']::text[])
  ORDER BY p.nom NULLS LAST;
$function$;

CREATE OR REPLACE FUNCTION public.lex_refresh_contribution_status()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_old_contribution_id uuid;
  v_old_validation_round smallint;
  v_new_contribution_id uuid;
  v_new_validation_round smallint;
  v_target record;
  v_approvals integer;
  v_rejections integer;
  v_decisions integer;
BEGIN
  IF TG_OP IN ('UPDATE', 'DELETE') THEN
    v_old_contribution_id := OLD.contribution_id;
    v_old_validation_round := OLD.validation_round;
  END IF;

  IF TG_OP IN ('INSERT', 'UPDATE') THEN
    v_new_contribution_id := NEW.contribution_id;
    v_new_validation_round := NEW.validation_round;
  END IF;

  -- Verrouiller les contributions dans un ordre déterministe pour éviter
  -- les interblocages lorsqu'une validation est déplacée d'une contribution à une autre.
  FOR v_target IN
    SELECT DISTINCT x.contribution_id, x.validation_round
    FROM (
      VALUES
        (v_old_contribution_id, v_old_validation_round),
        (v_new_contribution_id, v_new_validation_round)
    ) AS x(contribution_id, validation_round)
    WHERE x.contribution_id IS NOT NULL
      AND x.validation_round IS NOT NULL
    ORDER BY x.contribution_id, x.validation_round
  LOOP
    -- FOR NO KEY UPDATE sérialise les recalculs mais reste compatible avec
    -- le verrou KEY SHARE posé par la FK de lex_validations vers lex_contributions.
    -- FOR UPDATE provoquerait un deadlock lors de deux INSERT concurrents.
    PERFORM c.id
    FROM public.lex_contributions AS c
    WHERE c.id = v_target.contribution_id
    FOR NO KEY UPDATE;

    SELECT
      count(*) FILTER (WHERE decision = 'approve'),
      count(*) FILTER (WHERE decision = 'reject'),
      count(*)
    INTO v_approvals, v_rejections, v_decisions
    FROM public.lex_validations
    WHERE contribution_id = v_target.contribution_id
      AND validation_round = v_target.validation_round;

    UPDATE public.lex_contributions
    SET
      status = CASE
        WHEN status IN (
          'published'::public.lex_contribution_status,
          'rejected'::public.lex_contribution_status,
          'withdrawn'::public.lex_contribution_status
        ) THEN status
        WHEN v_rejections > 0 THEN 'arbitration'::public.lex_contribution_status
        WHEN v_approvals >= 2 THEN 'approved'::public.lex_contribution_status
        WHEN v_decisions > 0 THEN 'in_review'::public.lex_contribution_status
        WHEN status IN (
          'in_review'::public.lex_contribution_status,
          'arbitration'::public.lex_contribution_status,
          'approved'::public.lex_contribution_status
        ) THEN 'submitted'::public.lex_contribution_status
        ELSE status
      END,
      updated_at = now()
    WHERE id = v_target.contribution_id
      AND status NOT IN (
        'published'::public.lex_contribution_status,
        'rejected'::public.lex_contribution_status,
        'withdrawn'::public.lex_contribution_status
      );
  END LOOP;

  IF TG_OP = 'DELETE' THEN
    RETURN OLD;
  END IF;
  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.lex_refresh_entry_search()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
AS $function$
begin
  new.search_document :=
    to_tsvector('simple',
      coalesce(new.lemma,'') || ' ' ||
      coalesce(new.notes,'') || ' ' ||
      coalesce(new.pronunciation_guide,''));
  return new;
end;
$function$;

CREATE OR REPLACE FUNCTION public.lex_search(p_commune_id uuid, p_query text, p_language_code text DEFAULT NULL::text, p_limit integer DEFAULT 25)
 RETURNS TABLE(entry_id uuid, language_code text, lemma text, part_of_speech text, status lex_entry_status, rank real)
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select e.id,e.language_code,e.lemma,e.part_of_speech,e.status,
    ts_rank(e.search_document,plainto_tsquery('simple',coalesce(p_query,''))) as rank
  from public.lex_entries e
  where e.commune_id = p_commune_id
    and e.status = 'published'
    and e.visibility in ('commune','public')
    and (p_language_code is null or e.language_code = p_language_code)
    and (
      e.normalized_lemma like '%' || lower(btrim(p_query)) || '%'
      or e.search_document @@ plainto_tsquery('simple',coalesce(p_query,''))
      or exists (
        select 1 from public.lex_variants v
        where v.entry_id = e.id and v.status = 'validated'
          and v.normalized_variant like '%' || lower(btrim(p_query)) || '%'
      )
    )
  order by rank desc,e.lemma
  limit greatest(1,least(coalesce(p_limit,25),100));
$function$;

CREATE OR REPLACE FUNCTION public.lex_set_updated_at()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
AS $function$
begin
  new.updated_at := now();
  return new;
end;
$function$;

CREATE OR REPLACE FUNCTION public.lex_submit_contribution()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
AS $function$
begin
  if new.status = 'submitted' and old.status = 'draft' then
    new.submitted_at := coalesce(new.submitted_at,now());
  end if;
  return new;
end;
$function$;

CREATE OR REPLACE FUNCTION public.lex_validation_immutable()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  raise exception 'Les décisions de validation sont immuables; créer une nouvelle ronde de validation'
    using errcode = '42501';
end;
$function$;

-- ---------- Triggers ----------
CREATE TRIGGER lex_categories_audit AFTER INSERT OR DELETE OR UPDATE ON public.lex_categories FOR EACH ROW EXECUTE FUNCTION lex_audit_row();
CREATE TRIGGER lex_categories_updated_at BEFORE UPDATE ON public.lex_categories FOR EACH ROW EXECUTE FUNCTION lex_set_updated_at();
CREATE TRIGGER lex_contributions_audit AFTER INSERT OR DELETE OR UPDATE ON public.lex_contributions FOR EACH ROW EXECUTE FUNCTION lex_audit_row();
CREATE TRIGGER lex_contributions_submit_stamp BEFORE UPDATE ON public.lex_contributions FOR EACH ROW EXECUTE FUNCTION lex_submit_contribution();
CREATE TRIGGER lex_contributions_updated_at BEFORE UPDATE ON public.lex_contributions FOR EACH ROW EXECUTE FUNCTION lex_set_updated_at();
CREATE TRIGGER lex_entries_audit AFTER INSERT OR DELETE OR UPDATE ON public.lex_entries FOR EACH ROW EXECUTE FUNCTION lex_audit_row();
CREATE TRIGGER lex_entries_guard_mutation BEFORE INSERT OR UPDATE ON public.lex_entries FOR EACH ROW EXECUTE FUNCTION lex_guard_entry_mutation();
CREATE TRIGGER lex_entries_search_refresh BEFORE INSERT OR UPDATE OF lemma, notes, pronunciation_guide ON public.lex_entries FOR EACH ROW EXECUTE FUNCTION lex_refresh_entry_search();
CREATE TRIGGER lex_entries_updated_at BEFORE UPDATE ON public.lex_entries FOR EACH ROW EXECUTE FUNCTION lex_set_updated_at();
CREATE TRIGGER lex_examples_audit AFTER INSERT OR DELETE OR UPDATE ON public.lex_examples FOR EACH ROW EXECUTE FUNCTION lex_audit_row();
CREATE TRIGGER lex_examples_guard_status BEFORE INSERT OR UPDATE ON public.lex_examples FOR EACH ROW EXECUTE FUNCTION lex_guard_child_editorial_status();
CREATE TRIGGER lex_examples_guard_tenant BEFORE INSERT OR UPDATE ON public.lex_examples FOR EACH ROW EXECUTE FUNCTION lex_guard_child_tenant();
CREATE TRIGGER lex_examples_updated_at BEFORE UPDATE ON public.lex_examples FOR EACH ROW EXECUTE FUNCTION lex_set_updated_at();
CREATE TRIGGER lex_senses_audit AFTER INSERT OR DELETE OR UPDATE ON public.lex_senses FOR EACH ROW EXECUTE FUNCTION lex_audit_row();
CREATE TRIGGER lex_senses_updated_at BEFORE UPDATE ON public.lex_senses FOR EACH ROW EXECUTE FUNCTION lex_set_updated_at();
CREATE TRIGGER lex_translations_audit AFTER INSERT OR DELETE OR UPDATE ON public.lex_translations FOR EACH ROW EXECUTE FUNCTION lex_audit_row();
CREATE TRIGGER lex_translations_guard_status BEFORE INSERT OR UPDATE ON public.lex_translations FOR EACH ROW EXECUTE FUNCTION lex_guard_child_editorial_status();
CREATE TRIGGER lex_translations_guard_tenant BEFORE INSERT OR UPDATE ON public.lex_translations FOR EACH ROW EXECUTE FUNCTION lex_guard_child_tenant();
CREATE TRIGGER lex_translations_updated_at BEFORE UPDATE ON public.lex_translations FOR EACH ROW EXECUTE FUNCTION lex_set_updated_at();
CREATE TRIGGER lex_user_roles_audit AFTER INSERT OR DELETE OR UPDATE ON public.lex_user_roles FOR EACH ROW EXECUTE FUNCTION lex_audit_row();
CREATE TRIGGER lex_user_roles_guard_mutation BEFORE INSERT OR DELETE OR UPDATE ON public.lex_user_roles FOR EACH ROW EXECUTE FUNCTION private.lex_guard_user_role_mutation();
CREATE TRIGGER lex_user_roles_updated_at BEFORE UPDATE ON public.lex_user_roles FOR EACH ROW EXECUTE FUNCTION lex_set_updated_at();
CREATE TRIGGER lex_validations_audit AFTER INSERT OR DELETE OR UPDATE ON public.lex_validations FOR EACH ROW EXECUTE FUNCTION lex_audit_row();
CREATE TRIGGER lex_validations_guard BEFORE INSERT OR UPDATE ON public.lex_validations FOR EACH ROW EXECUTE FUNCTION lex_guard_validation();
CREATE TRIGGER lex_validations_guard_tenant BEFORE INSERT OR UPDATE ON public.lex_validations FOR EACH ROW EXECUTE FUNCTION lex_guard_child_tenant();
CREATE TRIGGER lex_validations_immutable_update BEFORE DELETE OR UPDATE ON public.lex_validations FOR EACH ROW EXECUTE FUNCTION lex_validation_immutable();
CREATE TRIGGER lex_validations_refresh_status AFTER INSERT OR DELETE OR UPDATE ON public.lex_validations FOR EACH ROW EXECUTE FUNCTION lex_refresh_contribution_status();
CREATE TRIGGER lex_variants_audit AFTER INSERT OR DELETE OR UPDATE ON public.lex_variants FOR EACH ROW EXECUTE FUNCTION lex_audit_row();
CREATE TRIGGER lex_variants_guard_status BEFORE INSERT OR UPDATE ON public.lex_variants FOR EACH ROW EXECUTE FUNCTION lex_guard_child_editorial_status();
CREATE TRIGGER lex_variants_guard_tenant BEFORE INSERT OR UPDATE ON public.lex_variants FOR EACH ROW EXECUTE FUNCTION lex_guard_child_tenant();
CREATE TRIGGER lex_variants_updated_at BEFORE UPDATE ON public.lex_variants FOR EACH ROW EXECUTE FUNCTION lex_set_updated_at();

-- ---------- RLS ----------
ALTER TABLE public.lex_audit_log ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.lex_categories ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.lex_contributions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.lex_entries ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.lex_entry_sources ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.lex_examples ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.lex_languages ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.lex_senses ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.lex_sources ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.lex_translations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.lex_user_roles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.lex_validations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.lex_variants ENABLE ROW LEVEL SECURITY;

-- ---------- Policies ----------
CREATE POLICY lex_audit_no_client_write ON public.lex_audit_log FOR ALL TO anon,authenticated
  USING (false)
  WITH CHECK (false);
CREATE POLICY lex_audit_select ON public.lex_audit_log FOR SELECT TO authenticated
  USING (((commune_id IS NOT NULL) AND lex_can_manage(commune_id)));
CREATE POLICY lex_categories_delete ON public.lex_categories FOR DELETE TO authenticated
  USING (((commune_id IS NOT NULL) AND lex_can_manage(commune_id)));
CREATE POLICY lex_categories_insert ON public.lex_categories FOR INSERT TO authenticated
  WITH CHECK (((commune_id IS NOT NULL) AND lex_can_manage(commune_id)));
CREATE POLICY lex_categories_select ON public.lex_categories FOR SELECT TO anon,authenticated
  USING (((is_global = true) OR lex_has_role(commune_id)));
CREATE POLICY lex_categories_update ON public.lex_categories FOR UPDATE TO authenticated
  USING (((commune_id IS NOT NULL) AND lex_can_manage(commune_id)))
  WITH CHECK (((commune_id IS NOT NULL) AND lex_can_manage(commune_id)));
CREATE POLICY lex_contributions_delete ON public.lex_contributions FOR DELETE TO authenticated
  USING ((((submitter_id = auth.uid()) AND (status = 'draft'::lex_contribution_status)) OR lex_can_manage(commune_id)));
CREATE POLICY lex_contributions_insert ON public.lex_contributions FOR INSERT TO authenticated
  WITH CHECK (((submitter_id = auth.uid()) AND lex_has_role(commune_id, ARRAY['lex_contributor'::text, 'lex_validator'::text, 'lex_arbitrator'::text, 'lex_manager'::text, 'lex_admin'::text]) AND (status = ANY (ARRAY['draft'::lex_contribution_status, 'submitted'::lex_contribution_status]))));
CREATE POLICY lex_contributions_select ON public.lex_contributions FOR SELECT TO authenticated
  USING (((submitter_id = auth.uid()) OR lex_has_role(commune_id, ARRAY['lex_validator'::text, 'lex_arbitrator'::text, 'lex_manager'::text, 'lex_admin'::text])));
CREATE POLICY lex_contributions_update ON public.lex_contributions FOR UPDATE TO authenticated
  USING ((((submitter_id = auth.uid()) AND (status = ANY (ARRAY['draft'::lex_contribution_status, 'submitted'::lex_contribution_status]))) OR lex_can_manage(commune_id) OR lex_has_role(commune_id, ARRAY['lex_validator'::text, 'lex_arbitrator'::text])))
  WITH CHECK (lex_has_role(commune_id, ARRAY['lex_contributor'::text, 'lex_validator'::text, 'lex_arbitrator'::text, 'lex_manager'::text, 'lex_admin'::text]));
CREATE POLICY lex_entries_delete ON public.lex_entries FOR DELETE TO authenticated
  USING (lex_can_manage(commune_id));
CREATE POLICY lex_entries_insert ON public.lex_entries FOR INSERT TO authenticated
  WITH CHECK (((created_by = auth.uid()) AND lex_has_role(commune_id, ARRAY['lex_contributor'::text, 'lex_validator'::text, 'lex_arbitrator'::text, 'lex_manager'::text, 'lex_admin'::text])));
CREATE POLICY lex_entries_select ON public.lex_entries FOR SELECT TO anon,authenticated
  USING ((((status = 'published'::lex_entry_status) AND (visibility = 'public'::text)) OR ((status = 'published'::lex_entry_status) AND (visibility = 'commune'::text) AND lex_has_role(commune_id)) OR lex_has_role(commune_id)));
CREATE POLICY lex_entries_update ON public.lex_entries FOR UPDATE TO authenticated
  USING (lex_has_role(commune_id, ARRAY['lex_contributor'::text, 'lex_validator'::text, 'lex_arbitrator'::text, 'lex_manager'::text, 'lex_admin'::text]))
  WITH CHECK (lex_has_role(commune_id, ARRAY['lex_contributor'::text, 'lex_validator'::text, 'lex_arbitrator'::text, 'lex_manager'::text, 'lex_admin'::text]));
CREATE POLICY lex_entry_sources_select ON public.lex_entry_sources FOR SELECT TO authenticated
  USING ((EXISTS ( SELECT 1
   FROM lex_entries e
  WHERE ((e.id = lex_entry_sources.entry_id) AND lex_has_role(e.commune_id)))));
CREATE POLICY lex_entry_sources_write ON public.lex_entry_sources FOR ALL TO authenticated
  USING ((EXISTS ( SELECT 1
   FROM lex_entries e
  WHERE ((e.id = lex_entry_sources.entry_id) AND lex_can_manage(e.commune_id)))))
  WITH CHECK ((EXISTS ( SELECT 1
   FROM lex_entries e
  WHERE ((e.id = lex_entry_sources.entry_id) AND lex_can_manage(e.commune_id)))));
CREATE POLICY lex_examples_select ON public.lex_examples FOR SELECT TO anon,authenticated
  USING ((((status = 'validated'::text) AND (EXISTS ( SELECT 1
   FROM (lex_senses s
     JOIN lex_entries e ON ((e.id = s.entry_id)))
  WHERE ((s.id = lex_examples.sense_id) AND (e.status = 'published'::lex_entry_status) AND (e.visibility = 'public'::text))))) OR lex_has_role(commune_id)));
CREATE POLICY lex_examples_write ON public.lex_examples FOR ALL TO authenticated
  USING (lex_has_role(commune_id, ARRAY['lex_contributor'::text, 'lex_validator'::text, 'lex_manager'::text, 'lex_admin'::text]))
  WITH CHECK (lex_has_role(commune_id, ARRAY['lex_contributor'::text, 'lex_validator'::text, 'lex_manager'::text, 'lex_admin'::text]));
CREATE POLICY lex_languages_manage ON public.lex_languages FOR ALL TO authenticated
  USING (false)
  WITH CHECK (false);
CREATE POLICY lex_languages_read ON public.lex_languages FOR SELECT TO anon,authenticated
  USING ((is_active = true));
CREATE POLICY lex_senses_select ON public.lex_senses FOR SELECT TO anon,authenticated
  USING ((EXISTS ( SELECT 1
   FROM lex_entries e
  WHERE ((e.id = lex_senses.entry_id) AND (((e.status = 'published'::lex_entry_status) AND (e.visibility = 'public'::text)) OR lex_has_role(e.commune_id))))));
CREATE POLICY lex_senses_write ON public.lex_senses FOR ALL TO authenticated
  USING ((EXISTS ( SELECT 1
   FROM lex_entries e
  WHERE ((e.id = lex_senses.entry_id) AND lex_has_role(e.commune_id, ARRAY['lex_contributor'::text, 'lex_validator'::text, 'lex_manager'::text, 'lex_admin'::text])))))
  WITH CHECK ((EXISTS ( SELECT 1
   FROM lex_entries e
  WHERE ((e.id = lex_senses.entry_id) AND lex_has_role(e.commune_id, ARRAY['lex_contributor'::text, 'lex_validator'::text, 'lex_manager'::text, 'lex_admin'::text])))));
CREATE POLICY lex_sources_delete ON public.lex_sources FOR DELETE TO authenticated
  USING (((commune_id IS NOT NULL) AND lex_can_manage(commune_id)));
CREATE POLICY lex_sources_insert ON public.lex_sources FOR INSERT TO authenticated
  WITH CHECK (((created_by = auth.uid()) AND (commune_id IS NOT NULL) AND lex_has_role(commune_id, ARRAY['lex_contributor'::text, 'lex_validator'::text, 'lex_manager'::text, 'lex_admin'::text])));
CREATE POLICY lex_sources_select ON public.lex_sources FOR SELECT TO authenticated
  USING (((access_level = 'public'::text) OR ((commune_id IS NOT NULL) AND lex_has_role(commune_id))));
CREATE POLICY lex_sources_update ON public.lex_sources FOR UPDATE TO authenticated
  USING (((commune_id IS NOT NULL) AND lex_can_manage(commune_id)))
  WITH CHECK (((commune_id IS NOT NULL) AND lex_can_manage(commune_id)));
CREATE POLICY lex_translations_select ON public.lex_translations FOR SELECT TO anon,authenticated
  USING ((((status = 'validated'::text) AND (EXISTS ( SELECT 1
   FROM (lex_senses s
     JOIN lex_entries e ON ((e.id = s.entry_id)))
  WHERE ((s.id = lex_translations.source_sense_id) AND (e.status = 'published'::lex_entry_status) AND (e.visibility = 'public'::text))))) OR lex_has_role(commune_id)));
CREATE POLICY lex_translations_write ON public.lex_translations FOR ALL TO authenticated
  USING (lex_has_role(commune_id, ARRAY['lex_contributor'::text, 'lex_validator'::text, 'lex_manager'::text, 'lex_admin'::text]))
  WITH CHECK (lex_has_role(commune_id, ARRAY['lex_contributor'::text, 'lex_validator'::text, 'lex_manager'::text, 'lex_admin'::text]));
CREATE POLICY lex_roles_insert ON public.lex_user_roles FOR INSERT TO authenticated
  WITH CHECK ((lex_has_role(commune_id, ARRAY['lex_admin'::text]) OR (lex_has_role(commune_id, ARRAY['lex_manager'::text]) AND (role = ANY (ARRAY['lex_reader'::text, 'lex_contributor'::text, 'lex_validator'::text, 'lex_arbitrator'::text])))));
CREATE POLICY lex_roles_select ON public.lex_user_roles FOR SELECT TO authenticated
  USING (((user_id = auth.uid()) OR lex_can_manage(commune_id)));
CREATE POLICY lex_roles_update ON public.lex_user_roles FOR UPDATE TO authenticated
  USING ((lex_has_role(commune_id, ARRAY['lex_admin'::text]) OR (lex_has_role(commune_id, ARRAY['lex_manager'::text]) AND (role = ANY (ARRAY['lex_reader'::text, 'lex_contributor'::text, 'lex_validator'::text, 'lex_arbitrator'::text])))))
  WITH CHECK ((lex_has_role(commune_id, ARRAY['lex_admin'::text]) OR (lex_has_role(commune_id, ARRAY['lex_manager'::text]) AND (role = ANY (ARRAY['lex_reader'::text, 'lex_contributor'::text, 'lex_validator'::text, 'lex_arbitrator'::text])))));
CREATE POLICY lex_user_roles_reject_anonymous_signins ON public.lex_user_roles FOR ALL TO authenticated
  USING (((( SELECT auth.uid() AS uid) IS NOT NULL) AND (COALESCE(( SELECT (auth.jwt() ->> 'is_anonymous'::text)), 'false'::text) <> 'true'::text)))
  WITH CHECK (((( SELECT auth.uid() AS uid) IS NOT NULL) AND (COALESCE(( SELECT (auth.jwt() ->> 'is_anonymous'::text)), 'false'::text) <> 'true'::text)));
CREATE POLICY lex_validations_delete ON public.lex_validations FOR DELETE TO authenticated
  USING (lex_can_manage(commune_id));
CREATE POLICY lex_validations_insert ON public.lex_validations FOR INSERT TO authenticated
  WITH CHECK (((validator_id = auth.uid()) AND lex_can_validate(commune_id)));
CREATE POLICY lex_validations_select ON public.lex_validations FOR SELECT TO authenticated
  USING (((validator_id = auth.uid()) OR lex_can_validate(commune_id)));
CREATE POLICY lex_validations_update ON public.lex_validations FOR UPDATE TO authenticated
  USING (((validator_id = auth.uid()) AND lex_can_validate(commune_id)))
  WITH CHECK (((validator_id = auth.uid()) AND lex_can_validate(commune_id)));
CREATE POLICY lex_variants_select ON public.lex_variants FOR SELECT TO anon,authenticated
  USING ((((status = 'validated'::text) AND (EXISTS ( SELECT 1
   FROM lex_entries e
  WHERE ((e.id = lex_variants.entry_id) AND (e.status = 'published'::lex_entry_status) AND (e.visibility = 'public'::text))))) OR lex_has_role(commune_id)));
CREATE POLICY lex_variants_write ON public.lex_variants FOR ALL TO authenticated
  USING (lex_has_role(commune_id, ARRAY['lex_contributor'::text, 'lex_validator'::text, 'lex_manager'::text, 'lex_admin'::text]))
  WITH CHECK (lex_has_role(commune_id, ARRAY['lex_contributor'::text, 'lex_validator'::text, 'lex_manager'::text, 'lex_admin'::text]));

-- ---------- Droits sur les tables ----------
GRANT SELECT ON public.lex_audit_log TO authenticated;
GRANT DELETE ON public.lex_audit_log TO service_role;
GRANT INSERT ON public.lex_audit_log TO service_role;
GRANT REFERENCES ON public.lex_audit_log TO service_role;
GRANT SELECT ON public.lex_audit_log TO service_role;
GRANT TRIGGER ON public.lex_audit_log TO service_role;
GRANT TRUNCATE ON public.lex_audit_log TO service_role;
GRANT UPDATE ON public.lex_audit_log TO service_role;
GRANT DELETE ON public.lex_categories TO authenticated;
GRANT INSERT ON public.lex_categories TO authenticated;
GRANT SELECT ON public.lex_categories TO authenticated;
GRANT UPDATE ON public.lex_categories TO authenticated;
GRANT DELETE ON public.lex_categories TO service_role;
GRANT INSERT ON public.lex_categories TO service_role;
GRANT REFERENCES ON public.lex_categories TO service_role;
GRANT SELECT ON public.lex_categories TO service_role;
GRANT TRIGGER ON public.lex_categories TO service_role;
GRANT TRUNCATE ON public.lex_categories TO service_role;
GRANT UPDATE ON public.lex_categories TO service_role;
GRANT DELETE ON public.lex_contributions TO authenticated;
GRANT INSERT ON public.lex_contributions TO authenticated;
GRANT SELECT ON public.lex_contributions TO authenticated;
GRANT UPDATE ON public.lex_contributions TO authenticated;
GRANT DELETE ON public.lex_contributions TO service_role;
GRANT INSERT ON public.lex_contributions TO service_role;
GRANT REFERENCES ON public.lex_contributions TO service_role;
GRANT SELECT ON public.lex_contributions TO service_role;
GRANT TRIGGER ON public.lex_contributions TO service_role;
GRANT TRUNCATE ON public.lex_contributions TO service_role;
GRANT UPDATE ON public.lex_contributions TO service_role;
GRANT SELECT ON public.lex_entries TO anon;
GRANT DELETE ON public.lex_entries TO authenticated;
GRANT INSERT ON public.lex_entries TO authenticated;
GRANT SELECT ON public.lex_entries TO authenticated;
GRANT UPDATE ON public.lex_entries TO authenticated;
GRANT DELETE ON public.lex_entries TO service_role;
GRANT INSERT ON public.lex_entries TO service_role;
GRANT REFERENCES ON public.lex_entries TO service_role;
GRANT SELECT ON public.lex_entries TO service_role;
GRANT TRIGGER ON public.lex_entries TO service_role;
GRANT TRUNCATE ON public.lex_entries TO service_role;
GRANT UPDATE ON public.lex_entries TO service_role;
GRANT DELETE ON public.lex_entry_sources TO authenticated;
GRANT INSERT ON public.lex_entry_sources TO authenticated;
GRANT SELECT ON public.lex_entry_sources TO authenticated;
GRANT UPDATE ON public.lex_entry_sources TO authenticated;
GRANT DELETE ON public.lex_entry_sources TO service_role;
GRANT INSERT ON public.lex_entry_sources TO service_role;
GRANT REFERENCES ON public.lex_entry_sources TO service_role;
GRANT SELECT ON public.lex_entry_sources TO service_role;
GRANT TRIGGER ON public.lex_entry_sources TO service_role;
GRANT TRUNCATE ON public.lex_entry_sources TO service_role;
GRANT UPDATE ON public.lex_entry_sources TO service_role;
GRANT SELECT ON public.lex_examples TO anon;
GRANT DELETE ON public.lex_examples TO authenticated;
GRANT INSERT ON public.lex_examples TO authenticated;
GRANT SELECT ON public.lex_examples TO authenticated;
GRANT UPDATE ON public.lex_examples TO authenticated;
GRANT DELETE ON public.lex_examples TO service_role;
GRANT INSERT ON public.lex_examples TO service_role;
GRANT REFERENCES ON public.lex_examples TO service_role;
GRANT SELECT ON public.lex_examples TO service_role;
GRANT TRIGGER ON public.lex_examples TO service_role;
GRANT TRUNCATE ON public.lex_examples TO service_role;
GRANT UPDATE ON public.lex_examples TO service_role;
GRANT SELECT ON public.lex_languages TO anon;
GRANT SELECT ON public.lex_languages TO authenticated;
GRANT DELETE ON public.lex_languages TO service_role;
GRANT INSERT ON public.lex_languages TO service_role;
GRANT REFERENCES ON public.lex_languages TO service_role;
GRANT SELECT ON public.lex_languages TO service_role;
GRANT TRIGGER ON public.lex_languages TO service_role;
GRANT TRUNCATE ON public.lex_languages TO service_role;
GRANT UPDATE ON public.lex_languages TO service_role;
GRANT SELECT ON public.lex_senses TO anon;
GRANT DELETE ON public.lex_senses TO authenticated;
GRANT INSERT ON public.lex_senses TO authenticated;
GRANT SELECT ON public.lex_senses TO authenticated;
GRANT UPDATE ON public.lex_senses TO authenticated;
GRANT DELETE ON public.lex_senses TO service_role;
GRANT INSERT ON public.lex_senses TO service_role;
GRANT REFERENCES ON public.lex_senses TO service_role;
GRANT SELECT ON public.lex_senses TO service_role;
GRANT TRIGGER ON public.lex_senses TO service_role;
GRANT TRUNCATE ON public.lex_senses TO service_role;
GRANT UPDATE ON public.lex_senses TO service_role;
GRANT DELETE ON public.lex_sources TO authenticated;
GRANT INSERT ON public.lex_sources TO authenticated;
GRANT SELECT ON public.lex_sources TO authenticated;
GRANT UPDATE ON public.lex_sources TO authenticated;
GRANT DELETE ON public.lex_sources TO service_role;
GRANT INSERT ON public.lex_sources TO service_role;
GRANT REFERENCES ON public.lex_sources TO service_role;
GRANT SELECT ON public.lex_sources TO service_role;
GRANT TRIGGER ON public.lex_sources TO service_role;
GRANT TRUNCATE ON public.lex_sources TO service_role;
GRANT UPDATE ON public.lex_sources TO service_role;
GRANT SELECT ON public.lex_translations TO anon;
GRANT DELETE ON public.lex_translations TO authenticated;
GRANT INSERT ON public.lex_translations TO authenticated;
GRANT SELECT ON public.lex_translations TO authenticated;
GRANT UPDATE ON public.lex_translations TO authenticated;
GRANT DELETE ON public.lex_translations TO service_role;
GRANT INSERT ON public.lex_translations TO service_role;
GRANT REFERENCES ON public.lex_translations TO service_role;
GRANT SELECT ON public.lex_translations TO service_role;
GRANT TRIGGER ON public.lex_translations TO service_role;
GRANT TRUNCATE ON public.lex_translations TO service_role;
GRANT UPDATE ON public.lex_translations TO service_role;
GRANT INSERT ON public.lex_user_roles TO authenticated;
GRANT SELECT ON public.lex_user_roles TO authenticated;
GRANT UPDATE ON public.lex_user_roles TO authenticated;
GRANT DELETE ON public.lex_user_roles TO service_role;
GRANT INSERT ON public.lex_user_roles TO service_role;
GRANT REFERENCES ON public.lex_user_roles TO service_role;
GRANT SELECT ON public.lex_user_roles TO service_role;
GRANT TRIGGER ON public.lex_user_roles TO service_role;
GRANT TRUNCATE ON public.lex_user_roles TO service_role;
GRANT UPDATE ON public.lex_user_roles TO service_role;
GRANT INSERT ON public.lex_validations TO authenticated;
GRANT SELECT ON public.lex_validations TO authenticated;
GRANT DELETE ON public.lex_validations TO service_role;
GRANT INSERT ON public.lex_validations TO service_role;
GRANT REFERENCES ON public.lex_validations TO service_role;
GRANT SELECT ON public.lex_validations TO service_role;
GRANT TRIGGER ON public.lex_validations TO service_role;
GRANT TRUNCATE ON public.lex_validations TO service_role;
GRANT UPDATE ON public.lex_validations TO service_role;
GRANT SELECT ON public.lex_variants TO anon;
GRANT DELETE ON public.lex_variants TO authenticated;
GRANT INSERT ON public.lex_variants TO authenticated;
GRANT SELECT ON public.lex_variants TO authenticated;
GRANT UPDATE ON public.lex_variants TO authenticated;
GRANT DELETE ON public.lex_variants TO service_role;
GRANT INSERT ON public.lex_variants TO service_role;
GRANT REFERENCES ON public.lex_variants TO service_role;
GRANT SELECT ON public.lex_variants TO service_role;
GRANT TRIGGER ON public.lex_variants TO service_role;
GRANT TRUNCATE ON public.lex_variants TO service_role;
GRANT UPDATE ON public.lex_variants TO service_role;
