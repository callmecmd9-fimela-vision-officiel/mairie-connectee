-- 1. SÉCURITÉ : retire aux rôles anon et authenticated les droits TRUNCATE, TRIGGER et REFERENCES sur toutes les tables publiques.
--    TRUNCATE ignore la sécurité par ligne (RLS) : tout utilisateur connecté, citoyens anonymes compris, pouvait vider 21 tables
--    (budgets, engagements, parcelles, votes de délibération, signalements, etc.). Aucune fonction de l'application n'en a besoin :
--    la purge des données de test s'exécute avec les droits du propriétaire (fonction SECURITY DEFINER).
-- 2. BUDGET (lot L1 de docs/CYCLE_BUDGETAIRE_P9.md) : le module reste suspendu (budget_local) ; ces gardes s'appliquent dès sa réactivation.
--    a. lignes de budget figées après le vote (et montant réalisé figé à la clôture) ;
--    b. engagement : montant et ligne figés dès qu'il n'est plus « engagé » ;
--    c. engagement : création sans champs d'ordonnancement ni de paiement, rattaché à une ligne de dépense ;
--    d. engagement : contrôle de disponibilité de crédit (somme des engagements non annulés <= montant prévu), avec verrou de la ligne ;
--    e. validation des 5 contraintes NOT VALID (tables vides en production : aucune reprise de données).
--    Non traité ici (à faire valider par un comptable public) : montant réalisé dérivé, nomenclature, équilibre par section.
-- Idempotent. Retour arrière : drop trigger/function ci-dessous ; les droits retirés se remettent par grant (déconseillé).
begin;

-- 1. Droits dangereux
revoke truncate, references, trigger on all tables in schema public from anon, authenticated;
alter default privileges in schema public revoke truncate, references, trigger on tables from anon, authenticated;

-- 2a. Lignes de budget : figées après le vote
create or replace function private.budget_lignes_garde() returns trigger
language plpgsql set search_path = '' as $$
declare
  v_statut text;
begin
  if current_user not in ('anon', 'authenticated') then
    return coalesce(new, old);
  end if;

  if tg_op = 'UPDATE' and new.budget_id is distinct from old.budget_id then
    raise exception 'Une ligne ne peut pas être déplacée vers un autre budget.' using errcode = '23514';
  end if;

  select b.statut into v_statut from public.budgets b where b.id = coalesce(new.budget_id, old.budget_id);

  if v_statut in ('vote', 'approuve', 'cloture') then
    if tg_op = 'INSERT' then
      raise exception 'Budget voté : on ne peut plus ajouter de ligne (statut « % »).', v_statut using errcode = '23514';
    elsif tg_op = 'DELETE' then
      raise exception 'Budget voté : on ne peut plus supprimer de ligne (statut « % »).', v_statut using errcode = '23514';
    elsif (new.chapitre, new.article, new.type_recette_depense, new.montant_prevu)
          is distinct from (old.chapitre, old.article, old.type_recette_depense, old.montant_prevu) then
      raise exception 'Budget voté : la ligne n''est plus modifiable (statut « % »).', v_statut using errcode = '23514';
    elsif v_statut = 'cloture' and new.montant_realise is distinct from old.montant_realise then
      raise exception 'Budget clôturé : le montant réalisé n''est plus modifiable.' using errcode = '23514';
    end if;
  end if;
  return coalesce(new, old);
end $$;
revoke all on function private.budget_lignes_garde() from public, anon, authenticated;
drop trigger if exists trg_budget_lignes_garde on public.budget_lignes;
create trigger trg_budget_lignes_garde before insert or update or delete on public.budget_lignes
  for each row execute function private.budget_lignes_garde();

-- 2b, 2c. Engagements : gel du montant et de la ligne, création sans champs de circuit
create or replace function private.engagements_gel() returns trigger
language plpgsql set search_path = '' as $$
begin
  if current_user not in ('anon', 'authenticated') then
    return new;
  end if;

  if tg_op = 'INSERT' then
    if (new.ordonnateur_id, new.date_ordonnancement, new.comptable_public, new.statut_tresor, new.ref_quittance_tresor, new.date_paiement_tresor)
       is distinct from (null::uuid, null::date, null::text, null::text, null::text, null::date) then
      raise exception 'Un engagement est créé sans champs d''ordonnancement ni de paiement.' using errcode = '55000';
    end if;
    return new;
  end if;

  if old.statut <> 'engage' and (new.montant, new.budget_ligne_id) is distinct from (old.montant, old.budget_ligne_id) then
    raise exception 'Engagement « % » : le montant et la ligne budgétaire ne sont plus modifiables (annulez et recréez).', old.statut using errcode = '55000';
  end if;
  return new;
end $$;
revoke all on function private.engagements_gel() from public, anon, authenticated;
-- Nom choisi pour s'exécuter avant trg_engagements_circuit puis trg_engagements_credit (ordre alphabétique des déclencheurs).
drop trigger if exists trg_engagements_a_gel on public.engagements;
create trigger trg_engagements_a_gel before insert or update on public.engagements
  for each row execute function private.engagements_gel();

-- 2d. Disponibilité de crédit (pour tous les appelants). Le verrou de la ligne sérialise les engagements concurrents.
create or replace function private.engagements_credit() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_type text;
  v_prevu numeric;
  v_engage numeric;
begin
  if new.statut = 'annule' then
    return new;
  end if;
  if tg_op = 'UPDATE' and new.montant = old.montant and new.budget_ligne_id = old.budget_ligne_id and old.statut <> 'annule' then
    return new;
  end if;

  select l.type_recette_depense, l.montant_prevu into v_type, v_prevu
    from public.budget_lignes l where l.id = new.budget_ligne_id for update;
  if v_type is null then
    raise exception 'Ligne budgétaire introuvable.' using errcode = '23503';
  end if;
  if v_type <> 'depense' then
    raise exception 'Un engagement se rattache à une ligne de dépense.' using errcode = '23514';
  end if;

  select coalesce(sum(e.montant), 0) into v_engage
    from public.engagements e
   where e.budget_ligne_id = new.budget_ligne_id and e.statut <> 'annule' and e.id is distinct from new.id;
  if v_engage + new.montant > v_prevu then
    raise exception 'Crédit insuffisant : % FCFA déjà engagés sur % FCFA prévus, il reste % FCFA.',
      v_engage, v_prevu, greatest(v_prevu - v_engage, 0) using errcode = '23514';
  end if;
  return new;
end $$;
revoke all on function private.engagements_credit() from public, anon, authenticated;
drop trigger if exists trg_engagements_credit on public.engagements;
create trigger trg_engagements_credit before insert or update on public.engagements
  for each row execute function private.engagements_credit();

-- 2e. Contraintes posées « NOT VALID » : validées (tables vides en production)
alter table public.budgets validate constraint budgets_dob_avant_vote_chk;
alter table public.budgets validate constraint budgets_transmission_apres_dob_chk;
alter table public.budgets validate constraint budgets_tutelle_avant_approbation_chk;
alter table public.engagements validate constraint engagements_ordonnancement_chk;
alter table public.engagements validate constraint engagements_paiement_tresor_chk;

commit;
