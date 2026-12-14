-- Signalements de naissances et décès par les chefs de village / délégués de quartier.
-- Un signalement N'EST PAS une déclaration ni un acte d'état civil (Code de la famille) : il alerte le centre, qui fait déclarer.
-- Aucun lien avec le registre d'état civil (suspendu). Données minimales (loi 2008-12) : jamais de cause de décès.
create table if not exists public.relais_etat_civil(
  id uuid primary key default gen_random_uuid(),
  commune_id uuid not null references public.communes(id) on delete cascade,
  nom text not null check (char_length(btrim(nom)) between 2 and 120),
  fonction text not null check (fonction in ('chef_village','delegue_quartier')),
  localite text not null check (char_length(btrim(localite)) between 2 and 120),
  telephone text not null unique check (telephone ~ '^[0-9]{9}$'),
  code_hash text not null,
  actif boolean not null default true,
  echecs int not null default 0,
  bloque_jusqu timestamptz,
  created_at timestamptz not null default now()
);
create table if not exists public.signalements_ec(
  id uuid primary key,
  commune_id uuid not null references public.communes(id) on delete cascade,
  relais_id uuid not null references public.relais_etat_civil(id),
  type text not null check (type in ('naissance','deces')),
  date_fait date not null,
  lieu text not null check (char_length(lieu) between 2 and 160),
  personne text check (char_length(personne) <= 160),
  sexe text check (sexe in ('M','F')),
  contact_nom text not null check (char_length(contact_nom) between 2 and 160),
  contact_tel text check (char_length(contact_tel) <= 20),
  statut text not null default 'signale' check (statut in ('signale','contacte','declare','classe')),
  created_at timestamptz not null default now()
);
create index if not exists signalements_ec_commune_idx on public.signalements_ec(commune_id, created_at desc);
create index if not exists signalements_ec_relais_idx on public.signalements_ec(relais_id, created_at);
create index if not exists relais_ec_commune_idx on public.relais_etat_civil(commune_id);

alter table public.relais_etat_civil enable row level security;
alter table public.signalements_ec enable row level security;
revoke all on public.relais_etat_civil, public.signalements_ec from anon, authenticated;
grant select (id,commune_id,nom,fonction,localite,telephone,actif,created_at) on public.relais_etat_civil to authenticated;
grant select on public.signalements_ec to authenticated;
grant update (statut) on public.signalements_ec to authenticated;

do $$ declare t text; begin
  foreach t in array array['relais_etat_civil','signalements_ec'] loop
    execute format('drop policy if exists %I on public.%I', t||'_lecture', t);
    execute format('create policy %I on public.%I for select to authenticated using ((select private.my_role()) in (''maire'',''adjoint'',''secretariat'',''etat_civil'',''agent'') and commune_id = (select private.my_commune()))', t||'_lecture', t);
    execute format('drop policy if exists isolation_commune on public.%I', t);
    execute format('create policy isolation_commune on public.%I as restrictive for all to authenticated using (commune_id = (select private.my_commune()))', t);
    execute format('drop policy if exists bloque_anonymes on public.%I', t);
    execute format('create policy bloque_anonymes on public.%I as restrictive for all to authenticated using (coalesce(((select auth.jwt())->>''is_anonymous'')::boolean,false)=false)', t);
    execute format('drop policy if exists maintenance_serveur on public.%I', t);
    execute format('create policy maintenance_serveur on public.%I as restrictive for all to authenticated using ((select private.hors_maintenance()))', t);
  end loop;
end $$;
drop policy if exists signalements_ec_suivi on public.signalements_ec;
create policy signalements_ec_suivi on public.signalements_ec for update to authenticated
  using ((select private.my_role()) in ('maire','secretariat','etat_civil','agent') and commune_id = (select private.my_commune()))
  with check ((select private.my_role()) in ('maire','secretariat','etat_civil','agent') and commune_id = (select private.my_commune()));

