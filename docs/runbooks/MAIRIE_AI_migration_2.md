# MAIRIE AI — runbook migration 2 : circuit de gouvernance du Lexicon

**Migration :** `20261217000000_lexicon_governance_circuit.sql` (version du journal : `20261216102800`).
**Retour arrière :** `supabase/rollback/20261217000000_lexicon_governance_circuit.down.sql` (testé par `tests/postgres/lexicon-governance-integration.sh`).
**Dépend de :** migration 1 (`MAIRIE_AI_migration_1.md`).

**AVERTISSEMENT — ne pas rejouer en production.** Déjà appliquée. Référence et incident uniquement.

## Contenu
Plus aucune écriture éditoriale directe (failles F1 à F6) : le client crée et modifie ses **brouillons** ; tout le reste passe par `lex_submit`, `lex_review`, `lex_arbitrate`, `lex_publish`, `lex_withdraw`, `lex_correct`. Table `lex_arbitrations`, langues de compétence des validateurs, MFA exigé, double validation par deux locuteurs distincts.

## Règles
- Sauvegarde (PITR) confirmée avant toute application ; aucune saisie lexicale en cours.
- Appliquer après la migration 1, jamais en parallèle.
- Retour arrière uniquement via le fichier prévu. Ne jamais supprimer à la main fonctions, policies ou triggers.

## Précontrôles (lecture seule)
```sql
select version from supabase_migrations.schema_migrations where name='lexicon_governance_circuit';  -- vide avant
select count(*) from public.lex_contributions where status <> 'draft';                               -- doit être 0 pour pouvoir revenir en arrière
select count(*) from public.lex_entries;
```

## Postcontrôles (lecture seule) — état attendu
```sql
select
 (select count(*) from pg_proc where pronamespace='public'::regnamespace and proname in ('lex_submit','lex_review','lex_arbitrate','lex_publish','lex_withdraw','lex_correct')) as fonctions,  -- 6
 (select count(*) from pg_class where relnamespace='public'::regnamespace and relname='lex_arbitrations' and relrowsecurity) as arbitrages_rls,  -- 1
 has_column_privilege('authenticated','public.lex_entries','status','UPDATE') as maj_statut_client,   -- false
 has_function_privilege('anon','public.lex_publish(uuid)','EXECUTE') as anon_publie;                  -- false
```
Constaté en production le 2026-12-16 : 6, 1, false, false.

## Retour arrière
1. Le fichier **refuse** dès que le circuit a servi (contribution non brouillon, arbitrage, révision > 1, langue de compétence renseignée, retrait). Aucune donnée n'est détruite.
2. S'il passe : il supprime les 6 fonctions de circuit et rétablit les autorisations d'avant, **y compris les failles F1 à F6**. Ne l'utiliser qu'en incident, et suspendre la saisie dès l'exécution.
3. Après retour arrière : rejouer les précontrôles, vérifier l'éditeur (`js/lexicon-editor.js` appelle les 6 fonctions et ne fonctionnera plus), puis `npm test`.
4. Test : `bash tests/postgres/lexicon-governance-integration.sh` (monte, descend, compare un instantané avant/après).

## Remarque
Au 2026-12-16, la production contient 1 contribution au statut `published` (avant le circuit). Le retour arrière de cette migration est donc **refusé par son propre garde-fou** : le revenir en arrière demanderait d'abord une décision du propriétaire sur cette contribution. Pour corriger un défaut, préférer une migration corrective (avance), pas un retour arrière.
