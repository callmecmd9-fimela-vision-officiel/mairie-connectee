# SunuTaxe — module optionnel (collecte terrain des taxes sur commerces)

**Offre** : option d'abonnement à **forfait fixe** (jamais de pourcentage sur les taxes). Activation par commune par l'équipe plateforme :
`select public.saas_module_set('<id commune>', 'sunutaxe', true);` (compte plateforme + MFA). Ajouter aussi la ligne « SunuTaxe;prix » dans les options de l'abonnement pour la facturation.

## Ce qui est repris du concept d'origine, et ce qui change
- Repris : commerces géolocalisés, échéances, encaissement par l'agent, reçu numéroté avec QR vérifiable, annulation contrôlée, versement des espèces.
- Changé : plus de schéma/comptes séparés (réutilise `communes`, `profiles`, `taxes_locales`, `regisseurs`, journal de régie) ; plus de commission de 5 % ; plus de serveur Node (webhook Wave : à brancher plus tard sur `paiement-webhook`).

## Règles de sécurité et de conformité
- Sans module activé : toutes les RPC `st_*` refusent, les tables sont invisibles (RLS).
- Espèces : seulement par un **régisseur nommé actif**, plafond de la régie respecté. Sinon : **n° de quittance du Trésor** obligatoire (la commune ne détient pas l'argent).
- Encaissement idempotent (clé client), double règlement impossible, n° de quittance du Trésor unique.
- Annulation : demandée par l'agent, **validée par une autre personne** (maire, adjoint, comptable, admin) ; impossible après versement.
- Versement des espèces : par une autre personne que l'encaisseur ; journal de régie.
- Reçus non modifiables ni supprimables. Vérification publique `/sunutaxe.html?v=<code 16 hex>` : renvoie seulement n°, montant, mode, commune, date, statut (aucun nom de commerçant), limitée en débit.

## À faire avant la vente
Avis du juriste (note juridique d'origine), arrêté de création de la régie, phase 2 : paiement mobile (webhook), relances SMS, carte des commerces, lien dans le menu mairie, bouton d'activation dans l'espace SaaS.
