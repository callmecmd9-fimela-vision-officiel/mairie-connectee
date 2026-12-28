-- Durée propre aux pièces jointes (loi 2008-12, art. 35) — Appliqué en production le 2026-12-28 (version 20261228113824). Idempotente.
-- Prérequis : 20261128123600 (durees_conservation, purge nocturne), 20261116090636 (purge-pieces), 20261227002836 (dossiers clos).
-- Retour arrière : supabase/rollback/20261228113824_conservation_pieces_jointes.down.sql (ne ressuscite pas les fichiers supprimés).
-- Durée autorisée par le propriétaire de la plateforme avant application ; sauvegarde faite juste avant.
begin;

insert into public.durees_conservation(type_donnee, mois) values ('pieces_jointes', 3)
on conflict (type_donnee) do nothing;

-- Le portail public affiche les durées réellement en vigueur (paramètres, aucune donnée personnelle).
grant select on public.durees_conservation to anon;
drop policy if exists durees_lecture_publique on public.durees_conservation;
create policy durees_lecture_publique on public.durees_conservation for select to anon using (true);

-- Date de fin d'un dossier : dernier passage au statut actuel dans l'historique.
-- updated_at seul ne convient pas : toute mise à jour (dont le retrait des pièces) le remet à aujourd'hui.
create or replace function private.demande_close_le(p_id uuid, p_statut text, p_maj timestamptz, p_cree timestamptz)
returns timestamptz language sql stable security definer set search_path = '' as $$
  select coalesce(
    (select max(h.created_at) from public.demande_historique h where h.demande_id = p_id and h.statut::text = p_statut),
    p_maj, p_cree)
$$;
revoke all on function private.demande_close_le(uuid, text, timestamptz, timestamptz) from public, anon, authenticated;

create or replace function private.purge_donnees_expirees() returns jsonb
language plpgsql security definer set search_path = '' as $$
declare m integer; n_dem integer := 0; n_not integer := 0; n_con integer := 0; n_pie integer := 0;
begin
  -- 1) Pièces jointes des dossiers terminés (retirés, clôturés, rejetés). Le fichier est ensuite supprimé par purge-pieces.
  --    « traitee », « redirigee » et « pret_a_retirer » ne sont pas concernés : le retrait peut encore avoir lieu.
  select mois into m from public.durees_conservation where type_donnee = 'pieces_jointes';
  if m is not null then
    update public.demandes d set pieces = '{}'
     where d.statut::text in ('retire', 'cloturee', 'rejetee') and cardinality(d.pieces) > 0
       and private.demande_close_le(d.id, d.statut::text, d.updated_at, d.created_at) < now() - make_interval(months => m);
    get diagnostics n_pie = row_count;
  end if;
  -- 2) Anonymisation complète à l'échéance longue (inchangé, hormis la date de référence).
  select mois into m from public.durees_conservation where type_donnee = 'demande_cloturee';
  if m is not null then
    delete from public.suivi_tokens t using public.demandes d
     where t.demande_id = d.id and private.demande_est_close(d.statut::text)
       and private.demande_close_le(d.id, d.statut::text, d.updated_at, d.created_at) < now() - make_interval(months => m);
    update public.demandes d set nom = 'Anonymisé', contact = null, pieces = '{}'
     where private.demande_est_close(d.statut::text)
       and (d.nom is distinct from 'Anonymisé' or d.contact is not null or cardinality(d.pieces) > 0)
       and private.demande_close_le(d.id, d.statut::text, d.updated_at, d.created_at) < now() - make_interval(months => m);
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
  return jsonb_build_object('pieces_retirees', n_pie, 'demandes_anonymisees', n_dem, 'notifications_supprimees', n_not,
                            'consentements_supprimes', n_con);
end $$;
revoke all on function private.purge_donnees_expirees() from public, anon, authenticated;

commit;
