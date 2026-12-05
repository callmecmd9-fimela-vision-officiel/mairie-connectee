-- Portail citoyen : suivi_public limité aussi PAR TÉLÉPHONE (et plus seulement par numéro de demande)
--
-- Faille : le seul plafond était « 60 essais par heure et par numéro de demande ». Un attaquant qui connaît un numéro de téléphone
-- pouvait tester les ~1 million de références FIM-AAAA-NNNNNN une à une (chacune à 60 essais/h : jamais bloqué) pour retrouver
-- les demandes de cette personne et leur statut.
-- Correctif : 60 essais par heure et par téléphone (empreinte des 9 derniers chiffres), contrôlés AVANT la recherche :
-- une fois le plafond atteint, plus aucune paire (référence, téléphone) n'est testée jusqu'à l'heure suivante.
-- Un citoyen légitime fait quelques consultations : le plafond ne le gêne pas. Dépassement = erreur 54000 « Trop de requêtes ».
--
-- Seule la ligne marquée « AJOUT » change. Droits, propriétaire et type de retour sont conservés (create or replace).
-- Retour arrière : recréer la fonction sans la ligne « AJOUT ».
create or replace function public.suivi_public(p_num text, p_tel text)
 returns setof public.v_suivi_public
 language plpgsql
 security definer
 set search_path to ''
as $function$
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
  perform private.limiter('suivi:tel:' || h, 60, interval '1 hour'); -- AJOUT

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
end $function$;
