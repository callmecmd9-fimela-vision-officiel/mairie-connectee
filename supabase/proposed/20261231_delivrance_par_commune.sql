-- Délivrance en ligne : activation COMMUNE PAR COMMUNE par l'admin de la mairie — PROPOSÉE, non appliquée. Idempotente.
-- Fermée par défaut (aucune ligne = retrait en mairie). Activer exige : rôle admin_mairie, double authentification (aal2) et la
-- référence de l'accord de l'État. L'interrupteur plateforme « delivrance_en_ligne » reste un coupe-circuit global (suspendre = tout fermer).
create table if not exists public.delivrance_en_ligne_communes(
  commune_id uuid primary key references public.communes(id) on delete cascade,
  reference text not null check (char_length(btrim(reference)) between 5 and 120),
  active_par uuid default auth.uid(),
  active_le timestamptz not null default now()
);
alter table public.delivrance_en_ligne_communes enable row level security;
revoke all on public.delivrance_en_ligne_communes from public, anon, authenticated;
drop trigger if exists audit_delivrance_en_ligne on public.delivrance_en_ligne_communes;
create trigger audit_delivrance_en_ligne after insert or update or delete on public.delivrance_en_ligne_communes
  for each row execute function private.audit();

create or replace function private.delivrance_ouverte(p_commune uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select public.fonctionnalite_active('delivrance_en_ligne')
     and exists(select 1 from public.delivrance_en_ligne_communes where commune_id = p_commune)
$$;
revoke all on function private.delivrance_ouverte(uuid) from public, anon, authenticated;

create or replace function public.delivrance_en_ligne_etat() returns boolean
language plpgsql stable security definer set search_path = '' as $$
begin
  if private.my_commune() is null or private.my_role() is null or private.my_role() = 'citoyen' then
    raise exception 'Accès réservé à la mairie' using errcode = '42501';
  end if;
  return private.delivrance_ouverte(private.my_commune());
end $$;

create or replace function public.delivrance_en_ligne_activer(p_actif boolean, p_reference text default null) returns boolean
language plpgsql security definer set search_path = '' as $$
begin
  if private.my_role() is distinct from 'admin_mairie' or private.my_commune() is null then
    raise exception 'Réservé à l’admin de la mairie' using errcode = '42501';
  end if;
  if coalesce((select auth.jwt() ->> 'aal'), '') <> 'aal2' then
    raise exception 'Double authentification requise' using errcode = '42501';
  end if;
  if p_actif is null then raise exception 'Valeur obligatoire' using errcode = '22004'; end if;
  if p_actif then
    if p_reference is null or char_length(btrim(p_reference)) < 5 then
      raise exception 'Indiquez la référence de l’accord de l’État (5 caractères minimum)' using errcode = '22023';
    end if;
    insert into public.delivrance_en_ligne_communes(commune_id, reference)
    values (private.my_commune(), btrim(p_reference))
    on conflict (commune_id) do update set reference = excluded.reference, active_par = auth.uid(), active_le = now();
  else
    delete from public.delivrance_en_ligne_communes where commune_id = private.my_commune();
  end if;
  return p_actif;
end $$;

revoke all on function public.delivrance_en_ligne_etat() from public, anon;
revoke all on function public.delivrance_en_ligne_activer(boolean, text) from public, anon;
grant execute on function public.delivrance_en_ligne_etat() to authenticated;
grant execute on function public.delivrance_en_ligne_activer(boolean, text) to authenticated;

-- Coupe-circuit plateforme ouvert : la décision se prend par commune (aucune commune n'est activée tant que l'admin ne le fait pas).
update public.fonctionnalites_plateforme
   set suspendue = false, maj = now(),
       motif = 'Activée commune par commune par l’admin de la mairie (référence de l’accord de l’État obligatoire). Suspendre ici ferme toutes les communes.'
 where code = 'delivrance_en_ligne';

-- delivrer_demande : la garde passe de « interrupteur plateforme » à « interrupteur plateforme ET commune activée ».
do $m$
declare src text;
  ancienne text := 'if not public.fonctionnalite_active(''delivrance_en_ligne'') then raise exception ''Délivrance en ligne suspendue : retrait en mairie'' using errcode = ''P0001''; end if;';
  nouvelle text := 'if not private.delivrance_ouverte(d.commune_id) then raise exception ''Délivrance en ligne suspendue : retrait en mairie'' using errcode = ''P0001''; end if;';
  ancre text := 'if d.statut_paiement not in(''paye'',''gratuit'') then raise exception ''Paiement requis''; end if;';
begin
  src := pg_get_functiondef('public.delivrer_demande(uuid,text)'::regprocedure);
  if position(nouvelle in src) > 0 then return; end if;
  if position(ancienne in src) > 0 then execute replace(src, ancienne, nouvelle);
  elsif position(ancre in src) > 0 then execute replace(src, ancre, nouvelle || ' ' || ancre);
  else raise exception 'Texte attendu absent dans delivrer_demande'; end if;
end $m$;

-- ROLLBACK (à exécuter seul) : remettre la garde « public.fonctionnalite_active('delivrance_en_ligne') » dans delivrer_demande (replace inverse),
--   select public.saas_fonctionnalite_set('delivrance_en_ligne', true, 'Retrait en mairie'); puis
--   drop function if exists public.delivrance_en_ligne_activer(boolean, text), public.delivrance_en_ligne_etat(), private.delivrance_ouverte(uuid);
--   drop table if exists public.delivrance_en_ligne_communes;
