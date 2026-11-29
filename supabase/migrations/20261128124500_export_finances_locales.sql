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
