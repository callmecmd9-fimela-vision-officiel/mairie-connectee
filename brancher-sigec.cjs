const fs = require("fs");
const M = "20261215090000_signalements_naissances_deces.sql";
function patch(f, faire) {
  const a = fs.readFileSync(f, "utf8");
  if (a.includes(f.endsWith(".html") ? "signalements-ec.js" : f.endsWith("assets-versions.test.js") ? "tags.length, 59" : M)) return console.log("déjà fait :", f);
  const b = faire(a);
  if (b === a) throw new Error("Point d'insertion introuvable dans " + f);
  fs.writeFileSync(f, b);
  console.log("ok :", f);
}
patch("mairie.html", s => s.replace('<script src="/js/actions.js', '<script src="/js/signalements-ec.js?v=1" defer></script><script src="/js/actions.js'));
patch("tests/migration-history-integrity.test.js", s => s.replace(/('20261214200000_visite_guidee\.sql')/, `$1,\n  '${M}'`));
patch("supabase/PRODUCTION_VERSION_MAP.md", s => s.trimEnd() + `\n\n- \`${M}\` : en attente d’application.\n`);
patch("tests/assets-versions.test.js", s => s.replace("assert.equal(tags.length, 58);", "assert.equal(tags.length, 59);").replace("sunutaxe-onglet.js", "sunutaxe-onglet.js, signalements-ec.js"));
require("child_process").execFileSync(process.execPath, ["scripts/versionner-assets.js", "--write"], { stdio: "inherit" });
