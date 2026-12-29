-- Parcours des rendez-vous. PROPOSÉ, non appliqué. Rejouable. À exécuter APRÈS 20261229_alertes_mairie.sql.
-- Visibilité par service, proposition d'une nouvelle date, réponse du citoyen, alertes.
begin;

alter table public.rdv_demandes drop constraint if exists rdv_demandes_statut_check;
alter table public.rdv_demandes add constraint rdv_demandes_statut_check
  check (statut in ('demandee','proposee','confirmee','refusee','annulee'));
alter table public.rdv_demandes drop constraint if exists rdv_prop;
alter table public.rdv_demandes add constraint rdv_prop
  check (statut <> 'proposee' or (date_confirmee is not null and heure_confirmee is not null));
alter table public.rdv_demandes add column if not exists nb_reports int not null default 0;

-- Qui voit un rendez-vous : les comptes actifs du service demandé (le cabinet pour le maire).
-- Si la commune n'a aucun compte actif pour ce service, le secrétariat et le maire, pour qu'aucune demande ne se perde.
create or replace function private.rdv_acces(p_commune uuid, p_service text, p_user uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.profiles p
    where p.id = p_user and p.commune_id = p_commune and coalesce(p.actif, false)
      and (p.role::text = p_service
        or (p_service = 'maire' and p.role::text = 'cabinet')
        or (p.role::text in ('secretariat','maire') and not exists (
              select 1 from public.profiles s where s.commune_id = p_commune and coalesce(s.actif, false)
                and (s.role::text = p_service or (p_service = 'maire' and s.role::text = 'cabinet'))))))
$$;
revoke all on function private.rdv_acces(uuid,text,uuid) from public, anon;
grant execute on function private.rdv_acces(uuid,text,uuid) to authenticated;

drop policy if exists rdvq_staff_sel on public.rdv_demandes;
drop policy if exists rdvq_staff_upd on public.rdv_demandes;
drop policy if exists rdvq_service_sel on public.rdv_demandes;
drop policy if exists rdvq_service_upd on public.rdv_demandes;
drop policy if exists rdv_service_sel on public.rdv_demandes;
create policy rdv_service_sel on public.rdv_demandes for select to authenticated
  using (private.rdv_acces(commune_id, service, (select auth.uid())));
drop policy if exists rdv_service_upd on public.rdv_demandes;
create policy rdv_service_upd on public.rdv_demandes for update to authenticated
  using (private.rdv_acces(commune_id, service, (select auth.uid())))
  with check (private.rdv_acces(commune_id, service, (select auth.uid())));
-- Garde-fou : aucune autre règle ne peut élargir la visibilité.
drop policy if exists rdv_service_limite on public.rdv_demandes;
create policy rdv_service_limite on public.rdv_demandes as restrictive for all to authenticated
  using (private.rdv_acces(commune_id, service, (select auth.uid())))
  with check (private.rdv_acces(commune_id, service, (select auth.uid())));

-- Actions de l'agent (écriture directe). Les RPC citoyennes s'exécutent sous un autre rôle et ne passent pas ici.
create or replace function private.rdv_garde() returns trigger language plpgsql set search_path = '' as $$
begin
  if current_user <> 'authenticated' then return new; end if;
  if old.statut not in ('demandee','proposee','confirmee') then raise exception 'Ce rendez-vous est terminé'; end if;
  if new.statut not in ('confirmee','proposee','refusee') then raise exception 'Action non autorisée'; end if;
  if new.statut = 'refusee' then return new; end if;
  if new.date_confirmee is null or new.heure_confirmee is null then raise exception 'Date et heure requises'; end if;
  if new.date_confirmee < current_date then raise exception 'La date ne peut pas être passée'; end if;
  if exists (select 1 from public.rdv_demandes r where r.id <> new.id and r.commune_id = new.commune_id
      and r.service = new.service and r.statut in ('confirmee','proposee')
      and r.date_confirmee = new.date_confirmee and r.heure_confirmee = new.heure_confirmee) then
    raise exception 'Créneau déjà pris pour ce service' using errcode = '23505';
  end if;
  if old.statut = 'confirmee' and new.date_confirmee = old.date_confirmee and new.heure_confirmee = old.heure_confirmee then
    new.statut := 'confirmee';
  elsif new.citoyen_id is not null and (new.date_confirmee <> new.date_souhaitee
      or (new.heure_souhaitee is not null and new.heure_confirmee <> new.heure_souhaitee)) then
    new.statut := 'proposee';  -- autre date que celle demandée : le citoyen doit répondre
  else
    new.statut := 'confirmee';
  end if;
  return new;
