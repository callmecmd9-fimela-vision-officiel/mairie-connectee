-- MARCHÉS COMMUNAUX ET DROITS DE PLACE (espace mairie > Administration > Marchés et droits de place).
-- Distinct des marchés PUBLICS (table public.marches, commande publique) : ici, les marchés de commerce de la commune (étals, jours de tenue).
-- PROPOSÉE, non appliquée. Idempotente. Prérequis : 20261203000200 (contribuables, taxes_locales, roles_imposition, generer_role_imposition),
-- 20261203000400 (mes_roles_imposition, initier_paiement_taxe), 20261203000500 (paiement mobile).
--
-- AUCUNE NOUVELLE CAISSE : un droit de place est un rôle d'imposition ordinaire (public.roles_imposition) rattaché à une taxe de type « marche »
-- (public.taxes_locales). Le citoyen occupant le voit dans « Mes taxes » (RPC mes_roles_imposition) et paie par le circuit existant
-- (initier_paiement_taxe -> webhook / guichet payer_role_imposition -> paiements_taxes + quittances). Ces fonctions ne sont pas modifiées.
-- droits_place.statut est un MIROIR du rôle (trigger sur roles_imposition) : emise -> emis, en_attente_paiement -> en_attente, payee -> paye, annulee -> annule.
--
-- Colonnes : celles du contrat + commune_id sur emplacements et droits_place (RLS par commune_id directe, clés étrangères composites
-- (id, commune_id) : aucun lien possible entre communes) + role_id (lien vers le rôle d'imposition).
-- emplacements.occupant = contribuables.id (fiche fiscale de l'occupant ; le citoyen est relié à sa fiche par user_id / téléphone vérifié, cf. lot 16).
-- marches_communaux.geo = {"lat": nombre, "lng": nombre} (facultatif).
-- Droits : lecture maire / agent / finances ; écriture marchés et emplacements : maire / agent ; suppression : maire ;
-- émission et annulation d'un droit : finances uniquement (comme generer_role_imposition) ; aucune écriture directe sur droits_place.

-- 1) Tables
create table if not exists public.marches_communaux(
  id uuid primary key default gen_random_uuid(),
  commune_id uuid not null default private.my_commune() references public.communes(id) on delete cascade,
  nom text not null check (char_length(btrim(nom)) between 1 and 150),
  jours text[] not null check (
    cardinality(jours) between 1 and 7
    and jours <@ array['lundi','mardi','mercredi','jeudi','vendredi','samedi','dimanche']::text[]
  ),
  adresse text check (char_length(adresse) <= 300),
  geo jsonb check (
    geo is null or case
      when jsonb_typeof(geo) = 'object' and jsonb_typeof(geo -> 'lat') = 'number' and jsonb_typeof(geo -> 'lng') = 'number'
        then (geo ->> 'lat')::numeric between -90 and 90 and (geo ->> 'lng')::numeric between -180 and 180
      else false
    end
  ),
  created_at timestamptz not null default now(),
  unique (id, commune_id)
);
create unique index if not exists marches_communaux_nom_uidx on public.marches_communaux(commune_id, lower(btrim(nom)));

create table if not exists public.emplacements(
  id uuid primary key default gen_random_uuid(),
  commune_id uuid not null default private.my_commune() references public.communes(id) on delete cascade,
  marche_id uuid not null,
  numero text not null check (char_length(btrim(numero)) between 1 and 30),
  occupant uuid,
  statut text not null default 'libre' check (statut in ('libre','occupe','suspendu')),
  created_at timestamptz not null default now(),
  check (statut <> 'occupe' or occupant is not null),
  check (statut <> 'libre' or occupant is null),
  foreign key (marche_id, commune_id) references public.marches_communaux(id, commune_id) on delete restrict,
  foreign key (occupant, commune_id) references public.contribuables(id, commune_id) on delete restrict,
  unique (id, commune_id)
);
create unique index if not exists emplacements_numero_uidx on public.emplacements(marche_id, lower(btrim(numero)));
create index if not exists emplacements_commune_idx on public.emplacements(commune_id, marche_id);
create index if not exists emplacements_occupant_idx on public.emplacements(occupant) where occupant is not null;

create table if not exists public.droits_place(
  id uuid primary key default gen_random_uuid(),
  commune_id uuid not null default private.my_commune() references public.communes(id) on delete cascade,
  emplacement_id uuid not null,
  periode text not null check (periode ~ '^[0-9]{4}(-(0[1-9]|1[0-2]))?$'),
  montant numeric(15,2) not null check (montant > 0),
  statut text not null default 'emis' check (statut in ('emis','en_attente','paye','annule')),
  role_id uuid not null references public.roles_imposition(id) on delete restrict,
  created_at timestamptz not null default now(),
  foreign key (emplacement_id, commune_id) references public.emplacements(id, commune_id) on delete restrict,
  unique (role_id)
);
create unique index if not exists droits_place_periode_uidx on public.droits_place(emplacement_id, periode) where statut <> 'annule';
create index if not exists droits_place_commune_idx on public.droits_place(commune_id, created_at desc);

-- 2) RLS (même schéma que le lot 15 : politiques de rôle + politiques restrictives communes)
do $$
declare t text; ecr text;
begin
  foreach t in array array['marches_communaux','emplacements','droits_place'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from public, anon, authenticated', t);
    execute format('grant select on public.%I to authenticated', t);
    execute format('drop policy if exists %I on public.%I', t || '_lecture', t);
    execute format('create policy %I on public.%I for select to authenticated using ((select private.my_role()) in (''maire'',''agent'',''finances'') and commune_id = (select private.my_commune()))', t || '_lecture', t);

    ecr := case when t = 'droits_place' then null else '''maire'',''agent''' end;
    execute format('drop policy if exists %I on public.%I', t || '_creation', t);
    execute format('drop policy if exists %I on public.%I', t || '_modification', t);
    execute format('drop policy if exists %I on public.%I', t || '_suppression', t);
    execute format('revoke insert, update, delete on public.%I from authenticated', t);
    if ecr is not null then
      execute format('grant insert, update, delete on public.%I to authenticated', t);
      execute format('create policy %I on public.%I for insert to authenticated with check ((select private.my_role()) in (%s) and commune_id = (select private.my_commune()))', t || '_creation', t, ecr);
      execute format('create policy %I on public.%I for update to authenticated using ((select private.my_role()) in (%s) and commune_id = (select private.my_commune())) with check ((select private.my_role()) in (%s) and commune_id = (select private.my_commune()))', t || '_modification', t, ecr, ecr);
      execute format('create policy %I on public.%I for delete to authenticated using ((select private.my_role()) = ''maire'' and commune_id = (select private.my_commune()))', t || '_suppression', t);
    end if;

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

-- 3) Miroir du statut : le circuit de paiement existant change roles_imposition.statut ; droits_place suit (jamais l'inverse).
create or replace function private.droits_place_sync_statut() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  update public.droits_place
     set statut = case new.statut when 'emise' then 'emis' when 'en_attente_paiement' then 'en_attente' when 'payee' then 'paye' else 'annule' end
   where role_id = new.id and commune_id = new.commune_id;
  return null;
end $$;
revoke all on function private.droits_place_sync_statut() from public, anon, authenticated;
drop trigger if exists trg_droits_place_sync on public.roles_imposition;
create trigger trg_droits_place_sync after update of statut on public.roles_imposition
  for each row when (old.statut is distinct from new.statut) execute function private.droits_place_sync_statut();

-- 4) Occupants possibles : nom / prénom / type seulement (ni téléphone ni adresse). Les agents n'ont pas accès direct à contribuables.
create or replace function public.occupants_possibles()
returns table(id uuid, nom text, prenom text, type text)
language plpgsql stable security definer set search_path = '' as $$
begin
  if (select auth.uid()) is null then
    raise exception 'Authentification requise.' using errcode = '28000';
  end if;
  if coalesce(((select auth.jwt()) ->> 'is_anonymous')::boolean, false)
     or (select private.my_commune()) is null or (select private.my_role()) not in ('maire','agent','finances') then
    raise exception 'Accès refusé.' using errcode = '42501';
  end if;
  return query
    select c.id, c.nom, c.prenom, c.type
      from public.contribuables c
     where c.commune_id = (select private.my_commune())
     order by c.nom, c.prenom nulls first;
