-- PROPOSITION, NON APPLIQUÉE (accord requis).
-- Ancienne surcharge encaisser_demande(uuid) : ouverte à maire/finances/secretariat/agent et sans quittance.
-- Même signature (l'écran « Demandes » continue de fonctionner), mais : finances seules, comme la surcharge à 4 arguments,
-- quittance enregistrée, agent tracé, limite de débit. La régie obligatoire reste imposée par le trigger ptx_regie_garde.
-- Ordre : déployer d'abord js/paiements-demandes.js, puis appliquer ce fichier.
-- Avant d'appliquer, sauvegarder la définition en production (retour arrière) :
--   select pg_get_functiondef('public.encaisser_demande(uuid)'::regprocedure);
begin;

create or replace function public.encaisser_demande(p_demande uuid)
returns text language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  v_commune uuid := (select private.my_commune());
  d public.demandes%rowtype;
  v_montant numeric;
  v_pid uuid;
  v_ref text;
  v_quit text;
begin
  if v_uid is null then raise exception 'Authentification requise.' using errcode = '28000'; end if;
  if coalesce(((select auth.jwt()) ->> 'is_anonymous')::boolean, false) then
    raise exception 'Les comptes anonymes ne peuvent pas encaisser.' using errcode = '42501';
  end if;
  if not (select private.hors_maintenance()) then
    raise exception 'Plateforme en maintenance : encaissement impossible pour le moment.' using errcode = '55000';
  end if;
  if v_commune is null or (select private.my_role()) is distinct from 'finances' then
    raise exception 'Accès refusé : encaissement réservé aux finances.' using errcode = '42501';
  end if;
  perform private.limiter('fin:encaisser:' || v_uid::text, 30, interval '1 minute');

  select * into d from public.demandes where id = p_demande for update;
  if not found or d.commune_id is distinct from v_commune then
    raise exception 'Demande introuvable.' using errcode = 'P0002';
  end if;
  if d.statut in ('rejetee', 'cloturee', 'retire') then raise exception 'Demande close' using errcode = '55000'; end if;
  v_montant := coalesce(nullif(d.montant_du, 0), d.montant);
  if d.statut_paiement is distinct from 'non_paye' or coalesce(v_montant, 0) <= 0 then
    raise exception 'Rien à encaisser' using errcode = '55000';
  end if;

  perform set_config('app.paiement_rpc', '1', true);
  insert into public.paiements_taxes(commune_id, citoyen_id, type_taxe, montant, statut, demande_id, nom, source, agent_id)
  values (d.commune_id, d.citoyen_id, coalesce(nullif(d.objet, ''), d.type), v_montant, 'paye', d.id, d.nom, 'guichet', v_uid)
  returning id, reference_paiement, num_quittance into v_pid, v_ref, v_quit;

  insert into public.quittances(commune_id, demande_id, paiement_id, num_quittance, montant, source, ref_recu, emise_par)
  values (d.commune_id, d.id, v_pid, v_quit, v_montant, 'guichet', v_ref, v_uid);

  update public.demandes set statut_paiement = 'paye', mode_paiement = 'guichet' where id = d.id;
  return v_ref;
end $$;

revoke all on function public.encaisser_demande(uuid) from public, anon;
grant execute on function public.encaisser_demande(uuid) to authenticated;
commit;
