const fs = require("fs");
const path = require("path");
let fails = 0;
function ok(nom, cond) {
  if (!cond) {
    fails++;
    console.error("ECHEC : " + nom);
  } else console.log("ok : " + nom);
}
const lire = f => fs.readFileSync(path.join(__dirname, "..", f), "utf8");
const sql = lire("supabase/migrations/20261204090000_audit_securite_durcissement.sql");
const suivi = lire("js/suivi.js");
// Le comportement réel a été vérifié en production dans une transaction annulée (voir docs/AUDIT_SECURITE_2026-12-04.md).
ok(
  "suivi public limité par dossier avant le test du téléphone",
  /private\.limiter\('suivi:num:' \|\| n, 60, interval '1 hour'\)/.test(sql)
);
ok("la limite précède le calcul du hachage du téléphone", sql.indexOf("suivi:num:") < sql.indexOf("h := encode"));
ok("suivi public et historique en mode volatile", (sql.match(/language (plpgsql|sql) volatile security definer/g) || []).length >= 3);
ok("photos de signalement : webp et jpeg seulement", /allowed_mime_types = array\['image\/webp', 'image\/jpeg'\]/.test(sql));
ok(
  "quota d'envoi par IP vérifié dans la politique de stockage",
  /private\.photo_signalement_ok\(\)/.test(sql) && /20, interval '1 hour'/.test(sql)
);
ok(
  "journaux sans UPDATE ni DELETE pour anon et authenticated",
  /revoke update, delete on public\.audit_log/.test(sql) && /from anon, authenticated/.test(sql)
);
ok("la page de suivi explique la limite atteinte", /r\.error\.code === "54000"/.test(suivi));
ok("l'application n'envoie que du webp ou du jpeg", /bl\.type == "image\/webp" \? "webp" : "jpg"/.test(lire("js/citoyen.js")));
process.exit(fails ? 1 : 0);
