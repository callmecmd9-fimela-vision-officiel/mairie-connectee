const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const sql = fs.readFileSync("supabase/migrations/20261214200000_visite_guidee.sql", "utf8");
const js = fs.readFileSync("js/visite-guidee.js", "utf8");

test("migration : lecture limitée à sa propre ligne, écriture par RPC seulement", () => {
  assert.match(sql, /enable row level security/);
  assert.match(sql, /using \(user_id = \(select auth\.uid\(\)\)\)/);
  assert.match(sql, /grant select on public\.visite_guidee to authenticated/);
  assert.doesNotMatch(sql, /grant (insert|update|delete)/);
  assert.match(sql, /revoke all on function public\.visite_guidee_marquer\(integer\) from public, anon/);
  assert.match(sql, /set search_path = ''/);
});

test("front : pas de HTML brut, un contenu pour chaque rôle", () => {
  assert.doesNotMatch(js, /inner\s*HTML|insertAdjacentHTML/);
  for (const r of [
    "maire",
    "adjoint",
    "cabinet",
    "secretariat",
    "finances",
    "comptable",
    "rh",
    "etat_civil",
    "technique",
    "agent",
    "conseiller",
    "admin_mairie",
    "super_admin"
  ])
    assert.match(js, new RegExp("\\b" + r + ": \\{"), "mission manquante : " + r);
  assert.match(js, /visite_guidee_marquer/);
});

test("front : désactivée quand un robot pilote le navigateur (tests de bout en bout)", () => {
  assert.match(js, /navigator\.webdriver/);
});
