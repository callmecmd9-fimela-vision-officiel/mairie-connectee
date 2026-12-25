const fs = require("node:fs");
const assert = require("node:assert/strict");

const core = fs.readFileSync("js/core.js", "utf8");
const editor = fs.readFileSync("js/lexicon-editor.js", "utf8");

assert.match(core, /\(v === "lex_editor" && S\.lexOn && !!S\.role && !!S\.cid\)/,
  "Le routage doit autoriser l'atelier aux agents municipaux connectés; le rôle lexicon sera vérifié dans la page.");
assert.match(core, /\["lex_editor", "Atelier éditorial MAIRIE LEXICON", "lexicon"\]/,
  "Le menu municipal doit exposer l'atelier éditorial.");
assert.match(
  editor,
  /Object\.assign\(V,\s*\{\s*lex_editor:\s*lxePage\s*\}\)/,
  "La route de l'atelier doit correspondre au menu."
);
assert.match(
  editor,
  /x\.status\s*===\s*"arbitration"\s*\?\s*"Arbitrage requis"/,
  "Une contribution en arbitrage ne doit pas être validée par le circuit ordinaire."
);
assert.doesNotMatch(editor, /\["submitted","in_review","arbitration"\]\.includes\(x\.status\)/,
  "Le circuit ordinaire ne doit pas accepter les contributions en arbitrage.");

console.log("PASS: MAIRIE LEXICON editorial route and arbitration guard");
