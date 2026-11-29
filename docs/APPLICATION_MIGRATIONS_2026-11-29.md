# Application des migrations en production — 29/11/2026

Projet `aiqegpijisspankpkwfj`. Autorisation explicite du propriétaire. Méthode : tests d'intégration sur PostgreSQL local jetable (5/5 OK), contrôle des prérequis en prod (lecture seule), une transaction atomique par migration, version du dépôt inscrite dans `supabase_migrations.schema_migrations`.

| Version | Migration | Statut | Contrôle |
|---|---|---|---|
| 20261128130000 | p3_onboarding_communes_base | Appliquée | 4 communes : fiche + 2 paramètres ; Joal : repère carte approximatif |
| 20261128130100 | p3_onboarding_communes_catalogue | Appliquée | 16 démarches **inactives** par commune ; Fimela inchangée (29 / 16 actives) |
| 20261128131000 | p4_regie_recettes | Appliquée | 14 fonctions : empreintes identiques au test local ; RLS sur 4 tables ; garde inactive tant que `regie_obligatoire` n'est pas activée |
| 20261128132000 | p5_durcissement_grants | Appliquée | Privilèges par défaut + limiteur de débit ; 22 RPC `anon` inchangées |
| 20261128132100 | p5_limitation_debit_signalement | **NON appliquée** | Voir ci-dessous |
| 20261128140000 | p7_declencheurs_sms_push | Appliquée | Cron `sms-dispatch` + trigger push, **inertes** (aucun secret Vault) |
| 20261128141000 | p8_etat_civil_suivi | Appliquée | 4 tables en RLS, aucun centre créé, alertes désactivées (délais NULL) |

Bilan : 131 tables, 0 sans RLS. Données existantes inchangées.

## P5b en attente (décision requise)
`creer_signalement` appellerait `private.cle_appelant()` (en-têtes `cf-connecting-ip` / `x-real-ip`). Si l'en-tête est absent, la clé devient `inconnu` : **10 signalements par heure pour tous les citoyens ensemble**. À vérifier en conditions réelles avant application.

## Actions restantes (hors base)
- Déployer les Edge Functions `sms-dispatch` et `push-send`, puis créer les secrets Vault `sms_dispatch_secret` et `push_webhook_secret`.
- Planifier `private.purger_limites_debit()` (non planifiée).
- Désigner régisseurs, centres d'état civil et délais : par les communes.
- Corrections de tests : P3 (requête ambiguë), P4 (comparaison `0` / `0.00`).
