# Onboarding Fatick, Djilass, Joal, Djirnda — état des lieux prod (28/11/2026)

Lecture seule sur `aiqegpijisspankpkwfj`. Rien n'a été appliqué. Diofior = slug `commune-de-diofior`.

## Écarts (4 communes identiques sauf mention)
| Domaine | Fimela (pilote) | Diofior (tests) | Fatick / Djilass / Joal / Djirnda |
|---|---|---|---|
| Statut / abonnement | actif, **aucun abonnement** | essai, essentiel | essai, essentiel. **Fin d'essai : Djilass 30/11, les 3 autres 01/12** |
| Comptes | 8 (maire, adjoint, finances, état civil, secrétariat, RH, 2 super_admin) | 2 (maire, super_admin) | **1 seul : super_admin**, aucun rôle métier |
| Services / postes | 5 / 58 | 12 / 67 (organigramme réel) | 5 / 58 (modèle générique) |
| Identité (couleur, blason, bandeau, population, contacts) | complète | aucune fiche `indicateurs` | fiche vide (sauf lien carte), **0 fichier** dans le bucket `identite` |
| Démarches / tarifs | 29 / 2 | 0 / 0 | **0 / 0** : catalogue citoyen vide |
| Paiement | Wave sandbox actif | aucun | aucun |
| Paramètres (`idle_min`, `mdp_min`) | oui | non | non (valeurs par défaut du code) |
| Repère carte | oui | oui | oui, **sauf Joal** (aucun) |
| SMS (`sms_parametres`) | aucun | aucun | aucun |

## Points d'attention
| # | Constat | Action proposée |
|---|---|---|
| 1 | Essais qui expirent dans 2 à 3 jours ; aucun cron d'expiration ou de relance en prod (`saas_relances` est manuel) | Décider prolongation ou passage actif via l'interface SaaS (`saas_abo_maj`) |
| 2 | Le seul compte est `super_admin`, alors que `saas_creer_commune` crée un `admin_mairie` inactif : comptes posés à la main | Confirmer le choix de rôle |
| 3 | `is_super_admin()` exige actif + MFA (aal2), et des politiques `sa_no_insert/update/delete` lui interdisent d'écrire sur les tables métier (actes, arrêtés, budgets…) | Sans maire/agents, la commune ne peut rien saisir. Inviter les comptes métier |
| 4 | `fonctionnalites_plateforme` est **global** : `budget_local` et `etat_civil_registre` sont suspendus pour toutes les communes | Information (pas un manque propre aux 4 communes) |
| 5 | Organigramme de Diofior = spécifique à Diofior | Ne pas le copier ; chaque commune définit le sien |

## SQL proposé (non appliqué, additif, idempotent, jamais fimela ni diofior)
| Fichier | Effet |
|---|---|
| `supabase/proposed/20261128130000_p3_onboarding_communes_base.sql` | fiche `indicateurs` si absente ; `idle_min=60`, `mdp_min=12` sans écraser ; repère **approximatif** de Joal si aucun |
| `supabase/proposed/20261128130100_p3_onboarding_communes_catalogue.sql` | **Optionnel** : copie les 16 démarches actives de Fimela, créées **inactives** ; aucun tarif |
| `supabase/VERIFY_ONBOARDING_COMMUNES.sql` | Lecture seule : tableau des manques par commune, avant/après |

Non couvert par SQL (à faire par la commune ou par toi) : comptes agents (invitation Auth), couleur/blason/bandeau/population/contacts (interface Identité), tarifs, paiement (clés Wave/Orange), abonnement.

## Tests
- `tests/onboarding-communes.test.js` : garde-fous statiques (CI, sans base). Exécuté ici : OK.
- `tests/postgres/onboarding-communes-integration.sh` : 2 passages, fimela/diofior intacts, valeurs existantes non écrasées. **Non exécuté ici : aucun PostgreSQL disponible dans cet environnement.** À lancer sur PostgreSQL local ou jetable avant toute application.
