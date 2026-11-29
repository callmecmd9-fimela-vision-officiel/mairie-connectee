# Marchés et fiscalité — état, modèle proposé et plan (P10, 29/11/2026)

Lecture seule sur `aiqegpijisspankpkwfj` + lecture du dépôt. **Aucun code, aucune migration, rien appliqué.** Les points juridiques et fiscaux sont **à faire valider** (liste en section 6) : aucune règle n'est affirmée ici.

## 1. État vérifié de la prod
| Élément | Constat |
|---|---|
| Marchés | `marches`, `marches_avenants`, `marches_engagements`, `plan_passation`, `marches_communaux`, `droits_place`, `occupations_domaine_public` : **0 ligne** |
| Fiscalité | Fimela seule : 1 taxe (marché, mensuelle), 1 rôle d'imposition émis (2026), 4 contribuables, 1 paiement. Autres communes : rien |
| Seuils | aucun paramètre de seuil (ni dans `parametres_systeme`, ni en table) ; `marches.seuil_passation` est un nombre libre saisi par marché |
| Modes de passation | type PostgreSQL figé : appel d'offres ouvert, appel d'offres restreint, consultation, gré à gré |
| Types de taxe | `taxes_locales.type` limité par CHECK à `marche`, `domaine_public`, `patente`, `autres` ; périodicité mensuelle, trimestrielle, annuelle |
| Isolation | RLS correcte sur ces tables (isolation par commune, super_admin sans écriture). Le rôle `comptable` lit les rôles d'imposition mais **pas** les marchés |

## 2. Constats marchés
| # | Constat | Gravité |
|---|---|---|
| M1 | Aucun seuil configurable par commune ; aucun contrôle montant / mode / seuil ; `seuil_passation` est informatif | Haute |
| M2 | Machine d'états incomplète : le trigger interdit l'écriture directe de `attribue`, `approuve`, `en_cours`, mais **aucune RPC serveur** n'existe pour y passer (statuts inatteignables). En revanche `lance`, `evaluation`, `receptionne`, `annule` s'écrivent directement, sans ordre : un marché peut passer de `preparation` à `receptionne` | Haute |
| M3 | `plan_passation` : aucun trigger. Un plan peut être approuvé et modifié sans contrôle ; `marches.plan_id` n'impose ni plan approuvé ni cohérence avec `budget_estime` | Haute |
| M4 | Traçabilité limitée à l'historique générique des lignes (`ops_historique`) : pas d'étapes métier (publication, ouverture des plis, évaluation, attribution, notification, approbation, réception), pas de pièces | Moyenne |
| M5 | Avenants : aucun contrôle de signe sur `montant_supplementaire`, aucun plafond cumulé, modifiables après coup, sans lien avec le statut du marché | Moyenne |
| M6 | Aucun contrôle que la somme des engagements liés reste ≤ montant du marché + avenants | Moyenne |
| M7 | Les contraintes « appel d'offres : référence de publication / d'attribution » sont `NOT VALID` et ne couvrent que les deux modes d'appel d'offres. Table vide : validation sans risque | Moyenne |
| M8 | Ajouter un mode de passation exige de modifier le type PostgreSQL | Basse |

## 3. Constats fiscalité
| # | Constat | Gravité |
|---|---|---|
| F1 | Toute taxe de `taxes_locales` est traitée comme **recouvrée par la mairie** (`generer_role_imposition` → `payer_role_imposition` → quittance). Rien ne distingue ce qui relève du Trésor ou des services fiscaux | Haute |
| F2 | « Patente » figure dans la liste comme une taxe encaissable par la commune ; son classement est à confirmer par un fiscaliste | Haute |
| F3 | Types limités par CHECK : ajouter un type exige une migration ; pas de taux, assiette, exonération, base légale | Moyenne |
| F4 | `roles_imposition` : pas d'échéance, de relance, de pénalité, d'exonération, de paiement partiel | Moyenne |
| F5 | `statut_tresor` / `enregistrer_quittance_tresor` suivent ce que la mairie **reverse** au Trésor, pas les impôts que le Trésor recouvre lui-même | Moyenne |
| F6 | `contribuables` : `ninea` et `identifiant_fiscal` en texte libre, sans unicité (données personnelles : voir P11) | Basse |

