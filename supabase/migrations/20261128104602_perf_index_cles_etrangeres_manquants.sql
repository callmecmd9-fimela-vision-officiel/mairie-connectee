do $$
declare r record; v_cols text; v_name text;
begin
  for r in
    select c.oid, c.conrelid, c.conkey, cl.relname
      from pg_constraint c
      join pg_class cl on cl.oid = c.conrelid
      join pg_namespace n on n.oid = cl.relnamespace
     where c.contype = 'f' and n.nspname = 'public' and cl.relkind = 'r'
       and not exists (
         select 1 from pg_index i
          where i.indrelid = c.conrelid and i.indisvalid
            and array(select k from unnest(i.indkey::int2[]) with ordinality u(k, ord) where ord <= array_length(c.conkey, 1) order by ord) = c.conkey
       )
  loop
    select string_agg(quote_ident(a.attname), ', ' order by u.ord), string_agg(a.attname, '_' order by u.ord)
      into v_cols, v_name
      from unnest(r.conkey) with ordinality u(k, ord)
      join pg_attribute a on a.attrelid = r.conrelid and a.attnum = u.k;
    execute format('create index if not exists %I on public.%I (%s)', left(r.relname || '_' || v_name || '_fk_idx', 63), r.relname, v_cols);
  end loop;
end $$;