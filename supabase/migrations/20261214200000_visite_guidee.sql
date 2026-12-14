-- Visite guidée de première connexion : mémorise, par utilisateur et par version de la présentation, qu'elle a été vue (valable sur tous ses appareils).
-- ADDITIF. Chaque utilisateur ne lit que sa propre ligne ; l'écriture passe uniquement par la RPC visite_guidee_marquer.
create table if not exists public.visite_guidee (
  user_id uuid not null references auth.users(id) on delete cascade,
  version integer not null check (version between 1 and 1000),
  vu_le timestamptz not null default now(),
  primary key (user_id, version)
);
alter table public.visite_guidee enable row level security;
revoke all on public.visite_guidee from public, anon, authenticated;
grant select on public.visite_guidee to authenticated;
drop policy if exists visite_guidee_lecture on public.visite_guidee;
create policy visite_guidee_lecture on public.visite_guidee for select to authenticated using (user_id = (select auth.uid()));

create or replace function public.visite_guidee_marquer(p_version integer) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if (select auth.uid()) is null or coalesce(((select auth.jwt()) ->> 'is_anonymous')::boolean, false) then raise exception 'Accès refusé.' using errcode = '42501'; end if;
  if p_version is null or p_version not between 1 and 1000 then raise exception 'Version invalide.'; end if;
  perform private.limiter('visite:' || (select auth.uid())::text, 30, interval '1 hour');
  insert into public.visite_guidee(user_id, version) values ((select auth.uid()), p_version) on conflict (user_id, version) do update set vu_le = now();
end $$;
revoke all on function public.visite_guidee_marquer(integer) from public, anon;
grant execute on function public.visite_guidee_marquer(integer) to authenticated;
