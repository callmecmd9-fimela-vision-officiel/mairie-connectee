-- MAIRIE AI — tables d'exécution (Cahier v1.0 §10.1), RLS dès la création.
-- Additif et idempotent : 6 tables nouvelles, vides, non utilisées par assistant-chat (flag legacy).
-- Les 5 scripts RLS annoncés n'ont jamais été fournis : cette migration est une conception neuve,
-- alignée sur les fonctions réelles private.my_commune() / private.my_role().
-- TODO: vérifier colonnes exactes avec le Cahier §10.1 (aucune source SQL reçue).
-- TODO: vérifier rôles d'administration de commune : admin_commune / responsable_commune n'existent pas ;
--       on utilise admin_mairie et maire (profiles.role réels).
-- TODO: décider la durée de rétention de ai_turn_metrics (aucune purge posée).

create table if not exists public.ai_intents (
  id uuid primary key default gen_random_uuid(),
  scope text not null default 'global',
  commune_id uuid references public.communes(id) on delete cascade,
  code text not null,
  label_fr text not null,
  enabled boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint ai_intents_scope_check check (
    (scope = 'global' and commune_id is null) or (scope = 'commune' and commune_id is not null)),
  constraint ai_intents_code_check check (code ~ '^[a-z][a-z0-9_]{1,63}$')
);
create unique index if not exists ai_intents_code_uniq
  on public.ai_intents (coalesce(commune_id, '00000000-0000-0000-0000-000000000000'::uuid), code);

create table if not exists public.ai_utterances (
  id uuid primary key default gen_random_uuid(),
  intent_id uuid not null references public.ai_intents(id) on delete cascade,
  language text not null check (language in ('fr','wo','srr')),
  text text not null check (char_length(text) between 1 and 300),
  created_at timestamptz not null default now()
);
create index if not exists ai_utterances_intent_idx on public.ai_utterances (intent_id);

create table if not exists public.ai_eval_utterances (
  id uuid primary key default gen_random_uuid(),
  expected_intent text not null check (expected_intent ~ '^[a-z][a-z0-9_]{1,63}$'),
  language text not null check (language in ('fr','wo','srr')),
  text text not null check (char_length(text) between 1 and 300),
  split text not null check (split in ('dev','test')),
  created_at timestamptz not null default now()
);

create table if not exists public.ai_provider_configs (
  id uuid primary key default gen_random_uuid(),
  commune_id uuid not null references public.communes(id) on delete cascade,
  kind text not null check (kind in ('stt','tts','llm')),
  provider text not null check (char_length(provider) between 1 and 64),
  -- Nom logique d'un secret (variable d'environnement de la fonction), JAMAIS la valeur.
  secret_ref text check (secret_ref is null or secret_ref ~ '^[A-Z][A-Z0-9_]{2,63}$'),
  enabled boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (commune_id, kind)
);

create table if not exists public.ai_turn_metrics (
  id bigint generated always as identity primary key,
  commune_id uuid not null references public.communes(id) on delete cascade,
  session_id uuid,
  intent text check (intent is null or intent ~ '^[a-z][a-z0-9_]{1,63}$'),
  language text check (language is null or language in ('fr','wo','srr')),
  confidence numeric(4,3) check (confidence is null or (confidence >= 0 and confidence <= 1)),
  outcome text not null check (outcome in ('answered','fallback','handoff','error','rate_limited')),
  latency_ms integer check (latency_ms is null or latency_ms >= 0),
  provider text check (provider is null or char_length(provider) <= 64),
  created_at timestamptz not null default now()
);
create index if not exists ai_turn_metrics_commune_date_idx on public.ai_turn_metrics (commune_id, created_at desc);

