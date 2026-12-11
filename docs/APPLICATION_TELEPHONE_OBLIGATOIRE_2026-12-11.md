# Téléphone obligatoire — application en production

## État au 2026-12-11 (fimela-vision-officiel)
- **Appliquées** : 2 (`20261211031611`), 3 (`20261211031619`), 4 (`20261211031623`). Contrôles OK : SECURITY DEFINER et search_path vide conservés ; `creer_demande` et `creer_rdv` : anon = false, authenticated = true ; `demandes_garde_telephone` non exécutable par l'API ; déclencheur activé.
- Avant application : définitions de `creer_demande` et `creer_rdv` en production identiques à celles remplacées (hors bloc AJOUT). Existant (Fimela) : 18 demandes, 7 sans numéro joignable, dont 1 active ; aucune demande guichet.
- Essai du déclencheur en production sur une table temporaire, transaction annulée (aucune demande créée, aucun numéro de suivi consommé) : propriétaire sans numéro accepté ; authenticated avec numéro valide ou `telephone` seul accepté ; sans numéro et 8 chiffres refusés « Téléphone requis » (23514).
- **Non appliquée** : 1 (`20261211150000_suivi_public_telephone_contact`), fichier absent de l'archive et du dépôt GitHub. Les 2, 3 et 4 n'en dépendent pas ; sans elle, une demande déposée sur le site (numéro dans `contact`) n'est toujours pas retrouvée par /suivi.html — situation inchangée, pas une régression.
- **Reste à faire** : déployer le front (`js/citoyen.js`, `js/guichet.js`, pages versionnées) ; retrouver et appliquer la 1 ; dépôt de test réel côté site et guichet.


À appliquer **uniquement avec l'autorisation explicite du propriétaire**, sur `fimela-vision-officiel`, dans cet ordre. Chaque migration est idempotente et ne change ni signature ni droits.

| Ordre | Migration | Effet |
|---|---|---|
| 1 | 20261211150000_suivi_public_telephone_contact | `suivi_public` accepte aussi le téléphone saisi au dépôt (`demandes.contact`) |
| 2 | 20261211160000_demande_telephone_obligatoire | `creer_demande` refuse sans téléphone valide (« Téléphone requis ») |
| 3 | 20261211170000_rdv_telephone_obligatoire | `creer_rdv` refuse sans téléphone valide |
| 4 | 20261211180000_demande_telephone_guichet | déclencheur : une insertion directe dans `demandes` (guichet) sans téléphone valide est refusée |

Pourquoi cet ordre : la 1 rend suivables les demandes déjà déposées avec un numéro ; les 2 et 3 empêchent d'en créer de nouvelles sans numéro ; la 4 ferme le dernier chemin (INSERT direct du personnel au guichet). Elle peut être appliquée seule : le guichet actuel envoie déjà un numéro valide (contact et telephone). Le **front** (`js/citoyen.js`) doit être déployé **après** les migrations 2 et 3 : un ancien écran en cache reçoit alors « Téléphone requis » au lieu d'un dépôt silencieusement incomplet, et le nouvel écran traduit déjà ce refus.

## Avant (lecture seule)
1. Les migrations 20261211090000 et 20261211120000 sont appliquées (voir `PRODUCTION_VERSION_MAP.md`).
2. La définition en production n'a pas dérivé de celle que la migration remplace :
```sql
select p.proname,
       pg_get_functiondef(p.oid) like '%Pièces invalides%' as base_attendue,
       pg_get_functiondef(p.oid) like '%Téléphone requis%' as deja_migree
  from pg_proc p
 where p.oid in ('public.creer_demande(text,text,text,text,text,text,text[],uuid)'::regprocedure,
                 'public.creer_rdv(text,text,text,text,text,date,time)'::regprocedure);
-- attendu : base_attendue = true pour creer_demande ; deja_migree = false pour les deux
```
3. Mesurer l'existant : exécuter `supabase/DOSSIERS_SANS_TELEPHONE.sql` (lecture seule, sans donnée personnelle).

## Application
Une transaction par migration, dans l'ordre ci-dessus (`begin; \i <fichier>; commit;`). Vérifier après chacune :
```sql
select p.proname, p.prosecdef, p.proconfig,
       has_function_privilege('anon', p.oid, 'execute') as anon,
       has_function_privilege('authenticated', p.oid, 'execute') as authenticated
  from pg_proc p
 where p.oid in ('public.suivi_public(text,text)'::regprocedure,
                 'public.creer_demande(text,text,text,text,text,text,text[],uuid)'::regprocedure,
                 'public.creer_rdv(text,text,text,text,text,date,time)'::regprocedure);
-- attendu : prosecdef = true, search_path vide ; suivi_public : anon = true ; creer_demande et creer_rdv : anon = false, authenticated = true
```
Après la 4 :
```sql
select tgname, tgenabled, pg_get_triggerdef(oid) from pg_trigger
 where tgrelid = 'public.demandes'::regclass and tgname = 'trg_demandes_telephone_obligatoire';
-- attendu : une ligne, tgenabled = 'O', AFTER INSERT ... FOR EACH ROW
select has_function_privilege('authenticated', 'public.demandes_garde_telephone()', 'execute');
-- attendu : false
```

## Après
- Dépôt de test sur le site : numéro vide → message d'aide ; numéro valide → numéro court FIM-… affiché ; suivi dans `/suivi.html` avec ce numéro court et ce téléphone.
- Même vérification pour un rendez-vous.
- Guichet (espace mairie) : dépôt avec un numéro valide → reçu et numéro de suivi ; encaissement et retrait d'une demande existante, même ancienne et sans numéro → inchangés.
- Script PostgreSQL du déclencheur : `tests/postgres/telephone-guichet-integration.sh` sur une base jetable (20 vérifications : refus sans numéro, RLS hors commune toujours en 42501, RPC/service_role/mises à jour non concernés, num_suivi toujours posé).
- Dans le dépôt complet : `npm test` (les échecs `numero-suivi-court`, `migration-history-integrity` et `assets-versions` ne viennent que de fichiers absents d'une archive partielle) ; script PostgreSQL : `tests/postgres/telephone-obligatoire-integration.sh` sur une base jetable (23 vérifications).
- Textes à faire valider : `docs/i18n/textes_a_valider.csv`, clés `x_whatsapp` (français modifié) et `x_tel_invalide` (wolof à valider ; le sélecteur wolof reste soumis à l'état de validation existant).

## Retour arrière
Déclencheur : `drop trigger if exists trg_demandes_telephone_obligatoire on public.demandes; drop function if exists public.demandes_garde_telephone();`. Recréer `creer_demande` (version 20261118145351) et `creer_rdv` (idem) sans le bloc « AJOUT » ; `suivi_public` : version 20261205214804. Aucune donnée n'est modifiée par ces migrations.
