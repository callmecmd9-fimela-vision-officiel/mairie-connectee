-- Photos de signalements : la politique d'insertion du bucket signalements-photos lisait public.communes, fermee a anon par RLS (aucune photo n'a jamais pu etre envoyee).
-- Remplacee par une fonction SECURITY DEFINER qui repond seulement : commune ouverte aux signalements (oui/non). Appliquee en production le 2026-11-29 (version 20261129181505).
create or replace function public.commune_ouverte_signalements(p_id text)
returns boolean language sql stable security definer set search_path = ''
as $$ select exists (select 1 from public.communes c
       where c.id::text = p_id and c.statut in ('essai','actif')) $$;
revoke all on function public.commune_ouverte_signalements(text) from public;
grant execute on function public.commune_ouverte_signalements(text) to anon, authenticated;

drop policy if exists signalements_photos_commune_active on storage.objects;
create policy signalements_photos_commune_active on storage.objects
  for insert to anon, authenticated
  with check (bucket_id <> 'signalements-photos' or (
    name ~* '^[0-9a-f-]{36}/[0-9a-f-]{36}\.(webp|jpg)$'
    and public.commune_ouverte_signalements(split_part(name, '/', 1))));
