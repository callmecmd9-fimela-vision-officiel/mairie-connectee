-- Séparation ordonnateur / comptable : rôle « comptable » + rapprochement de caisse (PROPOSÉE, non appliquée).
-- Périmètre : rôle profiles, lecture des encaissements, table rapprochements_caisse et ses gardes. Hors périmètre : budget, paie.
-- Principes :
--   * le comptable LIT les encaissements (paiements_taxes, quittances, rôles d'imposition) et SAISIT / VALIDE le rapprochement ;
--   * il ne peut écrire ni dans les demandes ni dans les taxes (politiques RESTRICTIVES, additives : aucun autre rôle n'est touché) ;
--   * le maire (ordonnateur) et les finances LISENT le rapprochement mais ne peuvent ni le saisir ni le valider ;
--   * total_attendu et ecart sont calculés par le serveur (jamais saisis) ; un rapprochement validé est immuable.
-- Dépend de : 20261202001800 (quittances, encaisser_demande), 20261203000200 (roles_imposition…). Idempotente.

-- 1) Rôle « comptable » dans profiles ------------------------------------------------------------------------------
alter table public.profiles drop constraint if exists profiles_role_check;
alter table public.profiles add constraint profiles_role_check check (
  role = any (array[
    'super_admin','maire','adjoint','cabinet','secretariat','finances',
    'rh','etat_civil','technique','agent','citoyen','admin_mairie','conseiller','comptable'
  ]::text[])
);

-- 2) Table rapprochements_caisse -----------------------------------------------------------------------------------
create table if not exists public.rapprochements_caisse(
  id uuid primary key default gen_random_uuid(),
  commune_id uuid not null default private.my_commune() references public.communes(id) on delete cascade,
  date date not null,
  total_attendu numeric(15,2) not null default 0 check (total_attendu >= 0),
  total_verse numeric(15,2) not null check (total_verse >= 0 and total_verse < 1e13),
  ecart numeric(15,2) generated always as (total_verse - total_attendu) stored,
  justificatif text check (justificatif is null or char_length(btrim(justificatif)) between 1 and 500),
  saisi_par uuid,
  valide_par uuid,
  valide_le timestamptz,
  created_at timestamptz not null default now(),
  unique (commune_id, date),
  check ((valide_par is null) = (valide_le is null)),
  -- un écart non nul ne se valide qu'avec un justificatif
  check (valide_par is null or ecart = 0 or nullif(btrim(justificatif), '') is not null)
);
comment on table public.rapprochements_caisse is
  'Rapprochement de caisse (comptable). total_attendu = somme des paiements « paye » du jour, calculée par trigger ; ecart = total_verse - total_attendu (colonne générée). saisi_par / valide_par sans clé étrangère : un rapprochement validé ne doit jamais être modifié par une cascade.';
create index if not exists rapprochements_caisse_commune_date_idx on public.rapprochements_caisse(commune_id, date desc);

-- 3) Gardes (trigger) : total attendu calculé par le serveur, validation réservée au comptable, immuabilité ----------
create or replace function public.rapprochements_caisse_garde() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_role text := (select private.my_role());
  v_uid uuid := (select auth.uid());
begin
  if tg_op = 'DELETE' then
    if old.valide_par is not null then
      raise exception 'Rapprochement validé : suppression interdite.' using errcode = '55000';
    end if;
    return old;
  end if;

  if tg_op = 'UPDATE' then
    if old.valide_par is not null then
      raise exception 'Rapprochement validé : il est immuable.' using errcode = '55000';
    end if;
    if (new.id, new.commune_id, new.date, new.saisi_par, new.created_at)
       is distinct from (old.id, old.commune_id, old.date, old.saisi_par, old.created_at) then
      raise exception 'Commune, date et auteur d''un rapprochement ne se modifient pas.' using errcode = '42501';
    end if;
  else
    new.saisi_par := v_uid;
    if new.valide_par is not null or new.valide_le is not null then
      raise exception 'Un rapprochement ne peut pas être créé déjà validé.' using errcode = '42501';
    end if;
  end if;

  if new.date > current_date then
    raise exception 'La date du rapprochement ne peut pas être dans le futur.' using errcode = '22023';
  end if;

  if new.valide_par is not null then
    -- validation : comptable uniquement (le maire, ordonnateur, est refusé ici même si la RPC était contournée)
    if v_role is distinct from 'comptable' then
      raise exception 'Accès refusé : seul le comptable valide un rapprochement de caisse (ni le maire ni les finances).' using errcode = '42501';
    end if;
    if coalesce(current_setting('app.rapprochement_rpc', true), '') <> '1' then
      raise exception 'Validation refusée hors de la RPC valider_rapprochement_caisse.' using errcode = '42501';
    end if;
    if new.valide_par is distinct from v_uid then
      raise exception 'Le validateur doit être l''utilisateur connecté.' using errcode = '42501';
    end if;
    new.valide_le := now();
  end if;

  -- total attendu : toujours recalculé côté serveur (paiements « paye » de la commune pour ce jour, fuseau UTC = Dakar)
  new.total_attendu := coalesce((
    select sum(p.montant) from public.paiements_taxes p
     where p.commune_id = new.commune_id and p.statut = 'paye'
       and ((coalesce(p.date_paiement, p.created_at)) at time zone 'UTC')::date = new.date
  ), 0);
  return new;