end $$;

-- 5) Émission d'un droit de place : finances. Crée la taxe « marche » de la période puis le rôle via generer_role_imposition (circuit existant).
--    Une taxe par (emplacement, période) : montant_base = montant, périodicité « annuel » (×1) ; l'unicité rôle (contribuable, taxe, année) joue donc par période.
create or replace function public.generer_droit_place(p_emplacement_id uuid, p_periode text, p_montant numeric)
returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_commune uuid := (select private.my_commune());
  v_e public.emplacements%rowtype;
  v_m public.marches_communaux%rowtype;
  v_taxe uuid;
  v_role uuid;
  v_id uuid;
begin
  if (select auth.uid()) is null then
    raise exception 'Authentification requise.' using errcode = '28000';
  end if;
  if coalesce(((select auth.jwt()) ->> 'is_anonymous')::boolean, false)
     or v_commune is null or (select private.my_role()) is distinct from 'finances' then
    raise exception 'Accès refusé : seul le rôle « finances » peut émettre un droit de place.' using errcode = '42501';
  end if;
  if not (select private.hors_maintenance()) then
    raise exception 'Plateforme en maintenance.' using errcode = '55000';
  end if;
  if p_periode is null or p_periode !~ '^[0-9]{4}(-(0[1-9]|1[0-2]))?$' or left(p_periode, 4)::int not between 2000 and 2100 then
    raise exception 'Période invalide (AAAA ou AAAA-MM).' using errcode = '22023';
  end if;
  if p_montant is null or p_montant <= 0 then
    raise exception 'Le montant doit être strictement positif.' using errcode = '22023';
  end if;
  select * into v_e from public.emplacements where id = p_emplacement_id and commune_id = v_commune for update;
  if not found then
    raise exception 'Emplacement introuvable.' using errcode = 'P0002';
  end if;
  if v_e.statut is distinct from 'occupe' or v_e.occupant is null then
    raise exception 'Cet emplacement n''a pas d''occupant : affectez un occupant avant d''émettre un droit.' using errcode = '55000';
  end if;
  perform 1 from public.droits_place where emplacement_id = v_e.id and periode = p_periode and statut <> 'annule';
  if found then
    raise exception 'Un droit de place existe déjà pour cet emplacement et cette période.' using errcode = '23505';
  end if;
  select * into v_m from public.marches_communaux where id = v_e.marche_id and commune_id = v_commune;

  insert into public.taxes_locales(commune_id, libelle, type, montant_base, periodicite)
  values (v_commune, left('Droit de place - ' || v_m.nom || ' - emplacement ' || v_e.numero || ' - ' || p_periode, 150), 'marche', p_montant, 'annuel')
  returning id into v_taxe;

  v_role := public.generer_role_imposition(v_e.occupant, v_taxe, left(p_periode, 4)::int);

  insert into public.droits_place(commune_id, emplacement_id, periode, montant, role_id)
  values (v_commune, v_e.id, p_periode, p_montant, v_role)
  returning id into v_id;
  return v_id;
