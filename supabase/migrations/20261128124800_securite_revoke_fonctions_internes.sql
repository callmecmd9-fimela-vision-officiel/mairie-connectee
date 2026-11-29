-- Appliquée en production (aiqegpijisspankpkwfj) le 2026-11-28.
-- Fonctions internes : plus appelables directement via l'API par anon / authenticated.
revoke execute on function public._garde(text) from public, anon, authenticated;
revoke execute on function public._garde_am(text) from public, anon, authenticated;
revoke execute on function public.handle_updated_at() from public, anon, authenticated;
