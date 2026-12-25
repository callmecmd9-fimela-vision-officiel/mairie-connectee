-- Appliquée en production le 2026-12-25 (version 20261225110001 du journal Supabase) ; source : supabase/proposed/20261225_comptes_annuels.sql.
-- Compte de gestion et compte administratif — PROPOSÉE, non appliquée. Idempotente.
-- Cycle : réception du compte de gestion -> vote du compte administratif -> transmission au représentant de l'État.
-- Références (CGCT) à faire valider par un juriste avant application.
create table if not exists public.comptes_annuels(
  id uuid primary key default gen_random_uuid(),
  commune_id uuid not null default private.my_commune() references public.communes(id) on delete cascade,
  exercice integer not null check (exercice between 2000 and 2100),
  cg_recu_le date not null,
  cg_reference text not null check (char_length(btrim(cg_reference)) between 1 and 120),
  ca_vote_le date,
  ca_resultat text check (ca_resultat in ('arrete','rejete')),
  ca_pv_reference text check (ca_pv_reference is null or char_length(btrim(ca_pv_reference)) between 1 and 120),
  transmis_le date,
  transmission_reference text check (transmission_reference is null or char_length(btrim(transmission_reference)) between 1 and 120),
  created_by uuid default auth.uid(),
  created_at timestamptz not null default now(),
  unique (commune_id, exercice),
  constraint comptes_annuels_vote_chk check (
    (ca_vote_le is null and ca_resultat is null and ca_pv_reference is null)
    or (ca_vote_le is not null and ca_resultat is not null and ca_pv_reference is not null and ca_vote_le >= cg_recu_le)),
  constraint comptes_annuels_transmission_chk check (
    (transmis_le is null and transmission_reference is null)
    or (transmis_le is not null and transmission_reference is not null and ca_vote_le is not null and transmis_le >= ca_vote_le))
);

create or replace function private.comptes_annuels_garde() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'INSERT' then
    if new.ca_vote_le is not null or new.transmis_le is not null then
      raise exception 'Comptes annuels : enregistrer d''abord le compte de gestion seul';
    end if;
    return new;
  end if;
  if old.transmis_le is not null then
    raise exception 'Comptes annuels : dossier transmis, non modifiable';
  end if;
  if new.commune_id is distinct from old.commune_id or new.exercice is distinct from old.exercice
     or new.created_by is distinct from old.created_by or new.created_at is distinct from old.created_at then
    raise exception 'Comptes annuels : exercice et commune non modifiables';
  end if;
  return new;
end $$;
revoke all on function private.comptes_annuels_garde() from public, anon, authenticated;
drop trigger if exists comptes_annuels_garde on public.comptes_annuels;
create trigger comptes_annuels_garde before insert or update on public.comptes_annuels
  for each row execute function private.comptes_annuels_garde();

alter table public.comptes_annuels enable row level security;
revoke all on public.comptes_annuels from public, anon, authenticated;
grant select, insert, update on public.comptes_annuels to authenticated;

drop policy if exists comptes_annuels_lecture on public.comptes_annuels;
create policy comptes_annuels_lecture on public.comptes_annuels for select to authenticated
  using ((select private.can('{maire,adjoint,finances}'::text[])) and commune_id = (select private.my_commune()));
drop policy if exists comptes_annuels_creation on public.comptes_annuels;
create policy comptes_annuels_creation on public.comptes_annuels for insert to authenticated
  with check ((select private.can('{maire,finances}'::text[])) and commune_id = (select private.my_commune()));
drop policy if exists comptes_annuels_modification on public.comptes_annuels;
create policy comptes_annuels_modification on public.comptes_annuels for update to authenticated
  using ((select private.can('{maire,finances}'::text[])) and commune_id = (select private.my_commune()))
  with check ((select private.can('{maire,finances}'::text[])) and commune_id = (select private.my_commune()));

drop policy if exists isolation_commune on public.comptes_annuels;
create policy isolation_commune on public.comptes_annuels as restrictive for all to authenticated
  using (commune_id = (select private.my_commune())) with check (commune_id = (select private.my_commune()));
drop policy if exists bloque_anonymes_comptes_annuels on public.comptes_annuels;
create policy bloque_anonymes_comptes_annuels on public.comptes_annuels as restrictive for all to authenticated
  using (coalesce(((select auth.jwt()) ->> 'is_anonymous')::boolean, false) = false)
  with check (coalesce(((select auth.jwt()) ->> 'is_anonymous')::boolean, false) = false);
drop policy if exists maintenance_serveur on public.comptes_annuels;
create policy maintenance_serveur on public.comptes_annuels as restrictive for all to authenticated
  using ((select private.hors_maintenance())) with check ((select private.hors_maintenance()));
drop policy if exists sa_no_insert on public.comptes_annuels;
create policy sa_no_insert on public.comptes_annuels as restrictive for insert to authenticated
  with check (not public.is_super_admin());
drop policy if exists sa_no_update on public.comptes_annuels;
create policy sa_no_update on public.comptes_annuels as restrictive for update to authenticated
  using (not public.is_super_admin()) with check (not public.is_super_admin());

drop trigger if exists audit_comptes_annuels on public.comptes_annuels;
create trigger audit_comptes_annuels after insert or update or delete on public.comptes_annuels
  for each row execute function private.audit();
