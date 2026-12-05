-- Assistant virtuel : revue d'idempotence n°2 (appliquée sur Supabase le 5 déc. 2026)

-- 1. Régression : la migration assistant_rdv (appliquée hors de ce dépôt) avait retiré l'action NOTIFICATIONS
--    (alertes de suivi) de la contrainte. La contrainte devient l'union de toutes les actions connues ; rejouable.
do $$
declare c text;
begin
  for c in
    select conname from pg_constraint
    where conrelid = 'public.assistant_menu_items'::regclass and contype = 'c'
      and pg_get_constraintdef(oid) ilike '%action%' and pg_get_constraintdef(oid) ilike '%HORAIRES%'
  loop
    execute format('alter table public.assistant_menu_items drop constraint %I', c);
  end loop;
  alter table public.assistant_menu_items add constraint assistant_menu_items_action_check
    check (action in ('MENU','REPONSE','SUIVI_DEMANDE','HORAIRES','CONTACT','TARIFS','HUMAIN','NOTIFICATIONS','RDV'));
end $$;

-- 2. set_token : deux appels simultanés ne créent plus deux secrets (verrou sur la ligne de configuration)
create or replace function public.assistant_set_token(p_commune uuid, p_token text)
returns void language plpgsql security definer set search_path = public, vault as $$
declare v_id uuid;
begin
  select token_secret_id into v_id from public.assistant_configs where commune_id = p_commune for update;
  if not found then raise exception 'config assistant introuvable'; end if;
  if v_id is null then
    v_id := vault.create_secret(p_token, 'assistant_wa_' || p_commune::text, 'Token WhatsApp de la commune');
    update public.assistant_configs set token_secret_id = v_id where commune_id = p_commune;
  else
    perform vault.update_secret(v_id, p_token);
  end if;
end $$;

-- 3. Prise de rendez-vous idempotente : une demande identique déjà en attente renvoie son numéro au lieu d'en créer une seconde
create or replace function public.assistant_rdv_creer(
  p_commune uuid, p_service text, p_nom text, p_contact text, p_motif text, p_date date, p_heure time)
returns text
language plpgsql security definer set search_path = '' as $$
declare
  n text;
  tel text := right(regexp_replace(coalesce(p_contact, ''), '\D', '', 'g'), 9);
begin
  if not exists (select 1 from public.communes c where c.id = p_commune and c.statut in ('essai', 'actif')) then raise exception 'commune'; end if;
  if p_service not in ('secretariat', 'maire', 'etat_civil', 'technique', 'finances') then raise exception 'service'; end if;
  if p_date is null or p_date <= current_date or p_date > current_date + 90 then raise exception 'date'; end if;
  if char_length(btrim(coalesce(p_nom, ''))) < 2 or char_length(btrim(p_nom)) > 120 then raise exception 'nom'; end if;
  if char_length(btrim(coalesce(p_motif, ''))) < 5 or char_length(btrim(p_motif)) > 500 then raise exception 'motif'; end if;
  if char_length(tel) < 9 then raise exception 'contact'; end if;
  if not exists (select 1 from public.rdv_planning where commune_id = p_commune and actif) then raise exception 'planning'; end if;
  if p_heure is null or not exists (select 1 from public.rdv_slots(p_commune, p_date) s where s.heure = p_heure) then raise exception 'creneau'; end if;

  -- Idempotence : verrou par (commune, service, numéro, créneau), puis reprise de la demande identique déjà en attente
  perform pg_advisory_xact_lock(hashtextextended(p_commune::text || ':' || p_service || ':' || tel || ':' || p_date::text || ':' || p_heure::text, 0));
  select r.numero into n from public.rdv_demandes r
   where r.commune_id = p_commune and r.service = p_service and r.statut = 'demandee'
     and r.date_souhaitee = p_date and r.heure_souhaitee = p_heure
     and right(regexp_replace(coalesce(r.contact, ''), '\D', '', 'g'), 9) = tel
   limit 1;
  if n is not null then return n; end if;

  if exists (select 1 from public.rdv_demandes r where r.commune_id = p_commune and r.service = p_service and r.statut = 'confirmee'
              and r.date_confirmee = p_date and r.heure_confirmee = p_heure) then raise exception 'creneau'; end if;
  if (select count(*) from public.rdv_demandes r
       where r.commune_id = p_commune and r.statut = 'demandee'
         and right(regexp_replace(coalesce(r.contact, ''), '\D', '', 'g'), 9) = tel) >= 3 then raise exception 'limite'; end if;
  n := 'RDV-' || upper(replace(gen_random_uuid()::text, '-', ''));
  insert into public.rdv_demandes (commune_id, citoyen_id, numero, service, nom, contact, motif, date_souhaitee, heure_souhaitee)
  values (p_commune, null, n, p_service, btrim(p_nom), tel, btrim(p_motif), p_date, p_heure);
  return n;
end $$;
