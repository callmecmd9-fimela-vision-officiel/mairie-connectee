-- APPLIQUÉE en production le 2026-11-29 (version 20261128131000), enregistrée dans supabase_migrations.
-- P4 — Régie de recettes (encaissement d'espèces en mairie). PROPOSÉE, NON APPLIQUÉE.
-- Additive : 4 tables, 2 vues, 1 trigger de garde sur paiements_taxes (inactif tant que la commune n'active pas « regie_obligatoire »), RPC.
-- Aucun DROP / DELETE / ALTER de table existante ; encaisser_demande(uuid,numeric,text,text), rapprochements_caisse, quittances, paiements_taxes ne sont pas modifiées.
-- Testée uniquement sur PostgreSQL local ou jetable (tests/postgres/regie-recettes-integration.sh), jamais en production.
-- Dépend de : private.my_role / my_commune / hors_maintenance / audit, public.compteurs, paiements_taxes, profiles, parametres_systeme, encaisser_demande (4 arguments), rôle « comptable ».
-- Règles métier (plafond d'encaisse, périodicité des versements, acte de nomination, reçus) : à faire valider par le comptable public de la commune ; rien n'est affirmé ici.
--
-- Circuit : le maire nomme un régisseur (agent au rôle « finances ») avec un plafond d'encaisse → le régisseur encaisse via encaisser_especes (reçu RE-AAAA-NNNNNN,
-- appel à encaisser_demande, blocage au-delà du plafond) → il déclare un versement (bordereau VR-AAAA-NNNNNN) → le comptable le confirme → l'encaisse détenue baisse.
-- Journal d'audit append-only (regie_journal). Tant que « regie_obligatoire » n'est pas activé, le guichet actuel (encaisser_demande direct) continue de fonctionner.

-- 1) Tables --------------------------------------------------------------------------------------------------------
create table if not exists public.regisseurs(
  id uuid primary key default gen_random_uuid(),
  commune_id uuid not null references public.communes(id) on delete cascade,
  agent_id uuid not null,
  plafond_encaisse numeric(15,2) not null check (plafond_encaisse > 0 and plafond_encaisse < 1e13),
  reference_nomination text check (reference_nomination is null or char_length(btrim(reference_nomination)) between 1 and 200),
  actif boolean not null default true,
  nomme_par uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
comment on table public.regisseurs is 'Régisseurs de recettes : agent (rôle finances) + plafond d''encaisse. Jamais supprimé (désactivation seulement, refusée tant que de l''encaisse reste à verser).';
create unique index if not exists regisseurs_agent_actif_uidx on public.regisseurs(commune_id, agent_id) where actif;
create index if not exists regisseurs_commune_idx on public.regisseurs(commune_id);

create table if not exists public.versements_regie(
  id uuid primary key default gen_random_uuid(),
  commune_id uuid not null references public.communes(id) on delete cascade,
  regisseur_id uuid not null references public.regisseurs(id),
  agent_id uuid not null,
  num_bordereau text not null,
  montant numeric(15,2) not null check (montant > 0 and montant < 1e13),
  nb_recus integer not null check (nb_recus > 0),
  statut text not null default 'declare' check (statut in ('declare', 'confirme')),
  declare_le timestamptz not null default now(),
  confirme_par uuid,
  confirme_le timestamptz,
  reference_comptable text check (reference_comptable is null or char_length(btrim(reference_comptable)) between 1 and 80),
  unique (commune_id, num_bordereau),
  check ((statut = 'confirme') = (confirme_par is not null and confirme_le is not null and reference_comptable is not null))
);
comment on table public.versements_regie is 'Versement des espèces du régisseur au comptable : déclaré par le régisseur, confirmé par le comptable (référence du récépissé comptable).';
create index if not exists versements_regie_commune_idx on public.versements_regie(commune_id, declare_le desc);

create table if not exists public.encaissements_especes(
  id uuid primary key default gen_random_uuid(),
  commune_id uuid not null references public.communes(id) on delete cascade,
  regisseur_id uuid not null references public.regisseurs(id),
  agent_id uuid not null,
  paiement_id uuid not null unique references public.paiements_taxes(id),
  demande_id uuid,
  num_recu text not null,
  montant numeric(15,2) not null check (montant > 0 and montant < 1e13),
  encaisse_le timestamptz not null default now(),
  versement_id uuid references public.versements_regie(id),
  unique (commune_id, num_recu)
);
comment on table public.encaissements_especes is 'Reçus espèces numérotés (RE-AAAA-NNNNNN, sans trou : le compteur est dans la même transaction que l''encaissement). Seul versement_id évolue, une fois.';
create index if not exists encaissements_especes_reg_idx on public.encaissements_especes(regisseur_id, versement_id);
create index if not exists encaissements_especes_jour_idx on public.encaissements_especes(commune_id, encaisse_le desc);

create table if not exists public.regie_journal(
  id bigint generated always as identity primary key,
  commune_id uuid not null references public.communes(id) on delete cascade,
  user_id uuid,
  role text,
  action text not null,
  regisseur_id uuid,
  reference text,
  detail jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);
comment on table public.regie_journal is 'Journal d''audit de la régie, append-only (aucune modification ni suppression). Les refus de plafond ne sont pas journalisés : la transaction est annulée.';
create index if not exists regie_journal_commune_idx on public.regie_journal(commune_id, created_at desc);

-- 2) Gardes (immuabilité) ------------------------------------------------------------------------------------------
create or replace function public.regie_no_change() returns trigger language plpgsql set search_path = '' as $$
begin
  raise exception 'Régie de recettes : modification, suppression et TRUNCATE interdits sur %.', tg_table_name using errcode = '55000';
end $$;
revoke all on function public.regie_no_change() from public, anon, authenticated;

create or replace function public.regie_garde_encaissement() returns trigger language plpgsql set search_path = '' as $$
begin
  if coalesce(current_setting('app.regie_rpc', true), '') <> '1' then
    raise exception 'Modification refusée hors des RPC de la régie.' using errcode = '42501';
  end if;
  if old.versement_id is not null or new.versement_id is null
     or (to_jsonb(new) - 'versement_id') is distinct from (to_jsonb(old) - 'versement_id') then
    raise exception 'Un reçu espèces ne se modifie pas (seul son rattachement à un versement, une fois).' using errcode = '55000';
  end if;
  return new;
end $$;
revoke all on function public.regie_garde_encaissement() from public, anon, authenticated;

create or replace function public.regie_garde_versement() returns trigger language plpgsql set search_path = '' as $$
begin
  if coalesce(current_setting('app.regie_rpc', true), '') <> '1' then
    raise exception 'Modification refusée hors des RPC de la régie.' using errcode = '42501';
  end if;
  if old.statut <> 'declare' or new.statut <> 'confirme'
     or (to_jsonb(new) - 'statut' - 'confirme_par' - 'confirme_le' - 'reference_comptable')
        is distinct from (to_jsonb(old) - 'statut' - 'confirme_par' - 'confirme_le' - 'reference_comptable') then
    raise exception 'Un versement ne passe que de « déclaré » à « confirmé », une seule fois.' using errcode = '55000';
  end if;
  return new;
end $$;
revoke all on function public.regie_garde_versement() from public, anon, authenticated;

drop trigger if exists trg_regie_enc_maj on public.encaissements_especes;
create trigger trg_regie_enc_maj before update on public.encaissements_especes for each row execute function public.regie_garde_encaissement();
drop trigger if exists trg_regie_vers_maj on public.versements_regie;
create trigger trg_regie_vers_maj before update on public.versements_regie for each row execute function public.regie_garde_versement();
drop trigger if exists trg_regie_enc_del on public.encaissements_especes;
create trigger trg_regie_enc_del before delete on public.encaissements_especes for each row execute function public.regie_no_change();
drop trigger if exists trg_regie_vers_del on public.versements_regie;
create trigger trg_regie_vers_del before delete on public.versements_regie for each row execute function public.regie_no_change();
drop trigger if exists trg_regie_reg_del on public.regisseurs;
create trigger trg_regie_reg_del before delete on public.regisseurs for each row execute function public.regie_no_change();
drop trigger if exists trg_regie_jou_maj on public.regie_journal;
create trigger trg_regie_jou_maj before update or delete on public.regie_journal for each row execute function public.regie_no_change();
drop trigger if exists trg_regie_enc_trunc on public.encaissements_especes;
create trigger trg_regie_enc_trunc before truncate on public.encaissements_especes for each statement execute function public.regie_no_change();
drop trigger if exists trg_regie_vers_trunc on public.versements_regie;
create trigger trg_regie_vers_trunc before truncate on public.versements_regie for each statement execute function public.regie_no_change();
drop trigger if exists trg_regie_reg_trunc on public.regisseurs;
create trigger trg_regie_reg_trunc before truncate on public.regisseurs for each statement execute function public.regie_no_change();
drop trigger if exists trg_regie_jou_trunc on public.regie_journal;
create trigger trg_regie_jou_trunc before truncate on public.regie_journal for each statement execute function public.regie_no_change();

-- audit générique existant (audit_log) sur les tables à identifiant uuid
drop trigger if exists audit_regisseurs on public.regisseurs;
create trigger audit_regisseurs after insert or update or delete on public.regisseurs for each row execute function private.audit();
drop trigger if exists audit_encaissements_especes on public.encaissements_especes;
create trigger audit_encaissements_especes after insert or update or delete on public.encaissements_especes for each row execute function private.audit();
drop trigger if exists audit_versements_regie on public.versements_regie;
create trigger audit_versements_regie after insert or update or delete on public.versements_regie for each row execute function private.audit();

-- 3) Outils internes -----------------------------------------------------------------------------------------------
create or replace function private.regie_num(p_commune uuid, p_cle text, p_prefix text) returns text
language plpgsql security definer set search_path = '' as $$
declare v_a integer := extract(year from (now() at time zone 'UTC'))::integer; v_n integer;
begin
  insert into public.compteurs(commune_id, cle, annee, n) values (p_commune, p_cle, v_a, 1)
  on conflict (commune_id, cle, annee) do update set n = public.compteurs.n + 1
  returning n into v_n;
  return p_prefix || '-' || v_a::text || '-' || lpad(v_n::text, 6, '0');
