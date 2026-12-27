drop trigger if exists demande_close on public.demandes;
drop trigger if exists signalement_clos on public.signalements_ec;
drop function if exists private.bloque_demande_close();
drop function if exists private.bloque_signalement_clos();
