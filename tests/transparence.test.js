'use strict';
const assert = require('node:assert/strict'), fs = require('node:fs'), path = require('node:path'), vm = require('node:vm');
(async () => {
  let clic, appels = [], ok = true;
  const c = {
    S: { sa: false, pr: 'maire', user: { id: 'u1' } }, RP: {}, SP: { finances: { subs: [] } }, SUB: {},
    document: { addEventListener: (_, f) => (clic = f) }, render() {}, confirm: () => ok,
    sb: { rpc: async (n, a) => (appels.push([n, a]), { data: n === 'transparence_activer' && a.p_actif, error: null }) },
    D: () => ({ del: [{ statut: 'adoptee', numero: '1', objet: 'Voirie' }, { statut: 'projet', numero: '2', objet: 'Caché' }] }),
    esc: String, emp: String, rw: a => a, pn: (_, __, h) => h, page: (_, h) => h
  };
  vm.runInNewContext(fs.readFileSync(path.join(__dirname, '..', 'js', 'transparence.js'), 'utf8'), c);
  const tick = () => new Promise(r => setImmediate(r));
  const bouton = v => clic({ target: { closest: () => ({ dataset: { m: 'trpub', v } }) } });
  c.SUB.transparence(); await tick();
  const h = c.SUB.transparence();
  assert.match(h, /désactivée/); assert.match(h, /Voirie/); assert.doesNotMatch(h, /Caché/);
  ok = false; bouton('1'); await tick(); assert.equal(appels.length, 1);
  ok = true; bouton('1'); await tick(); assert.match(c.SUB.transparence(), /Publication activée/);
  c.S.pr = 'adjoint'; assert.match(c.SUB.transparence(), /réservé au maire/);
  bouton('0'); await tick(); assert.equal(appels.length, 2);
  console.log('PASS: transparence');
})().catch(e => { console.error(e); process.exit(1); });