end $$;
revoke all on function public.rapprochements_caisse_garde() from public, anon, authenticated;

drop trigger if exists trg_rapprochements_caisse_garde on public.rapprochements_caisse;
create trigger trg_rapprochements_caisse_garde before insert or update or delete on public.rapprochements_caisse
  for each row execute function public.rapprochements_caisse_garde();

create or replace function public.rapprochements_caisse_no_truncate() returns trigger
language plpgsql set search_path = '' as $$
begin
  raise exception 'TRUNCATE interdit sur rapprochements_caisse.' using errcode = '55000';
end $$;
revoke all on function public.rapprochements_caisse_no_truncate() from public, anon, authenticated;
drop trigger if exists trg_rapprochements_caisse_no_truncate on public.rapprochements_caisse;
create trigger trg_rapprochements_caisse_no_truncate before truncate on public.rapprochements_caisse
  for each statement execute function public.rapprochements_caisse_no_truncate();

drop trigger if exists audit_rapprochements_caisse on public.rapprochements_caisse;
create trigger audit_rapprochements_caisse after insert or update or delete on public.rapprochements_caisse
  for each row execute function private.audit();

-- 4) RLS et droits --------------------------------------------------------------------------------------------------
alter table public.rapprochements_caisse enable row level security;
revoke all on public.rapprochements_caisse from public, anon, authenticated;
grant select on public.rapprochements_caisse to authenticated;
grant insert (date, total_verse, justificatif) on public.rapprochements_caisse to authenticated;
grant update (total_verse, justificatif) on public.rapprochements_caisse to authenticated;
grant delete on public.rapprochements_caisse to authenticated;

drop policy if exists rapprochements_lecture on public.rapprochements_caisse;
create policy rapprochements_lecture on public.rapprochements_caisse for select to authenticated
  using ((select private.my_role()) in ('comptable', 'maire', 'finances') and commune_id = (select private.my_commune()));
drop policy if exists rapprochements_saisie on public.rapprochements_caisse;
create policy rapprochements_saisie on public.rapprochements_caisse for insert to authenticated
  with check ((select private.my_role()) = 'comptable' and commune_id = (select private.my_commune()) and valide_par is null);
drop policy if exists rapprochements_modification on public.rapprochements_caisse;
create policy rapprochements_modification on public.rapprochements_caisse for update to authenticated
  using ((select private.my_role()) = 'comptable' and commune_id = (select private.my_commune()) and valide_par is null)
  with check ((select private.my_role()) = 'comptable' and commune_id = (select private.my_commune()) and valide_par is null);
drop policy if exists rapprochements_suppression on public.rapprochements_caisse;
create policy rapprochements_suppression on public.rapprochements_caisse for delete to authenticated
  using ((select private.my_role()) = 'comptable' and commune_id = (select private.my_commune()) and valide_par is null);
drop policy if exists isolation_commune on public.rapprochements_caisse;
create policy isolation_commune on public.rapprochements_caisse as restrictive for all to authenticated
  using (commune_id = (select private.my_commune())) with check (commune_id = (select private.my_commune()));
drop policy if exists bloque_anonymes_rapprochements on public.rapprochements_caisse;
create policy bloque_anonymes_rapprochements on public.rapprochements_caisse as restrictive for all to authenticated
  using (coalesce(((select auth.jwt()) ->> 'is_anonymous')::boolean, false) = false)
  with check (coalesce(((select auth.jwt()) ->> 'is_anonymous')::boolean, false) = false);

-- 5) RPC de validation (comptable uniquement) -----------------------------------------------------------------------
create or replace function public.valider_rapprochement_caisse(p_id uuid)
returns public.rapprochements_caisse
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  v_role text := (select private.my_role());
  v_commune uuid := (select private.my_commune());
  v_r public.rapprochements_caisse;
