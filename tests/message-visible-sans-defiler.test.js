/* Les messages de réussite ou d'erreur s'affichent dans la fenêtre (position fixe) : plus besoin de remonter en haut de page. */
const fs = require("fs");
const path = require("path");
const assert = require("assert");
const R = p => fs.readFileSync(path.join(__dirname, "..", p), "utf8");
for (const [f, motif] of [
  ["js/core.js", /alCls\(S\.err\)\} tst/],
  ["js/superadmin.js", /alCls\(S\.err\)\} tst/],
  ["js/etat-civil.js", /alCls\(ES\.err\)\} tst/],
  ["js/citoyen.js", /class="al tst"/],
  ["js/admin-mairie.js", /AMD\.err\) : "al"\} tst/],
  ["js/guichet.js", /G\.err\) : "al"\} tst/],
  ["js/org-f.js", /ORGF\.error\) : "al"\} tst/],
  ["js/secretariat.js", /class="al tst"/]
])
  assert.ok(motif.test(R(f)), f + " : message sans position fixe");
for (const c of ["css/mairie.css", "css/citoyen.css"]) assert.ok(/\.al\.tst\{position:fixed/.test(R(c)), c + " : style .al.tst absent");
console.log("OK messages visibles sans défiler");
