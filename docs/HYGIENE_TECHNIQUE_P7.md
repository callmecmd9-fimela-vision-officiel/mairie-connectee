# Hygiène technique — P7 (29/11/2026)

Prod interrogée en lecture seule (`aiqegpijisspankpkwfj`) ; **rien supprimé, rien déployé, aucun SQL appliqué.**
Tests : `npm test` (82/82), `tests/hygiene-p7.test.js`, `tests/postgres/p7-declencheurs-integration.sh` (PostgreSQL jetable, 16 contrôles), `deno check` des 7 fonctions modifiées.

## Synthèse

| # | Sujet | État constaté | Livré |
|---|---|---|---|
| a | bright-worker, sa-admin / saas-admin | bright-worker = stub 410 inutilisé. **sa-admin et saas-admin ne sont pas des doublons.** | proposition + plan de suppression (§ a) |
| b | imports esm.sh | 7 fonctions importaient `esm.sh` au chargement | `npm:@supabase/supabase-js@2.45.4` + `deno.json`, vérifié |
| c | `http://localhost:3000` dans la CSP | utilisé uniquement par WAHA (WhatsApp de test) | retiré ; WAHA suspendu (§ c) |
| d | VAPID | `mc-vapid` vide ; push-send non déployée ; aucun webhook | checklist (§ d) |
| e | sms-dispatch / push-send | **non déployées**, aucun cron / trigger, SMS inactif partout | SQL proposé testé + procédure (§ e) |
| f | Token Mapbox | `pk.…` dans `index.html` et `mairie.html` | checklist (§ f) |

**Constat annexe** : `paiement-webhook` n'est **pas déployée** non plus (8 fonctions actives en prod : ia-texte, sa-admin, saas-admin, manifest-commune, ussd, purge-pieces, bright-worker, admin-comptes). Sans elle, aucune confirmation automatique de paiement mobile.

## a) Suppressions proposées (aucune exécutée)

| Fonction | Prod | Code | Appelants (front) | Journaux 24 h | Verdict |
|---|---|---|---|---|---|
| `bright-worker` | v13, JWT | 7 lignes : répond 410 « Utilisez saas-admin » | aucun dans `js/` | 0 appel (fenêtre de 24 h : peu probant) | **Supprimer** |
| `admin-comptes` (non demandée) | v19, JWT | 7 lignes, même 410 | aucun | 0 appel | **Supprimer** (même cas) |
| `sa-admin` | v27, JWT | 86 lignes : inviter, modifier, activer, supprimer, reinit_mdp, affecter_admin_mairie | `superadmin.js` (6 actions), `saas.js` (activer) | — | **Garder** |
| `saas-admin` | v13, JWT | 57 lignes : creer_mairie, reinit_mdp_admin | `saas.js` | — | **Garder** |

`sa-admin` et `saas-admin` ont des actions **différentes** et des gardes différentes : `sa-admin` = super_admin **ou** admin plateforme ; `saas-admin` = admin plateforme (MFA AAL2) seulement. Supprimer l'un casserait l'interface. Seul le code d'amorce (CORS, authentification) est répété : factorisation possible plus tard, sans urgence.

**Plan de suppression (après ton accord)**
1. Vérifier 7 jours sans appel dans Supabase → Logs (l'outil d'audit est limité à 24 h).
2. `supabase functions delete bright-worker --project-ref aiqegpijisspankpkwfj` puis idem `admin-comptes`.
3. Dépôt : supprimer `supabase/functions/bright-worker/` et `admin-comptes/` ; retirer leurs blocs de `supabase/config.toml` ; retirer leurs lignes de `tests/edge-function-config.test.js` (l. 12-13) et `tests/production-ready.test.js` (l. 12-14).
4. Documentation à nettoyer : `DEPLOIEMENT_COMMANDES.md` (l. 19), `TASKS.md` (l. 142), `DECISIONS.md` (D-A6), `HEBERGEMENT.md`, `supabase/PRODUCTION_VERSION_MAP.md`.
5. Retour arrière : les sources restent dans l'historique ; redéploiement par `supabase functions deploy`.

## b) Imports figés

| Avant | Après |
|---|---|
| `https://esm.sh/@supabase/supabase-js@2.45.4` (7 fonctions : ia-texte, paiement-webhook, purge-pieces, push-send, sa-admin, saas-admin, sms-dispatch) | `npm:@supabase/supabase-js@2.45.4` |

