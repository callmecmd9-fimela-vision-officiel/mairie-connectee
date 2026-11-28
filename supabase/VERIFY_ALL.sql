-- VERIFY_ALL.sql : lecture seule (SELECT). À lancer après APPLY_ALL_MIGRATIONS.sql. Attendu : « existe » sur toutes les lignes.
-- Les requêtes sont chaînées par UNION ALL : un seul résultat à deux colonnes (objet, statut).

select 'colonne paiements_taxes.num_quittance' as objet, case when exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'paiements_taxes' and column_name = 'num_quittance') then 'existe' else 'manquant' end as statut
union all
select 'colonne paiements_taxes.agent_id' as objet, case when exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'paiements_taxes' and column_name = 'agent_id') then 'existe' else 'manquant' end as statut
union all
select 'colonne paiements_taxes.ref_recu' as objet, case when exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'paiements_taxes' and column_name = 'ref_recu') then 'existe' else 'manquant' end as statut
union all
select 'colonne demandes.num_suivi' as objet, case when exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'demandes' and column_name = 'num_suivi') then 'existe' else 'manquant' end as statut
union all
select 'colonne demandes.montant_du' as objet, case when exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'demandes' and column_name = 'montant_du') then 'existe' else 'manquant' end as statut
union all
select 'colonne demandes.lieu_retrait' as objet, case when exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'demandes' and column_name = 'lieu_retrait') then 'existe' else 'manquant' end as statut
union all
select 'colonne conseillers.user_id' as objet, case when exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'conseillers' and column_name = 'user_id') then 'existe' else 'manquant' end as statut
union all
select 'colonne patrimoine_biens.latitude' as objet, case when exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'patrimoine_biens' and column_name = 'latitude') then 'existe' else 'manquant' end as statut
union all
select 'colonne patrimoine_biens.longitude' as objet, case when exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'patrimoine_biens' and column_name = 'longitude') then 'existe' else 'manquant' end as statut
union all
select 'colonne territoire_infrastructures.latitude' as objet, case when exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'territoire_infrastructures' and column_name = 'latitude') then 'existe' else 'manquant' end as statut
union all
select 'colonne territoire_infrastructures.longitude' as objet, case when exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'territoire_infrastructures' and column_name = 'longitude') then 'existe' else 'manquant' end as statut
union all
select 'table quittances' as objet, case when to_regclass('public.quittances') is not null then 'existe' else 'manquant' end as statut
union all
select 'table registre_retraits' as objet, case when to_regclass('public.registre_retraits') is not null then 'existe' else 'manquant' end as statut
union all
select 'table demande_historique' as objet, case when to_regclass('public.demande_historique') is not null then 'existe' else 'manquant' end as statut
union all
select 'table suivi_tokens' as objet, case when to_regclass('public.suivi_tokens') is not null then 'existe' else 'manquant' end as statut
union all
select 'rpc valider_paiement_especes' as objet, case when exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'valider_paiement_especes') then 'existe' else 'manquant' end as statut
union all
select 'rpc cloturer_deliberation' as objet, case when exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'cloturer_deliberation') then 'existe' else 'manquant' end as statut
union all
select 'rpc encaisser_demande' as objet, case when exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'encaisser_demande') then 'existe' else 'manquant' end as statut
union all
select 'rpc retirer_demande' as objet, case when exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'retirer_demande') then 'existe' else 'manquant' end as statut
union all
select 'rpc suivi_public' as objet, case when exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'suivi_public') then 'existe' else 'manquant' end as statut
union all
select 'rpc encaisser_demande(uuid, numeric, text, text)' as objet, case when to_regprocedure('public.encaisser_demande(uuid,numeric,text,text)') is not null then 'existe' else 'manquant' end as statut
union all
select 'vue v_suivi_public' as objet, case when exists (select 1 from pg_views where schemaname = 'public' and viewname = 'v_suivi_public') then 'existe' else 'manquant' end as statut
union all
select 'politique demandes_guichet (demandes)' as objet, case when exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'demandes' and policyname = 'demandes_guichet') then 'existe' else 'manquant' end as statut
union all
select 'politique hist_lecture (demande_historique)' as objet, case when exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'demande_historique' and policyname = 'hist_lecture') then 'existe' else 'manquant' end as statut
union all
select 'politique demandes_personnel conservée (demandes)' as objet, case when exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'demandes' and policyname = 'demandes_personnel') then 'existe' else 'manquant' end as statut
union all
select 'propriétaire postgres de cloturer_deliberation' as objet, case when exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace join pg_roles r on r.oid = p.proowner where n.nspname = 'public' and p.proname = 'cloturer_deliberation' and r.rolname = 'postgres') then 'existe' else 'manquant' end as statut
union all
select 'extension pgcrypto (digest utilisé par suivi_public)' as objet, case when exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'extensions' and p.proname = 'digest') then 'existe' else 'manquant' end as statut
order by statut desc, objet;


