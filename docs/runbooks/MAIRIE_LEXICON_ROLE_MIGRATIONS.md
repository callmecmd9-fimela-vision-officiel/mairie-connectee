# MAIRIE LEXICON — runbook d'application contrôlée des migrations de rôles

**Périmètre :** PR #52, branche `feat/mairie-lexicon-admin`  
**Projet Supabase :** `fimela-vision-officiel` (`aiqegpijisspankpkwfj`)  
**Migrations, dans l'ordre :**
1. `20261215144652_mairie_lexicon_role_management.sql`
2. `20261215144707_mairie_lexicon_security_hardening.sql`

**AVERTISSEMENT — ne pas réexécuter ces migrations en production.** Les deux versions sont déjà appliquées ; ce runbook sert de trace et de référence d'incident.

**Statut de production :** les deux migrations sont enregistrées dans `supabase_migrations.schema_migrations`. La table de compteur et les triggers de protection sont présents. Postflight : 13/13 tables Lexicon avec RLS, compteurs sans divergence, deux administrateurs permanents actifs à Fimela. Les deux migrations ont été appliquées en production le 15 décembre 2026. Les versions effectives sont celles du journal Supabase : 20261215144652 et 20261215144707.

## 1. Règles d'exécution

- Exécuter pendant une fenêtre de maintenance, avec les mutations de rôles et de profils suspendues.
- Faire confirmer une sauvegarde restaurable (backup/PITR) avant la fenêtre.
- Utiliser l'application des migrations versionnées Supabase, pas un copier-coller partiel dans SQL Editor. Les deux fichiers complets doivent être appliqués et enregistrés sous leurs versions respectives.
- Ne pas fusionner la PR ni déployer le front-end dans le cadre de cette opération.
- Ne jamais lancer les deux migrations en parallèle.
- Ne pas supprimer manuellement la table de compteur, les triggers ou les policies pour « revenir en arrière ».
- En cas d'échec, arrêter la procédure, conserver les journaux et diagnostiquer avant toute reprise.

## 2. Précontrôles — lecture seule

Exécuter avant toute écriture :

```sql
SELECT
  current_database() AS database_name,
  current_user AS execution_role,
  now() AS checked_at,
  EXISTS (
    SELECT 1 FROM supabase_migrations.schema_migrations
    WHERE version = '20261215144652'
  ) AS role_migration_already_recorded,
  EXISTS (
    SELECT 1 FROM supabase_migrations.schema_migrations
    WHERE version = '20261215144707'
  ) AS hardening_migration_already_recorded;
```

Les deux indicateurs de migration doivent être `false`. Si l'un est `true`, ne pas réappliquer : comparer le contenu versionné et l'état réel avant de poursuivre.

```sql
SELECT
  count(*) FILTER (
    WHERE role = 'lex_admin' AND expires_at IS NOT NULL
  ) AS lex_admin_with_expiration,
  count(*) FILTER (
    WHERE role = 'lex_admin'
      AND revoked_at IS NULL
      AND expires_at IS NULL
  ) AS unrevoked_permanent_lex_admin_rows
FROM public.lex_user_roles;
```

`lex_admin_with_expiration` doit être égal à zéro dans toutes les communes. La migration de durcissement s'arrête volontairement si elle trouve une affectation administrateur expirante. Ne pas modifier automatiquement ces lignes : toute régularisation doit être explicitement décidée et auditée.

Vérifier également les fonctions et objets de base :

```sql
SELECT
  to_regprocedure('public.lex_current_user_is_active()') IS NOT NULL AS active_profile_helper_exists,
  to_regprocedure('public.lex_has_role(uuid,text[])') IS NOT NULL AS lex_has_role_exists,
  to_regprocedure('public.lex_can_validate(uuid)') IS NOT NULL AS lex_can_validate_exists,
  to_regclass('public.lex_user_roles') IS NOT NULL AS roles_table_exists,
  to_regclass('public.profiles') IS NOT NULL AS profiles_table_exists,
  to_regclass('public.communes') IS NOT NULL AS communes_table_exists,
  to_regclass('private.lex_commune_admin_counts') IS NULL AS counter_table_not_yet_created;
```

Les fonctions/tables préexistantes doivent être présentes ; le compteur doit encore être absent avant la migration de durcissement.

### Administrateur de secours

La vérification post-migration a confirmé **deux `lex_admin` actifs et permanents à Fimela** ; les deux comptes disposent d'un facteur MFA vérifié. Pour maintenir cette redondance :

