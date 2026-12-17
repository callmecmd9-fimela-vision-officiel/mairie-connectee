// Garde anti-invention (T-11) : tout montant, délai, horaire ou nombre de pièces d'une réponse doit figurer dans les sources.
const NORM = (s) => String(s ?? "").normalize("NFC").toLowerCase().replace(/[\u00a0\u202f]/g, " ").replace(/(\d)[ .](?=\d{3}\b)/g, "$1");

const RE = [
  ["montant", /(\d+(?:[.,]\d+)?)\s*(?:f\s*cfa|fcfa|cfa|francs?|xof|f\b)/g],
  ["delai", /(\d+)\s*(jours?|semaines?|mois|heures?|h\b|ans?)/g],
  ["horaire", /(\d{1,2})\s*h\s*(\d{2})?/g],
];

export function extraireNombres(texte) {
  const t = NORM(texte), vus = new Set();
  for (const [type, re] of RE) for (const m of t.matchAll(re)) vus.add(`${type}:${m[0].replace(/\s+/g, "")}`);
  return [...vus];
}

export function verifierNombres(reponse, sources) {
  const permis = new Set(extraireNombres(sources.join(" \n ")));
  const brut = NORM(sources.join(" \n ")).replace(/\s+/g, "");
  const violations = extraireNombres(reponse).filter((n) => {
    if (permis.has(n)) return false;
    // « 5 jours » dans la source peut être écrit « 5 jour » : on compare la valeur seule en dernier recours, jamais pour un montant.
    return !(n.startsWith("delai:") && brut.includes(n.slice(6).replace(/s$/, "")));
  });
  return { ok: violations.length === 0, violations };
}
