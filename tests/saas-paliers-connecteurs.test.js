// Paliers tarifaires + registre des connecteurs de l'État. node tests/saas-paliers-connecteurs.test.js
const assert = require("node:assert/strict"),
  fs = require("node:fs"),
  path = require("node:path");
const root = path.join(__dirname, "..");
const lire = f => fs.readFileSync(path.join(root, f), "utf8");
const strip = t => t.replace(/--.*$/gm, "");
const paliers = strip(lire("supabase/migrations/20261202150000_saas_paliers_tarifaires.sql"));
const conn = strip(lire("supabase/migrations/20261203100000_connecteurs_etat.sql"));
const ui = lire("js/saas.js");
const ok = (m, fn) => {
  fn();
  console.log("OK  " + m);
};

ok("4 paliers aux prix décidés, anciennes offres supprimées après reclassement", () => {
  for (const [code, prix] of [
    ["petite", 30000],
    ["moyenne", 75000],
    ["grande", 150000],
    ["ville", 300000]
  ])
    assert.match(paliers, new RegExp(`\\('${code}','[^']+',${prix},true,\\d\\)`));
  assert.match(paliers, /delete from public\.plans where code in \('essentiel','professionnel','premium'\)/);
  assert.ok(paliers.indexOf("set plan_code='petite'") < paliers.indexOf("delete from public.plans"));
  assert.match(paliers, /prix_perso = coalesce\(a\.prix_perso/);
});
ok("le formulaire n'a plus d'offre par défaut supprimée", () => assert.doesNotMatch(ui, /"essentiel"/));
ok("connecteurs : table fermée (RLS, aucun droit direct), 4 codes, tout en attente par défaut", () => {
  assert.match(conn, /enable row level security/);
  assert.doesNotMatch(conn, /create policy/);
  assert.match(conn, /revoke all on public\.connecteurs_etat from public, anon, authenticated/);
  assert.match(conn, /disponible\s+boolean not null default false/);
  for (const c of ["lgec", "sama_etat_civil", "comcom", "obfiloc"]) assert.match(conn, new RegExp(`\\('${c}',`));
});
ok("connecteurs : réservé aux administrateurs plateforme, journalisé, référence obligatoire pour activer", () => {
  assert.equal((conn.match(/private\.pgarde\(array\['proprietaire','admin'\]\)/g) || []).length, 2);
  assert.match(conn, /private\.paudit\(/);
  assert.match(conn, /length\(btrim\(coalesce\(p_reference, ''\)\)\) < 5/);
  assert.doesNotMatch(conn, /to (anon|public)\s*;/);
  assert.equal((conn.match(/security definer set search_path = ''/g) || []).length, 2);
});
ok("interface : panneau branché, confirmation, aucun envoi de données", () => {
  assert.match(ui, /connecteursPanel\(\) \+\s+sauvegardePanel\(\)/);
  assert.match(ui, /async ce_toggle\(t\)/);
  assert.match(ui, /rpc\("saas_connecteur_etat_set"/);
  assert.doesNotMatch(ui.slice(ui.indexOf("const connecteursPanel"), ui.indexOf("const SV_RES")), /fetch\(|sb\.functions/);
});
