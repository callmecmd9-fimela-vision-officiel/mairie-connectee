const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const sql = fs.readFileSync("supabase/migrations/20261214100000_messagerie_interne.sql", "utf8");
const js = fs.readFileSync("js/messagerie.js", "utf8");

test("migration : RPC sans accès anonyme, search_path vide, limiteur, plafond de destinataires", () => {
  assert.match(sql, /revoke all on function public\.messagerie_envoyer\(uuid, text, text, text\) from public, anon/);
  assert.match(sql, /revoke all on function public\.messagerie_annuaire\(\) from public, anon/);
  assert.equal((sql.match(/set search_path = ''/g) || []).length >= 4, true);
  assert.match(sql, /private\.limiter\('messagerie:'/);
  assert.match(sql, /v_n > 500/);
  assert.match(sql, /Seul le maire peut écrire à un groupe/);
  assert.match(sql, /groupe_id is null and groupe_libelle is null/);
});

test("migration : aucune donnée de contact dans l'annuaire", () => {
  const a = sql.slice(sql.indexOf("messagerie_annuaire() returns"), sql.indexOf("-- Envoi"));
  assert.doesNotMatch(a, /telephone|email|mail\b|photo/);
});

test("front : pas de HTML brut, appels RPC attendus", () => {
  assert.doesNotMatch(js, /inner\s*HTML|insertAdjacentHTML/);
  assert.match(js, /messagerie_envoyer/);
  assert.match(js, /messagerie_annuaire/);
});
