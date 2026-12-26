'use strict';
// Refonte visuelle : feuille chargée en dernier, sans !important ni style en ligne, contrastes AA des couleurs de texte.
const assert = require('node:assert/strict'), fs = require('node:fs'), path = require('node:path');
const root = path.join(__dirname, '..');
const css = fs.readFileSync(path.join(root, 'css', 'refonte.css'), 'utf8');
const sansCommentaires = css.replace(/\/\*[\s\S]*?\*\//g, '');

assert.ok(!/!important/.test(sansCommentaires), 'pas de !important');
assert.ok(!/@import|url\(/.test(sansCommentaires), 'aucune ressource externe');
// Chaque règle est limitée au mode clair (jamais de sélecteur nu qui écraserait le mode sombre)
for (const bloc of sansCommentaires.split('}').slice(0, -1)) {
  const sel = bloc.split('{')[0].trim();
  if (!sel || sel.startsWith(':root')) continue;
  for (const s of sel.split(',').map(x => x.trim()).filter(Boolean)) assert.match(s, /^html(\[data-mode="cit"\])?:not\(\[data-theme="dark"\]\)/, 'mode clair seulement : ' + s);
}
// Les règles de l'espace mairie excluent le super-administrateur
assert.ok(!/body\.sa/.test(sansCommentaires.replace(/body:not\(\.sa\)/g, '')), 'espace super-admin intact');

// Contrastes WCAG AA (4.5:1) des paires de texte utilisées
const lum = h => {
  const v = [1, 3, 5].map(i => parseInt(h.slice(i, i + 2), 16) / 255).map(c => (c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4));
  return 0.2126 * v[0] + 0.7152 * v[1] + 0.0722 * v[2];
};
const ratio = (a, b) => { const [x, y] = [lum(a), lum(b)].sort((p, q) => q - p); return (x + 0.05) / (y + 0.05); };
const paires = [
  ['#14231a', '#f4f2ec'], ['#4f6355', '#f4f2ec'], ['#06301b', '#f4f2ec'], ['#ffffff', '#0b5a2e'], ['#cfe3d5', '#0b5a2e'],
  ['#f2b705', '#0b5a2e'], ['#06301b', '#f2b705'], ['#ffffff', '#06301b']
];
for (const [fg, bg] of paires) assert.ok(ratio(fg, bg) >= 4.5, `contraste ${fg} sur ${bg} = ${ratio(fg, bg).toFixed(2)}`);
// Les couleurs utilisées dans la feuille sont bien celles testées
for (const c of ['#14231a', '#4f6355', '#06301b', '#0b5a2e', '#f2b705', '#f4f2ec', '#cfe3d5']) assert.ok(css.includes(c), c);

// Chargée en dernier dans les deux pages
const mairie = fs.readFileSync(path.join(root, 'mairie.html'), 'utf8'), cit = fs.readFileSync(path.join(root, 'index.html'), 'utf8');
for (const [nom, h] of [['mairie', mairie], ['index', cit]]) {
  const liens = [...h.matchAll(/<link rel="stylesheet" href="(\/css\/[^"?]+)(?:\?v=[0-9a-f]{10})?">/g)].map(m => m[1]);
  assert.equal(liens[liens.length - 1], '/css/refonte.css', nom + ' : refonte.css doit être la dernière feuille');
  assert.equal(liens.filter(x => x === '/css/refonte.css').length, 1);
}
console.log('PASS: refonte');
