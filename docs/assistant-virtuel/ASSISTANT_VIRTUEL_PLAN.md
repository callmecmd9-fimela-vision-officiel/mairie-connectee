# Assistant virtuel par mairie : plan d'implémentation

## 1. Ce que montre la vidéo, et ce qu'on en garde

La vidéo décrit : un menu « switch case » (un choix = une action) + l'API WhatsApp (Meta) + n8n en 3 workflows (réception, traitement, envoi).

On garde l'idée (menu guidé, WhatsApp) mais on remplace n8n par une Edge Function Supabase :
- n8n est mono-instance : il faut recoder l'isolation entre communes à la main et héberger un serveur de plus.
- Une Edge Function lit directement la base, applique le RLS/commune_id, garde les secrets dans Vault et reste dans ta stack (JS vanilla + Supabase, sans build).
- Les 3 workflows deviennent 3 fonctions du même fichier : réception (webhook + signature), traitement (switch case sur `assistant_menu_items`), envoi (Graph API).

## 2. Architecture

WhatsApp citoyen -> Meta Cloud API -> Edge Function `whatsapp-assistant` -> Postgres (RLS par commune_id) -> réponse via Graph API.

Identification de la commune : le champ `metadata.phone_number_id` du webhook pointe vers `assistant_configs.wa_phone_number_id` (unique). Une commune = un numéro WhatsApp = un assistant.

## 3. Étapes dans l'ordre

1. Meta : compte développeur, application type Business, produit WhatsApp, compte WhatsApp Business (WABA) à ton nom (Tech Provider).
2. Vérification de l'entreprise (Business Verification) : nécessaire pour sortir des numéros de test (limités à 5 destinataires) et passer l'app en mode Live.
3. Un numéro par commune, jamais enregistré sur l'application WhatsApp classique. Au début : onboarding manuel des 3 à 5 premières communes ; ensuite Embedded Signup pour automatiser.
4. Token : la vidéo génère un token temporaire (24 h). En production, créer un utilisateur système dans Business Manager et générer un token permanent (permissions `whatsapp_business_messaging` et `whatsapp_business_management`).
5. Secrets Supabase (CLI) : `WA_APP_SECRET`, `WA_VERIFY_TOKEN`, `ASSISTANT_HASH_KEY` (chaîne aléatoire longue). Le token de chaque commune va dans Vault via `assistant_set_token`, jamais dans une colonne en clair.
6. Migration : `supabase/migrations/20261205092333_assistant_virtuel_commune.sql`.
   - Déclarer le fichier dans `pendingFiles` de `tests/migration-history-integrity.test.js`.
   - Ajouter une ligne dans `supabase/PRODUCTION_VERSION_MAP.md`.
7. Déployer `supabase functions deploy whatsapp-assistant --no-verify-jwt` (le webhook Meta n'envoie pas de JWT : la sécurité repose sur la signature HMAC `X-Hub-Signature-256`).
8. Dans Meta : URL de rappel = `https://<ref>.supabase.co/functions/v1/whatsapp-assistant`, jeton de vérification = `WA_VERIFY_TOKEN`, abonnement au champ `messages`.
9. Onglet « Assistant » dans l'interface mairie (SP/SUB/RP et `can()` dans js/core.js, script chargé dans mairie.html) : activer/désactiver, message d'accueil, horaires, contact, éditeur de menu. Saisie du token via une petite Edge Function d'administration (contrôle du rôle puis `assistant_set_token`).
10. Tests : unitaires du switch case (extraire la logique pure), signature invalide = 401, doublon de `wa_message_id` ignoré, un utilisateur de la commune A ne lit rien de la commune B (RLS), `node js/smoke.js` + `npm test`.

## 4. Sécurité et conformité

- Signature HMAC vérifiée sur le corps brut avant tout traitement.
- Aucun numéro en clair en base : `contact_hash` = HMAC(commune_id:msisdn). Le MSISDN n'est utilisé qu'en mémoire pour appeler `suivi_public`.
- Aucun contenu de message stocké (seulement type et action) ; aucun numéro dans les logs ni dans les URL.
- Rétention : purge quotidienne (`assistant_purge_expired`, à planifier avec pg_cron).
- Limitation de débit par contact (20 messages/minute par défaut).
- Écritures sur conversations/messages réservées à `service_role` ; la mairie n'a qu'un accès en lecture.
- Ne pas toucher au circuit des demandes citoyennes : l'assistant ne fait que lire (suivi, tarifs, horaires).
- Informer les citoyens (message d'accueil) que l'échange passe par WhatsApp/Meta, et prévoir un mot-clé STOP.

## 5. Coûts et limites WhatsApp

- Réponse libre possible seulement dans les 24 h suivant le dernier message du citoyen ; au-delà, il faut un modèle de message approuvé par Meta.
- Tarification par message selon la catégorie et le pays : vérifier la grille Meta en vigueur avant d'établir le prix du SaaS.
- Listes interactives : 10 lignes max, titre de ligne 24 caractères max (contrainte déjà en base).
- Supabase Edge Functions : prévoir le plan adapté au volume.

## 6. Évolutions

- Menus à plusieurs niveaux (action MENU, `parent_code`).
- Réponses libres par IA (FAQ de la commune dans une table + recherche), avec garde-fous : uniquement les données de la commune, pas de données personnelles.
- Même moteur réutilisable pour l'USSD déjà prévu (`ussd/index.ts`) : un seul référentiel de menu.
- Alternative moins coûteuse si WhatsApp est un frein : bot Telegram (même table de menu, autre adaptateur d'envoi).

## 7. Points à adapter dans mes fichiers

- `public.communes(id uuid)` et `public.profiles(id, commune_id)` : supposés ; remplacer `assistant_current_commune_id()` par ton helper existant.
- Paramètres réels de la RPC `suivi_public` (appel marqué ADAPTER dans l'Edge Function).
- Colonnes de `tarifs_demarches` (libellé, montant) dans le cas TARIFS.
- Restreindre l'écriture de `assistant_configs` aux rôles autorisés (maire/admin) selon ton `can()`.

## 8. Lot 2 : durcissement livré

- Droits de colonnes : le client ne lit plus `token_secret_id` et ne modifie plus connexion, activation ni quota ; seuls les messages sont modifiables, et uniquement par les rôles autorisés (`assistant_can_manage()`).
- Menu : lecture pour la commune, écriture réservée aux rôles autorisés.
- Webhook : accusé 200 immédiat, traitement en arrière-plan (`EdgeRuntime.waitUntil`). Meta ne rejoue donc plus : en cas d'échec de traitement, le citoyen doit renvoyer son message et l'erreur est journalisée.
- Quota quotidien par commune (`quota_quotidien`, 2000 par défaut) après la limite par contact.
- Anti-énumération du suivi : 5 tentatives par heure et par contact, même réponse pour une référence inconnue ou liée à un autre numéro.
- Token révoqué (HTTP 401 de Meta) : assistant désactivé automatiquement et alerte visible dans l'onglet.
- Journal `assistant_erreurs` (codes seulement) et purge planifiée avec pg_cron.

Reste hors lot 2 : consentement et STOP, notifications proactives, passage à un agent, statistiques, tests automatisés, déclaration CDP.

## 9. Lots 3 à 6
Corrections (rôles en table, menu à niveaux), interface, consentement/STOP/alertes de suivi, puis passage à un agent (lot 6). Voir `docs/assistant-virtuel/`.
Reste hors lots : tests unitaires du menu (logique pure à extraire), Wolof/vocal, FAQ par IA, notification des agents en temps réel.