-- =====================================================================================================================
-- PARCOURS CRITIQUES (transaction annulée) — BASE JETABLE UNIQUEMENT, jamais la production.
-- Ignoré tant que `set fimela.verify_critiques = 'on'` n'est pas posé (la CI le pose : tests/postgres/parcours-critiques-integration.sh).
-- Refuse de s'exécuter si auth.users contient un compte autre que *@example.test. Tout est annulé par le ROLLBACK final.
-- Un contrôle en échec lève « ECHEC CONTROLE : … » : avec psql -v ON_ERROR_STOP=1 le script s'arrête en erreur (code ≠ 0) et fait échouer la CI.
--   1. Interrupteur : écriture refusée (actes_etat_civil, budgets, engagements) ; lecture budget bloquée ; lecture registre autorisée ; réversible.
--   2. Convocation « présence requise » visible via suivre_demande.
--   3. Isolation entre deux communes sur demandes et paiements_taxes.
-- =====================================================================================================================
begin;
create temp table verif_res(nom text primary key, ok boolean not null) on commit drop;
create function pg_temp.verif(p_nom text, p_ok boolean) returns void language plpgsql as $f$
begin
  insert into verif_res values (p_nom, coalesce(p_ok, false));
  if not coalesce(p_ok, false) then raise exception 'ECHEC CONTROLE : %', p_nom; end if;
end $f$;

do $verif$
declare
  A  uuid := 'a0000000-0000-4000-8000-00000000000a';
  B  uuid := 'b0000000-0000-4000-8000-00000000000b';
  MA uuid := 'a0000000-0000-4000-8000-0000000000a1'; -- maire de A
  MB uuid := 'b0000000-0000-4000-8000-0000000000b1'; -- maire de B
  CA1 uuid := 'a0000000-0000-4000-8000-0000000000c1'; -- citoyen de A
  CA2 uuid := 'a0000000-0000-4000-8000-0000000000c2'; -- autre citoyen de A
  CB1 uuid := 'b0000000-0000-4000-8000-0000000000c3'; -- citoyen de B
  dA1 uuid := 'a0000000-0000-4000-8000-0000000000d1';
  dA2 uuid := 'a0000000-0000-4000-8000-0000000000d2';
  dA3 uuid := 'a0000000-0000-4000-8000-0000000000d3';
  dB1 uuid := 'b0000000-0000-4000-8000-0000000000d4';
  nA1 text := 'DEM-2026-' || lpad('A1', 32, '0');
  nA2 text := 'DEM-2026-' || lpad('A2', 32, '0');
  nA3 text := 'DEM-2026-' || lpad('A3', 32, '0');
  nB1 text := 'DEM-2026-' || lpad('B1', 32, '0');
  t text; op text; res text; n int; k int; r text; r2 text; r3 text; r4 text;
