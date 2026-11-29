-- Module Collecte des déchets (Administration > Collecte des déchets) : points de collecte, tournées, rattachement d'un signalement citoyen à un point.
-- Hors périmètre : tarification, taxes. Le circuit des demandes citoyennes et la table signalements_citoyens ne sont PAS modifiés :
-- le lien signalement -> point est porté par une table séparée (signalements_points), un signalement n'a qu'un seul point.
-- Isolation : chaque commune ne voit et ne modifie que ses propres données (private.my_commune()).
-- Rôles : points_collecte et tournees lisibles par maire, adjoint, secrétariat, technique ; l'agent lit les points et SES tournées
--   (agent_id = auth.uid()) et ne peut changer que le statut de ses tournées (planifiee -> en_cours -> terminee), garanti par trigger.
--   Écriture (points, tournées, lien) : maire, secrétariat, technique.
-- Statuts de tournée : planifiee, en_cours, terminee, annulee ; terminee et annulee sont définitives.
-- Migration idempotente : peut être rejouée sans erreur.

create table if not exists public.points_collecte(
  id uuid primary key default gen_random_uuid(),
  commune_id uuid not null default private.my_commune() references public.communes(id) on delete cascade,
  nom text not null check (char_length(btrim(nom)) between 1 and 200),
  geo jsonb check (
    geo is null or (
      jsonb_typeof(geo) = 'object'
      and jsonb_typeof(geo -> 'lat') = 'number' and jsonb_typeof(geo -> 'lng') = 'number'
      and (geo ->> 'lat')::numeric between -90 and 90 and (geo ->> 'lng')::numeric between -180 and 180
    )
  ),
  type text not null default 'bac' check (type in ('bac','point_regroupement','decheterie','depot_sauvage')),
  created_at timestamptz not null default now(),
  unique (id, commune_id)
);

create table if not exists public.tournees(
  id uuid primary key default gen_random_uuid(),
  commune_id uuid not null default private.my_commune() references public.communes(id) on delete cascade,
  jour date not null default current_date,
  agent_id uuid not null references auth.users(id),
  statut text not null default 'planifiee' check (statut in ('planifiee','en_cours','terminee','annulee')),
  created_at timestamptz not null default now()
);

create table if not exists public.signalements_points(
  signalement_id uuid primary key references public.signalements_citoyens(id) on delete cascade,
  commune_id uuid not null default private.my_commune() references public.communes(id) on delete cascade,
  point_id uuid not null,
  created_at timestamptz not null default now(),
  foreign key (point_id, commune_id) references public.points_collecte(id, commune_id)
);

create index if not exists points_collecte_commune_idx on public.points_collecte(commune_id, type);
create index if not exists tournees_commune_jour_idx on public.tournees(commune_id, jour);
create index if not exists tournees_agent_idx on public.tournees(agent_id);
create index if not exists signalements_points_commune_idx on public.signalements_points(commune_id);
create index if not exists signalements_points_point_idx on public.signalements_points(point_id);

-- Cohérence de commune : l'agent d'une tournée appartient à la commune ; le signalement rattaché aussi (la FK composite couvre le point).
create or replace function private.tournees_garde() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'INSERT' or new.agent_id is distinct from old.agent_id then
    if not exists (select 1 from public.profiles p where p.id = new.agent_id and p.commune_id = new.commune_id) then
      raise exception 'Agent hors de la commune' using errcode = '23514';
    end if;
  end if;
  if tg_op = 'UPDATE' then
    if old.statut in ('terminee','annulee') and new.statut is distinct from old.statut then
      raise exception 'Tournée % : statut définitif', old.statut using errcode = '55000';
    end if;
    if (select private.my_role()) = 'agent' then
      if new.commune_id is distinct from old.commune_id or new.jour is distinct from old.jour or new.agent_id is distinct from old.agent_id then
        raise exception 'Un agent ne peut modifier que le statut de sa tournée' using errcode = '42501';
      end if;
      if not ((old.statut = 'planifiee' and new.statut in ('planifiee','en_cours')) or (old.statut = 'en_cours' and new.statut in ('en_cours','terminee'))) then
        raise exception 'Transition de statut non autorisée pour un agent' using errcode = '42501';
      end if;
    end if;
  end if;
  return new;
end $$;
revoke all on function private.tournees_garde() from public;
drop trigger if exists tournees_garde on public.tournees;
create trigger tournees_garde before insert or update on public.tournees for each row execute function private.tournees_garde();

create or replace function private.signalements_points_garde() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if not exists (select 1 from public.signalements_citoyens s where s.id = new.signalement_id and s.commune_id = new.commune_id) then
    raise exception 'Signalement hors de la commune' using errcode = '23514';
  end if;
  return new;
end $$;
revoke all on function private.signalements_points_garde() from public;
drop trigger if exists signalements_points_garde on public.signalements_points;
create trigger signalements_points_garde before insert or update on public.signalements_points for each row execute function private.signalements_points_garde();

alter table public.points_collecte enable row level security;
alter table public.tournees enable row level security;
alter table public.signalements_points enable row level security;
revoke all on public.points_collecte, public.tournees, public.signalements_points from anon;

do $$ declare t text; begin
  foreach t in array array['points_collecte','tournees','signalements_points'] loop
    -- Écriture : maire, secrétariat, technique, de la commune uniquement
    execute format('drop policy if exists %I on public.%I', t || '_creation', t);
    execute format('create policy %I on public.%I for insert to authenticated with check ((select private.my_role()) in (''maire'',''secretariat'',''technique'') and commune_id = (select private.my_commune()))', t || '_creation', t);
    execute format('drop policy if exists %I on public.%I', t || '_modification', t);
    execute format('create policy %I on public.%I for update to authenticated using ((select private.my_role()) in (''maire'',''secretariat'',''technique'') and commune_id = (select private.my_commune())) with check ((select private.my_role()) in (''maire'',''secretariat'',''technique'') and commune_id = (select private.my_commune()))', t || '_modification', t);
    execute format('drop policy if exists %I on public.%I', t || '_suppression', t);
    execute format('create policy %I on public.%I for delete to authenticated using ((select private.my_role()) in (''maire'',''secretariat'',''technique'') and commune_id = (select private.my_commune()))', t || '_suppression', t);
    -- Garde-fous communs aux autres tables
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

-- Lecture
drop policy if exists points_collecte_lecture on public.points_collecte;
create policy points_collecte_lecture on public.points_collecte for select to authenticated
  using ((select private.my_role()) in ('maire','adjoint','secretariat','technique','agent') and commune_id = (select private.my_commune()));

drop policy if exists tournees_lecture on public.tournees;
create policy tournees_lecture on public.tournees for select to authenticated
  using (commune_id = (select private.my_commune()) and (
    (select private.my_role()) in ('maire','adjoint','secretariat','technique')
    or ((select private.my_role()) = 'agent' and agent_id = (select auth.uid()))));

drop policy if exists signalements_points_lecture on public.signalements_points;
create policy signalements_points_lecture on public.signalements_points for select to authenticated
  using ((select private.my_role()) in ('maire','adjoint','secretariat','technique') and commune_id = (select private.my_commune()));

-- L'agent met à jour le statut de SES tournées (colonnes et transitions verrouillées par le trigger tournees_garde)
drop policy if exists tournees_statut_agent on public.tournees;
create policy tournees_statut_agent on public.tournees for update to authenticated
  using ((select private.my_role()) = 'agent' and agent_id = (select auth.uid()) and commune_id = (select private.my_commune()))
  with check ((select private.my_role()) = 'agent' and agent_id = (select auth.uid()) and commune_id = (select private.my_commune()));
