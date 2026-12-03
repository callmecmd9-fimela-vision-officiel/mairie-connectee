# Branchement aux outils de l'État

## Où en est le produit
Le produit est **prêt à se brancher, mais n'échange rien** : l'État n'a pas publié d'interface (API) pour les mairies. Aujourd'hui :
- **État civil** : le citoyen demande l'acte en ligne, la mairie traite la demande, le citoyen **retire l'acte à la mairie**. Rien n'est délivré en ligne.
- **Recettes** : la mairie encaisse et émet ses quittances ; aucune donnée n'est envoyée au Trésor.
- **Export** : le maire et les finances peuvent télécharger un CSV neutre des recettes encaissées et des marchés (Fiscalité locale > Export). Ce n'est pas le format OBFILOC, qui n'est pas publié.

Le Super Admin dispose d'un panneau « Branchement aux outils de l'État » (table `connecteurs_etat`, 4 lignes). Chaque outil est **« En attente de l'État »** tant que la plateforme ne l'a pas marqué « disponible » avec une référence officielle (lien ou texte, date de mise en ligne). Chaque changement est inscrit au journal d'audit.

| Code | Outil | Responsable | Branchement prévu |
| --- | --- | --- | --- |
| `lgec` | LGEC, registre national d'état civil | ANEC | Alimenter le registre depuis les demandes traitées |
| `sama_etat_civil` | Sama état civil, demandes d'actes en ligne | ANEC | Recevoir les demandes de la plateforme publique et lui renvoyer leur statut |
| `comcom` | ComCom, recouvrement des taxes locales | Trésor, ADM (PACASEN) | Importer rôles et émissions, exporter les encaissements |
| `obfiloc` | OBFILOC, observatoire des finances locales | Trésor | Exporter budget et recettes dans le format demandé |

## Ce qu'il faut obtenir de l'État avant de coder un échange
1. La **spécification de l'interface** (format, champs, authentification, environnement de test) pour chaque outil.
2. Le **cadre juridique** : convention ou agrément exigé d'un éditeur privé, notamment auprès de l'ANEC pour l'état civil.
3. La **liste des mairies ouvertes** (phases pilotes) pour activer commune par commune.

## Règles de construction quand les interfaces seront publiées
- Un **adaptateur par outil**, dans une Edge Function dédiée, activable **par mairie** ; interrupteur général dans ce panneau.
- Les échanges passent par une **file d'envoi avec reprises** ; un échec d'envoi ne bloque jamais le travail de l'agent.
- On n'envoie que les champs exigés par la spécification ; aucun secret ni donnée personnelle dans les journaux.
- Chaque envoi est inscrit au journal d'audit de la mairie.
- Le retrait de l'acte à la mairie reste possible tant que la mairie n'a pas basculé.
