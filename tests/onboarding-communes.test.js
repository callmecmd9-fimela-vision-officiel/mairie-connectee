// node tests/onboarding-communes.test.js : garde-fous statiques du SQL d'onboarding P3 (28/11/2026). Le test d'intégration PostgreSQL est tests/postgres/onboarding-communes-integration.sh.
const assert = require("node:assert/strict"), fs = require("node:fs"), path = require("node:path");
const R = path.join(__dirname, "..");
const F = ["supabase/proposed/20261128130000_p3_onboarding_communes_base.sql", "supabase/proposed/20261128130100_p3_onboarding_communes_catalogue.sql"];
const strip = s => s.replace(/--[^\n]*/g, "");
const TOUT = F.map(f => strip(fs.readFileSync(path.join(R, f), "utf8")));
let n = 0; const ok = (m, f) => { f(); n++; console.log("OK  ", m); };
ok("aucune instruction destructrice (delete, drop, truncate, alter, grant, revoke, create policy)", () => TOUT.forEach((s, i) => assert.doesNotMatch(s, /\b(delete|drop|truncate|alter|grant|revoke|create\s+(or\s+replace\s+)?(policy|function|table))\b/i, F[i])));
ok("cible exactement fatick, djilass, joal, djirnda ; jamais fimela (sauf source en lecture) ni diofior", () => TOUT.forEach((s, i) => {
  assert.doesNotMatch(s, /diofior/i, F[i]);
  [...s.matchAll(/slug\s+in\s*\(([^)]*)\)/gi)].forEach(m => assert.equal(m[1].replace(/\s/g, ""), "'fatick','djilass','joal','djirnda'", F[i]));
}));
ok("chaque insert est protégé (on conflict ou not exists) ; la source Fimela n'est lue que par select", () => TOUT.forEach((s, i) => {
  s.split(/;/).filter(x => /\binsert\b/i.test(x)).forEach(x => assert.match(x, /on\s+conflict|not\s+exists/i, F[i] + " : insert non idempotent"));
  [...s.matchAll(/(\w+\.)?slug\s*=\s*'fimela'/gi)].forEach(m => assert.equal(m[1], "f.", F[i] + " : fimela ne doit être que la source (alias f) d'un select"));
}));
ok("le seul update (repère de Joal) ne s'applique qu'à une commune sans repère", () => {
  const u = TOUT.join(";").split(";").filter(x => /\bupdate\b/i.test(x)); assert.equal(u.length, 1);
  assert.match(u[0], /where\s+slug\s*=\s*'joal'\s+and\s+latitude\s+is\s+null\s+and\s+longitude\s+is\s+null\s+and\s+bbox\s+is\s+null\s+and\s+geojson_perimetre\s+is\s+null/i);
});
ok("catalogue : copié inactif, uniquement les démarches actives, sans tarifs", () => {
  assert.match(TOUT[1], /false,\s*d\.famille/); assert.match(TOUT[1], /'inactif'/); assert.match(TOUT[1], /d\.actif/); assert.doesNotMatch(TOUT[1], /tarifs_demarches/i);
});
ok("aucun secret ni donnée de paiement dans l'initialisation", () => TOUT.forEach(s => assert.doesNotMatch(s, /api_key|api_secret|parametres_paiement|paiement_mobile_config/i)));
ok("VERIFY_ONBOARDING_COMMUNES.sql : lecture seule", () => assert.doesNotMatch(strip(fs.readFileSync(path.join(R, "supabase/VERIFY_ONBOARDING_COMMUNES.sql"), "utf8")), /\b(insert|update|delete|drop|alter|truncate|grant|revoke|create)\b/i));
ok("script d'intégration présent et exécutable", () => {
  const f = "tests/postgres/onboarding-communes-integration.sh";
  // Windows n'a pas de bit d'exécution : on vérifie celui enregistré par Git.
  if (process.platform === "win32") assert.match(require("node:child_process").execFileSync("git", ["ls-files", "-s", f], { cwd: R, encoding: "utf8" }), /^100755 /);
  else assert.ok(fs.statSync(path.join(R, f)).mode & 0o100);
});
console.log("TOUS OK (" + n + ")");
