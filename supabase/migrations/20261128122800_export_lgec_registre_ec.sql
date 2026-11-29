-- LOT C : interopérabilité LGEC / ANEC (export du registre, LECTURE SEULE). Idempotent. Aucune API ANEC n'est supposée : export fichier (jsonb) uniquement.
-- Reprise de supabase/proposed/20261206_export_lgec.sql (déjà appliqué en production le 2026-11-27 via « export_lgec_registre_ec » ; rejouable sans effet).
-- Corrections par rapport à la version proposée :
--  1. Prérequis vérifiés à l'application : plpgsql ne valide pas les colonnes d'une fonction à sa création, l'export échouait donc à l'appel
--     (« column signe_le does not exist ») sur toute base absente de la production. Ces colonnes et actes_mentions_marginales ne sont créées
--     par aucune migration du dépôt (signature / rectification : appliquées en production seulement) : la migration s'arrête ici avec la liste.
--  2. Rôle et commune lus par private.my_role() / private.my_commune() (profil actif, comme les autres RPC) ; comptes anonymes et maintenance refusés.
--  3. Un seul passage sur le registre : le nombre d'actes signés / non signés et les actes viennent du même instantané (avant : 3 requêtes).
--  4. Tri total (type, numéro, id ; mentions par date, type, jugement) : deux exports identiques donnent le même fichier.
-- Aucune écriture dans le registre : seule la ligne d'audit_log est insérée. Registre suspendu (interrupteur) : l'export reste permis (migration vers l'ANEC).
-- Hypothèse : le format de l'identifiant national n'est pas figé ici (contrôle générique : 1 à 64 caractères A-Z a-z 0-9 / . _ -).

-- 0. Prérequis (voir 1.)
do $$ declare v_manq text[]:='{}'; c text;
begin
 if to_regclass('public.actes_etat_civil') is null then raise exception 'export_lgec : table public.actes_etat_civil absente (lot 5 non appliqué)'; end if;
 foreach c in array array['mode_inscription','date_declaration','declarant','juridiction','jugement_numero','jugement_date','signe_le','signature_reprise'] loop
  if not exists(select 1 from pg_catalog.pg_attribute where attrelid='public.actes_etat_civil'::regclass and attname=c and attnum>0 and not attisdropped) then v_manq:=v_manq||('actes_etat_civil.'||c); end if;
 end loop;
 if to_regclass('public.actes_mentions_marginales') is null then v_manq:=v_manq||'table actes_mentions_marginales'::text;
 else
  foreach c in array array['acte_id','type_mention','juridiction','jugement_numero','jugement_date','motif','avant','apres','created_at'] loop
   if not exists(select 1 from pg_catalog.pg_attribute where attrelid='public.actes_mentions_marginales'::regclass and attname=c and attnum>0 and not attisdropped) then v_manq:=v_manq||('actes_mentions_marginales.'||c); end if;
  end loop;
 end if;
 if cardinality(v_manq)>0 then raise exception 'export_lgec : prérequis absents (signature / rectification des actes) : %',array_to_string(v_manq,', '); end if;
end $$;

-- 1. Identifiant national (unique par commune quand renseigné). Aucun GRANT colonne : alimenté par import serveur, jamais modifiable depuis l'interface (acte signé = figé).
alter table public.actes_etat_civil add column if not exists identifiant_national text;
do $$ begin
 if not exists(select 1 from pg_constraint where conname='actes_ec_idnat_format' and conrelid='public.actes_etat_civil'::regclass) then
  alter table public.actes_etat_civil add constraint actes_ec_idnat_format check(identifiant_national is null or identifiant_national ~ '^[A-Za-z0-9/._-]{1,64}$');
 end if;
end $$;
create unique index if not exists actes_ec_idnat_uidx on public.actes_etat_civil(commune_id,identifiant_national) where identifiant_national is not null;

-- 2. Export du registre : maire / adjoint / état civil de la commune ; actes SIGNÉS uniquement ; chaque appel est journalisé (audit_log : année, type, nombre — aucune donnée personnelle).
create or replace function public.export_registre_ec(p_annee integer, p_type text default null) returns jsonb
language plpgsql security definer set search_path='' as $$
declare v_uid uuid:=auth.uid(); v_role text; v_cid uuid; v_com text; v_actes jsonb; v_nb integer; v_ns integer;
begin
 if v_uid is null then raise exception 'Session requise' using errcode='28000'; end if;
 if coalesce((auth.jwt() ->> 'is_anonymous')::boolean,false) then raise exception 'Accès refusé' using errcode='42501'; end if;
 if not private.hors_maintenance() then raise exception 'Plateforme en maintenance' using errcode='55000'; end if;
 v_role:=private.my_role(); v_cid:=private.my_commune();
 if v_cid is null or v_role is null or not (v_role in('maire','adjoint','etat_civil')) then raise exception 'Accès refusé' using errcode='42501'; end if;
 if p_annee is null or p_annee not between 1800 and 2200 then raise exception 'Année invalide' using errcode='22023'; end if;
 if p_type is not null and p_type not in('naissance','mariage','deces') then raise exception 'Type d''acte invalide' using errcode='22023'; end if;
 select c.nom into v_com from public.communes c where c.id=v_cid;
 select coalesce(jsonb_agg(
jsonb_build_object(
   'id',a.id,'identifiant_national',a.identifiant_national,'type_acte',a.type_acte,'numero_acte',a.numero_acte,'annee_acte',a.annee_acte,
   'mode_inscription',a.mode_inscription,'date_declaration',a.date_declaration,'declarant',a.declarant,
   'juridiction',a.juridiction,'jugement_numero',a.jugement_numero,'jugement_date',a.jugement_date,
   'date_evenement',a.date_evenement,'lieu_evenement',a.lieu_evenement,'nom',a.nom,'prenom',a.prenom,'sexe',a.sexe,
   'date_naissance',a.date_naissance,'lieu_naissance',a.lieu_naissance,'profession',a.profession,'pere_nom',a.pere_nom,'mere_nom',a.mere_nom,
   'conjoint_nom',a.conjoint_nom,'conjoint_prenom',a.conjoint_prenom,'conjoint_date_naissance',a.conjoint_date_naissance,
   'conjoint_pere_nom',a.conjoint_pere_nom,'conjoint_mere_nom',a.conjoint_mere_nom,'officier_etat_civil',a.officier_etat_civil,
   'observations',a.observations,'signe_le',a.signe_le,'signature_reprise',a.signature_reprise,
   'mentions_marginales',(select coalesce(jsonb_agg(jsonb_build_object('type_mention',m.type_mention,'juridiction',m.juridiction,'jugement_numero',m.jugement_numero,'jugement_date',m.jugement_date,'motif',m.motif,'avant',m.avant,'apres',m.apres,'date',m.created_at) order by m.created_at,m.type_mention,m.jugement_numero),'[]'::jsonb) from public.actes_mentions_marginales m where m.acte_id=a.id)
  ) order by a.type_acte,a.numero_acte,a.id) filter (where a.signe_le is not null),'[]'::jsonb),
   count(*) filter (where a.signe_le is not null),count(*) filter (where a.signe_le is null)
  into v_actes,v_nb,v_ns
  from public.actes_etat_civil a where a.commune_id=v_cid and a.annee_acte=p_annee and (p_type is null or a.type_acte=p_type);
 insert into public.audit_log(commune_id,user_id,action,table_name) values(v_cid,v_uid,'export_registre_ec:'||p_annee||':'||coalesce(p_type,'tous')||':'||v_nb,'actes_etat_civil');
 return jsonb_build_object('format','registre-ec-export','version','1','commune',v_com,'annee',p_annee,'type',coalesce(p_type,'tous'),
   'genere_le',now(),'nb_actes',v_nb,'nb_non_signes_exclus',v_ns,'actes',v_actes);
end $$;
revoke all on function public.export_registre_ec(integer,text) from public,anon;
grant execute on function public.export_registre_ec(integer,text) to authenticated;
