'use strict';
const assert = require('node:assert/strict'), fs = require('node:fs'), path = require('node:path'), vm = require('node:vm');
const lire = f => fs.readFileSync(path.join(__dirname, '..', 'js', f), 'utf8');
const maire = lire('maire.js'), core = lire('core.js');
assert.match(core, /c: x\.created_at,\n\s+u: x\.updated_at,/, 'la date de mise à jour est lue');
assert.ok(maire.includes('${activite(s)}${delaiMoyen(d.req)}'), "l'encadré est dans la section Activité");
const m = maire.match(/const delaiMoyen = req => \{[\s\S]*?\n\};\n/);
assert.ok(m, 'fonction delaiMoyen trouvée');
const c = { CLOSES: ['traitee', 'redirigee', 'rejetee', 'cloturee'], ic: (n) => `<i>${n}</i>`, Date, String, Math };
vm.runInNewContext(m[0] + ';this.f = delaiMoyen;', c);
const f = c.f, J = 864e5, now = Date.now(), iso = d => new Date(d).toISOString();
const r = (sk, creeJ, majJ) => ({ sk, c: iso(now - creeJ * J), u: majJ == null ? null : iso(now - majJ * J) });
// 2 jours et 4 jours => 3 jours ; ouverte, ancienne (> 90 j) et sans date ignorées
let h = f([r('traitee', 12, 10), r('cloturee', 9, 5), r('en_cours', 30, 1), r('traitee', 200, 150), r('rejetee', 5, null), r('traitee', 5, 6)]);
assert.match(h, /3 jours/); assert.match(h, /2 dossier\(s\) clos sur 90 jours/);
assert.match(h, /^<p class="mc-calme"><i>check<\/i>/);
// décimale en virgule
assert.match(f([r('traitee', 10, 8.5)]), /1,5 jours/);
// moins d'un jour
assert.match(f([r('traitee', 2, 1.8)]), /moins d’un jour/);
// rien de clos : aucun encadré
assert.equal(f([r('en_cours', 3, 1)]), ''); assert.equal(f([]), '');
console.log('PASS: delai-moyen');
