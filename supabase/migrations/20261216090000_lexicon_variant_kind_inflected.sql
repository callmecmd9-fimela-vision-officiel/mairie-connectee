-- MAIRIE LEXICON — migration 1/5, partie A (dossier §12). PROPOSÉE, non appliquée en production.
-- Fichier séparé : une valeur d'énumération ne s'utilise pas dans la transaction qui la crée.
-- Retour arrière : PostgreSQL ne sait pas retirer une valeur d'enum ; elle reste, inutilisée.
ALTER TYPE public.lex_variant_kind ADD VALUE IF NOT EXISTS 'inflected';
