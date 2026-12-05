-- Assistant virtuel, lot 11 : prise de rendez-vous depuis WhatsApp.
-- Les RPC citoyennes existantes (creer_rdv, annuler_rdv, mes_rdvs) exigent une session citoyen (auth.uid()) que WhatsApp n'a pas :
-- on ajoute des RPC réservées au serveur (service_role), qui reprennent les mêmes contrôles (commune ouverte, fenêtre de dates, créneau du
-- planning, créneau libre, limite de demandes en attente) et rattachent la demande au numéro WhatsApp vérifié par Meta.
-- Aucune table modifiée, sauf l'ajout de l'action de menu « RDV ». Idempotent. Retour arrière : drop function ... ; remettre l'ancienne contrainte.
begin;

-- 1. Action de menu « RDV » (la contrainte existante est retrouvée par sa définition, son nom pouvant varier)
do $$
declare c text;
begin
  select conname into c from pg_constraint
   where conrelid = 'public.assistant_menu_items'::regclass and contype = 'c' and pg_get_constraintdef(oid) ilike '%HORAIRES%' and pg_get_constraintdef(oid) ilike '%action%';
  if c is not null then execute format('alter table public.assistant_menu_items drop constraint %I', c); end if;
  if not exists (select 1 from pg_constraint where conrelid = 'public.assistant_menu_items'::regclass and conname = 'assistant_menu_items_action_check') then
    alter table public.assistant_menu_items add constraint assistant_menu_items_action_check
      check (action in ('MENU', 'REPONSE', 'SUIVI_DEMANDE', 'HORAIRES', 'CONTACT', 'TARIFS', 'HUMAIN', 'NOTIFICATIONS', 'RDV'));
  end if;
end $$;

-- 2. Jours où au moins un créneau est libre (21 prochains jours, 7 au plus)
create or replace function public.assistant_rdv_dates(p_commune uuid, p_service text)
returns table(jour date)
language sql stable security definer set search_path = '' as $$
  select d::date
    from generate_series(current_date + 1, current_date + 21, interval '1 day') d
   where p_service in ('secretariat', 'maire', 'etat_civil', 'technique', 'finances')
     and exists (select 1 from public.communes c where c.id = p_commune and c.statut in ('essai', 'actif'))
     and exists (
       select 1 from public.rdv_slots(p_commune, d::date) s
        where not exists (
          select 1 from public.rdv_demandes r
           where r.commune_id = p_commune and r.service = p_service and r.statut = 'confirmee'
             and r.date_confirmee = d::date and r.heure_confirmee = s.heure))
   order by 1
   limit 7
$$;

-- 3. Créneaux libres d'un jour (9 au plus : une liste WhatsApp a 10 lignes, une est réservée au retour)
create or replace function public.assistant_rdv_heures(p_commune uuid, p_service text, p_date date)
returns table(heure time)
language sql stable security definer set search_path = '' as $$
  select s.heure
    from public.rdv_slots(p_commune, p_date) s
   where p_service in ('secretariat', 'maire', 'etat_civil', 'technique', 'finances')
     and exists (select 1 from public.communes c where c.id = p_commune and c.statut in ('essai', 'actif'))
     and p_date > current_date and p_date <= current_date + 90
     and not exists (
       select 1 from public.rdv_demandes r
        where r.commune_id = p_commune and r.service = p_service and r.statut = 'confirmee'
          and r.date_confirmee = p_date and r.heure_confirmee = s.heure)
   order by s.heure
   limit 9
$$;

-- 4. Création de la demande. Retourne le numéro, ou lève : commune, date, creneau, limite, planning, nom, motif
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
  if exists (select 1 from public.rdv_demandes r where r.commune_id = p_commune and r.service = p_service and r.statut = 'confirmee'
              and r.date_confirmee = p_date and r.heure_confirmee = p_heure) then raise exception 'creneau'; end if;
  -- Même limite que le portail citoyen : 3 demandes en attente, ici par numéro de téléphone
  if (select count(*) from public.rdv_demandes r
       where r.commune_id = p_commune and r.statut = 'demandee'
         and right(regexp_replace(coalesce(r.contact, ''), '\D', '', 'g'), 9) = tel) >= 3 then raise exception 'limite'; end if;
  n := 'RDV-' || upper(replace(gen_random_uuid()::text, '-', ''));
  insert into public.rdv_demandes (commune_id, citoyen_id, numero, service, nom, contact, motif, date_souhaitee, heure_souhaitee)
  values (p_commune, null, n, p_service, btrim(p_nom), tel, btrim(p_motif), p_date, p_heure);
  return n;
end $$;

-- 5. Rendez-vous à venir d'un numéro (3 au plus), et annulation limitée aux rendez-vous de ce numéro
create or replace function public.assistant_rdv_liste(p_commune uuid, p_contact text)
returns table(numero text, service text, jour date, heure time, statut text)
language sql stable security definer set search_path = '' as $$
  select r.numero, r.service, coalesce(r.date_confirmee, r.date_souhaitee), coalesce(r.heure_confirmee, r.heure_souhaitee), r.statut
    from public.rdv_demandes r
   where r.commune_id = p_commune and r.statut in ('demandee', 'confirmee')
     and coalesce(r.date_confirmee, r.date_souhaitee) >= current_date
     and char_length(right(regexp_replace(coalesce(p_contact, ''), '\D', '', 'g'), 9)) = 9
     and right(regexp_replace(coalesce(r.contact, ''), '\D', '', 'g'), 9) = right(regexp_replace(coalesce(p_contact, ''), '\D', '', 'g'), 9)
   order by 3, 4
   limit 3
$$;

create or replace function public.assistant_rdv_annuler(p_commune uuid, p_numero text, p_contact text)
returns boolean
language plpgsql security definer set search_path = '' as $$
declare r record; tel text := right(regexp_replace(coalesce(p_contact, ''), '\D', '', 'g'), 9);
begin
  if char_length(tel) < 9 then return false; end if;
  select x.id, x.commune_id, x.numero, x.nom, x.service into r
    from public.rdv_demandes x
   where x.commune_id = p_commune and x.numero = upper(btrim(p_numero)) and x.statut in ('demandee', 'confirmee')
     and coalesce(x.date_confirmee, x.date_souhaitee) >= current_date
     and right(regexp_replace(coalesce(x.contact, ''), '\D', '', 'g'), 9) = tel
   for update of x;
  if r.id is null then return false; end if;
  update public.rdv_demandes set statut = 'annulee', annule_le = now() where id = r.id;
  begin
    insert into public.notifications (user_id, commune_id, titre, corps)
    select p.id, r.commune_id, 'Rendez-vous annulé ' || r.numero, r.nom || ' a annulé son rendez-vous (' || r.service || ').'
      from public.profiles p where p.commune_id = r.commune_id and p.role in ('maire', 'cabinet', 'secretariat');
  exception when others then null;
  end;
  return true;
end $$;

-- Serveur seulement
do $$
declare f text;
begin
  foreach f in array array[
    'assistant_rdv_dates(uuid,text)', 'assistant_rdv_heures(uuid,text,date)',
    'assistant_rdv_creer(uuid,text,text,text,text,date,time)', 'assistant_rdv_liste(uuid,text)', 'assistant_rdv_annuler(uuid,text,text)'
  ] loop
    execute format('revoke all on function public.%s from public, anon, authenticated', f);
    execute format('grant execute on function public.%s to service_role', f);
  end loop;
end $$;

commit;
