-- Toute nouvelle table du schéma public perd automatiquement les droits TRUNCATE, REFERENCES et TRIGGER pour anon et authenticated
-- (TRUNCATE ignore la sécurité par ligne). Couvre aussi les tables créées depuis le tableau de bord Supabase.
-- Sans risque pour les migrations : toute erreur de retrait est signalée en avertissement et ne bloque jamais la création de la table.
-- Idempotent. Retour arrière : drop event trigger zz_retirer_droits_dangereux; drop function private.retirer_droits_dangereux();
begin;
create or replace function private.retirer_droits_dangereux() returns event_trigger
language plpgsql security definer set search_path = '' as $$
declare r record;
begin
  for r in select object_identity from pg_event_trigger_ddl_commands()
           where command_tag in ('CREATE TABLE','CREATE TABLE AS') and schema_name = 'public' loop
    begin
      execute format('revoke truncate, references, trigger on table %s from anon, authenticated', r.object_identity);
    exception when others then
      raise warning 'retirer_droits_dangereux: % (%)', r.object_identity, sqlerrm;
    end;
  end loop;
end $$;
revoke all on function private.retirer_droits_dangereux() from public, anon, authenticated;
drop event trigger if exists zz_retirer_droits_dangereux;
create event trigger zz_retirer_droits_dangereux on ddl_command_end when tag in ('CREATE TABLE','CREATE TABLE AS') execute function private.retirer_droits_dangereux();
commit;