begin
  if v_uid is null then
    raise exception 'Authentification requise.' using errcode = '28000';
  end if;
  if coalesce(((select auth.jwt()) ->> 'is_anonymous')::boolean, false) then
    raise exception 'Les comptes anonymes ne peuvent pas valider.' using errcode = '42501';
  end if;
  if not (select private.hors_maintenance()) then
    raise exception 'Plateforme en maintenance : validation impossible pour le moment.' using errcode = '55000';
  end if;
  if v_commune is null or v_role is distinct from 'comptable' then
    raise exception 'Accès refusé : seul le comptable valide un rapprochement de caisse (ni le maire ni les finances).' using errcode = '42501';
  end if;
  if p_id is null then
    raise exception 'Identifiant de rapprochement obligatoire.' using errcode = '22023';
  end if;
  select * into v_r from public.rapprochements_caisse where id = p_id and commune_id = v_commune for update;
  if not found then
    raise exception 'Rapprochement introuvable.' using errcode = 'P0002';
  end if;
  if v_r.valide_par is not null then
    raise exception 'Rapprochement déjà validé.' using errcode = '55000';
  end if;
  perform set_config('app.rapprochement_rpc', '1', true);
  update public.rapprochements_caisse set valide_par = v_uid where id = p_id returning * into v_r;
  perform set_config('app.rapprochement_rpc', '', true);
  return v_r;
end $$;
revoke all on function public.valider_rapprochement_caisse(uuid) from public, anon;
grant execute on function public.valider_rapprochement_caisse(uuid) to authenticated;

-- 6) Lecture des encaissements par le comptable (additif) et écriture interdite sur demandes / taxes ----------------
do $$
declare
  t text;
  c text;
begin
  foreach t in array array['paiements_taxes', 'quittances', 'roles_imposition'] loop
    if to_regclass('public.' || t) is not null then
      execute format('drop policy if exists %I on public.%I', t || '_lecture_comptable', t);
      execute format(
        'create policy %I on public.%I for select to authenticated using ((select private.my_role()) = ''comptable'' and commune_id = (select private.my_commune()))',
        t || '_lecture_comptable', t);
      execute format('grant select on public.%I to authenticated', t);
    end if;
  end loop;

  -- Politiques RESTRICTIVES : même si une politique permissive d'écriture était ajoutée plus tard, le comptable n'écrit pas.
  foreach t in array array['demandes', 'paiements_taxes', 'quittances', 'roles_imposition', 'taxes_locales', 'contribuables', 'tarifs_demarches', 'occupations_domaine_public'] loop
    if to_regclass('public.' || t) is not null then
      execute format('drop policy if exists %I on public.%I', 'comptable_sans_insert_' || t, t);
      execute format('create policy %I on public.%I as restrictive for insert to authenticated with check ((select private.my_role()) is distinct from ''comptable'')', 'comptable_sans_insert_' || t, t);
      execute format('drop policy if exists %I on public.%I', 'comptable_sans_update_' || t, t);
      execute format('create policy %I on public.%I as restrictive for update to authenticated using ((select private.my_role()) is distinct from ''comptable'') with check ((select private.my_role()) is distinct from ''comptable'')', 'comptable_sans_update_' || t, t);
      execute format('drop policy if exists %I on public.%I', 'comptable_sans_delete_' || t, t);
      execute format('create policy %I on public.%I as restrictive for delete to authenticated using ((select private.my_role()) is distinct from ''comptable'')', 'comptable_sans_delete_' || t, t);
    end if;
  end loop;
end $$;

-- 7) encaisser_demande acceptait déjà « comptable » « pour le jour où il serait créé » : ce jour est venu, et l'encaissement
--    écrit dans demandes / paiements_taxes. On retire cette branche (sans réécrire le corps : remplacement ciblé, vérifié).
do $$
declare
  v_oid oid;
  v_def text;
begin
  select p.oid into v_oid from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'encaisser_demande'
     and pg_get_function_identity_arguments(p.oid) = 'p_id uuid, p_montant numeric, p_source text, p_ref_recu text';
  if v_oid is null then
    return;
  end if;
  v_def := pg_get_functiondef(v_oid);
  if v_def ~ '''comptable''' then
    execute regexp_replace(v_def, '\s*,\s*''comptable''', '', 'g');
    if pg_get_functiondef(v_oid) ~ '''comptable''' then
      raise exception 'encaisser_demande : la branche « comptable » subsiste, corriger à la main.';
    end if;
  end if;
end $$;
