# MAIRIE LEXICON — guide de validation (français)

Public : validateurs, arbitres et gestionnaires du lexique. Version 1 — à faire relire par un locuteur avant diffusion.
Le guide en wolof (`guide-validation.wo.md`) n'est **pas** rédigé ici : il doit l'être par un locuteur validé.

## 1. Qui peut faire quoi

| Rôle         | Peut                                                                                                                     |
| ------------ | ------------------------------------------------------------------------------------------------------------------------ |
| Contributeur | Créer et modifier ses brouillons, les soumettre. Ne valide jamais sa propre proposition.                                 |
| Validateur   | Approuver, rejeter ou demander des modifications — **dans sa langue de compétence**, avec double authentification (MFA). |
| Arbitre      | Trancher quand une proposition est rejetée. Ne remplace jamais l'une des deux approbations.                              |
| Gestionnaire | Publier une proposition qui a ses deux approbations.                                                                     |

## 2. Le circuit

Brouillon → soumis → en relecture → **1ʳᵉ approbation** → **2ᵉ approbation** (autre personne) → publié.

- **Demande de modification** : retour au brouillon, nouveau tour. Les décisions précédentes restent visibles et ne changent pas.
- **Rejet** : la proposition passe en arbitrage.
- **Publication** : bouton visible seulement si le serveur compte au moins 2 approbations de validateurs différents. Le serveur reste l'autorité.

## 3. Avant d'approuver, vérifier

1. Orthographe conforme aux règles approuvées (voir onglet « Règles orthographiques »). Ne pas « corriger » une graphie locale : en faire une variante rattachée à sa localité.
2. Sens : la définition est claire et l'aide à la désambiguïsation renseignée si le mot a plusieurs sens.
3. Source : au moins une source citée (personne, document, enregistrement).
4. Portée : _global_ (fonds partagé) seulement si le mot est vraiment général ; sinon _commune_.
5. Aucune donnée personnelle dans les exemples.

## 4. Quand rejeter, quand demander une modification

- **Demande de modification** : erreur réparable (accent, définition floue, source manquante).
- **Rejet** : contenu inexact, inapproprié, ou doublon sans valeur ajoutée. Toujours écrire le motif.

## 5. Ce qui est interdit

S'auto-approuver · valider hors de sa langue de compétence · publier à deux comptes d'une même personne · modifier un contenu publié sans passer par `lex_correct`.

## 6. Et après la publication

Le contenu publié alimente l'index de recherche (`lex_lookup`) : exact, sans accents, puis tolérance aux fautes de frappe. Une correction crée un nouveau brouillon ; l'ancienne version reste consultable.
