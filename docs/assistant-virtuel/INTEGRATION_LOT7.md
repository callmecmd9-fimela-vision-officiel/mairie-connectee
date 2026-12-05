# Assistant virtuel - Lot 7 : statistiques et finition

Prérequis : lots 1 à 6. Remplace `js/assistant.js`, `whatsapp-assistant/index.ts` et deux fichiers de test.

1. Ajouter `20261205092444_assistant_stats.sql` dans `pendingFiles` et `PRODUCTION_VERSION_MAP.md`, puis `supabase db push`.
2. Redéployer : `supabase functions deploy whatsapp-assistant --no-verify-jwt`.
3. L'onglet Assistant affiche « Statistiques (30 jours) » : messages, conversations, taux de messages non compris, échecs, demandes d'agent, actions les plus utilisées. Agrégats seulement, réservés aux rôles de gestion, limités à la commune de l'appelant.
4. Le webhook marque désormais `NON_COMPRIS` tout texte hors menu (le mot « menu » n'est pas compté).

Tests : `bash supabase/tests/edge/run.sh` (51 vérifications) ; base de DÉVELOPPEMENT : `psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f supabase/tests/assistant_agent.sql` (droits agent, isolation entre communes, STOP, statistiques).
Non exécuté ici : les tests SQL (pas de Postgres ; syntaxe des 7 migrations validée avec un analyseur PostgreSQL) et tout appel réel à Meta.