begin
  if coalesce(current_setting('fimela.verify_critiques', true), '') <> 'on' then
    raise notice 'PARCOURS CRITIQUES IGNORES (base jetable uniquement) : set fimela.verify_critiques = ''on'' pour les executer.';
    return;
  end if;
  if to_regclass('auth.users') is not null and exists (select 1 from auth.users where coalesce(email, '') not like '%@example.test') then
    raise exception 'REFUS : la base contient des comptes Auth reels, parcours critiques non executes.';
  end if;

  -- État de départ attendu : registre d'état civil et budget suspendus par la migration 20261210000100.
  perform pg_temp.verif('interrupteur : etat_civil_registre et budget_local suspendues par defaut',
    (select count(*) from public.fonctionnalites_plateforme where code in ('etat_civil_registre', 'budget_local') and suspendue) = 2);

  -- Jeu de données (annulé en fin de script). Les interrupteurs sont levés le temps d'écrire les lignes de départ.
  insert into public.communes(id, slug, nom) values (A, 'verif-a', 'Verif A'), (B, 'verif-b', 'Verif B');
  insert into public.profiles(id, role, commune_id, nom, actif) values
    (MA, 'maire', A, 'Maire A', true), (MB, 'maire', B, 'Maire B', true),
    (CA1, 'citoyen', A, 'Citoyen A1', true), (CA2, 'citoyen', A, 'Citoyen A2', true), (CB1, 'citoyen', B, 'Citoyen B1', true);
  update public.fonctionnalites_plateforme set suspendue = false where code in ('etat_civil_registre', 'budget_local');
  insert into public.actes_etat_civil(commune_id) values (A);
  insert into public.budgets(commune_id) values (A);
  insert into public.engagements(commune_id) values (A);
  update public.fonctionnalites_plateforme set suspendue = true where code in ('etat_civil_registre', 'budget_local');
  insert into public.demandes(id, commune_id, numero, type, nom, message, citoyen_id) values
    (dA1, A, nA1, 'Etat civil', 'A1', 'm', CA1), (dA2, A, nA2, 'Etat civil', 'A2', 'm', CA2),
    (dA3, A, nA3, 'Etat civil', 'A3', 'm', CA1), (dB1, B, nB1, 'Etat civil', 'B1', 'm', CB1);
  insert into public.paiements_taxes(commune_id, citoyen_id, montant, statut) values
    (A, CA1, 1000, 'en_attente'), (A, CA2, 2000, 'en_attente'), (B, CB1, 3000, 'en_attente');

  ---------------------------------------------------------------------------------------------------------------------
  -- 1. Interrupteur de fonctionnalités (session du maire de A, droits d'écriture RLS volontairement ouverts dans le banc d'essai)
  ---------------------------------------------------------------------------------------------------------------------
  foreach t in array array['actes_etat_civil', 'budgets', 'engagements'] loop
    foreach op in array array['insert', 'update', 'delete'] loop
      perform set_config('request.jwt.claim.sub', MA::text, true);
      perform set_config('request.jwt.claims', json_build_object('sub', MA, 'role', 'authenticated')::text, true);
      set local role authenticated;
      begin
        if op = 'insert' then execute format('insert into public.%I(commune_id) values ($1)', t) using A;
        elsif op = 'update' then execute format('update public.%I set commune_id = commune_id where commune_id = $1', t) using A;
        else execute format('delete from public.%I where commune_id = $1', t) using A;
        end if;
        get diagnostics n = row_count;
        res := case when n = 0 then 'aucune ligne touchee' else 'ecriture acceptee' end;
      exception when others then
        res := sqlstate;
      end;
      reset role;
      -- Refus = exception du trigger (P0001) ; pour budgets / engagements, la lecture bloquée rend déjà les lignes invisibles : 0 ligne touchée.
      perform pg_temp.verif(format('interrupteur : %s sur %s refuse quand suspendue', op, t), res = 'P0001' or (op <> 'insert' and res = 'aucune ligne touchee'));
    end loop;
    execute format('select count(*) from public.%I where commune_id = $1', t) into n using A;
    perform pg_temp.verif(format('interrupteur : %s inchangee apres les tentatives d''ecriture', t), n = 1);
  end loop;

  perform set_config('request.jwt.claim.sub', MA::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', MA, 'role', 'authenticated')::text, true);
  set local role authenticated;
  select count(*) into n from public.budgets;
  select count(*) into r from public.engagements;
  select count(*) into r2 from public.actes_etat_civil;
  reset role;
  perform pg_temp.verif('interrupteur : lecture budgets bloquee (0 ligne visible)', n = 0);
  perform pg_temp.verif('interrupteur : lecture engagements bloquee (0 ligne visible)', r::int = 0);
  perform pg_temp.verif('interrupteur : lecture du registre autorisee (ligne visible)', r2::int = 1);

  -- Réversibilité : budget_local rétabli -> lecture et écriture de nouveau possibles.
  update public.fonctionnalites_plateforme set suspendue = false where code = 'budget_local';
  set local role authenticated;
  select count(*) into n from public.budgets;
  begin insert into public.budgets(commune_id) values (A); res := 'ok'; exception when others then res := sqlstate; end;
  reset role;
  perform pg_temp.verif('interrupteur reversible : budgets lisibles apres retablissement', n = 1);
  perform pg_temp.verif('interrupteur reversible : ecriture budgets possible apres retablissement', res = 'ok');
  update public.fonctionnalites_plateforme set suspendue = true where code = 'budget_local';

  ---------------------------------------------------------------------------------------------------------------------
  -- 2. Convocation « présence requise » visible via suivre_demande (visiteur anonyme + numéro porteur)
  ---------------------------------------------------------------------------------------------------------------------
  update public.demandes set presence_requise = true, presence_pieces = 'CNI + justificatif de domicile' where id = dA1;
  update public.demandes set presence_requise = true, presence_pieces = 'CNI', statut = 'retire' where id = dA3;
  set local role anon;
  select s.reponse into r from public.suivre_demande('verif-a', nA1) s;
  select s.reponse into r2 from public.suivre_demande('verif-a', nA2) s;
  select s.reponse into r3 from public.suivre_demande('verif-a', nA3) s;
  select count(*) into n from public.suivre_demande('verif-b', nA1);
  select count(*) into res from public.suivre_demande('verif-a', 'DEM-2026-' || lpad('FF', 32, '0'));
  reset role;
  perform pg_temp.verif('suivre_demande : convocation visible (presence requise)', r like '%Votre présence en mairie est requise%');
  perform pg_temp.verif('suivre_demande : pieces a apporter indiquees', r like '%CNI + justificatif de domicile%');
  perform pg_temp.verif('suivre_demande : aucune convocation sans presence requise', r2 is null);
  perform pg_temp.verif('suivre_demande : convocation retiree une fois la demande retiree', r3 is null);
  perform pg_temp.verif('suivre_demande : numero d''une autre commune introuvable', n = 0);
  perform pg_temp.verif('suivre_demande : numero inconnu introuvable', res::int = 0);
  if to_regclass('public.citoyen_notifications') is not null then
    select count(*) into n from public.citoyen_notifications where demande_id = dA1 and user_id = CA1;
    perform pg_temp.verif('presence requise : notification envoyee au citoyen concerne', n = 1);
    select count(*) into n from public.citoyen_notifications where demande_id = dA1 and user_id <> CA1;
    perform pg_temp.verif('presence requise : aucune notification a un autre citoyen', n = 0);
  end if;

  ---------------------------------------------------------------------------------------------------------------------
  -- 3. Isolation entre deux communes : demandes et paiements_taxes
  ---------------------------------------------------------------------------------------------------------------------
  perform set_config('request.jwt.claim.sub', MA::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', MA, 'role', 'authenticated')::text, true);
  set local role authenticated;
  select count(*) into k from public.demandes;
  select count(*) into r from public.demandes where commune_id = B;
  select count(*) into r2 from public.paiements_taxes;
  select count(*) into r3 from public.paiements_taxes where commune_id = B;
  begin insert into public.demandes(commune_id, numero, type, nom, message) values (B, 'DEM-2026-X', 'Etat civil', 'x', 'm'); res := 'ecriture acceptee'; exception when others then res := sqlstate; end;
  begin insert into public.paiements_taxes(commune_id, citoyen_id, montant, statut) values (B, MA, 1, 'en_attente'); r4 := 'ecriture acceptee'; exception when others then r4 := sqlstate; end;
  update public.demandes set statut = 'rejetee' where commune_id = B;
  get diagnostics n = row_count;
  reset role;
  perform pg_temp.verif('isolation : le maire de A ne voit que les 3 demandes de A', k = 3);
  perform pg_temp.verif('isolation : le maire de A ne voit aucune demande de B', r::int = 0);
  perform pg_temp.verif('isolation : le maire de A ne voit aucun paiement de B', r3::int = 0 and r2::int = 2);
  perform pg_temp.verif('isolation : ecriture d''une demande dans B refusee (42501)', res = '42501');
  perform pg_temp.verif('isolation : ecriture d''un paiement dans B refusee (42501)', r4 = '42501');
  perform pg_temp.verif('isolation : modification des demandes de B impossible (0 ligne)', n = 0);
  perform pg_temp.verif('isolation : demandes de B intactes', (select statut from public.demandes where id = dB1) = 'nouvelle');

  perform set_config('request.jwt.claim.sub', MB::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', MB, 'role', 'authenticated')::text, true);
  set local role authenticated;
  select count(*) into n from public.demandes;
  select count(*) into r from public.demandes where commune_id = A;
  select count(*) into r2 from public.paiements_taxes;
  select count(*) into r3 from public.paiements_taxes where commune_id = A;
  reset role;
  perform pg_temp.verif('isolation : le maire de B ne voit que sa demande', n = 1 and r::int = 0);
  perform pg_temp.verif('isolation : le maire de B ne voit que son paiement', r2::int = 1 and r3::int = 0);

  -- Citoyen de A : uniquement ses propres demandes et paiements (pas ceux d'un autre citoyen de la même commune).
  perform set_config('request.jwt.claim.sub', CA1::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', CA1, 'role', 'authenticated')::text, true);
  set local role authenticated;
  select count(*) into n from public.demandes;
  select count(*) into r from public.demandes where citoyen_id <> CA1;
  select count(*) into r2 from public.paiements_taxes;
  select count(*) into r3 from public.paiements_taxes where citoyen_id <> CA1;
  reset role;
  perform pg_temp.verif('isolation : un citoyen ne voit que ses 2 demandes', n = 2 and r::int = 0);
  perform pg_temp.verif('isolation : un citoyen ne voit que son paiement', r2::int = 1 and r3::int = 0);

  -- Session anonyme Supabase (is_anonymous) : aucune lecture directe des demandes.
  perform set_config('request.jwt.claims', json_build_object('sub', CA1, 'role', 'authenticated', 'is_anonymous', true)::text, true);
  set local role authenticated;
  select count(*) into n from public.demandes;
  reset role;
  perform pg_temp.verif('isolation : session anonyme sans lecture directe des demandes', n = 0);

  -- Rôle anon : aucun droit sur les tables.
  perform set_config('request.jwt.claim.sub', '', true);
  perform set_config('request.jwt.claims', '', true);
  foreach t in array array['demandes', 'paiements_taxes'] loop
    set local role anon;
    begin execute format('select count(*) from public.%I', t) into n; res := 'lecture acceptee'; exception when others then res := sqlstate; end;
    reset role;
    perform pg_temp.verif(format('isolation : anon sans acces a %s (42501)', t), res = '42501');
  end loop;

  raise notice 'PARCOURS CRITIQUES : % controles OK', (select count(*) from verif_res);
end
$verif$;
rollback;
