-- Suivi sans compte : accepter aussi le téléphone saisi au DÉPÔT (demandes.contact), en plus de demandes.telephone.
-- Idempotente et rejouable (create or replace). Droits, propriétaire et type de retour conservés.
--
-- Constat (production, 2026-12-11) : creer_demande n'écrit que `contact` (champ « Téléphone, facultatif » du formulaire) ;
-- `telephone` est un champ PROTÉGÉ, renseigné seulement par les RPC de paiement (trigger trg_demande_fin_garde). Or suivi_public
-- ne comparait que `telephone` (et suivi_tokens, vide) : un citoyen qui dépose depuis le site avec son numéro ne pouvait pas
-- suivre son dossier dans /suivi.html (18 demandes : 6 suivables avant, 11 après cette correction).
--
-- Choix : ne PAS recopier contact -> telephone. `telephone` a un sens « numéro de paiement » protégé, et une copie imposerait un
-- rattrapage par UPDATE (audit, droits). On étend la seule comparaison : même empreinte (9 derniers chiffres, SHA-256), mêmes plafonds
-- de débit (par référence ET par téléphone, avant toute recherche), même réponse vide + pg_sleep(0.5) si rien ne correspond.
-- `contact` n'est pris en compte que s'il ressemble à un numéro (chiffres, espaces, + ( ) . -) : un e-mail ou un texte libre
-- ne peut jamais servir de second facteur.
-- suivi_public_historique s'appuie sur suivi_public : elle bénéficie de la correction sans changement.
-- Seul le bloc marqué « AJOUT » change par rapport à la version 20261205214804.
-- Retour arrière : recréer la fonction sans le bloc « AJOUT ».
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
  perform private.limiter('suivi:tel:' || h, 60, interval '1 hour');

  return query
    select v.*
      from public.v_suivi_public v
      join public.demandes d on d.num_suivi = v.num_suivi
     where v.num_suivi = n
       and (
         encode(extensions.digest(convert_to(right(regexp_replace(coalesce(d.telephone, ''), '\D', '', 'g'), 9), 'UTF8'), 'sha256'), 'hex') = h
         or exists (select 1 from public.suivi_tokens t where t.demande_id = d.id and t.telephone_hash = h and t.expires_at > now())
         -- AJOUT : téléphone saisi au dépôt (contact), uniquement s'il ressemble à un numéro
         or (
           d.contact ~ '^[+()0-9 .-]{9,40}$'
           and char_length(regexp_replace(d.contact, '\D', '', 'g')) >= 9
           and encode(extensions.digest(convert_to(right(regexp_replace(d.contact, '\D', '', 'g'), 9), 'UTF8'), 'sha256'), 'hex') = h
         )
       );

  if not found then
    perform pg_sleep(0.5);
  end if;
  return;
end $function$;

-- Contrôle après application (SQL) :
--   select proname, prosecdef, proconfig, has_function_privilege('anon', oid, 'execute') as anon
--     from pg_proc where oid = 'public.suivi_public(text,text)'::regprocedure;     -- attendu : true, search_path vide, anon = true
--   select count(*) filter (where length(regexp_replace(coalesce(telephone,''),'\D','','g'))>=9
--                             or (contact ~ '^[+()0-9 .-]{9,40}$' and length(regexp_replace(contact,'\D','','g'))>=9)) as suivables,
--          count(*) as total from public.demandes;
