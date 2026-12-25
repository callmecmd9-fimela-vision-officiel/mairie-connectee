# Conformité communale au 25/12/2026

Établi à partir de sources en ligne (presse, ANEC, Library of Congress). Les textes au Journal officiel n’ont pas été lus : à faire confirmer par un juriste.

## Matrice

| Sujet | Situation | Dans l’application | Action |
|---|---|---|---|
| Mandat des élus | Fin légale le 23/01/2027 ; élections annoncées en 2027, date non fixée ; aucune loi de prorogation trouvée | Échéances et dossier de passation | Surveiller le JO |
| Loi 2026-20 (sécurité numérique) | En vigueur ; données publiques en principe au Sénégal | Production à Francfort | Avis juridique, dérogation ou migration (HEBERGEMENT.md) |
| Loi 2008-12 (données personnelles) | Toujours applicable | Page confidentialité, registre | Formalités CDP par commune |
| Nouveau CGI (projet de loi 45/2026) | Pas en vigueur ; examen prévu le 28/12/2026 | Module fiscalité | Ne changer aucun taux avant publication |
| Code du travail (loi 2026-18) | Publié en septembre 2026 | Personnel, congés, paie | Vérifier pour les contractuels ; la fonction publique locale a son propre statut |
| Déclaration de naissance | Code de la famille : un mois franc ; la FAQ de l’ANEC mentionne aussi 45 jours | Délai réglable, 30 j proposés | Faire confirmer par l’officier d’état civil |
| Droit d’accès aux budgets, comptes et délibérations (CGCT) | Ouvert à tout habitant ou contribuable | Transparence citoyenne, activée par le maire | Vérifier que chaque commune l’a activée |

## Incident de sécurité : conduite à tenir

La loi 2026-20 demande de signaler sans délai les incidents graves à l’Autorité nationale de cybersécurité et à l’autorité sectorielle ; pour les infrastructures critiques, les informations disponibles sont transmises sous 24 h. Elle prévoit aussi un responsable de la sécurité, des plans de continuité et de reprise, des audits et la conservation des journaux réseau au moins six mois. Le champ exact de chaque obligation est à confirmer pour les communes et pour l’éditeur.

1. Noter l’heure de détection et la personne qui a détecté.
2. Contenir : suspendre les comptes touchés, renouveler les clés.
3. Conserver les journaux avant qu’ils n’expirent (vérifier la durée de rétention Supabase et Cloudflare).
4. Prévenir la commune, puis l’Autorité ; la CDP si des données personnelles sont touchées.
5. Consigner : faits, données et communes concernées, mesures, heures d’envoi.

À désigner : responsable sécurité : ______ ; suppléant : ______ ; contact Autorité : ______.

## État civil : logiciels non certifiés

Le 18/11/2025, le ministre chargé des Collectivités territoriales a demandé aux communes de cesser d’utiliser des logiciels privés non certifiés ; l’ANEC présente NEKKAL comme le seul outil reconnu (APS, Osiris). Le module « Registre » n’est pas homologué : un avertissement figure à l’écran et sur les copies. La saisie est suspendue en production (interrupteur `etat_civil_registre`, vérifié le 25/12/2026) ; ne la réactiver qu’après agrément de l’ANEC.

## À surveiller (rien à coder avant publication)

- Statut des officiers d’état civil : en préparation, texte non publié.
- OBFILOC : aucune interface publiée ; conserver l’export CSV neutre.
- Acte IV : non adopté ; ne pas figer la liste des compétences dans le code.
- Loi 2008-12 : révision annoncée ; la loi actuelle s’applique.

## Sécurité : reste à faire (alertes Supabase du 25/12/2026)

- Activer la protection contre les mots de passe compromis (tableau de bord, Authentication).
- Fonctions appelables sans connexion : 28 relues le 25/12/2026, deux durcies (migration 20261225115713). Fonctions réservées aux comptes connectés : passe du 25/12/2026 sur les contrôles d’identité et de rôle (lecture seule) ; aucune fonction sensible sans contrôle trouvée parmi celles examinées. La logique de cloisonnement entre communes n’a pas été relue fonction par fonction.
- Régie de recettes : un compte « finances » ne vaut pas nomination d’un régisseur ; vérifier l’arrêté de régie (avec plafond d’encaisse) et la nomination dans chaque commune.
