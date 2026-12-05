# Lot 11 : prise de rendez-vous par WhatsApp

## Parcours du citoyen
Menu « Rendez-vous » → service → jour (7 jours libres au plus, dans les 21 prochains jours) → heure (9 créneaux au plus) → nom → objet → récapitulatif → **Confirmer**.
La demande est créée « en attente » : la mairie la confirme ensuite, comme pour le portail citoyen. « Mes rendez-vous » liste les 3 prochains rendez-vous du numéro et permet d'en annuler un.
Écrire « menu » ou « 0 » à tout moment abandonne le parcours.

## Sécurité
- Les RPC citoyennes existantes exigent une session citoyen ; le webhook n'en a pas. Cinq RPC **réservées au serveur** (service_role) ont été ajoutées : `assistant_rdv_dates`, `assistant_rdv_heures`, `assistant_rdv_creer`, `assistant_rdv_liste`, `assistant_rdv_annuler`. `anon` et `authenticated` n'ont aucun droit dessus.
- Mêmes contrôles que `creer_rdv` : commune ouverte, date dans les 90 jours, créneau du planning, créneau non confirmé pour quelqu'un d'autre, 3 demandes en attente au plus (ici par numéro de téléphone).
- Le rendez-vous est rattaché au **numéro WhatsApp vérifié par Meta**. Sans numéro (identifiant BSUID seul), le parcours est refusé : la mairie ne pourrait pas joindre la personne ni vérifier qui annule.
- Liste et annulation ne fonctionnent que pour le numéro qui a créé le rendez-vous.
- Chaque réponse n'est valable que dans son étape (un identifiant rejoué d'une autre étape est ignoré) ; services et dates sont validés avant tout appel base.
- 5 tentatives de création par heure et par contact.
- Données : nom et objet restent dans le brouillon de conversation le temps du parcours, effacés à la fin ; un nettoyage horaire (`assistant_purge_brouillons`) efface ceux d'une session expirée. Le récapitulatif indique la finalité.

## Mise en service
1. Migrations `20261205190000` et `20261205190100` (déjà appliquées en production).
2. Redéployer `whatsapp-assistant` (`--no-verify-jwt`).
3. Pour chaque commune : planning de rendez-vous actif (onglet Rendez-vous de la mairie), puis ajouter dans l'onglet Assistant une ligne de menu d'action « Prise de rendez-vous ».

## Limites connues
- La confirmation du rendez-vous par la mairie ne prévient pas encore le citoyen sur WhatsApp (le déclencheur d'alerte porte sur `demandes`, pas sur `rdv_demandes`) : lot suivant.
- Un rendez-vous demandé ne bloque pas le créneau avant confirmation (comportement du portail) : deux personnes peuvent demander le même créneau, la mairie en confirme une.
- Libellés et messages en français ; la version wolof est le lot suivant.
