// T-11 anti-invention : aucun montant, délai ou horaire absent des sources.
const assert = require("node:assert/strict");
const path = require("node:path");
const { pathToFileURL } = require("node:url");

(async () => {
  const g = await import(pathToFileURL(path.join(__dirname, "../supabase/functions/_shared/mairie-ai/answer/numeric-guard.mjs")).href);
  const src = ["Extrait d'acte de naissance : frais 500 FCFA, délai 3 jours.", "Accueil : lundi au vendredi, 8h à 16h30."];

  for (const r of [
    "L'extrait coûte 500 FCFA et prend 3 jours.",
    "Le guichet ouvre à 8h.",
    "Comptez 500 F CFA.",
    "Aucun chiffre ici.",
  ]) assert.deepEqual(g.verifierNombres(r, src), { ok: true, violations: [] }, r);

  for (const r of [
    "L'extrait coûte 1000 FCFA.",
    "Le délai est de 7 jours.",
    "Le guichet ferme à 18h.",
    "Il faut 5 000 francs.",
    "Comptez 2 semaines.",
    "Frais : 500 FCFA plus 200 FCFA de timbre.",
  ]) assert.equal(g.verifierNombres(r, src).ok, false, r);

  assert.equal(g.verifierNombres("Cela coûte 500 FCFA.", []).ok, false);
  assert.equal(g.verifierNombres("Bonjour.", []).ok, true);
  assert.equal(g.verifierNombres("Frais de 5000 FCFA.", ["Frais : 5 000 FCFA"]).ok, true);
  console.log("mairie-ai-numeric-guard : OK");
})().catch((e) => { console.error(e); process.exit(1); });
