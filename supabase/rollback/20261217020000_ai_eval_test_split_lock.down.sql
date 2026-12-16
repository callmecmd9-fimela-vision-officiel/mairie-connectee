-- Retour arrière : retire le verrou. Aucune donnée touchée.
DROP TRIGGER IF EXISTS ai_eval_utterances_test_lock ON public.ai_eval_utterances;
DROP FUNCTION IF EXISTS private.ai_eval_test_lock();
