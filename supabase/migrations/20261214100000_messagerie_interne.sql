-- Messagerie interne de la commune : le maire écrit à un agent, à un groupe (tous, adjoints, un rôle, un service) ou à tous ; chaque agent répond au maire.
-- ADDITIF : on garde la table messages et ses politiques (lecture limitée à l'expéditeur et au destinataire). Un message de groupe = une ligne par destinataire
-- (accusé de lecture individuel, aucune ligne partagée). Les envois passent par la RPC messagerie_envoyer ; l'annuaire par messagerie_annuaire (nom, rôle, service seulement).
alter table public.messages add column if not exists groupe_id uuid;
alter table public.messages add column if not exists groupe_libelle text;
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'messages_groupe_libelle_len') then
    alter table public.messages add constraint messages_groupe_libelle_len check (groupe_libelle is null or char_length(groupe_libelle) <= 100);
  end if;
end $$;
create index if not exists messages_a_created_idx on public.messages (a, created_at desc);
create index if not exists messages_de_created_idx on public.messages (de, created_at desc);

-- L'insertion directe (ancienne messagerie maire/adjoint) ne peut pas fabriquer un message de groupe
drop policy if exists messages_envoi on public.messages;
create policy messages_envoi on public.messages for insert to authenticated
  with check (
    de = (select auth.uid()) and commune_id = (select private.my_commune())
    and groupe_id is null and groupe_libelle is null
    and (select private.my_role()) = any (array['adjoint','maire'])
    and ((a is null and (select private.my_role()) = 'maire') or (a is not null and (select private.dest_ok(messages.a))))
  );

-- Notification : lien « msg » pour un adjoint (ancienne vue), « messagerie » pour les autres
create or replace function private.notif_message() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.a is not null then
    insert into public.notifications(commune_id, user_id, titre, corps, lien)
    values (new.commune_id, new.a, case when new.groupe_id is not null then 'Message du maire' else 'Nouveau message' end, new.sujet,
            case when (select p.role from public.profiles p where p.id = new.a) = 'adjoint' then 'msg' else 'messagerie' end);
  else
    insert into public.notifications(commune_id, user_id, titre, corps, lien)
    select new.commune_id, x.user_id, 'Annonce du maire', new.sujet, 'msg' from public.adjoints x where x.commune_id = new.commune_id and x.actif and x.user_id is not null;
  end if;
  return null;
end $$;

create or replace function private.messagerie_roles() returns text[] language sql immutable set search_path = ''
as $$ select array['adjoint','cabinet','secretariat','finances','rh','etat_civil','technique','agent','admin_mairie','conseiller','comptable'] $$;
revoke all on function private.messagerie_roles() from public, anon;
grant execute on function private.messagerie_roles() to authenticated;

-- Annuaire : le maire (et l'admin de la mairie) voit les agents de SA commune ; les autres agents ne voient que le maire. Jamais de téléphone ni d'e-mail.
create or replace function public.messagerie_annuaire() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_c uuid := (select private.my_commune()); v_r text := (select private.my_role());
begin
  if (select auth.uid()) is null or coalesce(((select auth.jwt()) ->> 'is_anonymous')::boolean, false) then raise exception 'Accès refusé.' using errcode = '42501'; end if;
  if v_c is null or not (select private.hors_maintenance()) or (v_r <> 'maire' and v_r <> all (private.messagerie_roles())) then raise exception 'Accès refusé.' using errcode = '42501'; end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object('id', p.id, 'nom', coalesce(nullif(btrim(p.nom), ''), 'Sans nom'), 'role', p.role, 'service', p.service) order by (p.role = 'maire') desc, p.nom, p.id)
      from public.profiles p
     where p.commune_id = v_c and coalesce(p.actif, true) and p.id <> (select auth.uid())
       and ((v_r in ('maire', 'admin_mairie') and p.role = any (private.messagerie_roles() || array['maire'])) or (v_r not in ('maire', 'admin_mairie') and p.role = 'maire'))
  ), '[]'::jsonb);
end $$;
revoke all on function public.messagerie_annuaire() from public, anon;
grant execute on function public.messagerie_annuaire() to authenticated;

