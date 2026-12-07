# Lot 15 — Consultation des taxes (lecture seule)

**Parcours.** Menu « Mes taxes à payer » → liste des taxes émises ou en attente de paiement pour le numéro WhatsApp (jusqu'à 10 lignes) + total + renvoi à la mairie pour payer.

**Sécurité.**
- Preuve de propriété : 9 derniers chiffres du numéro WhatsApp = numéro déclaré du contribuable, dans la même commune.
- Aucune donnée d'identité (nom, adresse, référence d'avis) n'est renvoyée : libellé, année, montant, statut seulement.
- Numéro inconnu et « aucune taxe » : même réponse, le registre ne peut pas être sondé.
- 20 consultations par heure et par numéro (erreur 54000), fonction réservée à `service_role`.
- Sans numéro (identifiant WhatsApp seul) : refus.

**Limite à connaître.** Une personne qui contrôle la ligne (échange de SIM) peut consulter les taxes de ce numéro ; les montants sont peu sensibles et rien ne permet de payer ou de modifier.

**Wolof.** Les nouvelles phrases (clés `tax_*` de `_shared/assistant-i18n.ts`) n'ont pas de version wolof : le français est utilisé tant qu'elles ne sont pas fournies et validées.

**Suite.** Le paiement (Wave / Orange Money) reste un lot à part : il demande les clés de l'opérateur de chaque mairie.
