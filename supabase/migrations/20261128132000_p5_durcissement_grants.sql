-- APPLIQUÉE en production le 2026-11-29 (version 20261128132000), enregistrée dans supabase_migrations.
-- P5 — Durcissement des grants SECURITY DEFINER (PROPOSÉE, NON APPLIQUÉE).
-- Source : audit lecture seule de la prod (aiqegpijisspankpkwfj) du 2026-11-29 — voir docs/AUDIT_GRANTS_P5.md.
-- Additive : aucun DROP, aucune suppression de fonction, de table ni de policy. Rejouable.
-- À tester sur PostgreSQL local ou jetable (tests/postgres/p5-grants-integration.sh) avant toute application.
-- Dépend de : schéma private, rôles anon / authenticated / service_role (Supabase).

-- ─────────────────────────────────────────────────────────────
-- A. Privilèges par défaut : toute NOUVELLE fonction créée par postgres n'est plus exécutable par anon ni par PUBLIC.
--    Aujourd'hui, une fonction créée sans « revoke » est exécutable par PUBLIC (défaut natif PostgreSQL) et, dans
--    public, par anon / authenticated / service_role (pg_default_acl) : un oubli de revoke ouvre la fonction au public.
--    Un défaut propre à un schéma s'ajoute au défaut global sans pouvoir en retirer PUBLIC : le revoke PUBLIC est donc global.
--    Conservé : authenticated et service_role dans public (inchangé) ; authenticated dans private (garde-fous de RLS).
--    Effet : aucune fonction existante n'est touchée. Les futures RPC de portail public devront porter un
--    « grant execute ... to anon » explicite. Limite : ne couvre que le rôle postgres (pas supabase_admin / éditeur SQL du tableau de bord).
-- ─────────────────────────────────────────────────────────────
alter default privileges for role postgres revoke execute on functions from public;
alter default privileges for role postgres in schema public revoke execute on functions from anon;
alter default privileges for role postgres in schema private grant execute on functions to authenticated;

-- ─────────────────────────────────────────────────────────────
-- B. Limiteur de débit générique (nouveau, additif) : fenêtre fixe, clé libre (IP, numéro de dossier, user).
--    Appelé uniquement par des fonctions SECURITY DEFINER : anon / authenticated n'y ont aucun accès direct.
-- ─────────────────────────────────────────────────────────────
create table if not exists private.limites_debit (
  cle            text        not null,
  fenetre_debut  timestamptz not null,
  n              integer     not null default 0,
  primary key (cle, fenetre_debut)
);
alter table private.limites_debit enable row level security;
revoke all on private.limites_debit from public, anon, authenticated;

create or replace function private.limiter(p_cle text, p_max integer, p_fenetre interval)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_sec   double precision := extract(epoch from p_fenetre);
  v_debut timestamptz;
  v_n     integer;
begin
  if p_cle is null or p_max is null or p_max < 1 or v_sec is null or v_sec < 1 then
    raise exception 'Paramètres de limitation invalides' using errcode = '22023';
  end if;
  v_debut := to_timestamp(floor(extract(epoch from now()) / v_sec) * v_sec);
  insert into private.limites_debit (cle, fenetre_debut, n)
  values (left(p_cle, 200), v_debut, 1)
  on conflict (cle, fenetre_debut) do update set n = private.limites_debit.n + 1
  returning n into v_n;
  if v_n > p_max then
    raise exception 'Trop de requêtes, réessayez plus tard.' using errcode = '54000';
  end if;
end $$;
revoke all on function private.limiter(text, integer, interval) from public, anon, authenticated;

-- Clé d'appelant (IP vue par la passerelle) pour les RPC publiques. 'inconnu' si absente : la limite devient alors globale.
create or replace function private.cle_appelant() returns text
language sql stable set search_path = '' as $$
  select coalesce(
    nullif(btrim(coalesce(nullif(current_setting('request.headers', true), '')::jsonb ->> 'cf-connecting-ip', '')), ''),
    nullif(btrim(coalesce(nullif(current_setting('request.headers', true), '')::jsonb ->> 'x-real-ip', '')), ''),
    'inconnu')
$$;
revoke all on function private.cle_appelant() from public, anon, authenticated;

-- Purge (non planifiée ici : à ajouter aux 3 crons de purge existants après accord).
create or replace function private.purger_limites_debit() returns bigint
language plpgsql security definer set search_path = '' as $$
declare n bigint;
begin
  delete from private.limites_debit where fenetre_debut < now() - interval '2 days';
  get diagnostics n = row_count;
  return n;
end $$;
revoke all on function private.purger_limites_debit() from public, anon, authenticated;

-- ─────────────────────────────────────────────────────────────
-- C. BLOQUÉ TANT QUE js/paiements-demandes.js APPELLE encaisser_demande(p_demande) — NE PAS DÉCOMMENTER AVANT.
--    L'ancienne surcharge encaisser_demande(uuid) reste exécutable par authenticated : rôles maire/finances/
--    secretariat/agent, sans contrôle du montant, sans statut « a_payer », sans quittance QUIT-, et surtout
--    elle CONTOURNE le plafond de la régie (P4). Révocation (pas de DROP) :
--      revoke execute on function public.encaisser_demande(uuid) from authenticated;
--    Préalable : faire appeler par js/paiements-demandes.js (lignes 146 et 202) la surcharge à 4 arguments
--    (p_id, p_montant, p_source, p_ref_recu) ou public.encaisser_especes (P4).
-- ─────────────────────────────────────────────────────────────
