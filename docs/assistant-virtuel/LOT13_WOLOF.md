# Lot 13 — Français et wolof

**Fonctionnement.** Au premier contact (si le wolof est activé pour la commune), le citoyen reçoit deux boutons Français / Wolof, puis le menu en français. Il change ensuite de langue en écrivant « wolof », « français » ou « langue ». La langue est mémorisée dans la conversation (colonne `langue`).

**Sécurité / conformité.**
- `assistant_configs.wolof_actif` est faux par défaut : aucun texte wolof n'est envoyé tant que la mairie ne l'a pas activé.
- Les textes wolof de `_shared/assistant-i18n.ts` (objet `WO`) ont été validés par le propriétaire le 2026-12-06 ; une relecture par un second locuteur reste recommandée. Toute nouvelle phrase doit être validée avant publication. Les mots déjà validés (js/i18n.js) : « Dellu », « Menu bu mag bi ».
- Consentement et STOP : texte wolof + texte français (le français fait foi).
- Aucune donnée nouvelle sensible : seule la langue (fr/wo) est stockée, dans la conversation (purgée comme le reste).
- Colonnes wolof modifiables par les gestionnaires uniquement (RLS existante + droits de colonnes) ; `anon` n'a aucun droit.

**Pour activer.** Onglet Assistant > Wolof > « Activer le wolof pour cette commune » (désactivé par défaut, commune par commune).
