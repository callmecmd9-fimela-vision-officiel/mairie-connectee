-- Retour arrière de 20261225115713_durcissement_rpc_publiques.
begin;
do $m$
declare r record; src text;
begin
  for r in select * from (values
    ('public.sigec_signaler(text,text,jsonb)', 'and actif order by created_at for update loop', 'and actif order by created_at loop'),
    ('public.transparence_commune(text)', 'where k.slug = p_commune and k.statut in (''essai'',''actif'');', 'where k.slug = p_commune;')
  ) as v(f, avant, apres) loop
    src := pg_get_functiondef(r.f::regprocedure);
    if position(r.apres in src) > 0 then continue; end if;
    if position(r.avant in src) = 0 then raise exception 'Texte attendu absent dans %', r.f; end if;
    execute replace(src, r.avant, r.apres);
  end loop;
end $m$;
commit;
