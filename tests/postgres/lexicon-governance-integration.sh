#!/usr/bin/env bash
set -euo pipefail

# MAIRIE LEXICON — gouvernance (F1 à F6, double validation, proposition IA, isolation, surface RPC).
# Base jetable : aucun accès à la production. Source des 18 tests : Dossier d'architecture §13.
# NO_GOV=1 saute la migration 2, pour démontrer que les failles F1 à F6 font échouer leurs tests.
cd "$(dirname "$0")/../.."
DB=lexicon_governance_test
TMP=$(mktemp -d)
export PGOPTIONS="-c client_min_messages=warning"
run() { psql -X -q -v ON_ERROR_STOP=1 -d "$DB" "$@"; }
psql -X -q -v ON_ERROR_STOP=1 -c "DROP DATABASE IF EXISTS $DB" -c "CREATE DATABASE $DB"
trap 'rm -rf "$TMP"; psql -X -q -c "DROP DATABASE IF EXISTS $DB"' EXIT

run <<'SQL'
DO $r$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END $r$;
CREATE SCHEMA auth;
CREATE SCHEMA private;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS
  $$ SELECT NULLIF(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
CREATE FUNCTION auth.jwt() RETURNS jsonb LANGUAGE sql STABLE AS $$
  SELECT jsonb_build_object('sub', auth.uid(),
    'aal', coalesce(NULLIF(current_setting('request.jwt.claim.aal', true), ''), 'aal2'),
    'is_anonymous', coalesce(NULLIF(current_setting('request.jwt.claim.is_anonymous', true), ''), 'false')::boolean) $$;
GRANT USAGE ON SCHEMA auth, public TO anon, authenticated, service_role;
CREATE TABLE public.communes (id uuid PRIMARY KEY, slug text NOT NULL UNIQUE);
CREATE TABLE public.profiles (id uuid PRIMARY KEY, commune_id uuid REFERENCES public.communes(id),
  actif boolean NOT NULL DEFAULT true, nom text, role text, service text);
INSERT INTO public.communes VALUES ('aaaaaaaa-0000-4000-8000-000000000000','fimela'),
                                   ('bbbbbbbb-0000-4000-8000-000000000000','autre');
SQL
# Les rôles sont communs à tout le serveur : en CI, service_role existe déjà sans BYPASSRLS
# (laissé par un test précédent). On reproduit Supabase, puis on remet l'état trouvé.
if [ "$(psql -X -At -d "$DB" -c "SELECT rolbypassrls FROM pg_roles WHERE rolname='service_role'")" = f ]; then
  run -c "ALTER ROLE service_role BYPASSRLS"
  trap 'psql -X -q -c "ALTER ROLE service_role NOBYPASSRLS"; rm -rf "$TMP"; psql -X -q -c "DROP DATABASE IF EXISTS $DB"' EXIT
fi
run -f supabase/baseline/lexicon_v1_as_deployed.sql >/dev/null
# Comme sur Supabase : les nouveaux objets reçoivent tous les droits par défaut, à la migration de les retirer.
run -c "ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO anon, authenticated, service_role"

passed=0
failed=0
skipped=0

skip() {
  skipped=$((skipped + 1))
  echo "SKIP: $1 — $2"
}

check() {
  # check "<id> <titre>" <commande...> : réservé à la Phase 2 (retirer alors le skip correspondant).
  local nom="$1"
  shift
  if "$@"; then
    passed=$((passed + 1))
    echo "PASS: $nom"
  else
    failed=$((failed + 1))
    echo "ASSERTION_FAILED: $nom"
  fi
}


up1() { run -f supabase/migrations/20261216090000_lexicon_variant_kind_inflected.sql; run -f supabase/migrations/20261216090100_lexicon_scope_model.sql; }
up2() { run -f supabase/migrations/20261217000000_lexicon_governance_circuit.sql; }
down2() { run -f supabase/rollback/20261217000000_lexicon_governance_circuit.down.sql; }
snapshot() {
  run -At <<'SQL'
SELECT 'col', table_name, column_name, udt_name, is_nullable, column_default FROM information_schema.columns WHERE table_schema='public' ORDER BY 2,3;
SELECT 'con', conrelid::regclass, conname, pg_get_constraintdef(oid) FROM pg_constraint WHERE connamespace='public'::regnamespace ORDER BY 2::text,3;
SELECT 'pol', tablename, policyname, permissive, roles, cmd, qual, with_check FROM pg_policies WHERE schemaname='public' ORDER BY 2,3;
SELECT 'fun', proname, prosrc, proconfig, prosecdef FROM pg_proc WHERE pronamespace='public'::regnamespace ORDER BY 2;
SELECT 'trg', tgrelid::regclass, tgname, pg_get_triggerdef(oid) FROM pg_trigger WHERE NOT tgisinternal ORDER BY 2::text,3;
SELECT 'idx', indexname, indexdef FROM pg_indexes WHERE schemaname='public' ORDER BY 2;
SELECT 'acl', table_name, grantee, privilege_type FROM information_schema.role_table_grants WHERE table_schema='public' ORDER BY 2,3,4;
SELECT 'colacl', table_name, column_name, grantee, privilege_type FROM information_schema.column_privileges WHERE table_schema='public' ORDER BY 2,3,4,5;
SQL
}

# La baseline n'exporte pas les droits d'exécution : on reproduit ceux relevés en production le 2026-12-16
# (anon : lex_search seul).
run <<'SQL'
DO $$ DECLARE f record;
BEGIN
  FOR f IN SELECT oid::regprocedure AS sig, proname, prorettype FROM pg_proc
           WHERE pronamespace='public'::regnamespace AND proname LIKE 'lex\_%' LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon', f.sig);
    IF f.prorettype <> 'trigger'::regtype THEN EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', f.sig); END IF;
    IF f.proname = 'lex_search' THEN EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO anon', f.sig); END IF;
  END LOOP;
END $$;
SQL

up1
if [ -z "${NO_GOV:-}" ]; then
  snapshot > "$TMP/avant"
  up2; down2; snapshot > "$TMP/apres"
  diff "$TMP/avant" "$TMP/apres" || { echo "ASSERTION_FAILED: la descente ne restaure pas le catalogue"; exit 1; }
  echo "PASS: montée puis descente, catalogue identique"
  up2
fi

# Identités : 1 contributeur, 2 et 3 validateurs, 4 validateur sans compétence, 5 arbitre,
# 6 gestionnaire (commune A) ; 7 contributeur et 8 validateur (commune B).
run <<'SQL'
INSERT INTO public.profiles (id, commune_id, nom, role)
SELECT ('a0000000-0000-4000-8000-00000000000' || n)::uuid,
       (CASE WHEN n < 7 THEN 'aaaaaaaa' ELSE 'bbbbbbbb' END || '-0000-4000-8000-000000000000')::uuid, 'u' || n, 'agent'
FROM generate_series(1, 8) n;
INSERT INTO public.lex_user_roles (commune_id, user_id, role, reason)
SELECT p.commune_id, p.id, r.role, 'test' FROM public.profiles p JOIN (VALUES
  ('u1','lex_contributor'), ('u2','lex_validator'), ('u3','lex_validator'), ('u4','lex_validator'),
  ('u5','lex_arbitrator'), ('u5','lex_validator'), ('u6','lex_manager'), ('u7','lex_contributor'), ('u8','lex_validator')
) r(nom, role) ON r.nom = p.nom;
INSERT INTO public.lex_languages (code, name) VALUES ('wo', 'Wolof'), ('fr', 'Français') ON CONFLICT DO NOTHING;
INSERT INTO public.lex_sources (id, commune_id, title, source_type) VALUES
  ('50000000-0000-4000-8000-000000000001','aaaaaaaa-0000-4000-8000-000000000000','Source A','book');
SQL
if [ -z "${NO_GOV:-}" ]; then
  run -c "UPDATE public.lex_user_roles r SET competence_languages = '{wo}' FROM public.profiles p WHERE p.id = r.user_id AND p.nom <> 'u4'"
fi

run <<'SQL'
CREATE SCHEMA t;
GRANT USAGE ON SCHEMA t TO authenticated, anon;
CREATE FUNCTION t.u(n int) RETURNS uuid LANGUAGE sql AS $$ SELECT ('a0000000-0000-4000-8000-00000000000' || n)::uuid $$;
CREATE FUNCTION t.a() RETURNS uuid LANGUAGE sql AS $$ SELECT 'aaaaaaaa-0000-4000-8000-000000000000'::uuid $$;
-- Exécute une requête comme l'utilisateur n et renvoie sa première valeur.
CREATE FUNCTION t.as(n int, q text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE v text;
BEGIN
  PERFORM set_config('request.jwt.claim.sub', t.u(n)::text, true);
  PERFORM set_config('role', 'authenticated', true);
  EXECUTE q INTO v;
  PERFORM set_config('role', 'none', true);
  RETURN v;
END $$;
CREATE FUNCTION t.ok(n int, q text, attendu text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE v text := t.as(n, q);
BEGIN
  IF v IS DISTINCT FROM attendu THEN RAISE EXCEPTION 'attendu %, obtenu % : %', attendu, v, q; END IF;
END $$;
CREATE FUNCTION t.err(n int, q text, code text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  BEGIN
    PERFORM t.as(n, q);
  EXCEPTION WHEN OTHERS THEN
    IF SQLSTATE = code THEN RETURN; END IF;
    RAISE EXCEPTION 'code % attendu, obtenu % (%) : %', code, SQLSTATE, SQLERRM, q;
  END;
  RAISE EXCEPTION 'aurait dû être refusé : %', q;
END $$;
CREATE FUNCTION t.entry(lemma text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_build_object('entry', jsonb_build_object('language_code','wo','lemma',lemma,'entry_kind','word','visibility','commune'),
    'senses', jsonb_build_array(jsonb_build_object('definition','def')),
    'sources', jsonb_build_array(jsonb_build_object('source_id','50000000-0000-4000-8000-000000000001'))) $$;
CREATE FUNCTION t.draft(lemma text, type text DEFAULT 'new_entry', p jsonb DEFAULT NULL, target uuid DEFAULT NULL) RETURNS uuid LANGUAGE sql AS $$
  SELECT t.as(1, format('INSERT INTO public.lex_contributions (commune_id, contribution_type, target_entry_id, payload, submitter_id) VALUES (%L,%L,%L,%L,%L) RETURNING id',
    t.a(), type, target, coalesce(p, t.entry(lemma)), t.u(1)))::uuid $$;
CREATE FUNCTION t.submit(c uuid) RETURNS uuid LANGUAGE plpgsql AS $$
BEGIN PERFORM t.as(1, format('SELECT public.lex_submit(%L)', c)); RETURN c; END $$;
CREATE FUNCTION t.review(n int, c uuid, d text DEFAULT 'approve') RETURNS text LANGUAGE sql AS $$
  SELECT t.as(n, format('SELECT public.lex_review(%L,%L,%L)', c, d, 'motif')) $$;
CREATE FUNCTION t.approved(lemma text, type text DEFAULT 'new_entry', p jsonb DEFAULT NULL, target uuid DEFAULT NULL) RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE c uuid := t.submit(t.draft(lemma, type, p, target));
BEGIN PERFORM t.review(2, c); PERFORM t.review(3, c); RETURN c; END $$;
CREATE FUNCTION t.publish(c uuid) RETURNS uuid LANGUAGE sql AS $$ SELECT t.as(6, format('SELECT public.lex_publish(%L)', c))::uuid $$;
CREATE FUNCTION t.status(c uuid) RETURNS text LANGUAGE sql AS $$ SELECT status::text FROM public.lex_contributions WHERE id = c $$;
CREATE FUNCTION t.must(cond boolean, msg text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF cond IS NOT TRUE THEN RAISE EXCEPTION '%', msg; END IF; END $$;
SQL

# Chaque test : une transaction psql, réussie seulement si toutes ses assertions passent.
q() { run -o /dev/null 2>"$TMP/err" || { sed 's/^/    /' "$TMP/err" | head -4; return 1; }; }

t01() { q <<'SQL'
DO $$ DECLARE c uuid := t.draft('t01'); n int;
BEGIN
  FOREACH n IN ARRAY ARRAY[1,2,5,6] LOOP
    PERFORM t.err(n, format('UPDATE public.lex_contributions SET status=''approved'' WHERE id=%L', c), '42501');
  END LOOP;
  PERFORM t.err(1, format('UPDATE public.lex_contributions SET submitter_id=%L WHERE id=%L', t.u(2), c), '42501');
  PERFORM t.err(1, format('INSERT INTO public.lex_contributions (commune_id,contribution_type,payload,submitter_id,status) VALUES (%L,''new_entry'',''{}'',%L,''submitted'')', t.a(), t.u(1)), '42501');
  PERFORM t.submit(c);
  -- contenu figé : ni l'auteur ni un validateur ne modifient un dossier soumis
  PERFORM t.ok(1, format('WITH u AS (UPDATE public.lex_contributions SET payload=''{}'' WHERE id=%L RETURNING 1) SELECT count(*) FROM u', c), '0');
  PERFORM t.ok(2, format('WITH u AS (UPDATE public.lex_contributions SET payload=''{}'' WHERE id=%L RETURNING 1) SELECT count(*) FROM u', c), '0');
END $$;
SQL
}
t02() { q <<'SQL'
DO $$ DECLARE n int; q text;
BEGIN
  FOREACH n IN ARRAY ARRAY[1,2,6] LOOP
    FOREACH q IN ARRAY ARRAY['UPDATE public.lex_translations SET status=''validated''', 'UPDATE public.lex_variants SET status=''validated''',
      'UPDATE public.lex_examples SET status=''validated''', 'UPDATE public.lex_relations SET status=''validated''',
      'UPDATE public.lex_orthographic_rules SET status=''validated''', 'DELETE FROM public.lex_variants', 'DELETE FROM public.lex_relations'] LOOP
      PERFORM t.err(n, q, '42501');
    END LOOP;
  END LOOP;
END $$;
SQL
}
t03() { q <<'SQL'
DO $$ DECLARE id uuid;
BEGIN
  PERFORM t.err(6, format('INSERT INTO public.lex_entries (commune_id,language_code,lemma,status,published_at,created_by) VALUES (%L,''wo'',''direct'',''published'',now(),%L)', t.a(), t.u(6)), '42501');
  PERFORM t.err(6, 'UPDATE public.lex_entries SET status=''published''', '42501');
  -- le retrait immédiat reste possible, avec motif journalisé
  id := t.publish(t.approved('t03'));
  PERFORM t.err(6, format('SELECT public.lex_withdraw(''entry'',%L,'' '')', id), '22023');
  PERFORM t.err(1, format('SELECT public.lex_withdraw(''entry'',%L,''erreur'')', id), '42501');
  PERFORM t.as(6, format('SELECT public.lex_withdraw(''entry'',%L,''erreur'')', id));
  PERFORM t.must((SELECT status='archived' FROM public.lex_entries e WHERE e.id=t03.id), 'retrait') FROM (SELECT id) t03;
  PERFORM t.must(EXISTS (SELECT 1 FROM public.lex_audit_log WHERE operation='WITHDRAW' AND new_data->>'reason'='erreur'), 'motif journalisé');
END $$;
SQL
}
t04() { q <<'SQL'
DO $$ DECLARE v uuid; c uuid; n int; corr jsonb;
BEGIN
  v := t.publish(t.approved('t04'));
  FOREACH n IN ARRAY ARRAY[1,2,6] LOOP
    PERFORM t.err(n, 'UPDATE public.lex_senses SET definition=''x''', '42501');
    PERFORM t.err(n, 'DELETE FROM public.lex_senses', '42501');
    PERFORM t.err(n, 'UPDATE public.lex_entries SET lemma=''x''', '42501');
  END LOOP;
  -- la correction passe par un nouveau cycle et conserve l'historique
  corr := jsonb_set(t.entry('t04 corrigé'), '{senses,0,definition}', '"nouvelle"');
  c := t.as(1, format('SELECT public.lex_correct(%L,%L)', v, corr))::uuid;
  PERFORM t.submit(c); PERFORM t.review(2, c); PERFORM t.review(3, c); PERFORM t.publish(c);
  PERFORM t.must((SELECT lemma='t04 corrigé' AND revision=2 FROM public.lex_entries WHERE id=v), 'révision 2');
  PERFORM t.must(EXISTS (SELECT 1 FROM public.lex_audit_log WHERE table_name='lex_entries' AND old_data->>'lemma'='t04'), 'historique');
END $$;
SQL
}
t05() { q <<'SQL'
DO $$ DECLARE c uuid;
BEGIN
  c := t.draft('x', 'new_entry', '{"entry":{"lemma":"x"}}');
  PERFORM t.err(1, format('SELECT public.lex_submit(%L)', c), '22023');
  c := t.draft('x', 'new_entry', t.entry('x') || '{"status":"published"}');
  PERFORM t.err(1, format('SELECT public.lex_submit(%L)', c), '22023');
  c := t.draft('x', 'new_entry', t.entry('x') - 'sources' || '{"sources":[]}');
  PERFORM t.err(1, format('SELECT public.lex_submit(%L)', c), '22023');
  -- chaque type de contribution se publie
  PERFORM t.publish(t.approved('s', 'source', '{"title":"Locuteur","source_type":"interview","author_name":"N","access_level":"internal","language_code":"wo"}'));
  c := t.publish(t.approved('t05a'));
  PERFORM t.publish(t.approved('v', 'variant', '{"variant":"var","variant_kind":"regional"}', c));
  PERFORM t.publish(t.approved('tr', 'translation', jsonb_build_object('source_sense_id', (SELECT id FROM public.lex_senses WHERE entry_id=c), 'target_language_code','fr','target_text','mot')));
  PERFORM t.publish(t.approved('ex', 'example', jsonb_build_object('sense_id', (SELECT id FROM public.lex_senses WHERE entry_id=c), 'language_code','wo','sentence','phrase')));
  PERFORM t.publish(t.approved('r', 'relation', jsonb_build_object('entry_id', c, 'related_entry_id', t.publish(t.approved('t05b')), 'relation_type','derived')));
  PERFORM t.publish(t.approved('o', 'orthographic_rule', '{"language_code":"wo","pattern":"ñ","replacement":"ny","priority":1}'));
  PERFORM t.must((SELECT count(*)=1 FROM public.lex_variants WHERE entry_id=c AND status='validated'), 'variante');
END $$;
SQL
}
t06() { q <<'SQL'
DO $$ DECLARE c uuid := t.submit(t.draft('t06'));
BEGIN
  PERFORM t.err(4, format('SELECT public.lex_review(%L,''approve'')', c), '42501');  -- sans compétence
  PERFORM t.err(6, format('SELECT public.lex_review(%L,''approve'')', c), '42501');  -- gestionnaire
  PERFORM set_config('request.jwt.claim.aal', 'aal1', true);
  PERFORM t.err(2, format('SELECT public.lex_review(%L,''approve'')', c), '42501');  -- sans MFA
  PERFORM set_config('request.jwt.claim.aal', '', true);
  UPDATE public.lex_contributions SET ai_requested_by = t.u(2) WHERE id = c;
  PERFORM t.err(2, format('SELECT public.lex_review(%L,''approve'')', c), '42501');  -- demandeur IA
  UPDATE public.lex_contributions SET submitter_id = t.u(3) WHERE id = c;
  PERFORM t.err(3, format('SELECT public.lex_review(%L,''approve'')', c), '42501');  -- auteur
END $$;
SQL
}
t07() { q <<'SQL'
DO $$ DECLARE c uuid := t.submit(t.draft('t07'));
BEGIN
  PERFORM t.review(2, c);
  PERFORM t.must(t.status(c)='in_review', 'en relecture');
  PERFORM t.err(6, format('SELECT public.lex_publish(%L)', c), '55000');
  PERFORM t.err(2, format('SELECT public.lex_review(%L,''approve'')', c), '23505');
  -- une demande de modifications ouvre un nouveau tour : l'ancienne approbation ne compte plus
  PERFORM t.review(3, c, 'request_changes');
  PERFORM t.must((SELECT status='draft' AND current_round=2 FROM public.lex_contributions WHERE id=c), 'nouveau tour');
  PERFORM t.submit(c); PERFORM t.review(3, c);
  PERFORM t.must(t.status(c)='in_review', 'une seule approbation au tour 2');
END $$;
SQL
}
t08() { q <<'SQL'
DO $$ DECLARE c uuid := t.approved('t08'); id uuid;
BEGIN
  PERFORM t.must(t.status(c)='approved', 'approuvée');
  PERFORM t.err(2, format('SELECT public.lex_publish(%L)', c), '42501');
  id := t.publish(c);
  PERFORM t.must((SELECT status='published' AND created_by=t.u(1) AND published_by=t.u(6) FROM public.lex_entries e WHERE e.id=(SELECT target_entry_id FROM public.lex_contributions WHERE lex_contributions.id=c)), 'publiée');
  PERFORM t.err(6, format('SELECT public.lex_publish(%L)', c), '55000');
END $$;
SQL
}
t09() { q <<'SQL'
DO $$ DECLARE c uuid := t.submit(t.draft('t09'));
BEGIN
  PERFORM t.err(2, format('SELECT public.lex_review(%L,''reject'')', c), '22023');
  PERFORM t.review(2, c, 'reject');
  PERFORM t.must(t.status(c)='arbitration', 'arbitrage');
  PERFORM t.err(3, format('SELECT public.lex_review(%L,''approve'')', c), '55000');
  PERFORM t.err(6, format('SELECT public.lex_publish(%L)', c), '55000');
  PERFORM t.as(5, format('SELECT public.lex_arbitrate(%L,''return_to_draft'',''à revoir'')', c));
  PERFORM t.must((SELECT status='draft' AND current_round=2 FROM public.lex_contributions WHERE id=c), 'retour en brouillon');
  PERFORM t.submit(c); PERFORM t.review(2, c, 'reject');
  PERFORM t.as(5, format('SELECT public.lex_arbitrate(%L,''reject'',''refusé'')', c));
  PERFORM t.must(t.status(c)='rejected', 'rejet définitif');
END $$;
SQL
}
t10() { q <<'SQL'
DO $$ DECLARE c uuid := t.submit(t.draft('t10'));
BEGIN
  PERFORM t.review(5, c);
  PERFORM t.review(2, c, 'reject');
  PERFORM t.err(5, format('SELECT public.lex_arbitrate(%L,''reject'',''m'')', c), '42501');
  PERFORM t.err(3, format('SELECT public.lex_arbitrate(%L,''reject'',''m'')', c), '42501');
END $$;
SQL
}
t11() {
  local c sql r=0
  c=$(run -At -c "SELECT t.submit(t.draft('t11'))")
  for n in 2 3; do run -o /dev/null -c "BEGIN; SELECT t.review($n,'$c'); SELECT pg_sleep(1); COMMIT;" & done
  for p in $(jobs -p); do wait "$p" || r=1; done
  [ "$r" = 0 ] && [ "$(run -At -c "SELECT t.status('$c')")" = approved ] || return 1
  r=0
  for n in 1 2; do run -o /dev/null -c "BEGIN; SELECT t.publish('$c'); SELECT pg_sleep(1); COMMIT;" 2>/dev/null & done
  for p in $(jobs -p); do wait "$p" || r=$((r + 1)); done
  [ "$r" = 1 ] && [ "$(run -At -c "SELECT count(*) FROM public.lex_entries WHERE lemma='t11'")" = 1 ]
}
t12() { q <<'SQL'
DO $$ BEGIN
  PERFORM t.err(1, format('INSERT INTO public.lex_contributions (commune_id,contribution_type,payload,submitter_id,ai_generated) VALUES (%L,''new_entry'',''{}'',%L,true)', t.a(), t.u(1)), '42501');
END $$;
SQL
}
t13() { q <<'SQL'
SET ROLE service_role;
DO $$ BEGIN
  BEGIN
    INSERT INTO public.lex_contributions (commune_id,contribution_type,payload,ai_generated) VALUES ('aaaaaaaa-0000-4000-8000-000000000000','new_entry','{}',true);
    RAISE EXCEPTION 'origine IA incomplète acceptée';
  EXCEPTION WHEN check_violation THEN NULL;
  END;
  INSERT INTO public.lex_contributions (commune_id,contribution_type,payload,ai_generated,ai_provider,ai_model,ai_prompt_version,ai_requested_by)
  VALUES ('aaaaaaaa-0000-4000-8000-000000000000','new_entry','{}',true,'p','m','v1','a0000000-0000-4000-8000-000000000001');
END $$;
SQL
}
t14() { q <<'SQL'
DO $$ BEGIN
  PERFORM t.must((SELECT count(*)>0 FROM public.lex_audit_log WHERE operation='PUBLISH'), 'publications journalisées');
  PERFORM t.must(NOT EXISTS (SELECT 1 FROM public.lex_audit_log a WHERE a.operation='PUBLISH' AND
    (SELECT count(DISTINCT v.validator_id) FROM public.lex_validations v JOIN public.lex_contributions c ON c.id=v.contribution_id
     WHERE c.id::text=a.record_id AND v.validation_round=c.current_round AND v.decision='approve'
       AND v.validator_id IS DISTINCT FROM c.submitter_id) < 2), 'publication sans deux validations');
END $$;
SQL
}
t15() { q <<'SQL'
DO $$ DECLARE r record; n bigint; c uuid := t.submit(t.draft('t15'));
BEGIN
  FOR r IN SELECT table_name FROM information_schema.columns WHERE table_schema='public' AND column_name='commune_id' AND table_name LIKE 'lex\_%' LOOP
    IF has_table_privilege('authenticated', 'public.' || r.table_name, 'SELECT') THEN
      FOREACH n IN ARRAY ARRAY[7,8] LOOP
        PERFORM t.ok(n::int, format('SELECT count(*) FROM public.%I WHERE commune_id=%L', r.table_name, t.a()), '0');
      END LOOP;
    END IF;
  END LOOP;
  PERFORM t.ok(8, 'SELECT count(*) FROM public.lex_senses', '0');
  PERFORM t.ok(8, 'SELECT count(*) FROM public.lex_entry_sources', '0');
  PERFORM t.err(7, format('INSERT INTO public.lex_contributions (commune_id,contribution_type,payload,submitter_id) VALUES (%L,''new_entry'',''{}'',%L)', t.a(), t.u(7)), '42501');
  PERFORM t.ok(7, 'WITH d AS (DELETE FROM public.lex_contributions RETURNING 1) SELECT count(*) FROM d', '0');
  PERFORM t.err(7, format('SELECT public.lex_submit(%L)', c), '42501');
  PERFORM t.err(8, format('SELECT public.lex_review(%L,''approve'')', c), '42501');
  PERFORM t.err(8, format('SELECT public.lex_publish(%L)', c), '42501');
  PERFORM t.err(8, format('SELECT public.lex_withdraw(''entry'',%L,''m'')', (SELECT id FROM public.lex_entries LIMIT 1)), '42501');
END $$;
SQL
}
t16() { q <<'SQL'
DO $$ DECLARE c uuid := t.draft('t16');
BEGIN
  PERFORM set_config('request.jwt.claim.is_anonymous', 'true', true);
  PERFORM t.err(1, format('INSERT INTO public.lex_contributions (commune_id,contribution_type,payload,submitter_id) VALUES (%L,''new_entry'',''{}'',%L)', t.a(), t.u(1)), '42501');
  PERFORM t.ok(1, format('WITH u AS (UPDATE public.lex_contributions SET payload=''{}'' WHERE id=%L RETURNING 1) SELECT count(*) FROM u', c), '0');
  PERFORM t.err(1, format('SELECT public.lex_submit(%L)', c), '42501');
  PERFORM set_config('role', 'anon', true);
  BEGIN
    PERFORM public.lex_submit(c); RAISE EXCEPTION 'anon accepté';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END $$;
SQL
}
t17() { q <<'SQL'
DO $$ DECLARE v text;
BEGIN
  SELECT string_agg(proname, ',' ORDER BY proname COLLATE "C") INTO v FROM pg_proc
  WHERE pronamespace='public'::regnamespace AND proname LIKE 'lex\_%' AND prorettype <> 'trigger'::regtype
    AND has_function_privilege('authenticated', oid, 'execute');
  PERFORM t.must(v = 'lex_arbitrate,lex_can_manage,lex_can_validate,lex_correct,lex_current_user_is_active,lex_has_any_role,lex_has_role,lex_list_commune_profiles,lex_publish,lex_review,lex_search,lex_submit,lex_withdraw', 'authenticated : ' || v);
  SELECT string_agg(proname, ',') INTO v FROM pg_proc WHERE pronamespace='public'::regnamespace AND proname LIKE 'lex\_%'
    AND prorettype <> 'trigger'::regtype AND has_function_privilege('anon', oid, 'execute');
  PERFORM t.must(v = 'lex_search', 'anon : ' || v);
END $$;
SQL
}
t18() { q <<'SQL'
DO $$ DECLARE v text;
BEGIN
  SELECT string_agg(proname, ',') INTO v FROM pg_proc p
  WHERE pronamespace='public'::regnamespace AND proname = ANY (ARRAY['lex_submit','lex_review','lex_arbitrate','lex_publish','lex_withdraw','lex_correct',
      'lex_require_named_user','lex_require_reviewer','lex_entry_language','lex_validate_payload','lex_guard_entry_mutation'])
    AND (NOT prosecdef OR proconfig IS DISTINCT FROM ARRAY['search_path=""']
         OR has_function_privilege('anon', oid, 'execute')
         OR EXISTS (SELECT 1 FROM aclexplode(coalesce(proacl, acldefault('f', proowner))) a WHERE a.grantee = 0));
  PERFORM t.must(v IS NULL, 'non conforme : ' || v);
END $$;
SQL
}

check "T01 F1 le statut d'une contribution ne se modifie pas directement" t01
check "T02 F2 aucun contenu enfant ne passe à validated par une seule personne" t02
check "T03 F3 pas de publication directe ; retrait motivé conservé" t03
check "T04 F4 contenu publié immuable ; correction par nouveau cycle" t04
check "T05 F5 lex_publish seule porte ; payload mal structuré refusé" t05
check "T06 F6 sans compétence, sans MFA, auteur et demandeur IA refusés" t06
check "T07 une approbation ne publie pas" t07
check "T08 deux approbations indépendantes publient" t08
check "T09 un rejet ouvre l'arbitrage" t09
check "T10 un arbitre qui a validé ce tour est refusé" t10
check "T11 validations et publications concurrentes" t11
check "T12 ai_generated refusé à un client" t12
check "T13 proposition IA acceptée par service_role" t13
check "T14 aucune publication sans deux validations humaines" t14
check "T15 isolation entre communes" t15
check "T16 anon et jeton anonyme refusés" t16
check "T17 liste fermée des fonctions exécutables" t17
check "T18 SECURITY DEFINER : search_path vide, aucun droit anon ni PUBLIC" t18

total=$((passed + failed + skipped))
echo "gouvernance Lexicon : ${total} tests — ${passed} réussi(s), ${failed} échec(s), ${skipped} ignoré(s) (skip)"
if [ "$total" -ne 18 ]; then
  echo "ASSERTION_FAILED: le squelette doit contenir exactement 18 tests (trouvé ${total})"
  exit 1
fi
[ "$failed" -eq 0 ]
