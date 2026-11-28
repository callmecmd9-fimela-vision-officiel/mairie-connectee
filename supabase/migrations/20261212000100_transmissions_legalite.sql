-- Transmission des actes au représentant de l'État (contrôle de légalité) — PROPOSÉE, non appliquée. Idempotente.
-- Prérequis : 20261202000300 (deliberations : id/commune_id unique, rendue_executoire_le), private.my_commune / can / audit.
-- Périmètre : délibérations uniquement. Le budget est EXCLU (aucune table ni fonction du budget touchée).
-- 'arrete' est accepté par le schéma (contrat de la table) mais REFUSÉ par le garde-fou tant que le lot « arrêtés » n'est pas livré.
-- Le circuit des demandes citoyennes (dépôt, suivi, traitement) n'est PAS modifié.
-- Aucune donnée personnelle dans cette table ni dans les messages d'erreur.
-- Le délai d'alerte de transmission n'est PAS codé en dur : clé parametres_systeme « transmission_legalite_delai_jours » (jsonb entier),
-- à fixer par commune après validation juridique. Aucune valeur par défaut n'est insérée ici.

create table if not exists public.transmissions_legalite(
  id uuid primary key default gen_random_uuid(),
  commune_id uuid not null default private.my_commune() references public.communes(id) on delete cascade,
  acte_type text not null check (acte_type in ('deliberation', 'arrete')),
  acte_id uuid not null,
  destinataire text not null check (char_length(btrim(destinataire)) between 1 and 200),
  date_transmission date,
  ar_reference text check (ar_reference is null or char_length(btrim(ar_reference)) between 1 and 120),
  ar_date date,
  statut text not null default 'a_transmettre' check (statut in ('a_transmettre', 'transmis', 'ar_recu', 'executoire', 'refuse')),
  created_by uuid default auth.uid(),
  created_at timestamptz not null default now(),
  -- cohérence statut / pièces : pas de transmis sans date, pas d'AR ni d'exécutoire sans référence et date d'AR
  constraint transmissions_legalite_transmis_chk check (statut = 'a_transmettre' or statut = 'refuse' or date_transmission is not null),
  constraint transmissions_legalite_ar_chk check (statut not in ('ar_recu', 'executoire') or (ar_reference is not null and ar_date is not null)),
  constraint transmissions_legalite_dates_chk check (ar_date is null or date_transmission is null or ar_date >= date_transmission)
);

create index if not exists transmissions_legalite_commune_idx on public.transmissions_legalite(commune_id, created_at desc);
create index if not exists transmissions_legalite_acte_idx on public.transmissions_legalite(commune_id, acte_type, acte_id);
-- une seule transmission « vivante » par acte (une transmission refusée peut être refaite)
create unique index if not exists transmissions_legalite_acte_actif_uq on public.transmissions_legalite(commune_id, acte_type, acte_id)
  where statut <> 'refuse';

-- Garde-fous : identité de l'acte immuable, délibération de la MÊME commune et adoptée, arrêtés hors périmètre.
create or replace function private.transmissions_legalite_garde() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'UPDATE' and (new.commune_id is distinct from old.commune_id or new.acte_type is distinct from old.acte_type
     or new.acte_id is distinct from old.acte_id or new.created_by is distinct from old.created_by or new.created_at is distinct from old.created_at) then
    raise exception 'Transmission : l''acte et la commune ne sont pas modifiables';
  end if;
  if tg_op = 'UPDATE' and old.statut in ('executoire', 'refuse') and new.statut is distinct from old.statut then
    raise exception 'Transmission : statut final, non modifiable';
  end if;
  if tg_op = 'INSERT' then
    if new.acte_type <> 'deliberation' then
      raise exception 'Transmission : seuls les actes de type délibération sont gérés ici';
    end if;
    if not exists (select 1 from public.deliberations d where d.id = new.acte_id and d.commune_id = new.commune_id and d.statut = 'adoptee') then
      raise exception 'Transmission : délibération introuvable ou non adoptée';
    end if;
    if new.statut in ('ar_recu', 'executoire') then
      raise exception 'Transmission : l''AR et l''exécutoire s''enregistrent après la transmission';
    end if;
  end if;
  return new;
end $$;
revoke all on function private.transmissions_legalite_garde() from public, anon, authenticated;

drop trigger if exists transmissions_legalite_garde on public.transmissions_legalite;
create trigger transmissions_legalite_garde before insert or update on public.transmissions_legalite
  for each row execute function private.transmissions_legalite_garde();

