-- Suivi de demande par USSD (Edge Function `ussd`) : limitation de débit par MSISDN + coordonnées publiques de la mairie.
-- Additive et idempotente : aucune table, fonction ni politique existante n'est modifiée. Ne touche ni au circuit des demandes
-- citoyennes ni aux modules suspendus. La RPC suivi_public existante est appelée telle quelle (aucune modification).

-- 1) Compteurs : fenêtre fixe par empreinte de MSISDN. L'empreinte est un HMAC calculé par l'Edge Function avec le secret de la
--    passerelle : aucun numéro de téléphone n'est stocké. Table technique sans commune_id (non liée à une commune) : RLS activée,
--    aucune politique, aucun droit client — seul service_role (RPC ci-dessous) y accède. Lignes purgées après une heure.
create table if not exists public.ussd_limite_debit(
  msisdn_hash text not null check (msisdn_hash ~ '^[0-9a-f]{64}$'),
  fenetre timestamptz not null,
  n integer not null default 1 check (n >= 1),
  primary key (msisdn_hash, fenetre)
);
create index if not exists ussd_limite_debit_fenetre_idx on public.ussd_limite_debit(fenetre);
alter table public.ussd_limite_debit enable row level security;
revoke all on public.ussd_limite_debit from public, anon, authenticated;

-- 2) true = requête autorisée ; false = plafond de la fenêtre dépassé.
create or replace function public.ussd_limite(p_hash text, p_max integer default 15, p_fenetre_s integer default 60)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  v_fenetre timestamptz;
  v_n integer;
begin
  if p_hash is null or p_hash !~ '^[0-9a-f]{64}$' or coalesce(p_max, 0) < 1 or coalesce(p_fenetre_s, 0) < 1 then
    raise exception 'Parametres de limitation invalides' using errcode = '22023';
  end if;
  v_fenetre := to_timestamp(floor(extract(epoch from now()) / p_fenetre_s) * p_fenetre_s);
  insert into public.ussd_limite_debit as l(msisdn_hash, fenetre, n) values (p_hash, v_fenetre, 1)
    on conflict (msisdn_hash, fenetre) do update set n = l.n + 1
    returning l.n into v_n;
  if random() < 0.02 then
    delete from public.ussd_limite_debit where fenetre < now() - interval '1 hour';
  end if;
  return v_n <= p_max;
end $$;
revoke all on function public.ussd_limite(text, integer, integer) from public, anon, authenticated;
grant execute on function public.ussd_limite(text, integer, integer) to service_role;

-- 3) Coordonnées publiques d'UNE commune (déjà affichées sur la fiche d'information citoyenne) : nom, horaires, téléphone.
--    Lecture seule, par slug, communes essai/actif uniquement ; réservée à service_role (Edge Function).
create or replace function public.ussd_info_mairie(p_commune text)
returns table(nom text, horaires text, tel text)
language sql stable security definer set search_path = '' as $$
  select c.nom::text, nullif(btrim(i.horaires::text), ''), nullif(btrim(i.contact_tel::text), '')
    from public.communes c
    left join public.indicateurs i on i.commune_id = c.id
   where c.slug = p_commune and c.statut in ('essai', 'actif')
   limit 1 $$;
revoke all on function public.ussd_info_mairie(text) from public, anon, authenticated;
grant execute on function public.ussd_info_mairie(text) to service_role;
