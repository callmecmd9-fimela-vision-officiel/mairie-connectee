-- PROPOSÉE, non appliquée. Idempotente. Déployer D'ABORD js/signalements.js.
begin;

-- Point 2 : sa_mdp_statuts exige is_super_admin() (compte actif et double authentification).
create or replace function public.sa_mdp_statuts()
returns table (user_id uuid, email text, role text, commune_id text, password_changed_at timestamptz,
  jours_ecoules int, jours_restants int, expire boolean)
language plpgsql security definer set search_path = '' as $$
begin
  if not coalesce(public.is_super_admin(), false) then
    raise exception 'acces_refuse' using errcode = '42501';
  end if;
  return query
  select p.id, u.email::text, p.role::text, p.commune_id::text, pp.password_changed_at,
         greatest(0, floor(extract(epoch from (now() - pp.password_changed_at)) / 86400))::int,
         greatest(0, 30 - greatest(0, floor(extract(epoch from (now() - pp.password_changed_at)) / 86400))::int),
         floor(extract(epoch from (now() - pp.password_changed_at)) / 86400) >= 30
  from public.profiles p
  join auth.users u on u.id = p.id
  left join public.user_password_policy pp on pp.user_id = p.id
  order by pp.password_changed_at asc nulls first;
end;
$$;
revoke all on function public.sa_mdp_statuts() from public, anon;
grant execute on function public.sa_mdp_statuts() to authenticated;

-- Point 4 : photos de signalement privées, lisibles par le personnel habilité de la même commune.
update storage.buckets set public = false where id = 'signalements-photos';

drop policy if exists signalements_photos_lecture on storage.objects;
create policy signalements_photos_lecture on storage.objects for select to authenticated
  using (bucket_id = 'signalements-photos'
    and (select private.can('{maire,adjoint,cabinet,secretariat,technique}'::text[]))
    and (storage.foldername(name))[1] = (select private.my_commune())::text);
-- Garde-fous : neutralisent toute ancienne règle de lecture plus large sur cet espace.
drop policy if exists signalements_photos_limite on storage.objects;
create policy signalements_photos_limite on storage.objects as restrictive for select to authenticated
  using (bucket_id <> 'signalements-photos'
    or ((select private.can('{maire,adjoint,cabinet,secretariat,technique}'::text[]))
      and (storage.foldername(name))[1] = (select private.my_commune())::text));
drop policy if exists signalements_photos_anonyme on storage.objects;
create policy signalements_photos_anonyme on storage.objects as restrictive for select to anon
  using (bucket_id <> 'signalements-photos');
commit;
