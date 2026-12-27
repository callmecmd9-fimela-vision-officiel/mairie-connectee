-- Demandes closes et signalements déclarés/classés : lecture seule. Appliqué en production le 2026-12-27 (version 20261227002836).
create or replace function private.bloque_demande_close() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if old.statut::text in ('cloturee','rejetee','retire') and coalesce(private.my_role()::text, 'citoyen') <> 'citoyen'
     and (to_jsonb(new) - 'updated_at') is distinct from (to_jsonb(old) - 'updated_at') then
    raise exception 'Dossier clos : modification impossible' using errcode = '42501';
  end if;
  return new;
end $$;
create or replace function private.bloque_signalement_clos() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if old.statut::text in ('declare','classe') and new.statut is distinct from old.statut and private.my_role() is not null then
    raise exception 'Signalement clos : modification impossible' using errcode = '42501';
  end if;
  return new;
end $$;
revoke all on function private.bloque_demande_close(), private.bloque_signalement_clos() from public, anon, authenticated;
drop trigger if exists demande_close on public.demandes;
create trigger demande_close before update on public.demandes for each row execute function private.bloque_demande_close();
drop trigger if exists signalement_clos on public.signalements_ec;
create trigger signalement_clos before update on public.signalements_ec for each row execute function private.bloque_signalement_clos();