end $$;
revoke all on function private.regie_num(uuid, text, text) from public, anon, authenticated;

create or replace function private.regie_log(p_commune uuid, p_action text, p_regisseur uuid, p_ref text, p_detail jsonb) returns void
language plpgsql security definer set search_path = '' as $$
begin
  insert into public.regie_journal(commune_id, user_id, role, action, regisseur_id, reference, detail)
  values (p_commune, (select auth.uid()), (select private.my_role()), p_action, p_regisseur, p_ref, coalesce(p_detail, '{}'::jsonb));
end $$;
revoke all on function private.regie_log(uuid, text, uuid, text, jsonb) from public, anon, authenticated;

create or replace function private.regie_detenu(p_regisseur uuid) returns numeric
language sql stable security definer set search_path = '' as $$
  select coalesce(sum(e.montant), 0)
    from public.encaissements_especes e left join public.versements_regie v on v.id = e.versement_id
   where e.regisseur_id = p_regisseur and (e.versement_id is null or v.statut <> 'confirme')
$$;
revoke all on function private.regie_detenu(uuid) from public, anon, authenticated;

-- 4) Garde sur paiements_taxes : si la commune a activé « regie_obligatoire », un encaissement espèces ne passe que par encaisser_especes ------------
create or replace function public.regie_garde_paiement() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.source = 'guichet' and new.statut = 'paye'
     and coalesce(current_setting('app.regie_rpc', true), '') <> '1'
     and exists (select 1 from public.parametres_systeme p where p.commune_id = new.commune_id::text and p.cle = 'regie_obligatoire' and p.valeur = 'true'::jsonb) then
    raise exception 'Cette commune impose la régie de recettes : encaissez les espèces via encaisser_especes (régisseur nommé, plafond respecté).' using errcode = '55000';
  end if;
  return new;
