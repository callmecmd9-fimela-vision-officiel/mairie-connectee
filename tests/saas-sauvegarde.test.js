// Sauvegarde déclenchée depuis le Super Admin : garde-fous serveur et interface. node tests/saas-sauvegarde.test.js
const assert = require("node:assert/strict"),
  fs = require("node:fs"),
  path = require("node:path");
const root = path.join(__dirname, "..");
const lire = f => fs.readFileSync(path.join(root, f), "utf8");
const edge = lire("supabase/functions/saas-admin/index.ts"),
  ui = lire("js/saas.js"),
  wf = lire(".github/workflows/db-backup.yml");
const ok = (m, fn) => {
  fn();
  console.log("OK  " + m);
};

ok("le workflow de sauvegarde accepte le lancement manuel", () => assert.match(wf, /workflow_dispatch:/));
ok("les actions passent après le contrôle plateforme (saas_stats / AAL2), avant « Action inconnue »", () => {
  const gate = edge.indexOf('caller.rpc("saas_stats")'),
    a = edge.indexOf('b.action==="sauvegarde_etat"'),
    z = edge.indexOf('"Action inconnue"');
  assert.ok(gate > 0 && a > gate && z > a);
});
ok("jeton en variable d'environnement, jamais en clair ni renvoyé au navigateur", () => {
  assert.match(edge, /Deno\.env\.get\("GITHUB_DISPATCH_TOKEN"\)/);
  assert.doesNotMatch(edge, /(ghp_|github_pat_)[A-Za-z0-9_]{10,}/);
  const bloc = edge.slice(edge.indexOf("const runsSauvegarde"), edge.indexOf("async function viderBucket"));
  assert.match(bloc, /statut:.*resultat:.*declencheur:.*date:.*lien:/s);
  assert.doesNotMatch(bloc, /actor|triggering_actor|head_commit|head_sha/);
});
ok("lancement : refus si déjà en cours, branche main, workflow fixe, audit", () => {
  const l = edge.slice(edge.indexOf('b.action==="sauvegarde_lancer"'), edge.indexOf('"Action inconnue"'));
  assert.match(l, /Une sauvegarde est déjà en cours/);
  assert.match(l, /ref:"main"/);
  assert.match(l, /sauvegarde_lancee/);
  assert.match(edge, /GH_WF="db-backup\.yml"/);
});
ok("interface : panneau branché, confirmation avant lancement, aucun secret côté navigateur", () => {
  assert.match(ui, /sauvegardePanel\(\) \+\s+purgePanel\(\)/);
  assert.match(ui, /async sv_lancer\(\)[\s\S]*?confirm\(/);
  assert.match(ui, /action: "sauvegarde_lancer"/);
  assert.doesNotMatch(ui, /GITHUB_DISPATCH_TOKEN"\s*[,:]\s*["']/);
});
