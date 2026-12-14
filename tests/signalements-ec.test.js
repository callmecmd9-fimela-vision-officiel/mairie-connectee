const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const lire = f => fs.readFileSync(f, "utf8");
const sql = [
  "20261215090000_signalements_naissances_deces",
  "20261215100000_signalements_ec_multicommune_statut",
  "20261215110000_signalements_ec_durcissement",
  "20261215120000_signalements_ec_suivi_alertes"
]
  .map(f => lire(`supabase/migrations/${f}.sql`))
  .join("\n");
const page = lire("signaler.html");
const js = lire("js/signaler.js");
const staff = lire("js/signalements-ec.js");

test("la page mobile est publiée (liste blanche) et vérifiée avant déploiement", () => {
  assert.match(lire(".assetsignore"), /^!\/signaler\.html$/m);
  assert.match(lire("tests/assets-ignore.test.js"), /!\/signaler\.html/);
  assert.match(lire("tests/predeploy.test.js"), /"signaler\.html"/);
});

test("base : seule sigec_signaler est ouverte aux visiteurs, le code n'est jamais lisible, aucune écriture directe", () => {
  assert.match(sql, /grant execute on function public\.sigec_signaler\(text,text,jsonb\) to anon, authenticated/);
  assert.doesNotMatch(sql, /grant execute on function public\.sigec_relais\([^)]*\) to anon/);
  assert.match(sql, /grant select \(id,commune_id,nom,fonction,localite,telephone,actif,created_at\) on public\.relais_etat_civil/);
  assert.doesNotMatch(sql, /grant (insert|delete)[^;]*signalements_ec/);
  assert.match(sql, /grant update \(statut\) on public\.signalements_ec/);
  assert.match(sql, /extensions\.crypt\(/);
  assert.equal((sql.match(/set search_path = ''/g) || []).length >= 4, true);
});

test("base : alerte du personnel, audit, statut sans retour en arrière, téléphone contrôlé", () => {
  assert.match(sql, /create trigger sigec_notifier after insert on public\.signalements_ec/);
  assert.match(sql, /create trigger audit_signalements_ec/);
  assert.match(sql, /create trigger audit_relais_etat_civil/);
  assert.match(sql, /Seul le maire peut revenir à un statut précédent/);
  assert.match(sql, /signalements_ec_contact_tel_format/);
  const notif = sql.slice(sql.indexOf("function private.sigec_notifier"));
  assert.doesNotMatch(notif.slice(0, notif.indexOf("$$;", 20)), /new\.personne|new\.contact/);
});

test("page mobile : pas de HTML brut, le code n'est jamais gardé sur le téléphone", () => {
  assert.doesNotMatch(js, /inner\s*HTML|insertAdjacentHTML|eval\(/);
  assert.match(js, /localStorage/);
  assert.doesNotMatch(js, /setItem\([^)]*(code|tel)\b/);
  assert.match(js, /addEventListener\("online"/);
  assert.match(page, /id="att"/);
  assert.match(page, /ne remplace pas la déclaration/);
});

test("interface du personnel : valeurs échappées, droits contrôlés", () => {
  assert.match(staff, /esc\(x\.lieu\)/);
  assert.match(staff, /esc\(x\.contact_nom\)/);
  assert.match(staff, /peut\(GESTION\)/);
});
