'use strict';
// Téléphone obligatoire pour faire une demande : serveur (creer_demande) et formulaire citoyen.
const assert = require('node:assert/strict'), fs = require('node:fs'), path = require('node:path');
const root = path.resolve(__dirname, '..');
const read = f => fs.readFileSync(path.join(root, f), 'utf8');
let n = 0;
const ok = (nom, fn) => { fn(); n++; console.log('PASS: ' + nom); };

const sql = read('supabase/migrations/20261211160000_demande_telephone_obligatoire.sql');
const cit = read('js/citoyen.js');

ok('SQL : creer_demande refuse un contact absent, libre ou hors 9-15 chiffres', () => {
  assert.match(sql, /create or replace function public\.creer_demande\(/i);
  assert.match(sql, /coalesce\(p_contact,''\) !~ '\^\[\+\(\)0-9 \.-\]\{9,40\}\$'/);
  assert.match(sql, /NOT BETWEEN 9 AND 15 THEN RAISE EXCEPTION 'Téléphone requis'/);
});

ok('SQL : la vérification précède le compteur de la commune (un refus ne consomme aucun numéro)', () => {
  assert.ok(sql.indexOf("'Téléphone requis'") < sql.indexOf('UPDATE public.communes SET compteur'));
});

ok('SQL : signature, SECURITY DEFINER, search_path vide et corps inchangés (insertion de contact conservée)', () => {
  assert.match(sql, /p_contact text DEFAULT NULL::text,p_pieces text\[\] DEFAULT '\{\}'::text\[\],p_demarche uuid DEFAULT NULL::uuid/);
  assert.match(sql, /SECURITY DEFINER SET search_path TO ''/);
  assert.match(sql, /nullif\(trim\(coalesce\(p_contact,''\)\),''\),v_pieces/);
  assert.doesNotMatch(sql, /drop function/i);
});

ok('Front : au moins 9 chiffres exigés aux trois points d\'envoi, et le refus serveur affiche le message d\'aide', () => {
  assert.match(cit, /const TELRE = \/\^\\\+\?\[0-9 \]\{9,18\}\$\//);
  assert.equal((cit.match(/!TELOK\(d\.ft\)/g) || []).length, 3);
  assert.match(cit, /if \(!TELOK\(payTel\)\)/);
  assert.match(cit, /t\[ée\]l\[ée\]phone\/i\.test\(r\.error\.message \|\| ""\) \? tr\("x_tel_invalide"\)/);
  assert.doesNotMatch(cit, /TELMSG/);
  assert.doesNotMatch(cit, /TELRE\.test\((d\.ft|payTel)/);
});

ok('Front : le champ téléphone du dépôt reste obligatoire (required) et aucun libellé ne le dit facultatif', () => {
  assert.match(cit, /<input id="ft" type="tel"[^>]* required /);
  const util = cit.split('\n').filter(l => /tr\("u_telephone_facultatif_pour_vous"\)/.test(l));
  assert.deepEqual(util, []);
});

// Comportement de TELOK (extrait tel quel du source)
ok('TELOK : 77 123 45 67 et +221 77 123 45 67 acceptés ; 8 chiffres, vide, e-mail refusés', () => {
  const src = cit.match(/const TELRE = [\s\S]*?\n  \};/)[0];
  const TELOK = new Function(src + '; return TELOK;')();
  assert.equal(TELOK('77 123 45 67'), true);
  assert.equal(TELOK('+221 77 123 45 67'), true);
  assert.equal(TELOK('1234 5678'), false);
  assert.equal(TELOK(''), false);
  assert.equal(TELOK('a@b.sn'), false);
});

const rdv = read('supabase/migrations/20261211170000_rdv_telephone_obligatoire.sql');
ok('RDV SQL : creer_rdv refuse sans téléphone valide, avant tout contrôle de date ou de créneau', () => {
  assert.match(rdv, /create or replace function public\.creer_rdv\(/i);
  assert.match(rdv, /NOT BETWEEN 9 AND 15 THEN RAISE EXCEPTION 'Téléphone requis'/);
  assert.ok(rdv.indexOf("'Téléphone requis'") < rdv.indexOf("RAISE EXCEPTION 'date'"));
  assert.match(rdv, /SECURITY DEFINER SET search_path TO ''/);
  assert.doesNotMatch(rdv, /drop function/i);
});
ok('RDV front : rdvSend exige le téléphone avant l\'appel creer_rdv', () => {
  const f = cit.slice(cit.indexOf('async function rdvSend'));
  assert.ok(f.indexOf('!TELOK(d.ft)') > 0 && f.indexOf('!TELOK(d.ft)') < f.indexOf('"creer_rdv"'));
});

ok('Libellé : « obligatoire » en français, message d\'erreur traduit (clé x_tel_invalide)', () => {
  const wo = read('js/i18n.js');
  assert.match(cit, /x_whatsapp: "Téléphone WhatsApp \(obligatoire,/);
  assert.match(wo, /x_whatsapp: "Telefon WhatsApp \(ngir ñu xamal la fu sa laaj tollu\)"/); // texte wolof validé : inchangé
  assert.match(cit, /x_tel_invalide:\s*"Indiquez un numéro de téléphone valide/);
  assert.match(wo, /x_tel_invalide: "Bindal ab nimero telefon/);
});

ok('Rapport des dossiers sans téléphone : lecture seule, contact NULL géré, aucune donnée personnelle affichée', () => {
  const r = read('supabase/DOSSIERS_SANS_TELEPHONE.sql').split('\n').filter(l => !l.trim().startsWith('--')).join('\n');
  assert.doesNotMatch(r, /\b(insert|update|delete|drop|alter|truncate|create|grant)\b/i);
  assert.match(r, /coalesce\(x\.contact, ''\)/);
  assert.doesNotMatch(r, /x\.nom\b|x\.contact as|x\.telephone as|u\.phone as/);
  assert.match(read('docs/APPLICATION_TELEPHONE_OBLIGATOIRE_2026-12-11.md'), /20261211150000[\s\S]*20261211160000[\s\S]*20261211170000/);
});

ok('Guichet agent : même règle que le site (9 à 15 chiffres) ; WhatsApp exige déjà 9 chiffres', () => {
  assert.match(read('js/guichet.js'), /9 à 15 chiffres/);
  assert.doesNotMatch(read('js/guichet.js'), /\{8,16\}/);
  assert.match(read('supabase/migrations/20261206100000_assistant_demarrer_demande.sql'), /char_length\(tel\) < 9 then raise exception 'contact'/);
  assert.match(read('supabase/migrations/20261205190000_assistant_rdv.sql'), /char_length\(tel\) < 9 then raise exception 'contact'/);
});

console.log(n + ' tests OK');
