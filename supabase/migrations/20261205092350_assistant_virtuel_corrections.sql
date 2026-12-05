-- =====================================================================
-- Assistant virtuel - Lot 3 : corrections (idempotent)
-- 1) Source unique des rôles autorisés (table) pour la base ET l'Edge Function
-- 2) Compatibilité si profiles.role est un enum (cast en text)
-- 3) Index pour retrouver les messages non traités / en échec
-- Ordre : après les migrations 20261204120000 et 20261204130000.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Rôles autorisés à gérer l'assistant (modifiable sans redéployer)
-- ---------------------------------------------------------------------
create table if not exists public.assistant_admin_roles (
  role text primary key check (char_length(role) between 1 and 60)
);

-- ADAPTER : valeurs réelles de profiles.role
insert into public.assistant_admin_roles (role) values ('maire'), ('admin_mairie')
on conflict (role) do nothing;

alter table public.assistant_admin_roles enable row level security;
-- aucune policy : table invisible pour les clients, lue uniquement par les fonctions SECURITY DEFINER
revoke all on public.assistant_admin_roles from anon, authenticated;

-- ---------------------------------------------------------------------
-- 2. assistant_can_manage() : lit la table, cast text (enum ou text)
-- ---------------------------------------------------------------------
create or replace function public.assistant_can_manage()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.profiles p
    join public.assistant_admin_roles r on r.role = p.role::text
    where p.id = auth.uid() and coalesce(p.actif, true)
  )
$$;

revoke all on function public.assistant_can_manage() from public, anon;
grant execute on function public.assistant_can_manage() to authenticated, service_role;

-- ---------------------------------------------------------------------
-- 3. Contexte de l'appelant pour l'Edge Function d'administration
--    (commune + droit de gestion calculés côté base, jamais fournis par le client)
-- ---------------------------------------------------------------------
create or replace function public.assistant_user_context(p_user uuid)
returns table (commune_id uuid, can_manage boolean)
language sql
stable
security definer
set search_path = public
as $$
  select p.commune_id,
         exists (select 1 from public.assistant_admin_roles r where r.role = p.role::text)
  from public.profiles p
  where p.id = p_user and coalesce(p.actif, true)
$$;

revoke all on function public.assistant_user_context(uuid) from public, anon, authenticated;
grant execute on function public.assistant_user_context(uuid) to service_role;

-- ---------------------------------------------------------------------
-- 4. Messages non traités / en échec (relance manuelle, supervision)
--    statut : 'recu' (en cours ou perdu), 'traite', 'echec'
-- ---------------------------------------------------------------------
create index if not exists idx_assistant_messages_non_traites
  on public.assistant_messages (commune_id, created_at desc)
  where statut <> 'traite';

-- ---------------------------------------------------------------------
-- 5. Le code « 0 » est réservé au retour au menu (contrainte rejouable ; reprise aussi dans la migration suivante)
-- ---------------------------------------------------------------------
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

