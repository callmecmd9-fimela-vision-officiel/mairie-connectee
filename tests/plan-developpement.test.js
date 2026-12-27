'use strict';
const assert = require('node:assert/strict'), fs = require('node:fs'), path = require('node:path'), vm = require('node:vm');
const root = path.join(__dirname, '..');
const src = fs.readFileSync(path.join(root, 'js', 'plan-developpement.js'), 'utf8');
assert.ok(!/style=|\.innerHTML\s*=|eval\(|new Function/.test(src), 'pas de style en ligne ni de HTML injecté');
assert.ok(!/sb\.|\.rpc\(|\.from\(|fetch\(/.test(src), 'lecture seule : aucun accès réseau ni base');

let clic;
const proj = [
  { titre: 'Forage de Ndiaye', localite: 'Ndiaye', domaine: 'Eau', financement: 'Budget communal', budget: 5000000, statut: 'en_cours', avancement: 40, date_fin: '2026-06-30' },
  { titre: 'Case de santé', localite: ' ndiaye ', domaine: 'Santé', financement: 'budget communal', budget: '2500000', statut: 'termine', avancement: 10, date_fin: '2026-01-31' },
  { titre: 'Piste rurale', localite: 'Thiès Nord', domaine: 'Routes', financement: 'PNDL', budget: 8000000, statut: 'en_retard', avancement: 20 },
  { titre: 'École =cmd()', localite: 'Thiès nord', domaine: 'Éducation', financement: '', budget: 0, statut: 'programme', avancement: 0, date_fin: '2027-12-31' },
  { titre: 'Marché', localite: '', financement: 'PNDL', budget: null, statut: 'suspendu', avancement: 50, date_fin: '2025-01-01' }
];
const ctx = {
  D: () => ({ proj }), T: '2026-12-27', S: { sa: false, pr: 'maire', ind: { villages: 5 } },
  PSS: { programme: 'Programmé', en_cours: 'En cours', en_retard: 'En retard', termine: 'Terminé', suspendu: 'Suspendu' }, TC2: {},
  esc: s => String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;'), emp: m => `<p class="mut">${m}</p>`,
  kp: (c, i, l, v, s) => `<div class="kc"><div class="kl">${l}</div><div class="kv">${v}</div><div class="ks">${s || ''}</div></div>`,
  pn: (t, i, b) => `<section><h2>${t}</h2>${b}</section>`, rw: (a, b) => `<div class="rw"><div>${a}</div><div>${b}</div></div>`,
  page: (t, b) => `<h1>${t}</h1>${b}`, RP: {}, SUB: {}, SP: { developpement: { subs: [] } },
  document: { addEventListener: (_, f) => (clic = f) }, window: {}
};
ctx.window.window = ctx.window;
vm.runInNewContext(src, ctx);
const M = ctx.window.MCPlan;

const s = JSON.parse(JSON.stringify(M.synthese(proj, '2026-12-27')));
assert.equal(s.total, 5);
assert.equal(s.budget, 15500000, 'budget : nombres, textes numériques, null et zéro');
assert.equal(s.termines, 1);
// en retard : statut en_retard, ou fin dépassée non terminée/suspendue (Forage). Marché suspendu et case terminée exclus.
assert.equal(s.retard, 2);
assert.deepEqual(JSON.parse(JSON.stringify(s.enRetard.map(p => p.titre))), ['Forage de Ndiaye', 'Piste rurale']);
// avancement moyen : 40, 100 (terminé), 20, 0, 50 => 42
assert.equal(s.avancement, 42);
// regroupement sans accents ni casse ni espaces superflus
const v = Object.fromEntries(s.villages.map(x => [x.nom, x]));
assert.equal(v['Ndiaye'].n, 2); assert.equal(v['Ndiaye'].avancement, 70); assert.equal(v['Ndiaye'].retard, 1);
assert.equal(v['Thiès Nord'].n, 2); assert.equal(v['Thiès Nord'].retard, 1);
assert.equal(v['Localité non précisée'].n, 1);
// tri : villages en retard d'abord, « non précisée » en dernier
assert.deepEqual(JSON.parse(JSON.stringify(s.villages.map(x => x.nom))), ['Ndiaye', 'Thiès Nord', 'Localité non précisée']);
const f = Object.fromEntries(s.financements.map(x => [x.nom, x]));
assert.equal(f['Budget communal'].n, 2); assert.equal(f['PNDL'].n, 2); assert.equal(f['Financement non précisé'].n, 1);
// bornes et données absentes
const e = M.synthese([{ titre: 'x', statut: 'en_cours', avancement: 250 }, { titre: 'y', statut: 'en_cours', avancement: -5 }, null], '2026-12-27');
assert.equal(e.total, 2); assert.equal(e.avancement, 50);
assert.equal(M.synthese(undefined, '2026-12-27').total, 0);

// Lignes du dossier de passation
const L = M.lignes(proj, '2026-12-27');
assert.equal(L[0], 'PLAN DE DÉVELOPPEMENT');
assert.match(L[1], /^- 5 projet\(s\) · budget 15 500 000 FCFA · avancement moyen 42% · 1 terminé\(s\) · 2 en retard$/);
assert.ok(L.includes('- Ndiaye : 2 projet(s), avancement 70%, 1 en retard'));
assert.ok(L.includes('- Forage de Ndiaye (Ndiaye) : fin prévue 30/06/2026'));
assert.ok(L.includes('- Piste rurale (Thiès Nord) : fin prévue date non fixée'));
assert.deepEqual(JSON.parse(JSON.stringify(M.lignes([], '2026-12-27'))), ['PLAN DE DÉVELOPPEMENT', '- Aucun projet enregistré']);

// CSV : formule neutralisée, guillemets doublés, une ligne par projet
const c = M.csv(proj, '2026-12-27').split('\r\n');
assert.equal(c.length, 6);
assert.match(c[0], /^"Localité";"Projet"/);
assert.ok(c[4].includes('"\'École =cmd()"') === false && c[4].includes('"École =cmd()"'), 'seul un début de cellule est neutralisé');
assert.ok(M.csv([{ titre: '=1+1', localite: '@x' }], '2026-12-27').includes('"\'=1+1"'));
assert.ok(M.csv([{ titre: 'a"b' }], '2026-12-27').includes('"a""b"'));

// Enregistrement dans le menu et droits
assert.deepEqual(JSON.parse(JSON.stringify(ctx.SP.developpement.subs)), [['pdc', 'Suivi du plan']]);
assert.deepEqual(JSON.parse(JSON.stringify(ctx.RP.pdc)), ['maire', 'adjoint', 'technique', 'cabinet']);
const html = ctx.SUB.pdc();
assert.match(html, /Suivi du plan de développement/);
assert.match(html, /<div class="kl">Budget total<\/div><div class="kv">15 500 000<\/div>/);
assert.match(html, /5 village\(s\) ou localité\(s\) déclaré\(s\) dans les indicateurs ; 2 ont au moins un projet\. Les autres n’ont encore aucun projet/);
assert.match(html, /<progress max="100" value="70"/);
assert.ok(!html.includes('<script') && html.includes('École =cmd()'), 'texte échappé');
ctx.S.pr = 'secretariat';
assert.match(ctx.SUB.pdc(), /Accès réservé/);
ctx.S.pr = 'maire'; ctx.S.sa = true;
assert.match(ctx.SUB.pdc(), /Accès réservé/);
ctx.S.sa = false; ctx.D = () => ({ proj: [] });
assert.match(ctx.SUB.pdc(), /Aucun projet enregistré/);
console.log('plan-developpement : OK');
