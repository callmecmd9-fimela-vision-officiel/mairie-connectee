# Sauvegarde : base de données et fichiers Storage (Supabase Free)

À ma connaissance la formule Free ne propose ni sauvegarde téléchargeable ni restauration à un instant donné. Le workflow `.github/workflows/db-backup.yml` comble ce manque sans dépense.

## Ce qui est sauvegardé

| Élément | Fichier produit | Contenu |
|---|---|---|
| Base de données | `fimela-AAAAMMJJ.sql.gpg` | `pg_dump` (SQL texte) des schémas `public`, `auth` et `private` |
| Fichiers Storage | `fimela-storage-AAAAMMJJ.tar.gz.gpg` | Tous les buckets (y compris privés, ex. `identite`), chemins conservés, plus un `MANIFEST.txt` listant chaque fichier |
| Empreintes | `fimela-AAAAMMJJ.sha256`, `fimela-storage-AAAAMMJJ.sha256` | SHA256 des deux archives chiffrées |

- Chiffrement : AES-256 (gpg, phrase `BACKUP_PASSPHRASE`) pour la base **et** le Storage.
- Les fichiers du Storage sont récupérés via l'API REST de Supabase (`curl`), sans identifiants S3.
- Fréquence : **chaque nuit à 03:17 UTC**, ou à la demande (Actions > Sauvegarde chiffrée > Run workflow).
- Conservation : 30 jours en artefact `fimela-db-backup` (le dépôt doit être **privé**). Télécharger régulièrement une copie hors GitHub, et **détruire chaque copie au bout de 30 jours** (sinon la durée annoncée au citoyen n'est plus tenue).
- Secrets à créer (Settings > Secrets and variables > Actions) : `SUPABASE_DB_URL` (Session pooler), `BACKUP_PASSPHRASE`, `SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY`. Garder la phrase secrète dans un gestionnaire de mots de passe : perdue, les sauvegardes sont inutilisables.
- Lecture seule : aucune écriture en production.
- Alerte : si la sauvegarde échoue, un ticket « ALERTE : sauvegarde nocturne en échec » (étiquette `alerte-prod`) est ouvert automatiquement ; il est fermé au prochain succès.
- Limite : la définition des buckets (public/privé, taille max, types MIME) n'est pas dans l'archive ; elle vient des migrations `supabase/migrations/`.

## Surveillance et alertes

Le workflow `.github/workflows/sante-surveillance.yml` appelle chaque heure la fonction publique `sante()` (la même que la page `status.html`). Après 3 essais sans réponse correcte, il ouvre un ticket « ALERTE : l'application ne répond pas » ; il le ferme dès que l'application répond de nouveau.

- Secrets : `SUPABASE_URL` (déjà créé) et `SUPABASE_ANON_KEY` (clé publique « publishable » : Supabase > Settings > API Keys). Cette clé est publique par conception, elle est présente dans le site.
- Pour recevoir un **e-mail**, activer les notifications : GitHub > le dépôt > Watch > Custom > cocher **Issues**. Vérifier aussi que les notifications par e-mail sont activées dans les réglages du compte GitHub.
- Le ticket est le signal ; pour un signal plus rapide (SMS, WhatsApp), brancher en complément un service de surveillance gratuit sur `status.html` (contrôle toutes les 5 minutes).
- Effet utile : une requête régulière évite la mise en pause d'un projet Supabase gratuit resté inactif.
- Consommation : environ 720 minutes de GitHub Actions par mois pour la surveillance, plus 60 à 150 pour la sauvegarde nocturne. Le quota gratuit d'un dépôt privé est de 2 000 minutes par mois : surveiller l'onglet Settings > Billing.

## Objectifs de reprise

| Objectif | Valeur | Justification |
|---|---|---|
| **RPO** (perte de données maximale) | **1 jour** | Sauvegarde nocturne. Pour réduire : lancer le workflow à la demande avant toute opération risquée (purge, migration). |
| **RTO** (durée maximale de remise en service) | **4 heures** | Téléchargement + déchiffrement + restauration de la base + envoi des fichiers + vérifications. |

## Restauration (toujours sur un projet ou une base jetable d'abord)

Une restauration vers la production exige un accord explicite.

### 0. Récupérer et vérifier les archives
Télécharger l'artefact `fimela-db-backup` (Actions > exécution > Artifacts), puis :
```
sha256sum -c fimela-AAAAMMJJ.sha256 fimela-storage-AAAAMMJJ.sha256
```
Si les `.sha256` pointent vers des noms de fichiers `.gpg`, les deux archives doivent être dans le même dossier. Un échec signifie une archive corrompue : ne pas continuer.

### 1. Base de données
Le dump est un fichier **SQL texte** (format `pg_dump` par défaut) : il se restaure avec `psql`, pas avec `pg_restore` (qui n'accepte que les formats custom, directory et tar).
```
export PGURL="postgresql://postgres:MOT_DE_PASSE@HOTE:5432/postgres"   # base cible, jetable d'abord
gpg --batch --pinentry-mode loopback --passphrase "$BACKUP_PASSPHRASE" -d fimela-AAAAMMJJ.sql.gpg > dump.sql
psql "$PGURL" -v ON_ERROR_STOP=1 -f dump.sql
shred -u dump.sql
```
Les rôles et extensions Supabase doivent exister (voir `docs/database/SCHEMA_RECONSTRUCTION_RUNBOOK.md`). Sur un projet Supabase neuf, `auth` existe déjà : restaurer sur une base vide créée avec `createdb`, ou suivre le runbook pour les conflits d'objets.

### 2. Fichiers Storage
```
gpg --batch --pinentry-mode loopback --passphrase "$BACKUP_PASSPHRASE" -d fimela-storage-AAAAMMJJ.tar.gz.gpg > storage.tar.gz
mkdir storage-restore && tar -xzf storage.tar.gz -C storage-restore
rm storage.tar.gz
```
Le dossier contient un sous-dossier par bucket (`identite/`, etc.) et `MANIFEST.txt`. Les buckets doivent exister dans le projet cible (créés par les migrations `supabase/migrations/`, sinon via Dashboard > Storage). Puis envoi des fichiers par l'API REST :
```
export SUPABASE_URL="https://REF.supabase.co"
export SUPABASE_SERVICE_ROLE_KEY="..."   # clé service_role du projet CIBLE
cd storage-restore
while IFS= read -r obj; do
  bucket="${obj%%/*}"; path="${obj#*/}"
  enc=$(jq -rn --arg p "$path" '$p | split("/") | map(@uri) | join("/")')
  curl -sS -f -X POST "$SUPABASE_URL/storage/v1/object/$bucket/$enc" \
    -H "Authorization: Bearer $SUPABASE_SERVICE_ROLE_KEY" -H "apikey: $SUPABASE_SERVICE_ROLE_KEY" \
    -H "x-upsert: true" -H "Content-Type: $(file -b --mime-type "$obj")" \
    --data-binary "@$obj" -o /dev/null || echo "ECHEC : $obj"
done < MANIFEST.txt
```
Toute ligne `ECHEC` est à reprendre avant de considérer la restauration terminée.

### 2 bis. Réappliquer les suppressions (données personnelles)
Une sauvegarde contient les données effacées depuis sa création. Avant de rouvrir l'accès :

1. **Avant de restaurer**, si la base en place est encore lisible, relever les comptes supprimés depuis la sauvegarde (présents dans l'archive, absents de `auth.users` actuel) et les demandes d'effacement reçues par la mairie. L'application ne tient pas de journal des effacements qui survivrait à une restauration.
2. Après la restauration, rejouer la purge par durée, puis la purge des fichiers :
```
psql "$PGURL" -c "select private.purge_donnees_expirees();"
curl -sS -X POST "$SUPABASE_URL/functions/v1/purge-pieces" -H "x-purge-secret: $PURGE_SECRET" -H "Content-Type: application/json" -d '{}'
```
   `PURGE_SECRET` est le secret Vault `purge_pieces_secret` du projet cible (le Vault n’est pas dans la sauvegarde : le recréer sur un projet neuf). `purge-pieces` traite 200 fichiers par appel (fichiers envoyés depuis plus de 24 h) : après un envoi de fichiers, attendre 24 h puis répéter jusqu'à `"orphelines": 0`.
3. Supprimer de nouveau les comptes relevés à l'étape 1.

### 3. Vérifications minimales
- Nombre de fichiers envoyés = nombre de lignes de `MANIFEST.txt`.
- Quelques tables clés non vides (communes, demandes, paiements_taxes) et comptes de `auth.users` cohérents.
- Connexion d'un compte de test ; ouverture d'une pièce du bucket privé `identite`.

## Test de restauration

À faire **avant l'ouverture du pilote**, puis **chaque trimestre** et après tout changement du workflow. Environnement isolé, jamais la production :

1. Lancer le workflow à la demande, télécharger l'artefact.
2. Créer une cible jetable, au choix :
   - base Postgres locale : `docker run -d --name restore-test -e POSTGRES_PASSWORD=test -p 54329:5432 postgres:17`, avec `PGURL="postgresql://postgres:test@localhost:54329/postgres"` ;
   - ou un projet Supabase gratuit de test (jamais le projet de production), en utilisant son `SUPABASE_URL` et sa clé `service_role`.
3. Exécuter les étapes 0 à 3 ci-dessus sur cette cible. Chronométrer l'ensemble : la durée doit rester sous le RTO (4 h).
4. Noter dans `CHANGELOG.md` la date, la durée, les anomalies. Un test non réussi est un incident : corriger sans attendre la prochaine sauvegarde.
5. Supprimer la cible (`docker rm -f restore-test`, ou le projet de test) et les fichiers déchiffrés (`shred -u dump.sql`, `rm -rf storage-restore`) : ils contiennent des données personnelles en clair.

## Lancement depuis le Super Admin
Le panneau « Sauvegarde de la base » (console Super Admin) lance le workflow `db-backup.yml` à la demande et affiche les 6 dernières exécutions (automatique ou manuelle, réussie ou en échec). Il passe par l'Edge Function `saas-admin` (comptes plateforme avec MFA uniquement ; refus si une sauvegarde est déjà en cours ; chaque lancement est inscrit au journal d'audit : `sauvegarde_lancee`).
Secret Supabase requis : `GITHUB_DISPATCH_TOKEN` — jeton GitHub « fine-grained » limité au dépôt `mairie-connectee`, permission **Actions : Read and write** uniquement (pas d'accès au code). L'archive chiffrée se télécharge depuis GitHub → Actions → l'exécution → Artifacts.
