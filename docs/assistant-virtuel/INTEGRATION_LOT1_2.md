# Intégration de l'assistant virtuel dans le dépôt

Lot 2 : si le lot 1 est déjà déployé, remplacer `whatsapp-assistant/index.ts` et `js/assistant.js` par les versions de ce zip, puis appliquer la nouvelle migration (elle est idempotente). Ordre : migration 1, migration 2, déploiement des fonctions.

Les fichiers du zip respectent l'arborescence du dépôt : décompresser à la racine, sans écraser de fichier existant (aucun fichier existant n'est remplacé).

## Fichiers livrés

- `supabase/migrations/20261205092333_assistant_virtuel_commune.sql` : tables, RLS, Vault, purge (lot 1)
- `supabase/migrations/20261205092344_assistant_virtuel_durcissement.sql` : droits de colonnes, rôles, quota, journal d'erreurs, pg_cron (lot 2)
- `supabase/functions/whatsapp-assistant/index.ts` : webhook Meta (JWT désactivé, signature HMAC)
- `supabase/functions/assistant-admin/index.ts` : administration (JWT requis)
- `js/assistant.js` : onglet « Assistant » de l'interface mairie
- `ASSISTANT_VIRTUEL_PLAN.md` : plan, Meta, sécurité, coûts

## 1. Migration (règles du dépôt)

1. Vérifier les hypothèses en tête du fichier SQL (`communes`, `profiles.commune_id`) et adapter `assistant_current_commune_id()` à ton helper RLS existant.
2. Ajouter les deux noms dans `pendingFiles` de `tests/migration-history-integrity.test.js` :
   `20261205092333_assistant_virtuel_commune.sql` et `20261205092344_assistant_virtuel_durcissement.sql`
3. Ajouter une ligne par migration dans `supabase/PRODUCTION_VERSION_MAP.md` (assistant virtuel : socle ; assistant virtuel : durcissement).
4. Adapter la liste des rôles dans `assistant_can_manage()` (migration 2) ; elle doit rester alignée sur `ASSISTANT_ADMIN_ROLES`.
5. Appliquer : `supabase db push`. Vérifier ensuite que la tâche `assistant-purge` existe (`select * from cron.job`) ; sinon activer pg_cron et rejouer le dernier bloc de la migration 2.

## 2. Configuration des fonctions

Dans `supabase/config.toml` (ajouter les deux blocs) :

    [functions.whatsapp-assistant]
    verify_jwt = false

    [functions.assistant-admin]
    verify_jwt = true

Secrets (valeurs à générer, ne jamais les committer) :

    supabase secrets set WA_APP_SECRET=<secret de l'application Meta>
    supabase secrets set WA_VERIFY_TOKEN=<chaine aleatoire choisie>
    supabase secrets set ASSISTANT_HASH_KEY="$(openssl rand -base64 48)"
    supabase secrets set ASSISTANT_ADMIN_ROLES=admin,maire
    supabase secrets set ALLOWED_ORIGIN=https://<ton-domaine>

Déploiement :

    supabase functions deploy whatsapp-assistant --no-verify-jwt
    supabase functions deploy assistant-admin

## 3. Interface mairie

1. Dans `mairie.html`, charger le script : `<script src="js/assistant.js"></script>`
2. Dans `js/core.js`, ajouter l'entrée de menu « Assistant » (SP/SUB/RP) avec un droit `can()` réservé aux rôles autorisés (mêmes rôles que `ASSISTANT_ADMIN_ROLES`).
3. Au clic sur l'onglet, appeler : `window.AssistantAdmin.mount(conteneur, supabaseClient)` avec le conteneur de l'onglet et ton client Supabase existant.
4. Style minimal (classes `asst-field`, `asst-msg`, `asst-ok`, `asst-err`, `asst-menu`) à ajouter dans ta feuille de styles.

## 4. Meta

URL de rappel : `https://<ref>.supabase.co/functions/v1/whatsapp-assistant`, jeton de vérification = `WA_VERIFY_TOKEN`, champ `messages` abonné. Détails dans `ASSISTANT_VIRTUEL_PLAN.md`.

## 5. Avant livraison

- `node js/smoke.js` et `npm test`
- Prettier (printWidth 140, arrowParens avoid, trailingComma none, guillemets doubles)
- Test RLS : un utilisateur de la commune A ne lit rien de la commune B
- Test des droits : un utilisateur non autorisé ne peut ni modifier `actif`, `wa_phone_number_id`, `token_secret_id` ni écrire dans le menu ; un utilisateur autorisé ne peut modifier que les messages
- Test quota : dépasser `quota_quotidien` stoppe les réponses et crée l'alerte `quota_quotidien_depasse`
- Test token : un token invalide désactive l'assistant et crée l'alerte `token_invalide_assistant_desactive`
- Non couvert ici : tests unitaires du menu (à ajouter après extraction de la logique pure du switch case)
