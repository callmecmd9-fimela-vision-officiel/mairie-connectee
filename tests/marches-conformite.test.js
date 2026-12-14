const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const sql = fs.readFileSync("supabase/migrations/20261213300000_marches_conformite.sql", "utf8");
const js = fs.readFileSync("js/marches-conformite.js", "utf8");

test("migration : RPC protégées, search_path vide, pas d'accès anonyme", () => {
  assert.match(sql, /marches_controle_conformite/);
  assert.match(sql, /set search_path = ''/);
  assert.match(sql, /revoke all on function public\.marches_controle_conformite\(integer\) from public, anon/);
  assert.match(sql, /revoke all on function public\.marches_plan_publication_set\(integer, date, date, text\) from public, anon/);
  assert.match(sql, /enable row level security/);
});

test("front : pas d'innerHTML, appels RPC attendus", () => {
  assert.doesNotMatch(js, /inner\s*HTML/);
  assert.match(js, /marches_controle_conformite/);
  assert.match(js, /marches_plan_publication_set/);
});
