#!/usr/bin/env python3
"""Cloisonnement entre communes, sur une base PostgreSQL JETABLE (jamais la production).
Schéma = catalogue du 2026-11-19 + migrations suivantes. Les droits de table sont tous accordés : seule la RLS est éprouvée."""
import glob, json, os, subprocess, sys
R = os.path.dirname(os.path.abspath(__file__)) + "/../.."
if "supabase" in os.environ.get("PGHOST", "") or not os.environ.get("PGHOST"):
    sys.exit("REFUS : PGHOST doit désigner une base locale jetable")
def psql(sql, stop=False):
    return subprocess.run(["psql", "-X", "-q", "-At"] + (["-v", "ON_ERROR_STOP=1"] if stop else []), input=sql, capture_output=True, text=True)
d = json.load(open(R + "/docs/database/PRODUCTION_SCHEMA_CATALOG_2026-11-19.json"))
S = ["""create role anon nologin; create role authenticated nologin; create role service_role nologin bypassrls;
create schema auth; create schema private; create schema extensions; create schema storage; create extension if not exists pgcrypto schema extensions;
create table auth.users(id uuid primary key default gen_random_uuid(), email text, phone text, is_anonymous boolean default false, email_confirmed_at timestamptz, raw_user_meta_data jsonb, raw_app_meta_data jsonb, created_at timestamptz default now(), last_sign_in_at timestamptz);
create table auth.mfa_factors(id uuid, user_id uuid, status text, factor_type text);
create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('t.uid', true), '')::uuid $$;
create function auth.role() returns text language sql stable as $$ select current_user::text $$;
create function auth.jwt() returns jsonb language sql stable as $$ select jsonb_build_object('sub', auth.uid(), 'aal', 'aal2', 'role', current_user) $$;
create table storage.buckets(id text primary key, name text, public boolean, file_size_limit bigint, allowed_mime_types text[]);
create table storage.objects(id uuid default gen_random_uuid(), bucket_id text, name text, owner uuid, metadata jsonb, created_at timestamptz default now());
create function storage.foldername(n text) returns text[] language sql immutable as $$ select string_to_array(n, '/') $$;
set check_function_bodies = off;"""]
DEFAUTS = []  # posés après les fonctions : plusieurs appellent private.my_commune()
for t in d["tables"]:
    cols = []
    for c in t["columns"]:
        u = c["udt_name"]; ty = u[1:] + "[]" if u.startswith("_") else u
        if c["default"] and "nextval" in c["default"]: ty = "bigserial"
        elif c["default"]: DEFAUTS.append(f'alter table {t["schema"]}."{t["name"]}" alter column "{c["name"]}" set default {c["default"]};')
        cols.append(f'"{c["name"]}" {ty}')
    S.append(f'create table {t["schema"]}."{t["name"]}"({", ".join(cols)});')
S += [f["definition"].rstrip().rstrip(";") + ";" for f in d["functions"]]
S += DEFAUTS
for c in d["constraints"]:
    if c["type"] in ("p", "u"): S.append(f'alter table public."{c["table"]}" add constraint "{c["name"]}" {c["definition"]};')
for p in d["policies"]:
    q = f'create policy "{p["name"]}" on public."{p["table"]}" as {p["permissive"]} for {p["command"]} to {", ".join(p["roles"])}'
    if p["using"]: q += f' using ({p["using"]})'
    if p["check"]: q += f' with check ({p["check"]})'
    S.append(q + ";")
S += [f'alter table public."{t["name"]}" enable row level security;' for t in d["tables"] if t["schema"] == "public"]
S.append("grant usage on schema public, private, auth to anon, authenticated; grant all on all tables in schema public to anon, authenticated; alter default privileges in schema public grant all on tables to anon, authenticated;")
r = psql("\n".join(S)); base = r.stderr.count("ERROR")
def rejouer(f):
    return "ERROR" not in psql(open(R + "/supabase/" + f, encoding="utf8").read()).stderr
# Retouches de fonctions qui visent le texte exact de la production : sans effet sur les règles d'accès des tables.
TOLEREES = ("20261128111655_encaisser_demande_message_finances.sql", "20261128124900_securite_comptes_desactives.sql")
# Objets appliqués en production hors migrations/ : rejoués juste avant la première migration qui en dépend.
AVANT = {
    "20261127093004": ["proposed/20261124_signalements_back_office_mairie.sql"],
    "20261128104554": ["proposed/20261125_demarches_paiements_quittances.sql", "proposed/20261124_paiements_taxes_portail_fiscal.sql",
                       "proposed/20261126_lot4_circuits_administratifs.sql", "proposed/20261127_lot5_etat_civil.sql",
                       "tests/cloisonnement_paiements.sql"],
    "20261128124900": ["proposed/20261128_lot6_notifications.sql", "proposed/20261201_demandes_vues_multi_appareils.sql"],
    "20261216090000": ["baseline/lexicon_v1_as_deployed.sql"],
}
# Déjà contenues dans la baseline Lexicon (voir son en-tête).
DANS_BASELINE = ("20261215144652", "20261215144707", "20261215150947")
rate = [] if rejouer("tests/cloisonnement_prerequis.sql") else ["cloisonnement_prerequis.sql"]
apres = [f for f in sorted(glob.glob(R + "/supabase/migrations/*.sql")) if "20261119" <= os.path.basename(f)[:8]]
for f in apres:
    nom = os.path.basename(f)
    if nom.startswith(DANS_BASELINE): continue
    rate += [x for x in AVANT.get(nom[:14], []) if not rejouer(x)]
    if not rejouer("migrations/" + nom): rate.append(nom)
