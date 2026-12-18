# MAIRIE AI Phase D1 — migration `20261218090000_kb_articles.sql`

Crée la base de connaissances communale : `kb_articles`, `kb_versions`, `kb_validations`, 5 RPC du cycle éditorial et `kb_search`. Tables vides, rien ne lit encore `kb_*` côté citoyen.

## Avant
- `select count(*) from information_schema.tables where table_schema='public' and table_name like 'kb\_%';` doit donner 0.
- Extensions `pg_trgm` et `unaccent` dans le schéma `extensions` (déjà en place).

## Règles
- Écriture uniquement par RPC (`kb_save_draft`, `kb_submit`, `kb_validate`, `kb_publish`, `kb_archive`), réservées à `admin_mairie` et `maire` actifs, non anonymes, de leur commune.
- Publication : la version doit être approuvée par une autre personne que l'auteur. Une version non brouillon est figée.
- `kb_search` : service_role uniquement ; fiches publiées, de la commune demandée, dans leur période de validité, 5 au plus.
- Publication wolof/sérère refusée tant que la validation linguistique n'est pas câblée.
- Note : aucun profil `admin_mairie` n'existe aujourd'hui en production ; seul `maire` peut donc écrire et valider (deux maires distincts ou un `admin_mairie` à créer pour le circuit à deux personnes).

## Après
- 6 fonctions `kb_*` publiques et 3 fonctions `private.kb_*` ; RLS activée sur les 3 tables ; `anon` sans accès.
- `select * from public.kb_search(...)` refusé à `authenticated`.

## Retour arrière
`supabase/rollback/20261218090000_kb_articles.down.sql` : refusé automatiquement s'il existe des fiches.
