-- MAIRIE LEXICON — durcissement MFA et concurrence du dernier administrateur
-- Migration additive. À appliquer après 20261215144652_mairie_lexicon_role_management.sql.
-- La table de compteurs sérialise les mutations par commune avec un UPDATE atomique.
-- Migration appliquée en production le 15 décembre 2026 ; historique Supabase : 20261215144707.
BEGIN;

-- Les comptes lex_admin doivent être permanents : une expiration temporelle
-- contournerait un compteur transactionnel sans événement de révocation.
DO $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM public.lex_user_roles
    WHERE role = 'lex_admin'
      AND expires_at IS NOT NULL
  ) THEN
    RAISE EXCEPTION
      'Migration bloquée : un lex_admin possède une expiration. Révoquer ou régulariser explicitement cette affectation avant le durcissement.';
  END IF;
END;
$$;

CREATE TABLE IF NOT EXISTS private.lex_commune_admin_counts (
  commune_id uuid PRIMARY KEY REFERENCES public.communes(id) ON DELETE CASCADE,
  active_admin_count bigint NOT NULL DEFAULT 0 CHECK (active_admin_count >= 0),
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp()
);

ALTER TABLE private.lex_commune_admin_counts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.lex_commune_admin_counts FROM PUBLIC, anon, authenticated;

-- Évite qu'une écriture concurrente modifie les rôles ou profils pendant la
-- construction initiale du compteur.
LOCK TABLE public.lex_user_roles IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.profiles IN SHARE ROW EXCLUSIVE MODE;

-- Initialisation/reconciliation idempotente du compteur à partir des rôles
-- non révoqués appartenant à un profil actif de la même commune.
INSERT INTO private.lex_commune_admin_counts (commune_id, active_admin_count)
SELECT c.id, count(p.id)::bigint
FROM public.communes AS c
LEFT JOIN public.lex_user_roles AS r
  ON r.commune_id = c.id
 AND r.role = 'lex_admin'
 AND r.revoked_at IS NULL
 AND r.expires_at IS NULL
LEFT JOIN public.profiles AS p
  ON p.id = r.user_id
 AND p.commune_id = r.commune_id
 AND p.actif IS TRUE
GROUP BY c.id
ON CONFLICT (commune_id) DO UPDATE
SET active_admin_count = EXCLUDED.active_admin_count,
    updated_at = clock_timestamp();

