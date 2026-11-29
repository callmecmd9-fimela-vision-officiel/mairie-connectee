'use strict';
// P8 : suivi d'état civil (centres, second exemplaire, alertes) — migration additive + interface sans clé LG.
const assert = require('node:assert/strict'), fs = require('node:fs'), path = require('node:path');
const root = path.resolve(__dirname, '..');
const read = f => fs.readFileSync(path.join(root, f), 'utf8');
let n = 0;
const ok = (nom, fn) => { fn(); n++; console.log('PASS: ' + nom); };
const MIG = 'supabase/proposed/20261128141000_p8_etat_civil_suivi.sql';
const sql = read(MIG), ui = read('js/etat-civil.js');
const code = sql.split('\n').filter(l => !/^\s*--/.test(l)).join('\n');

ok('migration additive : aucune suppression ni modification destructive de l\'existant', () => {
  assert.doesNotMatch(code, /\bdrop\s+(table|column|function|schema|index)\b/i);
  assert.doesNotMatch(code, /\balter\s+table\s+public\.(actes_etat_civil|actes_mentions_marginales|actes_copies)\b/i);
  assert.doesNotMatch(code, /\b(delete\s+from|truncate\s+table|update\s+public\.actes_)/i);
  assert.doesNotMatch(code, /create\s+or\s+replace\s+function\s+public\.(signer_acte|rectifier_acte|trg_actes_ec_garde|export_registre_ec)/i);
  assert.doesNotMatch(code, /drop\s+trigger\s+(if exists\s+)?(?!ec_auto_rattachement\b)\w+\s+on\s+public\.actes_etat_civil/i);
});

ok('migration appliquée en production le 2026-11-29 : présente dans supabase/migrations', () => {
  assert.ok(fs.existsSync(path.join(root, MIG)));
  assert.equal(fs.readdirSync(path.join(root, 'supabase/migrations')).filter(f => /p8_etat_civil/.test(f)).length, 1);
});

ok('événements en ajout seul, RLS lecture seule, RPC non exécutables par anon, interrupteur appliqué', () => {
  for (const t of ['centres_etat_civil', 'actes_ec_rattachements', 'actes_ec_seconds_exemplaires', 'ec_parametres'])
    assert.ok(code.includes("'" + t + "'"), t);
  assert.match(code, /ec_no_delete/); assert.match(code, /ec_no_truncate/); assert.match(code, /private\.audit\(\)/);
  assert.match(code, /revoke all on public\.%I from anon, authenticated/);
  assert.match(code, /grant select on public\.%I to authenticated/);
  assert.doesNotMatch(code, /grant\s+(insert|update|delete)/i);
  assert.match(code, /gate_fonctionnalite\(%L\)',t,'etat_civil_registre'/);
  for (const f of ['ec_parametres_definir', 'centre_ec_definir', 'ec_rattacher_actes', 'ec_second_exemplaire', 'ec_alertes'])
    assert.match(code, new RegExp('create or replace function public\\.' + f + '\\b'));
  assert.match(code, /revoke all on function %s from public, anon/);
  assert.equal((code.match(/security definer set search_path=''/g) || []).length >= 8, true);
});

ok('aucune valeur de délai présumée : colonnes sans défaut (NULL = alerte désactivée)', () => {
  assert.doesNotMatch(code, /delai_[a-z_]+_jours\s+integer\s+(not null\s+)?default/i);
});

ok('interface : onglet Suivi chargé à la demande (aucune clé LG, donc aucun « chargement partiel » avant la migration)', () => {
  assert.doesNotMatch(ui, /LG\.(ec_centres|ec_suivi|ec_alertes|ec_params)/);
  assert.match(ui, /\["suv", "Suivi"/);
  for (const r of ['ec_parametres_definir', 'centre_ec_definir', 'ec_rattacher_actes', 'ec_second_exemplaire', 'ec_alertes'])
    assert.ok(ui.includes('"' + r + '"'), r);
  assert.match(ui, /from\("actes_ec_suivi"\)/);
  assert.doesNotMatch(ui, /from\("(centres_etat_civil|actes_ec_rattachements|actes_ec_seconds_exemplaires|ec_parametres)"\)\s*\.(insert|update|delete|upsert)/);
});

ok('interface : boutons réservés aux mêmes rôles que le serveur', () => {
  assert.match(ui, /esCan\("maire"\)\s*\?\s*`<button class="bo" data-m="ecsvpar"/);
  assert.match(ui, /gC = esCan\("maire", "adjoint"\)/);
  assert.match(ui, /gR = esCan\("maire", "adjoint", "etat_civil"\)/);
  assert.match(ui, /gD = esCan\("maire", "adjoint", "etat_civil", "secretariat"\)/);
  assert.match(ui, /\^ecsv\(reload\|par\|ctr\|prin\|act\|rat\|dep\)\$/);
});

ok('interface : le gestionnaire historique ne capte pas les nouvelles actions (préfixe ecsv distinct)', () => {
  const m = ui.match(/\/\^ec\(tab\|ft\|cf\|save[^/]*\)\$\//);
  assert.ok(m && !/ecsv/.test(m[0]));
});

console.log(n + ' vérifications réussies');