## 4. Modèle proposé
**Marchés**
| Objet | Contenu |
|---|---|
| `marches_seuils` (par commune) | type de marché × mode de passation, bornes minimale et maximale, référence de la base réglementaire (texte, à valider), actif. **Aucune valeur préremplie** : les seuils sont saisis par la commune après validation |
| Contrôle de passation | mode autorisé pour le montant, plan de passation approuvé requis, écart montant / `budget_estime`, dérogation motivée et journalisée |
| `marches_etapes` (append-only) | étape, date, référence, pièce, auteur ; frise dans l'interface |
| Machine d'états serveur | RPC `marche_avancer` : ordre imposé, pièces exigées par étape ; écriture directe du statut interdite |
| Avenants | montant > 0, immuables, plafond cumulé configurable, marché au bon statut |

**Fiscalité**
| Objet | Contenu |
|---|---|
| `types_taxes` (référentiel) | code, libellé, catégorie, **recouvrement** (`commune`, `tresor`, `impots`), périodicité par défaut, base légale (texte, à valider). Remplace le CHECK sans toucher aux données existantes |
| Recouvrement `commune` | circuit actuel : rôle, encaissement (guichet, régie P4, mobile), quittance, reversement au Trésor |
| Recouvrement `tresor` / `impots` | **suivi et information seulement** : table `suivi_fiscal` (contribuable, taxe, année, montant communiqué par l'administration, statut déclaré, source, date). Aucun encaissement, aucune quittance mairie, mention « information non opposable » |
| Garde | `generer_role_imposition` refuse tout type dont le recouvrement n'est pas `commune` |

## 5. Plan en lots
| Lot | Contenu | Dépend de | Taille |
|---|---|---|---|
| M1 Intégrité marchés | machine d'états serveur, validation des contraintes `NOT VALID`, avenants (signe, immuabilité, plafond), gel du plan approuvé | | S |
| M2 Seuils et passation | `marches_seuils`, contrôles mode / montant / plan, dérogations | M1 | M |
| M3 Traçabilité | `marches_etapes`, pièces, frise, lecture pour le comptable | M1 | M |
| M4 Référentiel fiscal | `types_taxes` + champ de recouvrement, migration des 4 types existants sans perte | | M |
| M5 Suivi Trésor / impôts | `suivi_fiscal`, tableau d'information, garde sur la génération de rôles | M4 | S |
| M6 Rôles d'imposition | échéances, relances, exonérations, pénalités paramétrables (à valider), lien avec la régie | M4 | M |
| M7 Lien budget | contrôle engagements ≤ marché + avenants, export | M1 et P9 (L0, L1) | S |
| M8 Interface et tests | `marches.js`, `fiscalite.js`, tests PostgreSQL et JS | tous | M |

Chaque lot : migration additive dans `supabase/proposed/`, testée sur PostgreSQL local ou jetable uniquement, sans suppression. Tables vides côté marchés : M1 est sans risque de reprise. Ordre conseillé : **M1 et M4**, indépendants.

## 6. À faire valider
| Par | Points |
|---|---|
| Juriste des marchés publics | liste des modes de passation et seuils applicables par type de marché ; plan de passation (contenu, approbation) ; étapes et pièces obligatoires ; règles sur les avenants ; autorité d'approbation ; publicité et délais |
| Fiscaliste | classement de chaque taxe (recouvrée par la commune, par le Trésor, par les services fiscaux), dont la patente ; base légale, taux, assiette, exonérations ; relances et pénalités ; ce que la mairie peut communiquer sur des impôts qu'elle ne recouvre pas |
| Comptable public | rôle du comptable dans les rôles d'imposition ; articulation des encaissements communaux avec le reversement au Trésor |

## 7. Décisions attendues
| # | Question |
|---|---|
| 1 | Valider l'ordre M1 + M4 en premier ? |
| 2 | Qui saisit et valide les seuils par commune (maire, finances, comptable) ? |
| 3 | Faut-il un accès de lecture des marchés pour le comptable et une cellule des marchés (nouveau rôle) ? |
| 4 | `budget_local` (suspendu, voir P9 L0) : M7 en dépend |
