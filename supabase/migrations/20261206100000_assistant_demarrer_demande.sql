-- Lot 14 : démarrer une demande depuis WhatsApp. Additif, idempotent. Fonctions réservées au serveur (service_role).
-- Identité : aucune session citoyenne n'existe sur WhatsApp. La demande est rattachée au NUMÉRO WhatsApp (colonne telephone, 9 derniers chiffres) :
-- c'est la clé déjà utilisée par assistant_suivi pour prouver la propriété d'une demande. citoyen_id reste NULL, contact reste NULL
-- (aucun SMS automatique vers ce numéro ; les alertes passent par le consentement WhatsApp).
-- Retour arrière : drop function public.assistant_demarches_liste(uuid), public.assistant_demarche_info(uuid, uuid), public.assistant_demande_creer(uuid, uuid, text, text, text);
begin;
alter table public.assistant_menu_items drop constraint if exists assistant_menu_items_action_check;
alter table public.assistant_menu_items add constraint assistant_menu_items_action_check
  check (action in ('MENU', 'REPONSE', 'SUIVI_DEMANDE', 'HORAIRES', 'CONTACT', 'TARIFS', 'HUMAIN', 'NOTIFICATIONS', 'RDV', 'DEMANDE'));

create or replace function public.assistant_demarches_liste(p_commune uuid)
returns table (id uuid, titre text) language sql stable security definer set search_path = '' as $$
  select d.id, left(d.titre, 24)
    from public.demarches d
    join public.communes c on c.id = d.commune_id and c.statut in ('essai', 'actif')
   where d.commune_id = p_commune and d.actif and d.statut = 'actif' and btrim(coalesce(d.titre, '')) <> ''
   order by d.titre limit 64
$$;

create or replace function public.assistant_demarche_info(p_commune uuid, p_id uuid)
returns table (titre text, pieces text, delai text, frais text) language sql stable security definer set search_path = '' as $$
  select d.titre, left(d.pieces, 400), left(d.delai, 80), left(d.frais, 120)
    from public.demarches d
    join public.communes c on c.id = d.commune_id and c.statut in ('essai', 'actif')
   where d.id = p_id and d.commune_id = p_commune and d.actif and d.statut = 'actif'
$$;

create or replace function public.assistant_demande_creer(p_commune uuid, p_demarche uuid, p_nom text, p_contact text, p_message text)
returns text language plpgsql security definer set search_path = '' as $$
declare
  c public.communes;
  dm public.demarches;
  tel text := right(regexp_replace(coalesce(p_contact, ''), '\D', '', 'g'), 9);
  msg text := btrim(coalesce(p_message, ''));
  n text;
  ns text;
begin
  if char_length(tel) < 9 then raise exception 'contact'; end if;
  if char_length(btrim(coalesce(p_nom, ''))) < 2 or char_length(btrim(p_nom)) > 120 then raise exception 'nom'; end if;
  if char_length(msg) < 5 or char_length(msg) > 500 then raise exception 'message'; end if;

  select * into dm from public.demarches d where d.id = p_demarche and d.commune_id = p_commune and d.actif and d.statut = 'actif';
  if dm.id is null then raise exception 'demarche'; end if;
  if dm.type not in ('État civil','Audience','Aide sociale','Travaux publics','Urbanisme','Environnement','Éducation','Sport et culture','Commerce','Agriculture et pêche','Réclamations','Associations') then raise exception 'demarche'; end if;

  perform pg_advisory_xact_lock(hashtextextended('dem:' || p_commune::text || ':' || tel, 0));

  -- Idempotence : même numéro, même démarche, même texte dans les 15 minutes -> on renvoie la demande déjà créée
  select d.num_suivi into ns from public.demandes d
   where d.commune_id = p_commune and d.type = dm.type and d.objet = left(dm.titre, 200) and d.message = msg
     and right(regexp_replace(coalesce(d.telephone, ''), '\D', '', 'g'), 9) = tel
     and d.created_at > now() - interval '15 minutes'
   limit 1;
  if ns is not null then return ns; end if;

  -- Plafond : 5 demandes par heure et par numéro
  if (select count(*) from public.demandes d
       where d.commune_id = p_commune and d.created_at > now() - interval '1 hour'
         and right(regexp_replace(coalesce(d.telephone, ''), '\D', '', 'g'), 9) = tel) >= 5 then raise exception 'limite'; end if;

  update public.communes set compteur = compteur + 1 where id = p_commune and statut in ('essai', 'actif') returning * into c;
  if c.id is null then raise exception 'commune'; end if;
  n := upper(left(c.slug, 3)) || '-' || lpad(c.compteur::text, 4, '0') || '-' || upper(replace(gen_random_uuid()::text, '-', ''));
  insert into public.demandes (commune_id, numero, type, nom, message, objet, telephone, pieces, service, citoyen_id)
  values (c.id, n, dm.type, btrim(p_nom), msg, left(dm.titre, 200), tel, '{}'::text[],
          coalesce(dm.service, case dm.type when 'État civil' then 'etat_civil' when 'Travaux publics' then 'technique' when 'Urbanisme' then 'technique' when 'Environnement' then 'technique' else 'secretariat' end),
          null)
  returning num_suivi into ns;
  return ns;
end $$;

revoke all on function public.assistant_demarches_liste(uuid) from public, anon, authenticated;
revoke all on function public.assistant_demarche_info(uuid, uuid) from public, anon, authenticated;
revoke all on function public.assistant_demande_creer(uuid, uuid, text, text, text) from public, anon, authenticated;
grant execute on function public.assistant_demarches_liste(uuid) to service_role;
grant execute on function public.assistant_demarche_info(uuid, uuid) to service_role;
grant execute on function public.assistant_demande_creer(uuid, uuid, text, text, text) to service_role;

-- Les brouillons de demande (nom, texte) sont effacés comme ceux de rendez-vous quand la session a expiré
create or replace function public.assistant_purge_brouillons() returns void
language sql security definer set search_path = '' as $$
  update public.assistant_conversations
     set contexte = contexte - 'rdv' - 'dem',
         etat = case when etat like 'RDV\_%' or etat like 'DEM\_%' then 'ACCUEIL' else etat end
   where expire_at < now() and (contexte ? 'rdv' or contexte ? 'dem')
$$;
revoke all on function public.assistant_purge_brouillons() from public, anon, authenticated;
grant execute on function public.assistant_purge_brouillons() to service_role;
commit;
