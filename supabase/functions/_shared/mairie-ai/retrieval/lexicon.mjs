// Recherche lexicale pure sur le noyau embarqué (candidats non validés). La recherche en base (lex_lookup_search)
// ne servira les réponses qu'après validation des termes (Phase D).
import { findLocalites, findTerms } from "../nlu/engine.mjs";

export function chercherLexique(texte) {
  return { termes: findTerms(texte), localites: findLocalites(texte), source: "noyau", valide: false };
}
