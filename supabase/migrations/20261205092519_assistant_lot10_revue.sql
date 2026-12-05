-- =====================================================================
-- Assistant virtuel - Lot 10 : revue d'expert (idempotent)
-- 1) Autorisation par l'éditeur du SaaS : une commune ne s'active pas toute seule
-- 2) RLS : appels de fonctions mis en cache (InitPlan) au lieu d'être réévalués ligne par ligne
-- 3) Contraintes de contenu alignées sur les limites WhatsApp + garde-fous du menu
-- 4) Index manquants (clés étrangères, purge)
-- 5) Traçabilité : agent auteur de chaque réponse, journal d'audit des modifications
-- Ordre : après 20261204190000. NON exécutée ici (pas de PostgreSQL dans l'environnement de revue) :
-- à rejouer sur une base de développement avant la production.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Autorisation éditeur (contrat / abonnement) : posée par service_role uniquement
--    Colonne non accordée aux clients (droits de colonnes du lot 2) : invisible et non modifiable côté interface.
--    Les communes déjà actives ou connectées sont autorisées à la création de la colonne (une seule fois).
-- ---------------------------------------------------------------------
do $$
begin
  if not exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'assistant_configs' and column_name = 'autorise_editeur'
  ) then
    alter table public.assistant_configs add column autorise_editeur boolean not null default false;
    update public.assistant_configs set autorise_editeur = true where actif or token_secret_id is not null;
  end if;
end $$;

-- Ouverture du service pour une commune (crée la ligne et le menu par défaut) : appelée par l'éditeur
create or replace function public.assistant_provisionner(p_commune uuid, p_quota int default 2000, p_quota_notifications int default 500)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not exists (select 1 from public.communes where id = p_commune) then
    raise exception 'commune introuvable';
  end if;
  insert into public.assistant_configs (commune_id, autorise_editeur, quota_quotidien, quota_notifications)
  values (p_commune, true, p_quota, p_quota_notifications)
  on conflict (commune_id) do update
    set autorise_editeur = true,
        quota_quotidien = excluded.quota_quotidien,
        quota_notifications = excluded.quota_notifications;
end $$;

-- Fermeture du service (impayé, fin de contrat) : coupe l'assistant et les alertes, conserve les données
create or replace function public.assistant_revoquer(p_commune uuid)
returns void
language sql
security definer
set search_path = public
as $$
  update public.assistant_configs
    set autorise_editeur = false, actif = false, notifications_actives = false
  where commune_id = p_commune;
$$;

revoke all on function public.assistant_provisionner(uuid, int, int) from public, anon, authenticated;
revoke all on function public.assistant_revoquer(uuid) from public, anon, authenticated;
grant execute on function public.assistant_provisionner(uuid, int, int) to service_role;
grant execute on function public.assistant_revoquer(uuid) to service_role;

-- ---------------------------------------------------------------------
-- 2. RLS : (select fonction()) est évalué une fois par requête (InitPlan), pas une fois par ligne
-- ---------------------------------------------------------------------
drop policy if exists assistant_configs_select on public.assistant_configs;
create policy assistant_configs_select on public.assistant_configs
  for select to authenticated using (commune_id = (select public.assistant_current_commune_id()));

drop policy if exists assistant_configs_update on public.assistant_configs;
create policy assistant_configs_update on public.assistant_configs
  for update to authenticated
  using (commune_id = (select public.assistant_current_commune_id()) and (select public.assistant_can_manage()))
  with check (commune_id = (select public.assistant_current_commune_id()) and (select public.assistant_can_manage()));

drop policy if exists assistant_menu_items_select on public.assistant_menu_items;
create policy assistant_menu_items_select on public.assistant_menu_items
  for select to authenticated using (commune_id = (select public.assistant_current_commune_id()));

drop policy if exists assistant_menu_items_insert on public.assistant_menu_items;
create policy assistant_menu_items_insert on public.assistant_menu_items
  for insert to authenticated
  with check (commune_id = (select public.assistant_current_commune_id()) and (select public.assistant_can_manage()));

drop policy if exists assistant_menu_items_update on public.assistant_menu_items;
create policy assistant_menu_items_update on public.assistant_menu_items
  for update to authenticated
  using (commune_id = (select public.assistant_current_commune_id()) and (select public.assistant_can_manage()))
  with check (commune_id = (select public.assistant_current_commune_id()) and (select public.assistant_can_manage()));

drop policy if exists assistant_menu_items_delete on public.assistant_menu_items;
create policy assistant_menu_items_delete on public.assistant_menu_items
  for delete to authenticated
  using (commune_id = (select public.assistant_current_commune_id()) and (select public.assistant_can_manage()));

