# Hébergement, flux sortants et données personnelles hors Sénégal

Audit documentaire du 2026-11-28. **Aucune modification de code** : ce fichier est le seul ajout.

## Légende et méthode

| Marque         | Sens                                                                                                                                |
| -------------- | ----------------------------------------------------------------------------------------------------------------------------------- |
| ✅ Vérifié     | Constaté le 2026-11-28 dans le projet Supabase de production (outil MCP) ou dans le code du dépôt. La source est indiquée.          |
| ⚠️ Non vérifié | Déduit, déclaré dans la documentation du dépôt, ou connu de façon générale. À confirmer (contrat, console du prestataire, juriste). |

Sources consultées : `list_projects` et `list_edge_functions` (MCP Supabase), deux requêtes SQL **en lecture seule sur les métadonnées** (`storage.buckets`, `information_schema.columns` ; aucune donnée de citoyen lue), le code de `supabase/functions/`, `js/`, `_headers`, `wrangler.jsonc`, `.github/workflows/` et `docs/`. Le plan Supabase, les paramètres d'authentification (SMTP) et les contrats ne sont pas lisibles avec ces outils.

## 1. Région du projet Supabase

| Projet                                | Identifiant            | Région                                          | Statut                      | Marque                                                                       |
| ------------------------------------- | ---------------------- | ----------------------------------------------- | --------------------------- | ---------------------------------------------------------------------------- |
| `fimela-vision-officiel` (production) | `aiqegpijisspankpkwfj` | `eu-central-1` = Francfort, **Allemagne** (AWS) | ACTIVE_HEALTHY, Postgres 17 | ✅ Vérifié (`list_projects`)                                                 |
| `fimela-vision-audit-test`            | `tdvfwopnknrthejfimfc` | `eu-central-1`                                  | ACTIVE_HEALTHY              | ✅ Vérifié. Contenu et données réelles éventuelles : ⚠️ non vérifié (non lu) |

Toute la base et tous les fichiers de production sont donc **hors Sénégal**. Supabase Inc. est, à ma connaissance, une société de droit américain : ⚠️ non vérifié (contrat et clauses applicables à consulter).

## 2. Buckets de stockage (production)

✅ Vérifié par requête sur `storage.buckets`. Les fichiers sont stockés dans la même région que la base (Francfort), ⚠️ non vérifié côté contrat.