end $$;
revoke all on function public.regie_garde_paiement() from public, anon, authenticated;
drop trigger if exists ptx_regie_garde on public.paiements_taxes;
create trigger ptx_regie_garde before insert on public.paiements_taxes for each row execute function public.regie_garde_paiement();

-- 5) RPC -----------------------------------------------------------------------------------------------------------
create or replace function public.regie_agents_eligibles() returns table(agent_id uuid, agent_nom text)
language plpgsql stable security definer set search_path = '' as $$
begin
  if (select private.my_role()) is distinct from 'maire' then raise exception 'Accès refusé : réservé au maire.' using errcode = '42501'; end if;
  return query select p.id, p.nom::text from public.profiles p
    where p.commune_id = (select private.my_commune()) and p.role::text = 'finances' and coalesce(p.actif, true) order by p.nom;
end $$;

create or replace function public.regie_nommer(p_agent uuid, p_plafond numeric, p_reference text default null) returns public.regisseurs
language plpgsql security definer set search_path = '' as $$
declare v_uid uuid := (select auth.uid()); v_commune uuid := (select private.my_commune()); v_ref text := nullif(btrim(coalesce(p_reference, '')), ''); v_r public.regisseurs;
begin
  if v_uid is null then raise exception 'Authentification requise.' using errcode = '28000'; end if;
  if coalesce(((select auth.jwt()) ->> 'is_anonymous')::boolean, false) then raise exception 'Les comptes anonymes ne peuvent pas nommer de régisseur.' using errcode = '42501'; end if;
  if not (select private.hors_maintenance()) then raise exception 'Plateforme en maintenance.' using errcode = '55000'; end if;
  if v_commune is null or (select private.my_role()) is distinct from 'maire' then raise exception 'Accès refusé : seul le maire nomme un régisseur.' using errcode = '42501'; end if;
  if p_plafond is null or p_plafond <= 0 or p_plafond >= 1e13 then raise exception 'Plafond d''encaisse invalide.' using errcode = '22023'; end if;
  if v_ref is not null and char_length(v_ref) > 200 then raise exception 'Référence de nomination trop longue (200 caractères maximum).' using errcode = '22023'; end if;
  if not exists (select 1 from public.profiles p where p.id = p_agent and p.commune_id = v_commune and p.role::text = 'finances' and coalesce(p.actif, true)) then
    raise exception 'L''agent doit être un compte actif de votre commune au rôle « finances ».' using errcode = '22023';
  end if;
  begin
    insert into public.regisseurs(commune_id, agent_id, plafond_encaisse, reference_nomination, nomme_par) values (v_commune, p_agent, p_plafond, v_ref, v_uid) returning * into v_r;
  exception when unique_violation then
    raise exception 'Cet agent est déjà régisseur actif.' using errcode = '23505';
  end;
  perform private.regie_log(v_commune, 'nomination', v_r.id, v_ref, jsonb_build_object('agent', p_agent, 'plafond', p_plafond));
  return v_r;
