-- Numérotations (quittances, avis de taxe, régie, factures SaaS, actes, courriers, documents, dossiers, sessions,
-- instructions, projets) : lpad(n::text, N, '0') COUPE le nombre quand il dépasse N chiffres (lpad('1000', 3, '0') = '100').
-- Correctif : on remplace chaque lpad(<expr>::text, N, '0') par private.num_fmt(<expr>::bigint, N) (défini par la
-- migration 20261212010000) : identique en dessous de la limite, sans troncature au-delà. Additif, aucune donnée modifiée.
do $mig$
declare
  r record;
  v_def text;
  v_new text;
  v_n int := 0;
begin
  for r in
    select p.oid, p.proname
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname in ('public', 'private')
      and p.proname = any (array[
        'confirmer_paiement_mobile', 'paiements_taxes_set_num_quittance', 'initier_paiement_en_ligne',
        'initier_paiement_taxe', 'regie_num', 'saas_facture_creer', 'num_acte', 'num_courrier', 'num_document',
        'num_dossier', 'num_instr', 'num_projet', 'num_session'])
  loop
    v_def := pg_get_functiondef(r.oid);
    v_new := regexp_replace(v_def, 'lpad\(([^;]*?)::text,\s*(\d+),\s*''0''\)', 'private.num_fmt((\1)::bigint, \2)', 'g');
    if v_new = v_def then
      raise exception 'aucun lpad remplacé dans %', r.proname;
    end if;
    execute v_new;
    v_n := v_n + 1;
  end loop;
  if v_n <> 13 then
    raise exception '13 fonctions attendues, % modifiées', v_n;
  end if;
end
$mig$;
