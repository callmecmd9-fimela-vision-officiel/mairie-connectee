# Assistant virtuel : ordre de mise en service (lots 1 à 10 regroupés)

**Lot 12 (sécurité) : lire `REVUE_LOT12_SECURITE.md` et `ROTATION_CLE_HASH.md`.** Deux migrations en plus, après 213108 : `20261205214557_assistant_hash_versionne.sql` (empreinte versionnée) et `20261205214804_suivi_public_limite_telephone.sql` (portail citoyen). Nouveau fichier partagé : `supabase/functions/_shared/assistant-hash.ts`.

**Lot 10 (revue d'expert) : lire `REVUE_LOT10.md` en premier.** Migration en plus : `20261205092519_assistant_lot10_revue.sql` (après 190000). Nouveau fichier partagé : `supabase/functions/_shared/assistant-whatsapp.ts`.

Ce zip est cumulatif (lots 1 à 10) : pour chaque fichier, la version du dernier lot est retenue (js/assistant.js, whatsapp-assistant et assistant-admin = lot 7 ; assistant-notify, assistant-admin et assistant-crypto corrigés au lot 8). Aucun fichier existant du dépôt n'est écrasé.

1. Migrations, dans cet ordre (déclarer chacune dans `pendingFiles` et `PRODUCTION_VERSION_MAP.md`) :
   120000 socle, 130000 durcissement, 140000 corrections, 150000 code menu réservé, 160000 consentement et notifications, 170000 agent, 180000 statistiques, 190000 droits minimaux.
2. Suivre les guides par lot, dans l'ordre : INTEGRATION_LOT1_2.md, INTEGRATION_LOT3.md, INTEGRATION_LOT4.md, INTEGRATION_LOT5.md, INTEGRATION_LOT6.md, INTEGRATION_LOT7.md, INTEGRATION_LOT8.md (corrections), INTEGRATION_LOT9.md (audit des droits).
   Les secrets et déploiements de chaque lot s'additionnent ; pour les rôles, la table `assistant_admin_roles` (lot 3) remplace `ASSISTANT_ADMIN_ROLES`.
3. `supabase/config.toml.assistant` : les 3 blocs à ajouter dans `supabase/config.toml`.
4. Déployer : whatsapp-assistant (--no-verify-jwt), assistant-admin, assistant-notify (--no-verify-jwt).
5. Tests : `bash supabase/tests/edge/run.sh` ; SQL sur base de développement : `supabase/tests/assistant_rls.sql` puis `assistant_notifications.sql`, `assistant_agent.sql`.
6. Lot 6 (agent) : adapter `assistant_agent_roles` dans la migration 170000 avant `db push`.
7. Interface : `npm i -D jsdom` puis `node supabase/tests/ui/render.cjs`.
