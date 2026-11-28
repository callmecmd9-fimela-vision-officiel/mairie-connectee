# Archive : fichiers retirés du dépôt GitHub le 2026-11-28

Ces sept fichiers n'existaient que dans le dépôt GitHub (absents du zip complet). Ils ont été conservés ici, hors déploiement
(`archive_legacy/` est exclu par `.assetsignore`), puis retirés de la racine du dépôt car obsolètes ou redondants.
Aucun n'est lu par l'application, les tests ou la CI (vérifié par recherche de références).

| Fichier | Raison du retrait |
|---|---|
| `A_POUSSER_alignement_sql.zip` | Paquet de transfert du 2026-11-26 : migrations 20261202001600 à 002000 et `APPLY_ALL_MIGRATIONS.sql` identiques à ceux du projet ; `PRODUCTION_VERSION_MAP.md` et `VERIFY_ALL.sql` dépassés par les versions courantes. |
| `LISEZ-MOI.txt` | Notice de transfert périmée (migrations 20261202000600 à 000800, déjà en production et versionnées). |
| `pousser.sh` | Script ponctuel de commit/push d'un lot ancien (paiement simulé, circuits administratifs). |
| `SAUVEGARDE_racine.md` | Copie à la racine, identique octet pour octet à la version courante `docs/SAUVEGARDE.md` (chemin cité par `db-backup.yml`, `SETUP.md`, `PLAN_REPRISE.md`). |
| `supabase_CHANGELOG.md` | Journal du 2026-11-25 dont toutes les lignes figurent dans le `CHANGELOG.md` racine. |
| `supabase_TASKS.md` | Tâches du 2026-11-25 reprises dans `TASKS.md` et `docs/TASKS_HISTORIQUE_avant_MAJ17.md`. |
| `20261128_lot6_notifications_whatsapp.sql` | Doublon de `supabase/proposed/20261128_lot6_notifications.sql` avec un statut `envoye` incompatible avec le code (`js/notifications.js` utilise `succes`). |

Les fichiers restent récupérables dans l'historique Git du dépôt (dernier commit les contenant : `b342e3d`).
