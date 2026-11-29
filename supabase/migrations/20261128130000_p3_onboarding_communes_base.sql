-- APPLIQUÉE en production le 2026-11-29 (version 20261128130000), enregistrée dans supabase_migrations.
-- P3 — Initialisation de base des communes d'essai : fatick, djilass, joal, djirnda.
-- PROPOSÉ, NON APPLIQUÉ. Additif et idempotent : aucun DELETE/DROP/UPDATE de donnée existante, relançable sans effet.
-- Ne touche jamais fimela (pilote) ni commune-de-diofior (tests). Testé uniquement sur PostgreSQL local ou jetable (tests/postgres/onboarding-communes-integration.sh).
-- Rien ici n'invente de donnée de commune : population, couleur, blason, contacts, tarifs, paiement, comptes agents restent à saisir par la commune (voir docs/ONBOARDING_COMMUNES_P3.md).

do $p3$
declare c record;
begin
  for c in select id, slug from public.communes where slug in ('fatick','djilass','joal','djirnda') and statut in ('essai','actif') loop
    -- 1. fiche d'identité (indicateurs) : ligne présente (valeurs vides, à compléter dans l'interface)
    insert into public.indicateurs(commune_id) values (c.id) on conflict (commune_id) do nothing;
    -- 2. paramètres de sécurité explicites, mêmes valeurs que Fimela (déconnexion 60 min, mot de passe 12 caractères mini) ; une valeur déjà fixée n'est jamais écrasée
    insert into public.parametres_systeme(commune_id, cle, valeur)
    values (c.id::text, 'idle_min', to_jsonb(60)), (c.id::text, 'mdp_min', to_jsonb(12))
    on conflict (commune_id, cle) do nothing;
  end loop;
end
$p3$;

-- 3. Joal : aucun repère carte. Centre APPROXIMATIF (Joal-Fadiouth, ≈ 14,167 N / 16,833 O), même gabarit que les autres communes (« approximatif »),
--    renseigné seulement si la commune n'a encore aucun repère. À corriger par la commune (périmètre réel) dès que disponible.
update public.communes
set latitude = 14.167, longitude = -16.833, zoom_defaut = 12,
    bbox = jsonb_build_object('east', -16.763, 'west', -16.903, 'north', 14.237, 'south', 14.097),
    geojson_perimetre = jsonb_build_object('type', 'Feature',
      'geometry', jsonb_build_object('type', 'Polygon', 'coordinates', jsonb_build_array(jsonb_build_array(
        jsonb_build_array(-16.903, 14.097), jsonb_build_array(-16.763, 14.097), jsonb_build_array(-16.763, 14.237),
        jsonb_build_array(-16.903, 14.237), jsonb_build_array(-16.903, 14.097)))),
      'properties', jsonb_build_object('nom', 'Joal', 'approximatif', true))
where slug = 'joal' and latitude is null and longitude is null and bbox is null and geojson_perimetre is null;
