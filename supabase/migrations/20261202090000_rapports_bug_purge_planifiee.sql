-- Planifie la purge quotidienne (03:55 UTC) des rapports de bug de plus de 90 jours. Appliquée en production. Idempotent.
-- Retour arrière : select cron.unschedule('purge-rapports-bug');
select cron.unschedule('purge-rapports-bug') where exists (select 1 from cron.job where jobname = 'purge-rapports-bug');
select cron.schedule('purge-rapports-bug', '55 3 * * *', 'select private.purger_rapports_bug()');
