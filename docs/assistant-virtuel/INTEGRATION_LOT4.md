# Assistant virtuel - Lot 4 (interface)

Prérequis : lot 3 appliqué (la fonction `assistant-admin` doit renvoyer `echecs_24h`).

1. Remplacer `js/assistant.js` par la version de ce lot.
2. Ajouter `20261205092356_assistant_menu_code_reserve.sql` dans `pendingFiles` et `PRODUCTION_VERSION_MAP.md`, puis `supabase db push`.
   (Échoue si une entrée de menu utilise déjà le code « 0 » : la renommer avant.)
3. Facultatif : styles pour `.asst-hint` (texte d'aide) et `.asst-err` (bandeau d'alerte).

## Ce qui change dans l'onglet Assistant
- Bandeau d'alerte (role="alert") quand des messages citoyens sont restés sans réponse sur 24 h.
- Menu affiché en arborescence ; sélecteur « Emplacement » pour créer des sous-menus (le bouton Retour du lot 3 devient utilisable).
- Garde-fous : code « 0 » refusé (réservé au Retour), limites WhatsApp (10 entrées au menu principal, 9 par sous-menu), suppression d'une rubrique refusée tant qu'elle a des sous-entrées.

## Vérification
Syntaxe validée, et rendu testé avec jsdom sur un client Supabase simulé (bandeau, arborescence, sélecteur). Non testé sur un vrai navigateur ni avec votre base.