| Bucket                | Accès      | Taille max | Types               | Contenu probable (d'après le code)                  |
| --------------------- | ---------- | ---------- | ------------------- | --------------------------------------------------- |
| `identite`            | privé      | 300 Ko     | webp, jpeg, png     | Pièces d'identité des citoyens                      |
| `pieces`              | privé      | 3 Mo       | images, pdf         | Pièces jointes aux demandes                         |
| `documents-delivres`  | privé      | 5 Mo       | pdf                 | Documents délivrés                                  |
| `archives`            | privé      | 10 Mo      | pdf, images, Office | Archives de la mairie                               |
| `adjoints`            | privé      | 5 Mo       | images, pdf         | Documents et photos des adjoints                    |
| `agents-photos`       | privé      | 1 Mo       | webp, jpeg          | Photos des agents                                   |
| `medias`              | privé      | 5 Mo       | images              | Médiathèque de la mairie                            |
| `signalements-photos` | **public** | 5 Mo       | `image/*`           | Photos jointes aux signalements des citoyens        |
| `icones-pwa`          | **public** | 512 Ko     | png                 | Icônes de l'application (pas de donnée personnelle) |

**Point d'attention** : `signalements-photos` est public en production (✅ vérifié). Des photos prises par des citoyens, parfois avec des personnes ou des lieux identifiables, sont lisibles par quiconque connaît l'URL. À traiter indépendamment du choix d'hébergement (voir option B).

## 3. Sauvegardes

| Élément                                                                                   | État                                                                                                                                                            | Marque                                                                                                          |
| ----------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------- |
| Sauvegardes gérées par Supabase (quotidiennes, restauration à un instant donné)           | Inconnu. La documentation du dépôt suppose la formule Free, sans sauvegarde téléchargeable ni restauration à un instant donné                                   | ⚠️ Non vérifié (plan non lisible)                                                                               |
| Sauvegarde du dépôt : workflow `db-backup.yml`, chaque dimanche 03:17 UTC ou à la demande | `pg_dump` des schémas `public`, `auth`, `private` + **tous les buckets, y compris `identite`**, chiffrés gpg AES-256, conservés **30 jours en artefact GitHub** | ✅ Workflow présent. ⚠️ Exécutions réelles, date de la dernière sauvegarde et test de restauration non vérifiés |
| Objectifs déclarés                                                                        | RPO 7 jours, RTO 4 heures                                                                                                                                       | ⚠️ Déclaratifs, jamais mesurés                                                                                  |
| Définition des buckets                                                                    | Non incluse dans l'archive (vient des migrations)                                                                                                               | ✅ (`docs/SAUVEGARDE.md`)                                                                                       |

Conséquence : les sauvegardes chiffrées de **toutes** les données personnelles quittent aussi le périmètre Supabase pour **GitHub** (Microsoft, États-Unis à ma connaissance ; région de stockage des artefacts ⚠️ non vérifiée). Les données sont chiffrées ; la phrase `BACKUP_PASSPHRASE` est détenue côté GitHub Secrets : ⚠️ qui y a accès n'est pas vérifié.

## 4. Flux sortants : tableau flux / données / pays

« Déployé » : ✅ pour une fonction Edge, constaté par `list_edge_functions`. Sont déployées : `admin-comptes`, `bright-worker`, `ia-texte`, `manifest-commune`, `purge-pieces`, `sa-admin`, `saas-admin`. **Ne sont pas déployées** : `sms-dispatch`, `push-send`, `paiement-webhook` (présentes dans le dépôt uniquement).

| #   | Flux                                                                | Prestataire                                                                                                                                          | Pays du prestataire / de traitement                                                                     | Données qui sortent                                                                                                       | Activité réelle                                                                                                                                                            | Marque                                                          |
| --- | ------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------- |
| 1   | **SMS** (notifications, OTP)                                        | Aucun fournisseur choisi : adaptateur `http-json` configurable, `dryrun` par défaut                                                                  | Sans objet à ce jour                                                                                    | Numéro de téléphone (E.164) + texte contenant nom de commune, n° de dossier, lien de suivi, code OTP                      | Inactif : `sms-dispatch` non déployée, SMS désactivés par défaut par commune                                                                                               | ✅ Code et déploiement. ⚠️ Pays à fixer au choix du fournisseur |
| 2   | **Push web**                                                        | Service push du navigateur du citoyen (Google FCM pour Chrome/Android, Mozilla autopush, Apple selon navigateur)                                     | États-Unis (Google, Apple), selon navigateur : ⚠️ non vérifié                                           | URL d'abonnement (`push_subscriptions.endpoint`) + contenu de la notification                                             | Inactif : `push-send` non déployée. La table d'abonnements existe                                                                                                          | ✅ Déploiement. ⚠️ Pays                                         |
| 3   | **IA de rédaction** (réseaux sociaux du maire)                      | Anthropic (API Claude) ; repli Cloudflare Workers AI si pas de clé Anthropic                                                                         | États-Unis (Anthropic) ; Cloudflare : traitement mondial ⚠️ non vérifié                                 | Nom de la commune + « sujet » saisi librement par l'utilisateur + réseau choisi. Pas d'identifiant d'utilisateur transmis | Fonction `ia-texte` v10 déployée. Fournisseur actif réel (clé Anthropic ou Cloudflare) : ⚠️ secrets non lisibles                                                           | ✅ Code et déploiement. ⚠️ Fournisseur actif                    |
| 4   | **E-mail** (confirmation, invitation, récupération de mot de passe) | Supabase Auth ; serveur SMTP utilisé non identifié                                                                                                   | ⚠️ Non vérifié (SMTP par défaut Supabase ou SMTP personnalisé : réglage non lisible)                    | Adresse e-mail + lien                                                                                                     | Utilisé (comptes agents, élus, admins)                                                                                                                                     | ⚠️ Non vérifié                                                  |
| 5   | **Paiement mobile : Wave**                                          | Wave                                                                                                                                                 | Sénégal pour l'opérateur de paiement : ⚠️ non vérifié (siège et hébergement du prestataire à confirmer) | Entrant : webhook (référence, montant, statut). Sortant : lien de paiement avec référence et montant                      | Inactif : `paiement-webhook` non déployée ; modes sandbox                                                                                                                  | ✅ Déploiement. ⚠️ Pays                                         |
| 6   | **Paiement mobile : Orange Money**                                  | Orange Money (Sonatel)                                                                                                                               | Sénégal à ma connaissance : ⚠️ non vérifié                                                              | Idem                                                                                                                      | Inactif (même fonction non déployée)                                                                                                                                       | ✅ Déploiement. ⚠️ Pays                                         |
| 7   | **WhatsApp** (avancement des demandes)                              | WAHA (passerelle WhatsApp non officielle) à l'URL `http://localhost:3000`, appelée **depuis le navigateur de l'agent** ; puis réseau WhatsApp (Meta) | Meta : États-Unis / Irlande ⚠️ non vérifié. WAHA : machine de l'agent                                   | N° de téléphone du citoyen + message ; trace en base (`notifications_whatsapp`)                                           | Fonctionne seulement si WAHA tourne sur le poste de l'agent ; la CSP du front semble bloquer `localhost` (⚠️ non testé). Le fournisseur Meta officiel n'est pas implémenté | ✅ Code. ⚠️ Usage réel et pays                                  |
| 8   | **Sauvegarde chiffrée**                                             | GitHub Actions (artefacts 30 jours)                                                                                                                  | États-Unis à ma connaissance ⚠️ ; région non vérifiée                                                   | Dump complet `public`, `auth`, `private` + tous les fichiers Storage, chiffrés AES-256                                    | Hebdomadaire si le workflow est activé : ⚠️ exécutions non vérifiées                                                                                                       | ✅ Workflow. ⚠️ Activité et pays                                |
| 9   | **Hébergement du front**                                            | Cloudflare Workers (`mairie-connectee.callmecmd9-916.workers.dev`)                                                                                   | États-Unis (Cloudflare), diffusion mondiale ⚠️ non vérifié                                              | Adresses IP et en-têtes des visiteurs (journaux de l'hébergeur) ; aucun contenu applicatif stocké                         | Actif                                                                                                                                                                      | ✅ `wrangler.jsonc`. ⚠️ Journaux                                |
| 10  | **Anti-robot**                                                      | Cloudflare Turnstile                                                                                                                                 | États-Unis ⚠️                                                                                           | IP, caractéristiques du navigateur, jeton                                                                                 | Actif (CSP, scripts)                                                                                                                                                       | ✅ CSP. ⚠️ Pays                                                 |
| 11  | **Cartes**                                                          | Mapbox (tuiles, `events.mapbox.com`) ; Esri ArcGIS ; OpenStreetMap (liens)                                                                           | États-Unis (Mapbox, Esri) ; OSM : Royaume-Uni ⚠️                                                        | IP, zone consultée, télémétrie Mapbox ; coordonnées dans les URL de tuiles                                                | Actif                                                                                                                                                                      | ✅ CSP et code. ⚠️ Pays                                         |
| 12  | **Polices**                                                         | Google Fonts                                                                                                                                         | États-Unis ⚠️                                                                                           | IP, navigateur                                                                                                            | Actif                                                                                                                                                                      | ✅ CSP. ⚠️ Pays                                                 |
| 13  | **Bibliothèques**                                                   | esm.sh (import du client Supabase dans les fonctions Edge, au chargement)                                                                            | ⚠️ Non vérifié                                                                                          | Aucune donnée de citoyen                                                                                                  | Actif côté fonctions                                                                                                                                                       | ✅ Code                                                         |

## 5. Données personnelles hors Sénégal

### 5.1 Stockées à Francfort (Supabase), ✅ colonnes vérifiées par `information_schema`

| Catégorie           | Tables (colonnes personnelles)                                                                                                                                                                                                         | Personnes             |
| ------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------- |
| État civil          | `actes_etat_civil` (noms, prénoms, dates et lieux de naissance, noms des parents, conjoint)                                                                                                                                            | Citoyens et tiers     |
| Demandes et usagers | `demandes` (nom, contact, téléphone), `citoyens`, `contribuables` (nom, adresse, téléphone), `paiements_taxes` (nom), `rdv_demandes` (nom, contact), `permis_construire` (téléphone), `registre_retraits` (nom et **CNI** du retirant) | Citoyens              |
| Signalements        | `signalements_citoyens` (photo, coordonnées)                                                                                                                                                                                           | Citoyens              |
| Notifications       | `sms_outbox` (téléphone), `notifications_whatsapp` (téléphone), `push_subscriptions` (endpoint), `suivi_tokens` (téléphone haché)                                                                                                      | Citoyens              |
| Personnel et élus   | `personnel` (nom, e-mail, téléphone, matricule, photo), `remunerations` (salaire), `adjoints`, `conseillers`, `profiles`                                                                                                               | Agents, élus          |
| Comptes et traces   | `auth.users` (e-mail, téléphone), `auth.audit_log_entries` et `auth.mfa_challenges` (adresses IP), `journal_audit` et `platform_audit` (e-mail), `incidents`, `sauvegardes` (e-mail du créateur)                                       | Tous les utilisateurs |
| Fichiers            | Buckets du §2, dont `identite` (pièces d'identité) et `signalements-photos` (public)                                                                                                                                                   | Citoyens, agents      |

### 5.2 Transmises ou copiées ailleurs

| Destination                        | Données                                                                                | Marque                        |
| ---------------------------------- | -------------------------------------------------------------------------------------- | ----------------------------- |
| GitHub (sauvegardes chiffrées)     | **Toutes** les données du §5.1, chiffrées                                              | ✅ Workflow. ⚠️ Exécutions    |
| Anthropic / Cloudflare Workers AI  | Texte libre saisi par le maire ; pas de filtrage des données personnelles dans le code | ✅ Code. ⚠️ Fournisseur actif |
| WhatsApp / Meta (via WAHA)         | N° de téléphone et message du citoyen                                                  | ✅ Code. ⚠️ Usage             |
| Cloudflare, Mapbox, Esri, Google   | Adresses IP et métadonnées de navigation des citoyens et agents                        | ✅ CSP. ⚠️ Journaux           |
| Opérateur SMS, services push, SMTP | À activer ou non identifié (flux 1, 2, 4)                                              | ⚠️                            |

Cadre juridique à confronter (loi sénégalaise 2008-12 sur les données à caractère personnel, Commission de protection des données personnelles) : règles de transfert hors Sénégal et formalités de déclaration ou d'autorisation. ⚠️ Non vérifié : analyse à confier à un juriste.

## 6. Deux options, chiffrées en effort

Estimations en jours-personne (j-p) d'un profil technique senior, **hypothèses non vérifiées** : équipe de 1 à 2 personnes, périmètre actuel (1 projet, 9 buckets, 10 fonctions Edge dont 7 déployées, 5 communes ; ⚠️ nombre exact non vérifié). À affiner par un chiffrage de l'infrastructure d'État (non vérifiée).

### Option A : auto-hébergement de Supabase sur infrastructure d'État

| Lot                                                                                                                                                                          | Effort                                                                              |
| ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------- |
| Socle : serveurs ou VM, réseau, TLS, durcissement, déploiement de la pile Supabase auto-hébergée (Postgres, Auth, REST, Realtime, Storage, Edge Runtime, passerelle, pooler) | 15 à 20 j-p                                                                         |
| Migration de la base : schémas `public`, `auth`, `private`, extensions, rôles, politiques RLS, jeux d'essai d'isolation                                                      | 8 à 12 j-p                                                                          |
| Migration des fichiers Storage (9 buckets) et des politiques associées                                                                                                       | 3 à 5 j-p                                                                           |
| Fonctions Edge (7 déployées + 3 à déployer) et secrets                                                                                                                       | 4 à 6 j-p                                                                           |
| Authentification : e-mail (SMTP d'État), MFA, téléphone, URL                                                                                                                 | 3 à 5 j-p                                                                           |
| Sauvegardes avec restauration à un instant donné, supervision, journaux                                                                                                      | 6 à 8 j-p                                                                           |
| Front : hébergement hors Cloudflare, remplacement de Turnstile, des cartes Mapbox et des polices Google                                                                      | 8 à 15 j-p                                                                          |
| Recette, tests de sécurité et de charge, bascule                                                                                                                             | 8 à 12 j-p                                                                          |
| Documentation et formation d'exploitation                                                                                                                                    | 4 à 6 j-p                                                                           |
| **Total initial**                                                                                                                                                            | **≈ 60 à 90 j-p** (3 à 5 mois pour 1 à 2 personnes)                                 |
| **Exploitation continue**                                                                                                                                                    | ≈ 0,3 à 0,5 ETP par an (mises à jour de la pile, correctifs de sécurité, astreinte) |

Risques : écart de versions avec Supabase hébergé (fonctions de la plateforme, outil d'administration), compétences d'exploitation à garder en interne, délai de disponibilité de l'infrastructure d'État (⚠️ non vérifié). Les flux SMS, push, IA et paiement restent à traiter séparément : l'auto-hébergement ne les rapatrie pas.

### Option B : maintien chez Supabase (Francfort) avec clauses contractuelles et mesures

| Lot                                                                                                                                         | Effort                                                   |
| ------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------- |
| Contrat de sous-traitance avec Supabase et clauses contractuelles de transfert ; contrats équivalents Cloudflare, GitHub, Anthropic         | 4 à 6 j-p (dont juridique)                               |
| Registre des traitements, analyse d'impact, formalités auprès de la Commission de protection des données personnelles                       | 5 à 8 j-p                                                |
| Passer `signalements-photos` en privé (URL signées, politique restrictive)                                                                  | 1 à 2 j-p                                                |
| Sauvegarde déplacée hors GitHub vers un stockage d'État (ou dépôt chiffré sous clé détenue par l'État) + test de restauration réel          | 3 à 5 j-p                                                |
| Réduction des flux : retirer Mapbox, Google Fonts, Turnstile ou les héberger localement ; filtrer les données personnelles avant l'appel IA | 4 à 8 j-p                                                |
| Choix de fournisseurs SMS, push, paiement avec clauses, avant activation                                                                    | 2 à 4 j-p                                                |
| **Total initial**                                                                                                                           | **≈ 19 à 33 j-p** (dont 9 à 14 j-p de travail juridique) |
| **Exploitation continue**                                                                                                                   | ≈ 3 à 5 j-p par an (revue des contrats, registre)        |

Risques : les données restent physiquement et juridiquement sous des prestataires étrangers ; les clauses encadrent le transfert mais ne l'empêchent pas. Si la loi ou la doctrine exigent un stockage au Sénégal, l'option B ne suffit pas (⚠️ non vérifié : à trancher par le juriste).

### Comparaison

| Critère                      | A. Auto-hébergement d'État      | B. Maintien + clauses |
| ---------------------------- | ------------------------------- | --------------------- |
| Effort initial               | 60 à 90 j-p                     | 19 à 33 j-p           |
| Exploitation                 | 0,3 à 0,5 ETP/an                | 3 à 5 j-p/an          |
| Données stockées au Sénégal  | Oui (base et fichiers)          | Non                   |
| Flux tiers (IA, SMS, cartes) | Restent à traiter               | Encadrés par contrat  |
| Délai de mise en œuvre       | Long (infrastructure à obtenir) | Court                 |

Les deux options se combinent : B sert de **première étape** (≈ 1 à 2 mois), A de **cible** si l'exigence de localisation est confirmée.

## 7. Points à vérifier en priorité

1. Plan Supabase réel et sauvegardes natives (console Supabase).
2. Exécutions récentes de `db-backup.yml` et un test de restauration.
3. Paramètres SMTP de Supabase Auth.
4. Fournisseur IA actif (secrets `ANTHROPIC_API_KEY` ou `CF_*`).
5. Contenu du projet `fimela-vision-audit-test` (données réelles ou non).
6. Décision sur `signalements-photos` (public).
7. Avis juridique sur les transferts hors Sénégal.
