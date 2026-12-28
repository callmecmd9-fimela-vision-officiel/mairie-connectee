"use strict";
// Exécute la vraie fonction Edge avec une base simulée : verrou « assistant_voix » et clés de limitation.
const assert = require("node:assert/strict"), fs = require("node:fs"), path = require("node:path"), vm = require("node:vm");
const { stripTypeScriptTypes } = require("node:module");
const src = fs.readFileSync(path.join(__dirname, "../supabase/functions/assistant-voix-demande/index.ts"), "utf8");
const ORIGINE = "https://mairie-connectee.callmecmd9-916.workers.dev";

async function appeler(interrupteur) {
  const journal = [];
  const table = nom => {
    journal.push("table:" + nom);
    const q = { select: () => q, eq: () => q, in: () => q, maybeSingle: async () => (nom === "fonctionnalites_plateforme" ? interrupteur : { data: { id: "c1" } }) };
    return q;
  };
  const rpc = async (nom, a) => {
    journal.push("rpc:" + nom + (a.p_cle ? ":" + a.p_cle : ""));
    // Même règle que la fonction SQL en production.
    if (nom === "assistant_chat_limiter") return a.p_cle.startsWith("assistant-chat:") ? {} : { error: { code: "22023" } };
    return { data: [{ id: "d1", titre: "Certificat de résidence" }] };
  };
  let serveur;
  const env = { SUPABASE_URL: "http://x", SUPABASE_SERVICE_ROLE_KEY: "k" };
  vm.runInNewContext(stripTypeScriptTypes(src.replace(/^import .*$/m, "")), {
    Deno: { env: { get: k => env[k] }, serve: f => (serveur = f) },
    createClient: () => ({ from: table, rpc }),
    Response, Request, TextEncoder, crypto, console
  });
  const r = await serveur(new Request("http://f", { method: "POST", headers: { Origin: ORIGINE }, body: JSON.stringify({ action: "liste", commune: "fimela" }) }));
  return { statut: r.status, journal };
}

(async () => {
  for (const [cas, valeur] of [["suspendue", { data: { suspendue: true } }], ["ligne absente", { data: null }], ["lecture impossible", { data: null, error: {} }]]) {
    const r = await appeler(valeur);
    assert.equal(r.statut, 403, cas);
    assert.deepEqual(r.journal, ["table:fonctionnalites_plateforme"], cas + " : rien d'autre ne doit être lu");
  }
  const ok = await appeler({ data: { suspendue: false } });
  assert.equal(ok.statut, 200, ok.journal.join(" "));
  console.log("PASS: verrou assistant_voix côté serveur et clés de limitation acceptées");
})().catch(e => { console.error(e); process.exit(1); });
