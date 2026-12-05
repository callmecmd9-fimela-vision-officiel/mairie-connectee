-- =====================================================================
-- Assistant virtuel - Lot 7 : statistiques par commune (idempotent)
-- Agrégats seulement (aucune donnée personnelle), calculés sur les 90 jours de messages conservés.
-- La commune est déduite de l'utilisateur connecté ; réservé aux rôles de gestion.
-- Ordre : après 20261204170000.
-- =====================================================================
create or replace function public.assistant_stats(p_jours int default 30)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_commune uuid := public.assistant_current_commune_id();
  v_jours int := least(greatest(coalesce(p_jours, 30), 1), 90);
  v_depuis timestamptz := now() - make_interval(days => least(greatest(coalesce(p_jours, 30), 1), 90));
  v jsonb;
begin
  if v_commune is null or not public.assistant_can_manage() then
    raise exception 'acces refuse' using errcode = '42501';
  end if;

  select jsonb_build_object(
    'jours', v_jours,
    'messages', count(*),
    'conversations', count(distinct m.conversation_id),
    'echecs', count(*) filter (where m.statut = 'echec'),
    'non_compris', count(*) filter (where m.action = 'NON_COMPRIS'),
    'par_action', coalesce((
      select jsonb_object_agg(a.action, a.n)
      from (
        select action, count(*) as n from public.assistant_messages
        where commune_id = v_commune and direction = 'in' and created_at >= v_depuis and action is not null
        group by action
      ) a), '{}'::jsonb),
    'demandes_agent', (select count(*) from public.assistant_handoffs h where h.commune_id = v_commune and h.created_at >= v_depuis)
  ) into v
  from public.assistant_messages m
  where m.commune_id = v_commune and m.direction = 'in' and m.created_at >= v_depuis;

  return v;
end $$;

revoke all on function public.assistant_stats(int) from public, anon;
grant execute on function public.assistant_stats(int) to authenticated, service_role;
