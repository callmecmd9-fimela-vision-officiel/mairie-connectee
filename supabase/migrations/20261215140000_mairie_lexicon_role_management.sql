-- MAIRIE LEXICON — administration sécurisée des rôles
-- Migration additive et réexécutable. Aucun rôle ni aucune donnée métier supprimés.
BEGIN;

CREATE SCHEMA IF NOT EXISTS private;

-- Un administrateur peut gérer tous les rôles. Un gestionnaire ne peut gérer
-- que les rôles non privilégiés. L'attribution reste strictement mono-commune.
DROP POLICY IF EXISTS lex_roles_manage ON public.lex_user_roles;
DROP POLICY IF EXISTS lex_roles_insert ON public.lex_user_roles;
DROP POLICY IF EXISTS lex_roles_update ON public.lex_user_roles;

CREATE POLICY lex_roles_insert
ON public.lex_user_roles
FOR INSERT
TO authenticated
WITH CHECK (
  public.lex_has_role(commune_id, ARRAY['lex_admin']::text[])
  OR (
    public.lex_has_role(commune_id, ARRAY['lex_manager']::text[])
    AND role = ANY (ARRAY[
      'lex_reader',
      'lex_contributor',
      'lex_validator',
      'lex_arbitrator'
    ]::text[])
  )
);

CREATE POLICY lex_roles_update
ON public.lex_user_roles
FOR UPDATE
TO authenticated
USING (
  public.lex_has_role(commune_id, ARRAY['lex_admin']::text[])
  OR (
    public.lex_has_role(commune_id, ARRAY['lex_manager']::text[])
    AND role = ANY (ARRAY[
      'lex_reader',
      'lex_contributor',
      'lex_validator',
      'lex_arbitrator'
    ]::text[])
  )
)
WITH CHECK (
  public.lex_has_role(commune_id, ARRAY['lex_admin']::text[])
  OR (
    public.lex_has_role(commune_id, ARRAY['lex_manager']::text[])
    AND role = ANY (ARRAY[
      'lex_reader',
      'lex_contributor',
      'lex_validator',
      'lex_arbitrator'
    ]::text[])
  )
);

-- L'identité de commune du profil fait partie de l'autorisation, pas seulement
-- la présence d'une ligne de rôle. Un rôle d'une autre commune ne donne aucun accès.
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
SET search_path = pg_catalog, public
AS $function$
  SELECT auth.uid() IS NOT NULL
    AND public.lex_current_user_is_active()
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

-- Répertoire des profils de la commune, exposé uniquement à son lex_admin.
-- SECURITY DEFINER est nécessaire car les politiques profiles_lecture ne donnent
-- pas aux agents un accès à la liste complète des profils.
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
SET search_path = pg_catalog, public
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

-- Les affectations sont révoquées logiquement, jamais supprimées depuis le client.
GRANT SELECT, INSERT, UPDATE ON TABLE public.lex_user_roles TO authenticated;
REVOKE DELETE ON TABLE public.lex_user_roles FROM authenticated;

CREATE OR REPLACE FUNCTION private.lex_guard_user_role_mutation()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $function$
DECLARE
  v_actor uuid := auth.uid();
  v_is_admin boolean := false;
  v_is_manager boolean := false;
  v_target_commune uuid;
  v_target_active boolean;
  v_target_role text;
  v_remaining_admins bigint;
  v_old_active boolean;
  v_new_active boolean;
BEGIN
  -- Les opérations de migration / service_role restent possibles.
  IF v_actor IS NULL THEN
    IF TG_OP = 'DELETE' THEN
      RETURN OLD;
    END IF;
    RETURN NEW;
  END IF;

  IF TG_OP = 'INSERT' THEN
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

    SELECT p.commune_id, p.actif, p.role
      INTO v_target_commune, v_target_active, v_target_role
    FROM public.profiles AS p
    WHERE p.id = NEW.user_id;

    IF NOT FOUND OR v_target_commune IS DISTINCT FROM NEW.commune_id OR v_target_active IS DISTINCT FROM true THEN
      RAISE EXCEPTION 'Le compte cible doit avoir un profil actif dans cette commune'
        USING ERRCODE = '23514';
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
    RETURN NEW;
  END IF;

  IF TG_OP = 'UPDATE' THEN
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

    v_old_active := OLD.revoked_at IS NULL
      AND (OLD.expires_at IS NULL OR OLD.expires_at > now());
    v_new_active := NEW.revoked_at IS NULL
      AND (NEW.expires_at IS NULL OR NEW.expires_at > now());

    IF OLD.role = 'lex_admin' AND v_old_active AND NOT v_new_active THEN
      SELECT count(*)
        INTO v_remaining_admins
      FROM public.lex_user_roles AS r
      WHERE r.commune_id = OLD.commune_id
        AND r.role = 'lex_admin'
        AND r.id <> OLD.id
        AND r.revoked_at IS NULL
        AND (r.expires_at IS NULL OR r.expires_at > now());

      IF v_remaining_admins = 0 THEN
        RAISE EXCEPTION 'Impossible de révoquer le dernier administrateur actif de la commune'
          USING ERRCODE = '23514';
      END IF;
    END IF;

    IF NEW.expires_at IS NOT NULL
       AND NEW.expires_at <= now()
       AND NEW.revoked_at IS NULL THEN
      RAISE EXCEPTION 'Une expiration passée doit être enregistrée comme une révocation'
        USING ERRCODE = '22023';
    END IF;

    RETURN NEW;
  END IF;

  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'Suppression interdite : utilisez la révocation logique'
      USING ERRCODE = '42501';
  END IF;

  RETURN NULL;
END;
$function$;

REVOKE ALL ON FUNCTION private.lex_guard_user_role_mutation() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS lex_user_roles_guard_mutation ON public.lex_user_roles;
CREATE TRIGGER lex_user_roles_guard_mutation
BEFORE INSERT OR UPDATE OR DELETE
ON public.lex_user_roles
FOR EACH ROW
EXECUTE FUNCTION private.lex_guard_user_role_mutation();

CREATE INDEX IF NOT EXISTS lex_user_roles_commune_role_active_idx
ON public.lex_user_roles (commune_id, role, revoked_at, expires_at);

CREATE INDEX IF NOT EXISTS lex_user_roles_user_commune_idx
ON public.lex_user_roles (user_id, commune_id);

COMMENT ON FUNCTION private.lex_guard_user_role_mutation() IS
'Protège les affectations Lexicon : hiérarchie des rôles, cohérence du tenant, immutabilité des identifiants et conservation du dernier lex_admin.';

COMMIT;
