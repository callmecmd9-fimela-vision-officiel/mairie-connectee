-- DOSSIERS SANS TÉLÉPHONE — lecture seule (aucune écriture), à exécuter dans l'éditeur SQL Supabase (rôle propriétaire : lit auth.users).
-- Contexte : depuis la migration 20261211160000, une demande sans téléphone valide est refusée. Les demandes DÉJÀ enregistrées ne sont pas modifiées ;
-- ce rapport dit lesquelles la mairie ne peut pas joindre. Aucun nom ni contact n'est affiché (pas de donnée personnelle dans les résultats).
-- « Téléphone » = demandes.telephone (paiement) OU demandes.contact saisi au dépôt, s'il ressemble à un numéro (9 chiffres ou plus) — même règle que suivi_public.
-- Catégories :
--   joignable_par_compte : aucun numéro saisi, mais le dossier est rattaché à un compte citoyen dont le téléphone est vérifié (notifications possibles) ;
--   injoignable          : ni numéro saisi, ni compte avec téléphone : seule la mairie peut agir (affichage en mairie, rappel via un proche, signalement au guichet).
-- (contact NULL est traité comme vide : sans coalesce, un contact absent ferait disparaître le dossier du rapport.)
-- Dossier « actif » = statut non final (final : traitee, rejetee, cloturee, redirigee, retire).

-- 1) Synthèse par commune
with d as (
  select c.slug, x.id, x.statut,
         (length(regexp_replace(coalesce(x.telephone, ''), '\D', '', 'g')) >= 9
          or (coalesce(x.contact, '') ~ '^[+()0-9 .-]{9,40}$' and length(regexp_replace(coalesce(x.contact, ''), '\D', '', 'g')) >= 9)) as a_numero,
         exists (select 1 from auth.users u where u.id = x.citoyen_id and coalesce(u.phone, '') <> '') as a_compte_tel
    from public.demandes x join public.communes c on c.id = x.commune_id
)
select slug as commune,
       count(*) as total,
       count(*) filter (where not a_numero and a_compte_tel) as joignable_par_compte,
       count(*) filter (where not a_numero and not a_compte_tel) as injoignable,
       count(*) filter (where not a_numero and not a_compte_tel and statut not in ('traitee', 'rejetee', 'cloturee', 'redirigee', 'retire')) as injoignable_actifs
  from d group by slug order by injoignable_actifs desc, slug;

-- 2) Détail des dossiers actifs injoignables (numéro de suivi court, type, statut, date) — à traiter en priorité
select c.slug as commune, x.num_suivi, x.type, x.statut, x.created_at::date as depose_le
  from public.demandes x join public.communes c on c.id = x.commune_id
 where not (length(regexp_replace(coalesce(x.telephone, ''), '\D', '', 'g')) >= 9
            or (coalesce(x.contact, '') ~ '^[+()0-9 .-]{9,40}$' and length(regexp_replace(coalesce(x.contact, ''), '\D', '', 'g')) >= 9))
   and not exists (select 1 from auth.users u where u.id = x.citoyen_id and coalesce(u.phone, '') <> '')
   and x.statut not in ('traitee', 'rejetee', 'cloturee', 'redirigee', 'retire')
 order by c.slug, x.created_at;
