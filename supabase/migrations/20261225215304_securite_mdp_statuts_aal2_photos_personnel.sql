-- Sécurité : mots de passe, statuts, aal2, photos du personnel. Appliquée en production le 2026-12-25.
-- Copie fidèle de supabase_migrations.schema_migrations (version 20261225215304), récupérée le 2026-12-28.
do $m$
declare src text; avant text; n integer;
begin
  src := pg_get_functiondef('public.sa_mdp_statuts()'::regprocedure);
  avant := 'or not exists (select 1 from public.profiles p where p.id = auth.uid() and p.role::text = ''super_admin'')';
  if position(avant in src) = 0 then raise exception 'Texte attendu absent dans sa_mdp_statuts'; end if;
  execute replace(src, avant, 'or not public.is_super_admin()');
end $m$;

create policy sigph_staff_sel on storage.objects for select to authenticated using (
  bucket_id = 'signalements-photos'
  and (
    (select public.is_super_admin())
    or exists (
      select 1 from public.profiles p
      where p.id = (select auth.uid()) and p.actif and p.role <> 'citoyen'
        and p.commune_id::text = split_part(objects.name, '/', 1)
    )
  )
);
