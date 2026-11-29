-- P5 — Requêtes de contrôle en LECTURE SEULE (SELECT uniquement). Rejouables sur la prod.
-- 1. Répartition des fonctions SECURITY DEFINER du schéma public par exposition (attendu au 2026-11-29 : 205 = 22 anon + 140 authenticated seul + 43 service seul).
select count(*) total,
  count(*) filter (where has_function_privilege('anon', p.oid, 'EXECUTE')) anon,
  count(*) filter (where has_function_privilege('authenticated', p.oid, 'EXECUTE') and not has_function_privilege('anon', p.oid, 'EXECUTE')) authenticated_seul,
  count(*) filter (where not has_function_privilege('authenticated', p.oid, 'EXECUTE') and not has_function_privilege('anon', p.oid, 'EXECUTE')) service_seul
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public' and p.prosecdef and p.prokind = 'f';

-- 2. Liste des RPC exécutables par anon (attendu : 22, aucune nouvelle sans revue).
select p.proname, pg_get_function_identity_arguments(p.oid) args, p.provolatile
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public' and p.prosecdef and has_function_privilege('anon', p.oid, 'EXECUTE')
order by 1;

-- 3. Surcharges d'encaisser_demande encore exécutables par authenticated (cible après migration JS : 1 seule, à 4 arguments).
select pg_get_function_identity_arguments(p.oid) args, has_function_privilege('authenticated', p.oid, 'EXECUTE') authenticated_x
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public' and p.proname = 'encaisser_demande';

-- 4. Privilèges par défaut des nouvelles fonctions du schéma public (cible après P5-A : anon absent pour postgres).
select coalesce(n.nspname, '*') schema, d.defaclrole::regrole role, d.defaclacl
from pg_default_acl d left join pg_namespace n on n.oid = d.defaclnamespace
where d.defaclobjtype = 'f' and n.nspname = 'public';

-- 5. Limiteur installé ? (après P5-B)
select to_regclass('private.limites_debit') table_limiteur, to_regprocedure('private.limiter(text,integer,interval)') fonction_limiteur;
