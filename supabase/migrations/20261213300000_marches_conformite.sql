-- Contrôle de conformité des marchés des communes (arrêté n° 7119 du 23 mars 2023 pris en application de l'article 80 du décret 2022-2295). ADDITIF, lecture seule sur marches/plan_passation.
-- Seules écritures : table de suivi de la transmission du plan et de l'avis général (marches_plan_publication). Aucun marché n'est modifié.
-- Hypothèses à confirmer par la commune : budget initial < 300 M FCFA (champ d'application de l'arrêté) ; montants saisis TTC.

create table if not exists public.marches_plan_publication (
  id uuid primary key default gen_random_uuid(),
  commune_id uuid not null references public.communes(id) on delete cascade,
  annee integer not null check (annee between 2000 and 2100),
  date_transmission date,
  date_avis_general date,
  ref_avis_general text check (ref_avis_general is null or char_length(ref_avis_general) <= 120),
  maj_par uuid,
  maj_le timestamptz not null default now(),
  unique (commune_id, annee)
);
alter table public.marches_plan_publication enable row level security;
revoke all on public.marches_plan_publication from public, anon, authenticated;
grant select on public.marches_plan_publication to authenticated;
drop policy if exists marches_plan_publication_lecture on public.marches_plan_publication;
create policy marches_plan_publication_lecture on public.marches_plan_publication for select to authenticated
  using ((select private.my_role()) in ('maire','finances','secretariat') and commune_id = (select private.my_commune()));
drop trigger if exists audit_marches_plan_publication on public.marches_plan_publication;
create trigger audit_marches_plan_publication after insert or update or delete on public.marches_plan_publication for each row execute function private.audit();

create or replace function public.marches_plan_publication_set(p_annee integer, p_date_transmission date, p_date_avis date, p_ref text) returns void
language plpgsql security definer set search_path = '' as $$
declare v_c uuid := (select private.my_commune());
begin
  if (select auth.uid()) is null or coalesce(((select auth.jwt()) ->> 'is_anonymous')::boolean, false) then raise exception 'Accès refusé.' using errcode = '42501'; end if;
  if (select private.my_role()) not in ('maire','finances') or v_c is null then raise exception 'Accès refusé : réservé au maire et aux finances.' using errcode = '42501'; end if;
  if p_annee is null or p_annee not between 2000 and 2100 then raise exception 'Année invalide.'; end if;
  if p_date_transmission is not null and p_date_transmission > (now() at time zone 'Africa/Dakar')::date then raise exception 'La date de transmission ne peut pas être dans le futur.'; end if;
  if p_date_avis is not null and p_date_avis > (now() at time zone 'Africa/Dakar')::date then raise exception 'La date de l''avis général ne peut pas être dans le futur.'; end if;
  perform private.limiter('marches_pp:' || (select auth.uid())::text, 60, interval '1 hour');
  insert into public.marches_plan_publication(commune_id, annee, date_transmission, date_avis_general, ref_avis_general, maj_par, maj_le)
  values (v_c, p_annee, p_date_transmission, p_date_avis, nullif(btrim(p_ref), ''), (select auth.uid()), now())
  on conflict (commune_id, annee) do update set date_transmission = excluded.date_transmission, date_avis_general = excluded.date_avis_general,
    ref_avis_general = excluded.ref_avis_general, maj_par = excluded.maj_par, maj_le = now();
end $$;
revoke all on function public.marches_plan_publication_set(integer, date, date, text) from public, anon;
grant execute on function public.marches_plan_publication_set(integer, date, date, text) to authenticated;

create or replace function public.marches_controle_conformite(p_annee integer) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_c uuid := (select private.my_commune());
  v_today date := (now() at time zone 'Africa/Dakar')::date;
  v_limite date;
  v_al jsonb := '[]'::jsonb;
  v_pub public.marches_plan_publication;
  v_nplan integer; v_nm integer;
  r record;
begin
  if (select auth.uid()) is null or coalesce(((select auth.jwt()) ->> 'is_anonymous')::boolean, false) then raise exception 'Accès refusé.' using errcode = '42501'; end if;
  if v_c is null or (select private.my_role()) not in ('maire','finances','secretariat') then raise exception 'Accès refusé.' using errcode = '42501'; end if;
  if p_annee is null or p_annee not between 2000 and 2100 then raise exception 'Année invalide.'; end if;
  v_limite := make_date(p_annee, 4, 30);

  select count(*) into v_nplan from public.plan_passation where commune_id = v_c and annee = p_annee;
  select * into v_pub from public.marches_plan_publication where commune_id = v_c and annee = p_annee;

  -- Échéance du 30 avril : plan de passation et avis général
  if v_nplan = 0 then
    v_al := v_al || jsonb_build_object('code','PLAN_ABSENT','gravite', case when v_today > v_limite then 'haute' else 'info' end, 'reference', null,
      'message', case when v_today > v_limite then 'Aucun plan de passation pour ' || p_annee || ' : l''échéance du 30 avril est dépassée.'
                      else 'Aucun plan de passation pour ' || p_annee || ' : à établir avant le 30 avril (' || (v_limite - v_today) || ' jour(s)).' end);
  end if;
  if v_pub.date_transmission is null then
    v_al := v_al || jsonb_build_object('code','PLAN_NON_TRANSMIS','gravite', case when v_today > v_limite then 'haute' else 'info' end, 'reference', null,
      'message', case when v_today > v_limite then 'Transmission du plan de passation non enregistrée : l''échéance du 30 avril est dépassée.'
                      else 'Transmission du plan non enregistrée : à faire avant le 30 avril (' || greatest(v_limite - v_today, 0) || ' jour(s)).' end);
  elsif v_pub.date_transmission > v_limite and p_annee = extract(year from v_pub.date_transmission)::integer then
    v_al := v_al || jsonb_build_object('code','PLAN_TRANSMIS_TARD','gravite','moyenne','reference',null,'message','Plan transmis le ' || to_char(v_pub.date_transmission,'DD/MM/YYYY') || ', après le 30 avril.');
  end if;
  if v_pub.date_avis_general is null then
    v_al := v_al || jsonb_build_object('code','AVIS_GENERAL_ABSENT','gravite', case when v_today > v_limite then 'haute' else 'info' end, 'reference', null,
      'message', case when v_today > v_limite then 'Avis général de passation non publié : l''échéance du 30 avril est dépassée.' else 'Avis général de passation à publier avant le 30 avril.' end);
  elsif v_pub.date_avis_general > v_limite and p_annee = extract(year from v_pub.date_avis_general)::integer then
    v_al := v_al || jsonb_build_object('code','AVIS_GENERAL_TARD','gravite','moyenne','reference',null,'message','Avis général publié le ' || to_char(v_pub.date_avis_general,'DD/MM/YYYY') || ', après le 30 avril.');
  end if;

  -- Contrôles par marché de l'année (année d'attribution, à défaut de lancement, à défaut de création)
  select count(*) into v_nm from public.marches m where m.commune_id = v_c and extract(year from coalesce(m.date_attribution, m.date_lancement, m.created_at::date)) = p_annee;
  for r in
    select m.id, coalesce(m.numero, m.reference, left(m.id::text, 8)) as ref, m.objet, m.mode::text as mode, m.statut, m.montant, m.type_marche, m.service,
           m.plan_id, m.ref_publication_appel, m.ref_attribution_appel, m.observations, m.date_lancement, m.date_attribution,
           (case when m.type_marche = 'travaux' then 50000000 else 25000000 end) as seuil
      from public.marches m
     where m.commune_id = v_c and extract(year from coalesce(m.date_attribution, m.date_lancement, m.created_at::date)) = p_annee and m.statut <> 'annule'
     order by coalesce(m.numero, m.reference, m.id::text), m.id
  loop
    if r.plan_id is null then
      v_al := v_al || jsonb_build_object('code','HORS_PLAN','gravite','moyenne','reference',r.ref,'message','Marché non rattaché au plan de passation.');
    end if;
    if r.mode in ('appel_offres_ouvert','appel_offres_restreint') and r.statut <> 'preparation' and coalesce(btrim(r.ref_publication_appel),'') = '' then
      v_al := v_al || jsonb_build_object('code','PUBLICITE_MANQUANTE','gravite','haute','reference',r.ref,'message','Appel d''offres lancé sans référence de publication.');
    end if;
    if r.mode in ('appel_offres_ouvert','appel_offres_restreint') and r.statut in ('attribue','approuve','en_cours','receptionne') and coalesce(btrim(r.ref_attribution_appel),'') = '' then
      v_al := v_al || jsonb_build_object('code','ATTRIBUTION_SANS_REFERENCE','gravite','haute','reference',r.ref,'message','Marché attribué sans référence d''attribution.');
    end if;
    if r.mode = 'gre_a_gre' and coalesce(btrim(r.observations),'') = '' then
      v_al := v_al || jsonb_build_object('code','GRE_A_GRE_SANS_JUSTIFICATION','gravite','haute','reference',r.ref,'message','Gré à gré sans justification (dérogation) dans les observations.');
    end if;
    if r.montant is not null and r.montant >= r.seuil and r.mode in ('consultation','gre_a_gre') then
      v_al := v_al || jsonb_build_object('code','SEUIL_PUBLICITE','gravite','moyenne','reference',r.ref,
        'message','Montant au-dessus du seuil de publicité simplifiée (' || (r.seuil / 1000000) || ' M FCFA TTC) avec une procédure sans publicité large : vérifier la base légale.');
    end if;
    if r.date_attribution is not null and r.date_lancement is not null and r.date_attribution < r.date_lancement then
      v_al := v_al || jsonb_build_object('code','DATES_INCOHERENTES','gravite','basse','reference',r.ref,'message','Date d''attribution antérieure à la date de lancement.');
    end if;
    if r.statut in ('attribue','approuve','en_cours','receptionne') and r.date_attribution is null then
      v_al := v_al || jsonb_build_object('code','DATE_ATTRIBUTION_ABSENTE','gravite','basse','reference',r.ref,'message','Marché attribué sans date d''attribution.');
    end if;
  end loop;

  -- Dépassement de l'estimation du plan
  for r in
    select p.id, left(p.objet, 60) as objet, p.budget_estime,
           coalesce(sum(m.montant + coalesce((select sum(a.montant_supplementaire) from public.marches_avenants a where a.marche_id = m.id and a.commune_id = v_c), 0)) filter (where m.statut <> 'annule'), 0) as engage
      from public.plan_passation p left join public.marches m on m.plan_id = p.id and m.commune_id = v_c
     where p.commune_id = v_c and p.annee = p_annee and p.budget_estime is not null
     group by p.id, p.objet, p.budget_estime
    having coalesce(sum(m.montant + coalesce((select sum(a.montant_supplementaire) from public.marches_avenants a where a.marche_id = m.id and a.commune_id = v_c), 0)) filter (where m.statut <> 'annule'), 0) > p.budget_estime
     order by p.objet, p.id
  loop
    v_al := v_al || jsonb_build_object('code','PLAN_DEPASSE','gravite','moyenne','reference',r.objet,'message','Marchés rattachés (avenants compris) supérieurs à l''estimation du plan : ' || r.engage::bigint || ' contre ' || r.budget_estime::bigint || ' FCFA.');
  end loop;

  -- Risque de fractionnement : plusieurs marchés sous le seuil, même service et même type, dont le cumul atteint le seuil
  for r in
    select m.service, m.type_marche, count(*) as nb, sum(m.montant) as total,
           (case when m.type_marche = 'travaux' then 50000000 else 25000000 end) as seuil
      from public.marches m
     where m.commune_id = v_c and m.statut <> 'annule' and m.service is not null and btrim(m.service) <> ''
       and extract(year from coalesce(m.date_attribution, m.date_lancement, m.created_at::date)) = p_annee
       and m.montant < (case when m.type_marche = 'travaux' then 50000000 else 25000000 end)
     group by m.service, m.type_marche
    having count(*) >= 2 and sum(m.montant) >= (case when m.type_marche = 'travaux' then 50000000 else 25000000 end)
     order by m.service, m.type_marche
  loop
    v_al := v_al || jsonb_build_object('code','FRACTIONNEMENT','gravite','haute','reference',r.service,
      'message', r.nb || ' marchés ' || coalesce(r.type_marche,'') || ' du service « ' || r.service || ' » (cumul ' || r.total::bigint || ' FCFA) dépassent ensemble le seuil de ' || (r.seuil / 1000000) || ' M FCFA : risque de fractionnement.');
  end loop;

  return jsonb_build_object('format','marches-conformite','version','1','annee',p_annee,'fuseau','Africa/Dakar','echeance_30_avril',v_limite,
    'jours_avant_echeance', v_limite - v_today, 'nb_marches', v_nm, 'nb_plan', v_nplan,
    'plan_transmis_le', v_pub.date_transmission, 'avis_general_le', v_pub.date_avis_general, 'ref_avis_general', v_pub.ref_avis_general,
    'nb_alertes', jsonb_array_length(v_al), 'alertes', v_al,
    'hypotheses', 'Arrêté n° 7119 du 23 mars 2023 : communes dont le budget initial est inférieur à 300 millions FCFA ; montants supposés TTC ; seuils de publicité simplifiée : 50 M (travaux), 25 M (fournitures, services).');
end $$;
revoke all on function public.marches_controle_conformite(integer) from public, anon;
grant execute on function public.marches_controle_conformite(integer) to authenticated;
