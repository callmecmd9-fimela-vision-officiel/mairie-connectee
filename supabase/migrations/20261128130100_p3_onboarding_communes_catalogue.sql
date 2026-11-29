-- APPLIQUÉE en production le 2026-11-29 (version 20261128130100), enregistrée dans supabase_migrations.
-- P3 — Catalogue de démarches de départ pour fatick, djilass, joal, djirnda (OPTIONNEL, PROPOSÉ, NON APPLIQUÉ).
-- Copie les démarches ACTIVES de Fimela (modèle générique : 0 mention de Fimela, 0 frais, 0 renvoi e-sénégal sur les 29 lignes vérifiées le 28/11/2026)
-- en les créant INACTIVES : rien n'est visible des citoyens tant que la commune n'a pas relu et activé chaque démarche.
-- Additif et idempotent (une démarche déjà présente avec le même type + titre n'est pas recréée). Attention : si une commune supprime volontairement une
-- démarche copiée, un rejeu la recrée (inactive). Ne rejouer qu'à la demande. Ne modifie aucune démarche existante, ne copie aucun tarif.

insert into public.demarches(commune_id, type, titre, description, pieces, conditions, delai, autorite, actif, famille, service, frais, retrait, modele, statut, relevee_etat, lien_externe)
select t.id, d.type, d.titre, d.description, d.pieces, d.conditions, d.delai, d.autorite, false, d.famille, d.service, d.frais, d.retrait, d.modele, 'inactif', d.relevee_etat, d.lien_externe
from public.communes t
join public.communes f on f.slug = 'fimela'
join public.demarches d on d.commune_id = f.id and d.actif
where t.slug in ('fatick','djilass','joal','djirnda') and t.statut in ('essai','actif')
  and not exists (select 1 from public.demarches x where x.commune_id = t.id and x.type = d.type and x.titre = d.titre);
