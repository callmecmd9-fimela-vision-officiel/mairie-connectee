-- Audit de sécurité du 04/12/2026 : quatre durcissements ciblés, sans changement de comportement pour un usage normal.
-- 1. Suivi public (numéro de dossier + téléphone) : limitation par dossier. Sans elle, le téléphone (9 chiffres) pouvait être deviné
--    par essais répétés (seul un pg_sleep de 0,5 s freinait chaque essai, et les essais en parallèle ne sont pas freinés).
--    Limite : 60 appels par dossier et par heure (la page de suivi en fait 2 par consultation). La limite est vérifiée AVANT le test du téléphone.
-- 2. Photos de signalement (bucket public, envoi anonyme) : seuls image/webp et image/jpeg sont acceptés (l'application n'en envoie pas d'autres) ;
--    un fichier SVG pouvait être déposé sous un nom .jpg et servi comme image/svg+xml.
-- 3. Photos de signalement : au plus 20 envois par heure et par adresse IP (si connue), contre l'épuisement du stockage par un envoi anonyme en boucle.
-- 4. Tables de journal et d'historique : plus de droit UPDATE ni DELETE pour anon et authenticated (journal en ajout seulement, défense en profondeur :
--    la sécurité par ligne les bloquait déjà, faute de politique d'écriture).
-- Idempotent. Retour arrière : recréer les fonctions depuis 20261128… (suivi public), remettre allowed_mime_types à {image/*}, recréer la politique, regrant update/delete.
begin;

-- 1. Suivi public
create or replace function public.suivi_public(p_num text, p_tel text)
returns setof public.v_suivi_public
language plpgsql volatile security definer set search_path = '' as $$
declare
  n text := upper(btrim(coalesce(p_num, '')));
  digits text := regexp_replace(coalesce(p_tel, ''), '\D', '', 'g');
  h text;
begin
  if n !~ '^FIM-[0-9]{4}-[0-9]{6}$' or char_length(digits) < 9 or char_length(digits) > 15 then
    perform pg_sleep(0.5);
    return;
  end if;
  perform private.limiter('suivi:num:' || n, 60, interval '1 hour');
  h := encode(extensions.digest(convert_to(right(digits, 9), 'UTF8'), 'sha256'), 'hex');

  return query
    select v.*
      from public.v_suivi_public v
      join public.demandes d on d.num_suivi = v.num_suivi
     where v.num_suivi = n
       and (
         encode(extensions.digest(convert_to(right(regexp_replace(coalesce(d.telephone, ''), '\D', '', 'g'), 9), 'UTF8'), 'sha256'), 'hex') = h
         or exists (select 1 from public.suivi_tokens t where t.demande_id = d.id and t.telephone_hash = h and t.expires_at > now())
       );

  if not found then
    perform pg_sleep(0.5);
  end if;
  return;
end $$;

create or replace function public.suivi_public_historique(p_num text, p_tel text)
returns jsonb
language sql volatile security definer set search_path = '' as $$
  select private.historique_public(d.id)
  from public.suivi_public(p_num,p_tel) s join public.demandes d on d.num_suivi=s.num_suivi
$$;

-- 2. Types de fichiers acceptés pour les photos de signalement
update storage.buckets set allowed_mime_types = array['image/webp', 'image/jpeg'] where id = 'signalements-photos';

-- 3. Quota d'envoi par adresse IP
create or replace function private.photo_signalement_ok() returns boolean
language plpgsql volatile security definer set search_path = '' as $$
declare v_ip text := private.cle_appelant();
begin
  if v_ip <> 'inconnu' then
    perform private.limiter('photo:ip:' || v_ip, 20, interval '1 hour');
  end if;
  return true;
end $$;
revoke all on function private.photo_signalement_ok() from public;
grant execute on function private.photo_signalement_ok() to anon, authenticated;

drop policy if exists signalements_photos_commune_active on storage.objects;
create policy signalements_photos_commune_active on storage.objects for insert to anon, authenticated
  with check (
    bucket_id <> 'signalements-photos'
    or (name ~* '^[0-9a-f-]{36}/[0-9a-f-]{36}\.(webp|jpg)$'
        and public.commune_ouverte_signalements(split_part(name, '/', 1))
        and private.photo_signalement_ok())
  );

-- 4. Journaux en ajout seulement
revoke update, delete on public.audit_log, public.journal_audit, public.platform_audit, public.ops_historique, public.demande_historique
  from anon, authenticated;

commit;
