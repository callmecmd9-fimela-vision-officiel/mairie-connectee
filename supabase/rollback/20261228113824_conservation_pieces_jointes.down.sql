-- Retour arrière de 20261228113824_conservation_pieces_jointes : retire la durée des pièces et la lecture publique,
-- puis remet la fonction de purge d'origine. Les fichiers déjà supprimés ne reviennent que par une sauvegarde.
begin;
delete from public.durees_conservation where type_donnee = 'pieces_jointes';
drop policy if exists durees_lecture_publique on public.durees_conservation;
revoke select on public.durees_conservation from anon;
create or replace function private.purge_donnees_expirees() returns jsonb
language plpgsql security definer set search_path = '' as $$
declare m integer; n_dem integer := 0; n_not integer := 0; n_con integer := 0;
begin
  select mois into m from public.durees_conservation where type_donnee = 'demande_cloturee';
  if m is not null then
    delete from public.suivi_tokens t using public.demandes d
     where t.demande_id = d.id and private.demande_est_close(d.statut)
       and coalesce(d.updated_at, d.created_at) < now() - make_interval(months => m);
    update public.demandes d set nom = 'Anonymisé', contact = null, pieces = '{}'
     where private.demande_est_close(d.statut)
       and (d.nom is distinct from 'Anonymisé' or d.contact is not null or cardinality(d.pieces) > 0)
       and coalesce(d.updated_at, d.created_at) < now() - make_interval(months => m);
    get diagnostics n_dem = row_count;
  end if;
  select mois into m from public.durees_conservation where type_donnee = 'notification_citoyen';
  if m is not null then
    delete from public.citoyen_notifications where created_at < now() - make_interval(months => m);
    get diagnostics n_not = row_count;
  end if;
  select mois into m from public.durees_conservation where type_donnee = 'consentement';
  if m is not null then
    delete from public.consentements where created_at < now() - make_interval(months => m);
    get diagnostics n_con = row_count;
  end if;
  return jsonb_build_object('demandes_anonymisees', n_dem, 'notifications_supprimees', n_not, 'consentements_supprimes', n_con);
end $$;
revoke all on function private.purge_donnees_expirees() from public, anon, authenticated;
drop function if exists private.demande_close_le(uuid, text, timestamptz, timestamptz);
commit;
