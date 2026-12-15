#!/usr/bin/env bash
set -euo pipefail

# Test d'intégration isolé : aucun accès à Supabase de production.
psql -v ON_ERROR_STOP=1 <<'SQL'
DO $roles$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN
    CREATE ROLE anon NOLOGIN;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN
    CREATE ROLE authenticated NOLOGIN;
  END IF;
END;
$roles$;
CREATE SCHEMA IF NOT EXISTS auth;
CREATE SCHEMA IF NOT EXISTS private;

CREATE TABLE public.communes (id uuid PRIMARY KEY);
INSERT INTO public.communes (id) VALUES
  ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'),
  ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb');

CREATE OR REPLACE FUNCTION auth.uid()
RETURNS uuid
LANGUAGE sql
STABLE
AS $$
  SELECT NULLIF(current_setting('request.jwt.claim.sub', true), '')::uuid;
$$;
CREATE OR REPLACE FUNCTION auth.jwt()
RETURNS jsonb
LANGUAGE sql
STABLE
AS $jwt$
  SELECT jsonb_build_object(
    'sub', auth.uid(),
    'aal', COALESCE(NULLIF(current_setting('request.jwt.claim.aal', true), ''), 'aal2'),
    'is_anonymous', COALESCE(NULLIF(current_setting('request.jwt.claim.is_anonymous', true), ''), 'false')::boolean
  );
$jwt$;
GRANT USAGE ON SCHEMA auth TO anon, authenticated;
GRANT EXECUTE ON FUNCTION auth.uid() TO anon, authenticated;
GRANT EXECUTE ON FUNCTION auth.jwt() TO anon, authenticated;

-- Stubs des fonctions trigger du schéma Lexicon existant, uniquement pour
-- vérifier que la migration retire leur exposition RPC.
CREATE OR REPLACE FUNCTION public.lex_audit_row()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public
AS $stub$ BEGIN RETURN NEW; END; $stub$;
CREATE OR REPLACE FUNCTION public.lex_guard_child_editorial_status()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public
AS $stub$ BEGIN RETURN NEW; END; $stub$;
CREATE OR REPLACE FUNCTION public.lex_guard_child_tenant()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public
AS $stub$ BEGIN RETURN NEW; END; $stub$;
CREATE OR REPLACE FUNCTION public.lex_guard_entry_mutation()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public
AS $stub$ BEGIN RETURN NEW; END; $stub$;
CREATE OR REPLACE FUNCTION public.lex_guard_validation()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public
AS $stub$ BEGIN RETURN NEW; END; $stub$;
CREATE OR REPLACE FUNCTION public.lex_can_validate(p_commune_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, public
AS $stub$ SELECT false; $stub$;
CREATE OR REPLACE FUNCTION public.lex_refresh_contribution_status()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public
AS $stub$ BEGIN RETURN NEW; END; $stub$;

CREATE TYPE public.lex_contribution_status AS ENUM
  ('draft','submitted','in_review','approved','rejected','arbitration','published','withdrawn');
CREATE TYPE public.lex_validation_decision AS ENUM
  ('approve','reject','request_changes','abstain');
CREATE TABLE public.lex_contributions (
  id uuid PRIMARY KEY,
  status public.lex_contribution_status NOT NULL DEFAULT 'submitted',
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE public.lex_validations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  contribution_id uuid NOT NULL REFERENCES public.lex_contributions(id) ON DELETE CASCADE,
  commune_id uuid,
  validator_id uuid NOT NULL,
  decision public.lex_validation_decision NOT NULL,
  validation_round smallint NOT NULL DEFAULT 1,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (contribution_id, validator_id, validation_round)
);
CREATE TRIGGER lex_validations_refresh_status
AFTER INSERT OR UPDATE OR DELETE ON public.lex_validations
FOR EACH ROW EXECUTE FUNCTION public.lex_refresh_contribution_status();
CREATE OR REPLACE FUNCTION public.lex_validation_immutable()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public
AS $stub$ BEGIN RETURN NEW; END; $stub$;

CREATE TABLE public.profiles (
  id uuid PRIMARY KEY,
  commune_id uuid,
  nom text,
  role text NOT NULL,
  service text,
  actif boolean NOT NULL DEFAULT true
);

CREATE TABLE public.lex_user_roles (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  commune_id uuid NOT NULL,
  user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  role text NOT NULL CHECK (role IN (
    'lex_reader',
    'lex_contributor',
    'lex_validator',
    'lex_arbitrator',
    'lex_manager',
    'lex_admin'
  )),
  granted_by uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  granted_at timestamptz NOT NULL DEFAULT now(),
  expires_at timestamptz,
  revoked_at timestamptz,
  reason text,
  UNIQUE (commune_id, user_id, role)
);

ALTER TABLE public.lex_user_roles ENABLE ROW LEVEL SECURITY;

CREATE OR REPLACE FUNCTION public.lex_current_user_is_active()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.profiles p
    WHERE p.id = auth.uid() AND p.actif IS TRUE
  );