1. Identifier un deuxième compte nominatif du personnel municipal, actif et rattaché à Fimela.
2. Lui faire activer et vérifier MFA (TOTP ou facteur supporté) et confirmer qu'une session AAL2 est obtenue.
3. Les deux comptes sont déjà enregistrés comme `lex_admin` en production.
4. Vérifier qu'il existe au moins deux affectations administrateur permanentes et actives, appartenant à deux profils actifs de Fimela.

Ne pas inventer de compte ni promouvoir un compte sans validation de son titulaire et de la mairie. Le second compte a été confirmé avant l'installation du garde-fou atomique.

## 3. Ordre d'application

### Étape A — migration des rôles

Appliquer intégralement :

`supabase/migrations/20261215144652_mairie_lexicon_role_management.sql`

Cette migration remplace les policies de gestion des rôles, impose la hiérarchie admin/manager, contrôle le rattachement du profil à la commune, rend les identifiants d'affectation immuables et interdit les suppressions physiques par les clients.

Après succès, vérifier immédiatement :

```sql
SELECT
  EXISTS (
    SELECT 1 FROM pg_trigger
    WHERE tgname = 'lex_user_roles_guard_mutation'
      AND NOT tgisinternal
  ) AS role_guard_trigger_installed,
  EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname = 'public'
      AND tablename = 'lex_user_roles'
      AND policyname = 'lex_roles_insert'
  ) AS insert_policy_installed,
  EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname = 'public'
      AND tablename = 'lex_user_roles'
      AND policyname = 'lex_roles_update'
  ) AS update_policy_installed;
```

Les trois résultats doivent être vrais. Puis créer/valider le second administrateur de secours décrit ci-dessus. Pendant cette étape intermédiaire, conserver le gel des mutations concurrentes de rôles/profils.

### Étape B — durcissement MFA et concurrence

Après validation du second administrateur, appliquer intégralement :

`supabase/migrations/20261215144707_mairie_lexicon_security_hardening.sql`

Cette migration :
- refuse les `lex_admin` expirables ;
- initialise/reconcilie le compteur privé par commune ;
- remplace les fonctions de contrôle avec `search_path` vide ;
- exige AAL2 pour les opérations autorisées par le rôle `lex_admin` ;
- synchronise le compteur avec les mutations d'affectations et les changements de profils ;
- ajoute une policy restrictive contre les sessions anonymes ;
- retire les privilèges RPC inutiles aux fonctions de triggers.

La migration est transactionnelle (`BEGIN/COMMIT`). Si elle échoue avant `COMMIT`, PostgreSQL annule ses changements transactionnels. Ne pas relancer avant d'avoir identifié la cause.

## 4. Contrôles après application

### Historique et triggers

```sql
SELECT version
FROM supabase_migrations.schema_migrations
WHERE version IN ('20261215144652', '20261215144707')
ORDER BY version;

SELECT
  tgname,
  tgrelid::regclass AS table_name,
  pg_get_triggerdef(oid) AS trigger_definition
FROM pg_trigger
WHERE NOT tgisinternal
  AND tgname IN (
    'lex_user_roles_guard_mutation',
    'lex_profiles_admin_count_guard'
  )
ORDER BY tgname;
```

Les deux versions et les deux triggers doivent apparaître.

### Cohérence du compteur, commune par commune

```sql
SELECT
  c.id AS commune_id,
  coalesce(cnt.active_admin_count, 0) AS stored_count,
  count(p.id)::bigint AS calculated_count,
  coalesce(cnt.active_admin_count, 0) = count(p.id)::bigint AS count_matches
FROM public.communes c
LEFT JOIN private.lex_commune_admin_counts cnt
  ON cnt.commune_id = c.id
LEFT JOIN public.lex_user_roles r
  ON r.commune_id = c.id
 AND r.role = 'lex_admin'
 AND r.revoked_at IS NULL
 AND r.expires_at IS NULL
LEFT JOIN public.profiles p
  ON p.id = r.user_id
 AND p.commune_id = r.commune_id
 AND p.actif IS TRUE
GROUP BY c.id, cnt.active_admin_count
ORDER BY c.id;
```

Chaque ligne doit avoir `count_matches = true`. Toute divergence est un **NO-GO** : ne pas ouvrir le module et ne pas corriger le compteur à la main sans analyse des transactions et des rôles.

### MFA et paramètres des fonctions

```sql
SELECT
  p.oid::regprocedure AS function_name,
  p.prosecdef AS security_definer,
  p.proconfig AS function_settings
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE (n.nspname = 'public' AND p.proname IN (
         'lex_has_role', 'lex_current_user_is_active',
         'lex_can_validate', 'lex_guard_validation',
         'lex_refresh_contribution_status'
       ))
   OR (n.nspname = 'private' AND p.proname IN (
         'lex_guard_user_role_mutation',
         'lex_guard_profile_admin_count',
         'lex_adjust_commune_admin_count'
       ))
ORDER BY function_name::text;
```

