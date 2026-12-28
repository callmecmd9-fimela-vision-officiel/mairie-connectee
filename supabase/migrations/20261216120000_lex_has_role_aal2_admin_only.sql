-- Dictionnaire municipal (lexicon) : appliquée en production le 2026-12-16 (version 20261216120000).
-- Copie fidèle de supabase_migrations.schema_migrations, récupérée le 2026-12-28.
-- Rattrapage : cette correction a été appliquée en base le 2026-12-16 hors historique de migrations.
-- Problème corrigé : l'exigence aal2 (A2F) s'appliquait à tous les appelants dès que 'lex_admin'
-- figurait dans la liste p_roles testée (ex. politique d'insertion de lex_contributions),
-- ce qui bloquait les contributeurs sans A2F. L'exigence aal2 ne porte plus que sur le rôle lex_admin.
-- Idempotent : identique à la définition live.

create or replace function public.lex_has_role(
  p_commune_id uuid,
  p_roles text[] default array['lex_reader','lex_contributor','lex_validator','lex_arbitrator','lex_manager','lex_admin']
)
returns boolean
language sql
stable
security definer
set search_path to ''
as $function$
  select auth.uid() is not null
    and public.lex_current_user_is_active()
    and exists (
      select 1 from public.profiles p
      where p.id = auth.uid() and p.actif is true and p.commune_id = p_commune_id
    )
    and exists (
      select 1 from public.lex_user_roles r
      where r.commune_id = p_commune_id
        and r.user_id = auth.uid()
        and r.role = any(p_roles)
        and r.revoked_at is null
        and (r.expires_at is null or r.expires_at > now())
        and (r.role <> 'lex_admin'
             or coalesce((select auth.jwt() ->> 'aal'), '') = 'aal2')
    );
$function$;
revoke all on function public.lex_has_role(uuid, text[]) from public, anon;
grant execute on function public.lex_has_role(uuid, text[]) to authenticated, service_role;
