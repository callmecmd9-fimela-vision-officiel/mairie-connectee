# Migrations en attente

> **Relevé du 2026-12-25 : notes ci-dessous dépassées, ne rien lancer sans revérifier.** La conformité et le rôle comptable figurent dans l'historique de production. La tâche `purge-conservation` est active (chaque jour à 03 h 45) : demandes closes anonymisées après 60 mois, notifications citoyennes supprimées après 12 mois, consentements après 60 mois. Ces durées restent à confirmer.

Dans l'éditeur SQL de Supabase : sauvegarder la base, exécuter le fichier 1 ENTIER (jamais une sélection), puis le fichier 2 si le fichier 1 réussit.
Les lancer à une heure creuse. Ces fichiers ne créent pas d'entrée dans l'historique des migrations Supabase : noter la date dans PRODUCTION_VERSION_MAP.md.
Les fichiers 1 et 2 n'ont pas été testés tels quels.

Exclues, décision requise :
- 20261211000100 conformité : purge quotidienne automatique (anonymisation, suppressions) et suppression de compte irréversible ; durées à faire valider.
- 20261211000600 comptable : modifie les rôles et l'encaissement ; décider d'abord qui peut encaisser.