create table if not exists public.ai_sessions (
  id uuid primary key default gen_random_uuid(),
  commune_id uuid not null references public.communes(id) on delete cascade,
  intent text check (intent is null or intent ~ '^[a-z][a-z0-9_]{1,63}$'),
  language text check (language is null or language in ('fr','wo','srr')),
  step text check (step is null or char_length(step) <= 64),
  -- État minimal non identifiant : pas de transcription, pas de nom/téléphone.
  slots jsonb not null default '{}'::jsonb
    check (jsonb_typeof(slots) = 'object' and pg_column_size(slots) <= 4096),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default (now() + interval '30 minutes')
);
create index if not exists ai_sessions_expires_idx on public.ai_sessions (expires_at);

alter table public.ai_intents enable row level security;
alter table public.ai_utterances enable row level security;
alter table public.ai_eval_utterances enable row level security;
alter table public.ai_provider_configs enable row level security;
alter table public.ai_turn_metrics enable row level security;
alter table public.ai_sessions enable row level security;

-- Tables réservées au service (service_role contourne RLS) : aucune policy, aucun droit client.
revoke all on public.ai_utterances, public.ai_eval_utterances, public.ai_sessions from public, anon, authenticated;
revoke all on public.ai_intents, public.ai_provider_configs, public.ai_turn_metrics from public, anon;
revoke all on public.ai_intents, public.ai_provider_configs, public.ai_turn_metrics from authenticated;
revoke all on sequence public.ai_turn_metrics_id_seq from public, anon, authenticated;

-- Lecture / gestion par les administrateurs de la commune (jamais anonymes).
grant select on public.ai_turn_metrics, public.ai_provider_configs to authenticated;
grant select, insert, update, delete on public.ai_intents to authenticated;

do $$
declare t text;
begin
  foreach t in array array['ai_intents','ai_provider_configs','ai_turn_metrics'] loop
    execute format('drop policy if exists %I on public.%I', 'bloque_anonymes_'||t, t);
    execute format($p$create policy %I on public.%I as restrictive for all to authenticated
      using (coalesce(((select auth.jwt())->>'is_anonymous')::boolean,false) = false)
      with check (coalesce(((select auth.jwt())->>'is_anonymous')::boolean,false) = false)$p$,
      'bloque_anonymes_'||t, t);
  end loop;
end $$;

-- ai_intents : lecture globale + commune propre ; écriture limitée aux intentions de SA commune par admin.
drop policy if exists ai_intents_select on public.ai_intents;
create policy ai_intents_select on public.ai_intents for select to authenticated
  using (scope = 'global' or commune_id = (select private.my_commune()));
drop policy if exists ai_intents_write on public.ai_intents;
create policy ai_intents_write on public.ai_intents for all to authenticated
  using (scope = 'commune' and commune_id = (select private.my_commune())
         and (select private.my_role()) in ('admin_mairie','maire'))
  with check (scope = 'commune' and commune_id = (select private.my_commune())
         and (select private.my_role()) in ('admin_mairie','maire'));

drop policy if exists ai_provider_configs_select on public.ai_provider_configs;
create policy ai_provider_configs_select on public.ai_provider_configs for select to authenticated
  using (commune_id = (select private.my_commune())
         and (select private.my_role()) in ('admin_mairie','maire'));

drop policy if exists ai_turn_metrics_select on public.ai_turn_metrics;
create policy ai_turn_metrics_select on public.ai_turn_metrics for select to authenticated
  using (commune_id = (select private.my_commune())
         and (select private.my_role()) in ('admin_mairie','maire'));

-- Purge des sessions expirées (appelée par pg_cron si l'extension est présente).
create or replace function private.ai_purge_sessions()
returns integer language plpgsql security definer set search_path = '' as $f$
declare n integer;
begin
  delete from public.ai_sessions where expires_at < now();
  get diagnostics n = row_count;
  return n;
end $f$;
revoke all on function private.ai_purge_sessions() from public, anon, authenticated;

do $c$
declare deja boolean := false;
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    execute $q$select exists (select 1 from cron.job where jobname = 'ai-purge-sessions')$q$ into deja;
    if not deja then
      execute $q$select cron.schedule('ai-purge-sessions', '*/15 * * * *', 'select private.ai_purge_sessions()')$q$;
    end if;
  end if;
end $c$;
