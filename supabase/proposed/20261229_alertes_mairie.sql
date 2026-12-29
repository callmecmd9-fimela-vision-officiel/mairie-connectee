-- Alertes du personnel et rendez-vous par service. PROPOSÉ, non appliqué. Rejouable.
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
-- Rendez-vous : voir 20270101_rdv_parcours.sql
