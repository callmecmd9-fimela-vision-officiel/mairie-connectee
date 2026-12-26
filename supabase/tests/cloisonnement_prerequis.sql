-- Objets absents du catalogue 2026-11-19 et des migrations du dépôt. Pour une base JETABLE uniquement.
alter table auth.users add column if not exists encrypted_password text;
alter table auth.users add column if not exists phone_confirmed_at timestamptz;
set check_function_bodies = off;

-- pg_cron et Vault (Supabase) : bouchons.
create schema if not exists cron;
create table if not exists cron.job(jobid bigserial primary key, jobname text unique, schedule text, command text, active boolean default true);
create function cron.schedule(n text, s text, c text) returns bigint language sql as
  $$ insert into cron.job(jobname, schedule, command) values (n, s, c) on conflict (jobname) do update set schedule = excluded.schedule, command = excluded.command returning jobid $$;
create function cron.unschedule(n text) returns boolean language sql as $$ delete from cron.job where jobname = n; select true $$;
create function cron.unschedule(i bigint) returns boolean language sql as $$ delete from cron.job where jobid = i; select true $$;
create function cron.alter_job(job_id bigint, schedule text default null, command text default null, database text default null, username text default null, active boolean default null) returns void language sql as
  $$ update cron.job set active = coalesce(alter_job.active, cron.job.active) where jobid = job_id $$;
create schema if not exists vault;
create table if not exists vault.decrypted_secrets(id uuid default gen_random_uuid(), name text, decrypted_secret text);

-- Définitions relevées en production le 2026-12-26.
create table if not exists public.signalements_citoyens(
  id uuid primary key default gen_random_uuid(),
  commune_id uuid not null references public.communes(id) on delete cascade,
  citoyen_id uuid references public.profiles(id) on delete set null,
  categorie text not null, description text, photo_url text,
  latitude double precision, longitude double precision,
  statut text not null default 'nouveau', created_at timestamptz default now(), resolved_at timestamptz);
create or replace function public.handle_updated_at() returns trigger language plpgsql security definer set search_path to '' as
  $$ begin new.updated_at = now(); return new; end; $$;

-- Politique Storage antérieure à 20261226061505.
alter table storage.objects enable row level security;
create policy docdel_staff_sel on storage.objects for select to authenticated using (bucket_id = 'documents-delivres'
  and exists (select 1 from public.profiles p where p.id = (select auth.uid()) and p.commune_id::text = split_part(objects.name, '/', 1)));

create table if not exists public.demandes_services(
  id uuid primary key default gen_random_uuid(), commune_id uuid not null, citoyen_id uuid, type_service text not null,
  statut text not null default 'en_attente', donnees_formulaire jsonb not null default '{}', documents_joints jsonb not null default '[]',
  motif_rejet text, created_at timestamptz default now(), updated_at timestamptz default now(), pieces_demandees text);
alter table public.demandes_services enable row level security;
create policy demandes_admin_gerer on public.demandes_services to authenticated using (commune_id = (select public.org_commune())
  and (select public.is_super_admin() or (select public.org_droit('demandes', 'gerer'))));
create policy demandes_citoyen_voir on public.demandes_services for select to authenticated
  using (citoyen_id = (select auth.uid()) or commune_id = (select public.org_commune()));

create table if not exists public.actes_etat_civil(
  id uuid primary key default gen_random_uuid(), commune_id uuid not null, type_acte text not null, numero_acte text not null,
  annee_acte integer not null, date_evenement date not null, lieu_evenement text, nom text not null, prenom text not null, sexe text,
  date_naissance date, lieu_naissance text, profession text, pere_nom text, mere_nom text, conjoint_nom text, conjoint_prenom text,
  conjoint_date_naissance date, conjoint_pere_nom text, conjoint_mere_nom text, officier_etat_civil text, observations text,
  saisi_par uuid default auth.uid(), created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
  mode_inscription text not null default 'ordinaire', date_declaration date, declarant text, juridiction text, jugement_numero text,
  jugement_date date, signe_le timestamptz, signe_par uuid, signature_reprise boolean not null default false, identifiant_national text);

create table if not exists public.actes_mentions_marginales(
  id uuid primary key default gen_random_uuid(), commune_id uuid not null, acte_id uuid not null, type_mention text not null,
  juridiction text not null, jugement_numero text not null, jugement_date date not null, motif text not null,
  avant jsonb not null, apres jsonb not null, saisi_par uuid not null default auth.uid(), created_at timestamptz not null default now());
alter table public.actes_mentions_marginales enable row level security;
create policy actes_mentions_sel on public.actes_mentions_marginales for select to authenticated using (exists (select 1 from public.profiles p
  where p.id = (select auth.uid()) and p.commune_id = actes_mentions_marginales.commune_id and p.role in ('maire','adjoint','secretariat','agent','etat_civil')));

-- Politiques antérieures à 20261128104554, qui les modifie.
create policy signalements_voir on public.signalements_citoyens for select to authenticated
  using (commune_id = (select public.org_commune()) or citoyen_id = (select auth.uid()));
create policy demandes_select_non_anonyme on public.demandes as restrictive for select to authenticated
  using (coalesce(((select auth.jwt()) ->> 'is_anonymous')::boolean, false) = false);