print(f"Schéma : {base} erreur(s) à la reconstruction ; {len(apres)} migrations rejouées, {len(rate)} avec erreur")
T = [l.split("|") for l in psql("""select c.relname, c.relrowsecurity, a.atttypid::regtype from pg_class c join pg_attribute a on a.attrelid=c.oid and a.attname='commune_id' and not a.attisdropped
where c.relnamespace='public'::regnamespace and c.relkind in ('r','p') order by 1""").stdout.split("\n") if l]
A, B, UB = "aaaaaaaa-0000-0000-0000-000000000001", "bbbbbbbb-0000-0000-0000-000000000002", "bbbbbbbb-0000-0000-0000-0000000000bb"
psql(f"""set session_replication_role=replica;
insert into public.communes(id,nom,slug,statut) values ('{A}','A','a','actif'),('{B}','B','b','actif');
insert into auth.users(id,email) values ('{UB}','maire-b@example.test');
insert into public.profiles(id,role,commune_id,nom,actif) values ('{UB}','maire','{B}','Maire B',true);""", True).check_returncode()
fuites, vides, sans_rls = [], [], []
# Seules les règles d'accès sont éprouvées : les contraintes CHECK sont retirées pour pouvoir remplir chaque table.
psql("""do $$ declare r record; begin for r in select conrelid::regclass t, conname from pg_constraint
  where contype='c' and connamespace='public'::regnamespace and conrelid<>0 loop
  execute format('alter table %s drop constraint if exists %I', r.t, r.conname); end loop; end $$;""", True).check_returncode()
for nom, rls, _ in T:
    if rls != "t": sans_rls.append(nom)
    if nom == "profiles": psql(f"set session_replication_role=replica; insert into public.profiles(id,role,commune_id,actif) values (gen_random_uuid(),'agent','{A}',true);")
    cols = psql(f"""select column_name, data_type, udt_name from information_schema.columns where table_schema='public' and table_name='{nom}'
      and is_nullable='NO' and column_default is null and is_identity='NO' and is_generated='NEVER' and column_name<>'commune_id'""").stdout.split("\n")
    noms, vals = ["commune_id"], [f"'{A}'"]
    for l in filter(None, cols):
        n, ty, u = l.split("|"); noms.append(f'"{n}"')
        vals.append("gen_random_uuid()" if u == "uuid" else "1" if u in ("int2", "int4", "int8", "numeric", "float8") else "now()" if "time" in ty or ty == "date" else "true" if u == "bool" else "'{}'" if ty == "ARRAY" or u.startswith("json") else f"(enum_range(null::public.{u}))[1]" if ty == "USER-DEFINED" else "'x'")
    # La contrainte retirée interdit une intention « globale » rattachée à une commune.
    if nom == "ai_intents": noms.append("scope"); vals.append("'commune'")
    if nom != "profiles":
        psql(f'set session_replication_role=replica; set t.uid=\'{UB[:-2]}cc\'; insert into public."{nom}"({",".join(noms)}) values ({",".join(vals)});')
    if psql(f"select count(*) from public.\"{nom}\" where commune_id::text='{A}'").stdout.strip() in ("", "0"):
        vides.append(nom); continue
    for role, uid in (("authenticated", UB), ("anon", "")):
        for op, q in (("lit", f"select count(*) from public.\"{nom}\" where commune_id::text='{A}'"),
                      ("modifie", f"with x as (update public.\"{nom}\" set commune_id=commune_id where commune_id::text='{A}' returning 1) select count(*) from x"),
                      ("supprime", f"with x as (delete from public.\"{nom}\" where commune_id::text='{A}' returning 1) select count(*) from x")):
            out = psql(f"begin; set local t.uid='{uid}'; set local role {role}; {q}; rollback;").stdout.strip()
            if out not in ("", "0"): fuites.append(f"{nom} : {role} {op} {out} ligne(s) de la commune A")
print(f"Tables avec commune_id : {len(T)} ; éprouvées : {len(T)-len(vides)} ; non remplies : {vides}")
print("Sans RLS :", sans_rls or "aucune")
print(f"Accès croisés : {len(fuites)}"); print("\n".join(fuites))
inattendues = [f for f in rate if f not in TOLEREES]
if inattendues: print("Rejeu en erreur (résultat non fiable) :", " ".join(inattendues))
sys.exit(1 if fuites or sans_rls or inattendues else 0)
