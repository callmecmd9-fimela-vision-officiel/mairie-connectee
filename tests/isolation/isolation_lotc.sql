-- Isolation Lot C : un poste d'une commune (droit personnel.consulter) ne doit jamais voir le personnel, les rémunérations,
-- les paies, les marchés ni les documents non confidentiels des autres communes.
-- Aucune valeur à remplacer : la commune testée est la première qui possède un utilisateur actif avec le droit personnel.consulter.
-- Lecture seule, annulée (rollback). Résultat : exception finale « RESULTAT_OK ... » (ou « FAIL ... » en cas de fuite).
begin;
do $$
declare
  u uuid; c uuid; r text := ''; n int;
begin
  select p.id, p.commune_id into u, c
    from public.profiles p
   where coalesce(p.actif, true) and p.commune_id is not null
     and coalesce(public.org_droit_user(p.id, 'personnel', 'consulter'), false)
   order by p.commune_id limit 1;
  if u is null then raise exception 'Aucun utilisateur actif avec le droit personnel.consulter'; end if;

  perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
  set local role authenticated;
  select count(*) into n from public.personnel      where commune_id <> c; if n <> 0 then raise exception 'FAIL personnel (%)', n; end if;
  select count(*) into n from public.remunerations  where commune_id <> c; if n <> 0 then raise exception 'FAIL remunerations (%)', n; end if;
  select count(*) into n from public.paies          where commune_id <> c; if n <> 0 then raise exception 'FAIL paies (%)', n; end if;
  select count(*) into n from public.marches        where commune_id <> c; if n <> 0 then raise exception 'FAIL marches (%)', n; end if;
  select count(*) into n from public.documents      where commune_id <> c and confidentialite <> 'confidentiel'; if n <> 0 then raise exception 'FAIL documents (%)', n; end if;
  -- Témoin positif : le même utilisateur voit SA commune
  select count(*) into n from public.personnel where commune_id = public.org_commune();
  if n = 0 then raise exception 'FAIL témoin positif : aucune ligne de personnel pour sa propre commune'; end if;
  reset role;
  raise exception 'RESULTAT_OK ISOLATION LOT C (témoin positif = % lignes)', n;
end $$;
rollback;