drop policy if exists assistant_erreurs_select on public.assistant_erreurs;
create policy assistant_erreurs_select on public.assistant_erreurs
  for select to authenticated
  using (commune_id = (select public.assistant_current_commune_id()) and (select public.assistant_can_manage()));

drop policy if exists assistant_handoffs_select on public.assistant_handoffs;
create policy assistant_handoffs_select on public.assistant_handoffs
  for select to authenticated
  using (commune_id = (select public.assistant_current_commune_id()) and (select public.assistant_can_agent()));

drop policy if exists assistant_handoff_messages_select on public.assistant_handoff_messages;
create policy assistant_handoff_messages_select on public.assistant_handoff_messages
  for select to authenticated
  using (commune_id = (select public.assistant_current_commune_id()) and (select public.assistant_can_agent()));

-- ---------------------------------------------------------------------
-- 3. Contraintes de contenu (limites WhatsApp : corps de message interactif 1024 caractères, id de ligne 200)
--    NOT VALID : appliquées aux nouvelles écritures sans bloquer la migration sur d'éventuelles données anciennes ;
--    la validation est tentée ensuite (un NOTICE indique les contraintes à corriger à la main).
-- ---------------------------------------------------------------------
do $$
declare
  r record;
begin
  for r in
    select * from (values
      ('assistant_configs',    'assistant_configs_nom_len',       'char_length(nom_assistant) between 1 and 60'),
      ('assistant_configs',    'assistant_configs_accueil_len',   'char_length(message_accueil) between 1 and 1000'),
      ('assistant_configs',    'assistant_configs_fallback_len',  'char_length(message_fallback) between 1 and 1000'),
      ('assistant_configs',    'assistant_configs_horaires_len',  'horaires is null or char_length(horaires) <= 1000'),
      ('assistant_configs',    'assistant_configs_tel_len',       'contact_tel is null or char_length(contact_tel) <= 30'),
      ('assistant_configs',    'assistant_configs_langue_fmt',    $c$langue ~ '^[a-z]{2}(-[A-Z]{2})?$'$c$),
      ('assistant_menu_items', 'assistant_menu_items_code_fmt',   $c$code ~ '^[0-9]+(\.[0-9]+)*$' and char_length(code) <= 20$c$),
      ('assistant_menu_items', 'assistant_menu_items_parent_fmt', $c$parent_code is null or (parent_code ~ '^[0-9]+(\.[0-9]+)*$' and char_length(parent_code) <= 20)$c$),
      ('assistant_menu_items', 'assistant_menu_items_reponse_len','reponse is null or char_length(reponse) <= 1000'),
      ('assistant_menu_items', 'assistant_menu_items_reponse_req',$c$action <> 'REPONSE' or (reponse is not null and char_length(btrim(reponse)) > 0)$c$)
    ) as t(tbl, nom, expr)
  loop
    if not exists (
      select 1 from pg_constraint
      where conname = r.nom and conrelid = format('public.%I', r.tbl)::regclass
    ) then
      execute format('alter table public.%I add constraint %I check (%s) not valid', r.tbl, r.nom, r.expr);
    end if;
    begin
      execute format('alter table public.%I validate constraint %I', r.tbl, r.nom);
    exception when others then
      raise notice 'contrainte % non validée sur les données existantes (%) : corriger les lignes puis rejouer', r.nom, sqlerrm;
    end;
  end loop;
end $$;

-- Garde-fous du menu : 10 lignes par liste WhatsApp (9 dans un sous-menu : une ligne est réservée à « Retour »),
-- et un parent doit exister et être de type MENU. Sans cela le webhook tronque la liste en silence.
create or replace function public.assistant_menu_garde_fous()
returns trigger
language plpgsql
set search_path = public
as $$
declare
  v_max int;
  v_nb int;
begin
  if new.parent_code is not null
     and not exists (
       select 1 from public.assistant_menu_items p
       where p.commune_id = new.commune_id and p.code = new.parent_code and p.action = 'MENU'
     ) then
    raise exception 'parent_menu_invalide' using errcode = '23514';
  end if;

  if new.actif then
    v_max := case when new.parent_code is null then 10 else 9 end;
    select count(*) into v_nb
    from public.assistant_menu_items m
    where m.commune_id = new.commune_id
      and m.actif
      and m.parent_code is not distinct from new.parent_code
      and m.id <> new.id;
    if v_nb >= v_max then
      raise exception 'menu_niveau_complet' using errcode = '23514';
    end if;
  end if;
  return new;
end $$;

