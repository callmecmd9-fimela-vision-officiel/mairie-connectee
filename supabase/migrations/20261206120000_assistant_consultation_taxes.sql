-- Lot 15 : consultation des taxes à payer depuis WhatsApp (LECTURE SEULE, aucun paiement). Additif, idempotent.
-- Preuve de propriété : le numéro WhatsApp doit être le numéro déclaré du contribuable (9 derniers chiffres), comme pour le suivi des demandes.
-- Même réponse (liste vide) pour « numéro inconnu » et « aucune taxe » : on ne révèle pas si un numéro figure au registre.
-- Plafond : 20 consultations par heure et par numéro (erreur 54000 au-delà). Réservée au serveur (service_role).
-- Retour arrière : drop function public.assistant_taxes_a_payer(uuid, text); puis recréer la contrainte d'actions sans TAXES.
begin;
alter table public.assistant_menu_items drop constraint if exists assistant_menu_items_action_check;
alter table public.assistant_menu_items add constraint assistant_menu_items_action_check
  check (action in ('MENU', 'REPONSE', 'SUIVI_DEMANDE', 'HORAIRES', 'CONTACT', 'TARIFS', 'HUMAIN', 'NOTIFICATIONS', 'RDV', 'DEMANDE', 'TAXES'));

create or replace function public.assistant_taxes_a_payer(p_commune uuid, p_tel text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  digits text := regexp_replace(coalesce(p_tel, ''), '\D', '', 'g');
  h text;
  res jsonb;
begin
  if p_commune is null or char_length(digits) < 9 or char_length(digits) > 15 then return '[]'::jsonb; end if;
  if not exists (select 1 from public.communes c where c.id = p_commune and c.statut in ('essai', 'actif')) then return '[]'::jsonb; end if;
  h := encode(extensions.digest(convert_to(right(digits, 9), 'UTF8'), 'sha256'), 'hex');
  perform private.limiter('assistant_taxes:tel:' || h, 20, interval '1 hour');
  select coalesce(jsonb_agg(jsonb_build_object('libelle', left(x.libelle, 60), 'annee', x.annee, 'montant', x.montant_du, 'statut', x.statut) order by x.annee desc, x.libelle), '[]'::jsonb)
    into res
    from (
      select t.libelle, r.annee, r.montant_du, r.statut
        from public.roles_imposition r
        join public.contribuables c on c.id = r.contribuable_id and c.commune_id = r.commune_id
        join public.taxes_locales t on t.id = r.taxe_id
       where r.commune_id = p_commune
         and r.statut in ('emise', 'en_attente_paiement')
         and right(regexp_replace(coalesce(c.telephone, ''), '\D', '', 'g'), 9) = right(digits, 9)
       order by r.annee desc, t.libelle
       limit 10
    ) x;
  return res;
end $$;
revoke all on function public.assistant_taxes_a_payer(uuid, text) from public, anon, authenticated;
grant execute on function public.assistant_taxes_a_payer(uuid, text) to service_role;
commit;
