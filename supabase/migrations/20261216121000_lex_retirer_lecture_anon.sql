-- Dictionnaire municipal (lexicon) : appliquée en production le 2026-12-16 (version 20261216121000).
-- Copie fidèle de supabase_migrations.schema_migrations, récupérée le 2026-12-28.
-- Défense en profondeur : le lexique n'a pas de lecture publique anonyme à ce jour.
-- Constat (2026-12-16) : anon a SELECT sur 6 tables lex_* (toutes colonnes, dont created_by,
-- updated_by, published_by, validated_by, notes, confidence, source_id) et EXECUTE sur lex_search,
-- mais les politiques appellent lex_has_role, dont EXECUTE est refusé à anon :
-- toute requête anonyme échoue déjà ("permission denied for function lex_has_role").
-- Rien ne fuit aujourd'hui, mais un simple GRANT EXECUTE à anon exposerait ces colonnes internes.
-- Cette migration aligne les droits sur le comportement réel. Aucun changement fonctionnel.
-- Une lecture publique future devra passer par des GRANT par colonnes + un contrôle dédié.

revoke select on public.lex_entries      from anon;
revoke select on public.lex_examples     from anon;
revoke select on public.lex_relations    from anon;
revoke select on public.lex_senses       from anon;
revoke select on public.lex_translations from anon;
revoke select on public.lex_variants     from anon;
revoke execute on function public.lex_search(uuid, text, text, integer) from public, anon;
grant  execute on function public.lex_search(uuid, text, text, integer) to authenticated, service_role;
-- lex_languages (langues actives) reste lisible par anon : aucune donnée sensible.;
