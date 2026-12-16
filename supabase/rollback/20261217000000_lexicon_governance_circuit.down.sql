-- Retour arrière de 20261217000000_lexicon_governance_circuit.
-- Refuse dès que le circuit a servi : aucune donnée n'est détruite. Les autorisations de la migration 1
-- (dont les failles F1 à F6) sont rétablies telles quelles.
BEGIN;
DO $check$
BEGIN
  IF EXISTS (SELECT 1 FROM public.lex_arbitrations)
     OR EXISTS (SELECT 1 FROM public.lex_contributions WHERE status <> 'draft' OR current_round > 1 OR language_code IS NOT NULL
                OR ai_requested_by IS NOT NULL OR contribution_type IN ('relation', 'orthographic_rule'))
     OR EXISTS (SELECT 1 FROM public.lex_entries WHERE revision > 1 OR entry_kind IN ('expression', 'proverb'))
     OR EXISTS (SELECT 1 FROM public.lex_relations WHERE relation_type = 'derived')
     OR EXISTS (SELECT 1 FROM public.lex_user_roles WHERE competence_languages <> '{}')
     OR EXISTS (SELECT 1 FROM public.lex_audit_log WHERE operation = 'WITHDRAW') THEN
    RAISE EXCEPTION 'Retour arrière refusé : des données dépendent de la migration. Les exporter et les traiter d''abord.';
  END IF;
END;
$check$;

DROP FUNCTION public.lex_correct(uuid, jsonb), public.lex_withdraw(text, uuid, text), public.lex_publish(uuid),
  public.lex_arbitrate(uuid, text, text), public.lex_review(uuid, public.lex_validation_decision, text), public.lex_submit(uuid),
  public.lex_validate_payload(text, uuid, uuid, jsonb), public.lex_entry_language(uuid, uuid),
  public.lex_check_keys(jsonb, text[], text[]), public.lex_require_reviewer(uuid, text, text), public.lex_require_named_user();
DROP TABLE public.lex_arbitrations;

DO $anon$
DECLARE t text; c text;
BEGIN
  FOREACH t IN ARRAY ARRAY['lex_contributions', 'lex_localities', 'lex_relations', 'lex_orthographic_rules'] LOOP
    FOREACH c IN ARRAY ARRAY['insert', 'update', 'delete'] LOOP
      EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', t || '_named_' || c, t);
    END LOOP;
  END LOOP;
  FOREACH t IN ARRAY ARRAY['lex_relations', 'lex_orthographic_rules'] LOOP
    EXECUTE format('CREATE TRIGGER %I BEFORE INSERT OR UPDATE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.lex_stamp_authorship()', t || '_stamp_authorship', t);
  END LOOP;
END;
$anon$;

ALTER POLICY lex_contributions_update ON public.lex_contributions
  USING ((((submitter_id = auth.uid()) AND (status = ANY (ARRAY['draft'::lex_contribution_status, 'submitted'::lex_contribution_status]))) OR lex_can_manage(commune_id) OR lex_has_role(commune_id, ARRAY['lex_validator'::text, 'lex_arbitrator'::text])))
  WITH CHECK (lex_has_role(commune_id, ARRAY['lex_contributor'::text, 'lex_validator'::text, 'lex_arbitrator'::text, 'lex_manager'::text, 'lex_admin'::text]));
ALTER POLICY lex_contributions_delete ON public.lex_contributions
  USING ((((submitter_id = auth.uid()) AND (status = 'draft'::lex_contribution_status)) OR lex_can_manage(commune_id)));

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

ALTER TABLE public.lex_contributions DROP CONSTRAINT lex_contributions_ai_origin,
  DROP COLUMN current_round, DROP COLUMN language_code, DROP COLUMN ai_requested_by,
  DROP CONSTRAINT lex_contributions_contribution_type_check,
  ADD CONSTRAINT lex_contributions_contribution_type_check CHECK ((contribution_type = ANY (ARRAY['new_entry'::text, 'correction'::text, 'translation'::text, 'variant'::text, 'example'::text, 'source'::text])));
ALTER TABLE public.lex_entries DROP COLUMN revision, DROP CONSTRAINT lex_entries_kind_check,
  ADD CONSTRAINT lex_entries_kind_check CHECK (entry_kind IN ('word', 'locution', 'idiom', 'formula'));
ALTER TABLE public.lex_relations DROP CONSTRAINT lex_relations_relation_type_check,
  ADD CONSTRAINT lex_relations_relation_type_check CHECK (relation_type IN ('synonym', 'antonym', 'see_also', 'related_expression'));
ALTER TABLE public.lex_user_roles DROP COLUMN competence_languages, DROP COLUMN updated_at;
ALTER TABLE public.lex_audit_log DROP CONSTRAINT lex_audit_log_operation_check,
  ADD CONSTRAINT lex_audit_log_operation_check CHECK ((operation = ANY (ARRAY['INSERT'::text, 'UPDATE'::text, 'DELETE'::text, 'PUBLISH'::text, 'VALIDATE'::text, 'ROLE_CHANGE'::text])));

REVOKE INSERT, UPDATE ON public.lex_contributions FROM authenticated;
GRANT DELETE, INSERT, UPDATE ON public.lex_contributions TO authenticated;
GRANT DELETE, INSERT, UPDATE ON public.lex_entries TO authenticated;
GRANT DELETE, INSERT, UPDATE ON public.lex_entry_sources TO authenticated;
GRANT DELETE, INSERT, UPDATE ON public.lex_examples TO authenticated;
GRANT DELETE, INSERT, UPDATE ON public.lex_orthographic_rules TO authenticated;
GRANT DELETE, INSERT, UPDATE ON public.lex_relations TO authenticated;
GRANT DELETE, INSERT, UPDATE ON public.lex_senses TO authenticated;
GRANT DELETE, INSERT, UPDATE ON public.lex_sources TO authenticated;
GRANT DELETE, INSERT, UPDATE ON public.lex_translations TO authenticated;
GRANT INSERT ON public.lex_validations TO authenticated;
GRANT DELETE, INSERT, UPDATE ON public.lex_variants TO authenticated;
COMMIT;
