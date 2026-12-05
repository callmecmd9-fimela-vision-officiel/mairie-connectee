-- Assistant virtuel : empreinte (contact_hash) versionnée, pour pouvoir changer la clé ASSISTANT_HASH_KEY sans perdre les consentements.
-- Rejouable. Ajoutive : aucune donnée existante modifiée (toutes les lignes actuelles sont en version 1).
--
-- 1) colonne hash_version sur les deux tables qui conservent une identité dans la durée (contacts, demandes d'agent)
-- 2) opt_in / handoff_open enregistrent la version de la clé utilisée (paramètre par défaut = 1)
-- 3) assistant_rekey_contact : migre, de façon atomique, les lignes d'un citoyen de l'ancienne empreinte vers la nouvelle
--    (le numéro est rechiffré avec la nouvelle empreinte comme contexte AES-GCM : le chiffré est lié à son empreinte)
-- 4) assistant_hash_versions : combien de lignes restent sous chaque version (savoir quand une ancienne clé peut être retirée)
-- 5) assistant_hash_retirer : supprime les lignes restées sous une ancienne version (citoyens inactifs : ils devront reconsentir)

-- 1
alter table public.assistant_contacts add column if not exists hash_version smallint not null default 1;
alter table public.assistant_handoffs add column if not exists hash_version smallint not null default 1;

do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'assistant_contacts_hash_version_check') then
    alter table public.assistant_contacts add constraint assistant_contacts_hash_version_check check (hash_version between 1 and 9);
  end if;
  if not exists (select 1 from pg_constraint where conname = 'assistant_handoffs_hash_version_check') then
    alter table public.assistant_handoffs add constraint assistant_handoffs_hash_version_check check (hash_version between 1 and 9);
  end if;
end $$;

-- 2 (la signature change : on supprime l'ancienne pour ne pas laisser deux versions ambiguës)
drop function if exists public.assistant_opt_in(uuid, text, text);
create or replace function public.assistant_opt_in(p_commune uuid, p_contact_hash text, p_msisdn_chiffre text, p_hash_version smallint default 1)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_id uuid;
begin
  if p_msisdn_chiffre is null or p_msisdn_chiffre = '' then raise exception 'msisdn_chiffre requis'; end if;
  insert into public.assistant_contacts (commune_id, contact_hash, hash_version, consentement, consenti_le, retire_le, msisdn_chiffre)
  values (p_commune, p_contact_hash, p_hash_version, 'accepte', now(), null, p_msisdn_chiffre)
  on conflict (commune_id, contact_hash) do update
    set consenti_le = case when public.assistant_contacts.consentement = 'accepte'
                           then coalesce(public.assistant_contacts.consenti_le, now())
                           else now() end,
        consentement = 'accepte', retire_le = null,
        msisdn_chiffre = excluded.msisdn_chiffre,
        hash_version = excluded.hash_version,
        updated_at = now()
  returning id into v_id;
  return v_id;
end $$;

drop function if exists public.assistant_handoff_open(uuid, text, text);
create or replace function public.assistant_handoff_open(p_commune uuid, p_contact_hash text, p_msisdn_chiffre text, p_hash_version smallint default 1)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_id uuid;
begin
  if p_msisdn_chiffre is null or p_msisdn_chiffre = '' then
    raise exception 'msisdn_chiffre requis';
  end if;
  insert into public.assistant_handoffs (commune_id, contact_hash, hash_version, msisdn_chiffre)
  values (p_commune, p_contact_hash, p_hash_version, p_msisdn_chiffre)
  on conflict (commune_id, contact_hash) where statut <> 'clos'
  do update set derniere_entree = now(), msisdn_chiffre = excluded.msisdn_chiffre, hash_version = excluded.hash_version
  returning id into v_id;
  return v_id;
end $$;

-- 3
create or replace function public.assistant_rekey_contact(
  p_commune uuid, p_old_hash text, p_new_hash text, p_new_version smallint, p_msisdn_chiffre text
) returns text language plpgsql security definer set search_path = '' as $$
declare
  v_c public.assistant_contacts%rowtype;
  v_h record;
  v_n int := 0;
begin
  if p_old_hash !~ '^[0-9a-f]{64}$' or p_new_hash !~ '^[0-9a-f]{64}$' then raise exception 'empreinte invalide'; end if;
  if p_new_version is null or p_new_version not between 1 and 9 then raise exception 'version invalide'; end if;
  if p_old_hash = p_new_hash then return 'aucun'; end if;

  -- un seul traitement à la fois par citoyen : deux messages simultanés ne se marchent pas dessus
  perform pg_advisory_xact_lock(hashtextextended('assistant_rekey:' || p_commune::text || ':' || p_new_hash, 0));

  -- contact (consentement) : la date du consentement est conservée telle quelle
  select * into v_c from public.assistant_contacts where commune_id = p_commune and contact_hash = p_old_hash for update;
  if found then
    if exists (select 1 from public.assistant_contacts where commune_id = p_commune and contact_hash = p_new_hash) then
      -- ne devrait pas arriver (verrou ci-dessus) : par prudence on garde la ligne déjà à la nouvelle empreinte
      delete from public.assistant_contacts where id = v_c.id;
    else
      if v_c.consentement = 'accepte' and coalesce(p_msisdn_chiffre, '') = '' then raise exception 'msisdn_chiffre requis'; end if;
      update public.assistant_contacts
         set contact_hash = p_new_hash, hash_version = p_new_version,
             msisdn_chiffre = case when consentement = 'accepte' then p_msisdn_chiffre else null end,
             updated_at = now()
       where id = v_c.id;
    end if;
    v_n := v_n + 1;
  end if;

  -- demandes d'agent (ouvertes : numéro rechiffré ; closes : seule l'empreinte change)
  for v_h in
    select id, statut from public.assistant_handoffs where commune_id = p_commune and contact_hash = p_old_hash for update
  loop
    if v_h.statut <> 'clos' and exists (
      select 1 from public.assistant_handoffs where commune_id = p_commune and contact_hash = p_new_hash and statut <> 'clos'
    ) then
      delete from public.assistant_handoffs where id = v_h.id;
    elsif v_h.statut = 'clos' then
      update public.assistant_handoffs set contact_hash = p_new_hash, hash_version = p_new_version where id = v_h.id;
    else
      if coalesce(p_msisdn_chiffre, '') = '' then raise exception 'msisdn_chiffre requis'; end if;
      update public.assistant_handoffs
         set contact_hash = p_new_hash, hash_version = p_new_version, msisdn_chiffre = p_msisdn_chiffre
       where id = v_h.id;
    end if;
    v_n := v_n + 1;
  end loop;

  -- conversation en cours (état du menu) : conservée pour que le citoyen ne revienne pas au début
  if exists (select 1 from public.assistant_conversations where commune_id = p_commune and contact_hash = p_old_hash) then
    if exists (select 1 from public.assistant_conversations where commune_id = p_commune and contact_hash = p_new_hash) then
      delete from public.assistant_conversations where commune_id = p_commune and contact_hash = p_old_hash;
    else
      update public.assistant_conversations set contact_hash = p_new_hash where commune_id = p_commune and contact_hash = p_old_hash;
    end if;
    v_n := v_n + 1;
  end if;

  return case when v_n > 0 then 'migre' else 'aucun' end;
