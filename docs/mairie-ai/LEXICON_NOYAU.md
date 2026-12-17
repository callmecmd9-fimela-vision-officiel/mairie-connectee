# MAIRIE LEXICON — noyau de compréhension (mode observation)

Emplacement : `supabase/functions/_shared/mairie-ai/`. Aucun fichier existant modifié, aucune migration, rien de visible pour le citoyen.

```js
import { analyze } from "../_shared/mairie-ai/nlu/engine.mjs";
const r = analyze(message); // language, issue, intent, candidates, question, localites, termes
```

## Règles
- Wolof du dictionnaire **non validé** : compréhension seulement, jamais affiché comme réponse (`automatic_reply_allowed: false`).
- Seuils `THRESHOLDS` non calibrés.
- `analyze` ne journalise rien. Ne pas journaliser le texte brut côté appelant.
- `candidates[].besoin` et `question` sont en français.

## Avant branchement sur `assistant-chat`
1. Récupérer le dépôt à jour contenant `assistant-chat` et les tables `lex_*`.
2. Unifier les identifiants d'intention : le jeu d'évaluation V12 utilise `residence_certificate`, `land_issue`, `building_permit`, `local_tax`, `complaint`, `clarification`, absents du catalogue.
3. Faire valider le wolof par deux locuteurs, puis constituer un jeu d'évaluation réel.
4. Appeler `analyze` en observation, sans changer la réponse.
