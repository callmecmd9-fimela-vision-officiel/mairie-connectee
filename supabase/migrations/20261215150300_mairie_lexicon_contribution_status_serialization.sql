-- MAIRIE LEXICON — recalcul transactionnel des statuts de contribution.
-- Remplace le correctif SQL direct déjà présent en production par une migration versionnée.
-- Sérialise les validations par contribution pour empêcher les validations concurrentes perdues.
BEGIN;

CREATE OR REPLACE FUNCTION public.lex_refresh_contribution_status()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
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

REVOKE ALL ON FUNCTION public.lex_refresh_contribution_status() FROM PUBLIC, anon, authenticated;
ALTER FUNCTION public.lex_refresh_contribution_status() SET search_path = '';

-- Garantir la présence du déclencheur sans le recréer lorsqu'il existe déjà.
DO $trigger$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM pg_trigger
    WHERE tgrelid = 'public.lex_validations'::regclass
      AND tgname = 'lex_validations_refresh_status'
      AND NOT tgisinternal
  ) THEN
    CREATE TRIGGER lex_validations_refresh_status
    AFTER INSERT OR UPDATE OR DELETE ON public.lex_validations
    FOR EACH ROW
    EXECUTE FUNCTION public.lex_refresh_contribution_status();
  END IF;
END;
$trigger$;

COMMENT ON FUNCTION public.lex_refresh_contribution_status() IS
  'Recalcule les statuts de contribution sur INSERT/UPDATE/DELETE et sérialise les décisions concurrentes par verrouillage de la contribution.';

COMMIT;
