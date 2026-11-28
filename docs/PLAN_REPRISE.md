# Plan de reprise d'activité (PRA) — Mairie Connectée

Périmètre : base Supabase (projet `aiqegpijisspankpkwfj`), fichiers Storage, front Cloudflare Workers. **Hors périmètre : changement d'hébergeur.**
Complète `docs/SAUVEGARDE.md` (workflow `db-backup.yml`, commandes d'archive). Aucune restauration vers la production sans accord explicite du responsable.

## 1. Objectifs (RPO / RTO)

| Palier                     | Mécanisme                                                                                            | RPO (perte max.)                               | RTO (remise en service max.) |
| -------------------------- | ---------------------------------------------------------------------------------------------------- | ---------------------------------------------- | ---------------------------- |
| **A — actuel (Free)**      | Archive chiffrée hebdomadaire `db-backup.yml` + archive à la demande avant toute opération risquée   | **7 jours** (24 h si lancée avant l'opération) | **4 h**                      |
| **B — cible (Pro + PITR)** | Sauvegardes quotidiennes + Point-in-Time Recovery, en plus de l'archive GitHub (copie hors Supabase) | **≤ 15 min** (marge ; Supabase annonce ~2 min) | **2 h**                      |

Le passage au palier B est une décision de budget du propriétaire (hors code). Tant qu'elle n'est pas prise, seul le palier A s'applique.
Faits Supabase vérifiés dans [la documentation officielle](https://supabase.com/docs/guides/platform/backups) le 2026-11-28 (à revérifier au Dashboard avant de s'y fier) :

- Free : pas de sauvegarde automatique. Pro / Team / Enterprise : sauvegardes quotidiennes (7 / 14 / 30 jours).
- PITR = option payante (Pro et au-delà) : snapshot quotidien + archivage WAL environ toutes les 2 min. L'activer **arrête** les sauvegardes quotidiennes.
- Restaurer **remplace** l'état courant de la base et rend le projet **indisponible** pendant la durée de la restauration (proportionnelle à la taille). Pour garder l'état actuel, restaurer d'abord vers un nouveau projet.
- Les **objets Storage ne sont pas dans les sauvegardes Supabase** (métadonnées seulement) : seule l'archive `fimela-storage-*.tar.gz.gpg` les couvre. Les mots de passe des rôles Postgres personnalisés sont à réinitialiser après restauration d'une sauvegarde quotidienne.

## 2. Que restaurer, avec quoi

| Incident                                                                  | Moyen                                                                      | Portée                                                                       |
| ------------------------------------------------------------------------- | -------------------------------------------------------------------------- | ---------------------------------------------------------------------------- |
| Réglages d'**une** commune altérés (indicateurs, paramètres, permissions) | RPC `sa_creer_sauvegarde` / `sa_restaurer` (console Super Admin)           | 3 tables, une commune. **Ne couvre ni demandes, ni paiements, ni fichiers.** |
| Suppression ou corruption de données dont l'heure est connue (palier B)   | PITR Supabase                                                              | Base entière                                                                 |
| Perte du projet, corruption large, pas de PITR (palier A)                 | Archive chiffrée `fimela-AAAAMMJJ.sql.gpg` + `fimela-storage-*.tar.gz.gpg` | Base + Storage, à la date de l'archive                                       |
| Fichiers Storage perdus                                                   | Archive Storage uniquement                                                 | Buckets                                                                      |
| Compte compromis                                                          | `sa_revoquer_sessions`                                                     | Sessions d'une commune ou d'un utilisateur                                   |

Gardes réutilisés (migration `20261118161657`, jamais contournés ni dupliqués) : `_garde(p_commune)` (périmètre du Super Admin), contrôle préalable qu'**aucune ligne d'une autre commune** n'est réinjectée, **point de restauration automatique** « Avant restauration … » dans la même transaction, trace `audit_log` (`backup_restore`, `sessions_revoke`, `backup_delete`). La sonde `sante()` vérifie que ces fonctions existent encore : `ko` après une restauration = garde manquant, ne pas rouvrir le service.

## 3. Procédure de restauration pas à pas

**0. Cadrer (≤ 15 min).** Noter l'heure UTC de l'incident et du dernier état sain connu, choisir la ligne du tableau §2, obtenir l'accord explicite du responsable. Ouvrir une ligne dans `CHANGELOG.md` (début, décideur). Ne rien écrire en production avant l'étape 3.

**1. Figer l'état courant.** Si le projet répond encore : lancer le workflow « Sauvegarde chiffrée » (Actions > Run workflow) pour garder l'état actuel, même altéré. Si une compromission est suspectée : `select public.sa_revoquer_sessions('<commune>');` (une commune à la fois, rôle Super Admin).

**2. Répéter sur une cible jetable (obligatoire).** Étapes 0 à 3 de `docs/SAUVEGARDE.md` (« Restauration ») sur une base Docker `postgres:17` ou un projet Supabase de test. Contrôles du §5 sur cette cible. Ne passer à l'étape 3 que si la répétition est réussie.

**3. Restaurer en production.**

- _Réglages d'une commune_ : console Super Admin > Sauvegardes > Restaurer (appelle `sa_restaurer(commune, id)`). Le point « Avant restauration » est créé seul ; en cas d'erreur, le restaurer à son tour.
- _PITR (palier B)_ : Dashboard > Database > Backups > Point in Time > « Start a restore », choisir l'heure UTC juste avant l'incident, confirmer. Projet indisponible pendant l'opération ; afficher `status.html` pour suivre le retour.
- _Archive (palier A)_ : étapes 0 à 3 de `docs/SAUVEGARDE.md` avec `PGURL` du projet cible ; si le projet existant est irrécupérable, créer un projet neuf, y restaurer, puis changer l'URL et les clés Supabase dans `js/core.js`, `js/verifier.js`, `js/suivi.js`, `js/status.js`, `_headers` (CSP) et les secrets des Edge Functions, et redéployer. Après PITR ou sauvegarde quotidienne : réinitialiser les mots de passe des rôles personnalisés et **renvoyer les fichiers Storage** (non couverts).

**4. Vérifier** : toute la checklist §5, colonne « Production ». Rouvrir le service seulement si tout est vert.

**5. Clore.** `sa_revoquer_sessions` si compromission, vider le cache/PWA (nouvelle `?v=`), noter dans `CHANGELOG.md` : durée réelle (à comparer au RTO), perte de données réelle (à comparer au RPO), cause, actions correctives. Un dépassement du RPO ou du RTO est un incident à traiter avant la prochaine sauvegarde hebdomadaire.

## 4. Sonde de santé

- `public.sante()` (migration `20261211000700_sante_publique.sql`) → `{"ok": true|false, "version": "<dernière migration>"}`. Aucune donnée personnelle, aucune table métier lue, appelable sans connexion.
- `status.html` (statique) l'appelle et affiche **ok** ou **ko** (ko aussi en cas d'erreur réseau ou après 8 s sans réponse).
- Contrôle manuel : `curl -s -X POST "$SUPABASE_URL/rest/v1/rpc/sante" -H "apikey: $ANON_KEY" -H "Content-Type: application/json" -d '{}'` → attendu `{"ok":true,"version":"…"}`.
- Tant que la migration n'est pas appliquée, `status.html` affiche **ko** (fonction absente) : l'appliquer, puis déployer `status.html`, `js/status.js`, `.assetsignore`.

## 5. Checklist de test trimestriel (et après tout changement du workflow)

Cible jetable uniquement, **jamais la production**. Chronométrer du début à la fin (objectif : sous le RTO du palier en vigueur). Date de départ : ______ ; exécutant : ______.

Variables : `PGURL` (cible jetable), `SUPABASE_URL`, `ANON_KEY` (projet de test), `BACKUP_PASSPHRASE`.

| #   | Action                               | Commande / lieu                                                                                                                                                                 | Attendu                                                                     | Prod. | OK  |
| --- | ------------------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------- | ----- | --- |
| 1   | Lancer une archive à la demande      | Actions > Sauvegarde chiffrée > Run workflow                                                                                                                                    | Exécution verte, artefact `fimela-db-backup`                                | —     | ☐   |
| 2   | Vérifier les empreintes              | `sha256sum -c fimela-*.sha256`                                                                                                                                                  | Deux `OK`                                                                   | —     | ☐   |
| 3   | Créer la cible                       | `docker run -d --name restore-test -e POSTGRES_PASSWORD=test -p 54329:5432 postgres:17`                                                                                         | Conteneur actif                                                             | —     | ☐   |
| 4   | Restaurer la base                    | `docs/SAUVEGARDE.md` §1                                                                                                                                                         | `psql` sans erreur bloquante (`ON_ERROR_STOP`)                              | ☐     | ☐   |
| 5   | Restaurer le Storage                 | `docs/SAUVEGARDE.md` §2                                                                                                                                                         | Aucune ligne `ECHEC` ; fichiers = lignes de `MANIFEST.txt`                  | ☐     | ☐   |
| 6   | Contrôle structurel                  | `psql "$PGURL" -f supabase/VERIFY_ALL.sql`                                                                                                                                      | « existe » sur toutes les lignes                                            | ☐     | ☐   |
| 7   | Tables clés non vides                | `psql "$PGURL" -c "select (select count(*) from communes) c, (select count(*) from demandes) d, (select count(*) from paiements_taxes) p, (select count(*) from auth.users) u"` | Ordres de grandeur cohérents avec la production                             | ☐     | ☐   |
| 8   | Sonde de santé                       | `curl` du §4 (ou `select public.sante();` en SQL)                                                                                                                               | `"ok":true`                                                                 | ☐     | ☐   |
| 9   | Page de statut                       | Ouvrir `status.html` sur la cible                                                                                                                                               | Affiche **ok**                                                              | ☐     | ☐   |
| 10  | Isolation par commune                | `tests/isolation/isolation_test.sql` dans l'éditeur SQL de la cible                                                                                                             | `RESULTAT_OK`                                                               | ☐     | ☐   |
| 11  | Garde restauration logique           | Super Admin : sauvegarder puis restaurer une commune de test                                                                                                                    | Point « Avant restauration » créé ; ligne `backup_restore` dans `audit_log` | —     | ☐   |
| 12  | Connexion + pièce privée             | Compte de test ; ouvrir une pièce du bucket `identite`                                                                                                                          | Connexion OK, pièce lisible                                                 | ☐     | ☐   |
| 13  | Chronométrer                         | Heure de fin − heure de début                                                                                                                                                   | **< RTO** (A : 4 h ; B : 2 h)                                               | ☐     | ☐   |
| 14  | _(palier B)_ PITR sur projet de test | Dashboard > Point in Time, heure = il y a 1 h                                                                                                                                   | Restauration terminée, `sante()` ok                                         | —     | ☐   |
| 15  | Nettoyer                             | `docker rm -f restore-test` ; `shred -u dump.sql` ; `rm -rf storage-restore`                                                                                                    | Plus aucune donnée en clair                                                 | —     | ☐   |
| 16  | Consigner                            | `CHANGELOG.md` : date, durée, anomalies                                                                                                                                         | Ligne ajoutée                                                               | —     | ☐   |

Un échec = incident : corriger puis refaire le test complet. Prochaine échéance : 3 mois après la date du test réussi.
