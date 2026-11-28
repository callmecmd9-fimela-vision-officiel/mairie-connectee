-- ESSAI : tout est annulé à la fin (ROLLBACK).
begin;

-- ===== 20261211000300_cimetieres_concessions =====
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


-- ===== 20261211000400_registre_foncier =====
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


-- ===== 20261211000500_registre_arretes =====
-- Registre des arrêtés municipaux : table arretes, numérotation atomique par commune et par année, signature, publication, vérification publique (QR).
-- Idempotente. Brouillon sans numéro : le numéro est attribué à la signature (RPC arrete_signer), sous verrou, dans la même transaction que la signature
-- (une signature annulée n'avale donc aucun numéro : pas de trou). Aucune dépendance vers la transmission de légalité (hors périmètre) :
-- seule la colonne acte_type est posée pour la préparer.
-- Isolation : commune_id = private.my_commune() ; aucune écriture directe de statut, numero, date_signature ou signataire_id par les clients.

-- 1) Table -----------------------------------------------------------------------------------------
create table if not exists public.arretes (
  id uuid primary key default gen_random_uuid(),
  commune_id uuid not null default private.my_commune() references public.communes(id) on delete cascade,
  numero integer check (numero is null or numero > 0),
  annee integer not null default (extract(year from now() at time zone 'Africa/Dakar'))::integer check (annee between 2000 and 2200),
  objet text not null check (char_length(btrim(objet)) between 3 and 300),
  texte text not null check (char_length(btrim(texte)) between 1 and 20000),
  statut text not null default 'brouillon' check (statut in ('brouillon', 'signe', 'publie')),
  date_signature date,
  signataire_id uuid,
  acte_type text not null default 'arrete_reglementaire' check (acte_type ~ '^[a-z][a-z_]{2,39}$'),
  created_at timestamptz not null default now(),
  constraint arretes_brouillon_sans_numero check (statut <> 'brouillon' or (numero is null and date_signature is null and signataire_id is null)),
  constraint arretes_signe_complet check (statut = 'brouillon' or (numero is not null and date_signature is not null and signataire_id is not null))
);
alter table public.arretes add column if not exists acte_type text not null default 'arrete_reglementaire';
create unique index if not exists arretes_numero_uq on public.arretes (commune_id, annee, numero) where numero is not null;
create index if not exists arretes_commune_idx on public.arretes (commune_id, annee desc, numero desc);

-- 2) Garde : un arrêté signé est figé (seule la publication fait évoluer le statut) et ne s'efface pas -------
create or replace function private.arretes_garde() returns trigger language plpgsql set search_path = '' as $$
begin
  if tg_op = 'DELETE' then
    if old.statut <> 'brouillon' then raise exception 'Un arrêté signé ne peut pas être supprimé'; end if;
    return old;
  end if;
  if tg_op = 'UPDATE' and old.statut <> 'brouillon' then
    if new.statut is distinct from old.statut and not (old.statut = 'signe' and new.statut = 'publie') then
      raise exception 'Transition de statut interdite';
    end if;
    if new.id is distinct from old.id or new.commune_id is distinct from old.commune_id or new.numero is distinct from old.numero
       or new.annee is distinct from old.annee or new.objet is distinct from old.objet or new.texte is distinct from old.texte
       or new.date_signature is distinct from old.date_signature or new.signataire_id is distinct from old.signataire_id
       or new.acte_type is distinct from old.acte_type or new.created_at is distinct from old.created_at then
      raise exception 'Un arrêté signé n''est plus modifiable';
    end if;
  end if;
  if tg_op = 'UPDATE' and old.statut = 'brouillon' and (new.commune_id is distinct from old.commune_id or new.created_at is distinct from old.created_at) then
    raise exception 'Champ non modifiable';
  end if;
  return new;
end $$;
revoke all on function private.arretes_garde() from public, anon, authenticated;
drop trigger if exists arretes_garde on public.arretes;
create trigger arretes_garde before update or delete on public.arretes for each row execute function private.arretes_garde();
do $$ begin
  if not exists (select 1 from pg_trigger where tgname = 'audit_arretes' and tgrelid = 'public.arretes'::regclass) and to_regprocedure('private.audit()') is not null then
    execute 'create trigger audit_arretes after insert or update or delete on public.arretes for each row execute function private.audit()';
  end if;
