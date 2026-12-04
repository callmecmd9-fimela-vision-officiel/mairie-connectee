/* Le message affiché en haut de page est vert pour une réussite et rouge pour une erreur (rouge en cas de doute). */
const fs = require("fs");
const path = require("path");
const src = fs.readFileSync(path.join(__dirname, "..", "js", "core.js"), "utf8");
const m = src.match(/const alCls = m => \{[\s\S]*?\n\};/);
if (!m) throw new Error("alCls introuvable dans js/core.js");
const alCls = eval("(" + m[0].replace("const alCls = ", "").replace(/;\s*$/, "") + ")");
const vert = [
  "Courrier enregistré.",
  "Statut mis à jour.",
  "Délibération enregistrée.",
  "Arrêté publié dans Publications.",
  "Cimetière supprimé.",
  "Relance envoyée.",
  "Budget 2027 créé (étape : débat d’orientation budgétaire).",
  "Document archivé."
];
const rouge = [
  "Chargement partiel de x : boom",
  "new row violates row-level security policy",
  "Choisissez la copie signée.",
  "Crédit insuffisant : 10 FCFA déjà engagés",
  "Impossible d’enregistrer : erreur",
  "duplicate key value violates unique constraint",
  "Courrier non enregistré",
  ""
];
let ko = 0;
vert.forEach(x => alCls(x) !== "al ok" && (console.log("FAIL (doit être vert) :", x), ko++));
rouge.forEach(x => alCls(x) !== "al" && (console.log("FAIL (doit être rouge) :", x), ko++));
if (ko) process.exit(1);
console.log("OK message vert/rouge");
