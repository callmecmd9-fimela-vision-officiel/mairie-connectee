# Lot 14 — Démarrer une demande par WhatsApp

**Parcours.** Menu « Démarrer une demande » → liste des démarches actives de la commune (8 par page) → fiche (pièces, délai, frais) → nom complet → description (5 à 500 caractères) → récapitulatif → Confirmer → numéro de suivi FIM-AAAA-NNNNNN + offre « Me prévenir ».

**Identité et sécurité.**
- Pas de compte citoyen sur WhatsApp : la demande est rattachée au numéro (colonne `telephone`, 9 derniers chiffres), la même clé qu'`assistant_suivi`. Seul ce numéro peut la suivre.
- Sans numéro (identifiant WhatsApp seul) : refus avant toute action.
- 3 RPC `SECURITY DEFINER`, `search_path` vide, exécutables par `service_role` uniquement (testé : aucun droit pour anon, authenticated, public).
- Validation côté base (nom, message, démarche active de la commune, type autorisé), plafond 5 demandes/heure/numéro (+ 8 tentatives/heure côté webhook), anti-doublon 15 minutes.
- Brouillon (nom, texte) effacé à la fin du parcours, à « menu », et toutes les heures après expiration de la session.
- `citoyen_id` et `contact` restent vides : aucun SMS automatique n'est envoyé à ce numéro.

**Limites connues.** Pas de pièces jointes par WhatsApp (à apporter en mairie). Le tarif suit la règle existante (tarifs_demarches via le titre de la démarche). Les paiements restent un lot à part (Taxes et paiement).