end $$;
revoke all on function private.rdv_garde() from public, anon, authenticated;
drop trigger if exists rdv_garde on public.rdv_demandes;
create trigger rdv_garde before update on public.rdv_demandes for each row execute function private.rdv_garde();

-- Réponse du citoyen, propriétaire du rendez-vous uniquement.
create or replace function public.repondre_rdv(p_commune text, p_numero text, p_action text,
  p_date date default null, p_heure time default null)
returns boolean language plpgsql security definer set search_path = '' as $$
declare r public.rdv_demandes; pl boolean;
begin
  if auth.uid() is null then return false; end if;
  select x.* into r from public.rdv_demandes x join public.communes c on c.id = x.commune_id
   where c.slug = p_commune and x.numero = upper(btrim(p_numero)) and x.citoyen_id = auth.uid()
     and x.statut in ('demandee','proposee','confirmee')
   for update of x;
  if r.id is null then return false; end if;
  if p_action = 'accepter' then
    if r.statut <> 'proposee' or r.date_confirmee < current_date then return false; end if;
    update public.rdv_demandes set statut = 'confirmee' where id = r.id;
    if r.service = 'maire' then
      begin
        insert into public.rdv(commune_id, jour, heure, titre)
        values (r.commune_id, r.date_confirmee, r.heure_confirmee, 'Audience : ' || r.nom);
      exception when others then null;
      end;
    end if;
    return true;
  elsif p_action = 'changer' then
    if r.nb_reports >= 3 then raise exception 'limite'; end if;
    if p_date is null or p_date <= current_date or p_date > current_date + 90 then raise exception 'date'; end if;
    select exists(select 1 from public.rdv_planning where commune_id = r.commune_id and actif) into pl;
    if pl and (p_heure is null
        or not exists (select 1 from public.rdv_slots(r.commune_id, p_date) s where s.heure = p_heure)
        or exists (select 1 from public.rdv_demandes o where o.id <> r.id and o.commune_id = r.commune_id
             and o.service = r.service and o.statut in ('confirmee','proposee')
             and o.date_confirmee = p_date and o.heure_confirmee = p_heure)) then
      raise exception 'creneau';
    end if;
    update public.rdv_demandes set statut = 'demandee', date_souhaitee = p_date, heure_souhaitee = p_heure,
      date_confirmee = null, heure_confirmee = null, reponse = null, nb_reports = r.nb_reports + 1
     where id = r.id;
    return true;
  end if;
  return false;
end $$;
revoke all on function public.repondre_rdv(text,text,text,date,time) from public, anon;
grant execute on function public.repondre_rdv(text,text,text,date,time) to authenticated;

