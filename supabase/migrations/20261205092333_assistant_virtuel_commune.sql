-- =====================================================================
-- Assistant virtuel par commune (WhatsApp Cloud API) - Mairie Connectée
-- Idempotent. Hypothèses à vérifier avant exécution :
--   1) public.communes(id uuid) existe
--   2) public.profiles(id uuid = auth.uid(), commune_id uuid) existe
--   Si tu as déjà un helper RLS (ex. current_commune_id()), remplace le corps
--   de public.assistant_current_commune_id() pour l'appeler.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 0. Helpers
-- ---------------------------------------------------------------------
create or replace function public.assistant_set_updated_at()
returns trigger
language plpgsql
as $$
begin
  new.updated_at := now();
  return new;
end;
$$;

-- Commune de l'utilisateur connecté : helper existant de la plateforme (profil actif uniquement)
create or replace function public.assistant_current_commune_id()
returns uuid
language sql
stable
security definer
set search_path = public
as $$
  select private.my_commune()
$$;

revoke all on function public.assistant_current_commune_id() from public, anon;
grant execute on function public.assistant_current_commune_id() to authenticated, service_role;

-- ---------------------------------------------------------------------
-- 1. Configuration de l'assistant (1 ligne par commune)
-- ---------------------------------------------------------------------
create table if not exists public.assistant_configs (
  commune_id uuid primary key references public.communes (id) on delete cascade,
  actif boolean not null default false,
  canal text not null default 'whatsapp' check (canal in ('whatsapp')),
  wa_phone_number_id text unique,
  wa_waba_id text,
  token_secret_id uuid, -- référence vers vault.secrets (jamais le token en clair)
  nom_assistant text not null default 'Assistant de la mairie',
  message_accueil text not null default 'Bonjour ! Comment puis-je vous aider ?',
  message_fallback text not null default 'Je n''ai pas compris. Répondez avec un numéro du menu.',
  langue text not null default 'fr',
  horaires text,
  contact_tel text,
  session_ttl_minutes int not null default 30 check (session_ttl_minutes between 5 and 1440),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

drop trigger if exists trg_assistant_configs_updated on public.assistant_configs;
create trigger trg_assistant_configs_updated
  before update on public.assistant_configs
  for each row execute function public.assistant_set_updated_at();

-- ---------------------------------------------------------------------
-- 2. Menu (le "switch case" piloté par les données, par commune)
-- ---------------------------------------------------------------------
create table if not exists public.assistant_menu_items (
  id uuid primary key default gen_random_uuid(),
  commune_id uuid not null references public.communes (id) on delete cascade,
  code text not null, -- "1", "2", "2.1"
  parent_code text, -- null = menu principal
  libelle text not null check (char_length(libelle) <= 24), -- limite des lignes de liste WhatsApp
  action text not null check (action in ('MENU', 'REPONSE', 'SUIVI_DEMANDE', 'HORAIRES', 'CONTACT', 'TARIFS', 'HUMAIN')),
  reponse text,
  ordre int not null default 0,
  actif boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (commune_id, code)
);

create index if not exists idx_assistant_menu_items_commune on public.assistant_menu_items (commune_id, parent_code, ordre);

drop trigger if exists trg_assistant_menu_items_updated on public.assistant_menu_items;
create trigger trg_assistant_menu_items_updated
  before update on public.assistant_menu_items
  for each row execute function public.assistant_set_updated_at();

-- Menu par défaut à la création de la config d'une commune
create or replace function public.assistant_seed_menu()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.assistant_menu_items (commune_id, code, libelle, action, ordre)
  values
    (new.commune_id, '1', 'Suivre ma demande', 'SUIVI_DEMANDE', 1),
    (new.commune_id, '2', 'Horaires et contact', 'HORAIRES', 2),
    (new.commune_id, '3', 'Tarifs des démarches', 'TARIFS', 3),
    (new.commune_id, '4', 'Parler à un agent', 'HUMAIN', 4)
  on conflict (commune_id, code) do nothing;
  return new;
end;
$$;

drop trigger if exists trg_assistant_configs_seed on public.assistant_configs;
create trigger trg_assistant_configs_seed
  after insert on public.assistant_configs
  for each row execute function public.assistant_seed_menu();

-- ---------------------------------------------------------------------
-- 3. Conversations (état de la machine à états) - aucun numéro en clair
-- ---------------------------------------------------------------------
create table if not exists public.assistant_conversations (
  id uuid primary key default gen_random_uuid(),
  commune_id uuid not null references public.communes (id) on delete cascade,
  contact_hash text not null, -- HMAC(commune_id:msisdn), calculé par l'Edge Function
  etat text not null default 'ACCUEIL',
  contexte jsonb not null default '{}'::jsonb,
  derniere_activite timestamptz not null default now(),
  expire_at timestamptz not null default now() + interval '30 minutes',
  created_at timestamptz not null default now(),
  unique (commune_id, contact_hash)
);

create index if not exists idx_assistant_conversations_expire on public.assistant_conversations (expire_at);

-- ---------------------------------------------------------------------
-- 4. Journal des messages (idempotence + audit, sans contenu)
-- ---------------------------------------------------------------------
create table if not exists public.assistant_messages (
  id uuid primary key default gen_random_uuid(),
  commune_id uuid not null references public.communes (id) on delete cascade,
  conversation_id uuid references public.assistant_conversations (id) on delete set null,
  wa_message_id text not null,
  direction text not null check (direction in ('in', 'out')),
  type text,
  action text,
  statut text not null default 'recu',
  created_at timestamptz not null default now(),
  unique (commune_id, wa_message_id) -- Meta peut renvoyer le même webhook : on ignore les doublons
);

create index if not exists idx_assistant_messages_commune_date on public.assistant_messages (commune_id, created_at desc);

-- ---------------------------------------------------------------------
-- 5. Limitation de débit (fenêtre fixe)
-- ---------------------------------------------------------------------
create table if not exists public.assistant_rate_limits (
  commune_id uuid not null references public.communes (id) on delete cascade,
  contact_hash text not null,
  fenetre timestamptz not null,
  nb int not null default 0,
  primary key (commune_id, contact_hash, fenetre)
);

create or replace function public.assistant_rate_limit_hit(
  p_commune uuid,
  p_contact_hash text,
  p_max int default 20,
  p_window_seconds int default 60
)
returns boolean -- true = limite dépassée
language plpgsql
security definer
set search_path = public
as $$
declare
  v_fenetre timestamptz := to_timestamp(floor(extract(epoch from now()) / p_window_seconds) * p_window_seconds);
  v_nb int;
begin
  insert into public.assistant_rate_limits (commune_id, contact_hash, fenetre, nb)
  values (p_commune, p_contact_hash, v_fenetre, 1)
  on conflict (commune_id, contact_hash, fenetre) do update set nb = public.assistant_rate_limits.nb + 1
  returning nb into v_nb;
  return v_nb > p_max;
end;
$$;

-- ---------------------------------------------------------------------
-- 6. Token WhatsApp dans Supabase Vault (service_role uniquement)
-- ---------------------------------------------------------------------
create or replace function public.assistant_set_token(p_commune uuid, p_token text)
returns void
language plpgsql
security definer
set search_path = public, vault
as $$
declare
  v_id uuid;
begin
  select token_secret_id into v_id from public.assistant_configs where commune_id = p_commune;
  if not found then
    raise exception 'config assistant introuvable';
  end if;
  if v_id is null then
    v_id := vault.create_secret(p_token, 'assistant_wa_' || p_commune::text, 'Token WhatsApp de la commune');
    update public.assistant_configs set token_secret_id = v_id where commune_id = p_commune;
  else
    perform vault.update_secret(v_id, p_token);
  end if;
end;
$$;

create or replace function public.assistant_get_token(p_commune uuid)
returns text
language sql
security definer
set search_path = public, vault
as $$
  select ds.decrypted_secret
  from vault.decrypted_secrets ds
  join public.assistant_configs c on c.token_secret_id = ds.id
  where c.commune_id = p_commune
$$;

revoke all on function public.assistant_set_token(uuid, text) from public, anon, authenticated;
revoke all on function public.assistant_get_token(uuid) from public, anon, authenticated;
revoke all on function public.assistant_rate_limit_hit(uuid, text, int, int) from public, anon, authenticated;
grant execute on function public.assistant_set_token(uuid, text) to service_role;
grant execute on function public.assistant_get_token(uuid) to service_role;
grant execute on function public.assistant_rate_limit_hit(uuid, text, int, int) to service_role;

-- ---------------------------------------------------------------------
-- 7. RLS : isolation stricte par commune_id
-- ---------------------------------------------------------------------
alter table public.assistant_configs enable row level security;
alter table public.assistant_menu_items enable row level security;
alter table public.assistant_conversations enable row level security;
alter table public.assistant_messages enable row level security;
alter table public.assistant_rate_limits enable row level security;

-- configs : lecture/écriture par la commune (pas de suppression côté client)
drop policy if exists assistant_configs_select on public.assistant_configs;
create policy assistant_configs_select on public.assistant_configs
  for select to authenticated using (commune_id = public.assistant_current_commune_id());

drop policy if exists assistant_configs_insert on public.assistant_configs;
create policy assistant_configs_insert on public.assistant_configs
  for insert to authenticated with check (commune_id = public.assistant_current_commune_id());

drop policy if exists assistant_configs_update on public.assistant_configs;
create policy assistant_configs_update on public.assistant_configs
  for update to authenticated
  using (commune_id = public.assistant_current_commune_id())
  with check (commune_id = public.assistant_current_commune_id());

-- menu : CRUD par la commune
drop policy if exists assistant_menu_items_all on public.assistant_menu_items;
create policy assistant_menu_items_all on public.assistant_menu_items
  for all to authenticated
  using (commune_id = public.assistant_current_commune_id())
  with check (commune_id = public.assistant_current_commune_id());

-- conversations et messages : lecture seule pour la commune, écriture par service_role (Edge Function)
drop policy if exists assistant_conversations_select on public.assistant_conversations;
create policy assistant_conversations_select on public.assistant_conversations
  for select to authenticated using (commune_id = public.assistant_current_commune_id());

drop policy if exists assistant_messages_select on public.assistant_messages;
create policy assistant_messages_select on public.assistant_messages
  for select to authenticated using (commune_id = public.assistant_current_commune_id());

-- rate_limits : aucune policy = inaccessible aux clients

-- Défense en profondeur sur les droits de table
revoke all on public.assistant_configs, public.assistant_menu_items, public.assistant_conversations,
  public.assistant_messages, public.assistant_rate_limits from anon;
revoke insert, update, delete on public.assistant_conversations, public.assistant_messages from authenticated;
revoke all on public.assistant_rate_limits from authenticated;

-- ---------------------------------------------------------------------
-- 8. Purge (rétention) - à planifier avec pg_cron si l'extension est active
-- ---------------------------------------------------------------------
create or replace function public.assistant_purge_expired()
returns void
language sql
security definer
set search_path = public
as $$
  delete from public.assistant_rate_limits where fenetre < now() - interval '1 day';
  delete from public.assistant_conversations where expire_at < now() - interval '7 days';
  delete from public.assistant_messages where created_at < now() - interval '90 days';
$$;

revoke all on function public.assistant_purge_expired() from public, anon, authenticated;
grant execute on function public.assistant_purge_expired() to service_role;

-- select cron.schedule('assistant-purge', '15 3 * * *', 'select public.assistant_purge_expired()');
