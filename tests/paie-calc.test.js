// Paie municipale Sénégal : cas publiés (docx de référence + IziPaie), xlsx aller-retour, import, câblage. node tests/paie-calc.test.js
const assert = require("node:assert/strict"), fs = require("node:fs"), path = require("node:path");
const P = require("../js/paie-calc.js");
const D = P.DEFAUT;
(async () => {
  // 1) Exemple du document : marié, 2 enfants (3 parts IR, 2 parts TRIMF), base 250 000 + indemnité 2026 exonérée 70 000 -> net 304 000
  const a = P.calculer({ statut: "non_fonctionnaire", salaire_base: 250000, parts_fiscales: 3, parts_trimf: 2 }, D);
  assert.equal(a.ipres, 14000); assert.equal(a.deduction, 900000); assert.equal(a.base_imposable, 2100000);
  assert.equal(a.ir_avant_reduction, 354000); assert.equal(a.reduction, 400000); assert.equal(a.ir, 0); assert.equal(a.trimf, 2000);
  assert.equal(a.brut, 320000); assert.equal(a.retenues, 16000); assert.equal(a.net, 304000);
  assert.deepEqual([a.charges.ipres, a.charges.css_famille, a.charges.css_at, a.charges.cfce, a.charges.total], [21000, 4410, 630, 7500, 33540]);
  // 2) Cas IziPaie : brut 412 000, IR mensuel 44 950, IPRES 23 072 (3 parts, sans indemnité exonérée)
  const b = P.calculer({ statut: "non_fonctionnaire", salaire_base: 412000, indemnite_exoneree: 0, parts_fiscales: 3 }, D);
  assert.equal(b.ipres, 23072); assert.equal(b.ir, 44950);
  // 3) Célibataire 1 part : aucune réduction ; l'indemnité exonérée n'entre ni dans l'IPRES ni dans l'IR
  const c = P.calculer({ salaire_base: 250000 }, D);
  assert.equal(c.reduction, 0); assert.equal(c.ir, Math.round(354000 / 12)); assert.equal(c.ipres, 14000);
  // 4) Cadre : complément 2,4 % ; plafond IPRES général 432 000
  const d = P.calculer({ salaire_base: 600000, cadre: true, indemnite_exoneree: 0 }, D);
  assert.equal(d.ipres, Math.round(432000 * 0.056)); assert.equal(d.ipres_cadre, Math.round(600000 * 0.024));
  // 5) Fonctionnaire : indice x point ; alertes tant que la pension n'est pas paramétrée
  const f = P.calculer({ statut: "fonctionnaire", indice: 1000 }, D);
  assert.equal(f.base, 56430); assert.equal(f.indemnites_imposables, Math.round(56430 * 0.34 + 15000)); assert.equal(f.ipres, 0);
  assert.ok(f.alertes.some(x => /pension/i.test(x)));
  const P2 = P.parametres([{ date_effet: "2026-06-01", valeurs: { pension: { taux_sal: 0.08 }, valeur_point: 60 } }], "2026-07-01");
  assert.equal(P.calculer({ statut: "fonctionnaire", indice: 1000 }, P2).pension, 4800);
  assert.equal(P.parametres([{ date_effet: "2026-06-01", valeurs: { valeur_point: 60 } }], "2026-05-01").valeur_point, 56.43); // règles de l'époque
  // 6) Invariants : net = brut - retenues, jamais négatif ; retenues plafonnées
  const e = P.calculer({ salaire_base: 1000, autres_retenues: 99999, indemnite_exoneree: 0 }, D);
  assert.ok(e.net >= 0 && e.retenues <= e.brut && e.alertes.length);
  // 7) TRIMF par tranche
  assert.deepEqual([500000, 600000, 1000000, 2000000, 7000000, 12000000].map(x => P.trimfAnnuel(x, D)), [900, 3600, 4800, 12000, 18000, 36000]);
  // 8) xlsx : aller-retour (inlineStr + nombres), caractères spéciaux, plusieurs feuilles ; CSV
  const lignes = [["Matricule", "Agent", "Brut", "Retenues"], ["M1", "Awa <Diop> & Fils", 320000, 16000], ["M2", "Ibou", 100000, 5000.5]];
  const x = P.xlsxBuild([{ nom: "Paie", lignes }, { nom: "Autre/feuille", lignes: [["a"], [1]] }]);
  assert.equal(x[0], 0x50); const r = await P.xlsxRead(x);
  assert.deepEqual(r, lignes);
  assert.deepEqual(P.csvParse('\ufeffMatricule;Agent;Brut;Retenues\nM1;"Awa ""A""";1 000;2\n'), [["Matricule", "Agent", "Brut", "Retenues"], ["M1", 'Awa "A"', "1 000", "2"]]);
  // 9) Import : correspondance par matricule, rejets motivés
  const L = [{ id: "l1", matricule: "M1", nom: "Awa Diop" }, { id: "l2", matricule: "M2", nom: "Ibou Fall" }];
  const im = P.importer([["Matricule", "Agent", "Brut", "Retenues"], ["M1", "", "320 000", "16 000"], ["M9", "", 1, 0], ["M2", "", 10, 20], ["M1", "", 1, 0]], L);
  assert.deepEqual(im.maj, [{ ligne: "l1", brut: 320000, retenues: 16000 }]); assert.equal(im.erreurs.length, 3);
  // 10) Câblage : migration + page + garde-fous (RPC groupée, pas d'écriture directe sur paie_lignes)
  const R = path.join(__dirname, "..");
  const sql = fs.readFileSync(path.join(R, "supabase/proposed/20261229_paie_calcul_senegal.sql"), "utf8");
  for (const k of ["paie_parametres", "paie_appliquer_calcul", "statut_agent", "charges_employeur", "private.paie_garde"]) assert.ok(sql.includes(k), "migration : " + k);
  assert.ok(!/grant (insert|update|delete)[^;]*paie_lignes/i.test(sql));
  const html = fs.readFileSync(path.join(R, "mairie.html"), "utf8");
  assert.ok(html.indexOf("paie-calc.js") > -1 && html.indexOf("paie-ui.js") > html.indexOf("paie-calc.js") && html.indexOf("paie-ui.js") > html.indexOf("maire.js"));
  console.log("OK   paie-calc : 10 groupes de contrôles");
})().catch(e => { console.error(e); process.exit(1); });
