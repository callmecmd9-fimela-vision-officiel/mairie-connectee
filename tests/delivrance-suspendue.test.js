'use strict';
// La délivrance en ligne de documents reste fermée tant que l'interrupteur « delivrance_en_ligne » n'est pas explicitement actif.
const assert = require('node:assert/strict'), fs = require('node:fs'), path = require('node:path'), vm = require('node:vm');
const root = path.join(__dirname, '..');
const src = fs.readFileSync(path.join(root, 'js', 'paiements-demandes.js'), 'utf8');
const sql = fs.readFileSync(path.join(root, 'supabase', 'proposed', '20261230_delivrance_en_ligne_suspendue.sql'), 'utf8');

const monde = ffs => {
  let change;
  const c = {
    E0: {}, LG: {}, LQ: () => ({ order: () => ({}) }), SP: { finances: { subs: [] } }, RP: {}, SPL: {}, SUB: {},
    S: { pr: 'maire', sa: false, db: {}, cid: 'c1' }, esc: String, emp: String, pn: (_, __, h) => h, rw: (a, b) => a + b,
    st2: String, load: async () => {}, render() {}, confirm: () => true, prompt: () => '', window: { scrollTo() {} },
    document: { addEventListener: (t, f) => { if (t === 'change') change = f; } }, sb: { storage: { from: () => ({ upload: async () => ({}), remove: async () => ({}) }) }, rpc: async n => { c.appels.push(n); return { data: true }; } },
    crypto: { randomUUID: () => 'u' }, appels: [],
    D: () => ({ dem_pay: [{ id: 'd1', statut: 'acceptee', statut_paiement: 'paye', montant: 1000, nom: 'A', num_suivi: 'N1', created_at: '2026-12-01' }], tarifs_dem: [] })
  };
  if (ffs) c.FFS = ffs;
  vm.runInNewContext(src, c);
  return { c, change: e => change(e) };
};

// Fermé par défaut : pas de FFS, ligne inconnue, ou suspendu
for (const ffs of [undefined, { off: [], motif: {} }, { off: ['delivrance_en_ligne'], motif: { delivrance_en_ligne: 'x' } }]) {
  const h = monde(ffs).c.SUB.dempay();
  assert.doesNotMatch(h, /data-dpdel/); assert.match(h, /Délivrance en ligne suspendue/);
}
// Ouvert seulement si la ligne existe et n'est pas suspendue
assert.match(monde({ off: [], motif: { delivrance_en_ligne: 'x' } }).c.SUB.dempay(), /data-dpdel/);

// Même un envoi forcé est refusé quand c'est fermé
(async () => {
  const w = monde({ off: ['delivrance_en_ligne'], motif: { delivrance_en_ligne: 'x' } });
  await w.change({ target: { dataset: { dpdel: 'd1' }, files: [{ type: 'application/pdf', size: 10 }], value: '' } });
  assert.equal(w.c.appels.includes('delivrer_demande'), false);
  assert.match(w.c.S.err, /suspendue/);
  // SQL : interrupteur suspendu par défaut + garde dans la fonction
  assert.match(sql, /'delivrance_en_ligne', 'Délivrance de documents en ligne', true/);
  assert.match(sql, /fonctionnalite_active\(''delivrance_en_ligne''\)/);
  console.log('PASS: delivrance-suspendue');
})().catch(e => { console.error(e); process.exit(1); });
