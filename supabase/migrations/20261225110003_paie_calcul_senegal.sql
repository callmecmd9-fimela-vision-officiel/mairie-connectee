-- Appliquée en production le 2026-12-25 (version 20261225110003 du journal Supabase) ; source : supabase/proposed/20261229_paie_calcul_senegal.sql.
-- Paie municipale Sénégal : profil de rémunération, paramètres datés, détail des lignes, application groupée du calcul.
-- Additif et idempotent : aucune colonne ni fonction existante n'est modifiée ; le circuit brouillon > validée > ordonnancée > payée,
-- la séparation des tâches (lot G2) et les RPC paie_generer / paie_maj_ligne / paie_valider restent inchangés.
-- Le front (js/paie-calc.js, js/paie-ui.js) fonctionne avec les barèmes par défaut même sans paie_parametres.
-- À appliquer comme les autres fichiers de supabase/proposed/ (puis copier dans supabase/migrations/ avec l'horodatage de passage).

-- 1) Profil de rémunération de l'agent (utilisé par le calcul automatique)
alter table public.remunerations
  add column if not exists statut_agent text not null default 'non_fonctionnaire' check (statut_agent in ('fonctionnaire','non_fonctionnaire')),
  add column if not exists cadre boolean not null default false,
  add column if not exists indice numeric check (indice is null or indice >= 0),
  add column if not exists indemnite_exoneree numeric check (indemnite_exoneree is null or indemnite_exoneree >= 0), -- null = indemnité nationale du barème (non-fonctionnaires)
  add column if not exists parts_fiscales numeric not null default 1 check (parts_fiscales between 1 and 5),
  add column if not exists parts_trimf numeric not null default 1 check (parts_trimf between 1 and 5),
  add column if not exists autres_retenues numeric not null default 0 check (autres_retenues >= 0);

-- 2) Détail du calcul conservé sur chaque ligne de paie (écriture uniquement par RPC)
alter table public.paie_lignes
  add column if not exists mode_calcul text not null default 'manuel' check (mode_calcul in ('auto','manuel','excel')),
  add column if not exists detail jsonb check (detail is null or jsonb_typeof(detail) = 'object'),
  add column if not exists charges_employeur numeric not null default 0 check (charges_employeur >= 0);
alter table public.paies add column if not exists total_charges_employeur numeric not null default 0;

-- 3) Paramètres datés par commune (taux, plafonds, barème, valeur du point) : surcharge des valeurs par défaut du front
create table if not exists public.paie_parametres(
  id uuid primary key default gen_random_uuid(),
  commune_id uuid not null default private.my_commune() references public.communes(id),
  date_effet date not null,
  valeurs jsonb not null default '{}'::jsonb check (jsonb_typeof(valeurs) = 'object' and length(valeurs::text) <= 20000),
  observations text check (char_length(observations) <= 1000),
  created_by uuid default auth.uid(), created_at timestamptz not null default now(),
  unique (commune_id, date_effet));
create index if not exists paie_parametres_commune_idx on public.paie_parametres(commune_id);
alter table public.paie_parametres enable row level security;
revoke all on public.paie_parametres from anon;
revoke insert, update, delete on public.paie_parametres from authenticated;
drop policy if exists paie_param_lecture on public.paie_parametres;
create policy paie_param_lecture on public.paie_parametres for select to authenticated
  using ((select private.my_role()) in ('maire','rh','finances') and commune_id = (select private.my_commune()));
drop policy if exists bloque_anonymes_paie_parametres on public.paie_parametres;
create policy bloque_anonymes_paie_parametres on public.paie_parametres as restrictive for all to authenticated
  using (coalesce(((select auth.jwt()) ->> 'is_anonymous')::boolean, false) = false)
  with check (coalesce(((select auth.jwt()) ->> 'is_anonymous')::boolean, false) = false);
drop policy if exists maintenance_serveur on public.paie_parametres;
create policy maintenance_serveur on public.paie_parametres as restrictive for all to authenticated
  using ((select private.hors_maintenance())) with check ((select private.hors_maintenance()));