$$;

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
AS $$
  SELECT auth.uid() IS NOT NULL
    AND public.lex_current_user_is_active()
    AND EXISTS (
      SELECT 1 FROM public.lex_user_roles r
      WHERE r.commune_id = p_commune_id
        AND r.user_id = auth.uid()
        AND r.role = ANY (p_roles)
        AND r.revoked_at IS NULL
        AND (r.expires_at IS NULL OR r.expires_at > now())
    );
$$;

CREATE OR REPLACE FUNCTION public.lex_can_manage(p_commune_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
  SELECT public.lex_has_role(p_commune_id, ARRAY['lex_manager', 'lex_admin']::text[]);
$$;

GRANT EXECUTE ON FUNCTION public.lex_current_user_is_active() TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.lex_has_role(uuid, text[]) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.lex_can_manage(uuid) TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.lex_user_roles TO authenticated;

CREATE POLICY lex_roles_select
ON public.lex_user_roles
FOR SELECT
TO authenticated
USING (user_id = auth.uid() OR public.lex_can_manage(commune_id));

INSERT INTO public.profiles (id, commune_id, nom, role, service, actif) VALUES
  ('11111111-1111-4111-8111-111111111111', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', 'Administrateur', 'super_admin', 'Administration', true),
  ('22222222-2222-4222-8222-222222222222', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', 'Gestionnaire', 'agent', 'Administration', true),
  ('33333333-3333-4333-8333-333333333333', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', 'Contributeur', 'agent', 'Culture', true),
  ('44444444-4444-4444-8444-444444444444', 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', 'Profil externe', 'agent', 'Culture', true),
  ('55555555-5555-4555-8555-555555555555', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', 'Validateur', 'agent', 'Culture', true),
  ('66666666-6666-4666-8666-666666666666', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', 'Citoyen', 'citoyen', NULL, true);

-- Bootstrap des deux habilitations initiales dans le rôle SQL propriétaire.
INSERT INTO public.lex_user_roles (commune_id, user_id, role, reason) VALUES
  ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', '11111111-1111-4111-8111-111111111111', 'lex_admin', 'Bootstrap test admin'),
  ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', '22222222-2222-4222-8222-222222222222', 'lex_manager', 'Bootstrap test manager');
SQL

psql -v ON_ERROR_STOP=1 -f supabase/migrations/20261215144652_mairie_lexicon_role_management.sql
psql -v ON_ERROR_STOP=1 -f supabase/migrations/20261215144707_mairie_lexicon_security_hardening.sql
psql -v ON_ERROR_STOP=1 -f supabase/migrations/20261215150300_mairie_lexicon_contribution_status_serialization.sql

# Vérifier les transitions séquentielles, UPDATE/DELETE et la sérialisation des validations.
psql -v ON_ERROR_STOP=1 <<'SQL'
INSERT INTO public.lex_contributions (id) VALUES
 ('10000000-0000-4000-8000-000000000001'),
 ('10000000-0000-4000-8000-000000000002'),
 ('10000000-0000-4000-8000-000000000003'),
 ('10000000-0000-4000-8000-000000000004'),
 ('10000000-0000-4000-8000-000000000005'),
 ('10000000-0000-4000-8000-000000000006'),
 ('10000000-0000-4000-8000-000000000007'),
 ('10000000-0000-4000-8000-000000000008'),
 ('10000000-0000-4000-8000-000000000009');

-- Une décision place la contribution en revue ; deux validations indépendantes l'approuvent.
INSERT INTO public.lex_validations (contribution_id,validator_id,decision)
VALUES ('10000000-0000-4000-8000-000000000001','55555555-5555-4555-8555-555555555555','approve');
DO $assert$ BEGIN
 IF (SELECT status FROM public.lex_contributions WHERE id='10000000-0000-4000-8000-000000000001') <> 'in_review'
 THEN RAISE EXCEPTION 'ASSERTION_FAILED: une approbation doit placer la contribution en revue'; END IF;
END $assert$;
INSERT INTO public.lex_validations (contribution_id,validator_id,decision)
VALUES ('10000000-0000-4000-8000-000000000001','33333333-3333-4333-8333-333333333333','approve');
DO $assert$ BEGIN
 IF (SELECT status FROM public.lex_contributions WHERE id='10000000-0000-4000-8000-000000000001') <> 'approved'
 THEN RAISE EXCEPTION 'ASSERTION_FAILED: deux approbations indépendantes doivent approuver'; END IF;
END $assert$;

-- Une décision de rejet ouvre l'arbitrage.
INSERT INTO public.lex_validations (contribution_id,validator_id,decision)
VALUES ('10000000-0000-4000-8000-000000000002','55555555-5555-4555-8555-555555555555','reject');
DO $assert$ BEGIN
 IF (SELECT status FROM public.lex_contributions WHERE id='10000000-0000-4000-8000-000000000002') <> 'arbitration'
 THEN RAISE EXCEPTION 'ASSERTION_FAILED: rejet non routé vers arbitrage'; END IF;
END $assert$;

-- La suppression de la dernière décision réinitialise un état éditorial non terminal.
INSERT INTO public.lex_validations (contribution_id,validator_id,decision)
VALUES ('10000000-0000-4000-8000-000000000003','55555555-5555-4555-8555-555555555555','approve');
DELETE FROM public.lex_validations WHERE contribution_id='10000000-0000-4000-8000-000000000003';
DO $assert$ BEGIN
 IF (SELECT status FROM public.lex_contributions WHERE id='10000000-0000-4000-8000-000000000003') <> 'submitted'
 THEN RAISE EXCEPTION 'ASSERTION_FAILED: DELETE n''a pas réinitialisé le statut'; END IF;
END $assert$;

-- Déplacer une validation recalcule l'ancienne et la nouvelle contribution.
INSERT INTO public.lex_validations (contribution_id,validator_id,decision)
VALUES ('10000000-0000-4000-8000-000000000004','55555555-5555-4555-8555-555555555555','approve');
UPDATE public.lex_validations
SET contribution_id='10000000-0000-4000-8000-000000000005'
WHERE contribution_id='10000000-0000-4000-8000-000000000004';
DO $assert$ BEGIN
 IF (SELECT status FROM public.lex_contributions WHERE id='10000000-0000-4000-8000-000000000004') <> 'submitted'
 THEN RAISE EXCEPTION 'ASSERTION_FAILED: ancienne contribution non recalculée après UPDATE'; END IF;
 IF (SELECT status FROM public.lex_contributions WHERE id='10000000-0000-4000-8000-000000000005') <> 'in_review'
 THEN RAISE EXCEPTION 'ASSERTION_FAILED: nouvelle contribution non recalculée après UPDATE'; END IF;
END $assert$;

-- Déplacer une validation vers une autre ronde recalcule les deux états.
INSERT INTO public.lex_validations (contribution_id,validator_id,decision,validation_round)
VALUES ('10000000-0000-4000-8000-000000000006','55555555-5555-4555-8555-555555555555','approve',1);
UPDATE public.lex_validations SET validation_round=2
WHERE contribution_id='10000000-0000-4000-8000-000000000006';
DO $assert$ BEGIN
 IF (SELECT status FROM public.lex_contributions WHERE id='10000000-0000-4000-8000-000000000006') <> 'in_review'
 THEN RAISE EXCEPTION 'ASSERTION_FAILED: changement de ronde non recalculé'; END IF;
END $assert$;

-- Les états terminaux restent immuables.
UPDATE public.lex_contributions SET status='published'
WHERE id='10000000-0000-4000-8000-000000000008';
INSERT INTO public.lex_validations (contribution_id,validator_id,decision)
VALUES ('10000000-0000-4000-8000-000000000008','55555555-5555-4555-8555-555555555555','reject');
DO $assert$ BEGIN
 IF (SELECT status FROM public.lex_contributions WHERE id='10000000-0000-4000-8000-000000000008') <> 'published'
 THEN RAISE EXCEPTION 'ASSERTION_FAILED: statut terminal modifié'; END IF;
END $assert$;

-- Le délai est placé avant le trigger de recalcul (ordre alphabétique des triggers AFTER).
CREATE OR REPLACE FUNCTION public.lex_test_delay_validation_insert()
RETURNS trigger LANGUAGE plpgsql
AS $test_delay$ BEGIN PERFORM pg_sleep(0.4); RETURN NEW; END; $test_delay$;
CREATE TRIGGER a_lex_test_delay_after_insert
AFTER INSERT ON public.lex_validations
FOR EACH ROW EXECUTE FUNCTION public.lex_test_delay_validation_insert();
SQL

approval_tmp=$(mktemp -d)
psql -v ON_ERROR_STOP=1 -q >"$approval_tmp/validator1.log" 2>&1 <<'SQL' &
INSERT INTO public.lex_validations (contribution_id,validator_id,decision)
VALUES ('10000000-0000-4000-8000-000000000009','55555555-5555-4555-8555-555555555555','approve');
SQL
approval_pid1=$!
sleep 0.05
psql -v ON_ERROR_STOP=1 -q >"$approval_tmp/validator2.log" 2>&1 <<'SQL' &
INSERT INTO public.lex_validations (contribution_id,validator_id,decision)
VALUES ('10000000-0000-4000-8000-000000000009','33333333-3333-4333-8333-333333333333','approve');
SQL
approval_pid2=$!
approval_status1=0; wait "$approval_pid1" || approval_status1=$?
approval_status2=0; wait "$approval_pid2" || approval_status2=$?
if [[ $approval_status1 -ne 0 || $approval_status2 -ne 0 ]]; then
  cat "$approval_tmp/validator1.log" "$approval_tmp/validator2.log"
  rm -rf "$approval_tmp"
  echo "ASSERTION_FAILED: validations concurrentes en erreur"
  exit 1
fi
rm -rf "$approval_tmp"

psql -v ON_ERROR_STOP=1 <<'SQL'
DO $concurrent$
DECLARE v_status public.lex_contribution_status; v_count integer;
BEGIN
 SELECT status INTO v_status FROM public.lex_contributions
 WHERE id='10000000-0000-4000-8000-000000000009';
 SELECT count(*) INTO v_count FROM public.lex_validations
 WHERE contribution_id='10000000-0000-4000-8000-000000000009' AND decision='approve';
 IF v_count <> 2 OR v_status <> 'approved' THEN
   RAISE EXCEPTION 'ASSERTION_FAILED: validations concurrentes perdues (count %, status %)',v_count,v_status;
 END IF;
END;
$concurrent$;
DROP TRIGGER a_lex_test_delay_after_insert ON public.lex_validations;
DROP FUNCTION public.lex_test_delay_validation_insert();
SQL

psql -v ON_ERROR_STOP=1 <<'SQL'
-- AAL1 ne doit jamais autoriser lex_admin, même en appelant directement la fonction SQL.
BEGIN;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', '11111111-1111-4111-8111-111111111111', true);
SELECT set_config('request.jwt.claim.aal', 'aal1', true);
DO $aal$
BEGIN
  IF public.lex_has_role('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', ARRAY['lex_admin']::text[]) THEN
    RAISE EXCEPTION 'ASSERTION_FAILED: lex_admin autorisé avec AAL1';
  END IF;
END;
$aal$;
ROLLBACK;

-- Une session Supabase anonyme (JWT is_anonymous=true) ne peut pas lire les rôles.
BEGIN;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', '11111111-1111-4111-8111-111111111111', true);
SELECT set_config('request.jwt.claim.aal', 'aal2', true);
SELECT set_config('request.jwt.claim.is_anonymous', 'true', true);
DO $anon$
BEGIN
  IF EXISTS (
    SELECT 1 FROM public.lex_user_roles
    WHERE user_id = auth.uid()
  ) THEN
    RAISE EXCEPTION 'ASSERTION_FAILED: session anonyme a lu les rôles Lexicon';
  END IF;
END;
$anon$;
ROLLBACK;

-- Le répertoire est accessible au lex_admin de sa commune, pas au gestionnaire.
BEGIN;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', '11111111-1111-4111-8111-111111111111', true);
DO $$
DECLARE v_count integer;
BEGIN
  SELECT count(*) INTO v_count
  FROM public.lex_list_commune_profiles('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa');
  IF v_count <> 5 THEN
    RAISE EXCEPTION 'ASSERTION_FAILED: répertoire communal incomplet (% profils)', v_count;
  END IF;
END;
$$;
COMMIT;

BEGIN;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', '22222222-2222-4222-8222-222222222222', true);
DO $$
DECLARE v_count integer;
BEGIN
  SELECT count(*) INTO v_count
  FROM public.lex_list_commune_profiles('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa');
  IF v_count <> 0 THEN
    RAISE EXCEPTION 'ASSERTION_FAILED: lex_manager a accès au répertoire admin';
  END IF;
END;
$$;
ROLLBACK;

-- Un profil citoyen ne peut pas recevoir un rôle d'administration du module.
BEGIN;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', '11111111-1111-4111-8111-111111111111', true);
DO $$
BEGIN
  BEGIN
    INSERT INTO public.lex_user_roles (commune_id, user_id, role, reason)
    VALUES ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', '66666666-6666-4666-8666-666666666666', 'lex_admin', 'Tentative admin citoyen');
    RAISE EXCEPTION 'ASSERTION_FAILED: lex_admin attribué à un profil citoyen';
  EXCEPTION
    WHEN check_violation THEN NULL;
  END;
END;
$$;
ROLLBACK;

-- L'administrateur attribue un rôle inférieur à un profil de sa commune.
BEGIN;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', '11111111-1111-4111-8111-111111111111', true);
INSERT INTO public.lex_user_roles (commune_id, user_id, role, reason)
VALUES ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', '33333333-3333-4333-8333-333333333333', 'lex_contributor', 'Contribution au dictionnaire');
COMMIT;

-- Le gestionnaire peut attribuer un rôle inférieur.
BEGIN;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', '22222222-2222-4222-8222-222222222222', true);
INSERT INTO public.lex_user_roles (commune_id, user_id, role, reason)
VALUES ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', '55555555-5555-4555-8555-555555555555', 'lex_validator', 'Validation linguistique');
COMMIT;

-- Le gestionnaire ne peut pas attribuer lex_admin.
BEGIN;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', '22222222-2222-4222-8222-222222222222', true);
DO $$
BEGIN
  BEGIN
    INSERT INTO public.lex_user_roles (commune_id, user_id, role, reason)
    VALUES ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', '55555555-5555-4555-8555-555555555555', 'lex_admin', 'Tentative interdite');
    RAISE EXCEPTION 'ASSERTION_FAILED: lex_manager a attribué lex_admin';
  EXCEPTION
    WHEN insufficient_privilege THEN NULL;
  END;
END;
$$;
ROLLBACK;

-- Un administrateur ne peut pas affecter un profil d'une autre commune.
BEGIN;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', '11111111-1111-4111-8111-111111111111', true);
DO $$
BEGIN
  BEGIN
    INSERT INTO public.lex_user_roles (commune_id, user_id, role, reason)
    VALUES ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', '44444444-4444-4444-8444-444444444444', 'lex_reader', 'Tentative intercommune');
    RAISE EXCEPTION 'ASSERTION_FAILED: affectation intercommune acceptée';
  EXCEPTION
    WHEN check_violation THEN NULL;
  END;
END;
$$;
ROLLBACK;

-- Les identifiants d'une affectation existante ne peuvent pas être réécrits.
BEGIN;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', '11111111-1111-4111-8111-111111111111', true);
DO $$
BEGIN
  BEGIN
    UPDATE public.lex_user_roles
    SET user_id = '44444444-4444-4444-8444-444444444444'
    WHERE commune_id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
      AND user_id = '33333333-3333-4333-8333-333333333333'
      AND role = 'lex_contributor';
    RAISE EXCEPTION 'ASSERTION_FAILED: identité affectation modifiée';
  EXCEPTION
    WHEN insufficient_privilege THEN NULL;
  END;
END;
$$;
ROLLBACK;

-- L'administrateur crée un second administrateur, puis peut révoquer son propre rôle.
BEGIN;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', '11111111-1111-4111-8111-111111111111', true);
INSERT INTO public.lex_user_roles (commune_id, user_id, role, reason)
VALUES ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', '55555555-5555-4555-8555-555555555555', 'lex_admin', 'Relève administrative');
UPDATE public.lex_user_roles
SET revoked_at = now()
WHERE commune_id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
  AND user_id = '11111111-1111-4111-8111-111111111111'
  AND role = 'lex_admin';
COMMIT;

-- Le dernier administrateur actif ne peut pas se révoquer.
BEGIN;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', '55555555-5555-4555-8555-555555555555', true);
DO $$
BEGIN
  BEGIN
    UPDATE public.lex_user_roles
    SET revoked_at = now()
    WHERE commune_id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
      AND user_id = '55555555-5555-4555-8555-555555555555'
      AND role = 'lex_admin';
    RAISE EXCEPTION 'ASSERTION_FAILED: dernier administrateur révoqué';
  EXCEPTION
    WHEN check_violation THEN NULL;
  END;
END;
$$;
ROLLBACK;

-- Un rôle existant ne donne plus accès à l'ancienne commune après changement de rattachement.
UPDATE public.profiles
SET commune_id = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'
WHERE id = '33333333-3333-4333-8333-333333333333';

BEGIN;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', '33333333-3333-4333-8333-333333333333', true);
DO $$
BEGIN
  IF public.lex_has_role(
    'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
    ARRAY['lex_contributor']::text[]
  ) THEN
    RAISE EXCEPTION 'ASSERTION_FAILED: rôle d''une autre commune encore actif';
  END IF;
END;
$$;
ROLLBACK;

-- Test de concurrence réel : deux sessions révoquent simultanément deux admins.
-- Une seule transaction doit réussir ; l'autre doit constater le compteur à 1.
BEGIN;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', '55555555-5555-4555-8555-555555555555', true);
SELECT set_config('request.jwt.claim.aal', 'aal2', true);
INSERT INTO public.lex_user_roles (commune_id, user_id, role, reason)
VALUES ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', '22222222-2222-4222-8222-222222222222', 'lex_admin', 'Test de concurrence');
COMMIT;
SQL

race_tmp=$(mktemp -d)
psql -v ON_ERROR_STOP=1 >"$race_tmp/admin1.log" 2>&1 <<'SQL' &
BEGIN;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', '55555555-5555-4555-8555-555555555555', true);
SELECT set_config('request.jwt.claim.aal', 'aal2', true);
UPDATE public.lex_user_roles SET revoked_at = clock_timestamp()
WHERE commune_id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
  AND user_id = '55555555-5555-4555-8555-555555555555'
  AND role = 'lex_admin' AND revoked_at IS NULL;
SELECT pg_sleep(1);
COMMIT;
SQL
race_pid1=$!
sleep 0.15
psql -v ON_ERROR_STOP=1 >"$race_tmp/admin2.log" 2>&1 <<'SQL' &
BEGIN;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', '22222222-2222-4222-8222-222222222222', true);
SELECT set_config('request.jwt.claim.aal', 'aal2', true);
UPDATE public.lex_user_roles SET revoked_at = clock_timestamp()
WHERE commune_id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
  AND user_id = '22222222-2222-4222-8222-222222222222'
  AND role = 'lex_admin' AND revoked_at IS NULL;
SELECT pg_sleep(1);
COMMIT;
SQL
race_pid2=$!
race_status1=0; wait "$race_pid1" || race_status1=$?
race_status2=0; wait "$race_pid2" || race_status2=$?
if ! { [[ $race_status1 -eq 0 && $race_status2 -ne 0 ]] || [[ $race_status2 -eq 0 && $race_status1 -ne 0 ]]; }; then
  cat "$race_tmp/admin1.log" "$race_tmp/admin2.log"
  rm -rf "$race_tmp"
  echo "ASSERTION_FAILED: les deux révocations concurrentes n'ont pas produit exactement un succès"
  exit 1
fi
rm -rf "$race_tmp"

psql -v ON_ERROR_STOP=1 <<'SQL'
DO $race$
DECLARE actual_count bigint; cached_count bigint;
BEGIN
  SELECT count(*) INTO actual_count
  FROM public.lex_user_roles r
  JOIN public.profiles p ON p.id = r.user_id AND p.commune_id = r.commune_id AND p.actif IS TRUE
  WHERE r.commune_id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
    AND r.role = 'lex_admin' AND r.revoked_at IS NULL AND r.expires_at IS NULL;
  SELECT active_admin_count INTO cached_count
  FROM private.lex_commune_admin_counts
  WHERE commune_id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
  IF actual_count <> cached_count OR cached_count <> 1 THEN
    RAISE EXCEPTION 'ASSERTION_FAILED: compteur admin incohérent (réel %, compteur %)', actual_count, cached_count;
  END IF;
END;
$race$;

-- Le profil du dernier administrateur ne peut pas être désactivé non plus.
DO $profile$
DECLARE
  v_last_admin uuid;
BEGIN
  SELECT user_id INTO v_last_admin
  FROM public.lex_user_roles
  WHERE commune_id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
    AND role = 'lex_admin' AND revoked_at IS NULL AND expires_at IS NULL
  LIMIT 1;

  BEGIN
    UPDATE public.profiles SET actif = false WHERE id = v_last_admin;
    RAISE EXCEPTION 'ASSERTION_FAILED: désactivation du dernier profil admin acceptée';
  EXCEPTION
    WHEN check_violation THEN NULL;
  END;

  IF NOT EXISTS (SELECT 1 FROM public.profiles WHERE id = v_last_admin AND actif IS TRUE) THEN
    RAISE EXCEPTION 'ASSERTION_FAILED: profil du dernier admin devenu inactif';
  END IF;
END;
$profile$;

-- Les clients authentifiés ne disposent pas du privilège DELETE.
DO $delete$
DECLARE
  v_function text;
BEGIN
  IF has_table_privilege('authenticated', 'public.lex_user_roles', 'DELETE') THEN
    RAISE EXCEPTION 'ASSERTION_FAILED: DELETE encore accordé à authenticated';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_proc
    WHERE oid = 'public.lex_guard_entry_mutation()'::regprocedure
      AND coalesce(proconfig, ARRAY[]::text[]) @> ARRAY['search_path=""']
  ) THEN
    RAISE EXCEPTION 'ASSERTION_FAILED: search_path non épinglé sur le trigger SECURITY DEFINER';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_proc
    WHERE oid = 'public.lex_can_validate(uuid)'::regprocedure
      AND coalesce(proconfig, ARRAY[]::text[]) @> ARRAY['search_path=""']
  ) THEN
    RAISE EXCEPTION 'ASSERTION_FAILED: search_path non épinglé sur lex_can_validate';
  END IF;

  FOREACH v_function IN ARRAY ARRAY[
    'public.lex_audit_row()',
    'public.lex_guard_child_editorial_status()',
    'public.lex_guard_child_tenant()',
    'public.lex_guard_entry_mutation()',
    'public.lex_guard_validation()',
    'public.lex_refresh_contribution_status()',
    'public.lex_validation_immutable()'
  ] LOOP
    IF has_function_privilege('authenticated', v_function, 'EXECUTE') THEN
      RAISE EXCEPTION 'ASSERTION_FAILED: fonction trigger exposée en RPC: %', v_function;
    END IF;
  END LOOP;
END;
$delete$;

-- Nettoyage obligatoire : les scripts PostgreSQL suivants réutilisent public.profiles
-- avec un contrat différent. Le test ne laisse aucun objet Lexicon dans leur base partagée.
DROP TABLE public.lex_validations;
DROP TABLE public.lex_contributions;
DROP TYPE public.lex_validation_decision;
DROP TYPE public.lex_contribution_status;
DROP TABLE public.lex_user_roles;
DROP TRIGGER IF EXISTS lex_profiles_admin_count_guard ON public.profiles;
DROP FUNCTION private.lex_guard_profile_admin_count();
DROP FUNCTION private.lex_guard_user_role_mutation();
DROP FUNCTION private.lex_adjust_commune_admin_count(uuid, integer);
DROP TABLE private.lex_commune_admin_counts;
DROP FUNCTION public.lex_list_commune_profiles(uuid);
DROP FUNCTION public.lex_can_manage(uuid);
DROP FUNCTION public.lex_has_role(uuid, text[]);
DROP FUNCTION public.lex_current_user_is_active();
DROP FUNCTION public.lex_audit_row();
DROP FUNCTION public.lex_guard_child_editorial_status();
DROP FUNCTION public.lex_guard_child_tenant();
DROP FUNCTION public.lex_guard_entry_mutation();
DROP FUNCTION public.lex_guard_validation();
DROP FUNCTION public.lex_can_validate(uuid);
DROP FUNCTION public.lex_refresh_contribution_status();
DROP FUNCTION public.lex_validation_immutable();
DROP TABLE public.profiles;
DROP TABLE public.communes;
DROP FUNCTION auth.jwt();
DROP FUNCTION auth.uid();

SELECT 'PASS: MAIRIE LEXICON role management security tests' AS result;
SQL
