-- =====================================================================
-- Assistant virtuel - Lot 5 : consentement, STOP, notifications proactives (idempotent)
-- Principes :
--  * opt-in explicite, preuve horodatée, retrait immédiat (STOP) qui efface le numéro
--  * le numéro n'est conservé que chiffré (AES-GCM côté Edge Function), uniquement après opt-in
--  * aucune de ces tables n'est lisible par un client : tout passe par les Edge Functions (service_role)
--  * les envois hors fenêtre de 24 h utilisent des modèles approuvés par Meta
-- Ordre : après 20261204150000.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Réglages par commune (non exposés au client : aucune colonne accordée)
-- ---------------------------------------------------------------------
alter table public.assistant_configs
  add column if not exists notifications_actives boolean not null default false,
  add column if not exists quota_notifications int not null default 500
    check (quota_notifications between 0 and 100000);

-- ---------------------------------------------------------------------
-- 2. Nouvelle action de menu : NOTIFICATIONS (point d'entrée du consentement)
-- ---------------------------------------------------------------------
do $$
declare c text;
begin
  for c in
    select conname from pg_constraint
    where conrelid = 'public.assistant_menu_items'::regclass
      and contype = 'c'
      and pg_get_constraintdef(oid) ilike '%SUIVI_DEMANDE%'
  loop
    execute format('alter table public.assistant_menu_items drop constraint %I', c);
  end loop;

  alter table public.assistant_menu_items
    add constraint assistant_menu_items_action_check
    check (action in ('MENU','REPONSE','SUIVI_DEMANDE','HORAIRES','CONTACT','TARIFS','HUMAIN','NOTIFICATIONS'));
end $$;

-- ---------------------------------------------------------------------
-- 3. Tables
-- ---------------------------------------------------------------------
create table if not exists public.assistant_contacts (
  id uuid primary key default gen_random_uuid(),
  commune_id uuid not null references public.communes(id) on delete cascade,
  contact_hash text not null check (char_length(contact_hash) = 64),
  consentement text not null check (consentement in ('accepte', 'retire')),
  consenti_le timestamptz,
  retire_le timestamptz,
  msisdn_chiffre text,               -- AES-GCM, null dès le retrait du consentement
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (commune_id, contact_hash),
  check (
    (consentement = 'accepte' and msisdn_chiffre is not null)
    or (consentement = 'retire' and msisdn_chiffre is null)
  )
);

create table if not exists public.assistant_abonnements (
  id uuid primary key default gen_random_uuid(),
  commune_id uuid not null references public.communes(id) on delete cascade,
  contact_id uuid not null references public.assistant_contacts(id) on delete cascade,
  reference text not null check (char_length(reference) between 3 and 60),
  created_at timestamptz not null default now(),
  unique (contact_id, reference)
);
create index if not exists idx_assistant_abonnements_ref on public.assistant_abonnements (commune_id, reference);

create table if not exists public.assistant_modeles (
  id uuid primary key default gen_random_uuid(),
  commune_id uuid not null references public.communes(id) on delete cascade,
  usage text not null check (usage in ('STATUT_DEMANDE', 'DOCUMENT_PRET')),
  nom_meta text not null check (nom_meta ~ '^[a-z0-9_]{1,512}$'),
  langue text not null default 'fr',
  statut text not null default 'A_CREER' check (char_length(statut) <= 30),
  categorie text check (char_length(categorie) <= 30),
  meta_template_id text,
  motif_rejet text check (char_length(motif_rejet) <= 200),
  synced_at timestamptz,
  created_at timestamptz not null default now(),
  unique (commune_id, usage)
);

create table if not exists public.assistant_notifications (
  id uuid primary key default gen_random_uuid(),
  commune_id uuid not null references public.communes(id) on delete cascade,
  contact_id uuid not null references public.assistant_contacts(id) on delete cascade,
  usage text not null check (usage in ('STATUT_DEMANDE', 'DOCUMENT_PRET')),
  variables text[] not null check (cardinality(variables) between 1 and 5),
  statut text not null default 'en_attente' check (statut in ('en_attente', 'en_cours', 'envoye', 'echec', 'annule')),
  tentatives int not null default 0,
  prochaine_tentative timestamptz not null default now(),
  reclame_le timestamptz,
  wa_message_id text,
  erreur_code text check (char_length(erreur_code) <= 60),
  created_at timestamptz not null default now(),
  envoye_le timestamptz
);
create index if not exists idx_assistant_notifications_file
  on public.assistant_notifications (prochaine_tentative) where statut = 'en_attente';
create index if not exists idx_assistant_notifications_commune
  on public.assistant_notifications (commune_id, statut, created_at desc);

-- ---------------------------------------------------------------------
-- 4. Droits : RLS actif, aucune policy, aucun accès client
-- ---------------------------------------------------------------------
alter table public.assistant_contacts enable row level security;
alter table public.assistant_abonnements enable row level security;
alter table public.assistant_modeles enable row level security;
alter table public.assistant_notifications enable row level security;

revoke all on public.assistant_contacts, public.assistant_abonnements,
  public.assistant_modeles, public.assistant_notifications from anon, authenticated;

-- ---------------------------------------------------------------------
-- 5. Fonctions (service_role uniquement)
-- ---------------------------------------------------------------------

-- Consentement donné : conserve le numéro chiffré
create or replace function public.assistant_opt_in(p_commune uuid, p_contact_hash text, p_msisdn_chiffre text)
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
  insert into public.assistant_contacts (commune_id, contact_hash, consentement, consenti_le, retire_le, msisdn_chiffre)
  values (p_commune, p_contact_hash, 'accepte', now(), null, p_msisdn_chiffre)
  on conflict (commune_id, contact_hash) do update
    set consentement = 'accepte', consenti_le = now(), retire_le = null,
        msisdn_chiffre = excluded.msisdn_chiffre, updated_at = now()
  returning id into v_id;
  return v_id;
end $$;

-- STOP : efface le numéro, supprime les abonnements, annule les envois en file (idempotent)
create or replace function public.assistant_opt_out(p_commune uuid, p_contact_hash text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare v_id uuid;
begin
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

-- Abonnement à une demande (exige un consentement actif ; 20 abonnements maximum par contact)
create or replace function public.assistant_subscribe(p_commune uuid, p_contact_hash text, p_reference text)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare v_id uuid;
begin
  select id into v_id from public.assistant_contacts
  where commune_id = p_commune and contact_hash = p_contact_hash and consentement = 'accepte';
  if v_id is null then return false; end if;
  if (select count(*) from public.assistant_abonnements where contact_id = v_id) >= 20 then return false; end if;
  insert into public.assistant_abonnements (commune_id, contact_id, reference)
  values (p_commune, v_id, upper(p_reference))
  on conflict (contact_id, reference) do nothing;
  return true;
end $$;

-- Mise en file : appelée par le SaaS (trigger ou code serveur) quand une demande change.
-- Retourne le nombre de notifications créées. Sans effet si l'assistant ou les alertes sont désactivés.
create or replace function public.assistant_enqueue_notification(
  p_commune uuid, p_reference text, p_usage text, p_variables text[]
)
returns int
language plpgsql
security definer
set search_path = public
as $$
declare v_nb int;
begin
  if not exists (
    select 1 from public.assistant_configs
    where commune_id = p_commune and actif and notifications_actives
  ) then
    return 0;
  end if;

  insert into public.assistant_notifications (commune_id, contact_id, usage, variables)
  select a.commune_id, a.contact_id, p_usage, p_variables
  from public.assistant_abonnements a
  join public.assistant_contacts c on c.id = a.contact_id and c.consentement = 'accepte'
  where a.commune_id = p_commune
    and a.reference = upper(p_reference)
    -- anti-doublon : même contenu pour le même contact dans les 10 dernières minutes
    and not exists (
      select 1 from public.assistant_notifications n
      where n.contact_id = a.contact_id and n.usage = p_usage
        and n.variables = p_variables and n.created_at > now() - interval '10 minutes'
    );
  get diagnostics v_nb = row_count;
  return v_nb;
end $$;

-- Prise en charge d'un lot par le worker (SKIP LOCKED : plusieurs workers sans doublon)
create or replace function public.assistant_claim_notifications(p_limit int default 50)
returns setof public.assistant_notifications
language plpgsql
security definer
set search_path = public
as $$
begin
  -- reprise des envois bloqués (worker interrompu)
  update public.assistant_notifications set statut = 'en_attente'
  where statut = 'en_cours' and reclame_le < now() - interval '10 minutes';

  return query
  update public.assistant_notifications n
    set statut = 'en_cours', tentatives = n.tentatives + 1, reclame_le = now()
  where n.id in (
    select s.id from public.assistant_notifications s
    where s.statut = 'en_attente' and s.prochaine_tentative <= now()
    order by s.prochaine_tentative
    limit greatest(least(p_limit, 200), 1)
    for update skip locked
  )
  returning n.*;
end $$;

-- Résultat d'un envoi : envoye | echec | annule | retry (4 tentatives max) | differe (ne compte pas comme tentative)
create or replace function public.assistant_notification_resultat(
  p_id uuid, p_statut text, p_wa_message_id text default null, p_erreur text default null, p_retry_minutes int default 5
)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if p_statut not in ('envoye', 'echec', 'annule', 'retry', 'differe') then
    raise exception 'statut invalide : %', p_statut;
  end if;
  update public.assistant_notifications n set
    statut = case
      when p_statut = 'envoye' then 'envoye'
      when p_statut = 'echec' then 'echec'
      when p_statut = 'annule' then 'annule'
      when p_statut = 'retry' and n.tentatives >= 4 then 'echec'
      else 'en_attente' end,
    tentatives = case when p_statut = 'differe' then greatest(n.tentatives - 1, 0) else n.tentatives end,
    prochaine_tentative = case when p_statut in ('retry', 'differe')
                               then now() + make_interval(mins => greatest(p_retry_minutes, 1))
                               else n.prochaine_tentative end,
    wa_message_id = coalesce(p_wa_message_id, n.wa_message_id),
    erreur_code = left(p_erreur, 60),
    envoye_le = case when p_statut = 'envoye' then now() else n.envoye_le end
  where n.id = p_id;
end $$;

revoke all on function public.assistant_opt_in(uuid, text, text) from public, anon, authenticated;
revoke all on function public.assistant_opt_out(uuid, text) from public, anon, authenticated;
revoke all on function public.assistant_subscribe(uuid, text, text) from public, anon, authenticated;
revoke all on function public.assistant_enqueue_notification(uuid, text, text, text[]) from public, anon, authenticated;
revoke all on function public.assistant_claim_notifications(int) from public, anon, authenticated;
revoke all on function public.assistant_notification_resultat(uuid, text, text, text, int) from public, anon, authenticated;
grant execute on function public.assistant_opt_in(uuid, text, text) to service_role;
grant execute on function public.assistant_opt_out(uuid, text) to service_role;
grant execute on function public.assistant_subscribe(uuid, text, text) to service_role;
grant execute on function public.assistant_enqueue_notification(uuid, text, text, text[]) to service_role;
grant execute on function public.assistant_claim_notifications(int) to service_role;
grant execute on function public.assistant_notification_resultat(uuid, text, text, text, int) to service_role;

-- ---------------------------------------------------------------------
-- 6. Rétention : purge étendue (remplace la version du lot 2, mêmes règles + nouvelles tables)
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
$$;

revoke all on function public.assistant_purge_expired() from public, anon, authenticated;
grant execute on function public.assistant_purge_expired() to service_role;
