'use strict';
// Numéro de suivi court (FIM-AAAA-NNNNNN) affiché au citoyen ; la clé longue (numero) reste un secret interne.
const assert = require('node:assert/strict'), fs = require('node:fs'), path = require('node:path');
const root = path.resolve(__dirname, '..');
const read = f => fs.readFileSync(path.join(root, f), 'utf8');
let n = 0;
const ok = (nom, fn) => { fn(); n++; console.log('PASS: ' + nom); };

const sql = read('supabase/migrations/20261211090000_numero_suivi_court_citoyen.sql');
const cit = read('js/citoyen.js');

ok('SQL : rétro-remplissage des num_suivi manquants, sans déclencher les autres triggers', () => {
  assert.match(sql, /where num_suivi is null order by created_at, id/);
  assert.match(sql, /disable trigger user/);
  assert.match(sql, /enable trigger user/);
});

ok('SQL : demande_num_court garde les mêmes garde-fous que suivre_demandes (secret porteur ou propriétaire)', () => {
  const f = sql.slice(sql.indexOf('function public.demande_num_court'), sql.indexOf('function public.demande_numero_par_suivi'));
  assert.match(f, /\[A-Z0-9\]\{3\}-\[0-9\]\{4\}-\[0-9A-F\]\{32\}/);
  assert.match(f, /d\.citoyen_id = \(select auth\.uid\(\)\)/);
  assert.match(f, /set search_path = ''/);
  assert.match(sql, /grant execute on function public\.demande_num_court\(text, text\[\]\) to anon, authenticated/);
});

ok('SQL : un numéro court seul ne donne jamais accès — propriétaire connecté uniquement, anon sans droit', () => {
  const f = sql.slice(sql.indexOf('function public.demande_numero_par_suivi'), sql.indexOf('-- 4)'));
  assert.match(f, /\(select auth\.uid\(\)\) is not null/);
  assert.match(f, /d\.citoyen_id = \(select auth\.uid\(\)\)/);
  assert.match(sql, /revoke all on function public\.demande_numero_par_suivi\(text, text\) from public, anon;/);
  assert.match(sql, /grant execute on function public\.demande_numero_par_suivi\(text, text\) to authenticated;/);
});

ok('SQL : notifications, présence requise et SMS portent le numéro court (repli sur le long)', () => {
  assert.match(sql, /'Demande ' \|\| coalesce\(new\.num_suivi, new\.numero\)/);
  assert.match(sql, /'Présence requise – '\|\|coalesce\(new\.num_suivi,new\.numero\)/);
  assert.equal((sql.match(/coalesce\(new\.num_suivi,new\.numero,''\)/g) || []).length, 2);
});

ok('SQL : le secret long n\'est ni raccourci ni regénéré (aucun changement de creer_demande / de la regex porteuse)', () => {
  assert.doesNotMatch(sql, /create or replace function public\.creer_demande/i);
  assert.doesNotMatch(sql, /drop function/i);
});

ok('Front citoyen : le numéro court est affiché au dépôt, dans les listes et le détail', () => {
  assert.match(cit, /S\.ok = \(await numsCourts\(\[r\.data\]\)\)\[r\.data\] \|\| r\.data;/);
  assert.equal((cit.match(/esc\(x\.num_suivi \|\| x\.numero\)/g) || []).length, 2);
  assert.match(cit, /esc\(r\.num_suivi \|\| r\.numero\)/);
});

ok('Front citoyen : la clé interne (longue) reste celle des appels RPC ; un numéro court est résolu avant', () => {
  assert.match(cit, /const FIM_RE = \/\^FIM-\[0-9\]\{4\}-\[0-9\]\{6,9\}\$\/;/);
  assert.match(cit, /demande_numero_par_suivi/);
  assert.match(cit, /const n = await cleInterne\(saisi\);/);
  assert.match(cit, /p_numero: n \}\)\)\.data : null/);
  assert.match(cit, /data-n="\$\{esc\(x\.numero\)\}"/); // le bouton « ouvrir » garde la clé interne
});

ok('Front mairie : écrans finances, notifications WhatsApp et état civil montrent le numéro court', () => {
  assert.match(read('js/paiements-demandes.js'), /N° \$\{esc\(x\.num_suivi \|\| x\.numero\)\}/);
  assert.match(read('js/notifications.js'), /const ref = d\.num_suivi \|\| d\.numero,/);
  assert.match(read('js/notifications.js'), /\(n° \$\{d\.num_suivi \|\| d\.numero\}\) est prête/);
  assert.match(read('js/etat-civil.js'), /Demande \$\{ecE\(d\.num_suivi \|\| d\.numero\)\}/);
  assert.match(read('js/core.js'), /n: x\.num_suivi \|\| x\.numero,/);
});

ok('Suivi sans compte (voulu) : numéro court sans session -> /suivi.html (numéro + téléphone), jamais d\'accès par le numéro court seul', () => {
  assert.match(cit, /if \(!n && FIM_RE\.test\(saisi\) && !S\.user\)/);
  assert.match(cit, /location\.href = "\/suivi\.html\?n=" \+ encodeURIComponent\(saisi\)/);
  assert.match(read('js/suivi.js'), /\^FIM-\[0-9\]\{4\}-\[0-9\]\{6,9\}\$/i);
});

ok('SQL revoke triggers private : idempotent, ne cible que les fonctions de trigger', () => {
  const r = read('supabase/migrations/20261211120000_revoke_fonctions_trigger_private.sql');
  assert.match(r, /n\.nspname = 'private'/);
  assert.match(r, /p\.prorettype = 'trigger'::regtype/);
  assert.match(r, /revoke all on function %s from public, anon, authenticated/);
  assert.doesNotMatch(r, /drop |alter default privileges/i);
});

console.log(n + ' vérifications OK');
