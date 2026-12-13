-- Module optionnel « SunuTaxe » (collecte terrain des taxes sur commerces) — ADDITIF.
-- Activé par commune par l'équipe plateforme (option d'abonnement, forfait fixe, jamais de % sur les taxes).
-- Réutilise : private.my_commune/my_role, taxes_locales, regisseurs, private.regie_num/regie_log, private.limiter, private.audit.
-- Aucune table existante modifiée.

create table if not exists public.commune_modules (
  id uuid primary key default gen_random_uuid(),
  commune_id uuid not null references public.communes(id) on delete cascade,
  code text not null check (code in ('sunutaxe')),
  actif boolean not null default false,
  active_le timestamptz,
  active_par uuid,
  unique (commune_id, code)
);
alter table public.commune_modules enable row level security;
revoke all on public.commune_modules from anon, authenticated;
grant select on public.commune_modules to authenticated;
drop policy if exists commune_modules_lecture on public.commune_modules;
create policy commune_modules_lecture on public.commune_modules for select to authenticated
  using (commune_id = (select private.my_commune()));
drop trigger if exists audit_commune_modules on public.commune_modules;
create trigger audit_commune_modules after insert or update or delete on public.commune_modules
  for each row execute function private.audit();

create or replace function public.module_actif(p_code text) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((select m.actif from public.commune_modules m
    where m.commune_id = (select private.my_commune()) and m.code = p_code), false)
$$;
revoke all on function public.module_actif(text) from public, anon;
grant execute on function public.module_actif(text) to authenticated;

create or replace function public.saas_module_set(p_commune uuid, p_code text, p_actif boolean) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform private.pgarde(array['proprietaire','admin','finance']);
  if p_code is null or p_code not in ('sunutaxe') then raise exception 'Module inconnu'; end if;
  if p_commune is null or not exists (select 1 from public.communes where id = p_commune) then raise exception 'Mairie introuvable'; end if;
  insert into public.commune_modules(commune_id, code, actif, active_le, active_par)
  values (p_commune, p_code, coalesce(p_actif,false), case when p_actif then now() end, (select auth.uid()))
  on conflict (commune_id, code) do update
    set actif = excluded.actif, active_le = case when excluded.actif then now() else public.commune_modules.active_le end, active_par = excluded.active_par;
end $$;
revoke all on function public.saas_module_set(uuid, text, boolean) from public, anon;
grant execute on function public.saas_module_set(uuid, text, boolean) to authenticated;

-- accès : module actif pour MA commune + rôle autorisé
create or replace function private.st_acces(p_roles text[]) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((select m.actif from public.commune_modules m
           where m.commune_id = (select private.my_commune()) and m.code = 'sunutaxe'), false)
     and (select private.my_role())::text = any (p_roles)
$$;
revoke all on function private.st_acces(text[]) from public, anon;
grant execute on function private.st_acces(text[]) to authenticated;

create table if not exists public.st_commerces (
  id uuid primary key default gen_random_uuid(),
  commune_id uuid not null references public.communes(id) on delete cascade,
  nom text not null check (char_length(nom) between 2 and 120),
  exploitant text check (char_length(exploitant) <= 120),
  telephone text check (telephone ~ '^[0-9+ ]{6,20}$'),
  activite text check (char_length(activite) <= 80),
  taxe_id uuid references public.taxes_locales(id),
  adresse text check (char_length(adresse) <= 200),
  latitude double precision check (latitude between 12 and 17),
  longitude double precision check (longitude between -18 and -11),
  statut text not null default 'actif' check (statut in ('actif','ferme')),
  created_by uuid,
  created_at timestamptz not null default now()
);
create index if not exists st_commerces_commune on public.st_commerces(commune_id, statut);

create table if not exists public.st_echeances (
  id uuid primary key default gen_random_uuid(),
  commune_id uuid not null references public.communes(id) on delete cascade,
  commerce_id uuid not null references public.st_commerces(id) on delete cascade,
  taxe_id uuid references public.taxes_locales(id),
  periode text not null check (periode ~ '^[0-9]{4}(-[0-9]{2})?$'),
  montant numeric not null check (montant > 0 and montant <= 100000000),
  statut text not null default 'due' check (statut in ('due','payee')),
  created_at timestamptz not null default now(),
  unique (commerce_id, periode, taxe_id)
);
create index if not exists st_echeances_commune on public.st_echeances(commune_id, statut);

