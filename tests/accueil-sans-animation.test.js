'use strict';
// Accueil et connexion sans animation : ancien module supprimé, feuille d'allègement branchée, service worker sans double téléchargement.
const assert = require('node:assert/strict'), fs = require('node:fs'), path = require('node:path');
const root = path.join(__dirname, '..');
const lire = f => fs.readFileSync(path.join(root, f), 'utf8');

for (const f of ['js/login-anim.js', 'css/login-anim.css', 'tests/login-anim.test.js']) assert.ok(!fs.existsSync(path.join(root, f)), f + ' doit être supprimé');
for (const p of ['mairie.html', 'saas.html']) assert.ok(!/login-anim/.test(lire(p)), p + ' ne doit plus charger login-anim');

const css = lire('css/connexion.css').replace(/\/\*[\s\S]*?\*\//g, '');
assert.match(css, /\.lg \.lc\s*\{[^}]*backdrop-filter:\s*none/);
assert.match(css, /\.lgx-orb,\s*\.lgx-drop\s*\{\s*display:\s*none/);
assert.match(css, /\.lgx-go \.lb > \*\s*\{\s*animation:\s*none\s*!important/);
assert.match(css, /:-webkit-autofill/);
assert.ok(!/@keyframes|@import|url\(/.test(css), 'aucune animation ni ressource externe');
for (const nom of ['mairie.html', 'index.html']) {
  const liens = [...lire(nom).matchAll(/<link rel="stylesheet" href="(\/css\/[^"?]+)(?:\?v=[0-9a-f]{10})?">/g)].map(m => m[1]);
  assert.equal(liens.filter(x => x === '/css/connexion.css').length, 1, nom);
  const r = liens.indexOf('/css/refonte.css');
  if (r >= 0) assert.ok(liens.indexOf('/css/connexion.css') < r, nom + ' : connexion.css avant refonte.css');
}
// Service worker : les assets versionnés (immuables) ne sont plus retéléchargés à l'installation
const sw = lire('sw.js');
assert.ok(/u\.map\(x=>fetch\(x\)\.then/.test(sw), 'assets du shell lus via le cache HTTP');
assert.ok(!/u\.map\(x=>fetch\(x,\{cache:"reload"\}\)/.test(sw));
assert.ok(/fetch\("\/mairie\.html",\{cache:"reload"\}\)/.test(sw), 'la page HTML reste rechargée');
console.log('PASS: accueil-sans-animation');
