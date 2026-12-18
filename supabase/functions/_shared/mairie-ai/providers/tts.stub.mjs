// Synthèse vocale : Phase F, après décision explicite du propriétaire. Aucun fournisseur branché.
import { ErreurFournisseur } from "./errors.mjs";
export const ttsStub = { name: "tts-stub", disponible: false, async synthesize() { throw new ErreurFournisseur("tts-stub", "non_disponible"); } };