drop trigger if exists trg_assistant_menu_garde_fous on public.assistant_menu_items;
create trigger trg_assistant_menu_garde_fous
  before insert or update of actif, parent_code, code, action on public.assistant_menu_items
  for each row execute function public.assistant_menu_garde_fous();

revoke execute on function public.assistant_menu_garde_fous() from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- 4. Index manquants
--    - les suppressions en cascade / SET NULL parcouraient les tables enfants en entier
--    - la purge quotidienne filtre sur created_at seul
-- ---------------------------------------------------------------------
create index if not exists idx_assistant_messages_conversation on public.assistant_messages (conversation_id) where conversation_id is not null;
create index if not exists idx_assistant_messages_created on public.assistant_messages (created_at);
create index if not exists idx_assistant_erreurs_created on public.assistant_erreurs (created_at);
create index if not exists idx_assistant_notifications_contact on public.assistant_notifications (contact_id);
create index if not exists idx_assistant_notifications_created on public.assistant_notifications (created_at);
create index if not exists idx_assistant_handoffs_agent on public.assistant_handoffs (agent_id) where agent_id is not null;
create index if not exists idx_assistant_handoff_messages_commune on public.assistant_handoff_messages (commune_id);

-- ---------------------------------------------------------------------
-- 5. Traçabilité
-- ---------------------------------------------------------------------
-- 5a. Agent auteur de chaque réponse (service public : savoir qui a écrit au citoyen)
alter table public.assistant_handoff_messages
  add column if not exists agent_id uuid references auth.users (id) on delete set null;
create index if not exists idx_assistant_handoff_messages_agent on public.assistant_handoff_messages (agent_id) where agent_id is not null;

-- 5b. Journal d'audit des modifications de configuration et de menu (noms des colonnes modifiées, jamais les valeurs)
create table if not exists public.assistant_audit (
  id bigint generated always as identity primary key,
  commune_id uuid not null references public.communes (id) on delete cascade,
  acteur uuid,                                  -- auth.uid() ; null = action serveur (Edge Function, éditeur)
  objet text not null check (objet in ('config', 'menu')),
  operation text not null check (operation in ('INSERT', 'UPDATE', 'DELETE')),
  detail jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);
create index if not exists idx_assistant_audit_commune on public.assistant_audit (commune_id, created_at desc);

alter table public.assistant_audit enable row level security;

drop policy if exists assistant_audit_select on public.assistant_audit;
create policy assistant_audit_select on public.assistant_audit
  for select to authenticated
  using (commune_id = (select public.assistant_current_commune_id()) and (select public.assistant_can_manage()));

revoke all on public.assistant_audit from anon, authenticated;
grant select on public.assistant_audit to authenticated;
revoke truncate, references, trigger on public.assistant_audit from anon, authenticated;

create or replace function public.assistant_audit_trigger()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_objet text := case tg_table_name when 'assistant_configs' then 'config' else 'menu' end;
  v_commune uuid := case when tg_op = 'DELETE' then old.commune_id else new.commune_id end;
  v_detail jsonb := '{}'::jsonb;
begin
  if tg_op = 'UPDATE' then
    select coalesce(jsonb_agg(k.key order by k.key), '[]'::jsonb) into v_detail
    from jsonb_each(to_jsonb(new)) k
    where k.value is distinct from (to_jsonb(old) -> k.key) and k.key <> 'updated_at';
    v_detail := jsonb_build_object('colonnes', v_detail);
    if v_objet = 'menu' then v_detail := v_detail || jsonb_build_object('code', new.code); end if;
    if (v_detail -> 'colonnes') = '[]'::jsonb then return null; end if; -- rien de modifié (seulement updated_at)
  elsif tg_op = 'INSERT' and v_objet = 'menu' then
    v_detail := jsonb_build_object('code', new.code, 'action', new.action);
  elsif tg_op = 'DELETE' and v_objet = 'menu' then
    v_detail := jsonb_build_object('code', old.code, 'action', old.action);
  end if;

  insert into public.assistant_audit (commune_id, acteur, objet, operation, detail)
  values (v_commune, auth.uid(), v_objet, tg_op, v_detail);
  return null; -- déclencheur AFTER : la valeur de retour est ignorée
end $$;

revoke execute on function public.assistant_audit_trigger() from public, anon, authenticated;

drop trigger if exists trg_assistant_configs_audit on public.assistant_configs;
create trigger trg_assistant_configs_audit
  after insert or update on public.assistant_configs
  for each row execute function public.assistant_audit_trigger();

drop trigger if exists trg_assistant_menu_audit on public.assistant_menu_items;
create trigger trg_assistant_menu_audit
  after insert or update or delete on public.assistant_menu_items
  for each row execute function public.assistant_audit_trigger();

