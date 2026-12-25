-- Délivrance en ligne de documents : SUSPENDUE (retrait en mairie en attendant l'accord de l'État) — PROPOSÉE, non appliquée. Idempotente.
-- 1) interrupteur « delivrance_en_ligne » (suspendu) ; 2) delivrer_demande refuse tant qu'il est suspendu.
-- Rétablir plus tard : select public.saas_fonctionnalite_set('delivrance_en_ligne', false, null);
insert into public.fonctionnalites_plateforme(code, libelle, suspendue, motif) values
  ('delivrance_en_ligne', 'Délivrance de documents en ligne', true,
   'Les documents se retirent en mairie en attendant l’accord de l’État. Les demandes citoyennes restent actives.')
on conflict (code) do nothing;

do $m$
declare src text; avant text := 'if d.statut_paiement not in(''paye'',''gratuit'') then raise exception ''Paiement requis''; end if;';
  garde text := 'if not public.fonctionnalite_active(''delivrance_en_ligne'') then raise exception ''Délivrance en ligne suspendue : retrait en mairie'' using errcode = ''P0001''; end if;';
begin
  src := pg_get_functiondef('public.delivrer_demande(uuid,text)'::regprocedure);
  if position(garde in src) > 0 then return; end if;
  if position(avant in src) = 0 then raise exception 'Texte attendu absent dans delivrer_demande'; end if;
  execute replace(src, avant, garde || ' ' || avant);
end $m$;

-- ROLLBACK (à exécuter seul) : retirer la ligne de garde de delivrer_demande (replace inverse) puis
--   delete from public.fonctionnalites_plateforme where code = 'delivrance_en_ligne';
