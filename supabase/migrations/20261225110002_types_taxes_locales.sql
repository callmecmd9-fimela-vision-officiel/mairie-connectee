-- Appliquée en production le 2026-12-25 (version 20261225110002 du journal Supabase) ; source : supabase/proposed/20261225_types_taxes_locales.sql.
-- PROPOSÉE, non appliquée. Idempotente. À appliquer AVANT de déployer js/fiscalite.js.
-- Ajoute la CEL et les contributions foncières ; « patente » reste admise pour l'historique.
alter table public.taxes_locales drop constraint if exists taxes_locales_type_check;
alter table public.taxes_locales add constraint taxes_locales_type_check
  check (type in ('marche','domaine_public','cel','foncier_bati','foncier_non_bati','patente','autres'));
