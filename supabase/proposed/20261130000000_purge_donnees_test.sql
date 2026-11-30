-- Purge des données de test avant mise en production.
-- NON APPLIQUÉE : à relire, puis à appliquer manuellement quand le Super Admin le décide.
--
-- Principe (défense en profondeur) :
--   1. Seule l'Edge Function saas-admin (service_role) peut appeler ces fonctions : aucun accès anon / authenticated.
--   2. L'Edge Function exige déjà un administrateur plateforme actif en AAL2 (saas_stats), puis :
--      aperçu (aucune suppression) -> phrase de confirmation -> mot de passe vérifié ici (limité à 5 essais / 15 min).
--   3. Interrupteur « purge_donnees_test » (fonctionnalites_plateforme) : VERROUILLÉ par défaut (suspendue = true).
--      Le Super Admin l'active dans « Fonctionnalités nationales » pour purger, puis le suspend à nouveau.
--   4. Tout est dans UNE transaction : une erreur annule tout, y compris la réactivation des gardes.
--   5. Seules les lignes sont supprimées (TRUNCATE) : ni structure, ni RLS, ni fonctions, ni configuration.
--
-- CONSERVÉ : communes, plans, abonnements, profils et comptes (admins, agents, maires), platform_admins, organigramme (org_*),
--   services, personnel, adjoints, rémunérations et droits à congés des agents, démarches, tarifs, taxes, paramètres,
--   fonctionnalités, centres d'état civil, régisseurs, marchés communaux, points de collecte, planning RDV, identité visuelle.

insert into public.fonctionnalites_plateforme (code, libelle, suspendue, motif)
values ('purge_donnees_test', 'Purge des données de test (préproduction)', true,
        'Préproduction uniquement : active la fonction de purge du Super Admin. À suspendre avant l’ouverture au public.')
on conflict (code) do nothing;

-- Vérification du mot de passe de l'administrateur (bcrypt de Supabase Auth), avec limitation des essais.
create or replace function public.purge_verifier_mdp(p_admin uuid, p_mdp text)
returns boolean language plpgsql security definer set search_path = '' as $$
declare h text;
begin
  if p_admin is null or coalesce(p_mdp, '') = '' then return false; end if;
  if not exists (select 1 from public.platform_admins pa where pa.user_id = p_admin and pa.actif) then
    raise exception 'Réservé aux administrateurs plateforme actifs' using errcode = '42501';
  end if;
  perform private.limiter('purge:mdp:' || p_admin::text, 5, interval '15 minutes');
  select u.encrypted_password into h from auth.users u where u.id = p_admin;
  return h is not null and h <> '' and h = extensions.crypt(p_mdp, h);
end $$;
revoke all on function public.purge_verifier_mdp(uuid, text) from public, anon, authenticated;
grant execute on function public.purge_verifier_mdp(uuid, text) to service_role;

