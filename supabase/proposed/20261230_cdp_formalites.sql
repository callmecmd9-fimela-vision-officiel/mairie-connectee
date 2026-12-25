-- Suivi des formalités de protection des données (loi 2008-12, Commission de protection des données personnelles) — PROPOSÉE, non appliquée. Idempotente.
-- Additif : une table (accès par fonctions uniquement) et deux fonctions. Rollback en fin de fichier.
create table if not exists public.cdp_formalites(
  commune_id uuid not null references public.communes(id) on delete cascade,
  etape text not null check (etape in ('responsable','declaration','information','registre')),
  fait_le date not null check (fait_le <= current_date),
  reference text check (reference is null or char_length(btrim(reference)) between 1 and 120),
  maj_par uuid default auth.uid(),
  maj_le timestamptz not null default now(),
  primary key (commune_id, etape)
);
alter table public.cdp_formalites enable row level security;
revoke all on public.cdp_formalites from public, anon, authenticated;

drop trigger if exists audit_cdp_formalites on public.cdp_formalites;
create trigger audit_cdp_formalites after insert or update or delete on public.cdp_formalites
  for each row execute function private.audit();

create or replace function public.cdp_formalites_lister() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if private.my_role() is null or private.my_role() not in ('maire','adjoint','secretariat') or private.my_commune() is null then
    raise exception 'Accès réservé à la mairie' using errcode = '42501';
  end if;
  return coalesce((select jsonb_agg(jsonb_build_object('etape', etape, 'fait_le', fait_le, 'reference', reference) order by etape)
    from public.cdp_formalites where commune_id = private.my_commune()), '[]'::jsonb);
end $$;

-- p_fait_le null = retirer la mention (formalité non faite).
create or replace function public.cdp_formalite_enregistrer(p_etape text, p_fait_le date, p_reference text default null) returns boolean
language plpgsql security definer set search_path = '' as $$
begin
  if private.my_role() is distinct from 'maire' or private.my_commune() is null then
    raise exception 'Réservé au maire' using errcode = '42501';
  end if;
  if p_etape is null or p_etape not in ('responsable','declaration','information','registre') then
    raise exception 'Étape inconnue' using errcode = '22023';
  end if;
  if p_fait_le is null then
    delete from public.cdp_formalites where commune_id = private.my_commune() and etape = p_etape;
    return false;
  end if;
  insert into public.cdp_formalites(commune_id, etape, fait_le, reference)
  values (private.my_commune(), p_etape, p_fait_le, nullif(btrim(p_reference), ''))
  on conflict (commune_id, etape) do update
    set fait_le = excluded.fait_le, reference = excluded.reference, maj_par = auth.uid(), maj_le = now();
  return true;
end $$;

revoke all on function public.cdp_formalites_lister() from public, anon;
revoke all on function public.cdp_formalite_enregistrer(text, date, text) from public, anon;
grant execute on function public.cdp_formalites_lister() to authenticated;
grant execute on function public.cdp_formalite_enregistrer(text, date, text) to authenticated;

-- ROLLBACK (à exécuter seul) :
--   drop function if exists public.cdp_formalite_enregistrer(text, date, text);
--   drop function if exists public.cdp_formalites_lister();
--   drop table if exists public.cdp_formalites;
