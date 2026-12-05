-- Lot 11 (rattrapage) : la contrainte des actions de menu doit contenir NOTIFICATIONS (lot 6) en plus de RDV (lot 11).
-- La première version de 20261205190000 l'avait omise ; cette migration remet la liste complète. Elle ajoute aussi le nettoyage horaire
-- des brouillons de rendez-vous abandonnés (nom et objet saisis dans WhatsApp, effacés dès que la session a expiré).
-- Idempotent. Retour arrière : drop function public.assistant_purge_brouillons(); select cron.unschedule('assistant-purge-brouillons').
begin;
alter table public.assistant_menu_items drop constraint if exists assistant_menu_items_action_check;
alter table public.assistant_menu_items add constraint assistant_menu_items_action_check
  check (action in ('MENU', 'REPONSE', 'SUIVI_DEMANDE', 'HORAIRES', 'CONTACT', 'TARIFS', 'HUMAIN', 'NOTIFICATIONS', 'RDV'));

create or replace function public.assistant_purge_brouillons() returns void
language sql security definer set search_path = '' as $$
  update public.assistant_conversations
     set contexte = contexte - 'rdv', etat = case when etat like 'RDV\_%' then 'ACCUEIL' else etat end
   where expire_at < now() and contexte ? 'rdv'
$$;
revoke all on function public.assistant_purge_brouillons() from public, anon, authenticated;
grant execute on function public.assistant_purge_brouillons() to service_role;
select cron.unschedule('assistant-purge-brouillons') where exists (select 1 from cron.job where jobname = 'assistant-purge-brouillons');
select cron.schedule('assistant-purge-brouillons', '17 * * * *', 'select public.assistant_purge_brouillons()');
commit;
