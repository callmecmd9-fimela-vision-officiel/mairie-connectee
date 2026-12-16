# MAIRIE AI — jeu de test verrouillé (protocole)

But : mesurer la compréhension de l'assistant sur des phrases **qu'il n'a jamais servi à régler**.

## Règles

- Phrases **rédigées par des locuteurs** (wolof, sérère, français, mélange). Claude n'écrit aucune phrase wolof ou sérère.
- Chaque phrase : langue, intention attendue (`expected_intent`), texte, `split = 'test'`.
- Table : `ai_eval_utterances`. Depuis la migration `20261217020000_ai_eval_test_split_lock`, une phrase `test` ne peut plus être **modifiée, supprimée, ni basculée** vers `dev`. Seule une migration explicite retire le verrou.
- Les phrases `dev` servent au réglage ; elles ne sont jamais promues en `test`.
- Aucune donnée personnelle (nom, téléphone, adresse) dans les phrases.

## Quantité minimale proposée (à valider par le propriétaire)

| Langue                 | Phrases test                                           |
| ---------------------- | ------------------------------------------------------ |
| Wolof                  | 50                                                     |
| Français               | 30                                                     |
| Mélange wolof–français | 30                                                     |
| Sérère                 | à décider (variété et orthographe non encore validées) |

## Intentions à couvrir

Tarif · délai · pièces à fournir · horaires · contact · clarification (liste réelle : table `ai_intents`).

## Mode d'emploi

1. Le locuteur remplit un tableau (langue, intention, phrase) — modèle fourni sur demande.
2. Import par le service uniquement, une seule fois, avec accord du propriétaire.
3. Le jeu n'est jamais ré-ouvert après la première mesure.
