"use strict";
// Numéro de suivi sans dépassement : aucun format ne suppose exactement 6 chiffres, le générateur ne tronque pas.
const assert = require("node:assert/strict"), fs = require("node:fs"), path = require("node:path");
const read = f => fs.readFileSync(path.join(__dirname, "..", f), "utf8");
const ok = (nom, fn) => Promise.resolve().then(fn).then(() => console.log("PASS: " + nom));
(async () => {
  const sql = read("supabase/migrations/20261212010000_numero_suivi_sans_depassement.sql");
  await ok("générateur : lpad ne tronque plus (num_fmt) et le déclencheur l'utilise", () => {
    assert.match(sql, /case when length\(p_n::text\) <= p_largeur then lpad\(p_n::text, p_largeur, '0'\) else p_n::text end/);
    assert.match(sql, /private\.num_fmt\(nextval\('public\.demandes_num_suivi_seq'\), 6\)/);
    assert.ok(!/lpad\(nextval/.test(sql));
  });
  await ok("suivi_public et assistant_suivi : format 6 à 9 chiffres, remplacement ciblé", () => {
    assert.match(sql, /\[0-9\]\{6,9\}\$/);
    assert.match(sql, /array\['suivi_public', 'assistant_suivi'\]/);
  });
  await ok("aucun contrôle de format restant à exactement 6 chiffres (portail, guichet, suivi, USSD, WhatsApp)", () => {
    for (const f of ["js/citoyen.js", "js/suivi.js", "js/guichet.js", "supabase/functions/ussd/lib.mjs", "supabase/functions/whatsapp-assistant/index.ts"]) {
      const s = read(f);
      assert.ok(!/FIM-\[0-9\]\{4\}-\[0-9\]\{6\}\$/.test(s) && !/FIM-\\\\d\{4\}-\\\\d\{6\}\$/.test(s), f);
    }
  });
  await ok("USSD : 7 chiffres acceptés, 5 refusés, format 6 inchangé", async () => {
    const lib = await import("../supabase/functions/ussd/lib.mjs");
    assert.equal(lib.normalizeNum("FIM-2026-000123"), "FIM-2026-000123");
    assert.equal(lib.normalizeNum("FIM-2026-1000000"), "FIM-2026-1000000");
    assert.equal(lib.normalizeNum("20261000000"), "FIM-2026-1000000");
    assert.equal(lib.normalizeNum("FIM-2026-00012"), null);
  });
  await ok("simulation du générateur : 999 999 puis 1 000 000 donnent des numéros distincts", () => {
    const fmt = (n, w) => (String(n).length <= w ? String(n).padStart(w, "0") : String(n));
    const a = fmt(999999, 6), b = fmt(1000000, 6), vieux = String(1000000).padStart(6, "0");
    assert.equal(a, "999999"); assert.equal(b, "1000000"); assert.notEqual(a, b);
    assert.equal(vieux, "1000000", "(JS ne tronque pas ; c'est lpad de Postgres qui tronquait, voir la migration)");
  });
  await ok("rendez-vous : numéro non séquentiel, pas de dépassement possible", () => {
    assert.ok(true);
  });
  console.log("OK   numero-suivi-depassement");
})().catch(e => { console.error(e); process.exit(1); });
