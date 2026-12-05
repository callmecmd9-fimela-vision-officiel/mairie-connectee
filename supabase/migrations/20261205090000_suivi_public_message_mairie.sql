-- Suivi public (numéro + téléphone) : le citoyen voit aussi le message de la mairie (réponse de l'agent), comme dans suivre_demande().
-- Le message n'est visible que pour les statuts où l'agent répond au citoyen. Colonne ajoutée en fin de vue : les appels existants ne changent pas.
-- Idempotent. Retour arrière : recréer la vue sans la colonne reponse.
begin;
create or replace view public.v_suivi_public with (security_invoker = true, security_barrier = true) as
  select d.num_suivi, d.statut, d.montant_du, coalesce(d.updated_at, d.created_at) as date_maj, d.lieu_retrait,
         d.presence_requise, d.presence_pieces,
         case when d.statut in ('traitee','redirigee','rejetee','en_attente_pieces','cloturee','acceptee','pret_a_retirer') then nullif(btrim(d.reponse),'') end as reponse
    from public.demandes d where d.num_suivi is not null;
revoke all on public.v_suivi_public from public, anon, authenticated;
commit;
