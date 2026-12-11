-- Téléphone OBLIGATOIRE aussi pour les demandes insérées DIRECTEMENT dans public.demandes (dépôt au guichet, js/guichet.js).
-- Complète 20261211160000 (creer_demande) : le guichet n'appelle pas cette RPC, il fait un INSERT via l'API (rôle authenticated,
-- réservé au personnel par la RLS). Sans ce déclencheur, un ancien écran en cache ou un appel direct pouvait créer une demande
-- sans numéro joignable.
--
-- Conception pour ne RIEN changer au circuit des demandes :
--  * AFTER INSERT, FOR EACH ROW : le déclencheur ne modifie jamais la ligne (aucun effet sur num_suivi, montant, statut ni sur les
--    déclencheurs BEFORE existants) ; il s'exécute APRÈS la RLS, donc une écriture hors commune reste refusée en 42501
--    (VERIFY_ALL.sql, section 3, inchangé).
--  * INSERT seulement : aucune mise à jour (encaissement, retrait, changements de statut, purge) n'est concernée ; les demandes
--    existantes ne sont ni vérifiées ni modifiées.
--  * Seuls les rôles de l'API (authenticated, anon) sont contrôlés. Les fonctions SECURITY DEFINER (creer_demande,
--    assistant_demande_creer) s'exécutent sous leur propriétaire et valident déjà le numéro ; service_role, postgres et les
--    scripts de maintenance ou de test ne sont pas concernés.
--  * Règle identique à creer_demande : 9 à 15 chiffres ; chiffres, espaces, + ( ) . - seulement. Acceptée si `contact` OU
--    `telephone` la respecte (le guichet remplit les deux, l'assistant WhatsApp remplit `telephone`).
--  * Erreur : « Téléphone requis » (SQLSTATE 23514) ; le guichet l'affiche telle quelle (« Dépôt refusé : Téléphone requis »).
-- Idempotente et rejouable. Retour arrière :
--   drop trigger if exists trg_demandes_telephone_obligatoire on public.demandes;
--   drop function if exists public.demandes_garde_telephone();

create or replace function public.demandes_garde_telephone() returns trigger
language plpgsql set search_path to '' as $function$
begin
  if current_user::text not in ('authenticated', 'anon') then return null; end if;
  if (coalesce(new.contact, '') ~ '^[+()0-9 .-]{9,40}$'
        and char_length(regexp_replace(new.contact, '\D', '', 'g')) between 9 and 15)
     or (coalesce(new.telephone, '') ~ '^[+()0-9 .-]{9,40}$'
        and char_length(regexp_replace(new.telephone, '\D', '', 'g')) between 9 and 15) then
    return null;
  end if;
  raise exception 'Téléphone requis'
    using errcode = '23514', hint = '9 à 15 chiffres ; chiffres, espaces et + ( ) . - seulement.';
end;
$function$;

revoke all on function public.demandes_garde_telephone() from public, anon, authenticated;

drop trigger if exists trg_demandes_telephone_obligatoire on public.demandes;
create trigger trg_demandes_telephone_obligatoire
  after insert on public.demandes
  for each row execute function public.demandes_garde_telephone();

-- Contrôle après application (SQL) :
--   select tgname, tgenabled, pg_get_triggerdef(oid) from pg_trigger
--    where tgrelid = 'public.demandes'::regclass and tgname = 'trg_demandes_telephone_obligatoire';
--   -- attendu : une ligne, tgenabled = 'O', AFTER INSERT ... FOR EACH ROW
