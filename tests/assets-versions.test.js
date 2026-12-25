'use strict';
// P6 : performance de chargement — empreintes de contenu, cache immuable, defer, compatibilité SW.
const assert = require('node:assert/strict'), fs = require('node:fs'), path = require('node:path'), { spawnSync } = require('node:child_process');
const root = path.resolve(__dirname, '..');
const read = f => fs.readFileSync(path.join(root, f), 'utf8');
let n = 0;
const ok = (nom, fn) => { fn(); n++; console.log('PASS: ' + nom); };

ok('références /js/ et /css/ alignées sur le contenu (node scripts/versionner-assets.js)', () => {
  const r = spawnSync(process.execPath, ['scripts/versionner-assets.js'], { cwd: root, encoding: 'utf8' });
  assert.equal(r.status, 0, r.stderr + r.stdout);
});

ok('_headers : /js/* et /css/* immuables, sw.js / pages / manifestes sans cache long', () => {
  const h = read('_headers');
  const bloc = p => (h.match(new RegExp('^' + p.replace(/[.*+?^${}()|[\]\\\/]/g, '\\$&') + '\\n((?:[ \\t]+.*\\n?)+)', 'm')) || [])[1] || '';
  assert.match(bloc('/js/*'), /Cache-Control: public, max-age=31536000, immutable/);
  assert.match(bloc('/css/*'), /Cache-Control: public, max-age=31536000, immutable/);
  assert.match(bloc('/sw.js'), /Cache-Control: no-cache/);
  assert.match(bloc('/*.html'), /Cache-Control: no-cache/);
  assert.match(bloc('/'), /Cache-Control: no-cache/);
});

ok('immuable ⇒ aucune référence /js/ ou /css/ sans empreinte (pages et chargements dynamiques)', () => {
  const sans = [];
  for (const f of fs.readdirSync(root).filter(x => x.endsWith('.html')))
    for (const m of read(f).matchAll(/(?:src|href)="(\/(?:js|css)\/[^"]+)"/g)) if (!/\?v=[0-9a-f]{10}$/.test(m[1])) sans.push(f + ' ' + m[1]);
  for (const f of fs.readdirSync(path.join(root, 'js')).filter(x => x.endsWith('.js') && !['supabase.js', 'smoke.js'].includes(x) && !x.endsWith('.test.js')))
    for (const m of read('js/' + f).matchAll(/(["'])(\/(?:js|css)\/[A-Za-z0-9_.-]+\.(?:js|css)[^"']*)\1/g)) if (!/\?v=[0-9a-f]{10}$/.test(m[2])) sans.push('js/' + f + ' ' + m[2]);
  assert.deepEqual(sans, []);
});

ok('mairie.html : seuls pwa-init, theme, dstyle, guard sont synchrones ; tous les autres scripts locaux en defer', () => {
  const tags = [...read('mairie.html').matchAll(/<script\b[^>]*\bsrc="(\/js\/[^"?]+)[^"]*"[^>]*>/g)];
  const sync = tags.filter(t => !/\b(defer|async)\b/.test(t[0])).map(t => t[1]);
  assert.deepEqual(sync, ['/js/pwa-init.js', '/js/theme.js', '/js/dstyle.js', '/js/guard.js']);
  assert.equal(tags.length, 65); // +12 : comptes-annuels.js, modules ajoutés depuis le socle initial, dont lexicon-admin.js, lexicon-editor.js, lexicon-editorial.js et ui-pro.js (interface pro, defer)
});

ok('mairie.html : ordre d\'exécution conservé (supabase → core → modules → actions → offline-queue)', () => {
  const h = read('mairie.html'), i = n => h.indexOf('/js/' + n + '.js');
  const ordre = ['guard', 'supabase', 'core', 'core-ui', 'maire', 'paie-calc', 'paie-ui', 'qr-local', 'etat-civil', 'actions', 'offline-queue'];
  ordre.forEach((n, k) => { assert.ok(i(n) > 0, n); if (k) assert.ok(i(ordre[k - 1]) < i(n), ordre[k - 1] + ' avant ' + n); });
});

ok('sw.js : fichier inchangé par P6 — stratégie réseau d\'abord compatible avec le cache HTTP immuable', () => {
  const sw = read('sw.js');
  assert.match(sw, /const C="mc-v14"/);
  assert.doesNotMatch(sw, /skipWaiting\(\)\s*\)\s*;?\s*\n?\s*self\.addEventListener\("activate"/);
  assert.match(sw, /\(\?:src\|href\)="\(\\\/\(\?:js\|css\)\\\/\[\^"\]\+\)"/, 'le shell lit les URLs versionnées dans la page');
});
console.log(`OK : ${n} contrôles P6`);
