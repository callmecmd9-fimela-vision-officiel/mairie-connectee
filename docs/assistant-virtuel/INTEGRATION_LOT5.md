# Assistant virtuel - Lot 5 : consentement, STOP, alertes de suivi

Prérequis : lots 1 à 4 appliqués. Décompresser à la racine du dépôt (remplace `js/assistant.js` et les deux Edge Functions existantes).

## Ce que fait ce lot
- Le citoyen accepte explicitement les alertes (boutons Oui / Non), après un suivi de demande ou via une entrée de menu « Alertes de suivi ».
- `STOP` (ou « stop svp », « arrêt », « désabonner »…) retire le consentement, **efface le numéro**, supprime les abonnements et annule les envois en file. Traité avant toute limite ou quota.
- Le numéro n'est conservé que **chiffré** (AES-256-GCM, lié à sa ligne), uniquement après consentement.
- Quand une demande change, le SaaS met une alerte en file ; le worker l'envoie avec un **modèle approuvé par Meta** (catégorie UTILITY), avec reprises (4 essais), quota par commune et revérification du consentement au moment de l'envoi.

## Ordre de mise en service
1. Ajouter `20261205092419_assistant_consentement_notifications.sql` dans `pendingFiles` et `PRODUCTION_VERSION_MAP.md`, puis `supabase db push`.
2. Secrets :
   - `ASSISTANT_ENC_KEY` = `openssl rand -base64 32` (**à sauvegarder dans un coffre : perdue, tous les numéros chiffrés deviennent illisibles**)
   - `ASSISTANT_CRON_SECRET` = chaîne aléatoire longue
   - (déjà posés) `WA_GRAPH_VERSION`, `ALLOWED_ORIGIN`, `WA_APP_SECRET`, `WA_VERIFY_TOKEN`, `ASSISTANT_HASH_KEY`
3. Ajouter `supabase/config.toml.lot5` à `supabase/config.toml`.
4. Déployer :
   `supabase functions deploy whatsapp-assistant --no-verify-jwt`
   `supabase functions deploy assistant-admin`
   `supabase functions deploy assistant-notify --no-verify-jwt`
5. Planifier le worker (une fois, dans l'éditeur SQL ; extensions `pg_cron` et `pg_net` actives) :
```sql
select vault.create_secret('https://<PROJECT_REF>.supabase.co/functions/v1/assistant-notify', 'assistant_notify_url');
select vault.create_secret('<VALEUR DE ASSISTANT_CRON_SECRET>', 'assistant_cron_secret');
select cron.schedule('assistant-notify', '* * * * *', $$
  select net.http_post(
    url := (select decrypted_secret from vault.decrypted_secrets where name = 'assistant_notify_url'),
    headers := jsonb_build_object('Content-Type', 'application/json',
      'x-cron-secret', (select decrypted_secret from vault.decrypted_secrets where name = 'assistant_cron_secret')),
    body := '{}'::jsonb, timeout_milliseconds := 30000);
$$);
```
6. Par commune, dans l'onglet Assistant : renseigner l'identifiant du compte WhatsApp Business (WABA) -> « Créer les modèles » -> attendre la validation Meta -> « Actualiser les statuts » -> activer « Alertes de suivi ».
7. Brancher le SaaS : adapter puis exécuter `supabase/examples/trigger_demandes_notification.sql` (ou appeler `assistant_enqueue_notification(commune, reference, usage, variables)` depuis votre code serveur).
8. Facultatif : ajouter au menu une entrée d'action « Alertes de suivi (consentement) ».

## Tests
- `bash supabase/tests/edge/run.sh` : 39 scénarios sur le webhook (STOP, consentement, abonnement, replay, demande d'autrui) et le worker (consentement retiré, modèle refusé, quota, token révoqué, erreurs Meta), sans Supabase ni Meta.
- `psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f supabase/tests/assistant_notifications.sql` : droits et cycle complet en base (base de DÉVELOPPEMENT, transaction annulée).

## À faire valider avant la mise en production
- **Textes de consentement et de STOP** (`MSG_CONSENT`, `MSG_STOP` dans le webhook) : finalité, durée de conservation, droits. À faire relire par le DPO / juriste de la commune ; formalités auprès de l'autorité de protection des données de votre pays (CDP au Sénégal, à confirmer).
- **Textes des modèles** (`MODELES` dans `assistant-admin`) : à adapter à la mairie ; Meta peut les reclasser en « marketing » (l'interface alerte), avec d'autres règles de consentement et de tarification.
- **Coûts** : les modèles envoyés hors fenêtre de 24 h sont facturés par Meta ; vérifier la grille en vigueur pour votre pays et ajuster `quota_notifications` (500/jour par défaut).
- **Codes d'erreur Meta** réessayables (`RETRYABLE` dans le worker) : à confronter à la documentation Meta actuelle.

## Limites connues
- « envoyé » = accepté par Meta ; les accusés de livraison et de lecture ne sont pas suivis (le webhook ignore les `statuses`).
- Pas de rotation de clé de chiffrement (le préfixe `v1:` la prépare).
- Le contrôle de propriété d'une référence réutilise `suivi_public` (paramètres à adapter, comme au lot 2).
- Non exécuté ici : les tests SQL (pas de Postgres dans cet environnement ; syntaxe validée) et tout appel réel à Meta.
