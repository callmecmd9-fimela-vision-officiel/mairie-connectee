-- Actes délivrés et organigramme : réservés au personnel. Appliqué en production le 2026-12-26 (version 20261226061505). Rejouable.

-- 1. Actes délivrés : la lecture « personnel » exige désormais un rôle, comme le dépôt.
alter policy docdel_staff_sel on storage.objects using (
  bucket_id = 'documents-delivres' and exists (
    select 1 from public.profiles p
    where p.id = (select auth.uid())
      and p.commune_id::text = split_part(objects.name, '/', 1)
      and p.role::text in ('maire','adjoint','cabinet','secretariat','agent','etat_civil','technique')));

-- 2. Organigramme et affectations : fermés aux comptes citoyens.
do $$ declare t text;
begin
  foreach t in array array['org_agent_affectations','org_roles','org_postes','org_role_droits','org_affectations'] loop
    execute format('drop policy if exists sans_citoyens on public.%I', t);
    execute format($p$create policy sans_citoyens on public.%I as restrictive for select to authenticated
      using (coalesce((select private.my_role()), 'citoyen') <> 'citoyen')$p$, t);
  end loop;
end $$;

-- 3. org_gest : un super admin hors plateforme reste dans sa commune.
do $$ declare d text := pg_get_functiondef('public.org_gest(text)'::regprocedure);
begin
  if position('c = private.my_commune()' in d) = 0 then
    execute replace(d, 'public.is_super_admin()', '(public.is_super_admin() and c = private.my_commune())');
  end if;
end $$;

