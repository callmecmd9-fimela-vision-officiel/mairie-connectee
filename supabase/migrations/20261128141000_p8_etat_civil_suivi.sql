-- APPLIQUÉE en production le 2026-11-29 (version 20261128141000), enregistrée dans supabase_migrations.
-- P8 : état civil — centres d'état civil + rattachement des actes, suivi du second exemplaire, alertes configurables par commune.
-- PROPOSÉE, non appliquée en production. Testée sur PostgreSQL local : tests/postgres/etat-civil-suivi-integration.sh.
-- Additive et idempotente : aucune colonne, contrainte, trigger ou policy existante de actes_etat_civil / actes_mentions_marginales / actes_copies
-- n'est modifiée ou supprimée (trg_actes_ec_garde, signer_acte, rectifier_acte restent seuls maîtres de l'acte). Un seul trigger AFTER INSERT est ajouté sur actes_etat_civil.
-- Le suivi est stocké À CÔTÉ de l'acte, en tables « événements » en ajout seul (ni UPDATE ni DELETE ni TRUNCATE) : l'état courant = dernier événement.
-- Un acte signé reste donc intact ; rattacher un acte à un centre ou enregistrer un dépôt n'est pas une rectification.
-- Les délais par commune sont NULL par défaut (alerte désactivée) : aucune valeur juridique n'est présumée. Voir docs/ETAT_CIVIL_P8.md (points à faire valider).
-- Interrupteur : les écritures suivent la fonctionnalité « etat_civil_registre » (suspendue en production à ce jour) ; la lecture et les alertes restent possibles.
-- Dépendances : lot 5 (actes_etat_civil), 20261128123300 (interrupteur), 20261128124900 (comptes désactivés), private.my_role() / my_commune() / hors_maintenance() / audit().

