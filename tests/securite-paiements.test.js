"use strict";
// Revue sécurité (journaux immuables, limitation de débit des opérations financières, séparation des tâches optionnelle).
const assert = require("node:assert/strict"), fs = require("node:fs"), path = require("node:path");
const sql = fs.readFileSync(path.join(__dirname, "..", "supabase/migrations/20261211200000_securite_audit_immuable_et_finances.sql"), "utf8");
const ok = (nom, fn) => { fn(); console.log("PASS: " + nom); };

ok("journaux : écriture directe retirée à anon et authenticated", () => {
  assert.match(sql, /revoke insert, update, delete, truncate on public\.audit_log, public\.journal_audit, public\.platform_audit from anon, authenticated/);
});
ok("journaux : ajout seul (UPDATE/DELETE/TRUNCATE) sur 4 tables, cascade autorisée", () => {
  for (const t of ["audit_log", "journal_audit", "platform_audit", "paiements_validations"]) assert.ok(sql.includes("'" + t + "'"), t);
  assert.match(sql, /before update or delete on public\.%1\$s for each row/);
  assert.match(sql, /before truncate on public\.%1\$s for each statement/);
  assert.match(sql, /tg_op = 'DELETE' and pg_trigger_depth\(\) > 1/);
});
ok("finances : limitation de débit par utilisateur sur la validation et l'encaissement", () => {
  assert.match(sql, /private\.limiter\('fin:valider:' \|\| v_uid::text, 20, interval '1 minute'\)/);
  assert.match(sql, /private\.limiter\('fin:encaisser:' \|\| v_uid::text, 30, interval '1 minute'\)/);
});
ok("séparation des tâches : seulement si la commune l'active", () => {
  assert.match(sql, /s\.cle = 'separation_taches_paiements' and s\.valeur = 'true'::jsonb/);
  assert.match(sql, /v_p\.agent_id is not distinct from v_uid or v_p\.citoyen_id is not distinct from v_uid/);
});
ok("garde-fous existants conservés (rôle finances, anonymes refusés, maintenance, motif, statut en attente, régisseur)", () => {
  for (const r of [/is_anonymous/, /hors_maintenance/, /distinct from 'finances'/, /Motif obligatoire/, /statut is distinct from 'en_attente'/, /regisseurs where commune_id = v_commune and agent_id = v_uid and actif for update/, /plafond_encaisse/]) assert.match(sql, r);
});
ok("aucune table ni donnée modifiée", () => {
  assert.ok(!/\b(create table|alter table|drop table|insert into public\.(?!audit_log|paiements_validations|encaissements_especes)|delete from)\b/i.test(sql.replace(/--.*$/gm, "")));
});
console.log("OK   securite-paiements");
