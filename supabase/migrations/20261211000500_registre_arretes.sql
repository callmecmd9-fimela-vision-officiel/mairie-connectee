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
