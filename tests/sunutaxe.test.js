"use strict";
const assert = require("node:assert/strict"),
  fs = require("node:fs"),
  path = require("node:path");
const R = p => fs.readFileSync(path.join(__dirname, "..", p), "utf8");
const sql = R("supabase/migrations/20261213100000_module_sunutaxe.sql"),
  js = R("js/sunutaxe.js"),
  html = R("sunutaxe.html");
for (const t of ["commune_modules", "st_commerces", "st_echeances", "st_recus"]) {
  assert.match(sql, new RegExp("create table if not exists public\\." + t + " "), t);
  assert.ok(sql.includes("'" + t + "'") || t === "commune_modules", t);
}
assert.match(sql, /alter table public\.commune_modules enable row level security/);
assert.match(sql, /revoke all on public\.%I from anon, authenticated/, "aucune écriture directe");
assert.ok(!/grant (insert|update|delete)/i.test(sql), "aucun droit d'écriture direct");
assert.match(sql, /perform private\.pgarde\(array\['proprietaire','admin','finance'\]\)/, "activation réservée à la plateforme (MFA)");
const defs = sql
  .split(/create or replace function /)
  .slice(1)
  .filter(b => /^public\.st_|^public\.module_actif|^public\.saas_module_set/.test(b));
assert.ok(defs.length >= 9, "RPC présentes");
for (const d of defs) {
  assert.match(d, /security definer set search_path = ''/, d.slice(0, 40));
}
assert.ok(!/lpad\(/.test(sql), "pas de lpad (troncature) : private.regie_num");
assert.match(sql, /private\.regie_num\(v_c, 'st_recu', 'ST'\)/);
assert.match(sql, /réservé au régisseur nommé/);
assert.match(sql, /autre personne que le demandeur/);
assert.match(sql, /agent_id <> \(select auth\.uid\(\)\)/, "versement par un autre que l'encaisseur");
assert.match(sql, /grant execute on function public\.st_verifier_recu\(text\) to anon/);
assert.ok(
  !/to anon/.test(sql.replace(/grant execute on function public\.st_verifier_recu\(text\) to anon/, "")),
  "seule la vérification est publique"
);
assert.ok(
  !/exploitant|telephone|st_commerces/.test(
    sql.slice(sql.indexOf("function public.st_verifier_recu"), sql.indexOf("do $$ declare f text"))
  ),
  "la vérification publique ne révèle aucune donnée de commerçant"
);
assert.ok(!/innerHTML|document\.write|eval\(/.test(js), "aucun innerHTML");
assert.ok(!/style=/.test(html + js), "CSP : pas de style en ligne");
assert.match(js, /storageKey: "mc-cab"/);
assert.ok(!/(commission|pourcentage)/i.test(js + html), "jamais de % sur les taxes");
console.log("OK   sunutaxe");
const on = R("js/sunutaxe-onglet.js"),
  mh = R("mairie.html");
assert.match(on, /rpc\("module_actif"/, "entrée de menu : seulement si le module est activé");
assert.match(on, /RP\.sunutaxe = on \? ROLES : \[\]/);
assert.ok(!/innerHTML/.test(on));
assert.ok(mh.indexOf("sunutaxe-onglet.js") > mh.indexOf("assistant-onglet.js"), "chargé après assistant-onglet");
console.log("OK   sunutaxe-onglet");
assert.match(js, /vueCarte/);
assert.match(html, /\/js\/leaflet\.js/);
assert.ok(!/innerHTML/.test(js), "carte : aucun HTML brut");
console.log("OK   sunutaxe-carte");
assert.match(js, /vueRelances/);
assert.match(js, /injection de formule/, "export CSV : neutralisation des formules");
assert.ok(
  !/functions\.invoke|fetch\(|\.rpc\(/.test(js.slice(js.indexOf("function messageRelance"), js.indexOf("Carte des commerces"))),
  "relances manuelles : aucun envoi automatique"
);
console.log("OK   sunutaxe-relances");
