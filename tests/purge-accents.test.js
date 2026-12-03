const fs = require("fs");
const path = require("path");
let fails = 0;
function ok(nom, cond) {
  if (!cond) {
    fails++;
    console.error("ECHEC : " + nom);
  } else console.log("ok : " + nom);
}
const dir = path.join(__dirname, "..", "supabase", "migrations");
const f = fs.readdirSync(dir).find(n => n.endsWith("corriger_accents_fonctions_purge.sql"));
const sql = fs.readFileSync(path.join(dir, f), "utf8");
ok("migration présente", !!f);
ok("aucun texte abîmé (lettres illisibles)", !/Ã|Â|�/.test(sql));
ok("message réservé aux administrateurs correct", sql.includes("Réservé aux administrateurs plateforme actifs"));
ok("message de verrouillage correct", sql.includes("Purge verrouillée"));
ok(
  "deux fonctions recréées",
  /create or replace function public\.purge_verifier_mdp/.test(sql) && /create or replace function public\.purger_donnees_test/.test(sql)
);
ok(
  "droits : service_role uniquement",
  /revoke all on function public\.purger_donnees_test\(uuid, boolean\) from public, anon, authenticated/.test(sql) &&
    /grant execute on function public\.purger_donnees_test\(uuid, boolean\) to service_role/.test(sql)
);
ok("pas de nouvelle ligne dans l'interrupteur", !/insert into public\.fonctionnalites_plateforme/.test(sql));
process.exit(fails ? 1 : 0);
