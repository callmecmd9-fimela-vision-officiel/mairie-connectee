-- Téléphone OBLIGATOIRE pour demander un rendez-vous (public.creer_rdv), comme pour les demandes (20261211160000).
-- Idempotente et rejouable (create or replace). Signature, SECURITY DEFINER, search_path et droits conservés
-- (création du corps : 20261118145351 ; create or replace ne modifie pas les GRANT/REVOKE).
-- Hors périmètre : rendez-vous créés par l'assistant WhatsApp (numéro déjà exigé), rendez-vous existants (aucun rattrapage).
-- Seul le bloc marqué « AJOUT » change. Retour arrière : recréer la fonction sans ce bloc.
CREATE OR REPLACE FUNCTION public.creer_rdv(p_commune text,p_service text,p_nom text,p_contact text,p_motif text,p_date date,p_heure time DEFAULT NULL::time)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE c record;n text;u uuid:=auth.uid();pl boolean;
BEGIN
 IF u IS NULL THEN RAISE EXCEPTION 'session'; END IF;
 SELECT id INTO c FROM public.communes WHERE slug=p_commune AND statut IN ('essai','actif');
 IF c.id IS NULL THEN RAISE EXCEPTION 'commune'; END IF;
 -- AJOUT : téléphone obligatoire (9 à 15 chiffres ; chiffres, espaces, + ( ) . - seulement)
 IF coalesce(p_contact,'') !~ '^[+()0-9 .-]{9,40}$' OR char_length(regexp_replace(p_contact,'\D','','g')) NOT BETWEEN 9 AND 15 THEN RAISE EXCEPTION 'Téléphone requis'; END IF;
 IF p_date IS NULL OR p_date<=current_date OR p_date>current_date+90 THEN RAISE EXCEPTION 'date'; END IF;
 IF (SELECT count(*) FROM public.rdv_demandes WHERE citoyen_id=u AND statut='demandee')>=3 THEN RAISE EXCEPTION 'limite'; END IF;
 SELECT EXISTS(SELECT 1 FROM public.rdv_planning WHERE commune_id=c.id AND actif) INTO pl;
 IF pl THEN
  IF p_heure IS NULL OR NOT EXISTS(SELECT 1 FROM public.rdv_slots(c.id,p_date) s WHERE s.heure=p_heure) THEN RAISE EXCEPTION 'creneau'; END IF;
  IF EXISTS(SELECT 1 FROM public.rdv_demandes r WHERE r.commune_id=c.id AND r.service=p_service AND r.statut='confirmee' AND r.date_confirmee=p_date AND r.heure_confirmee=p_heure) THEN RAISE EXCEPTION 'creneau'; END IF;
 END IF;
 n:='RDV-'||upper(replace(gen_random_uuid()::text,'-',''));
 INSERT INTO public.rdv_demandes(commune_id,citoyen_id,numero,service,nom,contact,motif,date_souhaitee,heure_souhaitee) VALUES(c.id,u,n,p_service,trim(p_nom),nullif(trim(coalesce(p_contact,'')),''),trim(p_motif),p_date,case when pl then p_heure end);
 RETURN n;
END;$function$;

-- Contrôle après application (SQL) :
--   select prosecdef, proconfig, has_function_privilege('anon', oid, 'execute') as anon,
--          has_function_privilege('authenticated', oid, 'execute') as authenticated
--     from pg_proc where oid = 'public.creer_rdv(text,text,text,text,text,date,time)'::regprocedure;
--   -- attendu : true, search_path vide, anon = false, authenticated = true
