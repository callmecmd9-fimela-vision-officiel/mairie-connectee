-- Registre foncier communal : parcelles et affectations foncières.
-- Deux nouvelles tables ; patrimoine_biens et deliberations EXISTENT et sont réutilisées par clé étrangère composite (pas de doublon) :
--   * parcelles.bien_id        -> patrimoine_biens(id, commune_id)   (facultatif : le bien communal correspondant à la parcelle)
--   * affectations.delib_id    -> deliberations(id, commune_id)      (OBLIGATOIRE : pas d'affectation sans délibération)
-- Hors périmètre : permis de construire (table permis_construire, module urbanisme) ; circuit des demandes citoyennes inchangé.
-- Isolation : chaque commune ne voit et ne modifie que ses propres données (private.my_commune()).
-- Rôles : lecture maire, adjoint, agent ; écriture maire, adjoint. Les affectations ne sont jamais supprimées (traçabilité) : statut « annulee ».
-- Règles portées par la base (trigger) : la délibération liée doit appartenir à la commune et être « adoptee » ; date_deliberation est
--   recopiée depuis la délibération (non saisissable) ; parcelle, délibération et bénéficiaire sont immuables après création ;
--   une parcelle n'a qu'une seule affectation « active » à la fois.
-- Migration idempotente : peut être rejouée sans erreur.

-- 1) Parcelles
create table if not exists public.parcelles(
  id uuid primary key default gen_random_uuid(),
  commune_id uuid not null default private.my_commune() references public.communes(id) on delete cascade,
  reference text not null check (char_length(btrim(reference)) between 1 and 100),
  geo jsonb check (geo is null or (jsonb_typeof(geo) = 'object' and geo ->> 'type' in ('Point','Polygon','MultiPolygon') and octet_length(geo::text) <= 20000)),
  superficie numeric(15,2) check (superficie is null or superficie >= 0),
  statut_domanial text not null check (statut_domanial in ('domaine_national','domaine_communal_prive','domaine_communal_public')),
  bien_id uuid,
  created_at timestamptz not null default now(),
  unique (id, commune_id),
  unique (commune_id, reference),
  foreign key (bien_id, commune_id) references public.patrimoine_biens(id, commune_id)
);

-- 2) Affectations foncières (acte pris sur délibération)
create table if not exists public.affectations_foncieres(
  id uuid primary key default gen_random_uuid(),
  commune_id uuid not null default private.my_commune() references public.communes(id) on delete cascade,
  parcelle_id uuid not null,
  beneficiaire text not null check (char_length(btrim(beneficiaire)) between 1 and 200),
  date_deliberation date not null,
  delib_id uuid not null,
  statut text not null default 'active' check (statut in ('active','terminee','annulee')),
  created_at timestamptz not null default now(),
  foreign key (parcelle_id, commune_id) references public.parcelles(id, commune_id),
  foreign key (delib_id, commune_id) references public.deliberations(id, commune_id)
);

create index if not exists parcelles_commune_idx on public.parcelles(commune_id, statut_domanial);
create index if not exists parcelles_bien_idx on public.parcelles(bien_id) where bien_id is not null;
create index if not exists affectations_foncieres_commune_idx on public.affectations_foncieres(commune_id);
create index if not exists affectations_foncieres_parcelle_idx on public.affectations_foncieres(parcelle_id);
create index if not exists affectations_foncieres_delib_idx on public.affectations_foncieres(delib_id);
create unique index if not exists affectations_foncieres_une_active_uq on public.affectations_foncieres(parcelle_id) where statut = 'active';

-- 3) Garde : une affectation exige une délibération adoptée de la même commune
create or replace function private.affectations_foncieres_garde()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  d record;
begin
  if tg_op = 'UPDATE' then
    if new.commune_id is distinct from old.commune_id or new.parcelle_id is distinct from old.parcelle_id
       or new.delib_id is distinct from old.delib_id or new.beneficiaire is distinct from old.beneficiaire then
      raise exception 'Affectation foncière : parcelle, délibération et bénéficiaire ne sont pas modifiables (annulez puis recréez).' using errcode = '55000';
    end if;
    new.date_deliberation := old.date_deliberation;
    return new;
  end if;

  if new.delib_id is null then
    raise exception 'Une affectation foncière exige une délibération liée.' using errcode = '23502';
  end if;
  select x.statut, x.jour into d from public.deliberations x where x.id = new.delib_id and x.commune_id = new.commune_id;
  if not found then
    raise exception 'Délibération introuvable dans cette commune.' using errcode = '23503';
  end if;
  if d.statut is distinct from 'adoptee' then
    raise exception 'La délibération liée doit être adoptée (statut actuel : %).', coalesce(d.statut, 'inconnu') using errcode = '55000';
  end if;
  new.date_deliberation := d.jour;
  return new;
