-- PROPOSÉE, non appliquée. Exploitation et reprise : sonde publique de santé.
-- RPC public.sante() -> {"ok": boolean, "version": text|null}, appelable par anon (page status.html).
--   * ok = la base répond ET les gardes de sauvegarde / restauration de 20261118161657 sont en place
--     (_garde, sauvegardes, sa_creer_sauvegarde, sa_restaurer) : détecte une restauration ou un rejeu incomplet.
--   * version = dernière migration enregistrée dans l'historique Supabase (identifiant technique, jamais une donnée personnelle) ; null si illisible.
--   * Aucune table métier lue, aucune donnée personnelle, aucun journal, aucune exception remontée au client : toute erreur donne ok = false.
--   * Aucune table par commune touchée : pas de politique RLS à ajouter (rien à isoler par commune_id).
-- Idempotente : peut être rejouée sans erreur.

create or replace function public.sante()
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $function$
declare
  v text;
  g boolean;
begin
  g := to_regprocedure('public._garde(text)') is not null
    and to_regprocedure('public.sa_creer_sauvegarde(text,text,text)') is not null
    and to_regprocedure('public.sa_restaurer(text,uuid)') is not null
    and to_regclass('public.sauvegardes') is not null;

  begin
    select max(version) into v from supabase_migrations.schema_migrations;
  exception when others then
    v := null;
  end;

  return jsonb_build_object('ok', g, 'version', v);
exception when others then
  return jsonb_build_object('ok', false, 'version', null);
end
$function$;

revoke all on function public.sante() from public;
grant execute on function public.sante() to anon, authenticated;