end $$;

create or replace function public.regie_modifier(p_id uuid, p_plafond numeric, p_actif boolean) returns public.regisseurs
language plpgsql security definer set search_path = '' as $$
declare v_uid uuid := (select auth.uid()); v_commune uuid := (select private.my_commune()); v_old public.regisseurs; v_r public.regisseurs; v_detenu numeric;
begin
  if v_uid is null then raise exception 'Authentification requise.' using errcode = '28000'; end if;
  if coalesce(((select auth.jwt()) ->> 'is_anonymous')::boolean, false) then raise exception 'Les comptes anonymes sont refusés.' using errcode = '42501'; end if;
  if not (select private.hors_maintenance()) then raise exception 'Plateforme en maintenance.' using errcode = '55000'; end if;
  if v_commune is null or (select private.my_role()) is distinct from 'maire' then raise exception 'Accès refusé : réservé au maire.' using errcode = '42501'; end if;
  if p_plafond is null or p_plafond <= 0 or p_plafond >= 1e13 or p_actif is null then raise exception 'Paramètres invalides.' using errcode = '22023'; end if;
  select * into v_old from public.regisseurs where id = p_id and commune_id = v_commune for update;
  if not found then raise exception 'Régisseur introuvable.' using errcode = 'P0002'; end if;
  v_detenu := private.regie_detenu(v_old.id);
  if v_old.actif and not p_actif and v_detenu > 0 then
    raise exception 'Désactivation refusée : % FCFA restent à verser au comptable.', v_detenu using errcode = '55000';
  end if;
  begin
    update public.regisseurs set plafond_encaisse = p_plafond, actif = p_actif, updated_at = now() where id = v_old.id returning * into v_r;
  exception when unique_violation then
    raise exception 'Cet agent est déjà régisseur actif.' using errcode = '23505';
  end;
  perform private.regie_log(v_commune, 'modification', v_r.id, null,
    jsonb_build_object('plafond_avant', v_old.plafond_encaisse, 'plafond_apres', v_r.plafond_encaisse, 'actif_avant', v_old.actif, 'actif_apres', v_r.actif, 'encaisse_detenue', v_detenu));
  return v_r;
