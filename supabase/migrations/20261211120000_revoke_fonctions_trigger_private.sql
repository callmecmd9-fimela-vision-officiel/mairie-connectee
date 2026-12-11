-- Hygiène des droits : retirer EXECUTE à public / anon / authenticated sur toutes les fonctions de TRIGGER du schéma `private`.
-- Constat (production, 2026-12-11) : 10 fonctions de trigger du schéma private (notif_presence, budgets_workflow, gate_fonctionnalite,
-- garde_profil_roles, garde_org_affectation, garde_org_role_droits, garde_org_delegation, profil_statut_admin, journaliser_profil_role,
-- session_presences_sync) étaient exécutables par anon et authenticated. Risque faible (anon n'a pas USAGE sur private et une fonction
-- de trigger ne s'appelle pas en RPC), mais le moindre privilège s'applique.
-- Sans effet sur le fonctionnement : le droit EXECUTE d'une fonction de trigger est contrôlé à la CRÉATION du trigger, pas à son déclenchement.
-- Idempotente et rejouable : boucle dynamique (couvre aussi les fonctions de trigger ajoutées plus tard dans private) ; revoke sans effet si déjà retiré.
-- Ne touche à AUCUNE fonction non-trigger de private (helpers utilisés par les politiques RLS).
do $$
declare r record;
begin
  for r in
    select p.oid::regprocedure as f
      from pg_proc p
      join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'private'
       and p.prorettype = 'trigger'::regtype
       and p.prokind = 'f'
  loop
    execute format('revoke all on function %s from public, anon, authenticated', r.f);
  end loop;
end $$;

-- Contrôle après application (attendu : 0 ligne) :
--   select p.oid::regprocedure from pg_proc p join pg_namespace n on n.oid=p.pronamespace
--    where n.nspname='private' and p.prorettype='trigger'::regtype
--      and (has_function_privilege('anon',p.oid,'execute') or has_function_privilege('authenticated',p.oid,'execute'));
-- Retour arrière (non recommandé) : grant execute on function private.<nom>() to authenticated;
