# Cycle budgétaire — écarts et plan en lots (P9, 29/11/2026)

Lecture seule sur `aiqegpijisspankpkwfj` + lecture du dépôt. **Aucun code, aucune migration, rien appliqué.** Les lots ci-dessous attendent ton accord. Les références réglementaires sont **à faire valider par un comptable public** : aucune règle légale n'est affirmée ici.

## 1. État vérifié de la prod
| Élément | Constat |
|---|---|
| Données | `budgets`, `budget_lignes`, `engagements`, `mapping_comptable`, `plan_passation`, `marches_engagements` : **0 ligne** (toutes communes) |
| Module | `budget_local` est **suspendu pour toute la plateforme** : triggers `zz_gate_ff` (écritures) et politiques restrictives `ff_gate_sel` (**lecture**) sur budgets, lignes, engagements. Le module est donc inutilisable et illisible aujourd'hui |
| Tables absentes | liquidation, mandat, bordereau, titre de recettes, compte administratif, compte de gestion, plan comptable / nomenclature, exercice, décision modificative |
| Contraintes | 5 contraintes `NOT VALID` (DOB avant vote, transmission après DOB, tutelle avant approbation, ordonnancement, paiement Trésor). Tables vides : elles peuvent être validées sans risque |
| Rôle `comptable` | existe (profiles) mais **aucune politique** sur budgets / lignes / engagements : le comptable ne voit rien du budget |
| Export | `export_finances_locales` exporte encaissements, marchés et les seuls engagements **liés à un marché** ; `mapping_comptable` n'accepte que les préfixes `taxe:`, `demande:`, `marche:`, `engagement:` |

## 2. Constats d'intégrité (à traiter en premier)
| # | Constat (vérifié en prod) | Gravité |
|---|---|---|
| 1 | `budget_lignes` : aucune garde d'état. Maire et finances peuvent modifier `montant_prevu` et `montant_realise`, et insérer des lignes, **après vote, approbation ou clôture** (seul l'en-tête `budgets` est immuable ; la suppression de ligne est limitée au brouillon) | Haute |
| 2 | `engagements` : `montant` et `budget_ligne_id` modifiables à tout statut, **y compris ordonnancé ou payé** ; le trigger ne protège que les champs d'ordonnancement et de paiement | Haute |
| 3 | Aucun contrôle de disponibilité de crédit : un engagement peut dépasser `montant_prevu` de la ligne | Haute |
| 4 | À l'insertion d'un engagement, seuls le statut `engage` est vérifié : `ordonnateur_id` et dates sont saisissables (colonnes accordées) | Moyenne |
| 5 | `montant_realise` est saisi à la main, non dérivé des engagements ni des encaissements | Moyenne |
| 6 | Le comptable public est un **texte libre** (`comptable_public`) saisi par un agent `finances` ; séparation maire / payeur appliquée, mais pas de compte `comptable` dédié | Moyenne |
| 7 | Aucun lien entre le DOB / le vote et une délibération ou une session du conseil (simples URL de PV) | Moyenne |