end $$;

create or replace function public.regie_definir_obligatoire(p_valeur boolean) returns boolean
language plpgsql security definer set search_path = '' as $$
declare v_uid uuid := (select auth.uid()); v_commune uuid := (select private.my_commune());
begin
  if v_uid is null then raise exception 'Authentification requise.' using errcode = '28000'; end if;
  if coalesce(((select auth.jwt()) ->> 'is_anonymous')::boolean, false) then raise exception 'Les comptes anonymes sont refusés.' using errcode = '42501'; end if;
  if v_commune is null or (select private.my_role()) is distinct from 'maire' then raise exception 'Accès refusé : réservé au maire.' using errcode = '42501'; end if;
  if p_valeur is null then raise exception 'Valeur invalide.' using errcode = '22023'; end if;
  if p_valeur and not exists (select 1 from public.regisseurs r where r.commune_id = v_commune and r.actif) then
    raise exception 'Nommez d''abord au moins un régisseur actif : sinon plus aucun encaissement espèces ne serait possible.' using errcode = '55000';
  end if;
  insert into public.parametres_systeme(commune_id, cle, valeur, updated_at, updated_by) values (v_commune::text, 'regie_obligatoire', to_jsonb(p_valeur), now(), v_uid)
  on conflict (commune_id, cle) do update set valeur = excluded.valeur, updated_at = now(), updated_by = v_uid;
  perform private.regie_log(v_commune, case when p_valeur then 'regie_obligatoire_activee' else 'regie_obligatoire_desactivee' end, null, null, '{}'::jsonb);
  return p_valeur;
end $$;

create or replace function public.encaisser_especes(p_demande uuid, p_montant numeric) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid()); v_commune uuid := (select private.my_commune());
  v_reg public.regisseurs; v_detenu numeric; v_recu text; v_quit text; v_pid uuid; v_dem uuid;
