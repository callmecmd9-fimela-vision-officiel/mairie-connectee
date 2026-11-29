// node tests/arretes.test.js : contrat statique du registre des arrêtés (menu, droits, circuit de signature, QR, vérification publique, migration)
const assert = require("node:assert/strict"),
  fs = require("node:fs");
const rd = f => fs.readFileSync(f, "utf8");
const core = rd("js/core.js"),
  ar = rd("js/arretes.js"),
  mh = rd("mairie.html"),
  mj = rd("js/maire.js"),
  vf = rd("js/verifier.js"),
  sql = rd("supabase/migrations/20261128124000_registre_arretes.sql");
assert.match(core, /arretes: \["maire", "cabinet", "secretariat"\]/);
assert.equal((core.match(/\["arretes", "Registre des arr/g) || []).length, 2, "menu Administration (Maire) et Secrétariat");
assert.match(mh, /qr-local\.js[^]*arretes\.js/, "qr-local chargé avant arretes.js");
assert.match(mj, /q: "arsign"/, "circuit À valider et à signer");
assert.match(ar, /rpc\("arrete_signer"/);
assert.match(ar, /rpc\("arrete_publier"/);
assert.match(ar, /window\.qrSvg/);
assert.match(vf, /verifier_arrete/);
assert.doesNotMatch(ar, /numero:/, "le numéro n'est jamais écrit par le client");
assert.match(sql, /pg_advisory_xact_lock/);
assert.match(sql, /acte_type/);
assert.doesNotMatch(sql, /prefet|legalite_transmission|transmission_/i, "transmission au préfet hors périmètre");
["demandes", "fonctionnalites"].forEach(n => assert.doesNotMatch(sql, new RegExp("(alter|create)\\s+table\\s+public\\." + n, "i")));
console.log("PASS: registre des arrêtés (contrat statique)");
