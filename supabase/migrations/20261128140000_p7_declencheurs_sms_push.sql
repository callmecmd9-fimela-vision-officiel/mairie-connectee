-- APPLIQUÉE en production le 2026-11-29 (version 20261128140000), enregistrée dans supabase_migrations.
-- P7 — Déclencheurs de sms-dispatch (pg_cron) et push-send (trigger) (PROPOSÉE, NON APPLIQUÉE).
-- Constat prod 29/11/2026 : sms-dispatch et push-send ne sont PAS déployées ; aucun cron ni webhook ne les appelle ; sms_parametres, sms_outbox,
-- push_subscriptions et citoyen_notifications sont vides. Même schéma que le cron purge-pieces existant (net.http_post + secret dans le Vault).
-- INERTE tant que les secrets Vault « sms_dispatch_secret » et « push_webhook_secret » n'existent pas : sans eux, rien n'est appelé.
-- Additive : aucun DROP ni DELETE. Rejouable. Ordre d'activation : docs/HYGIENE_TECHNIQUE_P7.md § e.
-- Dépend de : extensions pg_cron, pg_net, supabase_vault (présentes en prod) ; public.sms_outbox ; public.citoyen_notifications.

-- 1. SMS : toutes les minutes, uniquement s'il y a un SMS à envoyer ET que le secret existe.
select cron.schedule(
  'sms-dispatch',
  '* * * * *',
  $cron$select net.http_post(
    url := 'https://aiqegpijisspankpkwfj.supabase.co/functions/v1/sms-dispatch',
    headers := jsonb_build_object('Content-Type', 'application/json',
      'x-sms-secret', (select decrypted_secret from vault.decrypted_secrets where name = 'sms_dispatch_secret')),
    body := '{}'::jsonb)
  where exists (select 1 from vault.decrypted_secrets where name = 'sms_dispatch_secret')
    and exists (select 1 from public.sms_outbox where statut = 'en_attente' and next_try_at <= now())$cron$
);

-- 2. Push : à chaque nouvelle notification citoyen, appel de push-send avec la forme « Database Webhook INSERT » attendue par la fonction.
--    Ne bloque jamais l'insertion (erreur réseau ou secret absent = on continue).
create or replace function private.push_notifier() returns trigger
language plpgsql security definer set search_path = '' as $$
declare v_secret text;
begin
  select decrypted_secret into v_secret from vault.decrypted_secrets where name = 'push_webhook_secret';
  if v_secret is null then return new; end if;
  begin
    perform net.http_post(
      url := 'https://aiqegpijisspankpkwfj.supabase.co/functions/v1/push-send',
      headers := jsonb_build_object('Content-Type', 'application/json', 'x-push-secret', v_secret),
      body := jsonb_build_object('type', 'INSERT', 'table', 'citoyen_notifications', 'record', to_jsonb(new)));
  exception when others then
    null;
  end;
  return new;
end $$;
revoke all on function private.push_notifier() from public, anon, authenticated;

do $t$
begin
  if not exists (select 1 from pg_trigger where tgrelid = 'public.citoyen_notifications'::regclass and tgname = 'trg_push_notifier') then
    create trigger trg_push_notifier after insert on public.citoyen_notifications
      for each row execute function private.push_notifier();
  end if;
end $t$;