-- Alertes du personnel : uniquement les comptes qui ont accès au rendez-vous, jamais l'auteur de l'action.
create or replace function private.alerte_rdv() returns trigger
language plpgsql security definer set search_path = '' as $$
declare t text;
begin
  if tg_op = 'INSERT' then t := 'Nouvelle demande de rendez-vous';
  elsif new.statut = 'annulee' and old.statut <> 'annulee' then t := 'Rendez-vous annulé par le citoyen';
  elsif old.statut = 'proposee' and new.statut = 'confirmee' and auth.uid() is not distinct from new.citoyen_id then
    t := 'Date proposée acceptée';
  elsif new.statut = 'demandee' and (old.statut <> 'demandee' or new.date_souhaitee <> old.date_souhaitee
      or new.heure_souhaitee is distinct from old.heure_souhaitee) then t := 'Nouvelle date demandée par le citoyen';
  else return null;
  end if;
  begin
    insert into public.notifications(commune_id, user_id, titre, corps, lien)
    select new.commune_id, p.id, t,
           to_char(coalesce(new.date_confirmee, new.date_souhaitee), 'DD/MM/YYYY'), 'rendezvous'
      from public.profiles p
     where p.commune_id = new.commune_id and p.id is distinct from auth.uid()
       and private.rdv_acces(new.commune_id, new.service, p.id);
  exception when others then null;  -- l'action du citoyen n'échoue jamais à cause de l'alerte
  end;
  return null;
end $$;
revoke all on function private.alerte_rdv() from public, anon, authenticated;
drop trigger if exists alerte_rdv on public.rdv_demandes;
create trigger alerte_rdv after insert or update on public.rdv_demandes for each row execute function private.alerte_rdv();

-- Alertes du citoyen.
create or replace function public.trg_notif_rdv() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.citoyen_id is not null and new.citoyen_id is distinct from auth.uid()
     and new.statut in ('proposee','confirmee','refusee')
     and (new.statut <> old.statut or new.date_confirmee is distinct from old.date_confirmee
          or new.heure_confirmee is distinct from old.heure_confirmee)
     and exists (select 1 from public.citoyens where user_id = new.citoyen_id) then
    insert into public.citoyen_notifications(user_id, commune_id, titre, corps)
    values (new.citoyen_id, new.commune_id, 'Rendez-vous ' || new.numero,
      case new.statut
        when 'refusee' then 'Le service ne peut pas vous recevoir. Consultez sa réponse.'
        when 'proposee' then 'Le service propose le ' || to_char(new.date_confirmee,'DD/MM/YYYY') || ' à '
             || to_char(new.heure_confirmee,'HH24:MI') || '. Acceptez, changez la date ou annulez.'
        else 'Votre rendez-vous est confirmé le ' || to_char(new.date_confirmee,'DD/MM/YYYY') || ' à '
             || to_char(new.heure_confirmee,'HH24:MI') || '.'
      end);
  end if;
  return new;
end $$;
revoke all on function public.trg_notif_rdv() from public, anon, authenticated;
drop trigger if exists notif_rdv on public.rdv_demandes;
create trigger notif_rdv after update on public.rdv_demandes for each row execute function public.trg_notif_rdv();


-- Demandes : alerte quand un dossier change de service, ou quand le citoyen le complète.
create or replace function private.alerte_demande_maj() returns trigger
language plpgsql security definer set search_path = '' as $$
declare a jsonb := to_jsonb(old); b jsonb := to_jsonb(new); t text; personnel boolean;
begin
  begin
    select exists (select 1 from public.profiles p where p.id = auth.uid() and p.role::text <> 'citoyen'
      and p.commune_id = new.commune_id) into personnel;
    if (b->>'service') is distinct from (a->>'service') and b->>'service' is not null then
      t := 'Demande orientée vers votre service';
    elsif not personnel and (b->'pieces' is distinct from a->'pieces'
        or (a->>'statut' = 'en_attente_pieces' and b->>'statut' is distinct from a->>'statut')) then
      t := 'Demande complétée par le citoyen';
    else return null;
    end if;
    insert into public.notifications(commune_id, user_id, titre, corps, lien)
    select new.commune_id, p.id, t, coalesce(b->>'num_suivi', b->>'numero', ''), 'demande:' || new.id
      from public.profiles p
     where p.commune_id = new.commune_id and coalesce(p.actif, false) and p.id is distinct from auth.uid()
       and (p.role::text = b->>'service' or p.role::text = 'secretariat');
  exception when others then null;
  end;
  return null;
