/* Séparation ordonnateur / comptable : rôle « comptable », menu, écran de rapprochement et déclaration de la migration. Les gardes SQL sont testées
   par tests/postgres/comptable-rapprochement-integration.sh (PostgreSQL réel). */
const assert = require("assert"),
  fs = require("fs"),
  path = require("path");
const root = path.join(__dirname, "..");
const lire = f => fs.readFileSync(path.join(root, f), "utf8");
const core = lire("js/core.js"),
  rc = lire("js/rapprochement.js"),
  html = lire("mairie.html"),
  sql = lire("supabase/migrations/20261211000600_comptable_rapprochement_caisse.sql");
const grab = n => {
  const i = core.indexOf("const " + n + " = ");
  let d = 0,
    j = core.indexOf(core[core.indexOf("[", i)] == "[" && core.indexOf("[", i) < core.indexOf("{", i) ? "[" : "{", i),
    k = j;
  const o = core[j],
    c = o == "[" ? "]" : "}";
  for (; k < core.length; k++) {
    if (core[k] == o) d++;
    if (core[k] == c) {
      d--;
      if (!d) break;
    }
  }
  return eval("(" + core.slice(j, k + 1) + ")");
};
const AL = grab("AL"),
  RL = grab("RL"),
  RLH = grab("RLH"),
  RP = grab("RP");
assert.ok(AL.includes("comptable"), "comptable autorisé à se connecter (AL)");
assert.ok(RL.comptable && RLH.comptable, "libellés du rôle comptable");
assert.deepStrictEqual(
  [...RP.rapprochement].sort(),
  ["comptable", "finances", "maire"],
  "rapprochement : comptable, maire et finances (lecture)"
);
/* le comptable n'a aucun droit de menu sur les demandes, le guichet, le budget, la paie ni les citoyens */
const interdits = ["citoyens", "budget", "personnel", "paie", "civil", "params", "conseil", "territoire"];
for (const k of interdits) assert.ok(!(RP[k] || []).includes("comptable"), "comptable exclu de RP." + k);
for (const f of ["js/guichet.js", "js/paiements-demandes.js", "js/budget.js", "js/etat-civil.js"])
  assert.ok(!/RP\.\w+\s*=\s*\[[^\]]*"comptable"/.test(lire(f)), "comptable exclu de " + f);
/* écran : le client n'envoie jamais commune_id, total attendu ni écart ; validation par RPC */
assert.ok(/insert\(\{ date: dt, total_verse: \+tv, justificatif/.test(rc), "insertion limitée aux colonnes saisissables");
assert.ok(!/(total_attendu|ecart)\s*:/.test(rc.replace(/\/\*[\s\S]*?\*\//g, "")), "jamais d'écriture de total_attendu / ecart côté client");
assert.ok(!/commune_id\s*:/.test(rc), "commune_id posé par le serveur");
assert.ok(/sb\.rpc\("valider_rapprochement_caisse"/.test(rc), "validation par RPC");
assert.ok(/S\.pr == "comptable"/.test(rc), "boutons d'écriture réservés au comptable");
assert.ok(/RP\.taxes\.push\("comptable"\)/.test(rc), "lecture des recettes pour le comptable");
assert.ok(html.indexOf("/js/rapprochement.js") > html.indexOf("/js/taxes.js"), "script chargé dans mairie.html après taxes.js");
assert.ok(html.indexOf("/js/rapprochement.js") > html.indexOf("/js/budget.js"), "script chargé après core.js et budget.js");
/* Edge Function de création de comptes */
assert.ok(/const ROLES=\[[^\]]*"comptable"/.test(lire("supabase/functions/sa-admin/index.ts")), "sa-admin accepte le rôle comptable");
/* migration : gardes présentes et déclarées */
for (const [re, m] of [
  [/'conseiller','comptable'/, "profiles_role_check"],
  [/create table if not exists public\.rapprochements_caisse/, "table"],
  [/ecart numeric\(15,2\) generated always as \(total_verse - total_attendu\) stored/, "écart calculé côté serveur"],
  [/new\.total_attendu := coalesce\(/, "total attendu recalculé par trigger"],
  [/seul le comptable valide/, "garde : maire / finances ne valident pas"],
  [/Rapprochement validé : il est immuable/, "immuabilité UPDATE"],
  [/Rapprochement validé : suppression interdite/, "immuabilité DELETE"],
  [/before truncate on public\.rapprochements_caisse/, "TRUNCATE interdit"],
  [/grant insert \(date, total_verse, justificatif\)/, "droits colonne à l'insertion"],
  [/as restrictive for insert to authenticated/, "écriture interdite au comptable (restrictive)"],
  [/isolation_commune on public\.rapprochements_caisse as restrictive/, "isolation par commune_id"]
])
  assert.ok(re.test(sql), "migration : " + m);
assert.ok(/regexp_replace\(v_def/.test(sql), "retrait de la branche comptable de encaisser_demande");
const hist = lire("tests/migration-history-integrity.test.js"),
  map = lire("supabase/PRODUCTION_VERSION_MAP.md");
assert.ok(hist.includes("'20261211000600_comptable_rapprochement_caisse.sql'"), "migration déclarée dans pendingFiles");
assert.ok(map.includes("20261211000600_comptable_rapprochement_caisse.sql"), "migration listée dans PRODUCTION_VERSION_MAP.md");
assert.ok(lire(".github/workflows/postgres-concurrency.yml").includes("comptable-rapprochement-integration.sh"), "test SQL branché en CI");
console.log("PASS comptable-rapprochement");