create table if not exists public.st_recus (
  id uuid primary key default gen_random_uuid(),
  commune_id uuid not null references public.communes(id) on delete cascade,
  commerce_id uuid not null references public.st_commerces(id),
  echeance_id uuid not null references public.st_echeances(id),
  numero text not null,
  code_verif text not null unique,
  montant numeric not null check (montant > 0),
  mode text not null check (mode in ('especes','quittance_tresor')),
  quittance_tresor text,
  cle_idem text,
  agent_id uuid not null,
  statut text not null default 'valide' check (statut in ('valide','annulation_demandee','annule')),
  annul_motif text check (char_length(annul_motif) <= 300),
  annul_demande_par uuid,
  annul_valide_par uuid,
  verse_le timestamptz,
  verse_ref text,
  verse_par uuid,
  created_at timestamptz not null default now(),
  unique (commune_id, numero),
  unique (commune_id, cle_idem),
  check (mode <> 'quittance_tresor' or quittance_tresor is not null)
);
create unique index if not exists st_recus_tresor_uniq on public.st_recus(commune_id, quittance_tresor) where quittance_tresor is not null and statut <> 'annule';
create index if not exists st_recus_commune on public.st_recus(commune_id, created_at desc);

create or replace function private.st_recus_immuable() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'DELETE' then raise exception 'Un reçu ne se supprime pas : demandez son annulation.'; end if;
  if new.numero is distinct from old.numero or new.code_verif is distinct from old.code_verif or new.montant is distinct from old.montant
     or new.mode is distinct from old.mode or new.commerce_id is distinct from old.commerce_id or new.echeance_id is distinct from old.echeance_id
     or new.commune_id is distinct from old.commune_id or new.agent_id is distinct from old.agent_id then
    raise exception 'Reçu non modifiable';
  end if;
  return new;
end $$;
revoke all on function private.st_recus_immuable() from public, anon, authenticated;
drop trigger if exists st_recus_immuable on public.st_recus;
create trigger st_recus_immuable before update or delete on public.st_recus for each row execute function private.st_recus_immuable();

