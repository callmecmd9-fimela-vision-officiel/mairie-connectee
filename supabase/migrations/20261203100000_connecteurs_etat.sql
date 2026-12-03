-- Branchement aux outils de l'État : registre des connecteurs (LGEC, Sama état civil, ComCom, OBFILOC).
-- Prépare le produit sans rien envoyer : aucun échange de données n'existe tant que l'État n'a pas publié ses interfaces.
-- « disponible » est un état global, décidé par la plateforme quand l'outil public est réellement ouvert aux mairies ;
-- la référence (texte libre : lien du texte officiel, date de mise en ligne) garde la trace de cette décision.
-- Réservé aux administrateurs plateforme (private.pgarde) ; chaque changement est journalisé (platform_audit).
-- Aucun droit pour anon / authenticated sur la table. Idempotent.
-- Retour arrière : drop function public.saas_connecteur_etat_set(text,boolean,text); drop function public.saas_connecteurs_etat(); drop table public.connecteurs_etat;
begin;

create table if not exists public.connecteurs_etat (
  code        text primary key check (code in ('lgec', 'sama_etat_civil', 'comcom', 'obfiloc')),
  nom         text not null,
  disponible  boolean not null default false,
  reference   text,
  updated_at  timestamptz not null default now()
);
alter table public.connecteurs_etat enable row level security;
revoke all on public.connecteurs_etat from public, anon, authenticated;

insert into public.connecteurs_etat (code, nom) values
  ('lgec', 'LGEC : registre national d''état civil'),
  ('sama_etat_civil', 'Sama état civil : demandes d''actes en ligne'),
  ('comcom', 'ComCom : recouvrement des taxes locales'),
  ('obfiloc', 'OBFILOC : observatoire des finances locales')
on conflict (code) do nothing;

create or replace function public.saas_connecteurs_etat()
returns table(code text, nom text, disponible boolean, reference text, updated_at timestamptz)
language plpgsql security definer set search_path = ''
as $$
#variable_conflict use_column
begin
  perform private.pgarde(array['proprietaire','admin']);
  return query select c.code, c.nom, c.disponible, c.reference, c.updated_at
                 from public.connecteurs_etat c order by c.code;
end
$$;

create or replace function public.saas_connecteur_etat_set(p_code text, p_disponible boolean, p_reference text)
returns void language plpgsql security definer set search_path = ''
as $$
declare n integer;
begin
  perform private.pgarde(array['proprietaire','admin']);
  if p_code is null or p_disponible is null then
    raise exception 'Paramètres invalides' using errcode = '22023';
  end if;
  if p_disponible and length(btrim(coalesce(p_reference, ''))) < 5 then
    raise exception 'Indiquez la référence (lien ou texte officiel, date de mise en ligne) avant de marquer l''outil disponible.' using errcode = '22023';
  end if;
  update public.connecteurs_etat
     set disponible = p_disponible, reference = left(nullif(btrim(coalesce(p_reference, '')), ''), 300), updated_at = now()
   where code = p_code;
  get diagnostics n = row_count;
  if n = 0 then raise exception 'Connecteur inconnu' using errcode = 'P0002'; end if;
  perform private.paudit(case when p_disponible then 'connecteur_etat_disponible' else 'connecteur_etat_indisponible' end,
                         null, jsonb_build_object('code', p_code));
end
$$;

revoke all on function public.saas_connecteurs_etat() from public, anon;
revoke all on function public.saas_connecteur_etat_set(text, boolean, text) from public, anon;
grant execute on function public.saas_connecteurs_etat() to authenticated;
grant execute on function public.saas_connecteur_etat_set(text, boolean, text) to authenticated;
commit;