Les fonctions privilégiées de cette migration doivent être `SECURITY DEFINER` avec `search_path=""`. Vérifier que `lex_has_role` refuse AAL1 pour `lex_admin`, mais permet à l'utilisateur de lire sa propre affectation pour déclencher le parcours MFA.

### Tests fonctionnels obligatoires

À effectuer sur une base de recette ou un environnement isolé avant activation utilisateur :

- Admin Lexicon AAL2 : accès autorisé.
- Même compte AAL1 : opérations d'administration refusées côté PostgreSQL/RPC, pas seulement masquées dans le navigateur.
- Session anonyme : refusée.
- Admin mairie sans `lex_admin` : aucune administration Lexicon.
- Gestionnaire : ne peut ni attribuer ni révoquer `lex_admin` ou `lex_manager`.
- Profil d'une autre commune : invisible et non administrable.
- Révocation du dernier administrateur : refusée.
- Deux révocations concurrentes quand deux administrateurs existent : au plus une peut retirer le compte qui ferait passer le compteur sous un ; le compteur et les lignes de rôles doivent rester cohérents.
- Désactivation ou transfert communal du profil du dernier administrateur : refusé.
- Désactivation/transfert d'un administrateur lorsqu'un administrateur de secours existe : compteur décrémenté correctement.
- Attribution/révocation puis nouvelle lecture : compteur exact, journal d'audit cohérent.

Les tests CI de la PR sont une preuve de tests sur l'environnement jetable, pas un substitut à ces contrôles post-migration en production.

## 5. Critères GO / NO-GO

**État actuel : migrations installées, contrôles structurels passés.** Le GO de mise en production fonctionnelle reste conditionné à la validation de l'interface et des tests d'intégration en session réelle.

**GO** seulement si :
- les deux versions sont enregistrées ;
- les deux triggers existent ;
- les compteurs concordent pour toutes les communes ;
- aucun `lex_admin` n'est expirant ;
- au moins deux administrateurs de secours AAL2 sont prêts pour Fimela ;
- les tests d'accès direct API/PostgreSQL et les tests de concurrence sont concluants ;
- le front-end compatible est relu et prêt à être déployé séparément.

**NO-GO** en cas de divergence de compteur, migration partielle, MFA non opérationnel, absence de compte de secours, erreur RLS ou test de concurrence non concluant. Garder le gel des mutations et ne pas déployer le front-end.

## 6. Retour arrière et gestion d'incident

- **Échec avant COMMIT d'une migration :** la transaction est annulée. Capturer l'erreur, vérifier l'absence de la version dans l'historique et l'absence des objets partiellement créés avant toute nouvelle tentative.
- **Migration des rôles validée, migration de durcissement échouée :** ne pas appliquer de migration inverse improvisée. Garder les mutations administratives suspendues, conserver la migration des rôles et corriger/rejouer la migration de durcissement après diagnostic. Le premier garde-fou de dernier administrateur n'est pas encore sérialisé contre la concurrence.
- **Deux migrations validées, incident front-end :** revenir à la version front-end précédente si nécessaire, mais conserver les protections de base. Le front-end ne doit pas pouvoir contourner les contrôles PostgreSQL.
- **Besoin réel de revenir sur le schéma :** préparer une migration corrective distincte, revue et testée sur une copie restaurée. Ne pas supprimer la table de compteur, les triggers ou les policies en production comme procédure standard : cela retirerait les garanties de sécurité et pourrait rendre le dernier administrateur révocable.

## 7. Trace d'exécution à compléter

| Contrôle | Résultat / preuve |
|---|---|
| Backup/PITR vérifié | Confirmé avant application |
| Précontrôles SQL | Passés, lecture seule |
| Migration rôle | Appliquée, version 20261215144652 |
| Second administrateur MFA | Deux comptes actifs, facteurs MFA vérifiés |
| Migration hardening | Appliquée, version 20261215144707 |
| Historique + triggers | Présents et vérifiés |
| Compteurs concordants | 0 divergence, 0 commune manquante |
| Tests post-migration | AAL1 refusé, AAL2 accepté, isolation intercommune vérifiée ; parcours UI live restant |
| Autorisation de déploiement front-end | À confirmer séparément |

**Ce document est une procédure. Il ne déclenche aucune migration, fusion, ni déploiement.**
