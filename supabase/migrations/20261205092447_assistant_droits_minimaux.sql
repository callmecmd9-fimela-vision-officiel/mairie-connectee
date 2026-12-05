-- =====================================================================
-- Assistant virtuel - Lot 9 : droits minimaux (idempotent)
-- Constat (audit des privilèges sur PostgreSQL) : les droits par défaut de Supabase laissaient aux rôles client
--  * TRUNCATE sur les tables assistant_* : TRUNCATE ignore le RLS (vide toute la table, toutes communes confondues)
--  * REFERENCES et TRIGGER, inutiles
--  * SELECT sur assistant_conversations (hash des citoyens, état) et assistant_messages, que l'interface n'utilise pas
--    (les statistiques passent par assistant_stats)
--  * EXECUTE sur des fonctions de déclencheur
-- Ordre : après 20261204180000.
-- =====================================================================
do $$
declare t text;
begin
  for t in select tablename from pg_tables where schemaname = 'public' and tablename like 'assistant\_%' escape '\'
  loop
    execute format('revoke truncate, references, trigger on public.%I from anon, authenticated', t);
    execute format('revoke references on public.%I from anon, authenticated', t);
  end loop;
end $$;

-- Données de fonctionnement du moteur : réservées aux Edge Functions (service_role)
revoke all on public.assistant_conversations, public.assistant_messages from anon, authenticated;

-- Fonctions de déclencheur : jamais appelées par un client
revoke execute on function public.assistant_seed_menu() from public, anon, authenticated;
revoke execute on function public.assistant_set_updated_at() from public, anon, authenticated;
