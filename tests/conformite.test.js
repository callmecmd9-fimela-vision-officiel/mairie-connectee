'use strict';
const assert = require('node:assert/strict'), fs = require('node:fs'), path = require('node:path'), vm = require('node:vm');
const root = path.join(__dirname, '..');
const src = fs.readFileSync(path.join(root, 'js', 'conformite.js'), 'utf8');

assert.ok(!/\.innerHTML|eval\(|new Function|style="/.test(src), 'pas de HTML injecté ni de style en ligne');

const tick = () => new Promise(r => setImmediate(r));
const monde = (pr, rpcImpl) => {
  let clic;
  const appels = [], champs = {};
  const c = {
    S: { sa: false, pr, user: { id: 'u1' } }, RP: {}, SP: { administration: { subs: [['civil', 'x']] } },
    SUB: {},
    document: { addEventListener: (_, f) => (clic = f), getElementById: id => champs[id] },
    render() {}, esc: String, emp: String, rw: (a, b) => a + '|' + b, pn: (_, __, h) => h, page: (_, h) => h,
    inp: (id, l, t, v) => `<input id="${id}" value="${v}">`,
    sb: { rpc: async (n, a) => (appels.push([n, a]), rpcImpl(n, a)) }
  };
  vm.runInNewContext(src, c);
  const bouton = (m, e) => clic({ target: { closest: () => ({ dataset: { m, e } }) } });
  return { c, appels, champs, bouton };
};

(async () => {
  let m = monde('maire', async () => ({ data: [], error: null }));
  // B : toutes les lignes, avertissement juridique, menus et rôles
  const v = m.c.SUB.veille();
  for (const t of ['Mandat des élus', 'Code général des impôts', 'officiers d’état civil', 'Logiciels d’état civil', 'OBFILOC', 'Acte IV', '2008-12', '2026-20', 'Journal officiel']) assert.ok(v.includes(t), t);
  assert.deepEqual(JSON.parse(JSON.stringify(m.c.SP.administration.subs.map(x => x[0]))), ['civil', 'veille', 'cdp']);
  assert.deepEqual(JSON.parse(JSON.stringify(m.c.RP.veille)), ['maire', 'adjoint', 'secretariat']);
  assert.ok(!m.c.RP.cdp.includes('agent'));

  // C : fonction absente → message, rien de cassé
  m = monde('maire', async () => ({ data: null, error: { code: 'PGRST202', message: 'Could not find the function' } }));
  m.c.SUB.cdp(); await tick();
  assert.match(m.c.SUB.cdp(), /pas encore installée/);

  // C : maire enregistre
  m = monde('maire', async n => ({ data: n === 'cdp_formalites_lister' ? [{ etape: 'declaration', fait_le: '2026-12-01', reference: 'CDP-7' }] : true, error: null }));
  m.c.SUB.cdp(); await tick();
  let h = m.c.SUB.cdp();
  assert.match(h, /Fait le 2026-12-01/); assert.match(h, /CDP-7/); assert.match(h, /data-m="cdpsave"/); assert.match(h, /À faire/);
  m.bouton('cdpsave', 'registre'); await tick();
  assert.match(m.c.SUB.cdp(), /Indiquez la date/);
  m.champs.cdp_d_registre = { value: '2026-12-20' }; m.champs.cdp_r_registre = { value: 'Courrier 12' };
  m.bouton('cdpsave', 'registre'); await tick();
  assert.deepEqual(JSON.parse(JSON.stringify(m.appels.find(a => a[0] === 'cdp_formalite_enregistrer')[1])), { p_etape: 'registre', p_fait_le: '2026-12-20', p_reference: 'Courrier 12' });
  m.bouton('cdpsave', 'inconnue'); await tick();
  assert.equal(m.appels.filter(a => a[0] === 'cdp_formalite_enregistrer').length, 1, 'étape inconnue ignorée');
  m.bouton('cdpdel', 'declaration'); await tick();
  assert.deepEqual(JSON.parse(JSON.stringify(m.appels.filter(a => a[0] === 'cdp_formalite_enregistrer').pop()[1])), { p_etape: 'declaration', p_fait_le: null, p_reference: null });

  // C : adjoint consulte seulement
  m = monde('adjoint', async () => ({ data: [], error: null }));
  m.c.SUB.cdp(); await tick();
  h = m.c.SUB.cdp();
  assert.doesNotMatch(h, /cdpsave/);
  m.bouton('cdpsave', 'registre'); await tick();
  assert.equal(m.appels.filter(a => a[0] === 'cdp_formalite_enregistrer').length, 0);

  // pages : le script est chargé

  console.log('PASS: conformite');
})().catch(e => { console.error(e); process.exit(1); });
