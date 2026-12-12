-- Durcissement sécurité (revue « 5 erreurs de sécurité d'une plateforme de paiement ») — additif, sans changement de comportement pour les usages légitimes.
--  1) Journaux d'audit : plus aucune écriture directe depuis l'API (seuls les déclencheurs/fonctions SECURITY DEFINER écrivent) et
--     historique immuable : UPDATE et TRUNCATE interdits, DELETE interdit sauf suppression en cascade (commune supprimée).
--  2) Opérations financières sensibles : limitation de débit par utilisateur (valider_paiement_especes, encaisser_especes).
--  3) Séparation des tâches (OPTION par commune, désactivée par défaut) : parametres_systeme.cle = 'separation_taches_paiements', valeur true
--     => on ne peut pas valider un paiement espèces que l'on a soi-même enregistré. Rien ne change tant que l'option n'est pas activée.
-- Aucune table, aucune donnée modifiée.

-- 1) Journaux ------------------------------------------------------------------------------------------------------------------------
revoke insert, update, delete, truncate on public.audit_log, public.journal_audit, public.platform_audit from anon, authenticated;

create or replace function private.audit_immuable()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'DELETE' and pg_trigger_depth() > 1 then
    return old; -- suppression en cascade (ex. commune supprimée) : autorisée
  end if;
  raise exception 'Journal d''audit en ajout seul : % interdit sur %.', tg_op, tg_table_name using errcode = '55000';
end $$;
revoke all on function private.audit_immuable() from public, anon, authenticated;

do $$
declare t text;
begin
  foreach t in array array['audit_log', 'journal_audit', 'platform_audit', 'paiements_validations'] loop
    execute format('drop trigger if exists trg_%1$s_immuable on public.%1$s', t);
    execute format('create trigger trg_%1$s_immuable before update or delete on public.%1$s for each row execute function private.audit_immuable()', t);
    execute format('drop trigger if exists trg_%1$s_no_truncate on public.%1$s', t);
    execute format('create trigger trg_%1$s_no_truncate before truncate on public.%1$s for each statement execute function private.audit_immuable()', t);
  end loop;
end $$;

-- 2) + 3) valider_paiement_especes : limitation de débit et séparation des tâches (option) ------------------------------------------------
create or replace function public.valider_paiement_especes(p_id uuid, p_motif text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := (select auth.uid());
  v_role text;
  v_commune uuid;
  v_motif text := nullif(btrim(coalesce(p_motif, '')), '');
  v_p public.paiements_taxes%rowtype;
  v_date timestamptz := now();
begin
  if v_uid is null then
    raise exception 'Authentification requise.' using errcode = '28000';
  end if;
  if coalesce(((select auth.jwt()) ->> 'is_anonymous')::boolean, false) then
    raise exception 'Les comptes anonymes ne peuvent pas valider de paiement.' using errcode = '42501';
  end if;
  if not (select private.hors_maintenance()) then
    raise exception 'Plateforme en maintenance : validation impossible pour le moment.' using errcode = '55000';
  end if;

  v_role := (select private.my_role());
  v_commune := (select private.my_commune());
  if v_role is distinct from 'finances' or v_commune is null then
    raise exception 'Accès refusé : seul le rôle « finances » peut valider un paiement en espèces.' using errcode = '42501';
  end if;
  perform private.limiter('fin:valider:' || v_uid::text, 20, interval '1 minute');

  if p_id is null then
    raise exception 'Identifiant de paiement obligatoire.' using errcode = '22023';
  end if;
  if v_motif is null or char_length(v_motif) < 5 or char_length(v_motif) > 500 then
    raise exception 'Motif obligatoire (5 à 500 caractères).' using errcode = '22023';
  end if;

  select * into v_p from public.paiements_taxes where id = p_id for update;
  if not found or v_p.commune_id is distinct from v_commune then
    raise exception 'Paiement introuvable.' using errcode = 'P0002';
  end if;

  if v_p.statut is distinct from 'en_attente' then
    raise exception 'Validation refusée : le paiement n''est pas en attente (statut actuel : %).', v_p.statut using errcode = '22023';
  end if;
  if v_p.source is distinct from 'guichet' then
    raise exception 'Validation refusée : seul un paiement enregistré au guichet (espèces) peut être validé ici (source : %).', v_p.source using errcode = '22023';
  end if;

  -- Séparation des tâches (option de la commune) : on ne valide pas ce que l'on a enregistré soi-même.
  if (v_p.agent_id is not distinct from v_uid or v_p.citoyen_id is not distinct from v_uid)
     and exists (select 1 from public.parametres_systeme s where s.commune_id = v_commune::text and s.cle = 'separation_taches_paiements' and s.valeur = 'true'::jsonb) then
    raise exception 'Séparation des tâches : un autre agent des finances doit valider ce paiement.' using errcode = '42501';
  end if;

  update public.paiements_taxes
     set statut = 'paye',
         date_paiement = v_date,
         quittance_url = coalesce(quittance_url, '/quittance?ref=' || v_p.reference_paiement)
   where id = p_id and commune_id = v_commune and statut = 'en_attente' and source = 'guichet';
  if not found then
    raise exception 'Validation impossible : le paiement a été modifié entre-temps.' using errcode = '40001';
  end if;

  insert into public.paiements_validations(commune_id, paiement_id, reference_paiement, montant, motif, valide_par, role_valideur, valide_le)
  values (v_commune, p_id, v_p.reference_paiement, v_p.montant, v_motif, v_uid, v_role, v_date);

  insert into public.audit_log(commune_id, user_id, action, table_name, row_id)
  values (v_commune, v_uid, 'VALIDER_ESPECES', 'paiements_taxes', p_id);

  return jsonb_build_object(
    'succes', true,
    'id', p_id,
    'reference_paiement', v_p.reference_paiement,
    'statut', 'paye',
    'date_paiement', v_date
  );
end
$function$;

-- 2) encaisser_especes : limitation de débit (corps identique à la production, une seule ligne ajoutée) -----------------------------------
create or replace function public.encaisser_especes(p_demande uuid, p_montant numeric)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := (select auth.uid()); v_commune uuid := (select private.my_commune());
  v_reg public.regisseurs; v_detenu numeric; v_recu text; v_quit text; v_pid uuid; v_dem uuid;