do $$ declare t text; begin
  foreach t in array array['st_commerces','st_echeances','st_recus'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
    execute format('grant select on public.%I to authenticated', t);
    execute format('drop policy if exists %I on public.%I', t||'_lecture', t);
    execute format($p$create policy %I on public.%I for select to authenticated using (commune_id = (select private.my_commune()) and (select private.st_acces(array['agent','finances','comptable','maire','adjoint','admin_mairie','super_admin'])))$p$, t||'_lecture', t);
    execute format('drop trigger if exists %I on public.%I', 'audit_'||t, t);
    execute format('create trigger %I after insert or update or delete on public.%I for each row execute function private.audit()', 'audit_'||t, t);
  end loop;
end $$;

-- Commerce : créer / modifier
create or replace function public.st_commerce_enregistrer(p_id uuid, p_nom text, p_exploitant text, p_tel text, p_activite text,
  p_taxe uuid, p_adresse text, p_lat double precision, p_lng double precision, p_statut text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare v_c uuid := (select private.my_commune()); v_id uuid;
begin
  if not private.st_acces(array['agent','finances','maire','adjoint','admin_mairie','super_admin']) then raise exception 'Accès refusé'; end if;
  perform private.limiter('st_commerce:' || (select auth.uid())::text, 200, interval '1 hour');
  if p_taxe is not null and not exists (select 1 from public.taxes_locales where id = p_taxe and commune_id = v_c) then raise exception 'Taxe inconnue'; end if;
  if p_id is null then
    insert into public.st_commerces(commune_id, nom, exploitant, telephone, activite, taxe_id, adresse, latitude, longitude, statut, created_by)
    values (v_c, trim(p_nom), nullif(trim(p_exploitant),''), nullif(trim(p_tel),''), nullif(trim(p_activite),''), p_taxe, nullif(trim(p_adresse),''), p_lat, p_lng, coalesce(p_statut,'actif'), (select auth.uid()))
    returning id into v_id;
  else
    update public.st_commerces set nom = trim(p_nom), exploitant = nullif(trim(p_exploitant),''), telephone = nullif(trim(p_tel),''),
      activite = nullif(trim(p_activite),''), taxe_id = p_taxe, adresse = nullif(trim(p_adresse),''), latitude = p_lat, longitude = p_lng, statut = coalesce(p_statut,'actif')
    where id = p_id and commune_id = v_c returning id into v_id;
    if v_id is null then raise exception 'Commerce introuvable'; end if;
  end if;
  return v_id;
end $$;

-- Échéances d'une période (AAAA-MM pour les taxes mensuelles, AAAA pour les autres)
create or replace function public.st_generer_echeances(p_periode text) returns integer
language plpgsql security definer set search_path = '' as $$
declare v_c uuid := (select private.my_commune()); v_n integer;
begin
  if not private.st_acces(array['finances','maire','adjoint','admin_mairie','super_admin']) then raise exception 'Accès refusé'; end if;
  if p_periode is null or p_periode !~ '^[0-9]{4}(-(0[1-9]|1[0-2]))?$' then raise exception 'Période invalide (AAAA ou AAAA-MM)'; end if;
  perform private.limiter('st_ech:' || (select auth.uid())::text, 20, interval '1 hour');
  insert into public.st_echeances(commune_id, commerce_id, taxe_id, periode, montant)
  select c.commune_id, c.id, t.id, p_periode, t.montant_base
    from public.st_commerces c join public.taxes_locales t on t.id = c.taxe_id and t.commune_id = c.commune_id
   where c.commune_id = v_c and c.statut = 'actif' and t.montant_base > 0
     and ((length(p_periode) = 7 and t.periodicite = 'mensuel') or (length(p_periode) = 4 and t.periodicite <> 'mensuel'))
  on conflict (commerce_id, periode, taxe_id) do nothing;
  get diagnostics v_n = row_count;
  return v_n;
end $$;

-- Encaissement terrain (idempotent). Espèces : régisseur nommé + plafond. Sinon : n° de quittance du Trésor.
create or replace function public.st_encaisser(p_echeance uuid, p_mode text, p_quittance_tresor text, p_cle text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_c uuid := (select private.my_commune()); v_u uuid := (select auth.uid()); e public.st_echeances; r public.st_recus;
  v_reg public.regisseurs; v_detenu numeric; v_num text;
begin
  if not private.st_acces(array['agent','finances']) then raise exception 'Accès refusé'; end if;
  if p_mode not in ('especes','quittance_tresor') then raise exception 'Mode invalide'; end if;
  if p_cle is null or char_length(p_cle) not between 8 and 64 then raise exception 'Clé d''idempotence requise'; end if;
  perform private.limiter('st_enc:' || v_u::text, 600, interval '1 hour');
  select * into r from public.st_recus where commune_id = v_c and cle_idem = p_cle;
  if found then return jsonb_build_object('numero', r.numero, 'code_verif', r.code_verif, 'montant', r.montant, 'mode', r.mode, 'rejeu', true); end if;
  select * into e from public.st_echeances where id = p_echeance and commune_id = v_c for update;
  if not found then raise exception 'Échéance introuvable'; end if;
  if e.statut <> 'due' then raise exception 'Échéance déjà réglée'; end if;
  if p_mode = 'quittance_tresor' then
    if p_quittance_tresor is null or p_quittance_tresor !~ '^[A-Za-z0-9/._-]{3,40}$' then raise exception 'N° de quittance du Trésor invalide'; end if;
  else
    p_quittance_tresor := null;
    select * into v_reg from public.regisseurs where commune_id = v_c and agent_id = v_u and actif;
    if not found then raise exception 'Encaissement en espèces réservé au régisseur nommé.' using errcode = '55000'; end if;
    select coalesce(sum(montant),0) into v_detenu from public.st_recus
      where commune_id = v_c and agent_id = v_u and mode = 'especes' and statut <> 'annule' and verse_le is null;
    if v_detenu + e.montant > v_reg.plafond_encaisse then raise exception 'Plafond de la régie dépassé : versez d''abord.' using errcode = '55000'; end if;
  end if;
  v_num := private.regie_num(v_c, 'st_recu', 'ST');
  insert into public.st_recus(commune_id, commerce_id, echeance_id, numero, code_verif, montant, mode, quittance_tresor, cle_idem, agent_id)
  values (v_c, e.commerce_id, e.id, v_num, substr(replace(gen_random_uuid()::text,'-',''),1,16), e.montant, p_mode, p_quittance_tresor, p_cle, v_u)
  returning * into r;
  update public.st_echeances set statut = 'payee' where id = e.id;
  perform private.regie_log(v_c, 'st_encaissement', v_reg.id, v_num, jsonb_build_object('montant', e.montant, 'mode', p_mode));
  return jsonb_build_object('numero', r.numero, 'code_verif', r.code_verif, 'montant', r.montant, 'mode', r.mode, 'rejeu', false);
end $$;

create or replace function public.st_demander_annulation(p_recu uuid, p_motif text) returns void
language plpgsql security definer set search_path = '' as $$
declare v_c uuid := (select private.my_commune());
begin
  if not private.st_acces(array['agent','finances']) then raise exception 'Accès refusé'; end if;
  if p_motif is null or char_length(trim(p_motif)) < 5 then raise exception 'Motif obligatoire (5 caractères minimum)'; end if;
  update public.st_recus set statut = 'annulation_demandee', annul_motif = left(trim(p_motif),300), annul_demande_par = (select auth.uid())
   where id = p_recu and commune_id = v_c and statut = 'valide' and verse_le is null;
  if not found then raise exception 'Reçu introuvable, déjà versé ou déjà en cours d''annulation'; end if;
end $$;

create or replace function public.st_valider_annulation(p_recu uuid, p_accepter boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare v_c uuid := (select private.my_commune()); r public.st_recus;
begin
  if not private.st_acces(array['comptable','maire','adjoint','admin_mairie','super_admin']) then raise exception 'Accès refusé'; end if;
  select * into r from public.st_recus where id = p_recu and commune_id = v_c and statut = 'annulation_demandee' for update;
  if not found then raise exception 'Demande introuvable'; end if;
  if r.annul_demande_par = (select auth.uid()) then raise exception 'La validation doit venir d''une autre personne que le demandeur.'; end if;
  if p_accepter then
    update public.st_recus set statut = 'annule', annul_valide_par = (select auth.uid()) where id = r.id;
    update public.st_echeances set statut = 'due' where id = r.echeance_id;
  else
    update public.st_recus set statut = 'valide', annul_valide_par = null, annul_motif = null, annul_demande_par = null where id = r.id;
  end if;
  perform private.regie_log(v_c, case when p_accepter then 'st_annulation' else 'st_annulation_refusee' end, null, r.numero, '{}'::jsonb);
end $$;

-- Versement des espèces au Trésor/comptable (par quelqu'un d'autre que l'encaisseur)
create or replace function public.st_verser(p_recus uuid[], p_reference text) returns integer
language plpgsql security definer set search_path = '' as $$
declare v_c uuid := (select private.my_commune()); v_n integer;
begin
  if not private.st_acces(array['comptable','maire','adjoint','admin_mairie','super_admin']) then raise exception 'Accès refusé'; end if;
  if p_reference is null or char_length(trim(p_reference)) < 3 then raise exception 'Référence du versement obligatoire'; end if;
  if p_recus is null or cardinality(p_recus) = 0 or cardinality(p_recus) > 500 then raise exception 'Sélection invalide'; end if;
  update public.st_recus set verse_le = now(), verse_ref = left(trim(p_reference),80), verse_par = (select auth.uid())
   where commune_id = v_c and id = any (p_recus) and mode = 'especes' and statut = 'valide' and verse_le is null and agent_id <> (select auth.uid());
  get diagnostics v_n = row_count;
  perform private.regie_log(v_c, 'st_versement', null, left(trim(p_reference),80), jsonb_build_object('nb', v_n));
  return v_n;
end $$;

create or replace function public.st_resume() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_c uuid := (select private.my_commune());
begin
  if not private.st_acces(array['agent','finances','comptable','maire','adjoint','admin_mairie','super_admin']) then raise exception 'Accès refusé'; end if;
  return jsonb_build_object(
    'encaisse_jour', coalesce((select sum(montant) from public.st_recus where commune_id = v_c and statut <> 'annule' and created_at >= date_trunc('day', now())),0),
    'encaisse_mois', coalesce((select sum(montant) from public.st_recus where commune_id = v_c and statut <> 'annule' and created_at >= date_trunc('month', now())),0),
    'impayes_nb', (select count(*) from public.st_echeances where commune_id = v_c and statut = 'due'),
    'impayes_montant', coalesce((select sum(montant) from public.st_echeances where commune_id = v_c and statut = 'due'),0),
    'especes_a_verser', coalesce((select sum(montant) from public.st_recus where commune_id = v_c and mode = 'especes' and statut <> 'annule' and verse_le is null),0),
    'annulations_en_attente', (select count(*) from public.st_recus where commune_id = v_c and statut = 'annulation_demandee'));
end $$;

-- Vérification publique d'un reçu (QR) : aucune liste, aucun nom de commerçant
create or replace function public.st_verifier_recu(p_code text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare r record;
begin
  if p_code is null or p_code !~ '^[0-9a-f]{16}$' then return jsonb_build_object('valide', false); end if;
  perform private.limiter('st_verif', 600, interval '1 minute');
  select s.numero, s.montant, s.mode, s.statut, s.created_at, c.nom as commune into r
    from public.st_recus s join public.communes c on c.id = s.commune_id where s.code_verif = p_code;
  if not found then return jsonb_build_object('valide', false); end if;
  return jsonb_build_object('valide', r.statut <> 'annule', 'statut', r.statut, 'numero', r.numero, 'montant', r.montant, 'mode', r.mode, 'commune', r.commune, 'date', r.created_at);
end $$;

do $$ declare f text; begin
  foreach f in array array['st_commerce_enregistrer(uuid,text,text,text,text,uuid,text,double precision,double precision,text)','st_generer_echeances(text)',
    'st_encaisser(uuid,text,text,text)','st_demander_annulation(uuid,text)','st_valider_annulation(uuid,boolean)','st_verser(uuid[],text)','st_resume()','st_verifier_recu(text)'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
end $$;
grant execute on function public.st_verifier_recu(text) to anon;
