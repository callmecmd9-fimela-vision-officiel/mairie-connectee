-- =====================================================================
-- Assistant virtuel - Lot 6 : passage à un agent (idempotent)
-- Le citoyen choisit « Parler à un agent » : sa demande arrive dans l'onglet Assistant, l'agent répond depuis l'interface.
-- Principes :
--  * numéro chiffré (AES-GCM, Edge Function), conservé seulement le temps de l'échange, effacé à la clôture et au STOP
--  * seul contenu stocké par l'assistant : les messages de l'échange avec l'agent (30 jours après clôture)
--  * lecture réservée aux rôles agents de la commune ; toute écriture passe par les Edge Functions (service_role)
--  * réponse de l'agent seulement dans les 24 h suivant le dernier message du citoyen (règle Meta)
-- Ordre : après 20261204160000.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Rôles autorisés à traiter les demandes d'agent (ADAPTER : valeurs réelles de profiles.role)
--    Les rôles de assistant_admin_roles y ont aussi accès.
-- ---------------------------------------------------------------------
create table if not exists public.assistant_agent_roles (
  role text primary key check (char_length(role) between 1 and 60)
);
insert into public.assistant_agent_roles (role) values ('etat_civil'), ('secretariat') on conflict (role) do nothing;
alter table public.assistant_agent_roles enable row level security;
revoke all on public.assistant_agent_roles from anon, authenticated;

create or replace function public.assistant_can_agent()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.profiles p
    where p.id = auth.uid() and coalesce(p.actif, true)
      and (exists (select 1 from public.assistant_agent_roles r where r.role = p.role::text)
        or exists (select 1 from public.assistant_admin_roles r where r.role = p.role::text))
  )
$$;
revoke all on function public.assistant_can_agent() from public, anon;
grant execute on function public.assistant_can_agent() to authenticated, service_role;

-- Contexte de l'appelant pour assistant-admin (commune + droit agent), calculé côté base
create or replace function public.assistant_agent_context(p_user uuid)
returns table (commune_id uuid, can_agent boolean)
language sql
stable
security definer
set search_path = public
as $$
  select p.commune_id,
         (exists (select 1 from public.assistant_agent_roles r where r.role = p.role::text)
          or exists (select 1 from public.assistant_admin_roles r where r.role = p.role::text))
  from public.profiles p
  where p.id = p_user and coalesce(p.actif, true)
$$;
revoke all on function public.assistant_agent_context(uuid) from public, anon, authenticated;
grant execute on function public.assistant_agent_context(uuid) to service_role;

-- ---------------------------------------------------------------------
-- 2. Tables
-- ---------------------------------------------------------------------
create table if not exists public.assistant_handoffs (
  id uuid primary key default gen_random_uuid(),
  commune_id uuid not null references public.communes(id) on delete cascade,
  contact_hash text not null check (char_length(contact_hash) = 64),
  msisdn_chiffre text,                          -- AES-GCM, null dès la clôture
  statut text not null default 'en_attente' check (statut in ('en_attente', 'pris_en_charge', 'clos')),
  agent_id uuid references auth.users(id) on delete set null,
  derniere_entree timestamptz not null default now(),   -- dernier message du citoyen : fenêtre de 24 h
  created_at timestamptz not null default now(),
  closed_at timestamptz,
  check ((statut = 'clos' and msisdn_chiffre is null) or (statut <> 'clos' and msisdn_chiffre is not null))
);
create unique index if not exists uq_assistant_handoffs_ouvert on public.assistant_handoffs (commune_id, contact_hash) where statut <> 'clos';
create index if not exists idx_assistant_handoffs_commune on public.assistant_handoffs (commune_id, statut, created_at desc);

create table if not exists public.assistant_handoff_messages (
  id uuid primary key default gen_random_uuid(),
  commune_id uuid not null references public.communes(id) on delete cascade,
  handoff_id uuid not null references public.assistant_handoffs(id) on delete cascade,
  direction text not null check (direction in ('in', 'out')),
  contenu text not null check (char_length(contenu) between 1 and 1000),
  created_at timestamptz not null default now()
);
create index if not exists idx_assistant_handoff_messages on public.assistant_handoff_messages (handoff_id, created_at);

-- ---------------------------------------------------------------------
-- 3. RLS : lecture par les rôles agents de la commune, aucune écriture client
-- ---------------------------------------------------------------------
alter table public.assistant_handoffs enable row level security;
alter table public.assistant_handoff_messages enable row level security;

drop policy if exists assistant_handoffs_select on public.assistant_handoffs;
create policy assistant_handoffs_select on public.assistant_handoffs
  for select to authenticated
  using (commune_id = public.assistant_current_commune_id() and public.assistant_can_agent());

drop policy if exists assistant_handoff_messages_select on public.assistant_handoff_messages;
create policy assistant_handoff_messages_select on public.assistant_handoff_messages
  for select to authenticated
  using (commune_id = public.assistant_current_commune_id() and public.assistant_can_agent());

revoke all on public.assistant_handoffs, public.assistant_handoff_messages from anon, authenticated;
-- le numéro chiffré n'est jamais lisible côté client : colonnes explicites
grant select (id, commune_id, statut, agent_id, derniere_entree, created_at, closed_at) on public.assistant_handoffs to authenticated;
grant select on public.assistant_handoff_messages to authenticated;

-- ---------------------------------------------------------------------
-- 4. Fonctions serveur (service_role uniquement)
-- ---------------------------------------------------------------------

