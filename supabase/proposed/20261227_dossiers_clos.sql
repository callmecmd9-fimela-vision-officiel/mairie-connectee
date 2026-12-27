-- Une demande close n'est plus modifiable par le personnel. PROPOSÉ, non appliqué. Rejouable.
-- Les tâches sans session (cron, service) et les comptes citoyens ne sont pas concernés.
create or replace function private.bloque_demande_close() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if old.statut::text in ('cloturee','rejetee','retire') and coalesce(private.my_role(), 'citoyen') <> 'citoyen'
     and (to_jsonb(new) - 'updated_at') is distinct from (to_jsonb(old) - 'updated_at') then
    raise exception 'Dossier clos : modification impossible' using errcode = '42501';
  end if;
  return new;
end $$;
drop trigger if exists demande_close on public.demandes;
create trigger demande_close before update on public.demandes for each row execute function private.bloque_demande_close();