CREATE OR REPLACE FUNCTION private.lex_adjust_commune_admin_count(
  p_commune_id uuid,
  p_delta integer
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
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

REVOKE ALL ON FUNCTION private.lex_adjust_commune_admin_count(uuid, integer)
FROM PUBLIC, anon, authenticated;

-- Les fonctions SECURITY DEFINER restent isolées du search_path utilisateur.
CREATE OR REPLACE FUNCTION public.lex_current_user_is_active()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
  SELECT EXISTS (
    SELECT 1
    FROM public.profiles AS p
    WHERE p.id = (SELECT auth.uid())
      AND p.actif IS TRUE
  );
$function$;

-- AAL2 est vérifié par PostgreSQL pour toute autorisation lex_admin.
-- Le front peut toujours lire sa propre affectation à AAL1 afin de déclencher
-- le parcours MFA ; aucune opération privilégiée ne passe sans aal2.
CREATE OR REPLACE FUNCTION public.lex_has_role(
  p_commune_id uuid,
  p_roles text[] DEFAULT ARRAY[
    'lex_reader',
    'lex_contributor',
    'lex_validator',
    'lex_arbitrator',
    'lex_manager',
    'lex_admin'
  ]::text[]
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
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

CREATE OR REPLACE FUNCTION public.lex_can_manage(p_commune_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
  SELECT public.lex_has_role(
    p_commune_id,
    ARRAY['lex_manager', 'lex_admin']::text[]
  );
$function$;

CREATE OR REPLACE FUNCTION public.lex_list_commune_profiles(p_commune_id uuid)
RETURNS TABLE (
  id uuid,
  nom text,
  role text,
  service text,
  actif boolean
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
  SELECT p.id, p.nom, p.role, p.service, p.actif
  FROM public.profiles AS p
  WHERE p.commune_id = p_commune_id
    AND p.actif IS TRUE
    AND public.lex_has_role(p_commune_id, ARRAY['lex_admin']::text[])
  ORDER BY p.nom NULLS LAST;
$function$;

REVOKE ALL ON FUNCTION public.lex_list_commune_profiles(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.lex_list_commune_profiles(uuid) TO authenticated;

CREATE OR REPLACE FUNCTION private.lex_guard_user_role_mutation()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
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

REVOKE ALL ON FUNCTION private.lex_guard_user_role_mutation()
FROM PUBLIC, anon, authenticated;

-- Le compteur suit également l'activation, la désactivation, le transfert
-- communal et la suppression d'un profil qui porte lex_admin.
CREATE OR REPLACE FUNCTION private.lex_guard_profile_admin_count()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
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

REVOKE ALL ON FUNCTION private.lex_guard_profile_admin_count()
FROM PUBLIC, anon, authenticated;

-- Les fonctions appelées exclusivement par des triggers ne sont pas des RPC.
REVOKE ALL ON FUNCTION public.lex_audit_row() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.lex_guard_child_editorial_status() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.lex_guard_child_tenant() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.lex_guard_entry_mutation() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.lex_guard_validation() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.lex_refresh_contribution_status() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.lex_validation_immutable() FROM PUBLIC, anon, authenticated;

-- Épingler aussi le search_path des fonctions SECURITY DEFINER historiques
-- du dictionnaire : leurs références métier sont déjà qualifiées par schéma.
ALTER FUNCTION public.lex_audit_row() SET search_path = '';
ALTER FUNCTION public.lex_can_validate(uuid) SET search_path = '';
ALTER FUNCTION public.lex_guard_child_editorial_status() SET search_path = '';
ALTER FUNCTION public.lex_guard_child_tenant() SET search_path = '';
ALTER FUNCTION public.lex_guard_entry_mutation() SET search_path = '';
ALTER FUNCTION public.lex_guard_validation() SET search_path = '';
ALTER FUNCTION public.lex_refresh_contribution_status() SET search_path = '';
ALTER FUNCTION public.lex_validation_immutable() SET search_path = '';

-- Une session anonyme Supabase utilise aussi le rôle PostgreSQL authenticated.
-- On la bloque explicitement sur les affectations Lexicon.
DROP POLICY IF EXISTS lex_user_roles_reject_anonymous_signins ON public.lex_user_roles;
CREATE POLICY lex_user_roles_reject_anonymous_signins
ON public.lex_user_roles
AS RESTRICTIVE
FOR ALL
TO authenticated
USING (
  (SELECT auth.uid()) IS NOT NULL
  AND coalesce((SELECT auth.jwt() ->> 'is_anonymous'), 'false') <> 'true'
)
WITH CHECK (
  (SELECT auth.uid()) IS NOT NULL
  AND coalesce((SELECT auth.jwt() ->> 'is_anonymous'), 'false') <> 'true'
);

DROP TRIGGER IF EXISTS lex_profiles_admin_count_guard ON public.profiles;
CREATE TRIGGER lex_profiles_admin_count_guard
BEFORE UPDATE OF actif, commune_id OR DELETE
ON public.profiles
FOR EACH ROW
EXECUTE FUNCTION private.lex_guard_profile_admin_count();

COMMENT ON TABLE private.lex_commune_admin_counts IS
'Compteur transactionnel privé des affectations lex_admin actives par commune ; protège les révocations concurrentes.';
COMMENT ON FUNCTION public.lex_has_role(uuid, text[]) IS
'Vérifie le rôle Lexicon, le profil actif, le rattachement communal et exige auth.jwt()->>aal = aal2 pour lex_admin.';

COMMIT;