- Plus de dépendance d'exécution à un CDN tiers ; même version que `js/supabase.js`.
- 6 fonctions reçoivent `deno.json` `{"nodeModulesDir":"none"}` (comme `push-send`) : sans lui, `deno check` local échoue à cause du `package.json` racine.
- Vérifié : résolution sous Deno 2.9.6, `deno check` OK sur les 7.
- **Limite** : version exacte mais sans empreinte d'intégrité (pas de `deno.lock`).
- **Effet seulement au prochain déploiement** de chaque fonction (la prod garde l'ancien code). Après déploiement : appeler `ping` (sa-admin, saas-admin) ou un appel de test.
- `docs/DEPENDANCES_EMBARQUEES.md` mis à jour ; `HEBERGEMENT.md` (ligne 13 « esm.sh ») à corriger.

## c) CSP et WAHA

`http://localhost:3000` n'était utilisé que par `js/notifications.js` (WhatsApp via WAHA, « pour les tests »). Retiré de `connect-src`.
Conséquence : l'envoi WAHA est bloqué. Pour éviter une confirmation qui échoue après chaque changement de statut : `proposerAuChangementDeStatut` passe à `false`, et l'erreur affichée explique le blocage CSP. Les envois manuels de l'onglet Notifications échouent avec ce message.
**Réactiver pour un test local** : remettre l'adresse dans un `_headers` local et `proposerAuChangementDeStatut: true`. **Solution durable** : fournisseur côté serveur (Edge Function, déjà prévu dans le code).

## d) Checklist VAPID (push navigateur)

État : `mc-vapid` vide dans `index.html` ; `push-send` non déployée ; aucun webhook sur `citoyen_notifications` ; 0 abonnement. Secrets Supabase non vérifiables ici.

- [ ] 1. Générer la paire : `npx web-push generate-vapid-keys` (la clé privée ne va **jamais** dans le dépôt).
- [ ] 2. Secrets Supabase : `VAPID_PUBLIC_KEY`, `VAPID_PRIVATE_KEY`, `VAPID_SUBJECT` (`mailto:…`), `PUSH_WEBHOOK_SECRET` (aléatoire, 32 car. min.).
- [ ] 3. Déployer : `supabase functions deploy push-send --no-verify-jwt --project-ref aiqegpijisspankpkwfj`.
- [ ] 4. Vault : `select vault.create_secret('<même valeur que PUSH_WEBHOOK_SECRET>','push_webhook_secret');`
- [ ] 5. Appliquer `supabase/proposed/20261128140000_p7_declencheurs_sms_push.sql` (après accord).
- [ ] 6. `index.html` : renseigner `mc-vapid` avec la clé **publique** ; adapter `tests/pwa-icons-push.test.js` (attend aujourd'hui une valeur vide) ; `node scripts/versionner-assets.js --write`.
- [ ] 7. Tester sur Diofior (jamais Fimela) : abonnement sur un appareil (HTTPS ; iOS ≥ 16.4 en PWA installée), insertion d'une notification, vérifier `push_subscriptions` puis la réception.
- [ ] 8. Changer la paire VAPID invalide tous les abonnements existants : à ne faire qu'en connaissance de cause.

## e) Déclenchement de sms-dispatch et push-send

| Élément | État prod |
|---|---|
| Fonctions `sms-dispatch`, `push-send` | non déployées |
| Crons | 3 seulement (purge-anonymes, purge-conservation, purge-pieces) |
| Trigger / webhook sur `citoyen_notifications` | aucun |
| `sms_parametres` actifs | 0 / 0 |
| `sms_outbox`, `push_subscriptions`, `citoyen_notifications` | 0 ligne |
| RPC `sms_prendre/resultat/enfiler`, `push_abonnements/resultat` | présentes, `service_role` seul |
| Extensions pg_cron 1.6.4, pg_net 0.20.4, Vault | présentes |

Aucune perte aujourd'hui (tables vides) : le défaut est que ces canaux ne partiraient jamais.

`supabase/proposed/20261128140000_p7_declencheurs_sms_push.sql` (même schéma que le cron `purge-pieces`) :
- cron `sms-dispatch` chaque minute, **seulement** s'il y a un SMS `en_attente` échu **et** que le secret Vault existe ;
- trigger `trg_push_notifier` (AFTER INSERT) : n'appelle `push-send` que si le secret existe, ne bloque jamais l'insertion.

Ordre d'activation SMS : 1) secrets `SMS_DISPATCH_SECRET`, `SMS_PROVIDER=dryrun` ; 2) déployer `sms-dispatch --no-verify-jwt` ; 3) `vault.create_secret(…,'sms_dispatch_secret')` ; 4) appliquer le SQL ; 5) activer `sms_parametres` pour Diofior et tester en `dryrun` ; 6) passer au fournisseur réel (`SMS_PROVIDER`, `SMS_HTTP_URL`, `SMS_HTTP_AUTH`, `SMS_SENDER_ID`).
Limite du test : pg_cron, pg_net et Vault sont simulés ; le réseau réel reste à valider sur Diofior.

## f) Checklist token Mapbox

Un jeton public `pk.…` figure dans `index.html` et `mairie.html` (public par conception : seule sa restriction le protège). Restrictions du compte Mapbox **non vérifiables ici**.

- [ ] Restriction d'URL : domaine(s) de production uniquement (+ `www` si utilisé) ; retirer `localhost` et les `*.workers.dev` inutiles.
- [ ] Portées minimales : lecture publique des styles, polices, tuiles. Aucune portée secrète ; aucun jeton `sk.…` dans le dépôt.
- [ ] Deux jetons distincts (citoyen / mairie) : mesure et révocation séparées.
- [ ] Jeton de développement séparé (localhost).
- [ ] Alerte d'usage et plafond mensuel dans le compte.
- [ ] Rotation du jeton si fuite suspectée (modifier la balise `mc-mapbox`, puis `node scripts/versionner-assets.js --write`).
- [ ] La restriction d'URL repose sur le Referer : complément, pas une protection forte.
- La CSP limite déjà les appels à `api.mapbox.com`, `*.tiles.mapbox.com`, `events.mapbox.com`.
