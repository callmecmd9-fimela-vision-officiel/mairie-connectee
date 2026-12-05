-- =====================================================================
-- Assistant virtuel - Lot 2 : durcissement (idempotent)
-- Corrige : écriture directe de la connexion par le client, rôles non contrôlés,
-- absence de quota par commune, absence de journal d'erreurs, purge non planifiée.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Quota quotidien par commune (modifiable seulement par service_role)
-- ---------------------------------------------------------------------
alter table public.assistant_configs add column if not exists quota_quotidien int not null default 2000;

do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'assistant_configs_quota_check') then
    alter table public.assistant_configs
      add constraint assistant_configs_quota_check check (quota_quotidien between 50 and 1000000);
  end if;
end;
$$;

-- ---------------------------------------------------------------------
-- 2. Contrôle de rôle dans la base (ADAPTER la liste des rôles à ton schéma)
-- ---------------------------------------------------------------------
create or replace function public.assistant_can_manage()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.profiles p
    where p.id = auth.uid() and coalesce(p.actif, true) and p.role::text = any (array['maire', 'admin_mairie'])
  )
$$;

revoke all on function public.assistant_can_manage() from public, anon;
grant execute on function public.assistant_can_manage() to authenticated, service_role;

-- ---------------------------------------------------------------------
-- 3. assistant_configs : plus d'INSERT ni de DELETE client, UPDATE limité aux messages
-- ---------------------------------------------------------------------
drop policy if exists assistant_configs_insert on public.assistant_configs;
drop policy if exists assistant_configs_update on public.assistant_configs;

create policy assistant_configs_update on public.assistant_configs
  for update to authenticated
  using (commune_id = public.assistant_current_commune_id() and public.assistant_can_manage())
  with check (commune_id = public.assistant_current_commune_id() and public.assistant_can_manage());

-- Droits de colonnes : le client ne voit ni ne modifie token_secret_id, actif, numéro, quota
revoke select, insert, update, delete on public.assistant_configs from authenticated;

grant select (
  commune_id, actif, canal, wa_phone_number_id, wa_waba_id, nom_assistant, message_accueil,
  message_fallback, langue, horaires, contact_tel, session_ttl_minutes, created_at, updated_at
) on public.assistant_configs to authenticated;

grant update (nom_assistant, message_accueil, message_fallback, langue, horaires, contact_tel, session_ttl_minutes)
  on public.assistant_configs to authenticated;

-- ---------------------------------------------------------------------
-- 4. assistant_menu_items : lecture pour la commune, écriture pour les rôles autorisés
-- ---------------------------------------------------------------------
drop policy if exists assistant_menu_items_all on public.assistant_menu_items;
drop policy if exists assistant_menu_items_select on public.assistant_menu_items;
drop policy if exists assistant_menu_items_insert on public.assistant_menu_items;
drop policy if exists assistant_menu_items_update on public.assistant_menu_items;
drop policy if exists assistant_menu_items_delete on public.assistant_menu_items;

create policy assistant_menu_items_select on public.assistant_menu_items
  for select to authenticated using (commune_id = public.assistant_current_commune_id());

create policy assistant_menu_items_insert on public.assistant_menu_items
  for insert to authenticated
  with check (commune_id = public.assistant_current_commune_id() and public.assistant_can_manage());

create policy assistant_menu_items_update on public.assistant_menu_items
  for update to authenticated
  using (commune_id = public.assistant_current_commune_id() and public.assistant_can_manage())
  with check (commune_id = public.assistant_current_commune_id() and public.assistant_can_manage());

create policy assistant_menu_items_delete on public.assistant_menu_items
  for delete to authenticated
  using (commune_id = public.assistant_current_commune_id() and public.assistant_can_manage());

-- ---------------------------------------------------------------------
-- 5. Journal d'erreurs et d'alertes (codes uniquement, aucune donnée personnelle)
-- ---------------------------------------------------------------------
create table if not exists public.assistant_erreurs (
  id uuid primary key default gen_random_uuid(),
  commune_id uuid references public.communes (id) on delete cascade,
  code text not null check (char_length(code) <= 60),
  created_at timestamptz not null default now()
);

create index if not exists idx_assistant_erreurs_commune_date on public.assistant_erreurs (commune_id, created_at desc);

alter table public.assistant_erreurs enable row level security;

drop policy if exists assistant_erreurs_select on public.assistant_erreurs;
create policy assistant_erreurs_select on public.assistant_erreurs
  for select to authenticated
  using (commune_id = public.assistant_current_commune_id() and public.assistant_can_manage());

revoke all on public.assistant_erreurs from anon;
revoke insert, update, delete on public.assistant_erreurs from authenticated;

-- ---------------------------------------------------------------------
-- 6. Purge étendue + planification pg_cron (si l'extension est disponible)
-- ---------------------------------------------------------------------
create or replace function public.assistant_purge_expired()
returns void
language sql
security definer
set search_path = public
as $$
  delete from public.assistant_rate_limits where fenetre < now() - interval '2 days';
  delete from public.assistant_conversations where expire_at < now() - interval '7 days';
  delete from public.assistant_messages where created_at < now() - interval '90 days';
  delete from public.assistant_erreurs where created_at < now() - interval '30 days';
$$;

revoke all on function public.assistant_purge_expired() from public, anon, authenticated;
grant execute on function public.assistant_purge_expired() to service_role;

do $$
begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    create extension if not exists pg_cron;
    if exists (select 1 from cron.job where jobname = 'assistant-purge') then
      perform cron.unschedule('assistant-purge');
    end if;
    perform cron.schedule('assistant-purge', '15 3 * * *', 'select public.assistant_purge_expired()');
  end if;
exception
  when others then
    raise notice 'pg_cron non planifié : % (activer l''extension puis rejouer ce bloc)', sqlerrm;
end;
$$;
