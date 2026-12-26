-- Annule 20261226061505 (à n'utiliser qu'en cas de blocage : rouvre la faille).
alter policy docdel_staff_sel on storage.objects using (bucket_id = 'documents-delivres' and exists (select 1 from public.profiles p where p.id = (select auth.uid()) and p.commune_id::text = split_part(objects.name, '/', 1)));
drop policy if exists sans_citoyens on public.org_agent_affectations;
drop policy if exists sans_citoyens on public.org_roles;
drop policy if exists sans_citoyens on public.org_postes;
drop policy if exists sans_citoyens on public.org_role_droits;
drop policy if exists sans_citoyens on public.org_affectations;
do $$ begin execute replace(pg_get_functiondef('public.org_gest(text)'::regprocedure), '(public.is_super_admin() and c = private.my_commune())', 'public.is_super_admin()'); end $$;
