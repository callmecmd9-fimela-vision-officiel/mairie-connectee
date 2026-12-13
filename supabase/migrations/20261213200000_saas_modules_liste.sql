-- Liste des modules optionnels par commune, pour l'espace SaaS (compte plateforme + MFA). Lecture seule, additif.
create or replace function public.saas_modules_liste() returns table(commune_id uuid, code text, actif boolean)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform private.pgarde(array['proprietaire','admin','finance']);
  return query select m.commune_id, m.code, m.actif from public.commune_modules m;
end $$;
revoke all on function public.saas_modules_liste() from public, anon;
grant execute on function public.saas_modules_liste() to authenticated;
