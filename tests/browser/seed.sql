-- Jeu de données du test navigateur (base JETABLE, après roles-admin-mairie-integration.sh).
drop table if exists public.lex_user_roles cascade;
set session_replication_role = replica;
truncate public.profiles, public.platform_admins, public.platform_audit, public.journal_audit, public.adjoints,
  public.org_roles, public.org_postes, public.org_role_droits, public.org_affectations, public.org_delegations_droits, public.communes, auth.users cascade;
set session_replication_role = origin;
-- colonnes lues par l'interface et absentes des stubs
alter table public.org_roles add column if not exists nom text, add column if not exists description text, add column if not exists created_at timestamptz default now();
alter table public.org_postes add column if not exists nom text, add column if not exists famille text, add column if not exists parent_code text, add column if not exists service_code text;
alter table public.org_affectations add column if not exists created_at timestamptz default now();
alter table public.org_delegations_droits add column if not exists created_at timestamptz default now();
-- RLS de substitution (les vraies politiques sont dans l'historique Supabase, non rejouable ici)
alter table public.communes enable row level security;
drop policy if exists t_comm on public.communes; create policy t_comm on public.communes for select to authenticated using (public.is_super_admin() or id = private.my_commune());
do $x$ declare t text; begin foreach t in array array['org_roles','org_postes','org_role_droits','org_affectations','org_delegations_droits'] loop
  execute format('alter table public.%I enable row level security', t);
  execute format('drop policy if exists t_iso on public.%I', t);
  execute format('create policy t_iso on public.%I for select to authenticated using (public.is_super_admin() or commune_id = private.my_commune())', t); end loop; end $x$;
grant select on all tables in schema public to authenticated;

insert into public.communes(id,nom,slug,statut) values
 ('aaaaaaaa-0000-0000-0000-00000000000a','Commune A','commune-a','actif'),('bbbbbbbb-0000-0000-0000-00000000000b','Commune B','commune-b','actif');
insert into auth.users(id,email,email_confirmed_at) select test.uid(n),'u'||n||'@example.test',case when n=7 then null else now() end from generate_series(1,15) n;
update auth.users set email='superadmin@example.test' where id=test.uid(1);
insert into public.platform_admins(user_id,email) values (test.uid(1),'superadmin@example.test');
insert into public.plans values ('essentiel',true) on conflict do nothing;
insert into public.profiles(id,role,commune_id,actif,nom) values
 (test.uid(1),'super_admin',null,true,'Super Admin'),
 (test.uid(2),'maire','aaaaaaaa-0000-0000-0000-00000000000a',true,'Maire A'),
 (test.uid(5),'agent','aaaaaaaa-0000-0000-0000-00000000000a',true,'Agent A'),
 (test.uid(6),'citoyen',null,true,'Citoyen six'),(test.uid(7),'citoyen',null,true,'Citoyen sept non confirmé'),(test.uid(11),'citoyen',null,true,'x') on conflict do nothing;
insert into public.profiles(id,role,commune_id,actif,nom) values (test.uid(9),'maire','bbbbbbbb-0000-0000-0000-00000000000b',true,'Maire B');
insert into public.profiles(id,role,commune_id,actif,nom) values
 (test.uid(3),'admin_mairie','aaaaaaaa-0000-0000-0000-00000000000a',true,'Admin A'),
 (test.uid(4),'admin_mairie','bbbbbbbb-0000-0000-0000-00000000000b',true,'Admin B'),
 (test.uid(8),'admin_mairie',null,false,'Admin en attente'),
 (test.uid(10),'admin_mairie','aaaaaaaa-0000-0000-0000-00000000000a',false,'Admin suspendu A');
update public.profiles set nom='Citoyen onze' where id=test.uid(11);
insert into public.org_roles(commune_id,code,nom,actif) values ('aaaaaaaa-0000-0000-0000-00000000000a','secretaire','Secrétaire A',true),('bbbbbbbb-0000-0000-0000-00000000000b','secretaire','Secrétaire B',true);
insert into public.org_postes(commune_id,code,nom,actif,role_code) values ('aaaaaaaa-0000-0000-0000-00000000000a','sec1','Poste secrétariat A',true,'secretaire'),('bbbbbbbb-0000-0000-0000-00000000000b','secb','Poste secrétariat B',true,'secretaire');
alter table public.adjoints add column if not exists rang int;

-- MAIRIE LEXICON : jeu minimal pour le parcours navigateur (la recette SQL
-- complète des migrations 1400/1500 est exécutée séparément).
CREATE OR REPLACE FUNCTION auth.jwt()
RETURNS jsonb
LANGUAGE sql
STABLE
SET search_path = ''
AS $jwt$
  SELECT jsonb_build_object(
    'sub', auth.uid(),
    'aal', coalesce(current_setting('request.jwt.claim.aal', true), 'aal1'),
    'is_anonymous', coalesce(current_setting('request.jwt.claim.is_anonymous', true), 'false')::boolean
  );
$jwt$;
GRANT EXECUTE ON FUNCTION auth.jwt() TO anon, authenticated;

ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS service text;

CREATE TABLE public.lex_user_roles (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  commune_id uuid NOT NULL REFERENCES public.communes(id),
  user_id uuid NOT NULL REFERENCES public.profiles(id),
  role text NOT NULL,
  granted_by uuid,
  granted_at timestamptz NOT NULL DEFAULT now(),
  expires_at timestamptz,
  revoked_at timestamptz,
  reason text NOT NULL,
  UNIQUE (commune_id, user_id, role)
);
ALTER TABLE public.lex_user_roles ENABLE ROW LEVEL SECURITY;
GRANT SELECT ON public.lex_user_roles TO authenticated;

CREATE OR REPLACE FUNCTION public.lex_has_role(p_commune_id uuid, p_roles text[])
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
  SELECT auth.uid() IS NOT NULL
     AND coalesce((SELECT auth.jwt() ->> 'aal'), '') = 'aal2'
     AND EXISTS (
       SELECT 1 FROM public.profiles p
       WHERE p.id = auth.uid()
         AND p.commune_id = p_commune_id
         AND p.actif IS TRUE
     )
     AND EXISTS (
       SELECT 1 FROM public.lex_user_roles r
       WHERE r.commune_id = p_commune_id
         AND r.user_id = auth.uid()
         AND r.role = ANY(p_roles)
         AND r.revoked_at IS NULL
         AND (r.expires_at IS NULL OR r.expires_at > now())
     );
$function$;
GRANT EXECUTE ON FUNCTION public.lex_has_role(uuid, text[]) TO authenticated;

CREATE POLICY lex_roles_select
ON public.lex_user_roles
FOR SELECT TO authenticated
USING (
  user_id = auth.uid()
  OR public.lex_has_role(commune_id, ARRAY['lex_admin']::text[])
);

CREATE OR REPLACE FUNCTION public.lex_list_commune_profiles(p_commune_id uuid)
RETURNS TABLE (id uuid, nom text, role text, service text, actif boolean)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
  SELECT p.id, p.nom, p.role, p.service, p.actif
  FROM public.profiles p
  WHERE p.commune_id = p_commune_id
    AND p.actif IS TRUE
    AND public.lex_has_role(p_commune_id, ARRAY['lex_admin']::text[])
  ORDER BY p.nom NULLS LAST;
$function$;
GRANT EXECUTE ON FUNCTION public.lex_list_commune_profiles(uuid) TO authenticated;

INSERT INTO public.profiles(id,role,commune_id,actif,nom,service) VALUES
  (test.uid(12),'admin_mairie','aaaaaaaa-0000-0000-0000-00000000000a',true,'Admin Lexicon','Secrétariat'),
  (test.uid(13),'agent','aaaaaaaa-0000-0000-0000-00000000000a',true,'Agent Lexicon','Culture'),
  (test.uid(14),'admin_mairie','aaaaaaaa-0000-0000-0000-00000000000a',true,'Admin sans Lexicon','Administration'),
  (test.uid(15),'admin_mairie','bbbbbbbb-0000-0000-0000-00000000000b',true,'Profil commune B','Secrétariat');

INSERT INTO public.lex_user_roles(commune_id,user_id,role,granted_by,reason) VALUES
  ('aaaaaaaa-0000-0000-0000-00000000000a',test.uid(12),'lex_admin',test.uid(12),'Test navigateur'),
  ('aaaaaaaa-0000-0000-0000-00000000000a',test.uid(13),'lex_contributor',test.uid(12),'Test navigateur');

-- Interrupteur Super Admin « lexicon » (production : fonctionnalites_plateforme). Activé ici ; le parcours le désactive en fin de test.
CREATE TABLE test.interrupteurs (code text PRIMARY KEY, active boolean NOT NULL);
INSERT INTO test.interrupteurs VALUES ('lexicon', true);
CREATE OR REPLACE FUNCTION public.fonctionnalite_active(p_code text) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS
$$ SELECT coalesce((SELECT active FROM test.interrupteurs WHERE code = p_code), true) $$;
GRANT EXECUTE ON FUNCTION public.fonctionnalite_active(text) TO authenticated;
