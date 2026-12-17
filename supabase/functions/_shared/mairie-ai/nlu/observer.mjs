// @ts-self-types="./observer.d.mts"
// Mode observation : journalise un état technique, jamais le texte, ni les localités, ni l'appelant.
// Ne modifie pas la réponse et n'échoue jamais.
import { analyze } from "./engine.mjs";

export function observer(texte, { actif = false, log = console.log } = {}) {
  if (!actif) return;
  try {
    const r = analyze(texte);
    log(`assistant-chat : lexique issue=${r.issue} langue=${r.language ?? "inconnue"} intention=${r.intent ?? "-"} v=${r.lexicon_version}`);
  } catch {
    log("assistant-chat : lexique en échec");
  }
}
