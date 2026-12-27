'use strict';
// Délivrance en ligne : fermée par défaut, ouverte seulement si la commune l'a activée (état lu côté serveur).
const assert = require('node:assert/strict'), fs = require('node:fs'), path = require('node:path'), vm = require('node:vm');
const root = path.join(__dirname, '..');
const src = fs.readFileSync(path.join(root, 'js', 'paiements-demandes.js'), 'utf8');
const sql = fs.readFileSync(path.join(root, 'supabase', 'proposed', '20261231_delivrance_par_commune.sql'), 'utf8');
const tick = () => new Promise(r => setImmediate(r));

const monde = (dpel, etat) => {
  let change;
  const c = {
    E0: {}, LG: {}, LQ: () => ({ order: () => ({}) }), SP: { finances: { subs: [] } }, RP: {}, SPL: {}, SUB: {},
    S: { pr: 'maire', sa: false, db: {}, cid: 'c1' }, esc: String, emp: String, pn: (_, __, h) => h, rw: (a, b) => a + b,
    st2: String, load: async () => {}, render() {}, confirm: () => true, prompt: () => '', window: { scrollTo() {} },
    document: { addEventListener: (t, f) => { if (t === 'change') change = f; } },
    sb: { storage: { from: () => ({ upload: async () => ({}), remove: async () => ({}) }) }, rpc: async n => { c.appels.push(n); return n === 'delivrance_en_ligne_etat' ? etat : { data: true }; } },
    crypto: { randomUUID: () => 'u' }, appels: [],
    D: () => ({ dem_pay: [{ id: 'd1', statut: 'acceptee', statut_paiement: 'paye', montant: 1000, nom: 'A', num_suivi: 'N1', created_at: '2026-12-01' }], tarifs_dem: [] })
  };
  if (dpel !== undefined) c.S.dpel = dpel;
  vm.runInNewContext(src, c);
  return { c, change: e => change(e) };
};
const pdf = () => ({ target: { dataset: { dpdel: 'd1' }, files: [{ type: 'application/pdf', size: 10 }], value: '' } });

(async () => {
  // Fermé : inconnu (chargement), faux, null
  for (const d of [undefined, false, null]) {
    const w = monde(d, { data: false, error: null });
    const h = w.c.SUB.dempay();
    assert.doesNotMatch(h, /data-dpdel/); assert.match(h, /Délivrance en ligne suspendue/);
  }
  // Inconnu : l'état est demandé au serveur une seule fois ; réponse true → ouvert
  let w = monde(undefined, { data: true, error: null });
  w.c.SUB.dempay(); w.c.SUB.dempay(); await tick();
  assert.equal(w.c.appels.filter(n => n === 'delivrance_en_ligne_etat').length, 1);
  assert.equal(w.c.S.dpel, true);
  assert.match(w.c.SUB.dempay(), /data-dpdel/);
  // Erreur ou réponse non vraie : fermé
  for (const etat of [{ data: null, error: { message: 'x' } }, { data: 'true', error: null }]) {
    w = monde(undefined, etat); w.c.SUB.dempay(); await tick();
    assert.equal(w.c.S.dpel, false); assert.doesNotMatch(w.c.SUB.dempay(), /data-dpdel/);
  }
  // Activé par la commune : bouton présent
  assert.match(monde(true).c.SUB.dempay(), /data-dpdel/);
  // Envoi forcé refusé quand fermé
  w = monde(false);
  await w.change(pdf());
  assert.equal(w.c.appels.includes('delivrer_demande'), false);
  assert.match(w.c.S.err, /suspendue/);
  // SQL : table par commune, activation réservée admin_mairie + aal2, garde dans delivrer_demande
  assert.match(sql, /delivrance_en_ligne_communes/);
  assert.match(sql, /admin_mairie/); assert.match(sql, /aal2/);
  assert.match(sql, /private\.delivrance_ouverte\(d\.commune_id\)/);
  assert.match(sql, /revoke all on function public\.delivrance_en_ligne_activer/i);
  console.log('PASS: delivrance-suspendue');
})().catch(e => { console.error(e); process.exit(1); });
