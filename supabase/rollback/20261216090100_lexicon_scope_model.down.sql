-- Retour arrière de 20261216090100_lexicon_scope_model.sql.
-- Refuse de s'exécuter si des données propres à la migration existent : aucune donnée n'est détruite.
-- La valeur d'enum 'inflected' (partie A) ne peut pas être retirée ; elle reste inutilisée.
BEGIN;
SET LOCAL search_path = public;
SET LOCAL check_function_bodies = off;

DO $guard$
BEGIN
  IF EXISTS (SELECT 1 FROM public.lex_entries WHERE commune_id IS NULL OR entry_kind <> 'word')
     OR EXISTS (SELECT 1 FROM public.lex_senses WHERE disambiguation_hint IS NOT NULL)
     OR EXISTS (SELECT 1 FROM public.lex_variants WHERE commune_id IS NULL OR source_id IS NOT NULL
                  OR locality_id IS NOT NULL OR variant_kind::text = 'inflected')
     OR EXISTS (SELECT 1 FROM public.lex_translations WHERE commune_id IS NULL)
     OR EXISTS (SELECT 1 FROM public.lex_examples WHERE commune_id IS NULL)
     OR EXISTS (SELECT 1 FROM public.lex_relations)
     OR EXISTS (SELECT 1 FROM public.lex_orthographic_rules)
     OR EXISTS (
       SELECT 1 FROM public.lex_localities l JOIN public.communes c ON c.id = l.commune_id
       WHERE l.aliases <> '{}' OR NOT l.is_active OR c.slug <> 'fimela' OR l.name NOT IN (
         'Fimela', 'Baboucar Toumbou', 'Djilor', 'Kobongoye', 'Kobongoye 2', 'Mar Fafaco',
         'Mar Lothie', 'Mar Soulou', 'Mbissel', 'Ndangane village', 'Ndangane campement',
         'Ndiédieng', 'Samba Dia', 'Samba Diallo', 'Simal', 'Yayème')) THEN
    RAISE EXCEPTION 'Retour arrière refusé : des données dépendent de la migration. Les exporter et les traiter d''abord.';
  END IF;
END;
$guard$;

DROP POLICY IF EXISTS lex_entries_select_global ON public.lex_entries;
DROP POLICY IF EXISTS lex_senses_select_global ON public.lex_senses;
DROP POLICY IF EXISTS lex_entry_sources_select_global ON public.lex_entry_sources;
DROP POLICY IF EXISTS lex_variants_select_global ON public.lex_variants;
DROP POLICY IF EXISTS lex_translations_select_global ON public.lex_translations;
DROP POLICY IF EXISTS lex_examples_select_global ON public.lex_examples;

ALTER POLICY lex_variants_select ON public.lex_variants USING ((((status = 'validated'::text) AND (EXISTS ( SELECT 1
   FROM lex_entries e
  WHERE ((e.id = lex_variants.entry_id) AND (e.status = 'published'::lex_entry_status) AND (e.visibility = 'public'::text))))) OR lex_has_role(commune_id)));
ALTER POLICY lex_translations_select ON public.lex_translations USING ((((status = 'validated'::text) AND (EXISTS ( SELECT 1
   FROM (lex_senses s
     JOIN lex_entries e ON ((e.id = s.entry_id)))
  WHERE ((s.id = lex_translations.source_sense_id) AND (e.status = 'published'::lex_entry_status) AND (e.visibility = 'public'::text))))) OR lex_has_role(commune_id)));
ALTER POLICY lex_examples_select ON public.lex_examples USING ((((status = 'validated'::text) AND (EXISTS ( SELECT 1
   FROM (lex_senses s
     JOIN lex_entries e ON ((e.id = s.entry_id)))
  WHERE ((s.id = lex_examples.sense_id) AND (e.status = 'published'::lex_entry_status) AND (e.visibility = 'public'::text))))) OR lex_has_role(commune_id)));

CREATE OR REPLACE FUNCTION public.lex_guard_child_tenant()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path = ''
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

DROP TABLE IF EXISTS public.lex_relations, public.lex_orthographic_rules;
DROP FUNCTION IF EXISTS public.lex_guard_relation();
DROP FUNCTION IF EXISTS public.lex_stamp_authorship();
DROP FUNCTION IF EXISTS public.lex_has_any_role();
ALTER TABLE public.lex_variants DROP COLUMN IF EXISTS source_id, DROP COLUMN IF EXISTS locality_id;
DROP TABLE IF EXISTS public.lex_localities;
COMMENT ON COLUMN public.lex_variants.locality_name IS NULL;
ALTER TABLE public.lex_variants ALTER COLUMN commune_id SET NOT NULL;
ALTER TABLE public.lex_translations ALTER COLUMN commune_id SET NOT NULL;
ALTER TABLE public.lex_examples ALTER COLUMN commune_id SET NOT NULL;
ALTER TABLE public.lex_senses DROP COLUMN IF EXISTS disambiguation_hint;
DROP INDEX IF EXISTS public.lex_entries_global_idx;
ALTER TABLE public.lex_entries DROP CONSTRAINT IF EXISTS lex_entries_scope_check,
  DROP CONSTRAINT IF EXISTS lex_entries_kind_check,
  DROP COLUMN IF EXISTS scope, DROP COLUMN IF EXISTS entry_kind;
ALTER TABLE public.lex_entries ALTER COLUMN commune_id SET NOT NULL;

COMMIT;
