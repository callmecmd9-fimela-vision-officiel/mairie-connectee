-- Assistant de chat du portail (Edge Function assistant-chat) : limitation de débit appelable par la fonction (service_role uniquement).
-- Additif : une seule fonction, qui délègue à private.limiter (le schéma private n'est pas exposé par l'API). Aucune table, aucune donnée.
create or replace function public.assistant_chat_limiter(p_cle text, p_max integer, p_fenetre interval)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if left(coalesce(p_cle, ''), 15) <> 'assistant-chat:' then
    raise exception 'Clé de limitation invalide' using errcode = '22023';
  end if;
  perform private.limiter(p_cle, p_max, p_fenetre);
end $$;

revoke all on function public.assistant_chat_limiter(text, integer, interval) from public, anon, authenticated;
grant execute on function public.assistant_chat_limiter(text, integer, interval) to service_role;
