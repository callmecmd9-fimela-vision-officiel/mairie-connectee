-- Module Cimetières (Administration > Cimetières) : cimetières de la commune et concessions funéraires.
-- Aucun lien avec le registre d'état civil (suspendu) : numero_acte est un texte libre, sans clé étrangère.
-- Isolation : chaque commune ne voit et ne modifie que ses propres données (private.my_commune()).
-- concessions porte aussi commune_id (en plus des colonnes demandées) pour que la RLS fonctionne comme sur les autres tables ;
-- la cohérence avec le cimetière parent est garantie par une clé étrangère composite (cimetiere_id, commune_id).
-- Rôles : lecture maire, adjoint, secrétariat, technique ; écriture maire, secrétariat.
-- Concession expirée : état DÉRIVÉ (statut 'active' et date_fin < jour courant), jamais stocké ; signalée par l'interface (js/cimetieres.js).
-- Données personnelles (titulaire) : pas de trigger private.audit sur concessions (le journal ne doit pas recopier le nom du titulaire) ;
-- les concessions ne sont jamais supprimées (traçabilité) : statut 'resiliee'.
-- Migration idempotente : peut être rejouée sans erreur.

create table if not exists public.cimetieres(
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
  created_at timestamptz not null default now(),
  unique (id, commune_id)
);

create table if not exists public.concessions(
  id uuid primary key default gen_random_uuid(),
  commune_id uuid not null default private.my_commune() references public.communes(id) on delete cascade,
  cimetiere_id uuid not null,
  numero text not null check (char_length(btrim(numero)) between 1 and 60),
  titulaire text not null check (char_length(btrim(titulaire)) between 1 and 200),
  type text not null default 'temporaire' check (type in ('temporaire','trentenaire','cinquantenaire','perpetuelle')),
  date_debut date not null default current_date,
  date_fin date,
  statut text not null default 'active' check (statut in ('active','renouvelee','resiliee')),
  numero_acte text check (char_length(numero_acte) <= 60),
  created_at timestamptz not null default now(),
  foreign key (cimetiere_id, commune_id) references public.cimetieres(id, commune_id),
  unique (cimetiere_id, numero),
  check (type = 'perpetuelle' or date_fin is not null),
  check (date_fin is null or date_fin >= date_debut)
);

create index if not exists cimetieres_commune_idx on public.cimetieres(commune_id);
create index if not exists concessions_commune_fin_idx on public.concessions(commune_id, date_fin);
create index if not exists concessions_cimetiere_idx on public.concessions(cimetiere_id);

alter table public.cimetieres enable row level security;
alter table public.concessions enable row level security;

revoke all on public.cimetieres, public.concessions from anon;
revoke delete on public.concessions from authenticated;

do $$ declare t text; begin
  foreach t in array array['cimetieres','concessions'] loop
    execute format('drop policy if exists %I on public.%I', t || '_lecture', t);
    execute format('create policy %I on public.%I for select to authenticated using ((select private.my_role()) in (''maire'',''adjoint'',''secretariat'',''technique'') and commune_id = (select private.my_commune()))', t || '_lecture', t);
    execute format('drop policy if exists %I on public.%I', t || '_creation', t);
    execute format('create policy %I on public.%I for insert to authenticated with check ((select private.my_role()) in (''maire'',''secretariat'') and commune_id = (select private.my_commune()))', t || '_creation', t);
    execute format('drop policy if exists %I on public.%I', t || '_modification', t);
    execute format('create policy %I on public.%I for update to authenticated using ((select private.my_role()) in (''maire'',''secretariat'') and commune_id = (select private.my_commune())) with check ((select private.my_role()) in (''maire'',''secretariat'') and commune_id = (select private.my_commune()))', t || '_modification', t);
    -- Garde-fous communs aux autres tables : isolation stricte, comptes anonymes bloqués, maintenance serveur, super_admin sans écriture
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
  end loop;
end $$;

-- Suppression d'un cimetière : seulement s'il n'a aucune concession (la clé étrangère bloque les autres) ; journal sans donnée personnelle.
drop policy if exists cimetieres_suppression on public.cimetieres;
create policy cimetieres_suppression on public.cimetieres for delete to authenticated
  using ((select private.my_role()) in ('maire','secretariat') and commune_id = (select private.my_commune()));
drop trigger if exists audit_cimetieres on public.cimetieres;
create trigger audit_cimetieres after insert or update or delete on public.cimetieres for each row execute function private.audit();
