# Rapports de bug par e-mail

Deux sources, un seul destinataire (par défaut `callmecmd9@proton.me`, secret `BUG_EMAIL_TO` pour en changer).

- **Erreurs automatiques** : les trois applications (citoyen, mairie, saas) envoient en silence toute erreur JavaScript non gérée (`js/rapport-bug.js`). Maximum 5 messages distincts par page chargée.
- **Signalements des agents** : petit bouton « ! » (mairie uniquement ; ni citoyens ni Super Admin), texte libre + contact facultatif.

## Chaîne
navigateur → Edge Function `signaler-bug` (publique, `verify_jwt = false`, origine unique `ALLOWED_ORIGIN`) → table `public.rapports_bug` (RPC réservées à `service_role`) → e-mail via l'API Brevo.

## Protections
- Corps ≤ 8 Ko ; jetons, mots de passe, e-mails et numéros de téléphone remplacés par `[jeton]`, `[masqué]`, `[email]`, `[numéro]`.
- URL réduite au chemin (jamais de `?query` ni `#hash`) ; aucune adresse IP stockée (clé de limitation = empreinte tronquée).
- 20 rapports / 10 min par appelant ; une même erreur automatique ne génère qu'un e-mail par heure (le compteur `nb` augmente) ; plafond global de 30 e-mails / heure.
- Sans `BREVO_API_KEY` ou `BUG_EMAIL_FROM` : le rapport est enregistré mais aucun e-mail n'est envoyé.
- Conservation : `private.purger_rapports_bug()` supprime au-delà de 90 jours (non planifiée ; à planifier après accord).

## Secrets Supabase (Edge Functions → Secrets)
| Nom | Valeur |
|---|---|
| `BREVO_API_KEY` | clé d'API Brevo (SMTP & API → onglet « Clés API »), distincte de la clé SMTP |
| `BUG_EMAIL_FROM` | expéditeur déjà validé dans Brevo |
| `BUG_EMAIL_TO` | facultatif, défaut `callmecmd9@proton.me` |
| `ALLOWED_ORIGIN` | `https://mairie-connectee.callmecmd9-916.workers.dev` |

## Consulter les rapports
`select id, created_at, source, app, page, nb, message from public.rapports_bug order by id desc limit 50;` (SQL Editor Supabase).

## Retour arrière
Voir l'en-tête de `supabase/migrations/20261201120000_rapports_bug.sql`.
