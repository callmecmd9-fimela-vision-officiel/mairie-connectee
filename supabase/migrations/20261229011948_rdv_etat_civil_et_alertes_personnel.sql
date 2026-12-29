-- APPLIQUÉE en production, puis remplacée par 20261229012221_alertes_mairie (qui retire ces objets).
create policy rdvq_ec_sel on public.rdv_demandes for select to authenticated using (
  service = 'etat_civil' and exists (select 1 from public.profiles p where p.id = (select auth.uid())
    and p.actif and p.commune_id = rdv_demandes.commune_id and p.role::text = 'etat_civil'));

create policy rdvq_ec_upd on public.rdv_demandes for update to authenticated using (
  service = 'etat_civil' and exists (select 1 from public.profiles p where p.id = (select auth.uid())
    and p.actif and p.commune_id = rdv_demandes.commune_id and p.role::text = 'etat_civil'))
with check (
  service = 'etat_civil' and exists (select 1 from public.profiles p where p.id = (select auth.uid())
    and p.actif and p.commune_id = rdv_demandes.commune_id and p.role::text = 'etat_civil'));

create function private.notif_rdv_personnel() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  begin
    insert into public.notifications(commune_id, user_id, titre, corps, lien)
    select new.commune_id, p.id, 'Nouvelle demande de rendez-vous',
           new.numero || ' · souhaité le ' || coalesce(to_char(new.date_souhaitee, 'DD/MM/YYYY'), 'à préciser'), 'rdvq'
    from public.profiles p
    where p.commune_id = new.commune_id and p.actif
      and (p.role::text in ('secretariat', 'cabinet')
        or (p.role::text = 'maire' and new.service = 'maire')
        or (p.role::text = 'etat_civil' and new.service = 'etat_civil'));
  exception when others then
    raise warning 'notif_rdv_personnel: %', sqlerrm;
  end;
  return new;
end $$;
revoke all on function private.notif_rdv_personnel() from public, anon, authenticated;

create trigger notif_rdv_personnel after insert on public.rdv_demandes
for each row execute function private.notif_rdv_personnel();