-- Ouvre (ou rafraîchit) la demande d'agent d'un citoyen : une seule demande ouverte par citoyen
create or replace function public.assistant_handoff_open(p_commune uuid, p_contact_hash text, p_msisdn_chiffre text)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare v_id uuid;
begin
  if p_msisdn_chiffre is null or p_msisdn_chiffre = '' then
    raise exception 'msisdn_chiffre requis';
  end if;
  insert into public.assistant_handoffs (commune_id, contact_hash, msisdn_chiffre)
  values (p_commune, p_contact_hash, p_msisdn_chiffre)
  on conflict (commune_id, contact_hash) where statut <> 'clos'
  do update set derniere_entree = now(), msisdn_chiffre = excluded.msisdn_chiffre
  returning id into v_id;
  return v_id;
end $$;

-- Message du citoyen pendant l'échange. p_contenu null = simple contrôle (message non texte).
-- Retourne false si aucune demande ouverte (l'assistant revient alors au menu).
create or replace function public.assistant_handoff_message_in(p_commune uuid, p_contact_hash text, p_contenu text)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare v_id uuid;
begin
  update public.assistant_handoffs set derniere_entree = now()
  where commune_id = p_commune and contact_hash = p_contact_hash and statut <> 'clos'
  returning id into v_id;
  if v_id is null then return false; end if;
  if p_contenu is not null and p_contenu <> '' then
    insert into public.assistant_handoff_messages (commune_id, handoff_id, direction, contenu)
    values (p_commune, v_id, 'in', left(p_contenu, 1000));
  end if;
  return true;
end $$;

-- Clôture (par l'agent ou par le citoyen) : le numéro chiffré est effacé
create or replace function public.assistant_handoff_close(p_commune uuid, p_id uuid default null, p_contact_hash text default null)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare v_id uuid;
begin
  update public.assistant_handoffs
    set statut = 'clos', closed_at = now(), msisdn_chiffre = null
  where commune_id = p_commune and statut <> 'clos'
    and ((p_id is not null and id = p_id) or (p_contact_hash is not null and contact_hash = p_contact_hash))
  returning id into v_id;
  return v_id is not null;
end $$;

-- STOP : en plus du lot 5, supprime la demande d'agent et ses échanges (même sans consentement aux alertes)
create or replace function public.assistant_opt_out(p_commune uuid, p_contact_hash text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare v_id uuid;
begin
  delete from public.assistant_handoffs where commune_id = p_commune and contact_hash = p_contact_hash; -- cascade sur les messages

  select id into v_id from public.assistant_contacts
  where commune_id = p_commune and contact_hash = p_contact_hash;
  if v_id is null then return; end if;

  update public.assistant_contacts
    set consentement = 'retire', retire_le = now(), msisdn_chiffre = null, updated_at = now()
  where id = v_id;
  delete from public.assistant_abonnements where contact_id = v_id;
  update public.assistant_notifications
    set statut = 'annule', erreur_code = 'stop'
  where contact_id = v_id and statut in ('en_attente', 'en_cours');
end $$;

revoke all on function public.assistant_handoff_open(uuid, text, text) from public, anon, authenticated;
revoke all on function public.assistant_handoff_message_in(uuid, text, text) from public, anon, authenticated;
revoke all on function public.assistant_handoff_close(uuid, uuid, text) from public, anon, authenticated;
revoke all on function public.assistant_opt_out(uuid, text) from public, anon, authenticated;
grant execute on function public.assistant_handoff_open(uuid, text, text) to service_role;
grant execute on function public.assistant_handoff_message_in(uuid, text, text) to service_role;
grant execute on function public.assistant_handoff_close(uuid, uuid, text) to service_role;
grant execute on function public.assistant_opt_out(uuid, text) to service_role;

-- ---------------------------------------------------------------------
-- 5. Rétention : purge du lot 5 + agents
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
  -- notifications : jamais envoyées après 7 jours -> annulées ; historique conservé 30 jours
  update public.assistant_notifications set statut = 'annule', erreur_code = 'expire'
    where statut = 'en_attente' and created_at < now() - interval '7 days';
  delete from public.assistant_notifications
    where created_at < now() - interval '30 days' and statut in ('envoye', 'echec', 'annule');
  -- limitation de conservation : abonnements de plus de 12 mois, contacts retirés depuis 12 mois,
  -- contacts consentants sans plus aucun abonnement depuis 12 mois (le numéro chiffré disparaît avec la ligne)
  delete from public.assistant_abonnements where created_at < now() - interval '12 months';
  delete from public.assistant_contacts
    where consentement = 'retire' and retire_le < now() - interval '12 months';
  delete from public.assistant_contacts c
    where c.consentement = 'accepte' and c.updated_at < now() - interval '12 months'
      and not exists (select 1 from public.assistant_abonnements a where a.contact_id = c.id);
  -- agent : clôture automatique après 7 jours (le numéro chiffré est effacé), échanges supprimés 30 jours après clôture
  update public.assistant_handoffs set statut = 'clos', closed_at = now(), msisdn_chiffre = null
    where statut <> 'clos' and created_at < now() - interval '7 days';
  delete from public.assistant_handoffs where statut = 'clos' and closed_at < now() - interval '30 days';
$$;

revoke all on function public.assistant_purge_expired() from public, anon, authenticated;
grant execute on function public.assistant_purge_expired() to service_role;
