-- Assistant virtuel - Lot 4 : le code « 0 » est réservé au bouton « Retour » du webhook
-- (idempotent ; échoue sur VALIDATE si une entrée de menu existante utilise déjà le code 0 : la renommer d'abord)
do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conname = 'assistant_menu_items_code_non_reserve'
      and conrelid = 'public.assistant_menu_items'::regclass
  ) then
    alter table public.assistant_menu_items
      add constraint assistant_menu_items_code_non_reserve check (code <> '0') not valid;
  end if;
end $$;

alter table public.assistant_menu_items validate constraint assistant_menu_items_code_non_reserve;
