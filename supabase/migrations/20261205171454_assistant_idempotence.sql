-- Assistant virtuel : correctifs d'idempotence (rejouable sans effet de bord)
-- 1) opt_in : la date du PREMIER consentement est conservée (preuve) ; un rejeu ne la réécrit pas
-- 2) provisionner : un rejeu ne remet pas les quotas à leur valeur par défaut
-- 3) notification_resultat : un résultat tardif ne ressuscite pas un envoi déjà terminé (pas de double envoi)
-- 4) claim : un envoi interrompu à répétition est abandonné au lieu de boucler
-- 5) enqueue : verrou consultatif par (commune, référence, usage) : deux mises à jour simultanées ne créent plus de doublon
-- 6) réponse d'agent : identifiant de réponse unique (double appui = un seul message au citoyen)
-- 7) statistiques : messages « bloqués » (réservés mais jamais traités)

-- 1
create or replace function public.assistant_opt_in(p_commune uuid, p_contact_hash text, p_msisdn_chiffre text)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  if p_msisdn_chiffre is null or p_msisdn_chiffre = '' then raise exception 'msisdn_chiffre requis'; end if;
  insert into public.assistant_contacts (commune_id, contact_hash, consentement, consenti_le, retire_le, msisdn_chiffre)
  values (p_commune, p_contact_hash, 'accepte', now(), null, p_msisdn_chiffre)
  on conflict (commune_id, contact_hash) do update
    set consenti_le = case when public.assistant_contacts.consentement = 'accepte'
                           then coalesce(public.assistant_contacts.consenti_le, now())
                           else now() end,
        consentement = 'accepte', retire_le = null,
        msisdn_chiffre = excluded.msisdn_chiffre, updated_at = now()
  returning id into v_id;
  return v_id;
end $$;

-- 2 (les valeurs par défaut des paramètres changent : on recrée la fonction)
drop function if exists public.assistant_provisionner(uuid, int, int);
create function public.assistant_provisionner(p_commune uuid, p_quota int default null, p_quota_notifications int default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from public.communes where id = p_commune) then
    raise exception 'commune introuvable';
  end if;
  insert into public.assistant_configs (commune_id, autorise_editeur, quota_quotidien, quota_notifications)
  values (p_commune, true, coalesce(p_quota, 2000), coalesce(p_quota_notifications, 500))
  on conflict (commune_id) do update
    set autorise_editeur = true,
        quota_quotidien = coalesce(p_quota, public.assistant_configs.quota_quotidien),
        quota_notifications = coalesce(p_quota_notifications, public.assistant_configs.quota_notifications);
end $$;
revoke all on function public.assistant_provisionner(uuid, int, int) from public, anon, authenticated;
grant execute on function public.assistant_provisionner(uuid, int, int) to service_role;

-- 3
create or replace function public.assistant_notification_resultat(
  p_id uuid, p_statut text, p_wa_message_id text default null, p_erreur text default null, p_retry_minutes int default 5
) returns void language plpgsql security definer set search_path = public as $$
begin
  if p_statut not in ('envoye', 'echec', 'annule', 'retry', 'differe') then
    raise exception 'statut invalide : %', p_statut;
  end if;
  update public.assistant_notifications n set
    statut = case
      when p_statut = 'envoye' then 'envoye'
      when p_statut = 'echec' then 'echec'
      when p_statut = 'annule' then 'annule'
      when p_statut = 'retry' and n.tentatives >= 4 then 'echec'
      else 'en_attente' end,
    tentatives = case when p_statut = 'differe' then greatest(n.tentatives - 1, 0) else n.tentatives end,
    prochaine_tentative = case when p_statut in ('retry', 'differe')
                               then now() + make_interval(mins => greatest(p_retry_minutes, 1))
                               else n.prochaine_tentative end,
    wa_message_id = coalesce(p_wa_message_id, n.wa_message_id),
    erreur_code = left(p_erreur, 60),
    envoye_le = case when p_statut = 'envoye' then now() else n.envoye_le end
  where n.id = p_id and n.statut = 'en_cours';   -- seul un envoi en cours peut recevoir un résultat
end $$;

-- 4
create or replace function public.assistant_claim_notifications(p_limit int default 50)
returns setof public.assistant_notifications language plpgsql security definer set search_path = public as $$
begin
  update public.assistant_notifications
    set statut = case when tentatives >= 4 then 'echec' else 'en_attente' end,
        erreur_code = case when tentatives >= 4 then 'abandon' else erreur_code end
  where statut = 'en_cours' and reclame_le < now() - interval '10 minutes';
  return query
  update public.assistant_notifications n
    set statut = 'en_cours', tentatives = n.tentatives + 1, reclame_le = now()
  where n.id in (
    select s.id from public.assistant_notifications s
    where s.statut = 'en_attente' and s.prochaine_tentative <= now()
    order by s.prochaine_tentative
    limit greatest(least(p_limit, 200), 1)
    for update skip locked
  )
  returning n.*;
end $$;

-- 5
create or replace function public.assistant_enqueue_notification(
  p_commune uuid, p_reference text, p_usage text, p_variables text[]
) returns int language plpgsql security definer set search_path = public as $$
declare v_nb int;
begin
  if not exists (
    select 1 from public.assistant_configs
    where commune_id = p_commune and actif and notifications_actives
  ) then
    return 0;
  end if;
  -- Verrou tenu jusqu'à la fin de la transaction : le second appelant attend, puis voit la ligne du premier
  perform pg_advisory_xact_lock(hashtextextended(p_commune::text || ':' || upper(p_reference) || ':' || p_usage, 0));
  insert into public.assistant_notifications (commune_id, contact_id, usage, variables)
  select a.commune_id, a.contact_id, p_usage, p_variables
  from public.assistant_abonnements a
  join public.assistant_contacts c on c.id = a.contact_id and c.consentement = 'accepte'
  where a.commune_id = p_commune
    and a.reference = upper(p_reference)
    and not exists (
      select 1 from public.assistant_notifications n
      where n.contact_id = a.contact_id and n.usage = p_usage
        and n.variables = p_variables and n.created_at > now() - interval '10 minutes'
    );
  get diagnostics v_nb = row_count;
  return v_nb;
end $$;

-- 6
alter table public.assistant_handoff_messages add column if not exists client_msg_id uuid;
create unique index if not exists uq_assistant_handoff_messages_client
  on public.assistant_handoff_messages (handoff_id, client_msg_id) where client_msg_id is not null;

-- 7
create or replace function public.assistant_stats(p_jours int default 30)
returns jsonb language plpgsql stable security definer set search_path = public as $$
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
    'bloques', count(*) filter (where m.statut = 'recu' and m.created_at < now() - interval '5 minutes'),
    'limites', count(*) filter (where m.statut in ('limite', 'quota')),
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