end $$;

-- 6) Annulation d'un droit : finances, seulement tant que rien n'est engagé (rôle « émis » : ni paiement en cours ni payé).
create or replace function public.annuler_droit_place(p_droit_id uuid)
returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_commune uuid := (select private.my_commune());
  v_d public.droits_place%rowtype;
  v_n integer;
begin
  if (select auth.uid()) is null then
    raise exception 'Authentification requise.' using errcode = '28000';
  end if;
  if coalesce(((select auth.jwt()) ->> 'is_anonymous')::boolean, false)
     or v_commune is null or (select private.my_role()) is distinct from 'finances' then
    raise exception 'Accès refusé : seul le rôle « finances » peut annuler un droit de place.' using errcode = '42501';
  end if;
  if not (select private.hors_maintenance()) then
    raise exception 'Plateforme en maintenance.' using errcode = '55000';
  end if;
  select * into v_d from public.droits_place where id = p_droit_id and commune_id = v_commune for update;
  if not found then
    raise exception 'Droit de place introuvable.' using errcode = 'P0002';
  end if;
  update public.roles_imposition set statut = 'annulee' where id = v_d.role_id and commune_id = v_commune and statut = 'emise';
  get diagnostics v_n = row_count;
  if v_n = 0 then
    raise exception 'Annulation refusée : le droit est en cours de paiement, payé ou déjà annulé.' using errcode = '55000';
  end if;
end $$;

revoke all on function public.occupants_possibles() from public, anon;
grant execute on function public.occupants_possibles() to authenticated;
revoke all on function public.generer_droit_place(uuid, text, numeric) from public, anon;
grant execute on function public.generer_droit_place(uuid, text, numeric) to authenticated;
revoke all on function public.annuler_droit_place(uuid) from public, anon;
grant execute on function public.annuler_droit_place(uuid) to authenticated;
