-- LECTURE SEULE — état d'onboarding des communes (P3, 28/11/2026). À relancer avant/après toute initialisation. Une ligne par commune ; false/0 = manque.
select c.slug, c.statut,
  (c.admin_principal is not null) as admin_principal,
  (c.latitude is not null and c.bbox is not null) as repere_carte,
  (select count(*) from public.profiles p where p.commune_id = c.id and p.actif) as comptes_actifs,
  (select count(distinct p.role) from public.profiles p where p.commune_id = c.id and p.actif and p.role in ('maire','adjoint','finances','etat_civil','secretariat','rh')) as roles_metier_pourvus_sur_6,
  (select count(*) from public.services s where s.commune_id = c.id and s.actif) as services_actifs,
  (select count(*) from public.org_postes o where o.commune_id = c.id and o.actif) as postes_actifs,
  (select count(*) from public.demarches d where d.commune_id = c.id and d.actif) as demarches_actives,
  (select count(*) from public.tarifs_demarches t where t.commune_id = c.id) as tarifs,
  (select count(*) from public.parametres_systeme s where s.commune_id = c.id::text) as parametres,
  (select a.statut || ' jusqu''au ' || coalesce(a.fin_essai::text, '-') from public.abonnements a where a.commune_id = c.id order by a.created_at desc limit 1) as abonnement,
  (select count(*) from public.abonnements a where a.commune_id = c.id and a.statut = 'essai' and a.fin_essai <= current_date + 3) as essai_expire_sous_3_jours,
  (select (to_jsonb(i) ->> 'couleur') is not null from public.indicateurs i where i.commune_id = c.id) as couleur,
  (select (to_jsonb(i) ->> 'population')::int > 0 from public.indicateurs i where i.commune_id = c.id) as population_saisie,
  (select count(*) from storage.objects o where o.bucket_id = 'identite' and split_part(o.name, '/', 1) = c.id::text) as fichiers_identite,
  (select count(*) from public.parametres_paiement_communes x where x.commune_id = c.id and x.actif) as paiement_actif
from public.communes c
where c.slug in ('fimela','commune-de-diofior','fatick','djilass','joal','djirnda')
order by c.slug;
