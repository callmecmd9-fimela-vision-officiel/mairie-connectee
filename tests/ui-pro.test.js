'use strict';
// Interface « pro » (js/ui-pro.js + css/ui-pro.css) : couche additive des espaces mairie et SaaS, jamais le portail citoyen.
const assert = require('node:assert/strict'), fs = require('node:fs'), path = require('node:path');
const root = path.resolve(__dirname, '..');
const read = f => fs.readFileSync(path.join(root, f), 'utf8');
let n = 0;
const ok = (nom, fn) => { fn(); n++; console.log('PASS: ' + nom); };
const js = read('js/ui-pro.js'), css = read('css/ui-pro.css');

ok('chargée par la mairie et le SaaS, jamais par le portail citoyen ni les pages publiques', () => {
  for (const f of ['mairie.html', 'saas.html']) {
    const h = read(f);
    assert.match(h, /href="\/css\/ui-pro\.css(\?v=[0-9a-f]+)?"/, f + ' : feuille ui-pro.css');
    assert.match(h, /src="\/js\/ui-pro\.js(\?v=[0-9a-f]+)?" defer/, f + ' : script ui-pro.js (defer)');
  }
  for (const f of ['index.html', 'suivi.html', 'signaler.html', 'quittance.html', 'verifier.html', 'sunutaxe.html', 'status.html', 'confidentialite.html'])
    assert.ok(!/ui-pro\./.test(read(f)), f + ' ne doit pas charger ui-pro');
});

ok('CSP : aucun HTML dynamique, aucun style en ligne, aucune évaluation de code dans ui-pro.js', () => {
  assert.ok(!/\.(innerHTML|outerHTML)\s*=|insertAdjacentHTML|document\.write|\beval\(|new Function/.test(js), 'pas de HTML dynamique ni eval');
  assert.ok(!/setAttribute\(\s*["']style["']|cssText/.test(js), 'pas de attribut style (CSSOM uniquement)');
  assert.ok(!/https?:\/\//.test(js.replace(/http:\/\/www\.w3\.org\/2000\/svg/, '')), 'aucune URL externe');
  assert.ok(!/@import|url\(\s*["']?https?:/.test(css), 'CSS : aucune ressource externe');
});

ok('localStorage protégé par try/catch et attributs réservés de l\'application jamais détournés', () => {
  assert.ok(/try\s*\{\s*localStorage\.(setItem|getItem)/.test(js));
  assert.ok(!/data-m["'\]=]/.test(js.replace(/data-mx/g, '')), 'data-m est réservé à l\'application (utiliser data-mx)');
  assert.ok(/prefers-reduced-motion/.test(css) && /@media print/.test(css), 'mouvement réduit et impression gérés');
});

const dom_test = async () => {
  const { JSDOM } = require('jsdom');
  const dom = new JSDOM(
    '<!doctype html><html><body class="sa"><div id="app">' +
      '<div class="lg"><main class="lc"><div class="lh"><p class="mut">Kicker</p><h1>Titre</h1></div><div class="lb">' +
      '<div><label for="pw">Mot de passe</label><input id="pw" type="password"></div><button class="bt" data-a="enter">Ok</button></div></main></div>' +
      '</div></body></html>',
    { runScripts: 'outside-only', pretendToBeVisual: true, url: 'https://x.test/saas' }
  );
  const w = dom.window;
  w.eval(js);
  await new Promise(r => w.requestAnimationFrame(() => setTimeout(r, 10)));
  const d = w.document;
  assert.equal(d.querySelectorAll('.pwx-btn').length, 1, 'un seul bouton œil');
  assert.equal(d.querySelector('.lgx-ttl').textContent, 'Connexion');
  assert.equal(d.querySelectorAll('.lgx-orb').length, 3);
  assert.equal(d.querySelectorAll('.lgx-drop').length, 3, 'gouttes en verre');
  assert.equal(d.querySelectorAll('.lgx-av').length, 1, 'avatar en verre, une seule fois');
  assert.ok(d.querySelector('.lg').classList.contains('lgx-go'), 'balayage à la première apparition');
  const go = d.querySelector('.lb button.bt');
  go.click();
  assert.ok(go.classList.contains('lgx-busy') && !go.disabled, 'spinner au clic, bouton jamais désactivé');
  const b = d.querySelector('.pwx-btn'), inp = d.getElementById('pw');
  b.click();
  assert.equal(inp.type, 'text');
  assert.equal(b.getAttribute('aria-pressed'), 'true');
  b.click();
  assert.equal(inp.type, 'password');
  assert.equal(b.getAttribute('aria-pressed'), 'false');
  // l'application redessine tout #app : la couche doit se reposer, sans doublon
  d.getElementById('app').innerHTML =
    '<div class="sx"><aside class="sx-side"><div class="sx-brand"><div>Marque</div></div><nav class="sx-nav">' +
    '<button class="sx-nv" aria-current="page" data-a="go" data-v="a"><span class="sx-nl">Un</span></button>' +
    '<button class="sx-nv" data-a="go" data-v="b"><span class="sx-nl">Deux</span></button></nav>' +
    '<div class="sx-acc"><div class="sx-me">me</div></div></aside><nav class="sx-bar">' +
    '<button class="sx-bt" aria-current="page"><span>Un</span></button><button class="sx-bt"><span>Deux</span></button></nav></div>';
  await new Promise(r => w.requestAnimationFrame(() => setTimeout(r, 10)));
  await new Promise(r => w.requestAnimationFrame(() => setTimeout(r, 10)));
  assert.equal(d.querySelectorAll('.mcx-fold').length, 1);
  assert.equal(d.querySelectorAll('.mcx-pill').length, 1);
  assert.equal(d.querySelectorAll('.mcx-th').length, 1);
  assert.equal(d.querySelectorAll('.mcx-bub').length, 1);
  assert.equal(d.querySelectorAll('.pwx-btn').length, 0, 'plus de champ mot de passe, plus d\'œil');
  const f = d.querySelector('.mcx-fold');
  assert.equal(f.getAttribute('aria-expanded'), 'true');
  f.click();
  assert.ok(d.documentElement.classList.contains('mcx-rail'), 'repli');
  assert.equal(f.getAttribute('aria-expanded'), 'false');
  assert.equal(w.localStorage.getItem('mc-rail'), '1');
  d.dispatchEvent(new w.KeyboardEvent('keydown', { key: 'b', ctrlKey: true, bubbles: true }));
  assert.ok(!d.documentElement.classList.contains('mcx-rail'), 'Ctrl+B déploie à nouveau');
  w.close();
};

dom_test().then(() => {
  n++;
  console.log('PASS: comportement dans un DOM (jsdom) : œil, connexion, menu, onglets ; idempotent');
  console.log('\n' + n + ' contrôles ui-pro OK');
}).catch(e => {
  console.error('FAIL: ' + (e && e.stack || e));
  process.exit(1);
});
