# MAIRIE AI — Phase C : noyau et observation

## Interrupteur par commune
Secret `CHAT_LEXIQUE_COMMUNES` (slugs séparés par des virgules). Absent ou vide : mode `legacy` partout (Fimela comprise). Une commune listée passe en `v2` : observation seulement.

- La réponse au citoyen reste celle de `legacy`, inchangée.
- Une ligne est écrite dans `ai_turn_metrics` : intention, langue, confiance, issue, latence, fournisseur. Jamais de texte, de localité ni d'identifiant.
- Une erreur d'écriture ne bloque jamais la réponse.

Activer (PowerShell, seulement après décision) : `npx supabase@latest secrets set CHAT_LEXIQUE_COMMUNES="fimela"`
Désactiver : `npx supabase@latest secrets unset CHAT_LEXIQUE_COMMUNES`
Redéployer `assistant-chat` après fusion pour que le code soit pris en compte.

## Modules (`supabase/functions/_shared/mairie-ai/`)
`nlu/{language,intent,entities}` (exposent `engine`), `nlu/mode`, `nlu/metrics`, `dialogue/{slots,session}`, `retrieval/{lexicon,kb}`, `answer/numeric-guard`.
Purs, sans réseau ni secret, sauf l'écriture de métrique reçue en paramètre.

## Limites connues
- Seuils NLU non calibrés ; wolof non validé : jamais de réponse automatique.
- `retrieval/kb` vide jusqu'à la Phase D ; la garde numérique n'est pas encore branchée aux réponses.
- Seules les réponses réussies écrivent une métrique (les erreurs viennent en Phase D).
- Rétention de `ai_turn_metrics` : à décider.
