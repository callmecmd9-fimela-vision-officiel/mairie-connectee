// Composition des réponses : gabarits fixes, valeurs copiées des sources. Aucun chiffre n'est écrit dans ce fichier.
import { tokens } from "../nlu/normalize.mjs";
import { verifierNombres } from "./numeric-guard.mjs";

export const GABARITS = Object.freeze({
  tarif: "Pour « {sujet} », le tarif indiqué par la commune est : {valeur}.",
  delai: "Pour « {sujet} », le délai indiqué par la commune est : {valeur}.",
  pieces: "Pour « {sujet} », les pièces à fournir sont : {valeur}.",
  horaires: "Horaires d'accueil de la mairie : {valeur}.",
  contact: "Contact de la mairie : {valeur}.",
  kb: "{sujet} : {valeur}",
  clarification: "Pouvez-vous préciser votre demande ? Par exemple : {options}.",
  indisponible: "Je n'ai pas cette information officielle. Merci de contacter l'accueil de la mairie.",
});

const REGLES = [
  ["tarif", /\b(combien|prix|co[uû]t|co[uû]te|frais|tarif|payer|paiement)\b/i],
  ["delai", /\b(d[ée]lai|combien de temps|quand|dur[ée]e)\b/i],
  ["pieces", /\b(pi[èe]ces?|documents?|dossier|fournir|apporter|justificatifs?)\b/i],
  ["horaires", /\b(horaires?|ouvert|ouvre|ferm[ée]|ferme|heures?)\b/i],
  ["contact", /\b(t[ée]l[ée]phone|contact|adresse|courriel|email|mail|joindre|appeler)\b/i],
];
export function typeQuestion(texte) {
  const t = String(texte ?? "");
  const trouves = REGLES.filter(([, re]) => re.test(t)).map(([k]) => k);
  return trouves.length === 1 ? trouves[0] : null; // plusieurs types : on demande de préciser
}

function champContact(texte) {
  const t = String(texte ?? "");
  const c = [["tel", /\b(t[ée]l[ée]phone|appeler|num[ée]ro)\b/i], ["adresse", /\badresse\b/i], ["courriel", /\b(courriel|e-?mail|mail)\b/i]].filter(([, re]) => re.test(t)).map(([k]) => k);
  return c.length === 1 ? c[0] : null;
}

const MOTS_VIDES = new Set(tokens("je j tu il on nous vous le la les l un une des d de du au aux a et ou en pour dans sur avec mon ma mes ce ca cette que qu est quoi combien comment quel quelle quels quelles prix cout frais tarif delai piece pieces document documents dossier fournir faut falloir veux voudrais obtenir demander faire horaire horaires contact mairie"));
const significatifs = (s) => tokens(s).filter((t) => t.length >= 3 && !MOTS_VIDES.has(t));

// Sujets (démarches) dont le nom partage un mot significatif avec la question ; garde les meilleurs scores.
export function sujetsCandidats(question, faits) {
  const q = new Set(significatifs(question));
  const scores = new Map();
  for (const f of faits) {
    if (f.type === "kb" || f.sujet === "mairie") continue;
    const n = significatifs(f.sujet).filter((t) => q.has(t)).length;
    if (n > 0) scores.set(f.sujet, Math.max(scores.get(f.sujet) ?? 0, n));
  }
  const max = Math.max(0, ...scores.values());
  return [...scores].filter(([, n]) => n === max).map(([s]) => s);
}

const remplir = (g, vars) => GABARITS[g].replace(/\{(\w+)\}/g, (_, k) => vars[k]);
const sources = (fs) => [...new Map(fs.map((f) => [f.source.origine + "|" + f.source.libelle, f.source])).values()];

// Niveau A : source officielle, B : fiche validée de la commune, C : aucune source fiable (jamais de chiffre).
export function composer({ question, faits = [], seuilKb = 0.35 }) {
  const C = (cle, vars = {}) => ({ text: remplir(cle, vars), level: "C", sources: [], type: cle });
  const type = typeQuestion(question);
  let res;

  if (type === "horaires" || type === "contact") {
    let f = faits.filter((x) => x.type === type);
    if (type === "contact") {
      const champ = champContact(question);
      if (champ) f = f.filter((x) => x.champ === champ); // « quelle adresse ? » n'obtient jamais un téléphone
    }
    res = f.length ? { text: remplir(type, { valeur: f.map((x) => x.valeur).join(", ") }), level: "A", sources: sources(f), type } : C("indisponible");
  } else if (type) {
    const noms = sujetsCandidats(question, faits);
    if (noms.length !== 1) {
      const proposes = [...new Set(faits.filter((x) => x.type === type).map((x) => x.sujet))].slice(0, 3);
      res = proposes.length ? C("clarification", { options: proposes.map((p) => `« ${p} »`).join(", ") }) : C("indisponible");
    } else {
      const f = faits.filter((x) => x.type === type && x.sujet === noms[0]);
      const valeurs = [...new Set(f.map((x) => x.valeur))];
      if (valeurs.length === 1) res = { text: remplir(type, { sujet: noms[0], valeur: valeurs[0] }), level: "A", sources: sources(f), type };
      else res = C("indisponible"); // aucune valeur, ou valeurs divergentes entre sources : on ne choisit pas
    }
  } else {
    const kb = faits.filter((x) => x.type === "kb" && (x.score ?? 0) >= seuilKb).sort((a, b) => b.score - a.score)[0];
    res = kb ? { text: remplir("kb", { sujet: kb.sujet, valeur: kb.valeur }), level: "B", sources: sources([kb]), type: "kb" } : C("indisponible");
  }

  // Dernier filet : tout nombre de la réponse doit figurer dans les sources utilisées.
  if (res.level !== "C") {
    const textes = faits.flatMap((f) => [f.valeur, f.sujet]);
    if (!verifierNombres(res.text, textes).ok) return C("indisponible");
  }
  return res;
}