begin
  if v_uid is null then raise exception 'Authentification requise.' using errcode = '28000'; end if;
  if coalesce(((select auth.jwt()) ->> 'is_anonymous')::boolean, false) then raise exception 'Les comptes anonymes ne peuvent pas encaisser.' using errcode = '42501'; end if;
  if not (select private.hors_maintenance()) then raise exception 'Plateforme en maintenance : encaissement impossible pour le moment.' using errcode = '55000'; end if;
  if v_commune is null or (select private.my_role()) is distinct from 'finances' then raise exception 'Accès refusé : encaissement réservé aux finances.' using errcode = '42501'; end if;
  if p_demande is null or p_montant is null or p_montant <= 0 or p_montant >= 1e13 then raise exception 'Demande ou montant invalide.' using errcode = '22023'; end if;
  select * into v_reg from public.regisseurs where commune_id = v_commune and agent_id = v_uid and actif for update;
  if not found then raise exception 'Accès refusé : vous n''êtes pas régisseur actif de cette commune.' using errcode = '42501'; end if;
  v_detenu := private.regie_detenu(v_reg.id);
  if v_detenu + p_montant > v_reg.plafond_encaisse then
    raise exception 'Plafond d''encaisse atteint (% / % FCFA) : versez les espèces au comptable avant de poursuivre.', v_detenu, v_reg.plafond_encaisse using errcode = '55000';
  end if;
  v_recu := private.regie_num(v_commune, 'recu_especes', 'RE');
  perform set_config('app.regie_rpc', '1', true);
  v_quit := public.encaisser_demande(p_demande, p_montant, 'guichet', v_recu);
  select p.id, p.demande_id into v_pid, v_dem from public.paiements_taxes p where p.commune_id = v_commune and p.num_quittance = v_quit and p.ref_recu = v_recu;
  if v_pid is null then raise exception 'Encaissement non retrouvé (quittance %).', v_quit using errcode = 'XX000'; end if;
  insert into public.encaissements_especes(commune_id, regisseur_id, agent_id, paiement_id, demande_id, num_recu, montant)
  values (v_commune, v_reg.id, v_uid, v_pid, v_dem, v_recu, p_montant);
  perform private.regie_log(v_commune, 'encaissement', v_reg.id, v_recu,
    jsonb_build_object('montant', p_montant, 'quittance', v_quit, 'demande', p_demande, 'encaisse_apres', v_detenu + p_montant, 'plafond', v_reg.plafond_encaisse));
  perform set_config('app.regie_rpc', '0', true);
  return jsonb_build_object('num_recu', v_recu, 'num_quittance', v_quit, 'encaisse_detenue', v_detenu + p_montant, 'plafond', v_reg.plafond_encaisse);
end $$;

create or replace function public.regie_declarer_versement() returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid()); v_commune uuid := (select private.my_commune());
  v_reg public.regisseurs; v_n integer; v_tot numeric; v_num text; v_id uuid;
begin
  if v_uid is null then raise exception 'Authentification requise.' using errcode = '28000'; end if;
  if coalesce(((select auth.jwt()) ->> 'is_anonymous')::boolean, false) then raise exception 'Les comptes anonymes sont refusés.' using errcode = '42501'; end if;
  if not (select private.hors_maintenance()) then raise exception 'Plateforme en maintenance.' using errcode = '55000'; end if;
  if v_commune is null or (select private.my_role()) is distinct from 'finances' then raise exception 'Accès refusé : réservé au régisseur (finances).' using errcode = '42501'; end if;
  select * into v_reg from public.regisseurs where commune_id = v_commune and agent_id = v_uid and actif for update;
  if not found then raise exception 'Accès refusé : vous n''êtes pas régisseur actif de cette commune.' using errcode = '42501'; end if;
  select count(*), coalesce(sum(montant), 0) into v_n, v_tot from public.encaissements_especes where regisseur_id = v_reg.id and versement_id is null;
  if v_n = 0 then raise exception 'Aucune espèce à verser.' using errcode = '55000'; end if;
  v_num := private.regie_num(v_commune, 'versement_regie', 'VR');
  insert into public.versements_regie(commune_id, regisseur_id, agent_id, num_bordereau, montant, nb_recus) values (v_commune, v_reg.id, v_uid, v_num, v_tot, v_n) returning id into v_id;
  perform set_config('app.regie_rpc', '1', true);
  update public.encaissements_especes set versement_id = v_id where regisseur_id = v_reg.id and versement_id is null;
  perform set_config('app.regie_rpc', '0', true);
  perform private.regie_log(v_commune, 'versement_declare', v_reg.id, v_num, jsonb_build_object('montant', v_tot, 'nb_recus', v_n));
  return jsonb_build_object('id', v_id, 'num_bordereau', v_num, 'montant', v_tot, 'nb_recus', v_n);
