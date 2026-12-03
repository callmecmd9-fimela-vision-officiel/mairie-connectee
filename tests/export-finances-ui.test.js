const fs = require("fs");
const path = require("path");
let fails = 0;
function ok(nom, cond) {
  if (!cond) {
    fails++;
    console.error("ECHEC : " + nom);
  } else console.log("ok : " + nom);
}
const js = fs.readFileSync(path.join(__dirname, "..", "js", "fiscalite.js"), "utf8");
ok("appelle la RPC d'export existante", /rpc\("export_finances_locales", \{ p_annee: an \}\)/.test(js));
ok("réservé au maire et aux finances côté interface", /fxexp: \["maire", "finances"\]/.test(js));
ok("onglet Export visible seulement avec le droit", /peut\("fxexp"\) \? \[\["export", "Export"\]\] : \[\]/.test(js));
ok("année contrôlée avant l'appel", /an < 2000 \|\| an > 2100/.test(js));
ok("CSV avec marque d'ordre des octets pour Excel", /"\\ufeff" \+ x\.csv/.test(js));
ok(
  "aucune écriture : pas d'insert ni d'update dans la branche export",
  !/fxexp[\s\S]{0,900}\.(insert|update|delete)\(/.test(js.split('m == "fxcadd"')[0])
);
ok("le texte précise que ce n'est pas un format officiel", /pas un format officiel/.test(js));
process.exit(fails ? 1 : 0);