-- Envoi : p_dest (un destinataire) OU p_groupe ('tous', 'adjoints', 'role:<rôle>', 'service:<nom>'). Retourne le nombre de destinataires.
-- Le maire écrit à tous les agents de sa commune ; tout autre agent n'écrit qu'au maire de sa commune (jamais de groupe).
create or replace function public.messagerie_envoyer(p_dest uuid, p_groupe text, p_sujet text, p_corps text) returns integer
language plpgsql security definer set search_path = '' as $$
declare
  v_u uuid := (select auth.uid()); v_c uuid := (select private.my_commune()); v_r text := (select private.my_role());
  v_su text := btrim(coalesce(p_sujet, '')); v_co text := btrim(coalesce(p_corps, ''));
  v_gid uuid := gen_random_uuid(); v_lib text; v_ids uuid[]; v_n integer; v_g text := nullif(btrim(coalesce(p_groupe, '')), '');
begin
  if v_u is null or coalesce(((select auth.jwt()) ->> 'is_anonymous')::boolean, false) then raise exception 'Accès refusé.' using errcode = '42501'; end if;
  if v_c is null or not (select private.hors_maintenance()) or (v_r <> 'maire' and v_r <> all (private.messagerie_roles())) then raise exception 'Accès refusé.' using errcode = '42501'; end if;
  if char_length(v_su) not between 1 and 200 then raise exception 'Le sujet est obligatoire (200 caractères au plus).'; end if;
  if char_length(v_co) not between 1 and 5000 then raise exception 'Le message est obligatoire (5000 caractères au plus).'; end if;
  if (p_dest is null) = (v_g is null) then raise exception 'Choisissez un destinataire ou un groupe.'; end if;
  perform private.limiter('messagerie:' || v_u::text, 40, interval '1 hour');

  if p_dest is not null then
    if p_dest = v_u then raise exception 'Vous ne pouvez pas vous écrire à vous-même.'; end if;
    select array_agg(p.id) into v_ids from public.profiles p
     where p.id = p_dest and p.commune_id = v_c and coalesce(p.actif, true)
       and ((v_r = 'maire' and p.role = any (private.messagerie_roles())) or (v_r <> 'maire' and p.role = 'maire'));
    v_gid := null;
  else
    if v_r <> 'maire' then raise exception 'Seul le maire peut écrire à un groupe.' using errcode = '42501'; end if;
    if v_g = 'tous' then
      v_lib := 'Tous les agents';
      select array_agg(p.id) into v_ids from public.profiles p where p.commune_id = v_c and coalesce(p.actif, true) and p.id <> v_u and p.role = any (private.messagerie_roles());
    elsif v_g = 'adjoints' then
      v_lib := 'Les adjoints';
      select array_agg(p.id) into v_ids from public.profiles p where p.commune_id = v_c and coalesce(p.actif, true) and p.id <> v_u and p.role = 'adjoint';
    elsif v_g like 'role:%' and substr(v_g, 6) = any (private.messagerie_roles()) then
      v_lib := 'Rôle : ' || substr(v_g, 6);
      select array_agg(p.id) into v_ids from public.profiles p where p.commune_id = v_c and coalesce(p.actif, true) and p.id <> v_u and p.role = substr(v_g, 6);
    elsif v_g like 'service:%' and char_length(btrim(substr(v_g, 9))) between 1 and 80 then
      v_lib := 'Service : ' || btrim(substr(v_g, 9));
      select array_agg(p.id) into v_ids from public.profiles p
       where p.commune_id = v_c and coalesce(p.actif, true) and p.id <> v_u and p.role = any (private.messagerie_roles()) and lower(btrim(coalesce(p.service, ''))) = lower(btrim(substr(v_g, 9)));
    else
      raise exception 'Groupe inconnu.';
    end if;
  end if;

  v_n := coalesce(cardinality(v_ids), 0);
  if v_n = 0 then raise exception 'Aucun destinataire pour cet envoi.'; end if;
  if v_n > 500 then raise exception 'Trop de destinataires (500 au plus).'; end if;
  insert into public.messages(commune_id, de, a, sujet, corps, groupe_id, groupe_libelle)
  select v_c, v_u, x, v_su, v_co, v_gid, case when v_gid is null then null else v_lib || ' (' || v_n || ')' end from unnest(v_ids) x;
  return v_n;
end $$;
revoke all on function public.messagerie_envoyer(uuid, text, text, text) from public, anon;
grant execute on function public.messagerie_envoyer(uuid, text, text, text) to authenticated;
