-- Aucune donnée personnelle d'agent dans l'historique citoyen. Transaction annulée : rien n'est conservé.
-- psql -v ON_ERROR_STOP=1 -f tests/isolation/historique_acteur_test.sql (base de test, migration appliquée)
begin;
do $t$
declare d record; a record; j jsonb;
begin
  select id, commune_id into d from public.demandes limit 1;
  select id, nom into a from public.profiles where role='secretariat' and nom is not null limit 1;
  if d.id is null or a.id is null then raise exception 'FAIL jeu de test absent (1 demande, 1 agent secretariat)'; end if;
  insert into public.demande_historique(demande_id,commune_id,statut,service,auteur,acteur_role)
  values (d.id,d.commune_id,'en_cours','etat_civil',a.id,'secretariat'),
         (d.id,d.commune_id,'ancien',null,a.id,null);
  j := private.historique_public(d.id);
  if position(a.id::text in j::text)>0 or position(lower(a.nom) in lower(j::text))>0 then raise exception 'FAIL donnee agent exposee'; end if;
  if exists(select 1 from jsonb_array_elements(j) e, jsonb_object_keys(e) k where k not in ('statut','date','acteur')) then raise exception 'FAIL cle inattendue'; end if;
  if not exists(select 1 from jsonb_array_elements(j) e where e->>'statut'='en_cours' and e->>'acteur'='secretariat') then raise exception 'FAIL role'; end if;
  if not exists(select 1 from jsonb_array_elements(j) e where e->>'statut'='ancien' and e->>'acteur'='mairie' and e->>'date' is not null) then raise exception 'FAIL ancien format'; end if;
  raise notice 'OK historique_acteur';
end $t$;
rollback;
