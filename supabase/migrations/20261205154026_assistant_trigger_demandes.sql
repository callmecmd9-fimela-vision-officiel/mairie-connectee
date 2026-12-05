-- Alerte WhatsApp des abonnés quand le statut d'une demande change (appliquée sur Supabase le 5 déc. 2026).
-- Statuts réels de demandes.statut ; 'pret_a_retirer' = document prêt. Ne bloque jamais la mise à jour métier.
-- Sans effet tant qu'aucune commune n'a activé assistant + notifications (assistant_enqueue_notification renvoie 0).
create or replace function public.demandes_notifier_assistant()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_commune text;
  v_libelle text;
begin
  if new.num_suivi is null or new.statut is not distinct from old.statut then
    return new;
  end if;

  select nom into v_commune from public.communes where id = new.commune_id;

  if new.statut = 'pret_a_retirer' then
    perform public.assistant_enqueue_notification(
      new.commune_id, new.num_suivi, 'DOCUMENT_PRET',
      array[coalesce(v_commune, ''), new.num_suivi, coalesce(nullif(btrim(new.lieu_retrait), ''), 'guichet de la mairie')]
    );
  else
    v_libelle := case new.statut
      when 'nouvelle' then 'reçue'
      when 'orientee' then 'orientée vers le service concerné'
      when 'en_cours' then 'en cours de traitement'
      when 'a_valider' then 'en cours de validation'
      when 'traitee' then 'traitée'
      when 'redirigee' then 'redirigée'
      when 'en_attente_pieces' then 'en attente de pièces'
      when 'rejetee' then 'rejetée'
      when 'cloturee' then 'clôturée'
      when 'acceptee' then 'acceptée'
      when 'depose' then 'déposée'
      when 'a_payer' then 'en attente de paiement'
      when 'paye' then 'payée'
      when 'en_production' then 'en cours de production'
      when 'retire' then 'retirée'
      else new.statut
    end;
    perform public.assistant_enqueue_notification(
      new.commune_id, new.num_suivi, 'STATUT_DEMANDE',
      array[coalesce(v_commune, ''), new.num_suivi, v_libelle]
    );
  end if;
  return new;
exception when others then
  raise warning 'assistant_notification_ignoree: %', sqlerrm;
  return new;
end $$;

revoke all on function public.demandes_notifier_assistant() from public, anon, authenticated;

drop trigger if exists trg_demandes_notifier_assistant on public.demandes;
create trigger trg_demandes_notifier_assistant
  after update of statut on public.demandes
  for each row
  when (old.statut is distinct from new.statut)
  execute function public.demandes_notifier_assistant();
