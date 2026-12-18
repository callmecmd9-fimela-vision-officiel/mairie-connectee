// Reconnaissance vocale : Phase F, après décision explicite du propriétaire. Aucun fournisseur branché.
import { ErreurFournisseur } from "./errors.mjs";
export const asrStub = { name: "asr-stub", disponible: false, async transcribe() { throw new ErreurFournisseur("asr-stub", "non_disponible"); } };
