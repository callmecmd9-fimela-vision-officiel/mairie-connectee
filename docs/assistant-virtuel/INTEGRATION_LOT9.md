# Assistant virtuel - Lot 9 : audit des droits et robustesse

Prérequis : lots 1 à 8. Remplace `whatsapp-assistant/index.ts`, `supabase/tests/assistant_rls.sql`, `supabase/tests/edge/*`. Ajoute une migration et un test d'interface.

1. Ajouter `20261205092447_assistant_droits_minimaux.sql` dans `pendingFiles` et `PRODUCTION_VERSION_MAP.md`, puis `supabase db push`.
2. Redéployer : `supabase functions deploy whatsapp-assistant --no-verify-jwt`.

## Audit des privilèges (PostgreSQL réel) : constats corrigés
- `TRUNCATE` restait accordé aux rôles client sur les tables `assistant_*`. TRUNCATE ignore le RLS : il aurait vidé une table pour toutes les communes (exploitable par une connexion SQL directe avec le rôle `authenticated`, pas par l'API REST). Retiré, avec `REFERENCES` et `TRIGGER`.
- Lecture directe de `assistant_conversations` (hash des citoyens, état) et `assistant_messages` : retirée aux clients. L'interface ne les utilise pas ; les statistiques passent par `assistant_stats`.
- Fonctions de déclencheur : exécution retirée aux clients.
- Contrôlé : RLS actif sur toutes les tables, `search_path` fixé sur toutes les fonctions `security definer`, aucun droit pour `anon`, `token_secret_id` et le numéro chiffré illisibles côté client.

## Webhook
- `STOP` répété : l'effacement est toujours exécuté, la confirmation est limitée à 3 par heure (plus de messages en boucle).
- Réactions, stickers et types non gérés : ignorés (un émoji ne relance plus le menu).
- Deux messages simultanés d'un même citoyen : la conversation créée par l'autre traitement est relue au lieu de perdre le message.

## Tests
- `bash supabase/tests/edge/run.sh` : 54 contrôles.
- SQL (base de développement) : `assistant_rls.sql` 42, `assistant_notifications.sql` 42, `assistant_agent.sql` 20.
- Interface : `npm i -D jsdom` puis `node supabase/tests/ui/render.cjs` (10 contrôles : rendu administrateur et agent seul, pas d'injection HTML, fenêtre de 24 h).

## Points d'attention restants
- `ASSISTANT_HASH_KEY` : si elle fuit, les numéros (espace de recherche réduit) peuvent être retrouvés à partir des hash. La garder uniquement dans les secrets Supabase, ne jamais la committer.
- `ASSISTANT_ENC_KEY` : sauvegardée dans un coffre ; perdue, les numéros chiffrés sont illisibles.
- Toujours non vérifié : appels réels à Meta, Vault / pg_cron / pg_net sur Supabase, navigateur réel.