end $$;

create or replace function public.regie_confirmer_versement(p_id uuid, p_reference text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid()); v_commune uuid := (select private.my_commune());
  v_ref text := nullif(btrim(coalesce(p_reference, '')), ''); v_v public.versements_regie;
begin
  if v_uid is null then raise exception 'Authentification requise.' using errcode = '28000'; end if;
  if coalesce(((select auth.jwt()) ->> 'is_anonymous')::boolean, false) then raise exception 'Les comptes anonymes sont refusés.' using errcode = '42501'; end if;
  if v_commune is null or (select private.my_role()) is distinct from 'comptable' then raise exception 'Accès refusé : seul le comptable confirme un versement.' using errcode = '42501'; end if;
  if v_ref is null or char_length(v_ref) > 80 then raise exception 'Référence du récépissé comptable obligatoire (80 caractères maximum).' using errcode = '22023'; end if;
  select * into v_v from public.versements_regie where id = p_id and commune_id = v_commune for update;
  if not found then raise exception 'Versement introuvable.' using errcode = 'P0002'; end if;
  if v_v.statut <> 'declare' then raise exception 'Ce versement est déjà confirmé.' using errcode = '55000'; end if;
  perform set_config('app.regie_rpc', '1', true);
  update public.versements_regie set statut = 'confirme', confirme_par = v_uid, confirme_le = now(), reference_comptable = v_ref where id = v_v.id;
  perform set_config('app.regie_rpc', '0', true);
  perform private.regie_log(v_commune, 'versement_confirme', v_v.regisseur_id, v_v.num_bordereau, jsonb_build_object('montant', v_v.montant, 'reference_comptable', v_ref));
  return jsonb_build_object('id', v_v.id, 'num_bordereau', v_v.num_bordereau, 'montant', v_v.montant);
end $$;

-- 6) Vues (droits de l'appelant : la RLS des tables s'applique) ------------------------------------------------------
create or replace view public.v_regie_encaisse with (security_invoker = true) as
select r.id as regisseur_id, r.commune_id, r.agent_id, r.plafond_encaisse, r.actif,
       coalesce(sum(e.montant) filter (where e.versement_id is null or v.statut <> 'confirme'), 0) as encaisse_detenue,
       coalesce(sum(e.montant) filter (where e.versement_id is null), 0) as a_declarer,
       count(e.id) filter (where e.versement_id is null or v.statut <> 'confirme') as nb_recus_detenus
  from public.regisseurs r
  left join public.encaissements_especes e on e.regisseur_id = r.id
  left join public.versements_regie v on v.id = e.versement_id
 group by r.id;

-- lien avec rapprochements_caisse : espèces encaissées en régie par jour (même fuseau UTC que le total attendu), à lire à côté du rapprochement du jour
create or replace view public.v_regie_jour with (security_invoker = true) as
select e.commune_id, (e.encaisse_le at time zone 'UTC')::date as jour, count(*) as nb_recus, sum(e.montant) as total_especes_regie
  from public.encaissements_especes e group by e.commune_id, (e.encaisse_le at time zone 'UTC')::date;

-- 7) RLS et droits -------------------------------------------------------------------------------------------------
alter table public.regisseurs enable row level security;
alter table public.versements_regie enable row level security;
alter table public.encaissements_especes enable row level security;
alter table public.regie_journal enable row level security;
revoke all on public.regisseurs, public.versements_regie, public.encaissements_especes, public.regie_journal from public, anon, authenticated;
grant select on public.regisseurs, public.versements_regie, public.encaissements_especes, public.regie_journal to authenticated;
revoke all on public.v_regie_encaisse, public.v_regie_jour from public, anon, authenticated;
grant select on public.v_regie_encaisse, public.v_regie_jour to authenticated;

drop policy if exists regisseurs_lecture on public.regisseurs;
create policy regisseurs_lecture on public.regisseurs for select to authenticated
  using ((select private.my_role()) in ('maire', 'finances', 'comptable') and commune_id = (select private.my_commune()));
