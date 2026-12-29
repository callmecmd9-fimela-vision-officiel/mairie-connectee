-- Alertes du personnel et rendez-vous par service. APPLIQUÉE en production. Rejouable.
create or replace function private.alerte_demande() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  begin
    insert into public.notifications(commune_id, user_id, titre, corps, lien)
    select new.commune_id, p.id, 'Nouvelle demande citoyenne',
           coalesce(new.num_suivi, new.numero, '') , 'demande:' || new.id
    from public.profiles p
    where p.commune_id = new.commune_id and coalesce(p.actif, true)
      and (p.role::text in ('maire','secretariat') or p.role::text = new.service::text);
  exception when others then null; -- l’envoi de l’habitant ne doit jamais échouer à cause de l’alerte
  end;
  return null;
end $$;
create or replace function private.alerte_signalement() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  begin
    insert into public.notifications(commune_id, user_id, titre, corps, lien)
    select new.commune_id, p.id, 'Nouveau signalement citoyen', coalesce(new.categorie::text, ''), 'signalements'
    from public.profiles p
    where p.commune_id = new.commune_id and coalesce(p.actif, true)
      and p.role::text in ('maire','adjoint','cabinet','secretariat','technique');
  exception when others then null;
  end;
  return null;
end $$;
revoke all on function private.alerte_demande(), private.alerte_signalement() from public, anon, authenticated;
drop trigger if exists alerte_demande on public.demandes;
create trigger alerte_demande after insert on public.demandes for each row execute function private.alerte_demande();
drop trigger if exists alerte_signalement on public.signalements_citoyens;
create trigger alerte_signalement after insert on public.signalements_citoyens for each row execute function private.alerte_signalement();
-- Rendez-vous : le service demandé voit et traite les siens.
drop policy if exists rdvq_service_sel on public.rdv_demandes;
create policy rdvq_service_sel on public.rdv_demandes for select to authenticated using (exists (
  select 1 from public.profiles p where p.id = (select auth.uid()) and p.commune_id = rdv_demandes.commune_id
    and coalesce(p.actif, true) and p.role::text <> 'citoyen' and p.role::text = rdv_demandes.service));
drop policy if exists rdvq_service_upd on public.rdv_demandes;
create policy rdvq_service_upd on public.rdv_demandes for update to authenticated using (exists (
  select 1 from public.profiles p where p.id = (select auth.uid()) and p.commune_id = rdv_demandes.commune_id
    and coalesce(p.actif, true) and p.role::text <> 'citoyen' and p.role::text = rdv_demandes.service));

create or replace function private.alerte_rdv() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  begin
    insert into public.notifications(commune_id, user_id, titre, corps, lien)
    select new.commune_id, p.id, 'Nouvelle demande de rendez-vous',
           'Souhaité le ' || to_char(new.date_souhaitee, 'DD/MM/YYYY'), 'rendezvous'
    from public.profiles p
    where p.commune_id = new.commune_id and coalesce(p.actif, true) and p.role::text <> 'citoyen'
      and (p.role::text in ('maire','cabinet','secretariat') or p.role::text = new.service::text);
  exception when others then null;
  end;
  return null;
end $$;
revoke all on function private.alerte_rdv() from public, anon, authenticated;
drop trigger if exists alerte_rdv on public.rdv_demandes;
create trigger alerte_rdv after insert on public.rdv_demandes for each row execute function private.alerte_rdv();

-- Remplace le déclencheur et les règles de 20261229011948 (évite les alertes en double).
drop trigger if exists notif_rdv_personnel on public.rdv_demandes;
drop function if exists private.notif_rdv_personnel();
drop policy if exists rdvq_ec_sel on public.rdv_demandes;
drop policy if exists rdvq_ec_upd on public.rdv_demandes;
