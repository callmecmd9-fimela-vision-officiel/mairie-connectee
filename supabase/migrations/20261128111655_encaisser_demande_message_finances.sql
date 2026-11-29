do $$
declare
  v_oid oid;
  v_def text;
begin
  select p.oid into v_oid from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'encaisser_demande'
     and pg_get_function_identity_arguments(p.oid) = 'p_id uuid, p_montant numeric, p_source text, p_ref_recu text';
  if v_oid is null then
    raise exception 'encaisser_demande introuvable.';
  end if;
  v_def := pg_get_functiondef(v_oid);
  if position('réservé aux finances / à la comptabilité' in v_def) = 0 then
    raise exception 'Message à corriger introuvable.';
  end if;
  execute replace(v_def, 'réservé aux finances / à la comptabilité', 'réservé aux finances');
  if position('à la comptabilité' in pg_get_functiondef(v_oid)) > 0 then
    raise exception 'Le message n''a pas été corrigé.';
  end if;
end $$;