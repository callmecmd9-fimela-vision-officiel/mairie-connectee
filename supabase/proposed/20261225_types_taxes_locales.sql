-- PROPOSÉE, non appliquée. Idempotente. À appliquer AVANT de déployer js/fiscalite.js.
-- Ajoute la CEL et les contributions foncières ; « patente » reste admise pour l'historique.
alter table public.taxes_locales drop constraint if exists taxes_locales_type_check;
alter table public.taxes_locales add constraint taxes_locales_type_check
  check (type in ('marche','domaine_public','cel','foncier_bati','foncier_non_bati','patente','autres'));
