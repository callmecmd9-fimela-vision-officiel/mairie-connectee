-- Transparence du traitement : acteur (service ou rôle, jamais un nom) et date dans l'historique citoyen.
-- Idempotente. Les lignes antérieures gardent acteur_role NULL (repli : service, sinon « mairie »).
alter table public.demande_historique add column if not exists acteur_role text;

create or replace function private.hist_demande() returns trigger
language plpgsql security definer set search_path = '' as $f$
declare u uuid := (select auth.uid());
begin
  if tg_op='INSERT' or new.statut is distinct from old.statut or new.service is distinct from old.service then
    insert into public.demande_historique(demande_id,commune_id,statut,service,auteur,acteur_role)
    values (new.id,new.commune_id,new.statut,new.service,u,
      case when u is not null then coalesce((select p.role from public.profiles p where p.id=u),'citoyen') end);
  end if;
  return null;
end $f$;

-- Seules clés exposées : statut, date, acteur (code de rôle ou de service). Jamais auteur ni profil.
create or replace function private.historique_public(p_demande uuid) returns jsonb
language sql stable security definer set search_path = '' as $f$
  select coalesce(jsonb_agg(jsonb_build_object('statut',h.statut,'date',h.created_at,'acteur',
      case
        when h.acteur_role in ('citoyen','maire','adjoint','cabinet','secretariat','finances','rh','etat_civil','technique','conseiller')
          then h.acteur_role
        when h.service ~ '^[a-z_]{2,40}$' then h.service
        else 'mairie'
      end) order by h.created_at, h.id),'[]'::jsonb)
  from public.demande_historique h where h.demande_id=p_demande
$f$;
revoke all on function private.historique_public(uuid) from public, anon, authenticated;

create or replace function public.suivre_demande(p_commune text, p_numero text)
returns table(type text,statut text,service text,reponse text,cree timestamptz,historique jsonb)
language sql stable security definer set search_path to '' as $f$
  select d.type, d.statut, d.service,
    nullif(concat_ws(E'\n',
      case when d.statut in ('traitee','redirigee','rejetee','en_attente_pieces','cloturee','acceptee','pret_a_retirer') then d.reponse end,
      case when d.presence_requise and d.statut not in ('retire','rejetee','cloturee') then
        'Votre présence en mairie est requise. À apporter : '||coalesce(nullif(d.presence_pieces,''),'selon les indications de la mairie') end),''),
    d.created_at,
    private.historique_public(d.id)
  from public.demandes d join public.communes c on c.id=d.commune_id
  where c.slug=p_commune and d.numero=upper(trim(p_numero))
    and (upper(trim(p_numero)) ~ '^[A-Z0-9]{3}-[0-9]{4}-[0-9A-F]{32}$' or (auth.uid() is not null and d.citoyen_id=auth.uid()))
$f$;

-- Page /suivi.html : mêmes contrôles que suivi_public (réutilisée telle quelle, signature inchangée).
create or replace function public.suivi_public_historique(p_num text, p_tel text) returns jsonb
language sql stable security definer set search_path = '' as $f$
  select private.historique_public(d.id)
  from public.suivi_public(p_num,p_tel) s join public.demandes d on d.num_suivi=s.num_suivi
$f$;
revoke all on function public.suivi_public_historique(text,text) from public;
grant execute on function public.suivi_public_historique(text,text) to anon, authenticated;
