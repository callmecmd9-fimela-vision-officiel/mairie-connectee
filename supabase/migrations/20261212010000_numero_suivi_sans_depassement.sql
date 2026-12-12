-- Numéro de suivi sans limite : FIM-AAAA-NNNNNN ne tronque plus au-delà de 999 999.
-- Constat : lpad(n::text, 6, '0') COUPE le nombre à 6 caractères quand il en a 7 (lpad(1000000, 6) = '100000') => doublon avec la demande
-- n° 100000 => violation de la contrainte UNIQUE(num_suivi) => plus aucune demande ne peut être créée.
-- Correction : jusqu'à 999 999 le format est INCHANGÉ (6 chiffres, zéros à gauche) ; au-delà, les chiffres s'allongent (FIM-2026-1000000).
-- Les deux fonctions qui contrôlent le format à la saisie (suivi_public, assistant_suivi) acceptent 6 à 9 chiffres.
-- Aucune donnée modifiée, aucun numéro existant modifié (le numéro est immuable).

create or replace function private.num_fmt(p_n bigint, p_largeur integer)
returns text
language sql
immutable
set search_path = ''
as $$
  select case when length(p_n::text) <= p_largeur then lpad(p_n::text, p_largeur, '0') else p_n::text end
$$;
revoke all on function private.num_fmt(bigint, integer) from public, anon, authenticated;

create or replace function public.demandes_set_num_suivi()
returns trigger
language plpgsql
security definer
set search_path to ''
as $function$
begin
  if tg_op = 'INSERT' then
    new.num_suivi := 'FIM-' || to_char(now(), 'YYYY') || '-' || private.num_fmt(nextval('public.demandes_num_suivi_seq'), 6);
  elsif old.num_suivi is not null and new.num_suivi is distinct from old.num_suivi then
    raise exception 'Le numéro de suivi est immuable' using errcode = '55000';
  end if;
  return new;
end $function$;

-- Contrôle de format élargi à 6–9 chiffres dans les deux fonctions publiques de suivi (remplacement ciblé, échoue si le texte attendu a changé).
do $$
declare f text; def text; ancien constant text := '^FIM-[0-9]{4}-[0-9]{6}$'; nouveau constant text := '^FIM-[0-9]{4}-[0-9]{6,9}$';
begin
  foreach f in array array['suivi_public', 'assistant_suivi'] loop
    select pg_get_functiondef(p.oid) into def from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = f;
    if def is null or position(ancien in def) = 0 then
      raise exception 'Fonction % : format attendu introuvable, migration interrompue.', f;
    end if;
    execute replace(def, ancien, nouveau);
  end loop;
end $$;
