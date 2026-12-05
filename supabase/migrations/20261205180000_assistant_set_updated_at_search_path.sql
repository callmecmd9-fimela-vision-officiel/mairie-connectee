-- Fixe le chemin de recherche de la fonction de déclencheur assistant_set_updated_at (alerte de sécurité Supabase « search_path mutable »).
-- Sans effet sur le comportement : la fonction n'appelle que now(). Idempotent. Retour arrière : alter function ... reset search_path.
alter function public.assistant_set_updated_at() set search_path = '';
