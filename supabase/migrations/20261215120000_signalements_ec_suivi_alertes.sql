-- Signalements de naissances et décès : alerte du personnel, traçabilité et garde-fous (suite de 20261215110000). ADDITIF.
-- 1) Le personnel de l'état civil est notifié à chaque signalement (sans donnée personnelle dans la notification).
-- 2) Journal d'audit sur les deux tables (qui a créé / modifié quoi, quand).
-- 3) Un statut ne revient pas en arrière (seul le maire peut corriger) ; auteur et date du dernier changement de statut conservés.
-- 4) Le téléphone du contact est un numéro (chiffres, + espaces . - ( )), plus un texte libre.
alter table public.signalements_ec add column if not exists statut_maj_par uuid;
alter table public.signalements_ec add column if not exists statut_maj_le timestamptz;
alter table public.signalements_ec drop constraint if exists signalements_ec_contact_tel_format;
alter table public.signalements_ec add constraint signalements_ec_contact_tel_format check (contact_tel is null or contact_tel ~ '^[0-9+ ().-]{6,20}$') not valid;

create or replace function private.sigec_garde_statut() returns trigger
language plpgsql security definer set search_path = '' as $$
declare rk constant jsonb := '{"signale":0,"contacte":1,"declare":2,"classe":2}';
begin
  if new.statut is distinct from old.statut then
    if (rk ->> new.statut)::int < (rk ->> old.statut)::int and coalesce((select private.my_role())::text, '') <> 'maire' then
      raise exception 'Seul le maire peut revenir à un statut précédent.' using errcode = '42501';
    end if;
    new.statut_maj_par := (select auth.uid());
    new.statut_maj_le := now();
  end if;
  return new;
end $$;
revoke all on function private.sigec_garde_statut() from public, anon, authenticated;
drop trigger if exists sigec_garde_statut on public.signalements_ec;
create trigger sigec_garde_statut before update on public.signalements_ec for each row execute function private.sigec_garde_statut();

create or replace function private.sigec_notifier() returns trigger
language plpgsql security definer set search_path = '' as $$
declare rel record;
begin
  begin  -- une panne de notification ne doit jamais empêcher l'enregistrement du signalement
    select nom, localite into rel from public.relais_etat_civil where id = new.relais_id;
    insert into public.notifications(commune_id, user_id, titre, corps, lien)
    select new.commune_id, p.id, case when new.type = 'deces' then 'Décès signalé' else 'Naissance signalée' end,
           'Signalé par ' || coalesce(rel.nom, 'un relais') || ' (' || coalesce(rel.localite, '—') || ')', 'sigec'
      from public.profiles p
     where p.commune_id = new.commune_id and coalesce(p.actif, true) and p.role in ('etat_civil', 'secretariat', 'maire');
  exception when others then
    null;
  end;
  return null;
end $$;
revoke all on function private.sigec_notifier() from public, anon, authenticated;
drop trigger if exists sigec_notifier on public.signalements_ec;
create trigger sigec_notifier after insert on public.signalements_ec for each row execute function private.sigec_notifier();

drop trigger if exists audit_signalements_ec on public.signalements_ec;
create trigger audit_signalements_ec after insert or update or delete on public.signalements_ec for each row execute function private.audit();
drop trigger if exists audit_relais_etat_civil on public.relais_etat_civil;
create trigger audit_relais_etat_civil after insert or update or delete on public.relais_etat_civil for each row execute function private.audit();