-- Une délibération n'est « exécutoire » que si un AR est enregistré : (1) la table refuse statut executoire sans AR (contrainte ci-dessus),
-- (2) cette fonction reporte la date sur la délibération, (3) le garde ci-dessous refuse toute date exécutoire sans AR.
create or replace function private.transmissions_legalite_sync() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.acte_type = 'deliberation' and new.statut = 'executoire' and (tg_op = 'INSERT' or old.statut is distinct from 'executoire') then
    update public.deliberations set rendue_executoire_le = current_date
     where id = new.acte_id and commune_id = new.commune_id and rendue_executoire_le is null;
  end if;
  return null;
end $$;
revoke all on function private.transmissions_legalite_sync() from public, anon, authenticated;

drop trigger if exists transmissions_legalite_sync on public.transmissions_legalite;
create trigger transmissions_legalite_sync after insert or update on public.transmissions_legalite
  for each row execute function private.transmissions_legalite_sync();

create or replace function private.deliberations_executoire_garde() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.rendue_executoire_le is not null and (tg_op = 'INSERT' or new.rendue_executoire_le is distinct from old.rendue_executoire_le) then
    if not exists (
      select 1 from public.transmissions_legalite t
       where t.acte_type = 'deliberation' and t.acte_id = new.id and t.commune_id = new.commune_id
         and t.statut in ('ar_recu', 'executoire') and t.ar_reference is not null and t.ar_date is not null
    ) then
      raise exception 'Délibération : exécutoire impossible sans accusé de réception enregistré';
    end if;
  end if;
  return new;
end $$;
revoke all on function private.deliberations_executoire_garde() from public, anon, authenticated;

drop trigger if exists deliberations_executoire_garde on public.deliberations;
create trigger deliberations_executoire_garde before insert or update of rendue_executoire_le on public.deliberations
  for each row execute function private.deliberations_executoire_garde();

-- RLS : maire et secrétariat de SA commune ; pas de suppression (traçabilité) ; garde-fous communs aux autres tables.
alter table public.transmissions_legalite enable row level security;
revoke all on public.transmissions_legalite from public, anon, authenticated;
grant select, insert, update on public.transmissions_legalite to authenticated;

drop policy if exists transmissions_legalite_lecture on public.transmissions_legalite;
create policy transmissions_legalite_lecture on public.transmissions_legalite for select to authenticated
  using ((select private.can('{maire,secretariat}'::text[])) and commune_id = (select private.my_commune()));

drop policy if exists transmissions_legalite_creation on public.transmissions_legalite;
create policy transmissions_legalite_creation on public.transmissions_legalite for insert to authenticated
  with check ((select private.can('{maire,secretariat}'::text[])) and commune_id = (select private.my_commune()));

drop policy if exists transmissions_legalite_modification on public.transmissions_legalite;
create policy transmissions_legalite_modification on public.transmissions_legalite for update to authenticated
  using ((select private.can('{maire,secretariat}'::text[])) and commune_id = (select private.my_commune()))
  with check ((select private.can('{maire,secretariat}'::text[])) and commune_id = (select private.my_commune()));

drop policy if exists isolation_commune on public.transmissions_legalite;
create policy isolation_commune on public.transmissions_legalite as restrictive for all to authenticated
  using (commune_id = (select private.my_commune())) with check (commune_id = (select private.my_commune()));

drop policy if exists bloque_anonymes_transmissions_legalite on public.transmissions_legalite;
create policy bloque_anonymes_transmissions_legalite on public.transmissions_legalite as restrictive for all to authenticated
  using (coalesce(((select auth.jwt()) ->> 'is_anonymous')::boolean, false) = false)
  with check (coalesce(((select auth.jwt()) ->> 'is_anonymous')::boolean, false) = false);

drop policy if exists maintenance_serveur on public.transmissions_legalite;
create policy maintenance_serveur on public.transmissions_legalite as restrictive for all to authenticated
  using ((select private.hors_maintenance())) with check ((select private.hors_maintenance()));

drop policy if exists sa_no_insert on public.transmissions_legalite;
create policy sa_no_insert on public.transmissions_legalite as restrictive for insert to authenticated
  with check (not public.is_super_admin());
drop policy if exists sa_no_update on public.transmissions_legalite;
create policy sa_no_update on public.transmissions_legalite as restrictive for update to authenticated
  using (not public.is_super_admin()) with check (not public.is_super_admin());
drop policy if exists sa_no_delete on public.transmissions_legalite;
create policy sa_no_delete on public.transmissions_legalite as restrictive for delete to authenticated
  using (not public.is_super_admin());

-- Journalisation par l'audit existant (private.audit)
drop trigger if exists audit_transmissions_legalite on public.transmissions_legalite;
create trigger audit_transmissions_legalite after insert or update or delete on public.transmissions_legalite
  for each row execute function private.audit();
