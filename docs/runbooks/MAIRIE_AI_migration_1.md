# MAIRIE AI — runbook migration 1 : modèle de portée du Lexicon

**Migrations :** `20261216090000_lexicon_variant_kind_inflected.sql` (valeur d'enum, fichier séparé), puis `20261216090100_lexicon_scope_model.sql`.
**Retour arrière :** `supabase/rollback/20261216090100_lexicon_scope_model.down.sql` (testé par `tests/postgres/lexicon-scope-integration.sh`).
**Projet :** `aiqegpijisspankpkwfj`.

**AVERTISSEMENT — ne pas rejouer en production.** Déjà appliquées (versions du journal : `20261216070029` et `20261216070125`). Ce runbook sert de référence et d'incident.

## Contenu
Portée `global`/`commune` des entrées, `commune_id` nullable avec contrôle de cohérence, `entry_kind`, `disambiguation_hint`, tables `lex_relations`, `lex_orthographic_rules`, `lex_localities` (16 localités de Fimela), `source_id` et `locality_id` sur les variantes.

## Règles
- Sauvegarde (PITR) confirmée avant toute application.
- Appliquer dans l'ordre, l'enum d'abord, en deux transactions distinctes. Jamais en parallèle.
- Ne rien supprimer à la main pour « revenir en arrière » : utiliser uniquement le fichier de retour arrière.

## Précontrôles (lecture seule)
```sql
select version from supabase_migrations.schema_migrations where name in ('lexicon_variant_kind_inflected','lexicon_scope_model');
select count(*) as entrees from public.lex_entries;
select count(*) as localites from public.lex_localities;   -- 0 avant, 16 après
```
Attendu avant : aucune ligne dans le journal pour ces deux noms.

## Postcontrôles (lecture seule) — état attendu
```sql
select
 (select count(*) from information_schema.columns where table_schema='public' and ((table_name='lex_entries' and column_name in ('scope','entry_kind')) or (table_name='lex_senses' and column_name='disambiguation_hint') or (table_name='lex_variants' and column_name in ('source_id','locality_id')))) as colonnes,                       -- 5
 (select count(*) from pg_class where relnamespace='public'::regnamespace and relname in ('lex_localities','lex_relations','lex_orthographic_rules') and relrowsecurity) as tables_rls,  -- 3
 (select count(*) from public.lex_localities l join public.communes c on c.id=l.commune_id where c.slug='fimela') as localites_fimela,  -- 16
 (select count(*) from pg_constraint where conname in ('lex_entries_scope_check','lex_entries_kind_check')) as controles;  -- 2
```
Constaté en production le 2026-12-16 : 5, 3 (4 avec `lex_arbitrations`, migration 2), 16, 2.

## Retour arrière
1. Le fichier **refuse** de s'exécuter si des données propres à la migration existent (entrée globale, relation, règle, alias de localité, variante `inflected`…). Aucune donnée n'est détruite.
2. Si refus : exporter ces données, décision du propriétaire, puis seulement relancer.
3. La valeur d'enum `inflected` ne peut pas être retirée ; elle reste inutilisée (sans effet).
4. Après retour arrière : rejouer les précontrôles et `npm test`.
5. Test de non-régression : `bash tests/postgres/lexicon-scope-integration.sh` (monte, descend, vérifie le refus avec données).

## Interdits
Ne pas relancer le dump `supabase/baseline/lexicon_v1_as_deployed.sql` (documentaire uniquement).
