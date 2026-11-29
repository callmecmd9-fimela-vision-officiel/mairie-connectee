# Régie de recettes (P4) — conception et état (28/11/2026)

Migration **proposée, non appliquée** : `supabase/proposed/20261128131000_p4_regie_recettes.sql`. Aucun PostgreSQL disponible lors de la rédaction : le test d'intégration `tests/postgres/regie-recettes-integration.sh` est **à exécuter sur PostgreSQL local ou jetable** avant toute application.

## Circuit
| Étape | Acteur | Fonction | Effet |
|---|---|---|---|
| Nomination | maire | `regie_nommer(agent, plafond, référence)` | agent au rôle `finances` de la commune, plafond d'encaisse, un seul mandat actif par agent |
| Encaissement | régisseur | `encaisser_especes(demande, montant)` | refus si plafond dépassé ; reçu `RE-AAAA-NNNNNN` ; appelle `encaisser_demande` (quittance inchangée, `ref_recu` = n° du reçu) |
| Versement | régisseur | `regie_declarer_versement()` | bordereau `VR-AAAA-NNNNNN` regroupant tous les reçus non versés |
| Confirmation | comptable | `regie_confirmer_versement(id, référence)` | référence du récépissé obligatoire ; l'encaisse détenue baisse **à la confirmation seulement** |
| Mandat | maire | `regie_modifier`, `regie_definir_obligatoire` | plafond / activation (désactivation refusée si encaisse > 0) ; option « régie obligatoire » |

## Liens avec l'existant
| Existant | Lien | Modifié ? |
|---|---|---|
| `encaisser_demande(uuid,numeric,text,text)` | appelée par `encaisser_especes` | non |
| `rapprochements_caisse` | vue `v_regie_jour` (espèces de régie du jour, même fuseau UTC) affichée à côté du rapprochement | non |
| `paiements_taxes` | un seul ajout : trigger `ptx_regie_garde` (insertion `guichet` + `paye` refusée hors RPC **si** `regie_obligatoire` = true) | trigger ajouté |
| `audit_log` | `private.audit()` sur régisseurs, reçus, versements | non |
| `compteurs` | numérotation, dans la même transaction que l'encaissement (aucun trou) | lignes ajoutées |

Journal : `regie_journal` (append-only, lecture maire et comptable) : nomination, modification, encaissement, versement déclaré / confirmé, obligation. Les refus de plafond ne sont pas journalisés (transaction annulée).

## Comportement par défaut
Sans régisseur nommé et sans `regie_obligatoire`, **rien ne change** pour Fimela : `guichet.js` reste sur `encaisser_demande`. L'interface tolère l'absence de migration (listes vides, pas d'erreur globale).

## Limites connues (à traiter dans un lot suivant)
| # | Limite |
|---|---|
| 1 | `regie_obligatoire` ne bloque que l'**insertion** d'un paiement guichet. Restent ouverts : `valider_paiement_especes` (taxes.js, mise à jour d'un paiement existant) et `encaisser_demande(p_demande)` à 1 argument (paiements-demandes.js) si elle insère `guichet` : ce dernier chemin est bloqué, donc à adapter avant d'activer l'obligation |
| 2 | Le régisseur doit avoir le rôle `finances` (contrainte actuelle de `encaisser_demande`) |
| 3 | Un seul plafond (encaisse détenue). Pas de plafond par opération ni de périodicité imposée de versement |
| 4 | Pas de reçu imprimable propre : le n° de reçu figure dans le message et dans `ref_recu` de la quittance |
| 5 | Les tables de la régie ne sont ni supprimables ni modifiables : supprimer une commune ayant un historique de régie sera refusé (décision explicite à prévoir) |
| 6 | Le panneau maire affiche l'identifiant abrégé du régisseur (pas son nom) |

## À faire valider par le comptable public de la commune (rien d'affirmé ici)
Acte et formalités de nomination d'un régisseur, montant et nature du plafond d'encaisse, périodicité et forme des versements, contenu obligatoire du reçu et du bordereau, cautionnement éventuel, contrôle et vérification de caisse, articulation avec le compte de gestion.

## Mise en production (après accord)
1. Test PostgreSQL local (`regie-recettes-integration.sh`). 2. Migration. 3. `guichet.js` + `rapprochement.js`. 4. Maire : nommer le régisseur. 5. Plus tard seulement : « Rendre la régie obligatoire ».