-- 0. Prérequis (plpgsql ne valide pas les colonnes à la création : on s'arrête ici avec la liste, comme export_registre_ec)
do $$ declare v_manq text[]:='{}'; c text;
begin
 if to_regclass('public.actes_etat_civil') is null then raise exception 'p8 : table public.actes_etat_civil absente (lot 5 non appliqué)'; end if;
 foreach c in array array['id','commune_id','type_acte','numero_acte','annee_acte','date_evenement','date_declaration','mode_inscription','signe_le'] loop
  if not exists(select 1 from pg_catalog.pg_attribute where attrelid='public.actes_etat_civil'::regclass and attname=c and attnum>0 and not attisdropped) then v_manq:=v_manq||('actes_etat_civil.'||c); end if;
 end loop;
 if to_regclass('public.audit_log') is null then v_manq:=v_manq||'table audit_log'::text; end if;
 foreach c in array array['private.my_role()','private.my_commune()','private.hors_maintenance()','private.audit()'] loop
  if to_regprocedure(c) is null then v_manq:=v_manq||('fonction '||c); end if;
 end loop;
 if cardinality(v_manq)>0 then raise exception 'p8 : prérequis absents : %',array_to_string(v_manq,', '); end if;
end $$;

-- 1. Paramètres par commune (NULL = alerte désactivée)
create table if not exists public.ec_parametres(
 commune_id uuid primary key references public.communes(id) on delete cascade,
 id uuid not null unique default gen_random_uuid(),
 delai_declaration_naissance_jours integer check(delai_declaration_naissance_jours is null or delai_declaration_naissance_jours between 1 and 3650),
 delai_declaration_deces_jours integer check(delai_declaration_deces_jours is null or delai_declaration_deces_jours between 1 and 3650),
 delai_second_exemplaire_jours integer check(delai_second_exemplaire_jours is null or delai_second_exemplaire_jours between 1 and 3650),
 maj_par uuid,
 maj_le timestamptz not null default now()
);

-- 2. Centres d'état civil (jamais supprimés : désactivés)
create table if not exists public.centres_etat_civil(
 id uuid primary key default gen_random_uuid(),
 commune_id uuid not null references public.communes(id) on delete restrict,
 code text not null check(code ~ '^[A-Z0-9_-]{2,20}$'),
 nom text not null check(char_length(btrim(nom)) between 2 and 120),
 adresse text check(adresse is null or char_length(adresse)<=200),
 principal boolean not null default false,
 actif boolean not null default true,
 cree_par uuid default auth.uid(),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 constraint centres_ec_code_uq unique(commune_id,code),
 constraint centres_ec_commune_id_uq unique(commune_id,id),
 constraint centres_ec_principal_actif_chk check(not principal or actif)
);
create unique index if not exists centres_ec_principal_uidx on public.centres_etat_civil(commune_id) where principal;

-- 3. Rattachement des actes (événements en ajout seul ; seq = ordre fiable même dans une même transaction)
create table if not exists public.actes_ec_rattachements(
 seq bigint generated always as identity,
 id uuid primary key default gen_random_uuid(),
 commune_id uuid not null references public.communes(id) on delete restrict,
 acte_id uuid not null references public.actes_etat_civil(id) on delete restrict,
 centre_id uuid not null,
 motif text check(motif is null or char_length(motif)<=500),
 saisi_par uuid default auth.uid(),
 created_at timestamptz not null default now(),
 constraint rattach_centre_fk foreign key(commune_id,centre_id) references public.centres_etat_civil(commune_id,id) on delete restrict
);
create index if not exists rattach_acte_idx on public.actes_ec_rattachements(acte_id,seq desc);
create index if not exists rattach_centre_idx on public.actes_ec_rattachements(commune_id,centre_id);

-- 4. Second exemplaire (date et destinataire du dépôt ; une correction = nouvel événement avec motif)
create table if not exists public.actes_ec_seconds_exemplaires(
 seq bigint generated always as identity,
 id uuid primary key default gen_random_uuid(),
 commune_id uuid not null references public.communes(id) on delete restrict,
 acte_id uuid not null references public.actes_etat_civil(id) on delete restrict,
 depose_le date not null,
 destinataire text not null check(char_length(btrim(destinataire)) between 2 and 160),
 motif text check(motif is null or char_length(motif)<=500),
 saisi_par uuid default auth.uid(),
 created_at timestamptz not null default now()
);
create index if not exists second_acte_idx on public.actes_ec_seconds_exemplaires(acte_id,seq desc);

-- 5. Gardes : ajout seul sur les événements, jamais de suppression ; centres non supprimables
create or replace function private.ec_interdit_suppression() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 raise exception 'Suppression interdite (état civil : % est conservé)',tg_table_name using errcode='42501';
end $$;
create or replace function private.ec_evenement_garde() returns trigger
language plpgsql security definer set search_path='' as $$
declare a record; prec boolean;
begin
 if tg_op<>'INSERT' then raise exception 'Événement non modifiable : ajoutez un nouvel événement (%)',tg_table_name using errcode='42501'; end if;
 new.saisi_par:=auth.uid(); new.created_at:=now();
 select commune_id,date_evenement into a from public.actes_etat_civil where id=new.acte_id;
 if a.commune_id is null or a.commune_id<>new.commune_id then raise exception 'Acte introuvable pour cette commune' using errcode='P0002'; end if;
 if tg_table_name='actes_ec_seconds_exemplaires' then
  if new.depose_le>current_date then raise exception 'La date de dépôt ne peut pas être dans le futur' using errcode='22023'; end if;
  if new.depose_le<a.date_evenement then raise exception 'La date de dépôt ne peut pas précéder la date de l''évènement' using errcode='22023'; end if;
  select exists(select 1 from public.actes_ec_seconds_exemplaires x where x.acte_id=new.acte_id) into prec;
  if prec and char_length(btrim(coalesce(new.motif,'')))<3 then raise exception 'Correction d''un dépôt déjà enregistré : motif obligatoire (3 caractères minimum)' using errcode='22023'; end if;
 end if;
 return new;
end $$;
create or replace function private.ec_centre_garde() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if tg_op='UPDATE' then
  if new.commune_id is distinct from old.commune_id or new.code is distinct from old.code or new.created_at is distinct from old.created_at or new.cree_par is distinct from old.cree_par then
   raise exception 'Champ non modifiable' using errcode='42501';
  end if;
 else new.cree_par:=auth.uid(); end if;
 new.updated_at:=now();
 return new;
end $$;
revoke all on function private.ec_interdit_suppression(), private.ec_evenement_garde(), private.ec_centre_garde() from public, anon, authenticated;

do $$ declare t text;
begin
 foreach t in array array['centres_etat_civil','actes_ec_rattachements','actes_ec_seconds_exemplaires','ec_parametres'] loop
  execute format('drop trigger if exists ec_no_delete on public.%I',t);
  execute format('create trigger ec_no_delete before delete on public.%I for each row execute function private.ec_interdit_suppression()',t);
  execute format('drop trigger if exists ec_no_truncate on public.%I',t);
  execute format('create trigger ec_no_truncate before truncate on public.%I for each statement execute function private.ec_interdit_suppression()',t);
  execute format('drop trigger if exists audit_%1$s on public.%1$I',t);
  execute format('create trigger audit_%1$s after insert or update or delete on public.%1$I for each row execute function private.audit()',t);
 end loop;
end $$;
drop trigger if exists ec_garde on public.centres_etat_civil;
create trigger ec_garde before insert or update on public.centres_etat_civil for each row execute function private.ec_centre_garde();
drop trigger if exists ec_garde on public.actes_ec_rattachements;
create trigger ec_garde before insert or update on public.actes_ec_rattachements for each row execute function private.ec_evenement_garde();
drop trigger if exists ec_garde on public.actes_ec_seconds_exemplaires;
create trigger ec_garde before insert or update on public.actes_ec_seconds_exemplaires for each row execute function private.ec_evenement_garde();

-- Interrupteur : écritures suivent « etat_civil_registre » (ne s'applique que si l'interrupteur est installé)
do $$ declare t text;
begin
 if to_regprocedure('private.gate_fonctionnalite()') is null then return; end if;
 foreach t in array array['centres_etat_civil','actes_ec_rattachements','actes_ec_seconds_exemplaires'] loop
  execute format('drop trigger if exists zz_gate_ff on public.%I',t);
  execute format('create trigger zz_gate_ff before insert or update or delete on public.%I for each row execute function private.gate_fonctionnalite(%L)',t,'etat_civil_registre');
 end loop;
end $$;

-- 6. Rattachement automatique au centre principal à la saisie d'un nouvel acte (sans effet tant qu'aucun centre principal n'existe)
create or replace function private.ec_auto_rattachement() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 insert into public.actes_ec_rattachements(commune_id,acte_id,centre_id,motif)
  select new.commune_id,new.id,c.id,'Rattachement automatique au centre principal'
  from public.centres_etat_civil c where c.commune_id=new.commune_id and c.principal and c.actif;
 return null;
end $$;
revoke all on function private.ec_auto_rattachement() from public, anon, authenticated;
drop trigger if exists ec_auto_rattachement on public.actes_etat_civil;
create trigger ec_auto_rattachement after insert on public.actes_etat_civil for each row execute function private.ec_auto_rattachement();

-- 7. Accès : lecture seule pour les rôles du registre ; toute écriture passe par les RPC ci-dessous
do $$ declare t text;
begin
 foreach t in array array['centres_etat_civil','actes_ec_rattachements','actes_ec_seconds_exemplaires','ec_parametres'] loop
  execute format('alter table public.%I enable row level security',t);
  execute format('drop policy if exists ec_suivi_sel on public.%I',t);
  execute format('create policy ec_suivi_sel on public.%I for select to authenticated using (commune_id=(select private.my_commune()) and (select private.my_role()) in (''maire'',''adjoint'',''secretariat'',''agent'',''etat_civil''))',t);
  execute format('drop policy if exists isolation_commune on public.%I',t);
  execute format('create policy isolation_commune on public.%I as restrictive for all to authenticated using (commune_id=(select private.my_commune())) with check (commune_id=(select private.my_commune()))',t);
  execute format('drop policy if exists bloque_anonymes_%1$s on public.%1$I',t);
  execute format('create policy bloque_anonymes_%1$s on public.%1$I as restrictive for all to authenticated using (coalesce(((select auth.jwt())->>''is_anonymous'')::boolean,false)=false)',t);
  if to_regprocedure('private.compte_non_desactive()') is not null then
   execute format('drop policy if exists compte_desactive_bloque on public.%I',t);
   execute format('create policy compte_desactive_bloque on public.%I as restrictive for all to authenticated using ((select private.compte_non_desactive())) with check ((select private.compte_non_desactive()))',t);
  end if;
  execute format('revoke all on public.%I from anon, authenticated',t);
  execute format('grant select on public.%I to authenticated',t);
 end loop;
end $$;

-- 8. Vue « suivi » : état courant (dernier événement) par acte, avec les droits de l'appelant
create or replace view public.actes_ec_suivi with (security_invoker=true) as
select a.id as acte_id, a.commune_id, a.type_acte, a.numero_acte, a.annee_acte, a.date_evenement, a.date_declaration, a.mode_inscription, a.signe_le,
 r.centre_id, c.code as centre_code, c.nom as centre_nom,
 s.depose_le as second_depose_le, s.destinataire as second_destinataire, coalesce(n.nb,0)::int as second_nb_enregistrements
from public.actes_etat_civil a
left join lateral (select x.centre_id from public.actes_ec_rattachements x where x.acte_id=a.id order by x.seq desc limit 1) r on true
left join public.centres_etat_civil c on c.id=r.centre_id
left join lateral (select y.depose_le,y.destinataire from public.actes_ec_seconds_exemplaires y where y.acte_id=a.id order by y.seq desc limit 1) s on true
left join lateral (select count(*) nb from public.actes_ec_seconds_exemplaires z where z.acte_id=a.id) n on true;
revoke all on public.actes_ec_suivi from anon, authenticated;
grant select on public.actes_ec_suivi to authenticated;

-- 9. RPC (SECURITY DEFINER, rôle et commune lus côté serveur)
create or replace function private.ec_acteur(p_roles text[]) returns uuid
language plpgsql stable security definer set search_path='' as $$
declare v_c uuid:=(select private.my_commune());
begin
 if auth.uid() is null or v_c is null or coalesce((select private.my_role()),'')<>all(p_roles) then
  raise exception 'Accès refusé pour votre rôle' using errcode='42501';
 end if;
 if not (select private.hors_maintenance()) then raise exception 'Maintenance en cours' using errcode='55000'; end if;
 return v_c;
end $$;
revoke all on function private.ec_acteur(text[]) from public, anon, authenticated;

create or replace function public.ec_parametres_definir(p_naissance integer, p_deces integer, p_second integer) returns void
language plpgsql security definer set search_path='' as $$
declare v_c uuid:=private.ec_acteur(array['maire']); x integer;
begin
 foreach x in array array[p_naissance,p_deces,p_second] loop
  if x is not null and x not between 1 and 3650 then raise exception 'Délai invalide (1 à 3650 jours, ou vide pour désactiver)' using errcode='22023'; end if;
 end loop;
 insert into public.ec_parametres(commune_id,delai_declaration_naissance_jours,delai_declaration_deces_jours,delai_second_exemplaire_jours,maj_par,maj_le)
 values(v_c,p_naissance,p_deces,p_second,auth.uid(),now())
 on conflict(commune_id) do update set delai_declaration_naissance_jours=excluded.delai_declaration_naissance_jours,
  delai_declaration_deces_jours=excluded.delai_declaration_deces_jours, delai_second_exemplaire_jours=excluded.delai_second_exemplaire_jours,
  maj_par=excluded.maj_par, maj_le=excluded.maj_le;
end $$;

create or replace function public.centre_ec_definir(p_code text, p_nom text, p_adresse text default null, p_principal boolean default false, p_actif boolean default true) returns uuid
language plpgsql security definer set search_path='' as $$
declare v_c uuid:=private.ec_acteur(array['maire','adjoint']); v_code text:=upper(btrim(coalesce(p_code,''))); v public.centres_etat_civil; v_id uuid; v_prin boolean:=coalesce(p_principal,false); v_act boolean:=coalesce(p_actif,true);
begin
 if v_code !~ '^[A-Z0-9_-]{2,20}$' then raise exception 'Code invalide (2 à 20 caractères : lettres, chiffres, _ -)' using errcode='22023'; end if;
 if char_length(btrim(coalesce(p_nom,''))) not between 2 and 120 then raise exception 'Nom du centre obligatoire (2 à 120 caractères)' using errcode='22023'; end if;
 perform pg_advisory_xact_lock(hashtextextended('ec_centre:'||v_c::text,0));
 select * into v from public.centres_etat_civil where commune_id=v_c and code=v_code for update;
 if v.id is null and not exists(select 1 from public.centres_etat_civil where commune_id=v_c) then v_prin:=true; end if;
 if v.id is not null and v.principal and not v_prin then raise exception 'Le centre principal ne se rétrograde pas : désignez d''abord un autre centre principal' using errcode='22023'; end if;
 if v_prin and not v_act then raise exception 'Un centre principal doit être actif' using errcode='22023'; end if;
 if v_prin then update public.centres_etat_civil set principal=false where commune_id=v_c and principal and code<>v_code; end if;
 if v.id is null then
  insert into public.centres_etat_civil(commune_id,code,nom,adresse,principal,actif) values(v_c,v_code,btrim(p_nom),nullif(btrim(p_adresse),''),v_prin,v_act) returning id into v_id;
 else
  update public.centres_etat_civil set nom=btrim(p_nom),adresse=nullif(btrim(p_adresse),''),principal=v_prin,actif=v_act where id=v.id; v_id:=v.id;
 end if;
 return v_id;
end $$;

create or replace function public.ec_rattacher_actes(p_actes uuid[], p_centre uuid, p_motif text default null) returns integer
language plpgsql security definer set search_path='' as $$
declare v_c uuid:=private.ec_acteur(array['maire','adjoint','etat_civil']); n integer:=0; a uuid; v_cur uuid; v_ids uuid[];
begin
 if p_actes is null or cardinality(p_actes)=0 then raise exception 'Aucun acte sélectionné' using errcode='22023'; end if;
 if cardinality(p_actes)>500 then raise exception '500 actes au maximum par opération' using errcode='22023'; end if;
 if not exists(select 1 from public.centres_etat_civil where id=p_centre and commune_id=v_c and actif) then raise exception 'Centre introuvable ou inactif' using errcode='P0002'; end if;
 select array_agg(distinct x) into v_ids from unnest(p_actes) x;
 if (select count(*) from public.actes_etat_civil where id=any(v_ids) and commune_id=v_c)<>cardinality(v_ids) then raise exception 'Acte introuvable pour cette commune' using errcode='P0002'; end if;
 foreach a in array v_ids loop
  select centre_id into v_cur from public.actes_ec_rattachements where acte_id=a order by seq desc limit 1;
  if v_cur is distinct from p_centre then
   insert into public.actes_ec_rattachements(commune_id,acte_id,centre_id,motif) values(v_c,a,p_centre,nullif(left(btrim(coalesce(p_motif,'')),500),''));
   n:=n+1;
  end if;
 end loop;
 return n;
end $$;

create or replace function public.ec_second_exemplaire(p_acte uuid, p_depose_le date, p_destinataire text, p_motif text default null) returns uuid
language plpgsql security definer set search_path='' as $$
declare v_c uuid:=private.ec_acteur(array['maire','adjoint','etat_civil','secretariat']); v_id uuid; l record;
begin
 if p_depose_le is null then raise exception 'Date de dépôt obligatoire' using errcode='22023'; end if;
 perform pg_advisory_xact_lock(hashtextextended('ec_second:'||coalesce(p_acte::text,''),0));
 if not exists(select 1 from public.actes_etat_civil where id=p_acte and commune_id=v_c) then raise exception 'Acte introuvable pour cette commune' using errcode='P0002'; end if;
 select depose_le,destinataire into l from public.actes_ec_seconds_exemplaires where acte_id=p_acte order by seq desc limit 1;
 if l.depose_le=p_depose_le and l.destinataire=btrim(coalesce(p_destinataire,'')) then raise exception 'Ce dépôt est déjà enregistré à l''identique' using errcode='22023'; end if;
 insert into public.actes_ec_seconds_exemplaires(commune_id,acte_id,depose_le,destinataire,motif)
 values(v_c,p_acte,p_depose_le,btrim(coalesce(p_destinataire,'')),nullif(left(btrim(coalesce(p_motif,'')),500),'')) returning id into v_id;
 return v_id;
end $$;

-- Alertes (lecture seule) : déclaration tardive, déclaration non renseignée, second exemplaire non déposé. Délai NULL = règle désactivée.
create or replace function public.ec_alertes(p_type text default null) returns table(
 genre text, acte_id uuid, type_acte text, numero_acte text, annee_acte integer, date_evenement date, mode_inscription text, ecart_jours integer, delai_jours integer)
language plpgsql stable security definer set search_path='' as $$
declare v_c uuid:=private.ec_acteur(array['maire','adjoint','etat_civil','secretariat','agent']); p public.ec_parametres;
begin
 if p_type is not null and p_type not in('declaration_tardive','declaration_non_renseignee','second_exemplaire_manquant') then raise exception 'Type d''alerte inconnu' using errcode='22023'; end if;
 select * into p from public.ec_parametres where commune_id=v_c;
 return query
 select g.genre,g.acte_id,g.type_acte,g.numero_acte,g.annee_acte,g.date_evenement,g.mode_inscription,g.ecart,g.delai from (
  select 'declaration_tardive'::text genre,a.id acte_id,a.type_acte,a.numero_acte,a.annee_acte,a.date_evenement,a.mode_inscription,(a.date_declaration-a.date_evenement) ecart,d.delai
  from public.actes_etat_civil a cross join lateral (select case a.type_acte when 'naissance' then p.delai_declaration_naissance_jours when 'deces' then p.delai_declaration_deces_jours end delai) d
  where a.commune_id=v_c and d.delai is not null and a.date_declaration is not null and (a.date_declaration-a.date_evenement)>d.delai
  union all
  select 'declaration_non_renseignee',a.id,a.type_acte,a.numero_acte,a.annee_acte,a.date_evenement,a.mode_inscription,(current_date-a.date_evenement),d.delai
  from public.actes_etat_civil a cross join lateral (select case a.type_acte when 'naissance' then p.delai_declaration_naissance_jours when 'deces' then p.delai_declaration_deces_jours end delai) d
  where a.commune_id=v_c and d.delai is not null and a.date_declaration is null and a.mode_inscription='ordinaire' and (current_date-a.date_evenement)>d.delai
  union all
  select 'second_exemplaire_manquant',a.id,a.type_acte,a.numero_acte,a.annee_acte,a.date_evenement,a.mode_inscription,(current_date-(a.signe_le at time zone 'Africa/Dakar')::date),p.delai_second_exemplaire_jours
  from public.actes_etat_civil a
  where a.commune_id=v_c and p.delai_second_exemplaire_jours is not null and a.signe_le is not null
   and (current_date-(a.signe_le at time zone 'Africa/Dakar')::date)>p.delai_second_exemplaire_jours
   and not exists(select 1 from public.actes_ec_seconds_exemplaires s where s.acte_id=a.id)
 ) g where p_type is null or g.genre=p_type order by g.genre,g.annee_acte,g.numero_acte,g.acte_id;
end $$;

do $$ declare f text;
begin
 foreach f in array array['public.ec_parametres_definir(integer,integer,integer)','public.centre_ec_definir(text,text,text,boolean,boolean)','public.ec_rattacher_actes(uuid[],uuid,text)','public.ec_second_exemplaire(uuid,date,text,text)','public.ec_alertes(text)'] loop
  execute format('revoke all on function %s from public, anon',f);
  execute format('grant execute on function %s to authenticated',f);
 end loop;
end $$;
