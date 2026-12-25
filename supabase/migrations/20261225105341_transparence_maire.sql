-- Appliquée en production le 2026-12-25 (version 20261225105341 du journal Supabase) ; source : supabase/proposed/20261227_transparence_maire.sql.
-- Activation de la transparence par le maire — PROPOSÉE, non appliquée. Idempotente.
-- À appliquer APRÈS 20261226_transparence.sql.
alter table public.transparence_reglages add column if not exists active_par uuid;

create or replace function public.transparence_etat() returns boolean
language plpgsql stable security definer set search_path = '' as $$
begin
  if private.my_role() is distinct from 'maire' or private.my_commune() is null then
    raise exception 'Réservé au maire' using errcode = '42501';
  end if;
  return exists(select 1 from public.transparence_reglages where commune_id = private.my_commune());
end $$;

create or replace function public.transparence_activer(p_actif boolean) returns boolean
language plpgsql security definer set search_path = '' as $$
begin
  if private.my_role() is distinct from 'maire' or private.my_commune() is null then
    raise exception 'Réservé au maire' using errcode = '42501';
  end if;
  if p_actif is null then raise exception 'Valeur obligatoire' using errcode = '22004'; end if;
  if p_actif then
    insert into public.transparence_reglages(commune_id, active_par)
    values (private.my_commune(), auth.uid()) on conflict (commune_id) do nothing;
  else
    delete from public.transparence_reglages where commune_id = private.my_commune();
  end if;
  return p_actif;
end $$;

revoke all on function public.transparence_etat() from public, anon;
revoke all on function public.transparence_activer(boolean) from public, anon;
grant execute on function public.transparence_etat() to authenticated;
grant execute on function public.transparence_activer(boolean) to authenticated;