end $$;

-- 4
create or replace function public.assistant_hash_versions()
returns table (version smallint, contacts bigint, demandes_agent bigint)
language sql stable security definer set search_path = '' as $$
  select v.hv,
         (select count(*) from public.assistant_contacts c where c.hash_version = v.hv),
         (select count(*) from public.assistant_handoffs h where h.hash_version = v.hv)
    from (select hash_version as hv from public.assistant_contacts
          union
          select hash_version from public.assistant_handoffs) v
   order by 1
$$;

-- 5
create or replace function public.assistant_hash_retirer(p_version smallint, p_version_courante smallint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_c int; v_h int;
begin
  if p_version is null or p_version_courante is null or p_version >= p_version_courante then
    raise exception 'seule une version plus ancienne que la version courante peut être retirée';
  end if;
  delete from public.assistant_contacts where hash_version = p_version;
  get diagnostics v_c = row_count;
  delete from public.assistant_handoffs where hash_version = p_version;
  get diagnostics v_h = row_count;
  return jsonb_build_object('contacts_supprimes', v_c, 'demandes_agent_supprimees', v_h);
end $$;

-- Droits : serveur uniquement
revoke all on function public.assistant_opt_in(uuid, text, text, smallint) from public, anon, authenticated;
revoke all on function public.assistant_handoff_open(uuid, text, text, smallint) from public, anon, authenticated;
revoke all on function public.assistant_rekey_contact(uuid, text, text, smallint, text) from public, anon, authenticated;
revoke all on function public.assistant_hash_versions() from public, anon, authenticated;
revoke all on function public.assistant_hash_retirer(smallint, smallint) from public, anon, authenticated;
grant execute on function public.assistant_opt_in(uuid, text, text, smallint) to service_role;
grant execute on function public.assistant_handoff_open(uuid, text, text, smallint) to service_role;
grant execute on function public.assistant_rekey_contact(uuid, text, text, smallint, text) to service_role;
grant execute on function public.assistant_hash_versions() to service_role;
grant execute on function public.assistant_hash_retirer(smallint, smallint) to service_role;