-- Création (p_id null) ou nouveau code / activation d'un relais. Le code n'est renvoyé qu'une fois.
create or replace function public.sigec_relais(p_id uuid, p_nom text, p_fonction text, p_localite text, p_tel text, p_actif boolean)
returns text language plpgsql security definer set search_path = '' as $$
declare c uuid := private.my_commune(); code text;
begin
  if c is null or coalesce(private.my_role()::text,'') not in ('maire','secretariat','etat_civil') then raise exception 'Droits insuffisants'; end if;
  if p_id is not null and p_actif is false then
    update public.relais_etat_civil set actif = false where id = p_id and commune_id = c;
    return null;
  end if;
  code := lpad(((('x'||encode(extensions.gen_random_bytes(4),'hex'))::bit(32)::bigint) % 100000000)::text, 8, '0');
  if p_id is null then
    insert into public.relais_etat_civil(commune_id,nom,fonction,localite,telephone,code_hash)
    values (c, btrim(p_nom), p_fonction, btrim(p_localite), right(regexp_replace(p_tel,'\D','','g'),9), extensions.crypt(code, extensions.gen_salt('bf')));
  else
    update public.relais_etat_civil set code_hash = extensions.crypt(code, extensions.gen_salt('bf')), actif = true, echecs = 0, bloque_jusqu = null
    where id = p_id and commune_id = c;
    if not found then raise exception 'Relais introuvable'; end if;
  end if;
  return code;
end $$;

-- Envoi depuis le mobile. Retourne un jsonb (pas d'exception sur code faux : le compteur d'échecs doit être conservé).
create or replace function public.sigec_signaler(p_tel text, p_code text, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.relais_etat_civil; d date;
begin
  select * into r from public.relais_etat_civil where telephone = right(regexp_replace(coalesce(p_tel,''),'\D','','g'),9) and actif for update;
  if not found or r.bloque_jusqu > now() then return jsonb_build_object('ok',false,'message','Accès refusé. Vérifiez vos identifiants ou réessayez dans 15 minutes.'); end if;
  if extensions.crypt(coalesce(p_code,''), r.code_hash) <> r.code_hash then
    update public.relais_etat_civil set echecs = case when echecs >= 4 then 0 else echecs + 1 end,
      bloque_jusqu = case when echecs >= 4 then now() + interval '15 minutes' end where id = r.id;
    return jsonb_build_object('ok',false,'message','Accès refusé. Vérifiez vos identifiants ou réessayez dans 15 minutes.');
  end if;
  update public.relais_etat_civil set echecs = 0 where id = r.id;
  if (select count(*) from public.signalements_ec where relais_id = r.id and created_at > now() - interval '1 day') >= 30 then
    return jsonb_build_object('ok',false,'message','Limite quotidienne atteinte.');
  end if;
  begin
    d := (p->>'date_fait')::date;
    if d is null or d > current_date or d < current_date - 366 then raise exception 'date'; end if;
    insert into public.signalements_ec(id,commune_id,relais_id,type,date_fait,lieu,personne,sexe,contact_nom,contact_tel)
    values ((p->>'id')::uuid, r.commune_id, r.id, p->>'type', d, btrim(p->>'lieu'), nullif(btrim(p->>'personne'),''),
      nullif(p->>'sexe',''), btrim(p->>'contact_nom'), nullif(btrim(p->>'contact_tel'),''))
    on conflict (id) do nothing;
  exception when others then
    return jsonb_build_object('ok',false,'message','Informations incomplètes ou invalides.');
  end;
  return jsonb_build_object('ok',true);
end $$;
revoke all on function public.sigec_relais(uuid,text,text,text,text,boolean), public.sigec_signaler(text,text,jsonb) from public, anon;
grant execute on function public.sigec_relais(uuid,text,text,text,text,boolean) to authenticated;
grant execute on function public.sigec_signaler(text,text,jsonb) to anon, authenticated;
