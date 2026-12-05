-- Assistant virtuel : durcissement final (appliquée sur Supabase le 5 déc. 2026)

-- 1. Fonctions SECURITY DEFINER et déclencheurs : search_path vide (toutes les références sont qualifiées).
--    Le rôle authenticated peut créer des objets temporaires (pg_temp est cherché en premier) : un chemin vide ferme cette voie.
do $$
declare p record;
begin
  for p in
    select oid from pg_proc
    where pronamespace = 'public'::regnamespace
      and (proname like 'assistant\_%' escape '\' or proname = 'demandes_notifier_assistant')
  loop
    execute format('alter function %s set search_path = %L', p.oid::regprocedure, '');
  end loop;
end $$;

-- 2. Politiques inertes supprimées : les clients n'ont aucun droit de lecture sur ces deux tables (refus par défaut, sans ambiguïté)
drop policy if exists assistant_conversations_select on public.assistant_conversations;
drop policy if exists assistant_messages_select on public.assistant_messages;

-- 3. Menu : seules les colonnes éditables sont modifiables par les gestionnaires (ni id, ni commune_id, ni dates)
revoke update on public.assistant_menu_items from authenticated;
grant update (code, parent_code, libelle, action, reponse, ordre, actif) on public.assistant_menu_items to authenticated;
