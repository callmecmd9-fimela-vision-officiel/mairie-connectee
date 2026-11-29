# P8 — État civil : centres, second exemplaire, alertes de déclaration tardive

Migration **proposée, non appliquée** : `supabase/proposed/20261128141000_p8_etat_civil_suivi.sql`.
Test : `tests/postgres/etat-civil-suivi-integration.sh` (PostgreSQL local jetable) + `tests/etat-civil-suivi.test.js`.

## 1. Règles juridiques à faire valider (rien n'est affirmé par le code)

À soumettre à l'officier d'état civil de la commune (et, au besoin, au tribunal d'instance / à la DEC).

| # | Point à faire valider | Ce que fait le code en attendant |
|---|---|---|
| 1 | Délai légal de déclaration d'une naissance | Aucun délai présumé : la colonne est vide (alerte désactivée) jusqu'à ce que le maire saisisse une valeur |
| 2 | Délai légal de déclaration d'un décès | Idem |
| 3 | Mariage : un délai d'alerte est-il applicable ? | Aucune alerte « déclaration » pour les mariages |
| 4 | Point de départ du délai : date de l'évènement, de la déclaration, ou de la signature de l'acte | Déclaration : `date_declaration − date_evenement`. Second exemplaire : date de signature (`signe_le`) |
| 5 | Délai et destinataire du dépôt du second exemplaire (greffe, tribunal compétent, autre) | Destinataire en texte libre (2 à 160 caractères), délai vide par défaut |
| 6 | Un acte non signé peut-il faire l'objet d'un dépôt ? | Dépôt permis sans condition de signature ; l'alerte « second exemplaire non déposé » ne concerne que les actes signés |
| 7 | Jugement supplétif : alerte de déclaration tardive pertinente ? (il est tardif par nature) | Alerté si le délai est dépassé, avec la mention « jugement supplétif » pour que l'officier tranche |
| 8 | Déclaration non renseignée : à quel moment alerter ? | Actes « ordinaire » sans `date_declaration`, au-delà du délai depuis l'évènement |
| 9 | Centre principal / secondaires : cadre réglementaire, rôle du centre dans la numérotation des actes | Le centre est un rattachement administratif ; la numérotation (n° / année / type) n'est pas modifiée |
| 10 | Rattacher un acte déjà signé à un centre est-il une « mention » à porter en marge ? | Non traité comme une rectification : événement conservé (auteur, date, motif), l'acte n'est pas modifié |
| 11 | Conservation de l'historique des dépôts et rattachements | Ajout seul : ni modification ni suppression (même par le propriétaire de la table) |
| 12 | Rôles habilités à enregistrer le dépôt / rattacher | Centres : maire, adjoint. Rattachement : + état civil. Dépôt : + secrétariat. Délais : maire seul |

## 2. Conception

| Élément | Choix |
|---|---|
| Table `centres_etat_civil` | code, nom, adresse, principal (un seul par commune), actif ; jamais supprimée (désactivée) |
| Rattachement | table d'événements `actes_ec_rattachements` ; état courant = dernier événement ; nouvel acte rattaché automatiquement au centre principal (trigger AFTER INSERT, sans effet s'il n'y en a pas) |
| Second exemplaire | `actes_ec_seconds_exemplaires` (date, destinataire, motif) ; correction = nouvel événement avec motif obligatoire |
| Alertes | `ec_alertes()` : `declaration_tardive`, `declaration_non_renseignee`, `second_exemplaire_manquant` ; lecture seule |
| Paramètres | `ec_parametres` (délais par commune, vides = désactivé) via `ec_parametres_definir` (maire) |
| Vue | `actes_ec_suivi` (security_invoker) : acte + centre courant + dernier dépôt |
| Acte existant | **inchangé** : aucune colonne, contrainte ou trigger de `actes_etat_civil` modifié ; `signer_acte` / `rectifier_acte` / `trg_actes_ec_garde` restent maîtres de l'acte |
| Sécurité | RLS lecture seule (rôles du registre, commune du profil), barrières restrictives (isolation commune, anonymes, comptes désactivés), écriture uniquement par RPC SECURITY DEFINER, non exécutables par `anon`, audit `private.audit()` sur les 4 tables |
| Interrupteur | écritures soumises à `etat_civil_registre` ; lecture et alertes restent disponibles |

## 3. Constat sur la production (lecture seule, 29/11/2026)

- `actes_etat_civil` : 0 acte ; `actes_mentions_marginales` : 0 ligne. Aucune reprise de données nécessaire.
- Fonctionnalité `etat_civil_registre` : **suspendue** (souveraineté ANEC). Tant qu'elle l'est, aucune écriture P8 n'est possible (comme pour le registre) ; l'onglet « Suivi » se consulte seulement.
- Signature, rectification et mentions marginales (`signer_acte`, `rectifier_acte`, `actes_mentions_marginales`, colonnes `signe_le`…) existent **en production seulement**, sans migration dans le dépôt (déjà signalé dans `export_lgec_registre_ec`). La migration P8 s'arrête avec la liste des prérequis manquants sur une base qui ne les a pas.
- `private.audit()` journalise table, action, commune, auteur, ligne ; elle ne conserve pas les valeurs : l'historique des valeurs est dans les tables d'événements elles-mêmes.

## 4. Mise en service (après accord — rien n'est appliqué)

1. Faire valider la section 1 ; décider de lever (ou non) la suspension `etat_civil_registre`.
2. Appliquer la migration sur une branche / copie, relancer `tests/postgres/etat-civil-suivi-integration.sh`, puis en production.
3. Le maire règle les délais (onglet Registre > Suivi > « Régler les délais d'alerte »), crée le centre principal.
4. Rattacher les actes existants par lot (`ec_rattacher_actes`, 500 maximum par appel).

## 5. Limites connues

- Le test PostgreSQL utilise une maquette de `actes_etat_civil` (colonnes lues par P8) : le trigger de signature de production n'y est pas rejoué.
- L'interface liste 100 actes (500 chargés) ; pas de recherche dans l'onglet Suivi.
- Les saisies de l'interface utilisent `prompt()` (comme le rapprochement de caisse) : volontairement minimal.