drop trigger if exists audit_paie_parametres on public.paie_parametres;
create trigger audit_paie_parametres after insert or update or delete on public.paie_parametres for each row execute function private.audit();

create or replace function public.paie_parametres_enregistrer(p_date date, p_valeurs jsonb, p_observations text default null)
returns uuid language plpgsql security definer set search_path to '' as $f$
declare c uuid := private.paie_garde(array['maire','rh'],'modifier'); pid uuid;
begin
  if p_date is null or p_valeurs is null or jsonb_typeof(p_valeurs) <> 'object' then raise exception 'Paramètres invalides'; end if;
  insert into public.paie_parametres(commune_id, date_effet, valeurs, observations) values (c, p_date, p_valeurs, nullif(btrim(p_observations),''))
  on conflict (commune_id, date_effet) do update set valeurs = excluded.valeurs, observations = excluded.observations
  returning id into pid;
  return pid;
end $f$;

-- 4) Application groupée d'un calcul (automatique ou import Excel) sur les lignes d'une paie en brouillon, en une transaction
--    p_lignes : [{ "id": uuid, "brut": n, "retenues": n, "charges": n, "detail": {...} }, ...]
create or replace function public.paie_appliquer_calcul(p_paie uuid, p_lignes jsonb, p_mode text)
returns integer language plpgsql security definer set search_path to '' as $f$
declare c uuid := private.paie_garde(array['maire','rh'],'modifier'); x jsonb; n int := 0; b numeric; r numeric; ch numeric;
begin
  if p_mode not in ('auto','manuel','excel') then raise exception 'Mode de calcul invalide'; end if;
  if p_lignes is null or jsonb_typeof(p_lignes) <> 'array' or jsonb_array_length(p_lignes) > 2000 then raise exception 'Lignes invalides'; end if;
  perform 1 from public.paies where id = p_paie and commune_id = c and statut = 'brouillon';
  if not found then raise exception 'Paie introuvable ou non modifiable'; end if;
  for x in select * from jsonb_array_elements(p_lignes) loop
    b := (x->>'brut')::numeric; r := (x->>'retenues')::numeric; ch := coalesce((x->>'charges')::numeric, 0);
    if b is null or r is null or b < 0 or r < 0 or r > b or ch < 0 then raise exception 'Montants invalides'; end if;
    update public.paie_lignes set brut = b, retenues = r, charges_employeur = ch, mode_calcul = p_mode,
      detail = case when jsonb_typeof(x->'detail') = 'object' then x->'detail' else null end
      where id = (x->>'id')::uuid and paie_id = p_paie and commune_id = c;
    if not found then raise exception 'Ligne introuvable dans cette paie'; end if;
    n := n + 1;
  end loop;
  perform private.paie_totaux(p_paie);
  update public.paies set total_charges_employeur = coalesce((select sum(charges_employeur) from public.paie_lignes where paie_id = p_paie), 0) where id = p_paie;
  return n;
end $f$;

revoke all on function public.paie_parametres_enregistrer(date, jsonb, text), public.paie_appliquer_calcul(uuid, jsonb, text) from public, anon;
grant execute on function public.paie_parametres_enregistrer(date, jsonb, text), public.paie_appliquer_calcul(uuid, jsonb, text) to authenticated;

-- ROLLBACK (à exécuter seul ; les montants déjà validés restent dans paie_lignes.brut/retenues) :
--   drop function if exists public.paie_appliquer_calcul(uuid, jsonb, text);
--   drop function if exists public.paie_parametres_enregistrer(date, jsonb, text);
--   drop table if exists public.paie_parametres;
--   alter table public.paies drop column if exists total_charges_employeur;
--   alter table public.paie_lignes drop column if exists mode_calcul, drop column if exists detail, drop column if exists charges_employeur;
--   alter table public.remunerations drop column if exists statut_agent, drop column if exists cadre, drop column if exists indice,
--     drop column if exists indemnite_exoneree, drop column if exists parts_fiscales, drop column if exists parts_trimf, drop column if exists autres_retenues;