## 3. Cycle, étape par étape
| Étape | Existant | Manque |
|---|---|---|
| DOB | `date_dob`, `pv_dob_url`, statut `dob` ; vote refusé sans DOB | lien délibération / session ; rapport d'orientation ; contrôle de délai (à valider) |
| Budget primitif | 1 budget par commune et par année ; lignes chapitre / article, recette / dépense, prévu / réalisé | type de budget (primitif, supplémentaire, DM), section (fonctionnement / investissement), libellé des lignes, nomenclature, équilibre par section (à valider), budgets annexes, reports |
| Vote et tutelle | workflow dob → brouillon → vote → approuvé → clôturé ; transmission avec preuve, décision de tutelle | date et résultat du vote, délibération liée, date de décision de la tutelle, gel des lignes (constat 1) |
| Engagement | statut `engage`, montant, ligne budgétaire ; lien marché (`marches_engagements`) | numéro séquentiel, objet, bénéficiaire, pièces, disponibilité de crédit, gel du montant |
| Liquidation | simple statut `liquide` | table dédiée : service fait, facture, montant liquidé ≤ engagé, date, agent |
| Mandat / ordonnancement | statut `ordonnance`, maire seul, date | numéro de mandat, bordereau, date d'émission, rejet motivé |
| Paiement | statut `paye` : comptable (texte), quittance Trésor, date ; maire exclu ; ordonnateur ≠ payeur | compte `comptable` dédié, rejet du comptable avec motif, restes à payer |
| Recettes | encaissements dans `paiements_taxes` (+ régie P4) | titres de recettes, rattachement aux lignes de recettes, restes à recouvrer |
| Compte administratif | rien | clôture d'exercice, génération depuis les réalisés, vote, transmission, restes à réaliser |
| Compte de gestion du receveur | rien | import des totaux du comptable par chapitre / compte, vue d'écarts avec le compte administratif, état de rapprochement |
| Mapping comptable | `code_nature` → `compte` (taxes, demandes, marchés, engagements) | mapping des lignes budgétaires, contrôle « mapping complet » avant export, engagements hors marché dans l'export |

## 4. Plan en lots
| Lot | Contenu | Dépend de | Taille |
|---|---|---|---|
| **L0 Décision** | Lever ou non la suspension de `budget_local` (et pour quelles communes). Sans cela, aucun lot n'est utilisable | toi | décision |
| **L1 Intégrité** (FAIT le 03/12/2026, migration `20261203140000` ; reste : `montant_realise` dérivé, à valider avec un comptable public) | gel des lignes après vote ; gel de `montant` et `budget_ligne_id` d'un engagement hors statut engagé ; contrôle de disponibilité de crédit (verrou) ; création d'engagement sans champs d'ordonnancement ; validation des 5 contraintes `NOT VALID` ; `montant_realise` dérivé | L0 | S |
| **L2 Modèle budgétaire** | type de budget, section, libellé, nomenclature, équilibre, lien délibération / session, date et résultat du vote | L1 | M |
| **L3 Dépense complète** | engagement enrichi, liquidation, mandat et bordereau, rejet comptable, compte `comptable` en lecture / écriture limitée | L1, L2 | L |
| **L4 Recettes** | titres de recettes, rattachement aux lignes, lien avec la régie (P4) et `paiements_taxes` | L2 | M |
| **L5 Compte administratif** | clôture, génération, vote, transmission, reports | L3, L4 | M |
| **L6 Compte de gestion** | import du receveur, vue d'écarts, état de rapprochement | L5 | M |
| **L7 Export et mapping** | engagements hors marché, mapping des lignes, contrôle de complétude | L3 | S |
| **L8 Interface** | découpage de `budget.js`, écrans comptable, tests PostgreSQL et JS | tous | M |

Chaque lot : migration additive dans `supabase/proposed/`, testée sur PostgreSQL local ou jetable uniquement, tests JS, aucune suppression. Ordre conseillé : **L0 puis L1** ; les tables étant vides, L1 n'a aucun risque de reprise de données.

## 5. Décisions attendues
| # | Question |
|---|---|
| 1 | Réactiver `budget_local` ? (aujourd'hui « géré par le système national », donc suspendu pour tous) |
| 2 | Le comptable public est-il un compte de la commune (rôle `comptable`) ou un agent du Trésor sans accès à la plateforme (saisie par les finances) ? |
| 3 | Un seul budget principal par commune et par année, ou budgets annexes dès L2 ? |
| 4 | Quelle nomenclature budgétaire et comptable faut-il charger ? |

## 6. À faire valider par un comptable public (rien d'affirmé)
Nomenclature et plan de comptes applicables ; contenu minimal du DOB et délai avant le vote ; règle d'équilibre ; régime des budgets supplémentaires et décisions modificatives ; engagement, liquidation et mandat (pièces justificatives, délais) ; rejet du comptable ; date limite du compte administratif et son articulation avec le compte de gestion ; restes à réaliser et à recouvrer.
