-- Appliquée en production le 2026-12-25 (version 20261225105335 du journal Supabase) ; source : supabase/proposed/20261226_transparence.sql.
-- Publication citoyenne des délibérations, budgets et comptes — PROPOSÉE, non appliquée. Idempotente.
-- Désactivée par défaut. Avant d'activer une commune, relire les objets des délibérations (noms de personnes).
-- Activer : insert into public.transparence_reglages(commune_id) select id from public.communes where slug='<slug>';
-- Désactiver : delete de la même ligne.
create table if not exists public.transparence_reglages(
  commune_id uuid primary key references public.communes(id) on delete cascade,
  active_le timestamptz not null default now()
);
alter table public.transparence_reglages enable row level security;
revoke all on public.transparence_reglages from public, anon, authenticated;

create or replace function public.transparence_commune(p_commune text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare c uuid; r jsonb; comptes jsonb := '[]';
begin
  select k.id into c from public.communes k
    join public.transparence_reglages t on t.commune_id = k.id where k.slug = p_commune;
  if c is null then return null; end if;
  select jsonb_build_object(
    'deliberations', coalesce((select jsonb_agg(x) from (
       select numero, objet, jour from public.deliberations
       where commune_id = c and statut = 'adoptee' order by jour desc, numero desc limit 30) x), '[]'),
    'budgets', coalesce((select jsonb_agg(x) from (
       select b.annee,
         coalesce(sum(l.montant_prevu) filter (where l.type_recette_depense = 'recette'), 0) recettes,
         coalesce(sum(l.montant_prevu) filter (where l.type_recette_depense = 'depense'), 0) depenses
       from public.budgets b left join public.budget_lignes l on l.budget_id = b.id and l.commune_id = c
       where b.commune_id = c and b.statut in ('approuve','cloture')
       group by b.annee order by b.annee desc limit 5) x), '[]')
  ) into r;
  -- La table des comptes annuels n'est pas encore partout : requête dynamique.
  if to_regclass('public.comptes_annuels') is not null then
    execute 'select coalesce(jsonb_agg(x), ''[]'') from (select exercice, ca_vote_le, transmis_le
      from public.comptes_annuels where commune_id = $1 and ca_resultat = ''arrete''
      order by exercice desc limit 5) x' into comptes using c;
  end if;
  return r || jsonb_build_object('comptes', comptes);
end $$;
revoke all on function public.transparence_commune(text) from public;
grant execute on function public.transparence_commune(text) to anon, authenticated;
