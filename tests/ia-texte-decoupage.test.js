"use strict";
// La réponse du modèle (propositions séparées par ---) doit donner plusieurs textes, sans numérotation.
const assert = require("node:assert/strict"), fs = require("node:fs"), path = require("node:path"), vm = require("node:vm");
const src = fs.readFileSync(path.join(__dirname, "../supabase/functions/ia-texte/index.ts"), "utf8");
const bloc = src.match(/const textes = (texte\.split[\s\S]*?\.slice\(0, 3\));/)[1].replace(/: string\)/g, ")");
const texte = "1. Première proposition assez longue\n---\n2) Deuxième proposition assez longue\n\n---\n\nTroisième proposition assez longue";
assert.deepEqual([...vm.runInNewContext(bloc, { texte })], [
  "Première proposition assez longue", "Deuxième proposition assez longue", "Troisième proposition assez longue"
]);
console.log("PASS: découpage des propositions de ia-texte");
