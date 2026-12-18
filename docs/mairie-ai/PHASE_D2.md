# MAIRIE AI — Phase D2 : faits, composition, fournisseurs

Aucun changement visible : `assistant-chat` n'est pas modifié (D3). Ces modules ne sont pas encore appelés.

## Faits (`retrieval/kb.mjs`)
Sources, dans cet ordre : `demarches` (frais, délai, pièces), `tarifs_demarches`, `indicateurs` (horaires, contact), puis `kb_search` (fiches publiées). Toujours filtrées par commune. Une valeur vide n'est jamais un fait. Une source en panne n'empêche pas les autres.

## Composition (`answer/compose.mjs`)
Gabarits fixes (`tarif`, `delai`, `pieces`, `horaires`, `contact`, `clarification`, `kb`, `indisponible`), sans chiffre : la valeur est copiée de la source.
- Niveau A : source officielle. Niveau B : fiche validée de la commune. Niveau C : aucune source fiable (jamais de chiffre).
- Question vague, ou démarche non identifiée : clarification. Valeur absente ou sources divergentes : « information non disponible, contactez l'accueil ».
- Dernier filet : `numeric-guard` vérifie que chaque montant, délai ou horaire de la réponse figure dans les sources.

## Fournisseurs (`providers/`)
Claude, Cloudflare Workers AI (repli), embeddings (non branchés), voix (stubs, Phase F). Mêmes règles de choix que `index.ts` (`CHAT_FOURNISSEUR`, clés). Les erreurs ne contiennent jamais la réponse du fournisseur ni un secret.

## État des données (2026-12-18)
En production, `frais`, `delai` et `pieces` des démarches sont vides ; seuls les tarifs et les horaires sont renseignés. Tant que les mairies ne les saisissent pas, beaucoup de réponses seront de niveau C. À renseigner par le propriétaire métier.

## Écarts assumés
- Pas de dossier `observability/` : il n'est pas dans le Cahier §11.5 ; les métriques restent dans `nlu/metrics.mjs`.
- Modèle d'embedding Cloudflare à vérifier (TODO dans le fichier) ; non utilisé avant la Phase F.
