-- APPLIQUÉE en production le 25/12/2026 (essai à blanc annulé au préalable). Audit du 25/12/2026 des RPC appelables sans connexion.
-- 1. sigec_signaler : verrouille les relais avant de lire le blocage (des essais simultanés le contournaient).
-- 2. transparence_commune : ne publie plus rien pour une commune hors « essai » / « actif ».
begin;
do $m$
declare r record; src text;
begin
  for r in select * from (values
    ('public.sigec_signaler(text,text,jsonb)', 'and actif order by created_at loop', 'and actif order by created_at for update loop'),
    ('public.transparence_commune(text)', 'where k.slug = p_commune;', 'where k.slug = p_commune and k.statut in (''essai'',''actif'');')
  ) as v(f, avant, apres) loop
    src := pg_get_functiondef(r.f::regprocedure);
    if position(r.apres in src) > 0 then continue; end if;
    if position(r.avant in src) = 0 then raise exception 'Texte attendu absent dans %', r.f; end if;
    execute replace(src, r.avant, r.apres);
  end loop;
end $m$;
commit;