-- ---------------------------------------------------------------------
-- 6. Purge : version du lot 6 + audit conservé 12 mois
-- ---------------------------------------------------------------------
create or replace function public.assistant_purge_expired()
returns void
language sql
security definer
set search_path = public
as $$
  delete from public.assistant_rate_limits where fenetre < now() - interval '2 days';
  delete from public.assistant_conversations where expire_at < now() - interval '7 days';
  delete from public.assistant_messages where created_at < now() - interval '90 days';
  delete from public.assistant_erreurs where created_at < now() - interval '30 days';
  update public.assistant_notifications set statut = 'annule', erreur_code = 'expire'
    where statut = 'en_attente' and created_at < now() - interval '7 days';
  delete from public.assistant_notifications
    where created_at < now() - interval '30 days' and statut in ('envoye', 'echec', 'annule');
  delete from public.assistant_abonnements where created_at < now() - interval '12 months';
  delete from public.assistant_contacts
    where consentement = 'retire' and retire_le < now() - interval '12 months';
  delete from public.assistant_contacts c
    where c.consentement = 'accepte' and c.updated_at < now() - interval '12 months'
      and not exists (select 1 from public.assistant_abonnements a where a.contact_id = c.id);
  update public.assistant_handoffs set statut = 'clos', closed_at = now(), msisdn_chiffre = null
    where statut <> 'clos' and created_at < now() - interval '7 days';
  delete from public.assistant_handoffs where statut = 'clos' and closed_at < now() - interval '30 days';
  delete from public.assistant_audit where created_at < now() - interval '12 months';
$$;

revoke all on function public.assistant_purge_expired() from public, anon, authenticated;
grant execute on function public.assistant_purge_expired() to service_role;

-- ---------------------------------------------------------------------
-- 7. Suivi de demande filtré par commune (remplace l'appel direct à suivi_public par l'assistant)
--    Même logique que suivi_public (format FIM-AAAA-NNNNNN, 9 derniers chiffres hachés, jetons de suivi, limiteur,
--    temporisation en cas d'échec) mais restreinte à la commune de l'assistant : l'assistant de la commune A
--    ne répond jamais pour une demande de la commune B. Réponse identique pour inconnue / autre commune / autre numéro.
-- ---------------------------------------------------------------------
create or replace function public.assistant_suivi(p_commune uuid, p_num text, p_tel text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  n text := upper(btrim(coalesce(p_num, '')));
  digits text := regexp_replace(coalesce(p_tel, ''), '\D', '', 'g');
  h text;
  v record;
  msg text;
begin
  if p_commune is null or n !~ '^FIM-[0-9]{4}-[0-9]{6}$' or char_length(digits) < 9 or char_length(digits) > 15 then
    perform pg_sleep(0.5);
    return null;
  end if;
  perform private.limiter('assistant_suivi:num:' || n, 30, interval '1 hour');
  h := encode(extensions.digest(convert_to(right(digits, 9), 'UTF8'), 'sha256'), 'hex');
  perform private.limiter('assistant_suivi:tel:' || h, 60, interval '1 hour');

  select s.statut, s.reponse, s.presence_requise, s.lieu_retrait, s.montant_du
    into v
  from public.v_suivi_public s
  join public.demandes d on d.num_suivi = s.num_suivi
  where s.num_suivi = n
    and d.commune_id = p_commune
    and (
      encode(extensions.digest(convert_to(right(regexp_replace(coalesce(d.telephone, ''), '\D', '', 'g'), 9), 'UTF8'), 'sha256'), 'hex') = h
      or exists (select 1 from public.suivi_tokens t where t.demande_id = d.id and t.telephone_hash = h and t.expires_at > now())
    )
  limit 1;

  if not found then
    perform pg_sleep(0.5);
    return null;
  end if;

  msg := 'Demande ' || n || ' : ' || coalesce(v.statut, 'statut inconnu') || '.';
  if coalesce(btrim(v.reponse), '') <> '' then msg := msg || E'\n' || left(btrim(v.reponse), 500); end if;
  if coalesce(v.presence_requise, false) then msg := msg || E'\nVotre présence est requise.'; end if;
  if coalesce(btrim(v.lieu_retrait), '') <> '' then msg := msg || E'\nRetrait : ' || btrim(v.lieu_retrait) || '.'; end if;
  if coalesce(v.montant_du, 0) > 0 then msg := msg || E'\nMontant dû : ' || v.montant_du::text || ' FCFA.'; end if;
  return jsonb_build_object('message', left(msg, 900));
end $$;

revoke all on function public.assistant_suivi(uuid, text, text) from public, anon, authenticated;
grant execute on function public.assistant_suivi(uuid, text, text) to service_role;
