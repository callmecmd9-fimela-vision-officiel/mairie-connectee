-- Renvoi optionnel vers e-senegal.sn (lien sortant uniquement : aucun appel API, aucune donnée transmise).
-- La demande à la mairie reste toujours possible : cette migration n'ajoute que deux colonnes et les expose dans demarches_commune.
-- Idempotente.
alter table public.demarches add column if not exists relevee_etat boolean not null default false;
alter table public.demarches add column if not exists lien_externe text;

-- https uniquement, domaine e-senegal.sn (ou sous-domaine), pas d'identifiants ni de port dans l'URL, sans espace, 500 caractères maximum.
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'demarches_lien_externe_chk' and conrelid = 'public.demarches'::regclass) then
    alter table public.demarches add constraint demarches_lien_externe_chk
      check (lien_externe is null or (char_length(lien_externe) <= 500 and lien_externe ~* '^https://([a-z0-9-]+\.)*e-senegal\.sn(/[^[:space:]]*)?$'));
  end if;
  if not exists (select 1 from pg_constraint where conname = 'demarches_renvoi_lien_chk' and conrelid = 'public.demarches'::regclass) then
    alter table public.demarches add constraint demarches_renvoi_lien_chk check (not relevee_etat or lien_externe is not null);
  end if;
end $$;

-- Lecture publique : le lien n'est renvoyé que si le renvoi est activé. Les colonnes existantes et les droits d'exécution sont conservés.
drop function if exists public.demarches_commune(text);
create function public.demarches_commune(p_commune text)
returns table(id uuid, type text, titre text, description text, pieces text, conditions text, delai text, autorite text, famille text, service text, frais text, retrait text, modele text, statut text, relevee_etat boolean, lien_externe text)
language sql stable security definer set search_path = '' as $$
  select d.id, d.type, d.titre, d.description, d.pieces, d.conditions, d.delai, d.autorite, d.famille, d.service, d.frais, d.retrait, d.modele, d.statut,
         d.relevee_etat, case when d.relevee_etat then d.lien_externe end
  from public.demarches d join public.communes c on c.id = d.commune_id
  where c.slug = p_commune and c.statut in ('essai', 'actif') and d.statut = 'actif'
  order by d.famille nulls last, d.titre $$;
revoke all on function public.demarches_commune(text) from public;
grant execute on function public.demarches_commune(text) to anon, authenticated;