end $$;

-- 3) RLS ----------------------------------------------------------------------------------------------
alter table public.arretes enable row level security;
drop policy if exists arretes_lecture on public.arretes;
drop policy if exists arretes_creation on public.arretes;
drop policy if exists arretes_modification on public.arretes;
drop policy if exists arretes_suppression on public.arretes;
drop policy if exists bloque_anonymes_arretes on public.arretes;
drop policy if exists isolation_commune on public.arretes;
drop policy if exists maintenance_serveur on public.arretes;
drop policy if exists sa_no_insert on public.arretes;
drop policy if exists sa_no_update on public.arretes;
drop policy if exists sa_no_delete on public.arretes;
create policy arretes_lecture on public.arretes for select to authenticated
  using ((select private.can('{maire,cabinet,secretariat}'::text[])) and commune_id = (select private.my_commune()));
create policy arretes_creation on public.arretes for insert to authenticated
  with check ((select private.can('{maire,cabinet,secretariat}'::text[])) and commune_id = (select private.my_commune()) and statut = 'brouillon');
create policy arretes_modification on public.arretes for update to authenticated
  using ((select private.can('{maire,cabinet,secretariat}'::text[])) and commune_id = (select private.my_commune()) and statut = 'brouillon')
  with check ((select private.can('{maire,cabinet,secretariat}'::text[])) and commune_id = (select private.my_commune()) and statut = 'brouillon');
create policy arretes_suppression on public.arretes for delete to authenticated
  using ((select private.can('{maire,cabinet,secretariat}'::text[])) and commune_id = (select private.my_commune()) and statut = 'brouillon');
create policy bloque_anonymes_arretes on public.arretes as restrictive for all to authenticated
  using (coalesce((((select auth.jwt()) ->> 'is_anonymous'))::boolean, false) = false)
  with check (coalesce((((select auth.jwt()) ->> 'is_anonymous'))::boolean, false) = false);
create policy isolation_commune on public.arretes as restrictive for all to authenticated
  using (commune_id::text = (select private.my_commune())::text) with check (commune_id::text = (select private.my_commune())::text);
create policy maintenance_serveur on public.arretes as restrictive for all to authenticated
  using ((select private.hors_maintenance())) with check ((select private.hors_maintenance()));
create policy sa_no_insert on public.arretes as restrictive for insert to authenticated with check (not public.is_super_admin());
create policy sa_no_update on public.arretes as restrictive for update to authenticated using (not public.is_super_admin());
create policy sa_no_delete on public.arretes as restrictive for delete to authenticated using (not public.is_super_admin());

revoke all on public.arretes from anon, authenticated;
grant select, delete on public.arretes to authenticated;
grant insert (commune_id, acte_type, objet, texte) on public.arretes to authenticated;
grant update (acte_type, objet, texte) on public.arretes to authenticated;

-- 4) Numérotation atomique : verrou transactionnel par (commune, année), puis max + 1.
--    Le verrou est tenu jusqu'à la fin de la transaction de signature : numéros consécutifs, sans doublon, sans trou.
create or replace function private.arrete_prochain_numero(p_commune uuid, p_annee integer) returns integer
language plpgsql security definer set search_path = '' as $$
declare n integer;
begin
  perform pg_advisory_xact_lock(hashtextextended('arretes:' || p_commune::text || ':' || p_annee::text, 0));
  select coalesce(max(a.numero), 0) + 1 into n from public.arretes a where a.commune_id = p_commune and a.annee = p_annee;
  return n;
end $$;
revoke all on function private.arrete_prochain_numero(uuid, integer) from public, anon, authenticated;

-- 5) Signature (Maire uniquement) : attribue le numéro, fige l'arrêté. Idempotente si déjà signé.
create or replace function public.arrete_signer(p_id uuid) returns public.arretes
language plpgsql security definer set search_path = '' as $$
declare u uuid := auth.uid(); a public.arretes; d date := (now() at time zone 'Africa/Dakar')::date; n integer;
begin
  if u is null then raise exception 'Session requise'; end if;
  select * into a from public.arretes where id = p_id for update;
  if a.id is null then raise exception 'Arrêté introuvable'; end if;
  if not exists (select 1 from public.profiles p where p.id = u and p.commune_id = a.commune_id and p.role::text = 'maire' and coalesce(p.actif, true)) then
    raise exception 'Accès refusé : seul le Maire signe un arrêté';
  end if;
  if a.statut <> 'brouillon' then return a; end if;
  n := private.arrete_prochain_numero(a.commune_id, extract(year from d)::integer);
  update public.arretes set numero = n, annee = extract(year from d)::integer, statut = 'signe', date_signature = d, signataire_id = u
   where id = a.id returning * into a;
  return a;
