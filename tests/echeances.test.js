'use strict';
const assert = require('node:assert/strict'), fs = require('node:fs'), path = require('node:path'), vm = require('node:vm');
const c = { window: {}, document: { addEventListener() {} }, S: {}, RP: {}, SP: { finances: { subs: [] } }, SUB: {} };
vm.runInNewContext(fs.readFileSync(path.join(__dirname, '..', 'js', 'echeances.js'), 'utf8'), c);
const { echeances } = c.window.MCEcheances;
let L = echeances('2026-12-25', [], []);
const bp = L.find(e => e.titre.includes('Budget primitif 2027'));
assert.equal(bp.reste, 6); assert.equal(bp.fait, false);
assert.equal(L.find(e => e.date === '2027-01-23').reste, 29);
L = echeances('2026-12-25', [{ annee: 2027, statut: 'vote', date_transmission_tutelle: '2026-12-20' }],
  [{ exercice: 2025, cg_recu_le: '2026-06-01', ca_resultat: 'arrete', transmis_le: '2026-10-01' }]);
assert.equal(L.filter(e => e.fait).length, 3);
assert.equal(echeances('2029-01-01', [], []).length, 3);
const { etat } = c.window.MCEcheances;
const apres = echeances('2027-02-01', [], []).find(e => e.mandat);
assert.equal(etat(apres), 'Prorogation à vérifier');
console.log('PASS: echeances');
