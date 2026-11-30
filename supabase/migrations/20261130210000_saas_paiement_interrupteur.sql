-- Interrupteur du paiement en ligne par mairie (plateforme, MFA AAL2).
-- Réservé aux administrateurs plateforme (private.pgarde). Ne modifie QUE la colonne « actif » :
-- clés, secrets, mode (sandbox / production) et lien de paiement ne sont ni lus ni écrits.
-- Une mairie sans paiement en ligne est un choix normal : toutes les mairies sont listées (fournisseur nul = « non utilisé »).
-- Les contraintes CHECK de la table restent un garde-fou à l'activation seulement : activer sans secret (sandbox) ou sans
-- secret + lien (production) est refusé avec un message clair ; désactiver n'est jamais bloqué. Chaque bascule est journalisée (platform_audit).
-- Idempotent. Retour arrière : drop function public.saas_paiement_set(uuid,text,boolean); drop function public.saas_paiements_communes();
begin;

create or replace function public.saas_paiements_communes()
returns table(commune_id uuid, commune_nom text, commune_slug text, fournisseur text, mode text, actif boolean, cles_ok boolean, lien_ok boolean)
language plpgsql security definer set search_path = ''
as $$
#variable_conflict use_column
begin
  perform private.pgarde(array['proprietaire','admin']);
  return query
    select c.id, c.nom::text, c.slug::text, p.fournisseur, p.mode, coalesce(p.actif, false),
           coalesce(p.api_secret_encrypted is not null, false), coalesce(p.url_paiement_modele is not null, false)
      from public.communes c
      left join public.parametres_paiement_communes p on p.commune_id = c.id
     order by c.nom, p.fournisseur;
end
$$;

create or replace function public.saas_paiement_set(p_commune uuid, p_fournisseur text, p_actif boolean)
returns void language plpgsql security definer set search_path = ''
as $$
declare f text := lower(trim(coalesce(p_fournisseur,''))); v_mode text; n integer;
begin
  perform private.pgarde(array['proprietaire','admin']);
  if p_commune is null or p_actif is null or f not in ('wave','orange_money') then
    raise exception 'Paramètres invalides' using errcode = '22023';
  end if;
  begin
    update public.parametres_paiement_communes
       set actif = p_actif, updated_at = now()
     where commune_id = p_commune and fournisseur = f
     returning mode into v_mode;
    get diagnostics n = row_count;
  exception when check_violation then
    raise exception 'Activation impossible : clés ou lien de paiement manquants pour ce mode. Les saisir côté serveur (docs/PAIEMENT_MOBILE.md), puis réessayer.' using errcode = '22023';
  end;
  if n = 0 then
    raise exception 'Paiement non configuré pour cette mairie et ce fournisseur.' using errcode = 'P0002';
  end if;
  perform private.paudit(case when p_actif then 'paiement_en_ligne_on' else 'paiement_en_ligne_off' end,
                         p_commune, jsonb_build_object('fournisseur', f, 'mode', v_mode));
end
$$;

revoke all on function public.saas_paiements_communes() from public, anon;
revoke all on function public.saas_paiement_set(uuid,text,boolean) from public, anon;
grant execute on function public.saas_paiements_communes() to authenticated;
grant execute on function public.saas_paiement_set(uuid,text,boolean) to authenticated;
commit;
