"use strict";
const assert = require("node:assert/strict"), fs = require("node:fs"), path = require("node:path");
const sql = fs.readFileSync(path.join(__dirname, "..", "supabase/migrations/20261212020000_numeros_sans_troncature.sql"), "utf8");
for (const f of ["confirmer_paiement_mobile", "paiements_taxes_set_num_quittance", "initier_paiement_en_ligne", "initier_paiement_taxe", "regie_num", "saas_facture_creer", "num_acte", "num_courrier", "num_document", "num_dossier", "num_instr", "num_projet", "num_session"])
  assert.ok(sql.includes("'" + f + "'"), f);
assert.match(sql, /private\.num_fmt\(\(\\1\)::bigint, \\2\)/);
assert.match(sql, /v_n <> 13/);
assert.match(sql, /raise exception 'aucun lpad remplacé/);
const lib = fs.readFileSync(path.join(__dirname, "..", "supabase/functions/paiement-webhook/lib.mjs"), "utf8");
assert.match(lib, /REF_RE = \/\^PAY-TAXE-\[0-9\]\{4\}-\[0-9\]\{6,9\}\$\//, "référence de taxe : 6 à 9 chiffres");
console.log("OK   numeros-sans-troncature");
