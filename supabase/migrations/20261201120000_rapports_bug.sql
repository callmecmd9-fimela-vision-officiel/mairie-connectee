-- Rapports de bug : erreurs automatiques de l'application + signalements des agents.
-- Écriture uniquement par l'Edge Function signaler-bug (service_role). Aucune policy, aucun droit pour anon / authenticated.
-- Par construction : ni adresse IP (la clé de limitation est une empreinte tronquée calculée par la fonction), ni identifiant d'utilisateur.
-- Le champ « contact » est facultatif (saisi volontairement par un agent). Conservation conseillée : 90 jours (private.purger_rapports_bug, non planifiée ici).
-- Idempotent. Retour arrière : drop function public.rapport_bug_enregistrer(text,text,text,text,text,text,jsonb,text,text); drop function public.rapport_bug_marquer(bigint,boolean); drop function private.purger_rapports_bug(); drop table public.rapports_bug;
begin;

create table if not exists public.rapports_bug (
  id            bigint generated always as identity primary key,
  created_at    timestamptz not null default now(),
  derniere_vue  timestamptz not null default now(),
  nb            integer     not null default 1,
  source        text        not null check (source in ('auto', 'agent')),
  app           text        not null check (app in ('citoyen', 'mairie', 'saas')),
  page          text,
  message       text        not null,
  stack         text,
  contexte      jsonb       not null default '{}'::jsonb,
  contact       text,
  user_agent    text,
  empreinte     text        not null,
  email_envoye  boolean     not null default false
);
create index if not exists rapports_bug_empreinte_idx on public.rapports_bug (empreinte, derniere_vue desc);
create index if not exists rapports_bug_created_idx on public.rapports_bug (created_at desc);
alter table public.rapports_bug enable row level security;
revoke all on public.rapports_bug from public, anon, authenticated;

-- Enregistre un rapport. Limitation par appelant (20 rapports / 10 min) ; une erreur automatique identique
-- (même empreinte) vue dans l'heure incrémente le compteur sans nouvel e-mail ; plafond global de 30 e-mails / heure.
create or replace function public.rapport_bug_enregistrer(
  p_cle text, p_source text, p_app text, p_page text, p_message text,
  p_stack text, p_contexte jsonb, p_contact text, p_ua text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_msg      text    := left(btrim(coalesce(p_message, '')), 1000);
  v_emp      text;
  v_id       bigint;
  v_envoyer  boolean := true;
begin
  if p_source not in ('auto', 'agent') or p_app not in ('citoyen', 'mairie', 'saas') or v_msg = '' then
    raise exception 'Paramètres invalides' using errcode = '22023';
  end if;
  perform private.limiter('bug:' || coalesce(nullif(left(p_cle, 64), ''), 'inconnu'), 20, interval '10 minutes');
  if p_source = 'auto' then
    v_emp := md5(p_app || '|' || left(v_msg, 200) || '|' || left(coalesce(p_stack, ''), 200));
    update public.rapports_bug
       set nb = nb + 1, derniere_vue = now()
     where empreinte = v_emp and source = 'auto' and derniere_vue > now() - interval '1 hour'
    returning id into v_id;
    if found then
      return jsonb_build_object('id', v_id, 'envoyer', false);
    end if;
  else
    v_emp := md5(random()::text || clock_timestamp()::text);
  end if;
  begin
    perform private.limiter('bug:courriel', 30, interval '1 hour');
  exception when sqlstate '54000' then
    v_envoyer := false;
  end;
  insert into public.rapports_bug (source, app, page, message, stack, contexte, contact, user_agent, empreinte)
  values (p_source, p_app, left(p_page, 200), v_msg, left(p_stack, 3000),
          coalesce(p_contexte, '{}'::jsonb), left(nullif(btrim(coalesce(p_contact, '')), ''), 200), left(p_ua, 300), v_emp)
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'envoyer', v_envoyer);
end $$;

create or replace function public.rapport_bug_marquer(p_id bigint, p_envoye boolean)
returns void language sql security definer set search_path = '' as $$
  update public.rapports_bug set email_envoye = coalesce(p_envoye, false) where id = p_id;
$$;

-- Purge des rapports de plus de 90 jours (à planifier après accord, comme les autres purges).
create or replace function private.purger_rapports_bug() returns bigint
language plpgsql security definer set search_path = '' as $$
declare n bigint;
begin
  delete from public.rapports_bug where created_at < now() - interval '90 days';
  get diagnostics n = row_count;
  return n;
end $$;

revoke all on function public.rapport_bug_enregistrer(text, text, text, text, text, text, jsonb, text, text) from public, anon, authenticated;
revoke all on function public.rapport_bug_marquer(bigint, boolean) from public, anon, authenticated;
revoke all on function private.purger_rapports_bug() from public, anon, authenticated;
grant execute on function public.rapport_bug_enregistrer(text, text, text, text, text, text, jsonb, text, text) to service_role;
grant execute on function public.rapport_bug_marquer(bigint, boolean) to service_role;
commit;
