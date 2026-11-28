# Migrations en attente

Dans l'éditeur SQL de Supabase : sauvegarder la base, exécuter le fichier 1 ENTIER (jamais une sélection), puis le fichier 2 si le fichier 1 réussit.
Les lancer à une heure creuse. Ces fichiers ne créent pas d'entrée dans l'historique des migrations Supabase : noter la date dans PRODUCTION_VERSION_MAP.md.
Les fichiers 1 et 2 n'ont pas été testés tels quels.

Exclues, décision requise :

- 20261211000100 conformité : purge quotidienne automatique (anonymisation, suppressions) et suppression de compte irréversible ; durées à faire valider.
- 20261211000600 comptable : modifie les rôles et l'encaissement ; décider d'abord qui peut encaisser.
