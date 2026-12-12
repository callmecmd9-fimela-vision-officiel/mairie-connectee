# Assistant virtuel - Lot 3 (corrections)

Prérequis : lots 1 et 2 déjà appliqués. Décompresser à la racine du dépôt.

## Ordre
1. Ajouter `20261205092350_assistant_virtuel_corrections.sql` dans `pendingFiles` (`tests/migration-history-integrity.test.js`) et une ligne dans `supabase/PRODUCTION_VERSION_MAP.md`.
2. Vérifier dans la migration les valeurs de `assistant_admin_roles` (ADAPTER : rôles réels de `profiles.role`).
3. `supabase db push`
4. Ajouter les blocs de `supabase/config.toml.assistant` dans `supabase/config.toml`.
5. Secrets :
   - supprimer `ASSISTANT_ADMIN_ROLES` (les rôles sont maintenant dans la table `assistant_admin_roles`)
   - `ALLOWED_ORIGIN` devient OBLIGATOIRE (assistant-admin répond 500 sans lui)
   - `WA_GRAPH_VERSION` : version courante de l'API Graph (défaut du code : v24.0, à vérifier chez Meta)
   - facultatifs : `ASSISTANT_REF_REGEX` (défaut `^FIM-\d{4}-\d{6,9}$`), `ASSISTANT_CURRENCY` (défaut `FCFA`)
6. Déployer :
   supabase functions deploy whatsapp-assistant --no-verify-jwt
   supabase functions deploy assistant-admin
7. Lancer les tests sur une base de développement (jamais en production) :
   psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f supabase/tests/assistant_rls.sql

## Ce qui change
- Rôles : source unique `assistant_admin_roles` ; `assistant_can_manage()` fonctionne aussi si `profiles.role` est un enum.
- `assistant_user_context(uuid)` : l'Edge Function d'administration n'a plus de liste de rôles en dur.
- Webhook : version Graph configurable, référence et devise configurables, bouton « ↩ Retour » (id `0`) dans les sous-menus, sous-menu vide géré, message en échec marqué `echec`.
- Admin : CORS strict, `status` renvoie `echecs_24h` (à afficher dans l'onglet Assistant).
- Index sur les messages non traités.

## À vérifier à l'exécution
- Les tests RLS et les fonctions n'ont pas pu être exécutés ici (pas de base Postgres) : syntaxe SQL et TypeScript validées seulement.
- Section « fixtures » du test : colonnes obligatoires de `communes`, `profiles`, `auth.users`.
- Afficher `echecs_24h` dans `js/assistant.js` (non modifié dans ce lot).
