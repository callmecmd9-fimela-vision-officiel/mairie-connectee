'use strict';
const assert = require('node:assert/strict'), fs = require('node:fs'), path = require('node:path'), vm = require('node:vm');
const s = fs.readFileSync(path.join(__dirname, '..', 'js', 'core.js'), 'utf8');
const c = { S: { dp: [], dh: [], sa: false, pr: 'maire' }, esc: String, emp: String, fdt: String, svn: String, RS: ['Clôturée'], RC: ['cloturee'] };
const d = vm.runInNewContext(s.slice(s.indexOf('const CLOS ='), s.indexOf('const msgPret')) + ';dpanel', c);
for (const sk of ['cloturee', 'rejetee', 'retire']) {
  const h = d({ id: '1', t: 'État civil', n: 'N', w: 'X', m: 'm', sk, sv: 'etat_civil' });
  assert.doesNotMatch(h, /data-a="dact"|<textarea|<select|<input/);
  assert.match(h, /Envoyer un rappel au citoyen/);
}
console.log('PASS: dossiers clos');