end $$;
revoke all on function private.alerte_demande_maj() from public, anon, authenticated;
drop trigger if exists alerte_demande_maj on public.demandes;
create trigger alerte_demande_maj after update on public.demandes for each row execute function private.alerte_demande_maj();

-- Fonctions existantes : une date proposée compte comme un rendez-vous en cours ; l'alerte d'annulation est centralisée ci-dessus.
CREATE OR REPLACE FUNCTION public.annuler_rdv(p_commune text, p_numero text)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE r record;
BEGIN
  IF auth.uid() IS NULL THEN
    RETURN false;
  END IF;

  SELECT x.id, x.commune_id, x.numero, x.nom, x.service
    INTO r
  FROM public.rdv_demandes x
  JOIN public.communes c ON c.id = x.commune_id
  WHERE c.slug = p_commune
    AND x.numero = upper(trim(p_numero))
    AND x.citoyen_id = auth.uid()
    AND x.statut in ('demandee','proposee','confirmee')
    AND coalesce(x.date_confirmee, x.date_souhaitee) >= current_date
  FOR UPDATE OF x;

  IF r.id IS NULL THEN
    RETURN false;
  END IF;

  UPDATE public.rdv_demandes
  SET statut = 'annulee', annule_le = now()
  WHERE id = r.id;

  RETURN true;
END;
$function$;

create or replace function public.assistant_rdv_annuler(p_commune uuid, p_numero text, p_contact text)
returns boolean
language plpgsql security definer set search_path = '' as $$
declare r record; tel text := right(regexp_replace(coalesce(p_contact, ''), '\D', '', 'g'), 9);
begin
  if char_length(tel) < 9 then return false; end if;
  select x.id, x.commune_id, x.numero, x.nom, x.service into r
    from public.rdv_demandes x
   where x.commune_id = p_commune and x.numero = upper(btrim(p_numero)) and x.statut in ('demandee','proposee','confirmee')
     and coalesce(x.date_confirmee, x.date_souhaitee) >= current_date
     and right(regexp_replace(coalesce(x.contact, ''), '\D', '', 'g'), 9) = tel
   for update of x;
  if r.id is null then return false; end if;
  update public.rdv_demandes set statut = 'annulee', annule_le = now() where id = r.id;
  return true;
end $$;

create or replace function public.assistant_rdv_liste(p_commune uuid, p_contact text)
returns table(numero text, service text, jour date, heure time, statut text)
language sql stable security definer set search_path = '' as $$
  select r.numero, r.service, coalesce(r.date_confirmee, r.date_souhaitee), coalesce(r.heure_confirmee, r.heure_souhaitee), r.statut
    from public.rdv_demandes r
   where r.commune_id = p_commune and r.statut in ('demandee','proposee','confirmee')
     and coalesce(r.date_confirmee, r.date_souhaitee) >= current_date
     and char_length(right(regexp_replace(coalesce(p_contact, ''), '\D', '', 'g'), 9)) = 9
     and right(regexp_replace(coalesce(r.contact, ''), '\D', '', 'g'), 9) = right(regexp_replace(coalesce(p_contact, ''), '\D', '', 'g'), 9)
   order by 3, 4
   limit 3
$$;

CREATE OR REPLACE FUNCTION public.creneaux_rdv(p_commune text,p_service text,p_date date)
RETURNS TABLE(heure time without time zone)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$
  SELECT s.heure
  FROM public.communes c,
       LATERAL public.rdv_slots(c.id,p_date) s
  WHERE c.slug=p_commune
    AND c.statut IN ('essai','actif')
    AND p_date>current_date
    AND p_date<=current_date+90
    AND p_service IN ('secretariat','maire','etat_civil','technique','finances')
    AND NOT EXISTS(
      SELECT 1 FROM public.rdv_demandes r
      WHERE r.commune_id=c.id
        AND r.service=p_service
        AND r.statut in ('confirmee','proposee')
        AND r.date_confirmee=p_date
        AND r.heure_confirmee=s.heure
    )
  ORDER BY s.heure
$function$;

commit;