end
$$;
revoke all on function private.affectations_foncieres_garde() from public, anon, authenticated;

drop trigger if exists trg_affectations_foncieres_garde on public.affectations_foncieres;
create trigger trg_affectations_foncieres_garde
  before insert or update on public.affectations_foncieres
  for each row execute function private.affectations_foncieres_garde();

-- 4) RLS
alter table public.parcelles enable row level security;
alter table public.affectations_foncieres enable row level security;

revoke all on public.parcelles, public.affectations_foncieres from anon;
-- Les affectations ne sont jamais supprimées (traçabilité) : on les annule via le statut.
revoke delete on public.affectations_foncieres from authenticated;

do $$ declare t text; begin
  foreach t in array array['parcelles','affectations_foncieres'] loop
    -- Lecture : maire, adjoint, agent, de la commune uniquement
    execute format('drop policy if exists %I on public.%I', t || '_lecture', t);
    execute format('create policy %I on public.%I for select to authenticated using ((select private.my_role()) in (''maire'',''adjoint'',''agent'') and commune_id = (select private.my_commune()))', t || '_lecture', t);
    -- Écriture : maire, adjoint, de la commune uniquement
    execute format('drop policy if exists %I on public.%I', t || '_creation', t);
    execute format('create policy %I on public.%I for insert to authenticated with check ((select private.my_role()) in (''maire'',''adjoint'') and commune_id = (select private.my_commune()))', t || '_creation', t);
    execute format('drop policy if exists %I on public.%I', t || '_modification', t);
    execute format('create policy %I on public.%I for update to authenticated using ((select private.my_role()) in (''maire'',''adjoint'') and commune_id = (select private.my_commune())) with check ((select private.my_role()) in (''maire'',''adjoint'') and commune_id = (select private.my_commune()))', t || '_modification', t);
    -- Garde-fous communs aux autres tables : isolation stricte, comptes anonymes bloqués, maintenance serveur, super_admin sans écriture, audit
    execute format('drop policy if exists isolation_commune on public.%I', t);
    execute format('create policy isolation_commune on public.%I as restrictive for all to authenticated using (commune_id = (select private.my_commune())) with check (commune_id = (select private.my_commune()))', t);
    execute format('drop policy if exists bloque_anonymes_%s on public.%I', t, t);
    execute format('create policy bloque_anonymes_%s on public.%I as restrictive for all to authenticated using (coalesce(((select auth.jwt()) ->> ''is_anonymous'')::boolean,false)=false) with check (coalesce(((select auth.jwt()) ->> ''is_anonymous'')::boolean,false)=false)', t, t);
    execute format('drop policy if exists maintenance_serveur on public.%I', t);
    execute format('create policy maintenance_serveur on public.%I as restrictive for all to authenticated using ((select private.hors_maintenance())) with check ((select private.hors_maintenance()))', t);
    execute format('drop policy if exists sa_no_insert on public.%I', t);
    execute format('create policy sa_no_insert on public.%I as restrictive for insert to authenticated with check (not public.is_super_admin())', t);
    execute format('drop policy if exists sa_no_update on public.%I', t);
    execute format('create policy sa_no_update on public.%I as restrictive for update to authenticated using (not public.is_super_admin()) with check (not public.is_super_admin())', t);
    execute format('drop policy if exists sa_no_delete on public.%I', t);
    execute format('create policy sa_no_delete on public.%I as restrictive for delete to authenticated using (not public.is_super_admin())', t);
    execute format('drop trigger if exists audit_%s on public.%I', t, t);
    execute format('create trigger audit_%s after insert or update or delete on public.%I for each row execute function private.audit()', t, t);
  end loop;
end $$;

-- Suppression d'une parcelle : maire, adjoint ; la clé étrangère refuse celles qui ont (eu) une affectation
drop policy if exists parcelles_suppression on public.parcelles;
create policy parcelles_suppression on public.parcelles for delete to authenticated
  using ((select private.my_role()) in ('maire','adjoint') and commune_id = (select private.my_commune()));
