-- Retour arrière de 20261225121906_admin_mairie_mfa_serveur.
create or replace function public._garde_am(p_commune text)
returns void language plpgsql stable security definer set search_path = ''
as $$
begin
  if public.is_super_admin() then perform public._garde(p_commune); return; end if;
  if private.my_role()='admin_mairie'
     and p_commune is not distinct from (select p.commune_id::text from public.profiles p where p.id=(select auth.uid()) and coalesce(p.actif,false)) then
    return;
  end if;
  raise exception 'Accès refusé : administrateur de cette mairie requis' using errcode='42501';
end $$;
revoke all on function public._garde_am(text) from public, anon;
