-- P5 — Limitation de débit de creer_signalement (RPC anon, écriture) (PROPOSÉE, NON APPLIQUÉE).
-- Dépend de : 20261128132000_p5_durcissement_grants.sql (private.limiter, private.cle_appelant).
-- CREATE OR REPLACE d'une fonction existante : corps identique à la prod (pg_get_functiondef du 2026-11-29)
-- + deux appels au limiteur. Signature, SECURITY DEFINER, search_path et grants inchangés.
-- Seuils (à valider) : 10 signalements / heure / appelant, 200 / heure / commune.
create or replace function public.creer_signalement(p_commune text, p_categorie text, p_description text, p_photo_url text, p_latitude double precision, p_longitude double precision)
 returns uuid
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare c public.communes; v_id uuid;
begin
  select * into c from public.communes where slug = lower(trim(p_commune)) and statut in ('essai','actif');
  if c.id is null then raise exception 'Commune inconnue'; end if;
  if char_length(trim(coalesce(p_description,''))) not between 5 and 2000 or char_length(coalesce(p_categorie,'')) not between 1 and 60
     or p_latitude is null or p_longitude is null or p_latitude not between -90 and 90 or p_longitude not between -180 and 180 then
    raise exception 'Signalement invalide';
  end if;
  if p_photo_url is not null and position('/storage/v1/object/public/signalements-photos/'||c.id::text||'/' in p_photo_url) = 0 then
    raise exception 'Photo invalide pour cette commune';
  end if;
  perform private.limiter('sig:ip:' || private.cle_appelant(), 10, interval '1 hour');
  perform private.limiter('sig:commune:' || c.id::text, 200, interval '1 hour');
  insert into public.signalements_citoyens(commune_id, categorie, description, photo_url, latitude, longitude)
  values (c.id, p_categorie, trim(p_description), p_photo_url, p_latitude, p_longitude) returning id into v_id;
  return v_id;
end $function$;