-- Aperçu (p_execute = false : AUCUNE suppression) ou purge réelle (p_execute = true).
create or replace function public.purger_donnees_test(p_admin uuid, p_execute boolean default false)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  -- Tables vidées. Une table absente est simplement ignorée et signalée. Modifier cette liste suffit à changer le périmètre.
  v_liste constant text[] := array[
    -- demandes et circuit citoyen
    'demandes','demande_historique','demandes_vues','demandes_services','suivi_tokens','registre_retraits','actes_copies',
    'rdv','rdv_demandes','notifications','notifications_whatsapp','citoyen_notifications','sms_outbox','push_subscriptions',
    'messages','courrier','instructions','rapports','projets','consentements','citoyens',
    'signalements_citoyens','signalements_points',
    -- paiements, régie, fiscalité, budget, marchés
    'paiements_taxes','paiements','paiements_validations','quittances','factures','encaissements_especes','versements_regie',
    'regie_journal','rapprochements_caisse','roles_imposition','contribuables','emplacements','droits_place','occupations_domaine_public',
    'budgets','budget_lignes','engagements','finances','marches','marches_avenants','marches_engagements','ordres_service','plan_passation',
    'territoire_actions','territoire_infrastructures',
    -- conseil municipal, actes, arrêtés, décisions
    'sessions_conseil','session_presences','deliberations','votes_deliberations','conseillers','commissions','reunions','reunion_participants',
    'decisions','actes','arretes','transmissions_legalite',
    -- état civil
    'actes_etat_civil','actes_ec_rattachements','actes_ec_seconds_exemplaires','actes_mentions_marginales',
    -- urbanisme, foncier, patrimoine, cimetières, déchets, documents
    'permis_construire','dossiers','parcelles','affectations_foncieres','patrimoine','patrimoine_biens','patrimoine_entretiens',
    'patrimoine_inventaires','cimetieres','concessions','tournees','incidents','documents','documents_consultations','publications',
    -- paie et congés (les agents et leurs droits sont conservés)
    'paies','paie_lignes','conges',
    -- journaux, compteurs, limitations
    'audit_log','journal_audit','platform_audit','acces_sensibles','acces_techniques','ops_historique','compteurs','ia_usage','ussd_limite_debit'
  ];
  -- Séquences non rattachées à une colonne : remises à 1 pour que la production reparte du numéro 1.
  v_seq constant text[] := array['facture_seq','quittances_num_seq','avis_taxe_num_seq','demandes_num_suivi_seq'];
  -- Fichiers déposés (vidés par l'Edge Function via l'API Storage ; identité visuelle, icônes, photos d'agents et médias conservés).
  v_buckets constant text[] := array['pieces','signalements-photos','documents-delivres','archives'];
  v_t text; v_n bigint; v_total bigint := 0; v_oids oid[] := '{}';
  v_tables jsonb := '[]'::jsonb; v_absentes jsonb := '[]'::jsonb; v_fichiers jsonb := '[]'::jsonb;
  v_bloquantes text; v_citoyens jsonb; v_dis jsonb := '[]'::jsonb; r record; v_email text; v_oid oid;
begin
  if not exists (select 1 from public.platform_admins pa where pa.user_id = p_admin and pa.actif) then
    raise exception 'Réservé aux administrateurs plateforme actifs' using errcode = '42501';
  end if;
  if not exists (select 1 from public.fonctionnalites_plateforme f where f.code = 'purge_donnees_test' and not f.suspendue) then
    raise exception 'Purge verrouillée : activez « Purge des données de test » dans Fonctionnalités nationales.' using errcode = '42501';
  end if;

  foreach v_t in array v_liste loop
    v_oid := to_regclass('public.' || quote_ident(v_t))::oid;
    if v_oid is null then v_absentes := v_absentes || jsonb_build_array(v_t); continue; end if;
    execute format('select count(*) from public.%I', v_t) into v_n;
    v_oids := v_oids || v_oid; v_total := v_total + v_n;
    v_tables := v_tables || jsonb_build_array(jsonb_build_object('table', v_t, 'lignes', v_n));
  end loop;

  -- Garde-fou : aucune table non listée ne doit référencer une table purgée (sinon TRUNCATE échoue ou laisse des orphelins).
  select string_agg(distinct k.conrelid::regclass::text || ' -> ' || k.confrelid::regclass::text, ', ') into v_bloquantes
    from pg_constraint k where k.contype = 'f' and k.confrelid = any(v_oids) and not (k.conrelid = any(v_oids));
  if v_bloquantes is not null then
    raise exception 'Purge impossible : tables non listées qui référencent des tables à purger (%)', v_bloquantes;
  end if;

  -- Comptes citoyens de test (hors administrateurs plateforme et hors appelant) : supprimés ensuite par l'API Auth.
  select coalesce(jsonb_agg(p.id), '[]'::jsonb) into v_citoyens from public.profiles p
   where p.role::text = 'citoyen' and p.id <> p_admin and not exists (select 1 from public.platform_admins pa where pa.user_id = p.id);

  if to_regclass('storage.objects') is not null then
    foreach v_t in array v_buckets loop
      execute format('select count(*) from storage.objects where bucket_id = %L', v_t) into v_n;
      v_fichiers := v_fichiers || jsonb_build_array(jsonb_build_object('bucket', v_t, 'fichiers', v_n));
    end loop;
  else
    foreach v_t in array v_buckets loop
      v_fichiers := v_fichiers || jsonb_build_array(jsonb_build_object('bucket', v_t, 'fichiers', 0));
    end loop;
  end if;

  if p_execute and cardinality(v_oids) > 0 then
    perform set_config('lock_timeout', '15s', true);
    -- Gardes anti-TRUNCATE volontaires (régie, rapprochement, état civil) : désactivées le temps de la transaction seulement.
    for r in select c.relname::text as rel, t.tgname::text as trg from pg_trigger t join pg_class c on c.oid = t.tgrelid
              where c.oid = any(v_oids) and not t.tgisinternal and (t.tgtype & 32) = 32 and t.tgenabled = 'O' loop
      execute format('alter table public.%I disable trigger %I', r.rel, r.trg);
      v_dis := v_dis || jsonb_build_array(jsonb_build_array(r.rel, r.trg));
    end loop;
    execute 'truncate table '
      || (select string_agg(format('public.%I', c.relname), ', ') from pg_class c where c.oid = any(v_oids))
      || ' restart identity';
    for r in select e ->> 0 as rel, e ->> 1 as trg from jsonb_array_elements(v_dis) e loop
      execute format('alter table public.%I enable trigger %I', r.rel, r.trg);
    end loop;
    foreach v_t in array v_seq loop
      if to_regclass('public.' || quote_ident(v_t)) is not null then
        execute format('alter sequence public.%I restart', v_t);
      end if;
    end loop;
    select email into v_email from public.platform_admins where user_id = p_admin;
    insert into public.platform_audit(admin_id, email, action, commune_id, detail)
    values (p_admin, v_email, 'purge_donnees_test', null,
            jsonb_build_object('lignes_supprimees', v_total, 'tables', jsonb_array_length(v_tables),
                               'comptes_citoyens', jsonb_array_length(v_citoyens)));
  end if;

  return jsonb_build_object('execute', p_execute, 'total', v_total, 'tables', v_tables, 'absentes', v_absentes,
                            'citoyens', v_citoyens, 'fichiers', v_fichiers);
end $$;
revoke all on function public.purger_donnees_test(uuid, boolean) from public, anon, authenticated;
grant execute on function public.purger_donnees_test(uuid, boolean) to service_role;
