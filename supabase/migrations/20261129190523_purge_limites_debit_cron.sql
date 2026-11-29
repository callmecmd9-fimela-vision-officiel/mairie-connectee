-- Planification de la purge des compteurs de limitation de debit (private.limites_debit, lignes de plus de 2 jours).
-- Tous les jours a 03:50, apres les autres purges (03:17, 03:40, 03:45). Appliquee en production le 2026-11-29 (version 20261129190523).
do $$ begin
  if exists (select 1 from cron.job where jobname = 'purge-limites-debit') then
    perform cron.unschedule('purge-limites-debit');
  end if;
  perform cron.schedule('purge-limites-debit', '50 3 * * *', 'select private.purger_limites_debit()');
end $$;
