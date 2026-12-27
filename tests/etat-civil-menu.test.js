'use strict';
const assert = require('node:assert/strict'), fs = require('node:fs'), path = require('node:path');
const lire = f => fs.readFileSync(path.join(__dirname, '..', 'js', f), 'utf8');
const p = lire('paiements-demandes.js'), c = lire('core.js'), s = lire('signalements-ec.js');
assert.doesNotMatch(p.match(/RP\.dempay = [^\]]*\]/)[0], /etat_civil/);
assert.match(p, /RP\.dempayec = \["etat_civil"\]/);
assert.match(c, /k === "finances" && S\.pr === "etat_civil"/);
assert.match(s, /x\.statut == "declare" \|\| x\.statut == "classe"/);
console.log('PASS: état civil');