end $$;
revoke all on function public.arrete_signer(uuid) from public, anon;
grant execute on function public.arrete_signer(uuid) to authenticated;

-- 6) Publication : arrêté signé -> statut publie + ligne dans Publications (réseau « Mairie », visible dans les actualités publiques). Idempotente.
do $$ begin
  if exists (select 1 from pg_constraint where conname = 'publications_reseau_check' and conrelid = 'public.publications'::regclass
             and pg_get_constraintdef(oid) not like '%Mairie%') then
    alter table public.publications drop constraint publications_reseau_check;
    alter table public.publications add constraint publications_reseau_check
      check (reseau = any (array['Facebook'::text, 'Instagram'::text, 'TikTok'::text, 'YouTube'::text, 'Mairie'::text]));
  end if;
end $$;

create or replace function public.arrete_publier(p_id uuid) returns public.arretes
language plpgsql security definer set search_path = '' as $$
declare u uuid := auth.uid(); a public.arretes;
begin
  if u is null then raise exception 'Session requise'; end if;
  select * into a from public.arretes where id = p_id for update;
  if a.id is null then raise exception 'Arrêté introuvable'; end if;
  if not exists (select 1 from public.profiles p where p.id = u and p.commune_id = a.commune_id and p.role::text in ('maire', 'cabinet', 'secretariat') and coalesce(p.actif, true)) then
    raise exception 'Accès refusé';
  end if;
  if a.statut = 'publie' then return a; end if;
  if a.statut <> 'signe' then raise exception 'L''arrêté doit être signé avant d''être publié'; end if;
  update public.arretes set statut = 'publie' where id = a.id returning * into a;
  insert into public.publications (commune_id, reseau, jour, texte, statut, categorie, created_by)
  values (a.commune_id, 'Mairie', (now() at time zone 'Africa/Dakar')::date,
          left('Arrêté n° ' || a.numero || '/' || a.annee || ' : ' || a.objet, 2200), 'publie', 'avis', u);
  return a;
end $$;
revoke all on function public.arrete_publier(uuid) from public, anon;
grant execute on function public.arrete_publier(uuid) to authenticated;

-- 7) Vérification publique (QR Code) : référence AR-<id sans tirets>, uniquement arrêtés signés ou publiés, aucune donnée personnelle.
create or replace function public.verifier_arrete(p_ref text)
returns table (commune text, numero integer, annee integer, objet text, statut text, date_signature date, acte_type text)
language sql stable security definer set search_path = '' as $$
  select c.nom, a.numero, a.annee, a.objet, a.statut, a.date_signature, a.acte_type
  from public.arretes a join public.communes c on c.id = a.commune_id
  where a.statut in ('signe', 'publie')
    and a.id = case when upper(btrim(p_ref)) ~ '^AR-[0-9A-F]{32}$' then substr(upper(btrim(p_ref)), 4)::uuid end $$;
revoke all on function public.verifier_arrete(text) from public;
grant execute on function public.verifier_arrete(text) to anon, authenticated;


-- ===== 20261212000100_transmissions_legalite =====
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


-- ===== 20261212000200_collecte_dechets =====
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


