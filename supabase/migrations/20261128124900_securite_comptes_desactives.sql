-- Appliquée en production (aiqegpijisspankpkwfj) le 2026-11-28 sous le nom securite_comptes_desactives.
-- Version enregistrée en production : 20261128102329.
-- Un compte désactivé (profiles.actif = false) ne doit plus agir, même avec une session encore valide.
create or replace function private.compte_non_desactive() returns boolean
language sql stable security definer set search_path = '' as
$f$ select not exists (select 1 from public.profiles p where p.id = (select auth.uid()) and p.actif is not true) $f$;
revoke all on function private.compte_non_desactive() from public, anon;
grant execute on function private.compte_non_desactive() to authenticated, service_role;

-- 1. Fonctions : ajout de « and p.actif » au contrôle d'identité (une seule occurrence attendue, sinon tout est annulé).
do $m$
declare r record; d text; n int;
begin
  for r in select p.oid, p.oid::regprocedure::text f from pg_proc p join pg_namespace s on s.oid = p.pronamespace
    where s.nspname = 'public' and p.proname in ('mairie_role_ok','definir_tarif','supprimer_tarif','generer_copie_acte',
      'signer_acte','export_registre_ec','rectifier_acte','marquer_demande_vue') loop
    d := pg_get_functiondef(r.oid);
    select count(*) into n from regexp_matches(d, 'p\.id\s*=\s*(auth\.uid\(\)|v_uid\M)', 'g');
    if n <> 1 or d ~ 'p\.actif' then raise exception 'Définition inattendue : % (%)', r.f, n; end if;
    execute regexp_replace(d, '(p\.id\s*=\s*(auth\.uid\(\)|v_uid\M))', '\1 and p.actif');
  end loop;
end $m$;

-- 2. Règles d'accès : barrière restrictive sur les tables dont les règles ne vérifient pas « actif ».
do $m$
declare t text;
begin
  foreach t in array array['public.communes','public.demarches','public.rdv_demandes','public.rdv_planning',
    'public.acces_sensibles','public.sms_outbox','public.sms_parametres','public.signalements_citoyens',
    'public.tarifs_demarches','public.notifications_whatsapp','public.actes_etat_civil','public.actes_copies',
    'public.paiements_taxes','public.demandes_vues','public.actes_mentions_marginales','storage.objects'] loop
    execute format('create policy compte_desactive_bloque on %s as restrictive for all to authenticated '
      'using ((select private.compte_non_desactive())) with check ((select private.compte_non_desactive()))', t);
  end loop;
end $m$;