drop policy if exists versements_regie_lecture on public.versements_regie;
create policy versements_regie_lecture on public.versements_regie for select to authenticated
  using (commune_id = (select private.my_commune()) and ((select private.my_role()) in ('maire', 'comptable') or agent_id = (select auth.uid())));
drop policy if exists encaissements_especes_lecture on public.encaissements_especes;
create policy encaissements_especes_lecture on public.encaissements_especes for select to authenticated
  using (commune_id = (select private.my_commune()) and ((select private.my_role()) in ('maire', 'comptable') or agent_id = (select auth.uid())));
drop policy if exists regie_journal_lecture on public.regie_journal;
create policy regie_journal_lecture on public.regie_journal for select to authenticated
  using ((select private.my_role()) in ('maire', 'comptable') and commune_id = (select private.my_commune()));

drop policy if exists isolation_commune on public.regisseurs;
create policy isolation_commune on public.regisseurs as restrictive for all to authenticated using (commune_id = (select private.my_commune())) with check (commune_id = (select private.my_commune()));
drop policy if exists isolation_commune on public.versements_regie;
create policy isolation_commune on public.versements_regie as restrictive for all to authenticated using (commune_id = (select private.my_commune())) with check (commune_id = (select private.my_commune()));
drop policy if exists isolation_commune on public.encaissements_especes;
create policy isolation_commune on public.encaissements_especes as restrictive for all to authenticated using (commune_id = (select private.my_commune())) with check (commune_id = (select private.my_commune()));
drop policy if exists isolation_commune on public.regie_journal;
create policy isolation_commune on public.regie_journal as restrictive for all to authenticated using (commune_id = (select private.my_commune())) with check (commune_id = (select private.my_commune()));
drop policy if exists bloque_anonymes_regisseurs on public.regisseurs;
create policy bloque_anonymes_regisseurs on public.regisseurs as restrictive for all to authenticated using (coalesce(((select auth.jwt()) ->> 'is_anonymous')::boolean, false) = false);
drop policy if exists bloque_anonymes_versements_regie on public.versements_regie;
create policy bloque_anonymes_versements_regie on public.versements_regie as restrictive for all to authenticated using (coalesce(((select auth.jwt()) ->> 'is_anonymous')::boolean, false) = false);
drop policy if exists bloque_anonymes_encaissements_especes on public.encaissements_especes;
create policy bloque_anonymes_encaissements_especes on public.encaissements_especes as restrictive for all to authenticated using (coalesce(((select auth.jwt()) ->> 'is_anonymous')::boolean, false) = false);
drop policy if exists bloque_anonymes_regie_journal on public.regie_journal;
create policy bloque_anonymes_regie_journal on public.regie_journal as restrictive for all to authenticated using (coalesce(((select auth.jwt()) ->> 'is_anonymous')::boolean, false) = false);

revoke all on function public.regie_agents_eligibles() from public, anon;
revoke all on function public.regie_nommer(uuid, numeric, text) from public, anon;
revoke all on function public.regie_modifier(uuid, numeric, boolean) from public, anon;
revoke all on function public.regie_definir_obligatoire(boolean) from public, anon;
revoke all on function public.encaisser_especes(uuid, numeric) from public, anon;
revoke all on function public.regie_declarer_versement() from public, anon;
revoke all on function public.regie_confirmer_versement(uuid, text) from public, anon;
grant execute on function public.regie_agents_eligibles() to authenticated;
grant execute on function public.regie_nommer(uuid, numeric, text) to authenticated;
grant execute on function public.regie_modifier(uuid, numeric, boolean) to authenticated;
grant execute on function public.regie_definir_obligatoire(boolean) to authenticated;
grant execute on function public.encaisser_especes(uuid, numeric) to authenticated;
grant execute on function public.regie_declarer_versement() to authenticated;
grant execute on function public.regie_confirmer_versement(uuid, text) to authenticated;
