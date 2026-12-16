-- MAIRIE AI — verrou du jeu de test (Cahier §15, Phase B) : une phrase de split = 'test' ne peut ni être modifiée,
-- ni supprimée, ni basculée vers 'dev'. Seul le retrait explicite de ce déclencheur (migration) permet de la changer.
-- Additif ; ai_eval_utterances est vide et réservée au service.
CREATE OR REPLACE FUNCTION private.ai_eval_test_lock()
RETURNS trigger LANGUAGE plpgsql SET search_path = ''
AS $f$
BEGIN
  IF OLD.split = 'test' THEN
    RAISE EXCEPTION 'Jeu de test verrouillé : une phrase de test ne se modifie ni ne se supprime' USING ERRCODE = '42501';
  END IF;
  IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
  IF NEW.split = 'test' THEN
    RAISE EXCEPTION 'Jeu de test verrouillé : on ne bascule pas une phrase existante vers le test' USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END $f$;
REVOKE ALL ON FUNCTION private.ai_eval_test_lock() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS ai_eval_utterances_test_lock ON public.ai_eval_utterances;
CREATE TRIGGER ai_eval_utterances_test_lock BEFORE UPDATE OR DELETE ON public.ai_eval_utterances
  FOR EACH ROW EXECUTE FUNCTION private.ai_eval_test_lock();
