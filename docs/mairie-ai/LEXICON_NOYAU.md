# MAIRIE LEXICON — noyau de compréhension (mode observation)

Emplacement : `supabase/functions/_shared/mairie-ai/`. Aucune migration, rien de visible pour le citoyen.

```js
import { analyze } from "../_shared/mairie-ai/nlu/engine.mjs";
const r = analyze(message); // language, issue, intent, candidates, question, localites, termes
```

## Règles
- Wolof du dictionnaire **non validé** : compréhension seulement, jamais affiché comme réponse (`automatic_reply_allowed: false`).
- Seuils `THRESHOLDS` non calibrés.
- `analyze` ne journalise rien. Ne pas journaliser le texte brut côté appelant.
- `candidates[].besoin` et `question` sont en français.

## Observation dans `assistant-chat`
- Secret `CHAT_LEXIQUE=observation` pour activer, le retirer pour désactiver.
- Une ligne par question : issue, langue, intention, version. Aucun texte.

## Avant d'utiliser le résultat dans les réponses
1. Faire valider le wolof par deux locuteurs, puis constituer un jeu d'évaluation réel.
2. Remplacer les termes candidats par ceux publiés dans `lex_lookup`.
3. Unifier les identifiants d'intention du jeu d'évaluation V12 (`residence_certificate`, `land_issue`, `building_permit`, `local_tax`, `complaint`, `clarification`) avec le catalogue.
