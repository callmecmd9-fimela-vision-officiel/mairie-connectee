-- Assistant virtuel : revue d'idempotence n°3 - cycle de vie du token (appliquée sur Supabase le 5 déc. 2026)

-- 1. set_token rejouable : si un secret du même nom existe déjà (config supprimée puis recréée, appel interrompu), il est repris
create or replace function public.assistant_set_token(p_commune uuid, p_token text)
returns void language plpgsql security definer set search_path = public, vault as $$
declare v_id uuid;
begin
  select token_secret_id into v_id from public.assistant_configs where commune_id = p_commune for update;
  if not found then raise exception 'config assistant introuvable'; end if;
  if v_id is null then
    select s.id into v_id from vault.secrets s where s.name = 'assistant_wa_' || p_commune::text;
  end if;
  if v_id is null then
    v_id := vault.create_secret(p_token, 'assistant_wa_' || p_commune::text, 'Token WhatsApp de la commune');
  else
    perform vault.update_secret(v_id, p_token);
  end if;
  update public.assistant_configs set token_secret_id = v_id where commune_id = p_commune;
end $$;

-- 2. Cycle de vie : le token WhatsApp ne survit pas à la suppression de la configuration (plus de secret orphelin)
create or replace function public.assistant_supprimer_secret()
returns trigger language plpgsql security definer set search_path = public, vault as $$
begin
  delete from vault.secrets where id = old.token_secret_id or name = 'assistant_wa_' || old.commune_id::text;
  return old;
end $$;
revoke execute on function public.assistant_supprimer_secret() from public, anon, authenticated;

drop trigger if exists trg_assistant_configs_secret on public.assistant_configs;
create trigger trg_assistant_configs_secret
  after delete on public.assistant_configs
  for each row execute function public.assistant_supprimer_secret();