-- ===== 20261213000100_export_finances_locales =====
-- Interopérabilité en LECTURE SEULE : export des finances locales (recettes encaissées, marchés, engagements issus des marchés) en JSON + CSV. Idempotent.
-- Aucune écriture dans budgets, budget_lignes, engagements (la RPC ne fait que les lire ; seule une ligne d'audit_log est insérée).
-- Hors périmètre : budget, saisie de comptabilité. Pas de nom, de citoyen_id ni de téléphone dans l'export (minimisation des données).
-- Choix de conception (à valider par les finances) :
--  * Recettes = paiements_taxes au statut « paye » (taxes ET demandes : encaisser_demande y écrit chaque encaissement), datés en Africa/Dakar.
--  * Marchés = statuts attribué → réceptionné, année de la date d'attribution (à défaut lancement, puis création) ; montant total = marché + avenants.
--  * Aucun lien marché → engagement n'existait dans le schéma : table de rattachement marches_engagements (configuration, aucune écriture dans engagements).
--  * Le budget est suspendu (fonctionnalites_plateforme.budget_local) : tant qu'il l'est, les engagements ne sont PAS lus (liste vide, engagements_suspendus = true)
--    afin de ne pas contourner par une RPC SECURITY DEFINER le verrou de lecture posé par 20261210000100.
--  * Reproductible : tri total, aucune donnée horodatée dans « donnees » / « csv » ; « empreinte » (SHA-256) identique pour deux appels sur les mêmes données.
--  * Prérequis : 20261202000100 (engagements), 20261202000200 (marchés, avenants), 20261202001800 (paiements_taxes.num_quittance), 20261210000100 (fonctionnalite_active).

-- 1. Table de correspondance nature -> compte (paramétrable, par commune). Codes : taxe:<type_taxe> · demande:<type de demande> · marche:<type_marche|non_classe> · engagement:marche
create table if not exists public.mapping_comptable(
  id uuid primary key default gen_random_uuid(),
  commune_id uuid not null default private.my_commune() references public.communes(id) on delete cascade,
  code_nature text not null check (char_length(btrim(code_nature)) between 3 and 120 and code_nature ~ '^(taxe|demande|marche|engagement):'),
  compte text not null check (compte ~ '^[0-9A-Za-z.-]{1,20}$'),
  libelle text check (libelle is null or char_length(libelle) <= 120),
  created_at timestamptz not null default now(),
  unique (commune_id, code_nature)
);
create index if not exists mapping_comptable_commune_idx on public.mapping_comptable(commune_id);

alter table public.mapping_comptable enable row level security;
revoke all on public.mapping_comptable from public, anon;
revoke all on public.mapping_comptable from authenticated;
grant select, delete on public.mapping_comptable to authenticated;
grant insert (commune_id, code_nature, compte, libelle) on public.mapping_comptable to authenticated;
grant update (compte, libelle) on public.mapping_comptable to authenticated;

drop policy if exists mapping_comptable_lecture on public.mapping_comptable;
create policy mapping_comptable_lecture on public.mapping_comptable for select to authenticated
  using ((select private.my_role()) in ('maire', 'finances') and commune_id = (select private.my_commune()));
drop policy if exists mapping_comptable_creation on public.mapping_comptable;
create policy mapping_comptable_creation on public.mapping_comptable for insert to authenticated
  with check ((select private.my_role()) in ('maire', 'finances') and commune_id = (select private.my_commune()));
drop policy if exists mapping_comptable_modification on public.mapping_comptable;
create policy mapping_comptable_modification on public.mapping_comptable for update to authenticated
  using ((select private.my_role()) in ('maire', 'finances') and commune_id = (select private.my_commune()))
  with check ((select private.my_role()) in ('maire', 'finances') and commune_id = (select private.my_commune()));
drop policy if exists mapping_comptable_suppression on public.mapping_comptable;
create policy mapping_comptable_suppression on public.mapping_comptable for delete to authenticated
  using ((select private.my_role()) in ('maire', 'finances') and commune_id = (select private.my_commune()));
drop policy if exists isolation_commune on public.mapping_comptable;
create policy isolation_commune on public.mapping_comptable as restrictive for all to authenticated
  using (commune_id = (select private.my_commune())) with check (commune_id = (select private.my_commune()));
drop policy if exists bloque_anonymes_mapping_comptable on public.mapping_comptable;
create policy bloque_anonymes_mapping_comptable on public.mapping_comptable as restrictive for all to authenticated
  using (coalesce(((select auth.jwt()) ->> 'is_anonymous')::boolean, false) = false)
  with check (coalesce(((select auth.jwt()) ->> 'is_anonymous')::boolean, false) = false);
drop policy if exists maintenance_serveur on public.mapping_comptable;
create policy maintenance_serveur on public.mapping_comptable as restrictive for all to authenticated
  using ((select private.hors_maintenance())) with check ((select private.hors_maintenance()));
drop policy if exists sa_no_write_mapping on public.mapping_comptable;
create policy sa_no_write_mapping on public.mapping_comptable as restrictive for all to authenticated
  using (not public.is_super_admin()) with check (not public.is_super_admin());
drop trigger if exists audit_mapping_comptable on public.mapping_comptable;
create trigger audit_mapping_comptable after insert or update or delete on public.mapping_comptable for each row execute function private.audit();

-- 2. Rattachement d'un engagement existant à un marché (configuration ; la table engagements n'est ni lue ni écrite ici, sauf par l'export, jamais modifiée)
create table if not exists public.marches_engagements(
  marche_id uuid not null,
  engagement_id uuid not null references public.engagements(id) on delete cascade,
  commune_id uuid not null default private.my_commune() references public.communes(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (marche_id, engagement_id),
  foreign key (marche_id, commune_id) references public.marches(id, commune_id) on delete cascade
);
create index if not exists marches_engagements_commune_idx on public.marches_engagements(commune_id);
create index if not exists marches_engagements_engagement_idx on public.marches_engagements(engagement_id);

alter table public.marches_engagements enable row level security;
revoke all on public.marches_engagements from public, anon;
revoke all on public.marches_engagements from authenticated;
grant select, delete on public.marches_engagements to authenticated;
grant insert (marche_id, engagement_id, commune_id) on public.marches_engagements to authenticated;

drop policy if exists marches_engagements_lecture on public.marches_engagements;
create policy marches_engagements_lecture on public.marches_engagements for select to authenticated
  using ((select private.my_role()) in ('maire', 'adjoint', 'finances') and commune_id = (select private.my_commune()));
drop policy if exists marches_engagements_creation on public.marches_engagements;
create policy marches_engagements_creation on public.marches_engagements for insert to authenticated
  with check ((select private.my_role()) in ('maire', 'finances') and commune_id = (select private.my_commune()));
drop policy if exists marches_engagements_suppression on public.marches_engagements;
create policy marches_engagements_suppression on public.marches_engagements for delete to authenticated
  using ((select private.my_role()) in ('maire', 'finances') and commune_id = (select private.my_commune()));
drop policy if exists isolation_commune on public.marches_engagements;
create policy isolation_commune on public.marches_engagements as restrictive for all to authenticated
  using (commune_id = (select private.my_commune())) with check (commune_id = (select private.my_commune()));
drop policy if exists bloque_anonymes_marches_engagements on public.marches_engagements;
create policy bloque_anonymes_marches_engagements on public.marches_engagements as restrictive for all to authenticated
  using (coalesce(((select auth.jwt()) ->> 'is_anonymous')::boolean, false) = false)
  with check (coalesce(((select auth.jwt()) ->> 'is_anonymous')::boolean, false) = false);
drop policy if exists maintenance_serveur on public.marches_engagements;
create policy maintenance_serveur on public.marches_engagements as restrictive for all to authenticated
  using ((select private.hors_maintenance())) with check ((select private.hors_maintenance()));
drop policy if exists sa_no_write_marches_engagements on public.marches_engagements;
create policy sa_no_write_marches_engagements on public.marches_engagements as restrictive for all to authenticated
  using (not public.is_super_admin()) with check (not public.is_super_admin());
drop trigger if exists audit_marches_engagements on public.marches_engagements;
create trigger audit_marches_engagements after insert or update or delete on public.marches_engagements for each row execute function private.audit();

-- 3. Champ CSV : guillemets si ; " ou saut de ligne ; neutralise l'injection de formule (=, +, -, @, tabulation) ; NULL -> vide
create or replace function private.csv_champ(p text) returns text
language sql immutable set search_path = '' as $$
  select case when p is null then '' else (
    select case when position(';' in q) > 0 or position('"' in q) > 0 or position(chr(10) in q) > 0 or position(chr(13) in q) > 0
                then '"' || replace(q, '"', '""') || '"' else q end
      from (select case when left(p, 1) in ('=', '+', '-', '@', chr(9), chr(13)) then chr(39) || p else p end as q) s
  ) end
$$;
revoke all on function private.csv_champ(text) from public, anon, authenticated;

-- 4. Lignes sources (lecture seule, tri fait par l'appelant). p_eng = false : engagements non lus (budget suspendu).
create or replace function private.finances_locales_lignes(p_cid uuid, p_annee integer, p_eng boolean)
returns table(ord integer, section text, cle text, reference text, date_ligne date, code_nature text, libelle text, statut text, montant numeric, complement jsonb)
language sql stable set search_path = '' as $$
  select 1, 'recettes', p.id::text, coalesce(p.num_quittance, p.reference_paiement),
         (p.date_paiement at time zone 'Africa/Dakar')::date,
         case when p.demande_id is null then 'taxe:' || p.type_taxe else 'demande:' || coalesce(nullif(d.type, ''), p.type_taxe) end,
         p.type_taxe, p.statut, round(p.montant, 2),
         jsonb_build_object('source', p.source, 'reference_paiement', p.reference_paiement, 'num_quittance', p.num_quittance, 'origine', case when p.demande_id is null then 'taxe' else 'demande' end)
    from public.paiements_taxes p
    left join public.demandes d on d.id = p.demande_id and d.commune_id = p.commune_id
   where p.commune_id = p_cid and p.statut = 'paye' and p.date_paiement is not null
     and (p.date_paiement at time zone 'Africa/Dakar')::date >= make_date(p_annee, 1, 1)
     and (p.date_paiement at time zone 'Africa/Dakar')::date < make_date(p_annee + 1, 1, 1)
  union all
  select 2, 'marches', m.id::text, coalesce(m.reference, m.numero, ''),
         coalesce(m.date_attribution, m.date_lancement, (m.created_at at time zone 'Africa/Dakar')::date),
         'marche:' || coalesce(m.type_marche, 'non_classe'),
         m.objet, m.statut, round(m.montant + coalesce(av.total, 0), 2),
         jsonb_build_object('mode', m.mode, 'type_marche', m.type_marche, 'attributaire', m.attributaire,
                            'montant_initial', round(m.montant, 2), 'montant_avenants', round(coalesce(av.total, 0), 2))
    from public.marches m
    left join lateral (select sum(a.montant_supplementaire) as total from public.marches_avenants a where a.marche_id = m.id and a.commune_id = m.commune_id) av on true
   where m.commune_id = p_cid and m.statut in ('attribue', 'approuve', 'en_cours', 'receptionne')
     and coalesce(m.date_attribution, m.date_lancement, (m.created_at at time zone 'Africa/Dakar')::date) >= make_date(p_annee, 1, 1)
     and coalesce(m.date_attribution, m.date_lancement, (m.created_at at time zone 'Africa/Dakar')::date) < make_date(p_annee + 1, 1, 1)
  union all
  select 3, 'engagements', e.id::text, coalesce(mk.reference, mk.numero, ''), e.date_engagement,
         'engagement:marche', mk.objet, e.statut, round(e.montant, 2),
         jsonb_build_object('marche_reference', coalesce(mk.reference, mk.numero))
    from public.marches_engagements l
    join public.engagements e on e.id = l.engagement_id and e.commune_id = l.commune_id
    join public.marches mk on mk.id = l.marche_id and mk.commune_id = l.commune_id
   where p_eng and l.commune_id = p_cid and e.statut <> 'annule'
     and e.date_engagement >= make_date(p_annee, 1, 1) and e.date_engagement < make_date(p_annee + 1, 1, 1)
$$;
revoke all on function private.finances_locales_lignes(uuid, integer, boolean) from public, anon, authenticated;

-- 5. RPC d'export : maire ou finances de la commune uniquement
create or replace function public.export_finances_locales(p_annee integer) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  v_role text;
  v_cid uuid;
  v_com text;
  v_eng_on boolean;
  v_rec jsonb; v_mar jsonb; v_eng jsonb;
  v_nr integer; v_nm integer; v_ne integer; v_nonmap integer;
  v_tr numeric; v_tm numeric; v_te numeric;
  v_csv text; v_donnees jsonb;
begin
  if v_uid is null then raise exception 'Authentification requise.' using errcode = '28000'; end if;
  if coalesce(((select auth.jwt()) ->> 'is_anonymous')::boolean, false) then raise exception 'Accès refusé.' using errcode = '42501'; end if;
  if not (select private.hors_maintenance()) then raise exception 'Plateforme en maintenance.' using errcode = '55000'; end if;
  v_role := (select private.my_role());
  v_cid := (select private.my_commune());
  if v_cid is null or v_role is null or not (v_role in ('finances', 'maire')) then
    raise exception 'Accès refusé : export réservé aux finances et au maire.' using errcode = '42501';
  end if;
  if p_annee is null or p_annee not between 2000 and 2100 then raise exception 'Année invalide.' using errcode = '22023'; end if;

  select c.nom into v_com from public.communes c where c.id = v_cid;
  v_eng_on := public.fonctionnalite_active('budget_local');

  with l as (
    select f.*, m.compte
      from private.finances_locales_lignes(v_cid, p_annee, v_eng_on) f
      left join public.mapping_comptable m on m.commune_id = v_cid and m.code_nature = f.code_nature
  )
  select
    coalesce(jsonb_agg(jsonb_build_object('reference', reference, 'date', date_ligne, 'code_nature', code_nature, 'compte', compte, 'libelle', libelle, 'statut', statut, 'montant', montant) || complement
                       order by date_ligne, reference, cle) filter (where section = 'recettes'), '[]'::jsonb),
    coalesce(jsonb_agg(jsonb_build_object('reference', reference, 'date', date_ligne, 'code_nature', code_nature, 'compte', compte, 'libelle', libelle, 'statut', statut, 'montant', montant) || complement
                       order by date_ligne, reference, cle) filter (where section = 'marches'), '[]'::jsonb),
    coalesce(jsonb_agg(jsonb_build_object('reference', reference, 'date', date_ligne, 'code_nature', code_nature, 'compte', compte, 'libelle', libelle, 'statut', statut, 'montant', montant) || complement
                       order by date_ligne, reference, cle) filter (where section = 'engagements'), '[]'::jsonb),
    count(*) filter (where section = 'recettes'), count(*) filter (where section = 'marches'), count(*) filter (where section = 'engagements'),
    count(*) filter (where compte is null),
    coalesce(sum(montant) filter (where section = 'recettes'), 0), coalesce(sum(montant) filter (where section = 'marches'), 0), coalesce(sum(montant) filter (where section = 'engagements'), 0),
    'section;reference;date;code_nature;compte;libelle;statut;montant' || coalesce(chr(13) || chr(10) || string_agg(
      concat_ws(';', private.csv_champ(section), private.csv_champ(reference), to_char(date_ligne, 'YYYY-MM-DD'), private.csv_champ(code_nature),
                private.csv_champ(compte), private.csv_champ(libelle), private.csv_champ(statut), to_char(montant, 'FM9999999999999990.00')),
      chr(13) || chr(10) order by ord, date_ligne, reference, cle), '')
    into v_rec, v_mar, v_eng, v_nr, v_nm, v_ne, v_nonmap, v_tr, v_tm, v_te, v_csv
    from l;

  v_donnees := jsonb_build_object('recettes', v_rec, 'marches', v_mar, 'engagements', v_eng,
    'totaux', jsonb_build_object('recettes', v_tr, 'marches', v_tm, 'engagements', v_te),
    'nb', jsonb_build_object('recettes', v_nr, 'marches', v_nm, 'engagements', v_ne));

  insert into public.audit_log(commune_id, user_id, action, table_name)
  values (v_cid, v_uid, 'export_finances_locales:' || p_annee || ':' || (v_nr + v_nm + v_ne), 'paiements_taxes');

  return jsonb_build_object('format', 'finances-locales-export', 'version', '1', 'commune', v_com, 'annee', p_annee, 'fuseau', 'Africa/Dakar',
    'genere_le', now(), 'engagements_suspendus', not v_eng_on, 'nb_lignes_sans_compte', v_nonmap,
    'donnees', v_donnees, 'csv', v_csv,
    'empreinte', encode(sha256(convert_to(v_donnees::text || chr(10) || v_csv, 'UTF8')), 'hex'));
end $$;
revoke all on function public.export_finances_locales(integer) from public, anon;
grant execute on function public.export_finances_locales(integer) to authenticated;


-- ===== 20261215000100_marches_droits_de_place =====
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

rollback;
select 'Essai terminé sans erreur, rien enregistré' as resultat;