begin
  if v_uid is null then raise exception 'Authentification requise.' using errcode = '28000'; end if;
  if coalesce(((select auth.jwt()) ->> 'is_anonymous')::boolean, false) then raise exception 'Les comptes anonymes ne peuvent pas encaisser.' using errcode = '42501'; end if;
  if not (select private.hors_maintenance()) then raise exception 'Plateforme en maintenance : encaissement impossible pour le moment.' using errcode = '55000'; end if;
  if v_commune is null or (select private.my_role()) is distinct from 'finances' then raise exception 'Accès refusé : encaissement réservé aux finances.' using errcode = '42501'; end if;
  perform private.limiter('fin:encaisser:' || v_uid::text, 30, interval '1 minute');
  if p_demande is null or p_montant is null or p_montant <= 0 or p_montant >= 1e13 then raise exception 'Demande ou montant invalide.' using errcode = '22023'; end if;
  select * into v_reg from public.regisseurs where commune_id = v_commune and agent_id = v_uid and actif for update;
  if not found then raise exception 'Accès refusé : vous n''êtes pas régisseur actif de cette commune.' using errcode = '42501'; end if;
  v_detenu := private.regie_detenu(v_reg.id);
  if v_detenu + p_montant > v_reg.plafond_encaisse then
    raise exception 'Plafond d''encaisse atteint (% / % FCFA) : versez les espèces au comptable avant de poursuivre.', v_detenu, v_reg.plafond_encaisse using errcode = '55000';
  end if;
  v_recu := private.regie_num(v_commune, 'recu_especes', 'RE');
  perform set_config('app.regie_rpc', '1', true);
  v_quit := public.encaisser_demande(p_demande, p_montant, 'guichet', v_recu);
  select p.id, p.demande_id into v_pid, v_dem from public.paiements_taxes p where p.commune_id = v_commune and p.num_quittance = v_quit and p.ref_recu = v_recu;
  if v_pid is null then raise exception 'Encaissement non retrouvé (quittance %).', v_quit using errcode = 'XX000'; end if;
  insert into public.encaissements_especes(commune_id, regisseur_id, agent_id, paiement_id, demande_id, num_recu, montant)
  values (v_commune, v_reg.id, v_uid, v_pid, v_dem, v_recu, p_montant);
  perform private.regie_log(v_commune, 'encaissement', v_reg.id, v_recu,
    jsonb_build_object('montant', p_montant, 'quittance', v_quit, 'demande', p_demande, 'encaisse_apres', v_detenu + p_montant, 'plafond', v_reg.plafond_encaisse));
  perform set_config('app.regie_rpc', '0', true);
  return jsonb_build_object('num_recu', v_recu, 'num_quittance', v_quit, 'encaisse_detenue', v_detenu + p_montant, 'plafond', v_reg.plafond_encaisse);
end $function$;
