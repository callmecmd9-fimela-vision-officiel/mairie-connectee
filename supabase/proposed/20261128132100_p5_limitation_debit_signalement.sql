-- P5 - Limitation de debit de creer_signalement (RPC anon, ecriture). APPLIQUEE en production le 2026-11-29 (version 20261128132100).
-- Depend de : 20261128132000_p5_durcissement_grants.sql (private.limiter, private.cle_appelant).
-- CREATE OR REPLACE d'une fonction existante : corps identique a la prod + limiteur. Repli sur : sans IP connue, pas de limite par IP.
-- Seuils : 10 signalements / heure / IP, 200 / heure / commune.
create or replace function public.creer_signalement(p_commune text, p_categorie text, p_description text, p_photo_url text, p_latitude double precision, p_longitude double precision)
 returns uuid
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare c public.communes; v_id uuid; v_ip text;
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
  -- Repli sûr : si l'IP de l'appelant est inconnue, AUCUNE limite par IP (sinon 10 signalements/h pour tous les citoyens ensemble).
  v_ip := private.cle_appelant();
  if v_ip <> 'inconnu' then perform private.limiter('sig:ip:' || v_ip, 10, interval '1 hour'); end if;
  perform private.limiter('sig:commune:' || c.id::text, 200, interval '1 hour');
  insert into public.signalements_citoyens(commune_id, categorie, description, photo_url, latitude, longitude)
  values (c.id, p_categorie, trim(p_description), p_photo_url, p_latitude, p_longitude) returning id into v_id;
  return v_id;
end $function$;
