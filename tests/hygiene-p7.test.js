'use strict';
// P7 : hygiène technique — imports Edge figés (plus d'esm.sh), CSP sans http://localhost, WAHA suspendu, déclencheurs proposés non appliqués.
const assert = require('node:assert/strict'), fs = require('node:fs'), path = require('node:path');
const root = path.resolve(__dirname, '..'), fdir = path.join(root, 'supabase', 'functions');
const read = f => fs.readFileSync(path.join(root, f), 'utf8');
let n = 0;
const ok = (nom, fn) => { fn(); n++; console.log('PASS: ' + nom); };

ok('Edge Functions : plus aucun import depuis esm.sh ni URL distante', () => {
  for (const d of fs.readdirSync(fdir).filter(x => !x.startsWith("_"))) for (const f of fs.readdirSync(path.join(fdir, d)).filter(x => /\.(ts|mjs)$/.test(x)))
    assert.doesNotMatch(fs.readFileSync(path.join(fdir, d, f), 'utf8'), /from\s+["']https?:\/\//, `${d}/${f} : import par URL`);
});

ok('Edge Functions : imports non relatifs = npm:paquet@x.y.z exact (ou nom nu épinglé dans deno.json)', () => {
  for (const d of fs.readdirSync(fdir).filter(x => !x.startsWith("_"))) {
    const dj = fs.existsSync(path.join(fdir, d, 'deno.json')) ? JSON.parse(fs.readFileSync(path.join(fdir, d, 'deno.json'), 'utf8')) : {};
    for (const f of fs.readdirSync(path.join(fdir, d)).filter(x => /\.(ts|mjs)$/.test(x)))
      for (const m of fs.readFileSync(path.join(fdir, d, f), 'utf8').matchAll(/^import[^"']*from\s+["']([^"']+)["']/gm)) {
        const s = m[1]; if (s.startsWith('./') || s.startsWith('../')) continue;
        const cible = s.startsWith('npm:') ? s : (dj.imports || {})[s];
        assert.match(String(cible), /^npm:(@[\w.-]+\/)?[\w.-]+@\d+\.\d+\.\d+$/, `${d}/${f} : « ${s} » non épinglé`);
      }
    const src = fs.readFileSync(path.join(fdir, d, 'index.ts'), 'utf8');
    if (/from\s+["']npm:/.test(src)) assert.ok(dj.nodeModulesDir === 'none', `${d} : deno.json {nodeModulesDir:"none"} requis (vérification locale hors node_modules racine)`);
  }
});

ok('Edge Functions : une seule version de supabase-js (2.45.4, alignée sur js/supabase.js)', () => {
  const v = new Set();
  for (const d of fs.readdirSync(fdir).filter(x => !x.startsWith("_"))) for (const m of fs.readFileSync(path.join(fdir, d, 'index.ts'), 'utf8').matchAll(/npm:@supabase\/supabase-js@([\d.]+)/g)) v.add(m[1]);
  assert.deepEqual([...v], ['2.45.4']);
});

ok('_headers : CSP sans http://localhost ni aucune origine http:// en clair', () => {
  const csp = read('_headers').split('\n').find(l => /Content-Security-Policy/.test(l));
  assert.ok(csp && /upgrade-insecure-requests/.test(csp));
  assert.doesNotMatch(csp, /localhost|127\.0\.0\.1/);
  assert.doesNotMatch(csp, /(^|\s)http:\/\//);
});

ok('notifications.js : WAHA suspendu (pas de proposition automatique) et erreur CSP explicite', () => {
  const s = read('js/notifications.js');
  assert.match(s, /proposerAuChangementDeStatut: false/);
  assert.match(s, /bloqué par la politique de sécurité \(CSP\)/);
});

ok('déclencheurs SMS / push : appliqués en production le 2026-11-29 (inertes sans secrets Vault), copie dans migrations/', () => {
  assert.ok(fs.existsSync(path.join(root, 'supabase/proposed/20261128140000_p7_declencheurs_sms_push.sql')));
  assert.deepEqual(fs.readdirSync(path.join(root, 'supabase/migrations')).filter(f => /p7_declencheurs/.test(f)), ['20261128140000_p7_declencheurs_sms_push.sql']);
  assert.match(read('supabase/proposed/20261128140000_p7_declencheurs_sms_push.sql'), /sms_dispatch_secret[\s\S]*push_webhook_secret/);
});

ok('VAPID : clé publique vide par défaut (push désactivé tant que non provisionné)', () => assert.match(read('index.html'), /<meta name="mc-vapid" content="">/));
console.log(`OK : ${n} contrôles P7`);
