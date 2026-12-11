-- Téléphone OBLIGATOIRE pour déposer une demande (public.creer_demande).
-- Idempotente et rejouable (create or replace). Signature, propriétaire, search_path et droits conservés
-- (REVOKE anon/PUBLIC, GRANT authenticated : voir 20261118145351 — create or replace ne les modifie pas).
--
-- Constat : le formulaire exige déjà le numéro, mais la RPC acceptait p_contact vide ou libre : un appel direct (ou un ancien
-- client en cache) créait une demande sans téléphone, injoignable et impossible à suivre dans /suivi.html.
-- Règle : 9 à 15 chiffres, caractères autorisés « chiffres espaces + ( ) . - » (même forme que celle acceptée par suivi_public
-- pour demandes.contact, migration 20261211150000). Erreur : « Téléphone requis » (le front l'affiche en clair).
-- Hors périmètre : demandes créées par l'assistant WhatsApp (assistant_demande_creer exige déjà 9 chiffres dans `telephone`),
-- rendez-vous (creer_rdv), demandes existantes (aucun rattrapage).
-- Seul le bloc marqué « AJOUT » change par rapport à la version 20261118145351.
-- Retour arrière : recréer la fonction sans le bloc « AJOUT ».
CREATE OR REPLACE FUNCTION public.creer_demande(
 p_commune text,p_type text,p_nom text,p_message text,p_objet text DEFAULT NULL::text,
 p_contact text DEFAULT NULL::text,p_pieces text[] DEFAULT '{}'::text[],p_demarche uuid DEFAULT NULL::uuid
) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE c public.communes; n text; sv text; dm public.demarches; v_pieces text[]:=coalesce(p_pieces,'{}'::text[]);
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Session citoyenne requise'; END IF;
 IF char_length(trim(coalesce(p_nom,''))) NOT BETWEEN 1 AND 120 OR char_length(trim(coalesce(p_message,''))) NOT BETWEEN 1 AND 2000 OR char_length(coalesce(p_objet,''))>200 OR char_length(coalesce(p_contact,''))>40 OR cardinality(v_pieces)>3 THEN RAISE EXCEPTION 'Demande invalide'; END IF;
 -- AJOUT : téléphone obligatoire (9 à 15 chiffres ; chiffres, espaces, + ( ) . - seulement). Sans lui la mairie ne peut pas prévenir le citoyen
 -- et suivi_public (numéro court + téléphone) ne peut pas retrouver la demande.
 IF coalesce(p_contact,'') !~ '^[+()0-9 .-]{9,40}$' OR char_length(regexp_replace(p_contact,'\D','','g')) NOT BETWEEN 9 AND 15 THEN RAISE EXCEPTION 'Téléphone requis'; END IF;
 IF (SELECT count(DISTINCT x) FROM unnest(v_pieces) AS u(x))<>cardinality(v_pieces) THEN RAISE EXCEPTION 'Pièces invalides'; END IF;
 UPDATE public.communes SET compteur=compteur+1 WHERE slug=p_commune AND statut IN ('essai','actif') RETURNING * INTO c;
 IF c.id IS NULL THEN RAISE EXCEPTION 'Commune inconnue'; END IF;
 IF p_demarche IS NOT NULL THEN SELECT * INTO dm FROM public.demarches WHERE id=p_demarche AND commune_id=c.id AND statut='actif'; IF dm.id IS NULL THEN RAISE EXCEPTION 'Démarche invalide'; END IF; p_type:=dm.type; END IF;
 IF p_type NOT IN ('État civil','Audience','Aide sociale','Travaux publics','Urbanisme','Environnement','Éducation','Sport et culture','Commerce','Agriculture et pêche','Réclamations','Associations') THEN RAISE EXCEPTION 'Demande invalide'; END IF;
 IF EXISTS(SELECT 1 FROM unnest(v_pieces) AS f(path) WHERE f.path IS NULL OR f.path !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(pdf|jpg|png|webp)$' OR split_part(f.path,'/',1)<>c.id::text OR NOT EXISTS(SELECT 1 FROM storage.objects o WHERE o.bucket_id='pieces' AND o.name=f.path AND o.owner_id=auth.uid()::text)) THEN RAISE EXCEPTION 'Pièce invalide ou inaccessible'; END IF;
 sv:=coalesce(dm.service,CASE p_type WHEN 'État civil' THEN 'etat_civil' WHEN 'Travaux publics' THEN 'technique' WHEN 'Urbanisme' THEN 'technique' WHEN 'Environnement' THEN 'technique' ELSE 'secretariat' END);
 n:=upper(left(c.slug,3))||'-'||lpad(c.compteur::text,4,'0')||'-'||upper(replace(gen_random_uuid()::text,'-',''));
 INSERT INTO public.demandes(commune_id,numero,type,nom,message,objet,contact,pieces,service,citoyen_id) VALUES(c.id,n,p_type,trim(p_nom),trim(p_message),nullif(trim(coalesce(p_objet,'')),''),nullif(trim(coalesce(p_contact,'')),''),v_pieces,sv,auth.uid());
 RETURN n;
END;$function$;

-- Contrôle après application (SQL) :
--   select proname, prosecdef, proconfig, has_function_privilege('anon', oid, 'execute') as anon,
--          has_function_privilege('authenticated', oid, 'execute') as authenticated
--     from pg_proc where oid = 'public.creer_demande(text,text,text,text,text,text,text[],uuid)'::regprocedure;
--   -- attendu : true, search_path vide, anon = false, authenticated = true
